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
    Detected: Boolean;
    NeedsUnlock: Boolean;
    Banks: TArray<TBytes>;
    Error: string;
  end;

function IsPhisonS17Firmware(const AFirmware: string): Boolean;
function DetectUnsupportedSataController(const AModel, AFirmware: string;
  ASizeBytes: Int64; out AName, AMessage: string): Boolean;
function ReadSmiSataFlashId(Dev: TStorageDevice; out ARes: TSataFlashResult): Boolean;
function ReadMaxioSataFlashId(Dev: TStorageDevice; out ARes: TSataFlashResult): Boolean;
function ReadPhisonSataFlashId(Dev: TStorageDevice; AAllowS17Unlock: Boolean;
  out ARes: TSataFlashResult): Boolean;
function ReadYeestorSataFlashId(Dev: TStorageDevice; out ARes: TSataFlashResult): Boolean;
function ReadRealtekSataFlashId(Dev: TStorageDevice; out ARes: TSataFlashResult): Boolean;
function ReadSandforceSataFlashId(Dev: TStorageDevice; out ARes: TSataFlashResult): Boolean;
function BuildSandforceUnlockPacket(const ALogE1: TBytes; out AKeyName: string): TBytes;
function SandforceControllerName(const ALogE1: TBytes): string;
function TryFlashIdFromAtaIdentify(Dev: TStorageDevice; out ARes: TSataFlashResult): Boolean;
function SataFamilyDisplay(const AFamily: string): string;

implementation

uses
  System.IOUtils, System.StrUtils, SSD.FlashId.Common, SSD.Utils, SSD.WinApi,
  SSD.Crypto.Aes, SSD.PhisonS17, SSD.S17Keys, SSD.I18n;

function IsPhisonS17Firmware(const AFirmware: string): Boolean;
var
  Fw: string;
begin
  Fw := UpperCase(Trim(AFirmware));
  Result := (Length(Fw) >= 2) and (Copy(Fw, 1, 2) = 'SH');
end;

function DetectUnsupportedSataController(const AModel, AFirmware: string;
  ASizeBytes: Int64; out AName, AMessage: string): Boolean;
var
  M: string;
begin
  Result := False;
  AName := '';
  AMessage := '';
  M := UpperCase(Trim(AModel));
  // Phison PS3117 (S17) обрабатывается в ReadPhisonS17FlashId и здесь
  // не относится к неподдерживаемым контроллерам.
  // SanDisk Ultra II (Marvell 88SS9190 / 88SS9189 с фирменной прошивкой SanDisk).
  // Flash ID не доступен через публичный протокол только для чтения.
  if M.StartsWith('SANDISK ULTRA II') then
  begin
    if ASizeBytes <= Int64(256) * 1024 * 1024 * 1024 then
      AName := 'Marvell 88SS9190 (SanDisk Ultra II, custom firmware)'
    else
      AName := 'Marvell 88SS9189 (SanDisk Ultra II, custom firmware)';
    AMessage := Localize('Flash ID не поддерживается: проприетарный контроллер Marvell/SanDisk (',
      'Flash ID is not supported: proprietary Marvell/SanDisk controller (') + AName + ').';
    Exit(True);
  end;

  // Samsung использует собственный контроллер во всех SATA SSD: команды
  // сторонних производителей заведомо не поддерживаются, поэтому не шлём их.
  if (Pos('SAMSUNG', M) > 0) or M.StartsWith('MZ') then
  begin
    AName := 'Samsung';
    AMessage := Localize('Flash ID не поддерживается: проприетарный контроллер Samsung.',
      'Flash ID is not supported: proprietary Samsung controller.');
    Exit(True);
  end;

  // Остальные SSD WD/SanDisk также используют закрытые контроллеры
  // (Marvell/SanDisk или собственные WD); пропускаем их без vendor-команд.
  if M.StartsWith('SANDISK') or M.StartsWith('SDSSD') or
    M.StartsWith('WD ') or M.StartsWith('WDC') or M.StartsWith('WDS') or
    M.StartsWith('WD_') or M.StartsWith('WESTERN DIGITAL') then
  begin
    AName := 'WD/SanDisk';
    AMessage := Localize('Flash ID не поддерживается: проприетарный контроллер WD/SanDisk.',
      'Flash ID is not supported: proprietary WD/SanDisk controller.');
    Exit(True);
  end;

  // SK hynix также использует собственные контроллеры в SATA SSD.
  if (Pos('SK HYNIX', M) > 0) or (Pos('SK_HYNIX', M) > 0) or
    (Pos('SKHYNIX', M) > 0) or M.StartsWith('SHGS3') or M.StartsWith('SHSS') then
  begin
    AName := 'SK hynix';
    AMessage := Localize('Flash ID не поддерживается: проприетарный контроллер SK hynix.',
      'Flash ID is not supported: proprietary SK hynix controller.');
    Exit(True);
  end;
end;

function LooksLikeSmiModel(const AModel: string): Boolean;
var
  M: string;
begin
  M := UpperCase(Trim(AModel));
  Result := (Pos('BX500', M) > 0) or (Pos('ADATA SU', M) > 0) or
    (Pos('SU650', M) > 0) or (Pos('SU630', M) > 0) or
    (Pos('SU800', M) > 0) or (Pos('SU700', M) > 0);
end;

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
  SmiHint: string;
  SmiPotential: Boolean;
  MagicPre: TBytes;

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
  MagicPre := nil;
  if Dev.AtaPassThrough(MakeAtaTaskfile($20, 0, 1, $AA, $55, 0, $E0),
    nil, 512, Magic, Err) then
    MagicPre := Copy(Magic, 0, Length(Magic));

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
  SmiHint := DetectControllerHint(Magic);
  SmiPotential := (SmiHint <> '') or LooksLikeSmiModel(Dev.Info.Model);
  if SmiPotential then
  begin
    if Length(MagicPre) > 0 then
      SaveDiagDump('smi_magic_pre.bin', MagicPre);
    if Length(Magic) > 0 then
      SaveDiagDump('smi_magic.bin', Magic);
  end;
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
  // Никогда не отправляем WRITE SECTORS для SMI mailbox неопознанному диску:
  // на не-SMI контроллере это перезаписало бы обычный сектор диска.
  if MagicOk and SmiPotential then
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
          ARes.ControllerName := SmiHint + ' (vendor mailbox)';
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
  ARes.Error := Localize('SMI SATA: Flash ID не найден в ответах контроллера',
    'SMI SATA: Flash ID was not found in controller responses') + Details + MagicDetails;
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
  AError := Localize('ответ контроллера пуст (команды JMicron/Maxio не поддерживаются)',
    'controller response is empty (JMicron/Maxio commands are not supported)');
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
    ARes.Error := Localize('JM/Maxio: контроллер не распознан в ответе прошивки',
      'JM/Maxio: controller not recognized in the firmware response');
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
    ARes.Error := Format(Localize(
      'Контроллер %s определён, но чтение Flash ID по каналам поддержано только для MAS0902/MAS1102',
      'Controller %s detected, but per-channel Flash ID reading is supported only for MAS0902/MAS1102'),
      [CtrlName]);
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
  ARes.Error := Localize('Yeestor/SiliconGo: Flash ID не найден в vendor-ответах',
    'Yeestor/SiliconGo: Flash ID was not found in vendor responses');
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
  ARes.Error := Localize('Realtek SATA: Flash ID не найден в ответах контроллера',
    'Realtek SATA: Flash ID was not found in controller responses');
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
    AError := Localize('размер блока должен быть 512 байт', 'block size must be 512 bytes');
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
    ARes.Error := Localize('SandForce: пустой ответ журнала 0xE1 (нет ответа на vendor-команду)',
      'SandForce: empty log 0xE1 response (no response to the vendor command)');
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
      ARes.Error := Localize('SandForce: не удалось сформировать пакет разблокировки',
        'SandForce: failed to build the unlock packet');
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
      ARes.Error := Format(Localize('SandForce: не удалось разблокировать накопитель (ключ %s)',
        'SandForce: failed to unlock the drive (key %s)'), [KeyName]);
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
    ARes.Error := Localize('SandForce: пустой ответ Flash ID', 'SandForce: empty Flash ID response');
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
    ARes.Error := Localize('SandForce: Flash ID не найден в ответе контроллера',
      'SandForce: Flash ID was not found in the controller response');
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
  ARes.ControllerName := Localize('SATA (из ATA IDENTIFY)', 'SATA (from ATA IDENTIFY)');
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

function PhisonSetApKey(Dev: TStorageDevice; APreferAta: Boolean;
  out AError: string): Boolean;
var
  TF: TAtaTaskfile;
  Dummy: TBytes;
  ErrAta, ErrScsi: string;
begin
  TF := MakeAtaTaskfile($E0, 0, $6F, $FE, $EF, $FA, 0);
  ErrAta := '';
  ErrScsi := '';
  AError := '';

  if APreferAta then
  begin
    Result := Dev.AtaPassThrough(TF, nil, 0, Dummy, ErrAta);
    if Result then
      Exit;
    Result := Dev.ScsiAtaPassThrough16(SAT_PROTO_NON_DATA, TF, nil, 0, Dummy, ErrScsi);
    if Result then
      Exit;
    AError := 'ATA: ' + ErrAta + '; SCSI: ' + ErrScsi;
    Exit;
  end;

  // Обычный путь (как в 1.1.3): SCSI ATA PASS-THROUGH(16) корректно
  // работает с VUC Phison S11. ATA-путь остаётся резервным для драйверов,
  // которые отклоняют SCSI pass-through.
  Result := Dev.ScsiAtaPassThrough16(SAT_PROTO_NON_DATA, TF, nil, 0, Dummy, ErrScsi);
  if Result then
    Exit;
  Result := Dev.AtaPassThrough(TF, nil, 0, Dummy, ErrAta);
  if not Result then
    AError := 'SCSI: ' + ErrScsi + '; ATA: ' + ErrAta;
end;

function PhisonVucReadTransport(Dev: TStorageDevice; AFeature: Byte;
  ADataLen, ALba: Cardinal; APreferAta: Boolean; out AData: TBytes;
  out AError: string): Boolean;
var
  TF: TAtaTaskfile;
  Blocks: Byte;
  ErrAta, ErrScsi, ErrKey: string;
begin
  Result := False;
  SetLength(AData, 0);
  ErrAta := '';
  ErrScsi := '';
  ErrKey := '';
  Blocks := Byte((ADataLen + 511) div 512);
  if Blocks = 0 then
    Blocks := 1;
  TF := MakeAtaTaskfile($21, AFeature, Blocks, Byte(ALba and $FF), Byte((ALba shr 8) and $FF),
    Byte((ALba shr 16) and $FF), 0);

  if APreferAta then
  begin
    // Ветка для дисков/драйверов, где SCSI-транспорт отклоняется или
    // возвращает недостоверные данные: сначала IOCTL_ATA_PASS_THROUGH.
    if PhisonSetApKey(Dev, True, ErrKey) and
      Dev.AtaPassThrough(TF, nil, ADataLen, AData, ErrAta) then
    begin
      AError := '';
      Result := True;
      Exit;
    end;
    if PhisonSetApKey(Dev, True, ErrKey) and
      Dev.ScsiAtaPassThrough16(SAT_PROTO_PIO_IN, TF, nil, ADataLen, AData, ErrScsi) then
    begin
      AError := '';
      Result := True;
      Exit;
    end;
    AError := 'ATA: ' + ErrAta + '; SCSI: ' + ErrScsi;
    if ErrKey <> '' then
      AError := AError + '; AP-key: ' + ErrKey;
    Exit;
  end;

  // Основной путь (как в 1.1.3): SCSI ATA PASS-THROUGH(16). На части
  // драйверов IOCTL_ATA_PASS_THROUGH для команд VUC возвращает успех,
  // но буфер с мусором, поэтому он здесь только резервный.
  if PhisonSetApKey(Dev, False, ErrKey) and
    Dev.ScsiAtaPassThrough16(SAT_PROTO_PIO_IN, TF, nil, ADataLen, AData, ErrScsi) then
  begin
    AError := '';
    Result := True;
    Exit;
  end;
  if PhisonSetApKey(Dev, False, ErrKey) and
    Dev.AtaPassThrough(TF, nil, ADataLen, AData, ErrAta) then
  begin
    AError := '';
    Result := True;
    Exit;
  end;
  AError := 'SCSI: ' + ErrScsi + '; ATA: ' + ErrAta;
  if ErrKey <> '' then
    AError := AError + '; AP-key: ' + ErrKey;
end;

function CountKnownPhisonBanks(const AData: TBytes;
  const AOffsets: array of Integer; ACount: Integer): Integer;
var
  I, Offset: Integer;
begin
  Result := 0;
  for I := 0 to ACount - 1 do
  begin
    Offset := AOffsets[I];
    if (Offset >= 0) and (Offset < Length(AData)) and IsKnownMfrId(AData[Offset]) then
      Inc(Result);
  end;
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
  Data, AtaData: TBytes;
  AtaError: string;
begin
  AInfo := Default(TS11SysInfo);
  AError := '';
  if not PhisonVucReadTransport(Dev, $13, 512, 0, False, Data, AError) then
  begin
    SaveDiagText('phison_s11.log', 'VUC System Info read failed: ' + AError + sLineBreak);
    Exit(False);
  end;
  AInfo := ParseS11SysInfo(Data);
  if not AInfo.Valid then
  begin
    // SCSI-транспорт мог вернуть статус успеха без корректных данных VUC —
    // пробуем ATA-транспорт, как в ветке 1.1.4.
    if PhisonVucReadTransport(Dev, $13, 512, 0, True, AtaData, AtaError) then
    begin
      Data := AtaData;
      AInfo := ParseS11SysInfo(Data);
    end;
  end;
  SaveDiagDump('phison_s11_sysinfo.bin', Data);
  if not AInfo.Valid then
  begin
    if Length(Data) >= 4 then
      AError := Format(Localize('VUC System Info не похож на Phison S11 (CE=%d, channels=%d, sram_raw=%d)',
        'VUC System Info does not look like Phison S11 (CE=%d, channels=%d, sram_raw=%d)'),
        [AInfo.CeCount, AInfo.ChannelCount, Data[3]])
    else
      AError := Localize('VUC System Info не похож на Phison S11',
        'VUC System Info does not look like Phison S11');
    SaveDiagText('phison_s11.log', 'VUC System Info invalid: ' + AError + sLineBreak);
    Exit(False);
  end;
  Result := True;
end;

// ===========================================================================
// Phison PS3117 (S17): VUC Flash ID с явной поддержкой разблокировки ATA/VUC
// ===========================================================================
function S17MakeSecurityCdb(AOpcode: Byte; ASpCode: Word; ALength: Cardinal): TBytes;
begin
  SetLength(Result, 16);
  FillChar(Result[0], 16, 0);
  Result[0] := AOpcode;
  Result[1] := $FE;
  Result[2] := Byte(ASpCode shr 8);
  Result[3] := Byte(ASpCode and $FF);
  Result[6] := Byte((ALength shr 24) and $FF);
  Result[7] := Byte((ALength shr 16) and $FF);
  Result[8] := Byte((ALength shr 8) and $FF);
  Result[9] := Byte(ALength and $FF);
end;

// Нативный ATA-транспорт VUC Phison S12/S17 (как в VLO phison_s12_flash_id):
// AP-key выставляется ATA 0xE0, затем команды 0x31/0x21 с Feature F1..F4.
const
  S17_ATA_DEVICE = $A0;
  S17_ATA_APKEY_DEVICE = $AF;
  S17_ATA_FEAT_DESC = $F1;
  S17_ATA_FEAT_WRITE = $F2;
  S17_ATA_FEAT_READ = $F3;
  S17_ATA_FEAT_STATUS = $F4;

function S17CheckVucStatus(const AStatus: TBytes; out AError: string): Boolean;
var
  Code, SubCode: Byte;
begin
  Result := False;
  AError := '';
  if not S17ParseVucStatus(AStatus, Code, SubCode) then
  begin
    AError := 'VUC status reply is too short';
    Exit;
  end;
  if not S17IsAcceptedStatus(Code, SubCode) then
  begin
    AError := Format('VUC status rejected: code=0x%.2X sub=%d', [Code, SubCode]);
    Exit;
  end;
  Result := True;
end;

function S17AtaApKey(Dev: TStorageDevice; out AError: string): Boolean;
var
  TF: TAtaTaskfile;
  Dummy: TBytes;
begin
  AError := '';
  TF := MakeAtaTaskfile($E0, $00, $6F, $FE, $EF, $FA, S17_ATA_APKEY_DEVICE);
  Result := Dev.AtaPassThrough(TF, nil, 0, Dummy, AError);
  if not Result then
    AError := 'AP-key: ' + AError;
end;

function S17AtaSendDescriptor(Dev: TStorageDevice; const ADescriptor: TBytes;
  out AError: string): Boolean;
var
  TF: TAtaTaskfile;
  Buf, Dummy: TBytes;
begin
  Result := False;
  AError := '';
  if Length(ADescriptor) <> S17_DESC_SIZE then
  begin
    AError := 'ATA: S17 descriptor has invalid size';
    Exit;
  end;
  SetLength(Buf, 512);
  FillChar(Buf[0], 512, 0);
  Move(ADescriptor[0], Buf[0], S17_DESC_SIZE);
  if not S17AtaApKey(Dev, AError) then
    Exit;
  TF := MakeAtaTaskfile($31, S17_ATA_FEAT_DESC, 1, 0, 0, 0, S17_ATA_DEVICE);
  Result := Dev.AtaPassThrough(TF, Buf, 0, Dummy, AError);
  if not Result then
    AError := 'ATA descriptor write: ' + AError;
end;

function S17AtaReadSectors(Dev: TStorageDevice; ASectors: Integer;
  out AData: TBytes; out AError: string): Boolean;
var
  TF: TAtaTaskfile;
begin
  Result := False;
  SetLength(AData, 0);
  AError := '';
  if (ASectors <= 0) or (ASectors > 255) then
  begin
    AError := Format('ATA: invalid sector count %d', [ASectors]);
    Exit;
  end;
  if not S17AtaApKey(Dev, AError) then
    Exit;
  TF := MakeAtaTaskfile($21, S17_ATA_FEAT_READ, Byte(ASectors), 0, 0, 0, S17_ATA_DEVICE);
  Result := Dev.AtaPassThrough(TF, nil, Cardinal(ASectors) * 512, AData, AError);
  if not Result then
    AError := Format('ATA VUC read %d sector(s): %s', [ASectors, AError]);
end;

function S17AtaWriteSectors(Dev: TStorageDevice; const AData: TBytes;
  out AError: string): Boolean;
var
  TF: TAtaTaskfile;
  Buf, Dummy: TBytes;
  Sectors: Integer;
begin
  Result := False;
  AError := '';
  if Length(AData) = 0 then
  begin
    AError := 'ATA: empty VUC write data';
    Exit;
  end;
  Sectors := (Length(AData) + 511) div 512;
  if Sectors > 255 then
  begin
    AError := Format('ATA: VUC write too large (%d bytes)', [Length(AData)]);
    Exit;
  end;
  SetLength(Buf, Sectors * 512);
  FillChar(Buf[0], Length(Buf), 0);
  Move(AData[0], Buf[0], Length(AData));
  if not S17AtaApKey(Dev, AError) then
    Exit;
  TF := MakeAtaTaskfile($31, S17_ATA_FEAT_WRITE, Byte(Sectors), 0, 0, 0, S17_ATA_DEVICE);
  Result := Dev.AtaPassThrough(TF, Buf, 0, Dummy, AError);
  if not Result then
    AError := Format('ATA VUC write %d sector(s): %s', [Sectors, AError]);
end;

function S17AtaReadStatus(Dev: TStorageDevice; out AStatus: TBytes;
  out AError: string): Boolean;
var
  TF: TAtaTaskfile;
begin
  Result := False;
  SetLength(AStatus, 0);
  AError := '';
  if not S17AtaApKey(Dev, AError) then
    Exit;
  TF := MakeAtaTaskfile($21, S17_ATA_FEAT_STATUS, 1, 0, 0, 0, S17_ATA_DEVICE);
  Result := Dev.AtaPassThrough(TF, nil, 512, AStatus, AError);
  if not Result then
    AError := 'ATA VUC status read: ' + AError;
end;

function S17AtaVucRead(Dev: TStorageDevice; const ADescriptor: TBytes;
  AByteLen: Cardinal; out AData: TBytes; out AError: string): Boolean;
var
  Sectors: Integer;
  Raw, Status: TBytes;
  Err: string;
begin
  Result := False;
  SetLength(AData, 0);
  AError := '';
  if not S17AtaSendDescriptor(Dev, ADescriptor, Err) then
  begin
    AError := Err;
    Exit;
  end;
  Sectors := (Integer(AByteLen) + 511) div 512;
  if Sectors <= 0 then
    Sectors := 1;
  if not S17AtaReadSectors(Dev, Sectors, Raw, Err) then
  begin
    AError := Err;
    Exit;
  end;
  if not S17AtaReadStatus(Dev, Status, Err) then
  begin
    AError := Err;
    Exit;
  end;
  // VLO phison_s12_flash_id не разбирает содержимое F4-статуса, а проверяет
  // только успешность ATA-команды; сохраняем ответ для диагностики.
  SaveDiagDump('s17_ata_status.bin', Status);
  SetLength(AData, Integer(AByteLen));
  if AByteLen > 0 then
    Move(Raw[0], AData[0], Integer(AByteLen));
  Result := True;
end;

function S17AtaVucWriteBody(Dev: TStorageDevice; const AData: TBytes;
  out AError: string): Boolean;
var
  Status: TBytes;
  Err: string;
begin
  Result := False;
  AError := '';
  if not S17AtaWriteSectors(Dev, AData, Err) then
  begin
    AError := Err;
    Exit;
  end;
  if not S17AtaReadStatus(Dev, Status, Err) then
  begin
    AError := Err;
    Exit;
  end;
  SaveDiagDump('s17_ata_status.bin', Status);
  Result := True;
end;

function S17ScsiSendDescriptor(Dev: TStorageDevice; const ADescriptor: TBytes;
  out AError: string): Boolean;
var
  Cdb, Dummy: TBytes;
  Err: string;
begin
  Result := False;
  AError := '';
  if Length(ADescriptor) <> S17_DESC_SIZE then
  begin
    AError := 'SCSI: S17 descriptor has invalid size';
    Exit;
  end;
  Cdb := S17MakeSecurityCdb($B5, $00C0, 64);
  if not Dev.ScsiPassThrough(Cdb, ADescriptor, 0, Dummy, Err) then
  begin
    AError := 'VUC descriptor send: ' + Err;
    Exit;
  end;
  Result := True;
end;

function S17ScsiReadVucStatus(Dev: TStorageDevice; out AError: string): Boolean;
var
  Cdb, Status: TBytes;
  Err: string;
begin
  Result := False;
  AError := '';
  Cdb := S17MakeSecurityCdb($A2, $00C3, 16);
  if not Dev.ScsiPassThrough(Cdb, nil, 16, Status, Err) then
  begin
    AError := 'VUC status read: ' + Err;
    Exit;
  end;
  if not S17CheckVucStatus(Status, AError) then
    Exit;
  Result := True;
end;

function S17ScsiVucRead(Dev: TStorageDevice; AOpcode: Byte;
  const ADescriptor: TBytes; AByteLen: Cardinal; out AData: TBytes;
  out AError: string): Boolean;
var
  Cdb: TBytes;
  Err: string;
begin
  Result := False;
  SetLength(AData, 0);
  AError := '';
  if not S17ScsiSendDescriptor(Dev, ADescriptor, Err) then
  begin
    AError := Err;
    Exit;
  end;
  Cdb := S17MakeSecurityCdb($A2, $00C2, AByteLen);
  if not Dev.ScsiPassThrough(Cdb, nil, AByteLen, AData, Err) then
  begin
    AError := Format('VUC 0x%.2X data read: %s', [AOpcode, Err]);
    Exit;
  end;
  if not S17ScsiReadVucStatus(Dev, Err) then
  begin
    AError := Format('VUC 0x%.2X: %s', [AOpcode, Err]);
    Exit;
  end;
  if Length(AData) <> Integer(AByteLen) then
  begin
    AError := Format('VUC 0x%.2X: short reply (%d of %d bytes)',
      [AOpcode, Length(AData), AByteLen]);
    Exit;
  end;
  Result := True;
end;

function S17ScsiVucWrite(Dev: TStorageDevice; AOpcode: Byte;
  const ADescriptor: TBytes; const AData: TBytes; out AError: string): Boolean;
var
  Cdb, Dummy: TBytes;
  Err: string;
begin
  Result := False;
  AError := '';
  if not S17ScsiSendDescriptor(Dev, ADescriptor, Err) then
  begin
    AError := Err;
    Exit;
  end;
  Cdb := S17MakeSecurityCdb($B5, $00C1, Length(AData));
  if not Dev.ScsiPassThrough(Cdb, AData, 0, Dummy, Err) then
  begin
    AError := Format('VUC 0x%.2X data write: %s', [AOpcode, Err]);
    Exit;
  end;
  if not S17ScsiReadVucStatus(Dev, Err) then
  begin
    AError := Format('VUC 0x%.2X: %s', [AOpcode, Err]);
    Exit;
  end;
  Result := True;
end;

function S17ScsiVucNoData(Dev: TStorageDevice; AOpcode: Byte;
  const ADescriptor: TBytes; out AError: string): Boolean;
var
  Cdb, Zero, Dummy: TBytes;
  Err: string;
begin
  Result := False;
  AError := '';
  if not S17ScsiSendDescriptor(Dev, ADescriptor, Err) then
  begin
    AError := Err;
    Exit;
  end;
  // Для D0 no-data команд VLO отправляет один нулевой 512-байтовый сектор.
  SetLength(Zero, 512);
  FillChar(Zero[0], 512, 0);
  Cdb := S17MakeSecurityCdb($B5, $00C1, 512);
  if not Dev.ScsiPassThrough(Cdb, Zero, 0, Dummy, Err) then
  begin
    AError := Format('VUC 0x%.2X zero sector write: %s', [AOpcode, Err]);
    Exit;
  end;
  if not S17ScsiReadVucStatus(Dev, Err) then
  begin
    AError := Format('VUC 0x%.2X: %s', [AOpcode, Err]);
    Exit;
  end;
  Result := True;
end;

function S17VucRead(Dev: TStorageDevice; AOpcode: Byte; AByteLen: Cardinal;
  AExtra34: Cardinal; const ASessionKey: TBytes; out AData: TBytes;
  out AError: string): Boolean;
var
  Desc: TBytes;
  AtaErr, ScsiErr: string;
begin
  Result := False;
  SetLength(AData, 0);
  AError := '';
  Desc := S17BuildVucDescriptor(AOpcode, S17_DESC_READ, AByteLen, AExtra34, 0);
  if Length(ASessionKey) = 32 then
    Desc := S17TransformVucDescriptor(Desc, ASessionKey);
  SaveDiagDump(Format('s17_desc_%.2x.bin', [AOpcode]), Desc);

  // Сначала нативный ATA VUC: на многих SATA-драйверах Windows SCSI
  // pass-through отклоняется с ERROR_INVALID_FUNCTION (1).
  if S17AtaVucRead(Dev, Desc, AByteLen, AData, AtaErr) then
  begin
    Result := True;
    Exit;
  end;

  // Резервный путь — SCSI security protocol pass-through.
  if S17ScsiVucRead(Dev, AOpcode, Desc, AByteLen, AData, ScsiErr) then
  begin
    Result := True;
    Exit;
  end;

  AError := 'ATA: ' + AtaErr + '; SCSI: ' + ScsiErr;
end;

function S17VucWrite(Dev: TStorageDevice; AOpcode: Byte; const AData: TBytes;
  out AError: string): Boolean;
var
  Desc: TBytes;
  AtaErr, ScsiErr: string;
begin
  Result := False;
  AError := '';
  Desc := S17BuildVucDescriptor(AOpcode, S17_DESC_WRITE, Length(AData), 0, 0);
  SaveDiagDump(Format('s17_desc_%.2x.bin', [AOpcode]), Desc);

  // Если ATA-транспорт смог отправить дескриптор, не дублируем запись через SCSI.
  if S17AtaSendDescriptor(Dev, Desc, AtaErr) then
  begin
    if not S17AtaVucWriteBody(Dev, AData, AtaErr) then
    begin
      AError := 'ATA: ' + AtaErr;
      Exit;
    end;
    Result := True;
    Exit;
  end;

  if S17ScsiVucWrite(Dev, AOpcode, Desc, AData, ScsiErr) then
  begin
    Result := True;
    Exit;
  end;

  AError := 'ATA: ' + AtaErr + '; SCSI: ' + ScsiErr;
end;

function S17VucNoData(Dev: TStorageDevice; AOpcode: Byte; out AError: string): Boolean;
var
  Desc, Zero: TBytes;
  AtaErr, ScsiErr: string;
begin
  Result := False;
  AError := '';
  Desc := S17BuildVucDescriptor(AOpcode, S17_DESC_NODATA, 0, 0, 0);
  SaveDiagDump(Format('s17_desc_%.2x.bin', [AOpcode]), Desc);

  // Для D0 no-data команд VLO отправляет один нулевой 512-байтовый сектор.
  SetLength(Zero, 512);
  FillChar(Zero[0], 512, 0);

  if S17AtaSendDescriptor(Dev, Desc, AtaErr) then
  begin
    if not S17AtaVucWriteBody(Dev, Zero, AtaErr) then
    begin
      AError := 'ATA: ' + AtaErr;
      Exit;
    end;
    Result := True;
    Exit;
  end;

  if S17ScsiVucNoData(Dev, AOpcode, Desc, ScsiErr) then
  begin
    Result := True;
    Exit;
  end;

  AError := 'ATA: ' + AtaErr + '; SCSI: ' + ScsiErr;
end;

function S17DlmcEngineeringMode(Dev: TStorageDevice; out AError: string): Boolean;
var
  TF: TAtaTaskfile;
  Payload, Dummy: TBytes;
  Err: string;
begin
  AError := '';
  Payload := S17GetDlmcPayload;
  if Length(Payload) <> 512 then
  begin
    AError := 'invalid DLMC payload';
    Exit(False);
  end;
  TF := MakeAtaTaskfile($92, 3, 1, 0, 0, 0, $A0);
  if not Dev.AtaPassThrough(TF, Payload, 0, Dummy, Err) then
  begin
    AError := 'ATA 0x92 (DLMC engineering mode): ' + Err;
    Exit(False);
  end;
  Result := True;
end;

function ReadPhisonS17FlashId(Dev: TStorageDevice; AAllowUnlock: Boolean;
  out ARes: TSataFlashResult): Boolean;
var
  Err, Log: string;
  Data, Infoblock, FlashInfo, Challenge, Response, Bank, SessionKey: TBytes;
  HandshakeStatus: TBytes;
  SecurityLevel, VucMode: Byte;
  KeyId: Integer;
  I, Offset, BankCount: Integer;
  ReadOnlyRaw: Boolean;

  procedure AddLog(const S: string);
  begin
    Log := Log + FormatDateTime('hh:nn:ss', Now) + ' ' + S + sLineBreak;
  end;

  function ReadSysInfo(const ATag: string; out AInfo: TBytes;
    out AReadErr: string): Boolean;
  begin
    Result := S17VucRead(Dev, S17_OP_SYSINFO, 4096, 0, nil, AInfo, AReadErr);
    AddLog(Format('sysinfo[%s] VUC 0x80: ok=%s len=%d err=%s',
      [ATag, BoolToStr(Result, True), Length(AInfo), AReadErr]));
    if Result then
      SaveDiagDump('s17_sysinfo_' + ATag + '.bin', AInfo);
  end;

begin
  Result := False;
  ARes := Default(TSataFlashResult);
  ARes.Family := 'phison';
  ARes.Detected := True;
  Log := '';
  try
    if not ReadSysInfo('before', Data, Err) then
    begin
      ARes.ControllerName := 'Phison PS3117 (S17)';
      ARes.Error := Localize('Phison S17: не удалось прочитать System Info (VUC 0x80): ',
        'Phison S17: failed to read System Info (VUC 0x80): ') + Err;
      Exit;
    end;
    if Length(Data) < $182 then
    begin
      ARes.ControllerName := 'Phison PS3117 (S17)';
      ARes.Error := Format(Localize('Phison S17: короткий System Info (%d байт).',
        'Phison S17: short System Info (%d bytes).'), [Length(Data)]);
      Exit;
    end;

    SecurityLevel := Data[$179];
    VucMode := Data[$17A];
    KeyId := Integer((Word(Data[$180]) shl 8) or Word(Data[$181]));
    if (KeyId < S17_KEY_ID_MIN) or (KeyId > S17_KEY_ID_VALID_MAX) then
      KeyId := 1;
    AddLog(Format('security_level=%d VucMode=%d key_id=%d', [SecurityLevel, VucMode, KeyId]));

    if (SecurityLevel <> 2) and (SecurityLevel <> 3) then
    begin
      ARes.ControllerName := 'Phison PS3117 (S17)';
      ARes.Error := Format(Localize('Phison S17: неожиданный security_level=%d (ожидается 2 или 3).',
        'Phison S17: unexpected security_level=%d (expected 2 or 3).'), [SecurityLevel]);
      Exit;
    end;

    ReadOnlyRaw := False;
    if VucMode = 4 then
    begin
      ARes.ControllerName := 'Phison PS3117 (S17, no lock)';
      AddLog('VucMode=4: no lock, reading without handshake');
    end
    else if (VucMode = 3) and not AAllowUnlock then
    begin
      // Контроллер уже разблокирован, но ключ сессии неизвестен:
      // сначала пробуем read-only чтение без изменения состояния.
      ARes.ControllerName := 'Phison PS3117 (S17, unlocked)';
      AddLog('VucMode=3: unlocked, trying read-only Flash Info without handshake');
      ReadOnlyRaw := True;
    end
    else
    begin
      ARes.ControllerName := 'Phison PS3117 (S17, locked)';
      if not AAllowUnlock then
      begin
        ARes.NeedsUnlock := True;
        ARes.Error := Format(Localize(
          'Phison S17: контроллер заблокирован (VucMode=%d, key=%d). Для чтения Flash ID требуется разблокировка S17 с подтверждением.',
          'Phison S17: the controller is locked (VucMode=%d, key=%d). Reading Flash ID requires a confirmed S17 unlock.'),
          [VucMode, KeyId]);
        AddLog('locked; unlock not permitted in this mode');
        Exit;
      end;

      AddLog('unlock permitted; starting S17 unlock sequence');
      if KeyId > S17_KEY_ID_MAX then
      begin
        ARes.ControllerName := 'Phison PS3117 (S17, locked)';
        ARes.Error := Format(Localize('Phison S17: ключ разблокировки %d не поддерживается.',
          'Phison S17: unlock key %d is not supported.'), [KeyId]);
        AddLog('unsupported key id');
        Exit;
      end;

      if not S17DlmcEngineeringMode(Dev, Err) then
      begin
        ARes.ControllerName := 'Phison PS3117 (S17, locked)';
        ARes.Error := Localize('Phison S17: не удалось включить engineering mode: ',
          'Phison S17: failed to enable engineering mode: ') + Err;
        AddLog('DLMC failed: ' + Err);
        Exit;
      end;
      AddLog('DLMC engineering mode ok');

      if not S17VucNoData(Dev, S17_OP_UNLOCK_START, Err) then
      begin
        ARes.ControllerName := 'Phison PS3117 (S17, locked)';
        ARes.Error := 'Phison S17: unlock start (VUC 0xC4): ' + Err;
        AddLog('C4 failed: ' + Err);
        Exit;
      end;
      AddLog('C4 unlock start ok');

      // После C4 VLO читает служебный ответ handshake (VUC 0xE0, 512 байт)
      // и требует, чтобы байт 3 был равен нулю.
      if not S17VucRead(Dev, $E0, 512, 0, nil, HandshakeStatus, Err) then
      begin
        ARes.ControllerName := 'Phison PS3117 (S17, locked)';
        ARes.Error := 'Phison S17: handshake status (VUC 0xE0): ' + Err;
        AddLog('E0 failed: ' + Err);
        Exit;
      end;
      SaveDiagDump('s17_handshake_status.bin', HandshakeStatus);
      if (Length(HandshakeStatus) < 4) or (HandshakeStatus[3] <> 0) then
      begin
        ARes.ControllerName := 'Phison PS3117 (S17, locked)';
        ARes.Error := Localize('Phison S17: handshake status (VUC 0xE0) содержит ошибку.',
          'Phison S17: handshake status (VUC 0xE0) contains an error.');
        AddLog('E0 status byte[3] is nonzero');
        Exit;
      end;
      AddLog('E0 handshake status ok');

      if not S17VucRead(Dev, S17_OP_UNLOCK_CHALLENGE, 1024, 0, nil, Challenge, Err) then
      begin
        ARes.ControllerName := 'Phison PS3117 (S17, locked)';
        ARes.Error := 'Phison S17: unlock challenge (VUC 0xC5): ' + Err;
        AddLog('C5 failed: ' + Err);
        Exit;
      end;
      SaveDiagDump('s17_challenge.bin', Challenge);
      AddLog(Format('C5 challenge ok (%d bytes)', [Length(Challenge)]));

      if not S17BuildUnlockResponse(Challenge, KeyId, Response, SessionKey) then
      begin
        ARes.ControllerName := 'Phison PS3117 (S17, locked)';
        ARes.Error := Format(Localize(
          'Phison S17: не удалось вычислить ответ на challenge (key=%d; CRC или ключ не совпал).',
          'Phison S17: failed to compute the challenge response (key=%d; CRC or key mismatch).'), [KeyId]);
        AddLog('response generation failed (CRC mismatch or invalid key)');
        Exit;
      end;
      SaveDiagDump('s17_response.bin', Response);
      AddLog('response generated ok');

      if not S17VucWrite(Dev, S17_OP_UNLOCK_RESPONSE, Response, Err) then
      begin
        ARes.ControllerName := 'Phison PS3117 (S17, locked)';
        ARes.Error := 'Phison S17: unlock response (VUC 0xC6): ' + Err;
        AddLog('C6 failed: ' + Err);
        Exit;
      end;
      AddLog('C6 response write ok');

      if not ReadSysInfo('after', Data, Err) then
      begin
        ARes.ControllerName := 'Phison PS3117 (S17, locked)';
        ARes.Error := Localize('Phison S17: не удалось проверить состояние после разблокировки: ',
          'Phison S17: failed to verify the state after unlock: ') + Err;
        Exit;
      end;
      if Length(Data) < $17B then
      begin
        ARes.ControllerName := 'Phison PS3117 (S17, locked)';
        ARes.Error := Localize('Phison S17: короткий System Info после разблокировки.',
          'Phison S17: short System Info after unlock.');
        Exit;
      end;
      VucMode := Data[$17A];
      AddLog(Format('after unlock VucMode=%d', [VucMode]));
      if (VucMode <> 3) and (VucMode <> 4) then
      begin
        ARes.ControllerName := 'Phison PS3117 (S17, locked)';
        ARes.Error := Format(Localize('Phison S17: разблокировка не подтверждена (VucMode=%d).',
          'Phison S17: unlock was not confirmed (VucMode=%d).'), [VucMode]);
        Exit;
      end;
      ARes.ControllerName := 'Phison PS3117 (S17, unlocked)';
      AddLog('controller unlocked successfully');
    end;

    // Сначала читаем infoblock контроллера (VUC 0xB1, 0x1800 байт), как VLO.
    if S17VucRead(Dev, S17_OP_INFOBLOCK, $1800, 0, SessionKey, Infoblock, Err) then
    begin
      SaveDiagDump('s17_infoblock.bin', Infoblock);
      AddLog(Format('VUC 0xB1 infoblock ok (%d bytes)', [Length(Infoblock)]));
    end
    else
      AddLog('VUC 0xB1 infoblock failed: ' + Err);

    if not S17VucRead(Dev, S17_OP_FLASHINFO, 512, 1, SessionKey, FlashInfo, Err) then
    begin
      if ReadOnlyRaw then
      begin
        ARes.NeedsUnlock := True;
        ARes.ControllerName := 'Phison PS3117 (S17, unlocked)';
        ARes.Error := Localize('Phison S17: для чтения Flash ID требуется handshake сессии S17 (VUC 0x90: ',
          'Phison S17: reading Flash ID requires an S17 session handshake (VUC 0x90: ') + Err + ').';
        AddLog('VUC 0x90 failed in read-only mode: ' + Err);
        Exit;
      end;
      ARes.Error := 'Phison S17: Flash Info (VUC 0x90): ' + Err;
      AddLog('VUC 0x90 failed: ' + Err);
      Exit;
    end;
    SaveDiagDump('s17_flashinfo.bin', FlashInfo);
    AddLog(Format('VUC 0x90 flash info ok (%d bytes)', [Length(FlashInfo)]));

    SetLength(ARes.Banks, 0);
    BankCount := Length(FlashInfo) div 8;
    if BankCount > 64 then
      BankCount := 64;
    for I := 0 to BankCount - 1 do
    begin
      Offset := I * 8;
      Bank := Copy(FlashInfo, Offset, 8);
      if Bank[0] = $00 then
        Continue;
      if Bank[0] = $FF then
        Continue;
      SetLength(ARes.Banks, Length(ARes.Banks) + 1);
      ARes.Banks[High(ARes.Banks)] := Bank;
    end;
    AddLog(Format('parsed %d NAND banks', [Length(ARes.Banks)]));
    if Length(ARes.Banks) = 0 then
    begin
      if ReadOnlyRaw then
      begin
        ARes.NeedsUnlock := True;
        ARes.ControllerName := 'Phison PS3117 (S17, unlocked)';
        ARes.Error := Localize(
          'Phison S17: для чтения Flash ID требуется handshake сессии S17 (подтвердите разблокировку).',
          'Phison S17: reading Flash ID requires an S17 session handshake (confirm the unlock).');
        AddLog('no banks in read-only mode; session handshake required');
        Exit;
      end;
      ARes.Error := Localize('Phison S17: Flash ID прочитан, но банки NAND не обнаружены',
        'Phison S17: Flash ID was read, but no NAND banks were detected');
      Exit;
    end;
    Result := True;
  finally
    SaveDiagText('s17_unlock.log', Log);
  end;
end;


function ReadPhisonSataFlashId(Dev: TStorageDevice; AAllowS17Unlock: Boolean;
  out ARes: TSataFlashResult): Boolean;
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
  if IsPhisonS17Firmware(Dev.Info.Firmware) then
  begin
    Result := ReadPhisonS17FlashId(Dev, AAllowS17Unlock, ARes);
    Exit;
  end;
  if not TryPhisonS11SystemInfo(Dev, Info, Err) then
  begin
    ARes.Error := 'Phison S11: ' + Err;
    Exit;
  end;
  ARes.Detected := True;
  ARes.ControllerName := 'Phison PS3111 (S11)';
  if Info.VucMode = 1 then
  begin
    ARes.ControllerName := 'Phison PS3111 (S11, VUC locked)';
    ARes.Error := Format(Localize(
      'Phison S11: VUC заблокирован (mode=1, key=%d). Чтение Flash ID без разблокировки недоступно (безопасный режим).',
      'Phison S11: VUC is locked (mode=1, key=%d). Flash ID reading without unlocking is unavailable (safe mode).'),
      [Info.VucKey]);
    SaveDiagText('phison_s11.log', ARes.Error + sLineBreak);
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
    ARes.Error := Localize('Phison S11: контроллер сообщил 0 CE', 'Phison S11: controller reported 0 CE');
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
    ARes.Error := Format(Localize('Phison S11: некорректная CE bitmap (0x%x, CE=%d)',
      'Phison S11: invalid CE bitmap (0x%x, CE=%d)'), [Info.CeBitmap, Info.CeCount]);
    Exit;
  end;

  for I := 0 to AddrCount - 1 do
    Offsets[I] := CeAddr[I] * 8;
  LastOffset := Offsets[AddrCount - 1] + 8;
  DataLen := LastOffset;
  if not PhisonVucReadTransport(Dev, $15, DataLen, 0, False, Data, Err) then
  begin
    ARes.Error := 'Phison S11 Flash ID All: ' + Err;
    Exit;
  end;
  if Length(Data) < LastOffset then
  begin
    ARes.Error := Localize('Phison S11 Flash ID All: короткий ответ', 'Phison S11 Flash ID All: short response');
    Exit;
  end;

  if CountKnownPhisonBanks(Data, Offsets, AddrCount) = 0 then
  begin
    // SCSI-транспорт вернул успех, но данные не похожи на Flash ID —
    // пробуем ATA-транспорт (ветка 1.1.4) и принимаем только правдоподобный ответ.
    if (not PhisonVucReadTransport(Dev, $15, DataLen, 0, True, Data, Err)) or
      (Length(Data) < LastOffset) or
      (CountKnownPhisonBanks(Data, Offsets, AddrCount) = 0) then
    begin
      SetLength(ARes.Banks, 0);
      ARes.Error := Localize('Phison S11: VUC вернул недостоверный Flash ID (нет известных JEDEC ID)',
        'Phison S11: VUC returned an invalid Flash ID (no known JEDEC IDs)');
      Exit;
    end;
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
