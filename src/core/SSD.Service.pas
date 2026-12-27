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
    UsbPassport: TUsbPassport;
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
  System.StrUtils, SSD.Platform, SSD.FlashId, SSD.Utils, SSD.Smart, SSD.I18n;

constructor TDriveSnapshot.Create(const AInfo: TDriveInfo);
begin
  inherited Create;
  Info := AInfo;
  CollectedAt := '';
  NvmeHealth.Overall := hlUnknown;
  Smart.Overall := hlUnknown;
  UsbPassport := Default(TUsbPassport);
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
    Result := Localize('SMART/Health недоступен', 'SMART/Health unavailable');
end;

function HealthLevelRu(ALevel: THealthLevel): string;
begin
  case ALevel of
    hlGood: Result := Localize('Хорошо', 'Good');
    hlWarning: Result := Localize('Внимание', 'Warning');
    hlBad: Result := Localize('Критично', 'Critical');
  else
    Result := Localize('Нет данных', 'No data');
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
    if AInfo.Bus = dbUsb then
      Result.UsbPassport := Dev.ReadUsbPassport;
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
    AddKv(Result, Localize('Статус', 'Status'), Localize('Нет данных', 'No data'));
    AddKv(Result, Localize('Примечание', 'Note'), T.Note);
    Exit;
  end;
  if T.Supported and T.TrimEnabled then
    AddKv(Result, 'TRIM', Localize('Поддерживается и включён', 'Supported and enabled'))
  else if T.Supported then
    AddKv(Result, 'TRIM', Localize('Поддерживается, но выключен', 'Supported but disabled'))
  else
    AddKv(Result, 'TRIM', Localize('Не поддерживается', 'Not supported'));
  if T.DeterministicTrim then
    AddKv(Result, Localize('Детерминированное чтение после TRIM', 'Deterministic read after TRIM'),
      Localize('Да', 'Yes'))
  else
    AddKv(Result, Localize('Детерминированное чтение после TRIM', 'Deterministic read after TRIM'),
      Localize('Нет данных / нет', 'No data / no'));
  AddKv(Result, Localize('Примечание', 'Note'), T.Note);
end;

function BuildNvmeHealthKv(const H: TNvmeHealth; const Hmb: THmbInfo): TKeyValueArray;
begin
  SetLength(Result, 0);
  if not H.Available then
  begin
    AddKv(Result, 'SMART / Health', Localize('Нет данных: ', 'No data: ') + H.ErrorMessage);
  end
  else
  begin
    AddKv(Result, 'Critical Warning', Format('0x%.2X (%s)', [H.CriticalWarning, NvmeCriticalWarningText(H.CriticalWarning)]));
    AddKv(Result, Localize('Температура', 'Temperature'), Format('%d °C', [H.TemperatureC]));
    AddKv(Result, 'Available Spare', Format(Localize('%d %% (порог %d %%)', '%d %% (threshold %d %%)'),
      [H.AvailableSpare, H.SpareThreshold]));
    AddKv(Result, Localize('Percentage Used (износ)', 'Percentage Used (wear)'), Format('%d %%', [H.PercentageUsed]));
    AddKv(Result, 'Data Units Read', Format(Localize('%d (%.1f ГБ)', '%d (%.1f GB)'),
      [H.DataUnitsRead, H.DataUnitsRead * 512000 / 1e9]));
    AddKv(Result, 'Data Units Written', Format(Localize('%d (%.1f ГБ)', '%d (%.1f GB)'),
      [H.DataUnitsWritten, H.DataUnitsWritten * 512000 / 1e9]));
    AddKv(Result, 'Host Read Commands', IntToStr(H.HostReadCommands));
    AddKv(Result, 'Host Write Commands', IntToStr(H.HostWriteCommands));
    AddKv(Result, 'Controller Busy Time', Format(Localize('%d мин', '%d min'), [H.ControllerBusyTime]));
    AddKv(Result, 'Power Cycles', IntToStr(H.PowerCycles));
    AddKv(Result, 'Power On Hours', IntToStr(H.PowerOnHours));
    AddKv(Result, 'Unsafe Shutdowns', IntToStr(H.UnsafeShutdowns));
    AddKv(Result, 'Media and Data Integrity Errors', IntToStr(H.MediaErrors));
    AddKv(Result, 'Error Information Log Entries', IntToStr(H.ErrorLogEntries));
    AddKv(Result, 'Warning Composite Temp Time', Format(Localize('%d мин', '%d min'), [H.WarningTempTime]));
    AddKv(Result, 'Critical Composite Temp Time', Format(Localize('%d мин', '%d min'), [H.CriticalTempTime]));
  end;
  if Hmb.Available then
  begin
    if Hmb.Supported then
      AddKv(Result, 'HMB', Format(Localize('Поддерживается: preferred %d КБ, minimum %d КБ; %s',
        'Supported: preferred %d KB, minimum %d KB; %s'),
        [Hmb.PreferredKB, Hmb.MinimumKB,
         IfThen(Hmb.Enabled, Localize('включён', 'enabled'), Localize('выключен/неизвестно', 'disabled/unknown'))]))
    else
      AddKv(Result, 'HMB', Localize('Не поддерживается (0 КБ)', 'Not supported (0 KB)'));
  end;
end;

function FirstErrorSegment(const AError: string): string;
var
  P: Integer;
begin
  Result := Trim(AError);
  P := Pos(' | ', Result);
  if P > 0 then
    Result := Trim(Copy(Result, 1, P - 1));
  P := Pos(' / SCSI', Result);
  if P > 0 then
    Result := Trim(Copy(Result, 1, P - 1));
end;

function IdentifyUnavailableText(const S: TDriveSnapshot): string;
var
  Err: string;
  IsUsb: Boolean;
begin
  if S.Info.IsNvme then
    Err := Trim(S.NvmeId.ErrorMessage)
  else
    Err := Trim(S.AtaId.ErrorMessage);
  IsUsb := (S.Info.Bus in [dbUsb, dbSd, dbMmc]) or S.Info.IsFlash or
    S.Info.IsMemoryCard;

  // Отказ в доступе — единственный случай, когда действительно не хватало прав.
  if (Pos('Отказано в доступе', Err) > 0) or (Pos('Access denied', Err) > 0) then
  begin
    Result := Localize('Недоступен: ', 'Unavailable: ') + FirstErrorSegment(Err);
    Exit;
  end;

  if IsUsb then
  begin
    if Err <> '' then
      Result := Localize('Недоступен: USB-накопитель не передаёт ATA/NVMe Identify (',
        'Unavailable: the USB drive does not provide ATA/NVMe Identify (') +
        FirstErrorSegment(Err) + ')'
    else
      Result := Localize('Недоступен: USB-накопитель не передаёт ATA/NVMe Identify',
        'Unavailable: the USB drive does not provide ATA/NVMe Identify');
    Exit;
  end;

  if Err <> '' then
    Result := Localize('Недоступен: ', 'Unavailable: ') + FirstErrorSegment(Err)
  else
    Result := Localize('Недоступен: устройство не вернуло данные ATA/NVMe Identify',
      'Unavailable: the device did not return ATA/NVMe Identify data');
end;

function BuildOverviewKV(S: TDriveSnapshot): TKeyValueArray;
var
  BankDesc, Txt: string;
  I: Integer;
  AccessDenied: Boolean;
begin
  SetLength(Result, 0);
  AddKv(Result, Localize('Модель', 'Model'), S.Info.Model);
  AddKv(Result, Localize('Прошивка', 'Firmware'), S.Info.Firmware);
  if S.Flash.Attempted then
  begin
    if S.Flash.ControllerName <> '' then
      AddKv(Result, Localize('Контроллер', 'Controller'), S.Flash.ControllerName)
    else
      AddKv(Result, Localize('Контроллер', 'Controller'), Localize('не определён', 'not determined'));
  end;
  AddKv(Result, Localize('Серийный номер', 'Serial number'), S.Info.Serial);
  AddKv(Result, Localize('Интерфейс', 'Interface'), Trim(S.Info.BusName + ' / ' + S.Info.MediaType));
  if S.UsbPassport.IsUsb then
  begin
    if S.UsbPassport.HasVidPid then
      AddKv(Result, 'USB VID / PID',
        Format('0x%.4X / 0x%.4X', [S.UsbPassport.Vid, S.UsbPassport.Pid]))
    else
      AddKv(Result, 'USB VID / PID', Localize('не определены', 'not determined'));
    if S.UsbPassport.VendorName <> '' then
      AddKv(Result, Localize('USB производитель', 'USB vendor'), S.UsbPassport.VendorName)
    else if S.UsbPassport.HasVidPid then
      AddKv(Result, Localize('USB производитель', 'USB vendor'), Localize('не определён', 'not determined'));
    if S.UsbPassport.ControllerHint <> '' then
      AddKv(Result, Localize('USB контроллер (предположение)', 'USB controller (guess)'),
        S.UsbPassport.ControllerHint);
    if S.UsbPassport.SpeedText <> '' then
      AddKv(Result, Localize('USB скорость', 'USB speed'), S.UsbPassport.SpeedText)
    else
      AddKv(Result, Localize('USB скорость', 'USB speed'), Localize('не определена', 'not determined'));
    if S.UsbPassport.DeviceName <> '' then
      AddKv(Result, Localize('USB устройство', 'USB device'), S.UsbPassport.DeviceName);

    if S.UsbPassport.ScsiInquiryOk then
    begin
      Txt := Trim(S.UsbPassport.ScsiVendor + ' ' + S.UsbPassport.ScsiProduct + ' ' +
        S.UsbPassport.ScsiRevision);
      if S.UsbPassport.ScsiVersion > 0 then
        Txt := Txt + Format(' (SCSI version %d)', [S.UsbPassport.ScsiVersion]);
      AddKv(Result, 'SCSI INQUIRY', Txt);
    end
    else if S.UsbPassport.ScsiError <> '' then
      AddKv(Result, 'SCSI INQUIRY',
        Localize('Недоступно: ', 'Unavailable: ') + FirstErrorSegment(S.UsbPassport.ScsiError))
    else
      AddKv(Result, 'SCSI INQUIRY', Localize('нет данных', 'no data'));

    if (S.UsbPassport.VpdSupportedPages <> '') or (S.UsbPassport.VpdSerial <> '') or
      (S.UsbPassport.VpdIdentifiers <> '') then
    begin
      Txt := '';
      if S.UsbPassport.VpdSupportedPages <> '' then
        Txt := Localize('страницы ', 'pages ') + S.UsbPassport.VpdSupportedPages;
      if S.UsbPassport.VpdSerial <> '' then
      begin
        if Txt <> '' then
          Txt := Txt + '; ';
        Txt := Txt + 'S/N: ' + S.UsbPassport.VpdSerial;
      end;
      if S.UsbPassport.VpdIdentifiers <> '' then
      begin
        if Txt <> '' then
          Txt := Txt + '; ';
        Txt := Txt + 'ID: ' + S.UsbPassport.VpdIdentifiers;
      end;
      AddKv(Result, 'SCSI VPD', Txt);
    end
    else if S.UsbPassport.VpdError <> '' then
      AddKv(Result, 'SCSI VPD',
        Localize('Недоступно: ', 'Unavailable: ') + FirstErrorSegment(S.UsbPassport.VpdError));
  end;
  AddKv(Result, Localize('Объём', 'Capacity'),
    Format(Localize('%s (%d байт)', '%s (%d bytes)'), [FormatBytes(S.Info.SizeBytes), S.Info.SizeBytes]));
  AddKv(Result, Localize('Размер сектора', 'Sector size'),
    Format(Localize('%d байт', '%d bytes'), [S.Info.SectorSize]));
  AddKv(Result, 'Windows PhysicalDrive', IntToStr(S.Info.Index));
  AddKv(Result, Localize('Состояние', 'Health'),
    Format('%s — %s', [S.OverallHealthText, S.OverallHealthDetails]));
  if (not S.Flash.Supported) and S.Smart.Available and (S.Smart.ControllerHint <> '') then
    AddKv(Result, Localize('Контроллер (по данным SMART)', 'Controller (from SMART)'), S.Smart.ControllerHint);

  if S.AtaId.Available then
  begin
    AddKv(Result, Localize('Форм-фактор', 'Form factor'),
      IfThen(S.AtaId.FormFactor <> '', S.AtaId.FormFactor, Localize('не указан', 'not specified')));
    AddKv(Result, Localize('Очередь команд', 'Command queue'), Format('%d', [S.AtaId.QueueDepth]));
    AddKv(Result, 'S.M.A.R.T. / NCQ / LBA48', Format('%s / %s / %s',
      [IfThen(S.AtaId.SmartSupported, Localize('да', 'yes'), Localize('нет', 'no')),
       IfThen(S.AtaId.NcqSupported, Localize('да', 'yes'), Localize('нет', 'no')),
       IfThen(S.AtaId.Lba48, Localize('да', 'yes'), Localize('нет', 'no'))]));
  end
  else if S.NvmeId.Available then
  begin
    AddKv(Result, 'VID / SSVID', Format('0x%.4X / 0x%.4X', [S.NvmeId.VID, S.NvmeId.SSVID]));
    AddKv(Result, Localize('Пространств имён (NN)', 'Namespaces (NN)'), IntToStr(S.NvmeId.Namespaces));
  end
  else
  begin
    AddKv(Result, 'Identify', IdentifyUnavailableText(S));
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
          BankDesc := BankDesc + Localize(' и др.', ' et al.');
      AddKv(Result, 'NAND Flash', Format(Localize('%d банк(ов): %s', '%d bank(s): %s'),
        [Length(S.Flash.Banks), BankDesc]));
    end
    else if (S.Flash.ControllerName <> '') and
      ((Pos('не поддерживается', LowerCase(S.Flash.Message)) > 0) or
       (Pos('not supported', LowerCase(S.Flash.Message)) > 0) or S.Flash.NeedsUnlock) then
      AddKv(Result, 'NAND Flash', S.Flash.Message)
    else
      AddKv(Result, 'NAND Flash', Localize('Не определён: ', 'Not determined: ') + S.Flash.Message);
  end;

  if S.Trim.Available then
  begin
    if S.Trim.Supported then
      AddKv(Result, 'TRIM', IfThen(S.Trim.TrimEnabled,
        Localize('поддерживается и включён', 'supported and enabled'),
        Localize('поддерживается', 'supported')) +
        IfThen(S.Trim.DeterministicTrim, Localize(', детерминированный', ', deterministic'), ''))
    else
      AddKv(Result, 'TRIM', Localize('не поддерживается', 'not supported'));
  end;

  if S.Hmb.Available and S.Hmb.Supported then
    AddKv(Result, 'HMB', Format(Localize('%d / %d КБ, %s', '%d / %d KB, %s'),
      [S.Hmb.PreferredKB, S.Hmb.MinimumKB,
       IfThen(S.Hmb.Enabled, Localize('включён', 'enabled'), Localize('выключен/неизвестно', 'disabled/unknown'))]));
end;

function BuildFlashSummary(S: TDriveSnapshot): string;
var
  I: Integer;
  B: TFlashBank;
begin
  Result := '';
  if not S.Flash.Attempted then
    Exit(Localize('Flash ID не запрашивался.', 'Flash ID was not requested.'));
  if not S.Flash.Supported then
  begin
    if S.Flash.ControllerName <> '' then
      Result := S.Flash.ControllerName + sLineBreak;
    Result := Result + S.Flash.Message;
    Exit;
  end;
  Result := S.Flash.ControllerName + sLineBreak;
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
  AccessDenied: Boolean;
begin
  L := TStringList.Create;
  try
    L.Add(Localize('SSD Checker — сводка по накопителю', 'SSD Checker — drive summary'));
    L.Add(Localize('Сформировано: ', 'Generated: ') +
      IfThen(S.CollectedAt <> '', S.CollectedAt, UtcNowIso));
    L.Add('');
    L.Add(Format(Localize('Модель:      %s', 'Model:       %s'), [S.Info.Model]));
    L.Add(Format(Localize('Прошивка:    %s', 'Firmware:    %s'), [S.Info.Firmware]));
    L.Add(Format(Localize('Серийный:    %s', 'Serial:      %s'), [S.Info.Serial]));
    L.Add(Format(Localize('Интерфейс:   %s, %s, %s', 'Interface:   %s, %s, %s'),
      [S.Info.BusName, S.Info.MediaType, FormatBytes(S.Info.SizeBytes)]));
    if S.Flash.Attempted then
    begin
      if S.Flash.ControllerName <> '' then
        L.Add(Localize('Контроллер: ', 'Controller: ') + S.Flash.ControllerName)
      else
        L.Add(Localize('Контроллер: не определён', 'Controller: not determined'));
    end;
    L.Add('');
    L.Add(Format(Localize('Здоровье:    %s — %s', 'Health:      %s — %s'),
      [S.OverallHealthText, S.OverallHealthDetails]));
    if S.NvmeHealth.Available then
    begin
      L.Add(Format(Localize(
        '  Износ: %d%%, резерв: %d%% (порог %d%%), температура: %d °C, ошибок медиа: %d',
        '  Wear: %d%%, spare: %d%% (threshold %d%%), temperature: %d °C, media errors: %d'),
        [S.NvmeHealth.PercentageUsed, S.NvmeHealth.AvailableSpare, S.NvmeHealth.SpareThreshold,
         S.NvmeHealth.TemperatureC, S.NvmeHealth.MediaErrors]));
    end;
    if S.Trim.Available then
      L.Add(Localize('TRIM:        ', 'TRIM:        ') +
        IfThen(S.Trim.Supported, Localize('поддерживается', 'supported'), Localize('не поддерживается', 'not supported')) +
        IfThen(S.Trim.TrimEnabled, Localize(' (включён)', ' (enabled)'), '') +
        IfThen(S.Trim.DeterministicTrim, Localize(', детерминированный', ', deterministic'), ''));
    if S.Flash.Attempted then
    begin
      L.Add('');
      L.Add('NAND Flash:');
      for I := 0 to High(S.Flash.Banks) do
        L.Add(Format('  Bank%.2d: %s — %s', [S.Flash.Banks[I].BankNum, S.Flash.Banks[I].Hex, S.Flash.Banks[I].Description]));
      if Length(S.Flash.Banks) = 0 then
        L.Add('  ' + IfThen(S.Flash.Message <> '', S.Flash.Message,
          IfThen(S.Flash.Supported, Localize('банки не обнаружены', 'no banks detected'),
            Localize('не поддерживается/не определён', 'not supported/not determined'))));
    end;
    L.Add('');
    L.Add(Localize('Рекомендации:', 'Recommendations:'));
    case S.OverallHealth of
      hlGood: L.Add(Localize('  Накопитель в норме. Делайте резервные копии и следите за SMART.',
        '  The drive is healthy. Keep backups and monitor SMART.'));
      hlWarning: L.Add(Localize('  Есть признаки износа или ошибок — проверьте атрибуты и сделайте резервную копию.',
        '  There are signs of wear or errors — check the attributes and make a backup.'));
      hlBad: L.Add(Localize('  Критическое состояние — срочно сделайте резервную копию и замените накопитель.',
        '  Critical condition — make a backup immediately and replace the drive.'));
    else
    begin
      AccessDenied := (Pos('Отказано в доступе',
        S.NvmeHealth.ErrorMessage + S.Smart.ErrorMessage + S.AtaId.ErrorMessage) > 0) or
        (Pos('Access denied',
        S.NvmeHealth.ErrorMessage + S.Smart.ErrorMessage + S.AtaId.ErrorMessage) > 0);
      if AccessDenied then
        L.Add(Localize('  Недостаточно данных: запустите программу от имени администратора.',
          '  Not enough data: run the application as administrator.'))
      else if (S.Info.Bus in [dbUsb, dbSd, dbMmc]) or S.Info.IsFlash or
        S.Info.IsMemoryCard then
        L.Add(Localize('  Недостаточно данных: USB-накопитель/кардридер не передаёт SMART/Health; проверьте его тестом объёма.',
          '  Not enough data: the USB drive/card reader does not provide SMART/Health; verify it with the volume test.'))
      else
        L.Add(Localize('  Недостаточно данных: контроллер не передаёт SMART/Health.',
          '  Not enough data: the controller does not provide SMART/Health.'));
    end;
    end;
    Result := L.Text;
  finally
    L.Free;
  end;
end;

end.
