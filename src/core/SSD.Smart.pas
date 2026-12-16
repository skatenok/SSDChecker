unit SSD.Smart;

{ Parsers for ATA IDENTIFY DEVICE, ATA SMART READ DATA and NVMe SMART/Health log. }

interface

uses
  System.SysUtils, SSD.Types;

function ParseAtaIdentify(const Buf: TBytes): TAtaIdentifyInfo;
function ParseAtaSmart(const Buf: TBytes): TSmartInfo; overload;
function ParseAtaSmart(const Buf, AThresholds: TBytes): TSmartInfo; overload;
function ParseNvmeHealthLog(const Buf: TBytes): TNvmeHealth;
procedure ApplyAtaSmartQuirks(var AInfo: TSmartInfo; const AModel: string);
function NvmeCriticalWarningText(AWarning: Byte): string;
function AtaAttrName(AId: Byte): string;

implementation

uses
  SSD.Utils;

function WordAt(const Buf: TBytes; AIndex: Integer): Word;
begin
  if (AIndex * 2 + 1) < Length(Buf) then
    Result := Word(Buf[AIndex * 2]) or (Word(Buf[AIndex * 2 + 1]) shl 8)
  else
    Result := 0;
end;

function ParseAtaIdentify(const Buf: TBytes): TAtaIdentifyInfo;
var
  W: Word;
begin
  Result := Default(TAtaIdentifyInfo);
  if Length(Buf) < 512 then
  begin
    Result.ErrorMessage := 'ATA IDENTIFY: недостаточно данных';
    Exit;
  end;
  Result.Available := True;
  Result.Serial := AtaString(Buf, 20, 20);
  Result.Firmware := AtaString(Buf, 46, 8);
  Result.Model := AtaString(Buf, 54, 40);

  W := WordAt(Buf, 82);
  Result.SmartSupported := (W and $0001) <> 0;
  Result.NcqSupported := (W and $0400) <> 0;
  W := WordAt(Buf, 85);
  Result.SmartSupported := Result.SmartSupported or ((W and $0001) <> 0);
  W := WordAt(Buf, 83);
  Result.Lba48 := (W and $0400) <> 0;

  W := WordAt(Buf, 169);
  Result.TrimSupported := (W and $0001) <> 0;
  W := WordAt(Buf, 69);
  Result.DeterministicTrim := (W and $4000) <> 0;

  Result.RotationRate := WordAt(Buf, 217);
  if Result.RotationRate = 1 then
    Result.RotationRate := 0; // 0 = non-rotating / SSD

  W := WordAt(Buf, 76);
  Result.QueueDepth := Integer(W and $1F) + 1;
  if Result.QueueDepth > 32 then
    Result.QueueDepth := 32;

  case WordAt(Buf, 168) and $0F of
    1: Result.FormFactor := '5.25"';
    2: Result.FormFactor := '3.5"';
    3: Result.FormFactor := '2.5"';
    4: Result.FormFactor := '1.8"';
    5: Result.FormFactor := '1.8"';
    6: Result.FormFactor := 'mSATA';
    7: Result.FormFactor := 'CompactFlash';
    8: Result.FormFactor := '2.5" (7mm)';
  else
    Result.FormFactor := '';
  end;
end;

function AtaAttrName(AId: Byte): string;
begin
  case AId of
    1: Result := 'Ошибки чтения (Raw Read Error Rate)';
    3: Result := 'Время раскрутки (Spin-Up Time)';
    4: Result := 'Число запусков/остановок';
    5: Result := 'Переназначенные сектора';
    7: Result := 'Ошибки поиска дорожки';
    9: Result := 'Часы работы (Power-On Hours)';
    10: Result := 'Ошибки раскрутки';
    11: Result := 'Ошибки ретраев калибровки';
    12: Result := 'Циклы включения/выключения';
    160: Result := 'Ошибки выполнения записи (vendor)';
    161: Result := 'Ошибки выполнения чтения (vendor)';
    163: Result := 'Число циклов стирания (vendor)';
    164: Result := 'Число циклов стирания (vendor)';
    165: Result := 'Накопленные ошибки чтения (vendor)';
    166: Result := 'Накопленные ошибки записи (vendor)';
    167: Result := 'Среднее время стирания (vendor)';
    168: Result := 'Среднее число стираний (vendor)';
    169: Result := 'Остаточный ресурс (vendor)';
    170: Result := 'Доступные резервные блоки (vendor)';
    171: Result := 'Program Fail Count';
    172: Result := 'Erase Fail Count';
    173: Result := 'Wear Leveling Count';
    174: Result := 'Unexpected Power Loss Count';
    175: Result := 'Program Fail Count (chip)';
    176: Result := 'Erase Fail Count (chip)';
    177: Result := 'Wear Leveling Count';
    178: Result := 'Used Reserved Block Count (chip)';
    179: Result := 'Used Reserved Block Count (total)';
    180: Result := 'Unused Reserved Block Count (total)';
    181: Result := 'Program Fail Count (total)';
    182: Result := 'Erase Fail Count (total)';
    183: Result := 'Runtime Bad Block';
    184: Result := 'End-to-End Error';
    185: Result := 'Head Stability';
    187: Result := 'Неисправимые ошибки (Reported Uncorrectable)';
    188: Result := 'Таймауты команд (Command Timeout)';
    190: Result := 'Температура (Airflow)';
    191: Result := 'G-Sense Error Rate';
    192: Result := 'Аварийные парковки (Power-off Retract)';
    193: Result := 'Load/Unload Cycle Count';
    194: Result := 'Температура';
    195: Result := 'Аппаратное восстановление ECC';
    196: Result := 'События переназначения';
    197: Result := 'Текущие нестабильные сектора';
    198: Result := 'Неисправимые сектора (оффлайн)';
    199: Result := 'Ошибки CRC по UDMA';
    200: Result := 'Ошибки Multi-Zone (Write)';
    201: Result := 'Soft Read Error Rate';
    208: Result := 'Soft ECC Correction';
    231: Result := 'Остаток ресурса SSD (SSD Life Left)';
    232: Result := 'Endurance Remaining / Available Reserved Space';
    233: Result := 'Износ NAND (Media Wearout Indicator)';
    234: Result := 'Среднее число стираний NAND';
    235: Result := 'Среднее число стираний NAND';
    241: Result := 'Всего записано (LBA)';
    242: Result := 'Всего прочитано (LBA)';
    244: Result := 'Всего записано (другое)';
    245: Result := 'Всего прочитано (другое)';
  else
    Result := Format('Атрибут 0x%.2X', [AId]);
  end;
end;

function FindAsciiHint(const AData: TBytes; const APatterns: array of string): string;
var
  I, J, K: Integer;
  Match: Boolean;
begin
  Result := '';
  for J := Low(APatterns) to High(APatterns) do
  begin
    if Length(APatterns[J]) = 0 then
      Continue;
    for I := 0 to High(AData) - Length(APatterns[J]) + 1 do
    begin
      Match := True;
      for K := 1 to Length(APatterns[J]) do
        if AData[I + K - 1] <> Ord(APatterns[J][K]) then
        begin
          Match := False;
          Break;
        end;
      if Match then
        Exit(APatterns[J]);
    end;
  end;
end;

function ThresholdCanFail(AId: Byte): Boolean;
begin
  // Only these attributes have a meaningful normalized threshold on the vast
  // majority of drives. Vendors use odd thresholds (often > value) for purely
  // informational attributes such as 9 (Power-On Hours) or 247/251 counters.
  Result := AId in [5, 183, 184, 187, 197, 198, 199, 231, 232, 233];
end;

function ParseAtaSmart(const Buf: TBytes): TSmartInfo;
var
  NoThresholds: TBytes;
begin
  Result := ParseAtaSmart(Buf, NoThresholds);
end;

function ParseAtaSmart(const Buf, AThresholds: TBytes): TSmartInfo;
var
  I, Off: Integer;
  A: TSmartAttr;
  Raw: UInt64;
  AnyFail, AnyWarn: Boolean;
  FailCnt, WarnCnt: Integer;
  Has173, Has246, Has248, Has251: Boolean;
  Thresholds: array[0..255] of Byte;
begin
  Result := Default(TSmartInfo);
  if Length(Buf) < 362 then
  begin
    Result.ErrorMessage := 'ATA SMART: недостаточно данных';
    Exit;
  end;
  // ATA SMART READ THRESHOLDS has the same 30 x 12-byte table layout as
  // READ DATA, but byte 1 of each entry holds the threshold and the rest is
  // reserved. Thresholds are not part of the READ DATA attribute entries.
  FillChar(Thresholds, SizeOf(Thresholds), 0);
  if Length(AThresholds) >= 362 then
    for I := 0 to 29 do
    begin
      Off := 2 + I * 12;
      if AThresholds[Off] <> 0 then
        Thresholds[AThresholds[Off]] := AThresholds[Off + 1];
    end;
  Result.Available := True;
  // Some controllers (e.g. Silicon Motion) embed the controller name in SMART data
  Result.ControllerHint := FindAsciiHint(Buf,
    ['SM2259', 'SM2258', 'SM2257', 'SM2256', 'SM2255', 'SM2250', 'SM2246', 'SM2244']);
  SetLength(Result.Attributes, 0);
  AnyFail := False;
  AnyWarn := False;
  FailCnt := 0;
  WarnCnt := 0;
  Has173 := False;
  Has246 := False;
  Has248 := False;
  Has251 := False;

  for I := 0 to 29 do
  begin
    Off := 2 + I * 12;
    A := Default(TSmartAttr);
    A.Id := Buf[Off];
    if A.Id = 0 then
      Continue;
    if A.Id = 173 then
      Has173 := True
    else if A.Id = 246 then
      Has246 := True
    else if A.Id = 248 then
      Has248 := True
    else if A.Id = 251 then
      Has251 := True;
    // A.Flags = Buf[Off+1] or Buf[Off+2] shl 8;
    A.Value := Buf[Off + 3];
    A.Worst := Buf[Off + 4];
    A.Threshold := Thresholds[A.Id];
    // ATA SMART attribute entry: 6 raw bytes at offsets 5..10.
    Raw := UInt64(Buf[Off + 5]) or (UInt64(Buf[Off + 6]) shl 8) or
      (UInt64(Buf[Off + 7]) shl 16) or (UInt64(Buf[Off + 8]) shl 24) or
      (UInt64(Buf[Off + 9]) shl 32) or (UInt64(Buf[Off + 10]) shl 40);
    A.Raw := Raw;
    A.RawHex := IntToHex(Raw, 12);
    A.Name := AtaAttrName(A.Id);
    A.RawDisplay := IntToStr(Raw);
    case A.Id of
      190, 194:
        begin
          if Raw and $FFFF <= 200 then
            A.RawDisplay := Format('%d °C', [Raw and $FFFF])
          else if Raw and $FF <= 200 then
            A.RawDisplay := Format('%d °C', [Raw and $FF]);
        end;
      9:
        A.RawDisplay := Format('%d ч', [Raw]);
      241, 242:
        A.RawDisplay := Format('%d (%s)', [Raw, FormatBytes(Int64(Raw) * 512)]);
      244, 245:
        A.RawDisplay := Format('%d (%s)', [Raw, FormatBytes(Int64(Raw) * 512)]);
      232:
        // Some vendors (e.g. ADATA) report raw=0 for attribute 232 while the
        // normalized VALUE still carries the real remaining percentage.
        if (Raw = 0) and (A.Value > 0) then
          A.RawDisplay := Format('%d%% (норм.)', [A.Value]);
    end;

    A.Status := sasOk;
    A.StatusText := 'OK';
    // VALUE=0 is a reserved/unknown normalized value on many drives and must
    // not be treated as a threshold failure. ADATA SU650 also reports
    // attribute 232 with VALUE/WORST/THRESH = 100/100/100, where equality is
    // healthy and must not be interpreted as "value <= threshold".
    if ThresholdCanFail(A.Id) and (A.Threshold > 0) and (A.Value > 0) and
      (((A.Id = 232) and (A.Threshold >= 100)) and (A.Value < A.Threshold) or
       (not ((A.Id = 232) and (A.Threshold >= 100))) and (A.Value <= A.Threshold)) then
    begin
      A.Status := sasFailing;
      A.StatusText := 'FAIL';
      AnyFail := True;
      Inc(FailCnt);
    end
    else
    begin
      // Raw-driven checks for critical SSD/HDD attributes
      if (A.Id in [5, 187, 196, 197, 198]) and (Raw > 0) then
      begin
        A.Status := sasWarning;
        A.StatusText := 'Проверить';
        AnyWarn := True;
        Inc(WarnCnt);
      end
      else if (A.Id = 199) and (Raw > 0) then
      begin
        A.Status := sasWarning;
        A.StatusText := 'Ошибки CRC';
        AnyWarn := True;
        Inc(WarnCnt);
      end
      else if ThresholdCanFail(A.Id) and (A.Threshold > 0) and (A.Value > 0) and
        not ((A.Id = 232) and (A.Threshold >= 100) and (A.Value >= A.Threshold)) and
        (A.Value <= A.Threshold + 3) then
      begin
        A.Status := sasWarning;
        A.StatusText := 'На грани';
        AnyWarn := True;
        Inc(WarnCnt);
      end;
    end;
    SetLength(Result.Attributes, Length(Result.Attributes) + 1);
    Result.Attributes[High(Result.Attributes)] := A;
  end;

  // Signature of DRAM-less Silicon Motion SATA controllers (SM2258XT/SM2259XT):
  // attribute 173 (Wear Leveling) together with vendor counters 246/248/251.
  if (Result.ControllerHint = '') and Has173 and (Has246 or Has248 or Has251) then
    Result.ControllerHint := 'Silicon Motion SM2258XT / SM2259XT (по SMART)';

  if AnyFail then
  begin
    Result.Overall := hlBad;
    Result.Summary := Format('Есть атрибуты ниже порога: %d. Рекомендуется резервная копия.', [FailCnt]);
  end
  else if AnyWarn then
  begin
    Result.Overall := hlWarning;
    Result.Summary := Format('Есть атрибуты, требующие внимания: %d.', [WarnCnt]);
  end
  else
  begin
    Result.Overall := hlGood;
    Result.Summary := 'SMART-атрибуты в норме.';
  end;
end;

function DecodeAtaPowerOnHours(const ARaw: UInt64; const AModel: string;
  out AHours: UInt64; out ANote: string): Boolean;
const
  MAX_HOURS = 500000;
var
  M: string;
  H32, H24, Source: UInt64;
begin
  AHours := ARaw;
  ANote := '';
  Result := True;
  M := UpperCase(Trim(AModel));

  // Intel 520/330 (SandForce) store hours in the low 32 bits
  // (msec24hour32) and firmware 400i/300i adds a constant +894794 h offset.
  if (Pos('INTEL SSDSC2CW', M) = 1) or (Pos('INTEL SSDSC2CT', M) = 1) then
  begin
    H32 := ARaw and $FFFFFFFF;
    if H32 >= 894794 then
      Dec(H32, 894794);
    AHours := H32;
    Exit;
  end;

  // Standard 6-byte little-endian hours.
  if ARaw <= MAX_HOURS then
    Exit;

  // msec24hour32 (other SandForce) or vendor data in the high bytes:
  // the actual hour count is in the low 32 bits.
  H32 := ARaw and $FFFFFFFF;
  if H32 <= MAX_HOURS then
  begin
    AHours := H32;
    Exit;
  end;

  // raw24(raw8): low 24 bits are hours, upper bytes are vendor fields.
  H24 := ARaw and $FFFFFF;
  if (ARaw > $FFFFFF) and (H24 <= MAX_HOURS) then
  begin
    AHours := H24;
    Exit;
  end;

  // Legacy 32-bit minute/half-minute/second counters. If upper bytes carry
  // milliseconds or vendor data, inspect the low 32 bits of the counter.
  if ARaw > $FFFFFFFF then
    Source := H32
  else
    Source := ARaw;
  if (Source > MAX_HOURS) and (Source <= MAX_HOURS * 60) then
  begin
    AHours := Source div 60;
    ANote := 'мин.';
    Exit;
  end;
  if (Source > MAX_HOURS) and (Source <= MAX_HOURS * 120) then
  begin
    AHours := Source div 120;
    ANote := 'полумин.';
    Exit;
  end;
  if (Source > MAX_HOURS) and (Source <= MAX_HOURS * 3600) then
  begin
    AHours := Source div 3600;
    ANote := 'сек.';
    Exit;
  end;

  // No plausible interpretation: keep the raw value, mark it as uncertain.
  AHours := ARaw;
  ANote := '?';
  Result := False;
end;

procedure ApplyAtaSmartQuirks(var AInfo: TSmartInfo; const AModel: string);
var
  I: Integer;
  Hours: UInt64;
  Note: string;
begin
  for I := 0 to High(AInfo.Attributes) do
    if AInfo.Attributes[I].Id = 9 then
    begin
      DecodeAtaPowerOnHours(AInfo.Attributes[I].Raw, AModel, Hours, Note);
      if Note = '' then
        AInfo.Attributes[I].RawDisplay := Format('%d ч', [Hours])
      else
        AInfo.Attributes[I].RawDisplay := Format('%d ч (%s)', [Hours, Note]);
    end;
end;

function NvmeCriticalWarningText(AWarning: Byte): string;
var
  Parts: string;
begin
  Parts := '';
  if (AWarning and $01) <> 0 then
    Parts := Parts + 'Недостаточно резервных блоков; ';
  if (AWarning and $02) <> 0 then
    Parts := Parts + 'Температура выше порога; ';
  if (AWarning and $04) <> 0 then
    Parts := Parts + 'Деградация надёжности NAND; ';
  if (AWarning and $08) <> 0 then
    Parts := Parts + 'Только чтение; ';
  if (AWarning and $10) <> 0 then
    Parts := Parts + 'Отказ резервного блока томa; ';
  if (AWarning and $20) <> 0 then
    Parts := Parts + 'Перегрев (температурный сенсор); ';
  if (AWarning and $40) <> 0 then
    Parts := Parts + 'Высокая задержка обслуживания; ';
  if Parts = '' then
    Result := 'Нет'
  else
    Result := Parts.TrimRight([' ', ';']);
end;

function ParseNvmeHealthLog(const Buf: TBytes): TNvmeHealth;
var
  TmpKelvin: Integer;
begin
  Result := Default(TNvmeHealth);
  if Length(Buf) < 192 then
  begin
    Result.ErrorMessage := 'NVMe SMART log: недостаточно данных';
    Exit;
  end;
  Result.Available := True;
  Result.CriticalWarning := Buf[0];
  TmpKelvin := Integer(Word(Buf[1]) or (Word(Buf[2]) shl 8));
  if TmpKelvin >= 273 then
    Result.TemperatureC := TmpKelvin - 273
  else
    Result.TemperatureC := -1;
  Result.AvailableSpare := Buf[3];
  Result.SpareThreshold := Buf[4];
  Result.PercentageUsed := Buf[5];

  // 128-bit counters: use low 64 bits (sufficient for any realistic drive)
  Result.DataUnitsRead := Le64(Buf, 32);
  Result.DataUnitsWritten := Le64(Buf, 48);
  Result.HostReadCommands := Le64(Buf, 64);
  Result.HostWriteCommands := Le64(Buf, 80);
  Result.ControllerBusyTime := Le64(Buf, 96);
  Result.PowerCycles := Le64(Buf, 112);
  Result.PowerOnHours := Le64(Buf, 128);
  Result.UnsafeShutdowns := Le64(Buf, 144);
  Result.MediaErrors := Le64(Buf, 160);
  Result.ErrorLogEntries := Le64(Buf, 176);
  if Length(Buf) >= 200 then
  begin
    Result.WarningTempTime := Le32(Buf, 192);
    Result.CriticalTempTime := Le32(Buf, 196);
  end;

  if Result.CriticalWarning <> 0 then
  begin
    Result.Overall := hlBad;
    Result.Summary := 'Critical Warning: ' + NvmeCriticalWarningText(Result.CriticalWarning);
  end
  else if (Result.PercentageUsed >= 100) or
    ((Result.SpareThreshold > 0) and (Result.AvailableSpare < Result.SpareThreshold)) or
    (Result.MediaErrors > 0) then
  begin
    Result.Overall := hlWarning;
    Result.Summary := Format('Использовано ресурса: %d%%, резерв: %d%% (порог %d%%), ошибок медиа: %d.',
      [Result.PercentageUsed, Result.AvailableSpare, Result.SpareThreshold, Result.MediaErrors]);
  end
  else if Result.PercentageUsed >= 90 then
  begin
    Result.Overall := hlWarning;
    Result.Summary := Format('Износ %d%% — ресурс подходит к концу.', [Result.PercentageUsed]);
  end
  else
  begin
    Result.Overall := hlGood;
    Result.Summary := Format('Использовано ресурса: %d%%, резерв: %d%%, критических предупреждений нет.',
      [Result.PercentageUsed, Result.AvailableSpare]);
  end;
end;

end.
