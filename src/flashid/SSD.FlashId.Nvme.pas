unit SSD.FlashId.Nvme;

{ NVMe Flash ID readers: Silicon Motion, Phison, Maxio (MAP).
  Command sequences ported from ssd-flash-id (MIT) and VLO's research. }

interface

uses
  System.SysUtils, SSD.Types, SSD.Platform;

type
  TNvmeFlashResult = record
    Family: string;
    ControllerName: string;
    Banks: TArray<TBytes>;
    Raw: string;
    Error: string;
  end;

function NvmeFamilyDisplay(const AFamily: string): string;
function DetectNvmeFamily(const AInfo: TNvmeIdentifyInfo): string;
function DetectUnsupportedNvmeController(const AInfo: TNvmeIdentifyInfo;
  out AName, AMessage: string): Boolean;
function ReadNvmeFlashId(Dev: TStorageDevice; const AInfo: TNvmeIdentifyInfo;
  const AForceFamily: string; out ARes: TNvmeFlashResult): Boolean;

implementation

uses
  SSD.FlashId.Common, SSD.Utils, SSD.I18n;

procedure PutLe32(var B: TBytes; AOffset: Integer; AValue: Cardinal);
begin
  B[AOffset] := Byte(AValue and $FF);
  B[AOffset + 1] := Byte((AValue shr 8) and $FF);
  B[AOffset + 2] := Byte((AValue shr 16) and $FF);
  B[AOffset + 3] := Byte((AValue shr 24) and $FF);
end;

function BytesContainAscii(const AData: TBytes; const APattern: AnsiString): Boolean;
var
  I, J: Integer;
begin
  Result := False;
  if Length(APattern) = 0 then
    Exit;
  for I := 0 to High(AData) do
  begin
    if AData[I] <> Byte(APattern[1]) then
      Continue;
    if I + Length(APattern) > Length(AData) then
      Exit(False);
    Result := True;
    for J := 1 to Length(APattern) - 1 do
      if AData[I + J] <> Byte(APattern[J + 1]) then
      begin
        Result := False;
        Break;
      end;
    if Result then
      Exit;
  end;
end;

function BytesStartWith(const AData: TBytes; const S: AnsiString): Boolean;
var
  I: Integer;
begin
  Result := Length(AData) >= Length(S);
  if not Result then
    Exit;
  for I := 1 to Length(S) do
    if AData[I - 1] <> Byte(S[I]) then
      Exit(False);
end;

function AsciiFromData(const AData: TBytes; AOffset, AMaxLen: Integer): string;
var
  I: Integer;
  B: Byte;
begin
  Result := '';
  I := AOffset;
  while (I < Length(AData)) and (I < AOffset + AMaxLen) do
  begin
    B := AData[I];
    if B = 0 then
      Break;
    if (B >= 32) and (B < 127) then
      Result := Result + Char(B)
    else
      Result := Result + ' ';
    Inc(I);
  end;
  Result := Result.Trim;
end;

function NvmeFamilyDisplay(const AFamily: string): string;
begin
  if SameText(AFamily, 'smi') then
    Result := 'Silicon Motion'
  else if SameText(AFamily, 'phison') then
    Result := 'Phison'
  else if SameText(AFamily, 'maxio') then
    Result := 'Maxio'
  else if SameText(AFamily, 'realtek') then
    Result := 'Realtek'
  else if SameText(AFamily, 'innogrit') then
    Result := 'Innogrit'
  else if SameText(AFamily, 'marvell') then
    Result := 'Marvell'
  else if SameText(AFamily, 'tenafe') then
    Result := 'Tenafe'
  else
    Result := AFamily;
end;

function NvmeVendorName(AVid, ASsvid: Word): string;
begin
  if (AVid = $15B7) or (ASsvid = $15B7) then
    Result := 'WD/SanDisk'
  else if (AVid = $144D) or (ASsvid = $144D) then
    Result := 'Samsung'
  else if (AVid = $8086) or (ASsvid = $8086) then
    Result := 'Intel'
  else if (AVid = $1C5F) or (ASsvid = $1C5F) then
    Result := 'SK hynix'
  else if (AVid = $1344) or (ASsvid = $1344) then
    Result := 'Micron'
  else if (AVid = $1E0F) or (ASsvid = $1E0F) then
    Result := 'Kioxia'
  else
    Result := '';
end;

function DetectUnsupportedNvmeController(const AInfo: TNvmeIdentifyInfo;
  out AName, AMessage: string): Boolean;
var
  Model: string;
begin
  Result := False;
  AName := '';
  AMessage := '';
  Model := UpperCase(Trim(AInfo.Model));

  // Samsung и WD/SanDisk используют собственные закрытые контроллеры.
  // Определяем их по VID/SSVID и модели до любых vendor-команд.
  if (AInfo.VID = $144D) or (AInfo.SSVID = $144D) or
    (Pos('SAMSUNG', Model) > 0) or Model.StartsWith('MZ') then
  begin
    AName := 'Samsung NVMe';
    AMessage := Localize('Flash ID не поддерживается: проприетарный контроллер Samsung.',
      'Flash ID is not supported: proprietary Samsung controller.');
    Exit(True);
  end;

  if (AInfo.VID = $15B7) or (AInfo.SSVID = $15B7) or
    (Pos('SANDISK', Model) > 0) or Model.StartsWith('WD ') or
    Model.StartsWith('WDC') or Model.StartsWith('WDS') or
    Model.StartsWith('WD_') or Model.StartsWith('WD-') or
    Model.StartsWith('WESTERN DIGITAL') then
  begin
    AName := 'WD/SanDisk NVMe';
    AMessage := Localize('Flash ID не поддерживается: проприетарный контроллер WD/SanDisk.',
      'Flash ID is not supported: proprietary WD/SanDisk controller.');
    Exit(True);
  end;

  // SK hynix: собственные контроллеры Cepheus/Aries и OEM-серии.
  if (AInfo.VID = $1C5F) or (AInfo.SSVID = $1C5F) or
    (Pos('SK HYNIX', Model) > 0) or (Pos('SK_HYNIX', Model) > 0) or
    (Pos('SKHYNIX', Model) > 0) or Model.StartsWith('SHGP3') or
    Model.StartsWith('SHPP4') or Model.StartsWith('SHGS3') or
    Model.StartsWith('SHGT3') or Model.StartsWith('SHBX') or
    Model.StartsWith('SOLIDIGM SSDPFKK') then
  begin
    AName := 'SK hynix NVMe';
    AMessage := Localize('Flash ID не поддерживается: проприетарный контроллер SK hynix.',
      'Flash ID is not supported: proprietary SK hynix controller.');
    Exit(True);
  end;

  // Intel Optane (3D XPoint, не NAND) и серверные NVMe Intel/Solidigm
  // с собственными контроллерами. Потребительские 660p/670p/760p на SMI
  // сюда не попадают.
  if (Pos('OPTANE', Model) > 0) or Model.StartsWith('INTEL SSDPED') or
    Model.StartsWith('INTEL SSDPE2') or Model.StartsWith('INTEL SSDPF2') then
  begin
    AName := 'Intel Optane NVMe';
    AMessage := Localize('Flash ID не поддерживается: проприетарный контроллер Intel Optane.',
      'Flash ID is not supported: proprietary Intel Optane controller.');
    Exit(True);
  end;

  // Micron/Crucial P5 и P5 Plus используют собственные контроллеры
  // DM01B2/DM02A1. P1/P2/P3/P3 Plus на SMI/Phison сюда не попадают.
  if (Pos('P5PSSD8', Model) > 0) or (Pos('P5SSD8', Model) > 0) then
  begin
    AName := 'Micron/Crucial NVMe';
    AMessage := Localize('Flash ID не поддерживается: проприетарный контроллер Micron/Crucial.',
      'Flash ID is not supported: proprietary Micron/Crucial controller.');
    Exit(True);
  end;

  // OEM-серии Kioxia/Toshiba XG используют собственные контроллеры;
  // розничные Exceria на Phison/SMI сюда не попадают.
  if Model.StartsWith('KXG') or Model.StartsWith('TOSHIBA XG') or
    Model.StartsWith('KIOXIA XG') then
  begin
    AName := 'Kioxia/Toshiba NVMe';
    AMessage := Localize('Flash ID не поддерживается: проприетарный контроллер Kioxia/Toshiba.',
      'Flash ID is not supported: proprietary Kioxia/Toshiba controller.');
    Exit(True);
  end;

  // Apple OEM SSD (Mac) использует собственный закрытый контроллер.
  if (AInfo.VID = $106B) or (AInfo.SSVID = $106B) or
    Model.StartsWith('APPLE SSD') then
  begin
    AName := 'Apple NVMe';
    AMessage := Localize('Flash ID не поддерживается: проприетарный контроллер Apple.',
      'Flash ID is not supported: proprietary Apple controller.');
    Exit(True);
  end;
end;

function DetectNvmeFamily(const AInfo: TNvmeIdentifyInfo): string;
const
  SmiPrefixes: array[0..14] of string = (
    '2260ROM:', '2262ROM:', '2262B0ROM:', '2262B1ROM:', '2262BCROM:', '2263ROM:',
    '2264ROM:', '2264ABROM:', '2265ABROM:', '2265', '2267ABROM:', '2267', '2268',
    '2269', '2270ROM:');
  RtlPrefixes: array[0..2] of string = ('REALTEK_RL6447', 'REALTEK_RL6577', 'REALTEK_RL6817');
var
  I: Integer;
  Fw, Model: string;
begin
  Result := '';
  Fw := AInfo.Firmware;
  Model := UpperCase(AInfo.Model);
  for I := Low(RtlPrefixes) to High(RtlPrefixes) do
    if Fw.StartsWith(RtlPrefixes[I]) then
      Exit('realtek');
  if (AInfo.VID = $10EC) or (AInfo.SSVID = $10EC) then
    Exit('realtek');
  for I := Low(SmiPrefixes) to High(SmiPrefixes) do
    if Fw.StartsWith(SmiPrefixes[I]) then
      Exit('smi');
  if (Pos('SM22', Model) > 0) or (Pos('SM25', Model) > 0) or (Pos('SM83', Model) > 0) then
    Exit('smi');
  if (AInfo.VID = $2646) or (AInfo.SSVID = $2646) then
    Exit('smi');
  if AInfo.Model = 'Merak Nvme Ssd Controller' then
    Exit('tenafe');
  if (AInfo.VID = $1987) or (AInfo.SSVID = $1987) then
    Exit('phison');
  if (AInfo.VID = $1E4B) or (AInfo.SSVID = $1E4B) then
    Exit('maxio');
end;

// ---------------------------------------------------------------------------
// Silicon Motion NVMe
// ---------------------------------------------------------------------------
function ReadSmiNvme(Dev: TStorageDevice; out ARes: TNvmeFlashResult): Boolean;
var
  Buf, BankData: TBytes;
  Err, Ctrl: string;
  Offset, BankNum, I: Integer;
begin
  Result := False;
  ARes := Default(TNvmeFlashResult);
  ARes.Family := 'smi';
  if not Dev.NvmeAdmin($C2, 0, $200, 0, $40, $01, 0, 0, 2048, nil, Buf, Err) then
  begin
    ARes.Error := 'SMI flash ID: ' + Err;
    Exit;
  end;
  SetLength(ARes.Banks, 0);
  Ctrl := AsciiFromData(Buf, $1F0, 256);
  if Ctrl = '' then
    Ctrl := 'SMI';
  ARes.ControllerName := Ctrl;

  Offset := $30;
  BankNum := 0;
  while Offset + 8 <= $1F0 do
  begin
    SetLength(BankData, 8);
    for I := 0 to 7 do
      BankData[I] := Buf[Offset + I];
    if (not IsBankEmpty(BankData)) and IsKnownMfrId(BankData[0]) then
    begin
      SetLength(ARes.Banks, Length(ARes.Banks) + 1);
      ARes.Banks[High(ARes.Banks)] := BankData;
    end;
    Inc(Offset, 8);
    Inc(BankNum);
  end;
  Result := True;
end;

// ---------------------------------------------------------------------------
// Phison NVMe (E7..E31)
// ---------------------------------------------------------------------------
function PhisonCrc(const ABuf: TBytes): Cardinal;
var
  Crc: Word;
  I, Bit: Integer;
  B: Byte;
  Swapped: Word;
begin
  Crc := 0;
  for I := 0 to 59 do
  begin
    B := ABuf[I];
    Crc := Crc xor (Word(B) shl 8);
    for Bit := 0 to 7 do
    begin
      if (Crc and $8000) <> 0 then
        Crc := Word(((Cardinal(Crc) shl 1) xor $1021) and $FFFF)
      else
        Crc := Word((Cardinal(Crc) shl 1) and $FFFF);
    end;
  end;
  Swapped := (Crc shr 8) or ((Crc and $FF) shl 8);
  Result := Cardinal(Swapped) shl 16;
end;

function PhisonBuildCmd(AOpcode: Byte; ACDW10, ACDW12, ACDW13: Cardinal): Cardinal;
var
  Buf: TBytes;
begin
  SetLength(Buf, 64);
  FillChar(PByte(Buf)^, 64, 0);
  Buf[0] := AOpcode;
  PutLe32(Buf, $28, ACDW10);
  PutLe32(Buf, $30, ACDW12);
  PutLe32(Buf, $34, ACDW13);
  Result := PhisonCrc(Buf);
end;

function PhisonControllerName(const SysInfo: TBytes): string;
var
  I, J, K, Start: Integer;
  S: string;

  function MatchAt(AIdx: Integer; const ATag: string): Boolean;
  begin
    Result := (AIdx + Length(ATag) <= Length(SysInfo)) and
      (SysInfo[AIdx] = Ord(ATag[1])) and (SysInfo[AIdx + 1] = Ord(ATag[2])) and
      (SysInfo[AIdx + 2] = Ord(ATag[3])) and (SysInfo[AIdx + 3] = Ord(ATag[4]));
  end;

begin
  Result := '';
  for J := 0 to 1 do
  begin
    for I := 0 to High(SysInfo) - 3 do
    begin
      if (J = 0) and not MatchAt(I, 'PS50') then
        Continue;
      if (J = 1) and not MatchAt(I, 'PS31') then
        Continue;
      Start := I;
      S := '';
      K := I;
      while (K < Length(SysInfo)) and (K - Start < 16) and (SysInfo[K] >= 32) and (SysInfo[K] < 127) do
      begin
        S := S + Char(SysInfo[K]);
        Inc(K);
      end;
      S := S.Trim;
      if S <> '' then
        Exit(S);
    end;
  end;
  Result := 'Phison';
end;

procedure AddUniqueBank(var ABanks: TArray<TBytes>; const ACandidate: TBytes);
var
  I, J: Integer;
  Same: Boolean;
begin
  for I := 0 to High(ABanks) do
  begin
    Same := True;
    for J := 0 to 7 do
      if ABanks[I][J] <> ACandidate[J] then
      begin
        Same := False;
        Break;
      end;
    if Same then
      Exit;
  end;
  SetLength(ABanks, Length(ABanks) + 1);
  ABanks[High(ABanks)] := Copy(ACandidate, 0, 8);
end;

function ReadPhisonNvme(Dev: TStorageDevice; out ARes: TNvmeFlashResult): Boolean;
var
  SysInfo, BankData: TBytes;
  Err: string;
  CDW15: Cardinal;
  Offsets: array[0..6] of Integer;
  I, Bank: Integer;
  CDW12: Cardinal;
  FoundInSysInfo: Boolean;
begin
  Result := False;
  ARes := Default(TNvmeFlashResult);
  ARes.Family := 'phison';
  CDW15 := PhisonBuildCmd($D2, $400, $80, 0);
  if not Dev.NvmeAdmin($D2, 0, $400, 0, $80, 0, 0, CDW15, 4096, nil, SysInfo, Err) then
  begin
    ARes.Error := 'Phison system info: ' + Err;
    Exit;
  end;
  if not BytesContainAscii(SysInfo, 'PhIsOnNo') then
  begin
    ARes.Error := Localize('Phison system info: сигнатура PhIsOnNo не найдена',
      'Phison system info: PhIsOnNo signature not found');
    Exit;
  end;
  ARes.ControllerName := PhisonControllerName(SysInfo);
  SetLength(ARes.Banks, 0);

  Offsets[0] := $70; Offsets[1] := $78; Offsets[2] := $80; Offsets[3] := $88;
  Offsets[4] := $90; Offsets[5] := $98; Offsets[6] := $A0;
  FoundInSysInfo := False;
  for I := Low(Offsets) to High(Offsets) do
  begin
    if Offsets[I] + 8 > Length(SysInfo) then
      Continue;
    SetLength(BankData, 8);
    Move(SysInfo[Offsets[I]], BankData[0], 8);
    if (not IsBankEmpty(BankData)) and IsKnownMfrId(BankData[0]) then
    begin
      AddUniqueBank(ARes.Banks, BankData);
      FoundInSysInfo := True;
    end;
  end;

  if not FoundInSysInfo then
  begin
    for Bank := 0 to 7 do
    begin
      CDW12 := (Cardinal(Bank) shl 8) or $90;
      CDW15 := PhisonBuildCmd($D2, $80, CDW12, 0);
      SetLength(BankData, 0);
      if Dev.NvmeAdmin($D2, 0, $80, 0, CDW12, 0, 0, CDW15, 512, nil, BankData, Err) then
      begin
        if Length(BankData) >= 8 then
        begin
          BankData := Copy(BankData, 0, 8);
          if not IsBankEmpty(BankData) then
          begin
            SetLength(ARes.Banks, Length(ARes.Banks) + 1);
            ARes.Banks[High(ARes.Banks)] := BankData;
          end;
        end;
      end;
    end;
  end;
  Result := True;
end;

// ---------------------------------------------------------------------------
// Maxio NVMe (MAP1xxx)
// ---------------------------------------------------------------------------
function MaxioSendC1(Dev: TStorageDevice; ASubCmd, AChannel, ACE: Byte; out AError: string): Boolean;
var
  Buf, Resp: TBytes;
begin
  SetLength(Buf, 512);
  FillChar(PByte(Buf)^, 512, 0);
  Buf[0] := $FF;
  Buf[1] := $E5;
  Buf[2] := ASubCmd;
  Buf[3] := AChannel;
  Buf[4] := ACE;
  Result := Dev.NvmeAdmin($C1, 0, $80, 0, $001234FF, $01, 0, 0, 0, Buf, Resp, AError);
end;

function MaxioControllerName(const Bulk: TBytes): string;
const
  Models: array[0..6] of string = (',MAP1602', ',MAP1601', ',MAP1202', ',MAP1201',
    ',MAP1003', ',MAP1002', ',MAP1001');
var
  S: string;
  I, J: Integer;
  B: Byte;
begin
  S := '';
  for I := 0 to High(Bulk) do
  begin
    B := Bulk[I];
    if ((B >= 32) and (B < 127)) or (B = Ord(',')) then
      S := S + Char(B)
    else
      S := S + #0;
  end;
  for J := Low(Models) to High(Models) do
  begin
    I := Pos(Models[J], S);
    if I > 0 then
      Exit(Copy(S, I + 1, Length(Models[J]) - 1));
  end;
  Result := 'Maxio MAP';
end;

function ReadMaxioNvme(Dev: TStorageDevice; out ARes: TNvmeFlashResult): Boolean;
var
  Bulk, FidBuf: TBytes;
  Err: string;
  Ch, Ce, BankNum, I: Integer;
begin
  Result := False;
  ARes := Default(TNvmeFlashResult);
  ARes.Family := 'maxio';
  if not MaxioSendC1(Dev, $86, 0, 0, Err) then
  begin
    ARes.Error := 'Maxio C1: ' + Err;
    Exit;
  end;
  if not Dev.NvmeAdmin($C2, 0, $400, 0, $123486, $08, 0, 0, 4096, nil, Bulk, Err) then
  begin
    ARes.Error := 'Maxio C2 bulk FID: ' + Err;
    Exit;
  end;
  ARes.ControllerName := MaxioControllerName(Bulk);
  SetLength(ARes.Banks, 0);
  BankNum := 0;
  for Ch := 0 to 7 do
  begin
    for Ce := 0 to 7 do
    begin
      if not MaxioSendC1(Dev, $36, Byte(Ch), Byte(Ce), Err) then
        Continue;
      SetLength(FidBuf, 0);
      if not Dev.NvmeAdmin($C2, 0, $80, 0, $123436, $01, 0, 0, 512, nil, FidBuf, Err) then
        Continue;
      if Length(FidBuf) >= 8 then
      begin
        SetLength(FidBuf, 8);
        if not IsBankEmpty(FidBuf) then
        begin
          SetLength(ARes.Banks, Length(ARes.Banks) + 1);
          ARes.Banks[High(ARes.Banks)] := FidBuf;
        end;
      end;
      Inc(BankNum);
    end;
  end;
  Result := True;
end;

function ProbePhisonNvme(Dev: TStorageDevice): Boolean;
var
  Buf: TBytes;
  Err: string;
begin
  Result := Dev.NvmeAdmin($D2, 0, 0, 0, 0, 0, 0, 0, 4096, nil, Buf, Err) and
    BytesContainAscii(Buf, 'PhIsOnNo');
end;

function ProbeMaxioNvme(Dev: TStorageDevice): Boolean;
const
  Opcodes: array[0..1] of Byte = ($C1, $C2);
var
  Buf: TBytes;
  Err: string;
  I: Integer;
begin
  Result := False;
  for I := Low(Opcodes) to High(Opcodes) do
  begin
    if Dev.NvmeAdmin(Opcodes[I], 0, 0, 0, 0, 0, 0, 0, 4096, nil, Buf, Err) and
      BytesContainAscii(Buf, ',MAP1') then
      Exit(True);
  end;
end;

function ProbeMarvellNvme(Dev: TStorageDevice): Boolean;
var
  Buf: TBytes;
  Err: string;
begin
  Result := False;
  if not Dev.NvmeAdmin($FE, 0, 0, 0, 0, 0, 0, $A1, 4096, nil, Buf, Err) then
    Exit;
  Result := BytesStartWith(Buf, 'DM1160') or BytesStartWith(Buf, 'DM1140');
end;

function ProbeInnogritNvme(Dev: TStorageDevice): Boolean;
var
  Buf: TBytes;
  Err: string;
  I: Integer;
begin
  Result := False;
  if not Dev.NvmeAdmin($F2, 0, 0, 0, 0, 0, $54495247, $4F4E4E49, 4096, nil, Buf, Err) then
    Exit;
  for I := 0 to High(Buf) do
    if Buf[I] <> 0 then
      Exit(True);
end;

// ---------------------------------------------------------------------------
// Realtek NVMe (RTS5762/63, RTS5765/66/72)
// ---------------------------------------------------------------------------
function ReadRealtekNvme(Dev: TStorageDevice; out ARes: TNvmeFlashResult): Boolean;
var
  Resp, Buf, Bank: TBytes;
  Err, LastErr: string;
  Attempt, I, Off: Integer;
  IsV2: Boolean;

  procedure ExtractBanks(const B: TBytes);
  var
    K, O: Integer;
    Bk: TBytes;
  begin
    for K := 0 to 63 do
    begin
      O := K * 8;
      if O + 8 > Length(B) then
        Break;
      Bk := Copy(B, O, 8);
      if IsBankEmpty(Bk) then
        Continue;
      if not IsKnownMfrId(Bk[0]) then
        Continue;
      SetLength(ARes.Banks, Length(ARes.Banks) + 1);
      ARes.Banks[High(ARes.Banks)] := Bk;
    end;
  end;

begin
  Result := False;
  ARes := Default(TNvmeFlashResult);
  ARes.Family := 'realtek';
  ARes.ControllerName := 'Realtek';
  SetLength(ARes.Banks, 0);
  LastErr := '';
  for Attempt := 0 to 1 do
  begin
    IsV2 := Attempt = 1;
    // Unlock (re-issued before each attempt)
    if not Dev.NvmeAdmin($FC, 0, 0, 0, 0, $0050FFFF, 0, 0, 0, nil, Resp, Err) then
    begin
      LastErr := 'Realtek unlock: ' + Err;
      Continue;
    end;
    if not IsV2 then
    begin
      if not Dev.NvmeAdmin($FA, 0, $80, 0, 0, $00410000, 0, 0, 512, nil, Buf, Err) then
      begin
        LastErr := 'Realtek V1: ' + Err;
        Continue;
      end;
    end
    else
    begin
      if not Dev.NvmeAdmin($FA, 0, $80, 0, $AFF03860, $00010001, 0, 0, 512, nil, Buf, Err) then
      begin
        LastErr := 'Realtek V2: ' + Err;
        Continue;
      end;
    end;
    ExtractBanks(Buf);
    if Length(ARes.Banks) > 0 then
    begin
      if IsV2 then
        ARes.ControllerName := 'RTS5765/66/72'
      else
        ARes.ControllerName := 'RTS5762/63';
      Exit(True);
    end;
    LastErr := Localize('Realtek: банки Flash ID не найдены', 'Realtek: no Flash ID banks found');
  end;
  ARes.Error := LastErr;
end;

// ---------------------------------------------------------------------------
// Marvell NVMe (88NV1160 / 88NV1140)
// ---------------------------------------------------------------------------
function ReadMarvellNvme(Dev: TStorageDevice; out ARes: TNvmeFlashResult): Boolean;
var
  Fw, Req, Resp, Fid, Bank: TBytes;
  Err, Name: string;
  I, Off: Integer;
  B: Byte;
begin
  Result := False;
  ARes := Default(TNvmeFlashResult);
  ARes.Family := 'marvell';
  if not Dev.NvmeAdmin($FE, 0, $80, 0, 0, 0, 0, $A1, 512, nil, Fw, Err) then
  begin
    ARes.Error := 'Marvell firmware info: ' + Err;
    Exit;
  end;
  if not (BytesStartWith(Fw, 'DM1160') or BytesStartWith(Fw, 'DM1140')) then
  begin
    ARes.Error := Localize('Marvell: сигнатура DM1160/DM1140 не найдена',
      'Marvell: DM1160/DM1140 signature not found');
    Exit;
  end;
  Name := '';
  for I := 0 to High(Fw) do
  begin
    if I >= 64 then
      Break;
    B := Fw[I];
    if B = 0 then
      Break;
    if ((B >= 32) and (B < 127)) or (B = Ord('-')) then
      Name := Name + Char(B)
    else
      Break;
  end;
  Name := Name.Trim;
  if Name = '' then
    Name := 'Marvell 88NV1160';
  ARes.ControllerName := Name;

  SetLength(Req, 512);
  FillChar(PByte(Req)^, 512, 0);
  Req[0] := 1;
  if not Dev.NvmeAdmin($FD, 0, $80, 0, 0, 0, $6299, $50, 0, Req, Resp, Err) then
  begin
    ARes.Error := 'Marvell flash ID request: ' + Err;
    Exit;
  end;
  if not Dev.NvmeAdmin($FE, 0, $100, 0, 0, 0, $6299, $50, 1024, nil, Fid, Err) then
  begin
    ARes.Error := 'Marvell flash ID read: ' + Err;
    Exit;
  end;
  SetLength(ARes.Banks, 0);
  for I := 0 to 63 do
  begin
    Off := I * 8;
    if Off + 8 > Length(Fid) then
      Break;
    Bank := Copy(Fid, Off, 8);
    if not IsBankEmpty(Bank) then
    begin
      SetLength(ARes.Banks, Length(ARes.Banks) + 1);
      ARes.Banks[High(ARes.Banks)] := Bank;
    end;
  end;
  Result := True;
end;

// ---------------------------------------------------------------------------
// Innogrit NVMe (IG5208/5216/5220/5236/5266)
// ---------------------------------------------------------------------------
function ReadInnogritNvme(Dev: TStorageDevice; out ARes: TNvmeFlashResult): Boolean;
var
  Buf, Bank: TBytes;
  Err: string;
  Did, FidOffset, MaxBanks, I, Off: Integer;
begin
  Result := False;
  ARes := Default(TNvmeFlashResult);
  ARes.Family := 'innogrit';
  if not Dev.NvmeAdmin($F2, 0, $400, 0, 0, 0, $54495247, $4F4E4E49, 4096, nil, Buf, Err) then
  begin
    ARes.Error := 'Innogrit vendor command: ' + Err;
    Exit;
  end;
  if Length(Buf) < $630 then
  begin
    ARes.Error := Localize('Innogrit: короткий ответ', 'Innogrit: short response');
    Exit;
  end;
  Did := Le16(Buf, $62E);
  ARes.ControllerName := 'IG' + IntToStr(Did);
  if (Did = $5208) or (Did = $5216) then
  begin
    FidOffset := $548;
    MaxBanks := 32;
  end
  else
  begin
    FidOffset := $24E;
    MaxBanks := 64;
  end;
  SetLength(ARes.Banks, 0);
  for I := 0 to MaxBanks - 1 do
  begin
    Off := FidOffset + I * 6;
    if Off + 6 > Length(Buf) then
      Break;
    SetLength(Bank, 8);
    FillChar(PByte(Bank)^, 8, 0);
    Move(Buf[Off], Bank[0], 6);
    if IsBankEmpty(Bank) then
      Continue;
    SetLength(ARes.Banks, Length(ARes.Banks) + 1);
    ARes.Banks[High(ARes.Banks)] := Bank;
  end;
  Result := True;
end;

// ---------------------------------------------------------------------------
// Tenafe NVMe (TC2200 / TC2201)
// ---------------------------------------------------------------------------
function ReadTenafeNvme(Dev: TStorageDevice; out ARes: TNvmeFlashResult): Boolean;
var
  C1, Resp, C2, Bank: TBytes;
  Err: string;
  I, Off: Integer;
begin
  Result := False;
  ARes := Default(TNvmeFlashResult);
  ARes.Family := 'tenafe';
  SetLength(C1, 4096);
  FillChar(PByte(C1)^, 4096, 0);
  C1[$00] := $03;
  C1[$02] := $0C;
  C1[$04] := $01;
  C1[$08] := $08;
  C1[$0D] := $04;
  C1[$11] := $04;
  if not Dev.NvmeAdmin($C1, 1, $400, 0, $08, 0, 0, 0, 0, C1, Resp, Err) then
  begin
    ARes.Error := 'Tenafe C1 config write: ' + Err;
    Exit;
  end;
  if not Dev.NvmeAdmin($C2, 1, $400, 0, $08, 0, 0, 0, 4096, nil, C2, Err) then
  begin
    ARes.Error := 'Tenafe C2 flash ID read: ' + Err;
    Exit;
  end;
  ARes.ControllerName := 'Tenafe TC2200/TC2201';
  SetLength(ARes.Banks, 0);
  for I := 0 to 31 do
  begin
    Off := $50 + I * 8;
    if Off + 8 > Length(C2) then
      Break;
    Bank := Copy(C2, Off, 8);
    if not IsBankEmpty(Bank) then
    begin
      SetLength(ARes.Banks, Length(ARes.Banks) + 1);
      ARes.Banks[High(ARes.Banks)] := Bank;
    end;
  end;
  Result := True;
end;

function ReadNvmeFlashId(Dev: TStorageDevice; const AInfo: TNvmeIdentifyInfo;
  const AForceFamily: string; out ARes: TNvmeFlashResult): Boolean;
var
  Family, Vendor, ProprietaryName, ProprietaryError: string;
begin
  ARes := Default(TNvmeFlashResult);

  // Проприетарные Samsung и WD/SanDisk не опрашиваем даже при ручном выборе
  // семейства: их контроллеры не поддерживают команды сторонних вендоров.
  if DetectUnsupportedNvmeController(AInfo, ProprietaryName, ProprietaryError) then
  begin
    ARes.ControllerName := ProprietaryName;
    ARes.Error := ProprietaryError;
    Exit(False);
  end;

  if AForceFamily <> '' then
    Family := LowerCase(AForceFamily)
  else
  begin
    Family := DetectNvmeFamily(AInfo);
    if Family = '' then
    begin
      if ProbePhisonNvme(Dev) then
        Family := 'phison'
      else if ProbeMaxioNvme(Dev) then
        Family := 'maxio'
      else if ProbeMarvellNvme(Dev) then
        Family := 'marvell'
      else if ProbeInnogritNvme(Dev) then
        Family := 'innogrit';
    end;
  end;

  if Family = '' then
  begin
    Vendor := NvmeVendorName(AInfo.VID, AInfo.SSVID);
    if Vendor <> '' then
      ARes.ControllerName := Vendor + Localize(' NVMe (закрытый контроллер, не поддерживается)',
        ' NVMe (proprietary controller, not supported)')
    else
      ARes.ControllerName := Format(Localize('NVMe (VID 0x%.4X, SSVID 0x%.4X, не поддерживается)',
        'NVMe (VID 0x%.4X, SSVID 0x%.4X, not supported)'),
        [AInfo.VID, AInfo.SSVID]);
    if Vendor <> '' then
      ARes.Error := Format(Localize(
        'Контроллер NVMe не определён: %s (VID 0x%.4X, SSVID 0x%.4X). Поддерживаются: SMI, Phison, Maxio, Realtek, Marvell, Innogrit, Tenafe.',
        'NVMe controller not determined: %s (VID 0x%.4X, SSVID 0x%.4X). Supported: SMI, Phison, Maxio, Realtek, Marvell, Innogrit, Tenafe.'),
        [Vendor, AInfo.VID, AInfo.SSVID])
    else
      ARes.Error := Format(Localize(
        'Контроллер NVMe не определён (VID 0x%.4X, SSVID 0x%.4X). Поддерживаются: SMI, Phison, Maxio, Realtek, Marvell, Innogrit, Tenafe.',
        'NVMe controller not determined (VID 0x%.4X, SSVID 0x%.4X). Supported: SMI, Phison, Maxio, Realtek, Marvell, Innogrit, Tenafe.'),
        [AInfo.VID, AInfo.SSVID]);
    Exit(False);
  end;

  if SameText(Family, 'smi') then
    Result := ReadSmiNvme(Dev, ARes)
  else if SameText(Family, 'phison') then
    Result := ReadPhisonNvme(Dev, ARes)
  else if SameText(Family, 'maxio') then
    Result := ReadMaxioNvme(Dev, ARes)
  else if SameText(Family, 'realtek') then
    Result := ReadRealtekNvme(Dev, ARes)
  else if SameText(Family, 'marvell') then
    Result := ReadMarvellNvme(Dev, ARes)
  else if SameText(Family, 'innogrit') then
    Result := ReadInnogritNvme(Dev, ARes)
  else if SameText(Family, 'tenafe') then
    Result := ReadTenafeNvme(Dev, ARes)
  else
  begin
    ARes.Family := Family;
    ARes.Error := Localize('Неизвестный тип контроллера: ', 'Unknown controller type: ') + Family;
    Result := False;
  end;
end;

end.
