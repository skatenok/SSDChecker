unit SSD.FlashId.Sata;

{ SATA Flash ID readers:
    - Silicon Motion SM2246/SM2256/SM2258/SM2259 (SMART vendor commands / magic LBA)
    - Maxio/JMicron MAS0902/MAS1102 (vendor ATA commands, per-channel FID)
    - Phison PS3111 (S11) VUC Flash ID (SCSI ATA PASS-THROUGH(16), read-only VUCs 0x13/0x15)
    - Yeestor/SiliconGo (READ DMA magic LBAs)
    - Realtek SATA (48-bit vendor ATA commands)
    - SandForce (SMART vendor logs 0xE0/0xE1)
  Ported from ssd-flash-id (MIT) and psychite (MIT). }

interface

uses
  System.SysUtils, SSD.Types, SSD.Platform;

type
  TSataFlashResult = record
    Family: string;
    ControllerName: string;
    Banks: TArray<TBytes>;
    Error: string;
  end;

function ReadSmiSataFlashId(Dev: TStorageDevice; out ARes: TSataFlashResult): Boolean;
function ReadMaxioSataFlashId(Dev: TStorageDevice; out ARes: TSataFlashResult): Boolean;
function ReadPhisonSataFlashId(Dev: TStorageDevice; out ARes: TSataFlashResult): Boolean;
function ReadYeestorSataFlashId(Dev: TStorageDevice; out ARes: TSataFlashResult): Boolean;
function ReadRealtekSataFlashId(Dev: TStorageDevice; out ARes: TSataFlashResult): Boolean;
function ReadSandforceSataFlashId(Dev: TStorageDevice; out ARes: TSataFlashResult): Boolean;
function BuildSandforceUnlockPacket(const ALogE1: TBytes; out AKeyName: string): TBytes;
function SandforceControllerName(const ALogE1: TBytes): string;
function TryFlashIdFromAtaIdentify(Dev: TStorageDevice; out ARes: TSataFlashResult): Boolean;
function SataFamilyDisplay(const AFamily: string): string;

implementation

uses
  System.IOUtils, System.StrUtils, SSD.FlashId.Common, SSD.Utils, SSD.WinApi, SSD.Crypto.Aes;

function SataFamilyDisplay(const AFamily: string): string;
begin
  if SameText(AFamily, 'smi') then
    Result := 'Silicon Motion'
  else if SameText(AFamily, 'maxio') then
    Result := 'JMicron/Maxio'
  else if SameText(AFamily, 'phison') then
    Result := 'Phison'
  else if SameText(AFamily, 'rtl') or SameText(AFamily, 'realtek') then
    Result := 'Realtek'
  else if SameText(AFamily, 'yeestor') then
    Result := 'Yeestor/SiliconGo'
  else if SameText(AFamily, 'sandforce') then
    Result := 'SandForce'
  else
    Result := AFamily;
end;

procedure AddBank8(var ABanks: TArray<TBytes>; const AData: TBytes; AOffset: Integer);
var
  Bank: TBytes;
begin
  Bank := Copy(AData, AOffset, 8);
  if Length(Bank) < 8 then
    SetLength(Bank, 8);
  SetLength(ABanks, Length(ABanks) + 1);
  ABanks[High(ABanks)] := Bank;
end;

function ReadSmiSataFlashId(Dev: TStorageDevice; out ARes: TSataFlashResult): Boolean;
const
  // Silicon Motion magic LBA unlock sequence (as used by VLO smi_flash_id):
  // low byte = LBA Low, high byte = LBA Mid (LBA High = 0, Device = 0xE0).
  MagicLbas: array[0..4] of Word = ($00AA, $AA00, $0055, $5500, $55AA);
var
  Data, Prime, Magic, R1, R5, Bank: TBytes;
  Mail, Payload, FidPage, Dummy: TBytes;
  Err: string;
  I, Offset, BankNum: Integer;
  AnyData: Boolean;
  Debug: Boolean;
  PrimeOk, ReadOk, MagicOk, MailOk, FidPageOk, WriteOk: Boolean;
  Attempt, ReadAttempt: Integer;
  Details, MagicDetails, AttemptLog: string;
  LL: Word;

  function DetectControllerHint(const Buf: TBytes): string;
  var
    K: Integer;
    S: string;
  begin
    S := '';
    for K := 0 to High(Buf) do
      if (Buf[K] >= 32) and (Buf[K] < 127) then
        S := S + Char(Buf[K])
      else
        S := S + #0;
    if Pos('SM2259X3', S) > 0 then
      Result := 'SMI2259XT3'
    else if Pos('SM2259XA', S) > 0 then
      Result := 'SMI2259XT2'
    else if Pos('SM2259XT', S) > 0 then
      Result := 'SMI2259XT'
    else if Pos('SM2258XT', S) > 0 then
      Result := 'SMI2258XT'
    else if Pos('SM2258XA', S) > 0 then
      Result := 'SMI2258XT'
    else if Pos('SM2258', S) > 0 then
      Result := 'SMI2258/XT'
    else if Pos('SM2259', S) > 0 then
      Result := 'SMI2259/XT'
    else if Pos('SM2256', S) > 0 then
      Result := 'SMI2256'
    else if Pos('SM2246', S) > 0 then
      Result := 'SMI2246'
    else
      Result := '';
  end;

begin
  Result := False;
  ARes := Default(TSataFlashResult);
  ARes.Family := 'smi';
  Err := '';
  Debug := GetEnvironmentVariable('SSDCHECKER_DEBUG') <> '';
  Details := '';
  MagicDetails := '';

  // Step 0: magic LBA unlock sequence 0x00AA -> 0xAA00 -> 0x0055 -> 0x5500 -> 0x55AA.
  // VLO reads these five sectors with READ SECTORS (0x20, Device=0xE0) before
  // issuing the vendor SMART/FID commands; on SM2259XT2 the FID page is only
  // returned after this priming.
  // VLO first reads LBA 0x55AA once before the 5-step magic sequence.
  if Dev.AtaPassThrough(MakeAtaTaskfile($20, 0, 1, $AA, $55, 0, $E0),
    nil, 512, Magic, Err) then
    SaveDiagDump('smi_magic_pre.bin', Magic);

  MagicOk := False;
  SetLength(Magic, 0);
  for I := Low(MagicLbas) to High(MagicLbas) do
  begin
    LL := MagicLbas[I];
    if Dev.AtaPassThrough(MakeAtaTaskfile($20, 0, 1, Byte(LL and $FF), Byte(LL shr 8), 0, $E0),
      nil, 512, Magic, Err) then
      MagicOk := True
    else
    begin
      MagicOk := False;
      Break;
    end;
  end;
  if Length(Magic) > 0 then
    SaveDiagDump('smi_magic.bin', Magic);
  if Debug then
    MagicDetails := Format(' [magic=%s:%s]',
      [BoolToStr(MagicOk, True), HexBytes(Magic, 16, False)]);

  AttemptLog := '';

  // Step 0b: vendor mailbox used by VLO for SM2258/SM2259 (incl. XT/XT2/XT3):
  //   WRITE SECTORS (0x30), LBA=0x000789, Count=1, Device=0xE0, data starts F0 04
  //   READ SECTORS  (0x20), LBA=0x0055AA, Count=1, Device=0xE0
  // The reply of the READ contains the 8-byte Flash ID at offset 0xF0.
  // Data-out is tried through several transports because buffered
  // IOCTL_ATA_PASS_THROUGH may silently drop WRITE SECTORS on some drivers,
  // while IOCTL_SCSI_PASS_THROUGH_DIRECT is rejected by some USB/filter drivers.
  if MagicOk then
  begin
    SetLength(Mail, 512);
    FillChar(PByte(Mail)^, 512, 0);
    if Length(Magic) >= 512 then
      Move(Magic[0], Mail[0], 512);
    Mail[0] := $F0;
    Mail[1] := $04;
    SaveDiagDump('smi_mail.bin', Mail);

    for Attempt := 0 to 3 do
    begin
      if Attempt < 2 then
        Payload := Mail
      else
      begin
        SetLength(Payload, 512);
        FillChar(PByte(Payload)^, 512, 0);
        Payload[0] := $F0;
        Payload[1] := $04;
      end;

      Err := '';
      if (Attempt mod 2) = 0 then
        WriteOk := Dev.ScsiAtaPassThrough16(SAT_PROTO_PIO_OUT,
          MakeAtaTaskfile($30, 0, 1, $89, $07, $00, $E0), Payload, 0, Dummy, Err)
      else
        WriteOk := Dev.AtaPassThrough(MakeAtaTaskfile($30, 0, 1, $89, $07, $00, $E0),
          Payload, 0, Dummy, Err);
      AttemptLog := AttemptLog + Format('attempt %d (payload=%s) write=%s err=%s',
        [Attempt, IfThen(Attempt < 2, 'magic', 'zero'), BoolToStr(WriteOk, True), Err]) + sLineBreak;
      if not WriteOk then
        Continue;

      for ReadAttempt := 0 to 1 do
      begin
        FidPageOk := False;
        if ReadAttempt = 0 then
          FidPageOk := Dev.AtaPassThrough(MakeAtaTaskfile($20, 0, 1, $AA, $55, $00, $E0),
            nil, 512, FidPage, Err)
        else
          FidPageOk := Dev.ScsiAtaPassThrough16(SAT_PROTO_PIO_IN,
            MakeAtaTaskfile($20, 0, 1, $AA, $55, $00, $E0), nil, 512, FidPage, Err);
        AttemptLog := AttemptLog + Format('  read%d=%s err=%s', [ReadAttempt, BoolToStr(FidPageOk, True), Err]);
        if FidPageOk and (Length(FidPage) >= 16) then
          AttemptLog := AttemptLog + ' head=' + HexBytes(FidPage, 16, False);
        AttemptLog := AttemptLog + sLineBreak;
        if not FidPageOk or (Length(FidPage) < $F8) then
          Continue;
        SaveDiagDump('smi_fidpage.bin', FidPage);
        Bank := Copy(FidPage, $F0, 8);
        if (not IsBankEmpty(Bank)) and IsKnownMfrId(Bank[0]) then
        begin
          SetLength(ARes.Banks, 1);
          ARes.Banks[0] := Bank;
          ARes.ControllerName := DetectControllerHint(Magic) + ' (vendor mailbox)';
          if ARes.ControllerName = ' (vendor mailbox)' then
            ARes.ControllerName := 'SM2258/2259/XT2 (vendor mailbox)';
          Exit(True);
        end;
      end;
    end;
  end;

  if AttemptLog <> '' then
    SaveDiagText('smi_mailbox.log', AttemptLog);

  // SMI SATA flow (matches VLO smi_flash_id command pattern):
  //   1) prime:  Command=0xB0, Features=1, Count=1, Device=0x40, LBA=0x004FC2
  //   2) read:   Command=0xB0, Features=0, Count=1, Device=0x40, LBA=0x004FC2
  // The Features=0 response carries up to 16 8-byte Flash ID entries.
  PrimeOk := Dev.AtaPassThrough(MakeAtaTaskfile($B0, $01, 1, 0, $4F, $C2, $40), nil, 512, Prime, Err);
  ReadOk := Dev.AtaPassThrough(MakeAtaTaskfile($B0, $00, 1, 0, $4F, $C2, $40), nil, 512, Data, Err);
  if Length(Prime) > 0 then
    SaveDiagDump('smi_prime.bin', Prime);
  if Length(Data) > 0 then
    SaveDiagDump('smi_read.bin', Data);
  if Debug then
    Details := Format(' [prime=%s:%s read=%s:%s]',
      [BoolToStr(PrimeOk, True), HexBytes(Prime, 16, False),
       BoolToStr(ReadOk, True), HexBytes(Data, 16, False)]);
  if ReadOk and (Length(Data) >= 8) then
  begin
    SetLength(ARes.Banks, 0);
    for I := 0 to 15 do
    begin
      Offset := I * 8;
      if Offset + 8 > Length(Data) then
        Break;
      Bank := Copy(Data, Offset, 8);
      if IsBankEmpty(Bank) or (not IsKnownMfrId(Bank[0])) then
        Continue;
      SetLength(ARes.Banks, Length(ARes.Banks) + 1);
      ARes.Banks[High(ARes.Banks)] := Bank;
    end;
    if Length(ARes.Banks) > 0 then
    begin
      ARes.ControllerName := 'SM2259/XT (SMART FID)';
      Exit(True);
    end;
  end;

  // Legacy fallback: magic LBA reads 0x0000AA and 0x0055AA via READ SECTORS
  if not Dev.AtaPassThrough(MakeAtaTaskfile($20, 0, 1, $AA, $00, $00, $E0), nil, 512, R1, Err) then
  begin
    ARes.Error := 'SMI R1 read: ' + Err + Details + MagicDetails;
    Exit;
  end;
  if not Dev.AtaPassThrough(MakeAtaTaskfile($20, 0, 1, $AA, $55, $00, $E0), nil, 512, R5, Err) then
  begin
    ARes.Error := 'SMI R5 read: ' + Err + Details + MagicDetails;
    Exit;
  end;
  SaveDiagDump('smi_r1.bin', R1);
  SaveDiagDump('smi_r5.bin', R5);
  if Debug then
    Details := Details + Format(' [r1:%s r5:%s]', [HexBytes(R1, 16, False), HexBytes(R5, 16, False)]);

  AnyData := False;
  for I := 0 to High(R1) do
    if (R1[I] <> 0) and (R1[I] <> $FF) then
    begin
      AnyData := True;
      Break;
    end;
  if AnyData then
  begin
    SetLength(ARes.Banks, 0);
    for BankNum := 0 to 15 do
    begin
      Offset := BankNum * 8;
      if Offset + 8 > Length(R1) then
        Break;
      Bank := Copy(R1, Offset, 8);
      if IsBankEmpty(Bank) or (not IsKnownMfrId(Bank[0])) then
        Break;
      SetLength(ARes.Banks, Length(ARes.Banks) + 1);
      ARes.Banks[High(ARes.Banks)] := Bank;
    end;
    if Length(ARes.Banks) > 0 then
    begin
      ARes.ControllerName := 'SM2259/XT (R1)';
      Exit(True);
    end;
  end;

  SetLength(ARes.Banks, 0);
  for BankNum := 0 to 15 do
  begin
    Offset := BankNum * 8;
    if Offset + 8 > Length(R5) then
      Break;
    Bank := Copy(R5, Offset, 8);
    if IsBankEmpty(Bank) or (not IsKnownMfrId(Bank[0])) then
      Break;
    SetLength(ARes.Banks, Length(ARes.Banks) + 1);
    ARes.Banks[High(ARes.Banks)] := Bank;
  end;
  if Length(ARes.Banks) > 0 then
  begin
    ARes.ControllerName := 'SM2259/XT (R5)';
    Exit(True);
  end;
  ARes.Error := 'SMI SATA: Flash ID не найден в ответах контроллера' + Details + MagicDetails;
end;

// ===========================================================================
// Maxio / JMicron SATA (MAS0902 / MAS1102)
// ===========================================================================
const
  TEST_UNIT_READY_MARKER = 0;

function JmUnlock(Dev: TStorageDevice): Boolean;
var
  Data: TBytes;
  Err: string;
begin
  Dev.AtaPassThrough(MakeAtaTaskfile($EF, $DA, $41, 0, 0, 0, $E0), nil, 0, Data, Err);
  Dev.AtaPassThrough(MakeAtaTaskfile($EF, $DC, $4A, 0, 0, 0, $E0), nil, 0, Data, Err);
  Result := True;
end;

function JmTryReadFirmwareId(Dev: TStorageDevice; ASubCmd, AParam: Byte; out AData: TBytes): Boolean;
var
  Payload, Resp: TBytes;
  Err: string;
  I: Integer;
  NonZero: Boolean;
begin
  Result := False;
  SetLength(AData, 0);
  SetLength(Payload, 512);
  FillChar(PByte(Payload)^, 512, 0);
  Payload[0] := $FF;
  Payload[1] := $E5;
  Payload[2] := ASubCmd;
  Payload[3] := AParam;

  if not Dev.AtaPassThrough(MakeAtaTaskfile($88, $12, 1, $FF, 0, 0, $E0), Payload, 0, Resp, Err) then
    Exit;
  if not Dev.AtaPassThrough(MakeAtaTaskfile($86, ASubCmd, 8, $12, 0, 0, $E0), nil, 4096, Resp, Err) then
    Exit;
  NonZero := False;
  for I := 0 to High(Resp) do
    if Resp[I] <> 0 then
    begin
      NonZero := True;
      Break;
    end;
  if not NonZero then
    Exit;
  AData := Resp;
  Result := True;
end;

function JmReadFirmwareId(Dev: TStorageDevice; out AData: TBytes; out AError: string): Boolean;
begin
  AError := '';
  JmUnlock(Dev);
  if JmTryReadFirmwareId(Dev, $86, $03, AData) then
    Exit(True);
  if JmTryReadFirmwareId(Dev, $04, $FF, AData) then
    Exit(True);
  AError := 'ответ контроллера пуст (команды JMicron/Maxio не поддерживаются)';
  Result := False;
end;

function JmDetectController(const AResp: TBytes): string;
const
  Patterns: array[0..14] of array[0..1] of string = (
    (',MA1102', 'MAS1102'), (',DM1102', 'MAS1102'), (',MK8215', 'MAS0902'),
    (',DM9343', 'MAS0902'), (',805', 'MK8115'), (',670', 'JMF670'),
    (',667', 'JMF667'), (',662', 'JMF662'), (',661', 'JMF661'),
    (',61X', 'JMF612'), (',608', 'JMF608'), (',607', 'JMF607'),
    (',606', 'JMF606'), (',605', 'JMF605'), ('', '')
  );
var
  S: string;
  I, J: Integer;
  B: Byte;
begin
  S := '';
  for I := 0 to High(AResp) do
  begin
    B := AResp[I];
    if ((B >= 32) and (B < 127)) or (B = Ord(',')) then
      S := S + Char(B)
    else
      S := S + #0;
  end;
  for J := Low(Patterns) to High(Patterns) do
  begin
    if Patterns[J][0] = '' then
      Break;
    if Pos(Patterns[J][0], S) > 0 then
      Exit(Patterns[J][1]);
  end;
  Result := '';
end;

function JmExtractNandString(const AResp: TBytes; AOffset, AMaxLen: Integer): string;
var
  I: Integer;
  B: Byte;
begin
  Result := '';
  if AOffset >= Length(AResp) then
    Exit;
  I := AOffset;
  while (I < Length(AResp)) and (I < AOffset + AMaxLen) do
  begin
    B := AResp[I];
    if (B < $20) or (B > $7A) then
      Break;
    Result := Result + Char(B);
    Inc(I);
  end;
  Result := Result.Trim;
end;

function JmReadChannelFid(Dev: TStorageDevice; AChannel, ARawEntry: Byte; out AFid: TBytes; out AError: string): Boolean;
var
  Payload, Resp: TBytes;
begin
  SetLength(Payload, 512);
  FillChar(PByte(Payload)^, 512, 0);
  Payload[0] := $FF;
  Payload[1] := $E5;
  Payload[2] := $36;
  Payload[7] := AChannel;
  Payload[$1C] := ARawEntry;
  if not Dev.AtaPassThrough(MakeAtaTaskfile($88, $12, $34, $FF, 0, 0, $E0), Payload, 0, Resp, AError) then
    Exit(False);
  if not Dev.AtaPassThrough(MakeAtaTaskfile($86, $36, $34, $12, 0, 0, $E0), nil, 512, Resp, AError) then
    Exit(False);
  SetLength(AFid, 8);
  FillChar(PByte(AFid)^, 8, 0);
  Move(Resp[0], AFid[0], 7);
  Result := True;
end;

function ReadMaxioSataFlashId(Dev: TStorageDevice; out ARes: TSataFlashResult): Boolean;
var
  Resp, Fid: TBytes;
  Err, CtrlName, NandStr: string;
  TableOffset, CeShift, NandOffset, NandMaxLen, I, BankNum, Offset: Integer;
  Entry, Channel: Byte;
begin
  Result := False;
  ARes := Default(TSataFlashResult);
  ARes.Family := 'maxio';
  if not JmReadFirmwareId(Dev, Resp, Err) then
  begin
    ARes.Error := 'JM/Maxio: ' + Err;
    Exit;
  end;
  CtrlName := JmDetectController(Resp);
  if CtrlName = '' then
  begin
    ARes.Error := 'JM/Maxio: контроллер не распознан в ответе прошивки';
    Exit;
  end;
  ARes.ControllerName := CtrlName;

  if CtrlName = 'MAS1102' then
  begin
    TableOffset := $474;
    CeShift := 3;
    NandOffset := $894;
    NandMaxLen := 80;
  end
  else if CtrlName = 'MAS0902' then
  begin
    TableOffset := $450;
    CeShift := 4;
    NandOffset := $568;
    NandMaxLen := 32;
  end
  else
  begin
    ARes.Error := Format('Контроллер %s определён, но чтение Flash ID по каналам поддержано только для MAS0902/MAS1102', [CtrlName]);
    Exit;
  end;

  NandStr := JmExtractNandString(Resp, NandOffset, NandMaxLen);
  if NandStr <> '' then
    ARes.ControllerName := Format('%s (%s)', [CtrlName, NandStr]);

  SetLength(ARes.Banks, 0);
  BankNum := 0;
  for I := 0 to 31 do
  begin
    Offset := TableOffset + I;
    if Offset >= Length(Resp) then
      Break;
    Entry := Resp[Offset];
    if Entry = $FF then
      Continue;
    Channel := Entry shr CeShift;
    if JmReadChannelFid(Dev, Channel, Entry, Fid, Err) and (not IsBankEmpty(Fid)) then
    begin
      SetLength(ARes.Banks, Length(ARes.Banks) + 1);
      ARes.Banks[High(ARes.Banks)] := Fid;
    end;
    Inc(BankNum);
  end;
  Result := True;
end;

// ===========================================================================
// Yeestor / SiliconGo SATA (READ DMA magic LBAs)
// ===========================================================================
function ReadYeestorSataFlashId(Dev: TStorageDevice; out ARes: TSataFlashResult): Boolean;
const
  // (lba_mid, lba_low)
  Lbas: array[0..4] of array[0..1] of Byte = (
    ($55, $00), ($00, $55), ($AA, $00), ($00, $AA), ($55, $AA)
  );
  JedecIds: array[0..8] of Byte = ($2C, $89, $AD, $45, $EC, $98, $C8, $9B, $01);
var
  I, J, BankNum, Offset: Integer;
  TF: TAtaTaskfile;
  Buf, Bank: TBytes;
  Err: string;
  Ok: Boolean;
begin
  Result := False;
  ARes := Default(TSataFlashResult);
  ARes.Family := 'yeestor';
  for I := Low(Lbas) to High(Lbas) do
  begin
    // READ DMA (0xC8), Device=0x40
    TF := MakeAtaTaskfile($C8, $00, 1, Lbas[I][1], Lbas[I][0], $00, $40);
    Ok := Dev.ScsiAtaPassThrough16(SAT_PROTO_DMA, TF, nil, 512, Buf, Err);
    if not Ok then
      Ok := Dev.AtaPassThrough(TF, nil, 512, Buf, Err, True);
    if (not Ok) or (Length(Buf) < 8) then
      Continue;
    // First byte must be a known JEDEC manufacturer ID
    Ok := False;
    for J := Low(JedecIds) to High(JedecIds) do
      if Buf[0] = JedecIds[J] then
      begin
        Ok := True;
        Break;
      end;
    if not Ok then
      Continue;
    SetLength(ARes.Banks, 0);
    for BankNum := 0 to 15 do
    begin
      Offset := BankNum * 8;
      if Offset + 8 > Length(Buf) then
        Break;
      Bank := Copy(Buf, Offset, 8);
      if IsBankEmpty(Bank) then
        Break;
      SetLength(ARes.Banks, Length(ARes.Banks) + 1);
      ARes.Banks[High(ARes.Banks)] := Bank;
    end;
    if Length(ARes.Banks) > 0 then
    begin
      ARes.ControllerName := Format('Yeestor/SiliconGo (DMA 0x%.2X%.2X)', [Lbas[I][0], Lbas[I][1]]);
      Exit(True);
    end;
  end;
  ARes.Error := 'Yeestor/SiliconGo: Flash ID не найден в vendor-ответах';
end;

// ===========================================================================
// Realtek SATA (RTS5732/5733/5735), 48-bit ATA commands
// ===========================================================================
function ReadRealtekSataFlashId(Dev: TStorageDevice; out ARes: TSataFlashResult): Boolean;
var
  TF: TAtaTaskfile;
  Buf, Bank: TBytes;
  Err: string;
  BankNum, Offset: Integer;

  procedure SetPrevious(var T: TAtaTaskfile; PFeatures, PCount, PLow, PMid, PHigh: Byte);
  begin
    T.UsePrevious := True;
    T.PrevFeatures := PFeatures;
    T.PrevSectorCount := PCount;
    T.PrevSectorNumber := PLow;
    T.PrevCylinderLow := PMid;
    T.PrevCylinderHigh := PHigh;
  end;

  function Extract(const B: TBytes): Integer;
  var
    K, O: Integer;
    Bk: TBytes;
  begin
    Result := 0;
    SetLength(ARes.Banks, 0);
    for K := 0 to 7 do
    begin
      O := K * 8;
      if O + 8 > Length(B) then
        Break;
      Bk := Copy(B, O, 8);
      if IsBankEmpty(Bk) then
        Break;
      SetLength(ARes.Banks, Length(ARes.Banks) + 1);
      ARes.Banks[High(ARes.Banks)] := Bk;
      Inc(Result);
    end;
  end;

begin
  Result := False;
  ARes := Default(TSataFlashResult);
  ARes.Family := 'rtl';
  // FID prefix/setup: 0xFC, Features=0x50, Count=0xFF, Device=0xE0
  TF := MakeAtaTaskfile($FC, $50, $FF, $00, $00, $00, $E0);
  SetPrevious(TF, $00, $FF, $00, $00, $00);
  if not Dev.AtaPassThrough(TF, nil, 0, Buf, Err) then
  begin
    ARes.Error := 'Realtek SATA prefix: ' + Err;
    Exit;
  end;
  // Primary FID: 0xFA, Features=0x01, Count=1, LBA=0xF00420, prev LBA low=0xAF
  TF := MakeAtaTaskfile($FA, $01, 1, $20, $04, $F0, $E0);
  SetPrevious(TF, $00, $00, $AF, $00, $00);
  if Dev.AtaPassThrough(TF, nil, 512, Buf, Err) then
  begin
    Extract(Buf);
    if Length(ARes.Banks) > 0 then
    begin
      ARes.ControllerName := 'Realtek SATA';
      Exit(True);
    end;
  end;
  // Extended FID: 0xFA, Features=0x41, Count=1, all LBA=0
  TF := MakeAtaTaskfile($FA, $41, 1, $00, $00, $00, $E0);
  SetPrevious(TF, $00, $00, $00, $00, $00);
  if Dev.AtaPassThrough(TF, nil, 512, Buf, Err) then
  begin
    Extract(Buf);
    if Length(ARes.Banks) > 0 then
    begin
      ARes.ControllerName := 'Realtek SATA (ext)';
      Exit(True);
    end;
  end;
  ARes.Error := 'Realtek SATA: Flash ID не найден в ответах контроллера';
end;

// ===========================================================================
// SandForce SATA (SF-1xxx/2xxx) via SMART vendor logs 0xE0/0xE1
// ===========================================================================
const
  SF_LBA_E0 = $E0;
  SF_LBA_E1 = $E1;
  SF_LBA_MID = $4F;
  SF_LBA_HIGH = $C2;
  SF_UNLOCK_IV_HEX = 'FA8D465483C6EDD8375A9DC13E691B04';
  SF_KEY_DEFAULT_HEX = '0B3F5E6C6FE14A5E8434156F72EEB95A';
  SF_KEY_INTEL_HEX = '53757A79265269636842657267696E20';   // "Suzy&RichBergin "
  SF_KEY_TOSHIBA_HEX = '836ADEE2553EFC0C1673DBAA87608DE3';
  SF_KEY_OWC_HEX = '01010702000000000000000000000000';
  SF_KEY_MUSHKIN_HEX = '01010501000000000000000000000000';
  SF_KEY_SOLIDATA_HEX = 'BA7DC366A4EF401C8E9B579A76F69B72';

function SfHexToBytes(const AHex: string): TBytes;
var
  I, N: Integer;
  function Nibble(C: Char): Byte;
  begin
    case C of
      '0'..'9': Result := Ord(C) - Ord('0');
      'A'..'F': Result := Ord(C) - Ord('A') + 10;
      'a'..'f': Result := Ord(C) - Ord('a') + 10;
    else
      Result := 0;
    end;
  end;
begin
  SetLength(Result, Length(AHex) div 2);
  N := 0;
  I := 1;
  while I + 1 <= Length(AHex) do
  begin
    Result[N] := (Nibble(AHex[I]) shl 4) or Nibble(AHex[I + 1]);
    Inc(N);
    Inc(I, 2);
  end;
  SetLength(Result, N);
end;

function SfNewSector(AFirst, ASecond: Byte): TBytes;
begin
  SetLength(Result, 512);
  FillChar(Result[0], 512, 0);
  Result[0] := AFirst;
  Result[1] := ASecond;
end;

function SfBufIsEmpty(const AData: TBytes): Boolean;
var
  I: Integer;
begin
  Result := True;
  for I := 0 to High(AData) do
    if (AData[I] <> 0) and (AData[I] <> $FF) then
      Exit(False);
end;

procedure SfSelectUnlockKey(ACid1, ACid2: Word; out AKey: TBytes; out AKeyName: string);
begin
  if ACid1 = 180 then
  begin
    AKey := SfHexToBytes(SF_KEY_INTEL_HEX);
    AKeyName := 'intel';
  end
  else if ACid1 = 116 then
  begin
    AKey := SfHexToBytes(SF_KEY_TOSHIBA_HEX);
    AKeyName := 'toshiba';
  end
  else if (ACid1 = 132) and (ACid2 = $0EFF) then
  begin
    AKey := SfHexToBytes(SF_KEY_SOLIDATA_HEX);
    AKeyName := 'solidata';
  end
  else if (ACid1 = 154) and (ACid2 = $047F) then
  begin
    AKey := SfHexToBytes(SF_KEY_MUSHKIN_HEX);
    AKeyName := 'mushkin';
  end
  else if (ACid1 = 154) and (ACid2 = $0494) then
  begin
    AKey := SfHexToBytes(SF_KEY_OWC_HEX);
    AKeyName := 'owc';
  end
  else
  begin
    AKey := SfHexToBytes(SF_KEY_DEFAULT_HEX);
    AKeyName := 'default';
  end;
end;

function BuildSandforceUnlockPacket(const ALogE1: TBytes; out AKeyName: string): TBytes;
var
  Key, Iv, Challenge, Encrypted: TBytes;
  Cid1, Cid2, I: Integer;
begin
  Result := nil;
  AKeyName := '';
  if Length(ALogE1) < 512 then
    Exit;
  SetLength(Result, 512);
  Move(ALogE1[0], Result[0], 512);
  Cid1 := Integer(Result[8]) or (Integer(Result[9]) shl 8);
  Cid2 := Integer(Result[12]) or (Integer(Result[13]) shl 8);
  SfSelectUnlockKey(Cid1, Cid2, Key, AKeyName);
  FillChar(Result[0], 256, 0);
  Result[0] := $01;
  Result[1] := $C0;
  Result[2] := $01;
  Challenge := Copy(Result, 256, 256);
  Iv := SfHexToBytes(SF_UNLOCK_IV_HEX);
  Encrypted := Aes128CbcEncrypt(Key, Iv, Challenge);
  for I := 0 to 255 do
    Result[256 + I] := Encrypted[I];
end;

function SandforceControllerName(const ALogE1: TBytes): string;
var
  Family: string;
  Code: Byte;
begin
  Result := 'SandForce';
  if Length(ALogE1) < $2C then
    Exit;
  Code := ALogE1[$2B];
  case Code of
    $00: Family := 'SF-1000';
    $26: Family := 'SF-2000';
    $36: Family := 'SF-3700';
    $46: Family := 'SF-3500';
    $56: Family := 'SF-4500';
  else
    Family := Format('SF series 0x%.2X', [Code]);
  end;
  Result := 'SandForce ' + Family;
  if Length(ALogE1) >= $2C then
    Result := Result + Format(' (HW Rev %.2X%.2X%.2X%.2X)',
      [ALogE1[$29], ALogE1[$28], ALogE1[$2B], ALogE1[$2A]]);
end;

function SfWriteLog(Dev: TStorageDevice; ALba: Byte; const AData: TBytes; out AError: string): Boolean;
var
  TF: TAtaTaskfile;
  Dummy: TBytes;
begin
  if Length(AData) <> 512 then
  begin
    AError := 'размер блока должен быть 512 байт';
    Exit(False);
  end;
  TF := MakeAtaTaskfile($B0, $D6, 1, ALba, SF_LBA_MID, SF_LBA_HIGH, 0);
  Result := Dev.AtaPassThrough(TF, AData, 0, Dummy, AError);
end;

function SfReadLog(Dev: TStorageDevice; ALba: Byte; out AData: TBytes; out AError: string): Boolean;
var
  TF: TAtaTaskfile;
begin
  TF := MakeAtaTaskfile($B0, $D5, 1, ALba, SF_LBA_MID, SF_LBA_HIGH, 0);
  Result := Dev.AtaPassThrough(TF, nil, 512, AData, AError);
end;

function ReadSandforceSataFlashId(Dev: TStorageDevice; out ARes: TSataFlashResult): Boolean;
var
  BufE0, BufE1, UnlockBuf, Resp, Magic: TBytes;
  Err, KeyName: string;
  I, Offset: Integer;
begin
  Result := False;
  ARes := Default(TSataFlashResult);
  ARes.Family := 'sandforce';
  ARes.ControllerName := 'SandForce';

  // Direct READ LOG 0xE0/0xE1 on a locked SF drive returns an empty sector.
  // The drive first needs a vendor "magic" WRITE LOG to 0xE0 with byte[1]=0xC0,
  // then READ LOG 0xE0, 0xE1, 0xE0.
  Magic := SfNewSector(0, $C0);
  if not SfWriteLog(Dev, SF_LBA_E0, Magic, Err) then
  begin
    ARes.Error := 'SandForce SMART WRITE LOG (0xE0): ' + Err;
    Exit;
  end;
  if not SfReadLog(Dev, SF_LBA_E0, BufE0, Err) then
  begin
    ARes.Error := 'SandForce SMART READ LOG (0xE0): ' + Err;
    Exit;
  end;
  if not SfReadLog(Dev, SF_LBA_E1, BufE1, Err) then
  begin
    ARes.Error := 'SandForce SMART READ LOG (0xE1): ' + Err;
    Exit;
  end;
  if not SfReadLog(Dev, SF_LBA_E0, BufE0, Err) then
  begin
    ARes.Error := 'SandForce SMART READ LOG (0xE0): ' + Err;
    Exit;
  end;
  if (Length(BufE1) < 512) or SfBufIsEmpty(BufE1) then
  begin
    ARes.Error := 'SandForce: пустой ответ журнала 0xE1 (нет ответа на vendor-команду)';
    Exit;
  end;
  SaveDiagDump('sf_log_e1_initial.bin', BufE1);
  SaveDiagDump('sf_log_e0.bin', BufE0);

  // Log 0xE1 layout: +0x04 unlock state, +0x08 CID1 (Word), +0x0C CID2 (Word),
  // +0x10 signature string, +0x100..0x1FF challenge for the unlock response.
  if BufE1[4] = 0 then
  begin
    UnlockBuf := BuildSandforceUnlockPacket(BufE1, KeyName);
    if Length(UnlockBuf) <> 512 then
    begin
      ARes.Error := 'SandForce: не удалось сформировать пакет разблокировки';
      Exit;
    end;
    SaveDiagDump('sf_unlock.bin', UnlockBuf);
    if not SfWriteLog(Dev, SF_LBA_E0, UnlockBuf, Err) then
    begin
      ARes.Error := 'SandForce SMART WRITE LOG (unlock): ' + Err;
      Exit;
    end;
    if not SfWriteLog(Dev, SF_LBA_E0, Magic, Err) then
    begin
      ARes.Error := 'SandForce SMART WRITE LOG (0xE0): ' + Err;
      Exit;
    end;
    if not SfReadLog(Dev, SF_LBA_E0, BufE0, Err) then
    begin
      ARes.Error := 'SandForce SMART READ LOG (0xE0): ' + Err;
      Exit;
    end;
    if not SfReadLog(Dev, SF_LBA_E1, BufE1, Err) then
    begin
      ARes.Error := 'SandForce SMART READ LOG (0xE1): ' + Err;
      Exit;
    end;
    if not SfReadLog(Dev, SF_LBA_E0, BufE0, Err) then
    begin
      ARes.Error := 'SandForce SMART READ LOG (0xE0): ' + Err;
      Exit;
    end;
    if (Length(BufE1) < 512) or (BufE1[4] = 0) then
    begin
      ARes.Error := Format('SandForce: не удалось разблокировать накопитель (ключ %s)', [KeyName]);
      Exit;
    end;
    SaveDiagDump('sf_log_e1_unlocked.bin', BufE1);
  end;

  // Flash ID request: WRITE LOG 0xE0 with [0]=0x34, [1]=0xC0, then READ LOG 0xE1.
  if not SfWriteLog(Dev, SF_LBA_E0, SfNewSector($34, $C0), Err) then
  begin
    ARes.Error := 'SandForce SMART WRITE LOG (Flash ID): ' + Err;
    Exit;
  end;
  if not SfReadLog(Dev, SF_LBA_E1, Resp, Err) then
  begin
    ARes.Error := 'SandForce SMART READ LOG (Flash ID): ' + Err;
    Exit;
  end;
  if (Length(Resp) < 512) or SfBufIsEmpty(Resp) then
  begin
    ARes.Error := 'SandForce: пустой ответ Flash ID';
    Exit;
  end;
  SaveDiagDump('sf_fid.bin', Resp);

  // Response: byte[0] = Flash CE count, banks are 32 records of 8 bytes at +4.
  SetLength(ARes.Banks, 0);
  for I := 0 to 31 do
  begin
    Offset := 4 + I * 8;
    if Offset + 8 > Length(Resp) then
      Break;
    if Resp[Offset] = 0 then
      Continue;
    SetLength(ARes.Banks, Length(ARes.Banks) + 1);
    ARes.Banks[High(ARes.Banks)] := Copy(Resp, Offset, 8);
  end;
  if Length(ARes.Banks) = 0 then
  begin
    ARes.Error := 'SandForce: Flash ID не найден в ответе контроллера';
    Exit;
  end;
  ARes.ControllerName := SandforceControllerName(BufE1);
  Result := True;
end;

// ===========================================================================
// Fallback: some controllers embed NAND Flash ID in ATA IDENTIFY bytes 0x127..0x12E
// ===========================================================================
function TryFlashIdFromAtaIdentify(Dev: TStorageDevice; out ARes: TSataFlashResult): Boolean;
var
  Data, Bank: TBytes;
  TF: TAtaTaskfile;
  Err: string;
begin
  Result := False;
  ARes := Default(TSataFlashResult);
  TF := MakeAtaTaskfile($EC, 0, 1, 0, 0, 0, $E0);
  if not Dev.AtaPassThrough(TF, nil, 512, Data, Err) then
    Exit;
  if Length(Data) < $127 + 8 then
    Exit;
  Bank := Copy(Data, $127, 8);
  if IsBankEmpty(Bank) or (not IsKnownMfrId(Bank[0])) then
    Exit;
  ARes.Family := '';
  ARes.ControllerName := 'SATA (из ATA IDENTIFY)';
  SetLength(ARes.Banks, 1);
  ARes.Banks[0] := Bank;
  Result := True;
end;

// ===========================================================================
// Phison PS3111 (S11) VUC flash ID
// ===========================================================================
type
  TS11SysInfo = record
    Valid: Boolean;
    VucMode: Byte;
    VucKey: Word;
    CeCount: Integer;
    ChannelCount: Integer;
    CeBitmap: UInt64;
    FirmwareVersion: string;
    FirmwareDate: string;
    ProtectedMode: Boolean;
    FwUpdateCount: Word;
    SuUpdateCount: Word;
  end;

function PhisonSetApKey(Dev: TStorageDevice; out AError: string): Boolean;
var
  TF: TAtaTaskfile;
  Dummy: TBytes;
begin
  TF := MakeAtaTaskfile($E0, 0, $6F, $FE, $EF, $FA, 0);
  Result := Dev.ScsiAtaPassThrough16(SAT_PROTO_NON_DATA, TF, nil, 0, Dummy, AError);
end;

function PhisonVucRead(Dev: TStorageDevice; AFeature: Byte; ADataLen, ALba: Cardinal;
  out AData: TBytes; out AError: string): Boolean;
var
  TF: TAtaTaskfile;
  Blocks: Byte;
begin
  Result := False;
  SetLength(AData, 0);
  if not PhisonSetApKey(Dev, AError) then
    Exit;
  Blocks := Byte((ADataLen + 511) div 512);
  if Blocks = 0 then
    Blocks := 1;
  TF := MakeAtaTaskfile($21, AFeature, Blocks, Byte(ALba and $FF), Byte((ALba shr 8) and $FF),
    Byte((ALba shr 16) and $FF), 0);
  Result := Dev.ScsiAtaPassThrough16(SAT_PROTO_PIO_IN, TF, nil, ADataLen, AData, AError);
end;

function ParseS11SysInfo(const AData: TBytes): TS11SysInfo;
var
  SramRaw: Byte;
begin
  Result := Default(TS11SysInfo);
  if Length(AData) < 512 then
    Exit;
  Result.CeCount := AData[0];
  Result.ChannelCount := AData[2];
  SramRaw := AData[3];
  Result.CeBitmap := Le64(AData, 328);
  Result.FirmwareVersion := AsciiTrim(AData, 344, 8);
  Result.FirmwareDate := AsciiTrim(AData, 352, 9);
  Result.VucKey := (Word(AData[424]) shl 8) or Word(AData[425]);
  Result.VucMode := AData[426];
  Result.ProtectedMode := AData[247] <> 0;
  Result.FwUpdateCount := Le16(AData, 248);
  Result.SuUpdateCount := Le16(AData, 250);
  // Sanity checks (as in psychite): S11 has 2 channels, <=16 CE, 32 MiB SRAM (raw 5)
  Result.Valid := (Result.CeCount >= 1) and (Result.CeCount <= 16) and
    (Result.ChannelCount = 2) and (SramRaw = 5);
end;

function TryPhisonS11SystemInfo(Dev: TStorageDevice; out AInfo: TS11SysInfo; out AError: string): Boolean;
var
  Data: TBytes;
begin
  AInfo := Default(TS11SysInfo);
  AError := '';
  if not PhisonVucRead(Dev, $13, 512, 0, Data, AError) then
    Exit(False);
  AInfo := ParseS11SysInfo(Data);
  if not AInfo.Valid then
  begin
    AError := 'VUC System Info не похож на Phison S11';
    Exit(False);
  end;
  Result := True;
end;

function ReadPhisonSataFlashId(Dev: TStorageDevice; out ARes: TSataFlashResult): Boolean;
var
  Info: TS11SysInfo;
  Err, ModeText: string;
  CeAddr: array[0..15] of Integer;
  AddrCount, I, Bit, Offset: Integer;
  Offsets: array[0..15] of Integer;
  DataLen, LastOffset: Integer;
  Data, Bank: TBytes;
  Mask: UInt64;
begin
  Result := False;
  ARes := Default(TSataFlashResult);
  ARes.Family := 'phison';
  if not TryPhisonS11SystemInfo(Dev, Info, Err) then
  begin
    ARes.Error := 'Phison S11: ' + Err;
    Exit;
  end;
  ARes.ControllerName := 'Phison PS3111 (S11)';
  if Info.VucMode = 1 then
  begin
    ARes.Error := Format('Phison S11: VUC заблокирован (mode=1, key=%d). Разблокировка в безопасном режиме не выполняется.', [Info.VucKey]);
    Exit;
  end;
  case Info.VucMode of
    2: ModeText := 'engineering';
    3: ModeText := 'unlocked';
    4: ModeText := 'no lock';
  else
    ModeText := Format('mode=%d', [Info.VucMode]);
  end;
  ARes.ControllerName := Format('Phison PS3111 (S11, %s)', [ModeText]);

  if Info.CeCount = 0 then
  begin
    ARes.Error := 'Phison S11: контроллер сообщил 0 CE';
    Exit;
  end;

  AddrCount := 0;
  Mask := Info.CeBitmap;
  for Bit := 0 to 63 do
  begin
    if (Mask and (UInt64(1) shl Bit)) <> 0 then
    begin
      if AddrCount > High(CeAddr) then
        Break;
      CeAddr[AddrCount] := Bit;
      Inc(AddrCount);
    end;
  end;
  if AddrCount <> Info.CeCount then
  begin
    ARes.Error := Format('Phison S11: некорректная CE bitmap (0x%x, CE=%d)', [Info.CeBitmap, Info.CeCount]);
    Exit;
  end;

  for I := 0 to AddrCount - 1 do
    Offsets[I] := CeAddr[I] * 8;
  LastOffset := Offsets[AddrCount - 1] + 8;
  DataLen := LastOffset;
  if not PhisonVucRead(Dev, $15, DataLen, 0, Data, Err) then
  begin
    ARes.Error := 'Phison S11 Flash ID All: ' + Err;
    Exit;
  end;
  if Length(Data) < LastOffset then
  begin
    ARes.Error := 'Phison S11 Flash ID All: короткий ответ';
    Exit;
  end;

  SetLength(ARes.Banks, 0);
  for I := 0 to AddrCount - 1 do
  begin
    Offset := Offsets[I];
    Bank := Copy(Data, Offset, 8);
    if Length(Bank) < 8 then
      SetLength(Bank, 8);
    SetLength(ARes.Banks, Length(ARes.Banks) + 1);
    ARes.Banks[High(ARes.Banks)] := Bank;
  end;
  Result := True;
end;

end.
