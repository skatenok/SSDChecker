unit SSD.Service;

{ High-level service: collects a full drive snapshot and builds
  human-readable summaries shared by GUI, CLI and report exporter. }

interface

uses
  System.SysUtils, System.Classes, SSD.Types, SSD.NandDb;

type
  TKeyValue = record
    Key: string;
    Value: string;
  end;
  TKeyValueArray = TArray<TKeyValue>;

  TCollectOptions = record
    DoFlash: Boolean;
    DoTrim: Boolean;
    DoHmb: Boolean;
    ForceController: string;
  end;

  TDriveSnapshot = class
  public
    Info: TDriveInfo;
    AtaId: TAtaIdentifyInfo;
    NvmeId: TNvmeIdentifyInfo;
    Smart: TSmartInfo;
    NvmeHealth: TNvmeHealth;
    Flash: TFlashIdResult;
    Trim: TTrimInfo;
    Hmb: THmbInfo;
    CollectedAt: string;
    constructor Create(const AInfo: TDriveInfo);
    function OverallHealth: THealthLevel;
    function OverallHealthText: string;
    function OverallHealthDetails: string;
  end;

function DefaultCollectOptions: TCollectOptions;
function CollectSnapshot(const AInfo: TDriveInfo; ADb: TNandDatabase;
  const AOptions: TCollectOptions): TDriveSnapshot;
function BuildOverviewKV(S: TDriveSnapshot): TKeyValueArray;
function BuildNvmeHealthKv(const H: TNvmeHealth; const Hmb: THmbInfo): TKeyValueArray;
function BuildTrimKv(const T: TTrimInfo): TKeyValueArray;
function BuildFlashSummary(S: TDriveSnapshot): string;
function BuildSummaryText(S: TDriveSnapshot): string;
function HealthLevelRu(ALevel: THealthLevel): string;

implementation

uses
  System.StrUtils, SSD.Platform, SSD.FlashId, SSD.Utils, SSD.Smart;

constructor TDriveSnapshot.Create(const AInfo: TDriveInfo);
begin
  inherited Create;
  Info := AInfo;
  CollectedAt := '';
  NvmeHealth.Overall := hlUnknown;
  Smart.Overall := hlUnknown;
end;

function TDriveSnapshot.OverallHealth: THealthLevel;
begin
  if NvmeHealth.Available then
    Result := NvmeHealth.Overall
  else if Smart.Available then
    Result := Smart.Overall
  else
    Result := hlUnknown;
end;

function TDriveSnapshot.OverallHealthDetails: string;
begin
  if NvmeHealth.Available then
    Result := NvmeHealth.Summary
  else if Smart.Available then
    Result := Smart.Summary
  else
    Result := 'SMART/Health недоступен';
end;

function HealthLevelRu(ALevel: THealthLevel): string;
begin
  case ALevel of
    hlGood: Result := 'Хорошо';
    hlWarning: Result := 'Внимание';
    hlBad: Result := 'Критично';
  else
    Result := 'Нет данных';
  end;
end;

function TDriveSnapshot.OverallHealthText: string;
begin
  Result := HealthLevelRu(OverallHealth);
end;

function DefaultCollectOptions: TCollectOptions;
begin
  Result.DoFlash := True;
  Result.DoTrim := True;
  Result.DoHmb := True;
  Result.ForceController := '';
end;

function CollectSnapshot(const AInfo: TDriveInfo; ADb: TNandDatabase;
  const AOptions: TCollectOptions): TDriveSnapshot;
var
  Dev: TStorageDevice;
  Reader: TFlashIdReader;
  Id: TNvmeIdentifyInfo;
begin
  Result := TDriveSnapshot.Create(AInfo);
  Dev := TStorageDevice.Create(AInfo);
  try
    if AInfo.IsNvme then
    begin
      Id := Dev.ReadNvmeIdentify;
      Result.NvmeId := Id;
      if Id.Available then
      begin
        if Id.Model <> '' then
          Result.Info.Model := Id.Model;
        if Id.Firmware <> '' then
          Result.Info.Firmware := Id.Firmware;
        if Id.Serial <> '' then
          Result.Info.Serial := Id.Serial;
      end;
      Result.NvmeHealth := Dev.ReadNvmeHealth;
      if AOptions.DoTrim then
        Result.Trim := Dev.ReadTrimInfo;
      if AOptions.DoHmb then
        Result.Hmb := Dev.ReadNvmeHmb;
    end
    else
    begin
      Result.AtaId := Dev.ReadAtaIdentify;
      if Result.AtaId.Available then
      begin
        if Result.AtaId.Model <> '' then
          Result.Info.Model := Result.AtaId.Model;
        if Result.AtaId.Firmware <> '' then
          Result.Info.Firmware := Result.AtaId.Firmware;
        if Result.AtaId.Serial <> '' then
          Result.Info.Serial := Result.AtaId.Serial;
      end;
      Result.Smart := Dev.ReadAtaSmart;
      if AOptions.DoTrim then
        Result.Trim := Dev.ReadTrimInfo;
    end;

    if AOptions.DoFlash then
    begin
      Reader := TFlashIdReader.Create(ADb);
      try
        Result.Flash := Reader.Read(Dev, AOptions.ForceController);
      finally
        Reader.Free;
      end;
    end;
    Result.CollectedAt := UtcNowIso;
  finally
    Dev.Free;
  end;
end;

procedure AddKv(var AArr: TKeyValueArray; const AKey, AValue: string);
begin
  SetLength(AArr, Length(AArr) + 1);
  AArr[High(AArr)].Key := AKey;
  AArr[High(AArr)].Value := AValue;
end;

function BuildTrimKv(const T: TTrimInfo): TKeyValueArray;
begin
  SetLength(Result, 0);
  if not T.Available then
  begin
    AddKv(Result, 'Статус', 'Нет данных');
    AddKv(Result, 'Примечание', T.Note);
    Exit;
  end;
  if T.Supported and T.TrimEnabled then
    AddKv(Result, 'TRIM', 'Поддерживается и включён')
  else if T.Supported then
    AddKv(Result, 'TRIM', 'Поддерживается, но выключен')
  else
    AddKv(Result, 'TRIM', 'Не поддерживается');
  if T.DeterministicTrim then
    AddKv(Result, 'Детерминированное чтение после TRIM', 'Да')
  else
    AddKv(Result, 'Детерминированное чтение после TRIM', 'Нет данных / нет');
  AddKv(Result, 'Примечание', T.Note);
end;

function BuildNvmeHealthKv(const H: TNvmeHealth; const Hmb: THmbInfo): TKeyValueArray;
begin
  SetLength(Result, 0);
  if not H.Available then
  begin
    AddKv(Result, 'SMART / Health', 'Нет данных: ' + H.ErrorMessage);
  end
  else
  begin
    AddKv(Result, 'Critical Warning', Format('0x%.2X (%s)', [H.CriticalWarning, NvmeCriticalWarningText(H.CriticalWarning)]));
    AddKv(Result, 'Температура', Format('%d °C', [H.TemperatureC]));
    AddKv(Result, 'Available Spare', Format('%d %% (порог %d %%)', [H.AvailableSpare, H.SpareThreshold]));
    AddKv(Result, 'Percentage Used (износ)', Format('%d %%', [H.PercentageUsed]));
    AddKv(Result, 'Data Units Read', Format('%d (%.1f ГБ)', [H.DataUnitsRead, H.DataUnitsRead * 512000 / 1e9]));
    AddKv(Result, 'Data Units Written', Format('%d (%.1f ГБ)', [H.DataUnitsWritten, H.DataUnitsWritten * 512000 / 1e9]));
    AddKv(Result, 'Host Read Commands', IntToStr(H.HostReadCommands));
    AddKv(Result, 'Host Write Commands', IntToStr(H.HostWriteCommands));
    AddKv(Result, 'Controller Busy Time', Format('%d мин', [H.ControllerBusyTime]));
    AddKv(Result, 'Power Cycles', IntToStr(H.PowerCycles));
    AddKv(Result, 'Power On Hours', IntToStr(H.PowerOnHours));
    AddKv(Result, 'Unsafe Shutdowns', IntToStr(H.UnsafeShutdowns));
    AddKv(Result, 'Media and Data Integrity Errors', IntToStr(H.MediaErrors));
    AddKv(Result, 'Error Information Log Entries', IntToStr(H.ErrorLogEntries));
    AddKv(Result, 'Warning Composite Temp Time', Format('%d мин', [H.WarningTempTime]));
    AddKv(Result, 'Critical Composite Temp Time', Format('%d мин', [H.CriticalTempTime]));
  end;
  if Hmb.Available then
  begin
    if Hmb.Supported then
      AddKv(Result, 'HMB', Format('Поддерживается: preferred %d КБ, minimum %d КБ; %s',
        [Hmb.PreferredKB, Hmb.MinimumKB, IfThen(Hmb.Enabled, 'включён', 'выключен/неизвестно')]))
    else
      AddKv(Result, 'HMB', 'Не поддерживается (0 КБ)');
  end;
end;

function BuildOverviewKV(S: TDriveSnapshot): TKeyValueArray;
var
  BankDesc: string;
  I: Integer;
begin
  SetLength(Result, 0);
  AddKv(Result, 'Модель', S.Info.Model);
  AddKv(Result, 'Прошивка', S.Info.Firmware);
  if S.Flash.Attempted then
  begin
    if S.Flash.ControllerName <> '' then
      AddKv(Result, 'Контроллер', S.Flash.ControllerName)
    else
      AddKv(Result, 'Контроллер', 'не определён');
  end;
  AddKv(Result, 'Серийный номер', S.Info.Serial);
  AddKv(Result, 'Интерфейс', Trim(S.Info.BusName + ' / ' + S.Info.MediaType));
  AddKv(Result, 'Объём', Format('%s (%d байт)', [FormatBytes(S.Info.SizeBytes), S.Info.SizeBytes]));
  AddKv(Result, 'Размер сектора', Format('%d байт', [S.Info.SectorSize]));
  AddKv(Result, 'Windows PhysicalDrive', IntToStr(S.Info.Index));
  AddKv(Result, 'Состояние', Format('%s — %s', [S.OverallHealthText, S.OverallHealthDetails]));
  if (not S.Flash.Supported) and S.Smart.Available and (S.Smart.ControllerHint <> '') then
    AddKv(Result, 'Контроллер (по данным SMART)', S.Smart.ControllerHint);

  if S.AtaId.Available then
  begin
    AddKv(Result, 'Форм-фактор', IfThen(S.AtaId.FormFactor <> '', S.AtaId.FormFactor, 'не указан'));
    AddKv(Result, 'Очередь команд', Format('%d', [S.AtaId.QueueDepth]));
    AddKv(Result, 'S.M.A.R.T. / NCQ / LBA48', Format('%s / %s / %s',
      [IfThen(S.AtaId.SmartSupported, 'да', 'нет'),
       IfThen(S.AtaId.NcqSupported, 'да', 'нет'),
       IfThen(S.AtaId.Lba48, 'да', 'нет')]));
  end
  else if S.NvmeId.Available then
  begin
    AddKv(Result, 'VID / SSVID', Format('0x%.4X / 0x%.4X', [S.NvmeId.VID, S.NvmeId.SSVID]));
    AddKv(Result, 'Пространств имён (NN)', IntToStr(S.NvmeId.Namespaces));
  end
  else
  begin
    AddKv(Result, 'Identify', 'Недоступен (нужны права администратора)');
  end;

  if S.Flash.Attempted then
  begin
    if S.Flash.Supported then
    begin
      BankDesc := '';
      for I := 0 to High(S.Flash.Banks) do
        if BankDesc = '' then
          BankDesc := S.Flash.Banks[I].Description
        else if (I = 1) and (S.Flash.Banks[I].Description <> BankDesc) then
          BankDesc := BankDesc + ' и др.';
      AddKv(Result, 'NAND Flash', Format('%d банк(ов): %s', [Length(S.Flash.Banks), BankDesc]));
    end
    else if (S.Flash.ControllerName <> '') and
      ((Pos('не поддерживается', LowerCase(S.Flash.Message)) > 0) or S.Flash.NeedsUnlock) then
      AddKv(Result, 'NAND Flash', S.Flash.Message)
    else
      AddKv(Result, 'NAND Flash', 'Не определён: ' + S.Flash.Message);
  end;

  if S.Trim.Available then
  begin
    if S.Trim.Supported then
      AddKv(Result, 'TRIM', IfThen(S.Trim.TrimEnabled, 'поддерживается и включён', 'поддерживается') +
        IfThen(S.Trim.DeterministicTrim, ', детерминированный', ''))
    else
      AddKv(Result, 'TRIM', 'не поддерживается');
  end;

  if S.Hmb.Available and S.Hmb.Supported then
    AddKv(Result, 'HMB', Format('%d / %d КБ, %s', [S.Hmb.PreferredKB, S.Hmb.MinimumKB,
      IfThen(S.Hmb.Enabled, 'включён', 'выключен/неизвестно')]));
end;

function BuildFlashSummary(S: TDriveSnapshot): string;
var
  I: Integer;
  B: TFlashBank;
begin
  Result := '';
  if not S.Flash.Attempted then
    Exit('Flash ID не запрашивался.');
  if not S.Flash.Supported then
  begin
    if S.Flash.ControllerName <> '' then
      Result := 'Контроллер: ' + S.Flash.ControllerName + sLineBreak;
    Result := Result + S.Flash.Message;
    Exit;
  end;
  Result := 'Контроллер: ' + S.Flash.ControllerName + sLineBreak;
  if S.Flash.Message <> '' then
    Result := Result + S.Flash.Message + sLineBreak;
  Result := Result + sLineBreak;
  for I := 0 to High(S.Flash.Banks) do
  begin
    B := S.Flash.Banks[I];
    Result := Result + Format('Bank%.2d: %s — %s', [B.BankNum, B.Hex, B.Description]) + sLineBreak;
  end;
end;

function BuildSummaryText(S: TDriveSnapshot): string;
var
  L: TStringList;
  I: Integer;
begin
  L := TStringList.Create;
  try
    L.Add('SSD Checker — сводка по накопителю');
    L.Add('Сформировано: ' + IfThen(S.CollectedAt <> '', S.CollectedAt, UtcNowIso));
    L.Add('');
    L.Add(Format('Модель:      %s', [S.Info.Model]));
    L.Add(Format('Прошивка:    %s', [S.Info.Firmware]));
    L.Add(Format('Серийный:    %s', [S.Info.Serial]));
    L.Add(Format('Интерфейс:   %s, %s, %s', [S.Info.BusName, S.Info.MediaType, FormatBytes(S.Info.SizeBytes)]));
    if S.Flash.Attempted then
    begin
      if S.Flash.ControllerName <> '' then
        L.Add('Контроллер: ' + S.Flash.ControllerName)
      else
        L.Add('Контроллер: не определён');
    end;
    L.Add('');
    L.Add(Format('Здоровье:    %s — %s', [S.OverallHealthText, S.OverallHealthDetails]));
    if S.NvmeHealth.Available then
    begin
      L.Add(Format('  Износ: %d%%, резерв: %d%% (порог %d%%), температура: %d °C, ошибок медиа: %d',
        [S.NvmeHealth.PercentageUsed, S.NvmeHealth.AvailableSpare, S.NvmeHealth.SpareThreshold,
         S.NvmeHealth.TemperatureC, S.NvmeHealth.MediaErrors]));
    end;
    if S.Trim.Available then
      L.Add('TRIM:        ' + IfThen(S.Trim.Supported, 'поддерживается', 'не поддерживается') +
        IfThen(S.Trim.TrimEnabled, ' (включён)', '') + IfThen(S.Trim.DeterministicTrim, ', детерминированный', ''));
    if S.Flash.Attempted then
    begin
      L.Add('');
      L.Add('NAND Flash:');
      for I := 0 to High(S.Flash.Banks) do
        L.Add(Format('  Bank%.2d: %s — %s', [S.Flash.Banks[I].BankNum, S.Flash.Banks[I].Hex, S.Flash.Banks[I].Description]));
      if Length(S.Flash.Banks) = 0 then
        L.Add('  ' + IfThen(S.Flash.Message <> '', S.Flash.Message,
          IfThen(S.Flash.Supported, 'банки не обнаружены', 'не поддерживается/не определён')));
    end;
    L.Add('');
    L.Add('Рекомендации:');
    case S.OverallHealth of
      hlGood: L.Add('  Накопитель в норме. Делайте резервные копии и следите за SMART.');
      hlWarning: L.Add('  Есть признаки износа или ошибок — проверьте атрибуты и сделайте резервную копию.');
      hlBad: L.Add('  Критическое состояние — срочно сделайте резервную копию и замените накопитель.');
    else
      L.Add('  Недостаточно данных: запустите программу от имени администратора.');
    end;
    Result := L.Text;
  finally
    L.Free;
  end;
end;

end.
