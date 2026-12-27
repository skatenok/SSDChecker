program ssdchecker_cli;

{ SSD Checker CLI — console companion for diagnostics and reports. }

{$APPTYPE CONSOLE}

uses
  System.SysUtils,
  System.StrUtils,
  Winapi.Windows,
  SSD.Types,
  SSD.Utils,
  SSD.NandDb,
  SSD.Platform,
  SSD.Smart,
  SSD.Service,
  SSD.Report,
  SSD.Benchmark;

var
  Db: TNandDatabase;

procedure OutRaw(const S: string);
var
  Data: UTF8String;
  Written: Cardinal;
begin
  Data := UTF8String(S);
  if Length(Data) > 0 then
    WriteFile(GetStdHandle(STD_OUTPUT_HANDLE), PAnsiChar(Data)^, Length(Data), Written, nil);
end;

procedure OutLn(const S: string = '');
begin
  OutRaw(S + sLineBreak);
end;

procedure PrintUsage;
begin
  OutLn('SSD Checker CLI');
  Writeln;
  OutLn('Использование:');
  OutLn('  ssdchecker_cli list');
  OutLn('  ssdchecker_cli info  <N>');
  OutLn('  ssdchecker_cli smart <N>');
  OutLn('  ssdchecker_cli flash <N> [--controller=auto|smi|phison|maxio|realtek|marvell|innogrit|tenafe|yeestor|sandforce]');
  OutLn('  ssdchecker_cli trim  <N>');
  OutLn('  ssdchecker_cli hmb   <N>');
  OutLn('  ssdchecker_cli bench <N> [--mode=read|file] [--seconds=5] [--block=4096]');
  OutLn('                           [--queue=4] [--size=256] [--path=<файл>]');
  OutLn('  ssdchecker_cli report <N> <файл.html|json|md>');
  OutLn('  ssdchecker_cli erase <N> --kind=user|crypto --confirm=ERASE');
  Writeln;
  OutLn('<N> — номер PhysicalDrive (см. list). Для SMART/Flash ID обычно нужны права администратора; USB-флешки могут не поддерживать эти команды.');
end;

function FindDrive(const AIndex: Integer): TDriveInfo;
var
  Drives: TArray<TDriveInfo>;
  I: Integer;
begin
  Drives := TStorageDevice.EnumerateDrives;
  for I := 0 to High(Drives) do
    if Drives[I].Index = AIndex then
      Exit(Drives[I]);
  OutLn('Ошибка: накопитель с номером ' + IntToStr(AIndex) + ' не найден. Список: ssdchecker_cli list');
  Halt(1);
end;

function GetOption(const AName, ADefault: string): string;
var
  I: Integer;
  Arg, Prefix: string;
begin
  Result := ADefault;
  Prefix := '--' + LowerCase(AName) + '=';
  for I := 3 to ParamCount do
  begin
    Arg := ParamStr(I);
    if Arg.StartsWith(Prefix, True) then
      Exit(Copy(Arg, Length(Prefix) + 1, MaxInt));
  end;
end;

function GetOptionInt(const AName: string; ADefault: Integer): Integer;
var
  S: string;
begin
  S := GetOption(AName, '');
  if (S = '') or not TryStrToInt(S, Result) then
    Result := ADefault;
end;

procedure PrintDriveList;
var
  Drives: TArray<TDriveInfo>;
  I: Integer;
  D: TDriveInfo;
begin
  Drives := TStorageDevice.EnumerateDrives;
  if Length(Drives) = 0 then
  begin
    OutLn('Накопители не найдены.');
    Exit;
  end;
  OutLn(Format('%-4s %-6s %-5s %-9s %-12s %-34s %-10s %s',
    ['N', 'Шина', 'Тип', 'Объём', 'S/N', 'Модель', 'Прошивка', 'Путь']));
  OutLn(StringOfChar('-', 110));
  for I := 0 to High(Drives) do
  begin
    D := Drives[I];
    OutLn(Format('%-4d %-6s %-5s %-9s %-12s %-34s %-10s %s',
      [D.Index, D.BusName, D.MediaType, FormatBytes(D.SizeBytes), Copy(D.Serial, 1, 12),
       Copy(D.Model, 1, 34), Copy(D.Firmware, 1, 10), D.DevicePath]));
  end;
end;

procedure PrintKv(const AKv: TKeyValueArray);
var
  I: Integer;
begin
  for I := 0 to High(AKv) do
    OutLn(Format('  %-32s %s', [AKv[I].Key + ':', AKv[I].Value]));
end;

procedure PrintHealth(S: TDriveSnapshot);
var
  I: Integer;
begin
  OutLn('Состояние: ' + S.OverallHealthText + ' — ' + S.OverallHealthDetails);
  Writeln;
  if S.NvmeHealth.Available then
  begin
    OutLn('NVMe SMART / Health:');
    PrintKv(BuildNvmeHealthKv(S.NvmeHealth, S.Hmb));
  end
  else if S.Smart.Available then
  begin
    OutLn(Format('%-4s %-46s %-6s %-6s %-6s %-22s %s',
      ['ID', 'Атрибут', 'Value', 'Worst', 'Thr', 'Raw', 'Статус']));
    OutLn(StringOfChar('-', 118));
    for I := 0 to High(S.Smart.Attributes) do
      OutLn(Format('%-4d %-46s %-6d %-6d %-6d %-22s %s',
        [S.Smart.Attributes[I].Id, Copy(S.Smart.Attributes[I].Name, 1, 46),
         S.Smart.Attributes[I].Value, S.Smart.Attributes[I].Worst,
         S.Smart.Attributes[I].Threshold, Copy(S.Smart.Attributes[I].RawDisplay, 1, 22),
         S.Smart.Attributes[I].StatusText]));
  end
  else
  begin
    if S.NvmeHealth.ErrorMessage <> '' then
      OutLn('NVMe Health: ' + S.NvmeHealth.ErrorMessage);
    if S.Smart.ErrorMessage <> '' then
      OutLn('ATA SMART: ' + S.Smart.ErrorMessage);
    if Pos('Отказано в доступе', S.NvmeHealth.ErrorMessage + S.Smart.ErrorMessage) > 0 then
      OutLn('SMART/Health недоступен: нужны права администратора.')
    else if (S.NvmeHealth.ErrorMessage = '') and (S.Smart.ErrorMessage = '') then
      OutLn('SMART/Health недоступен.')
    else
      OutLn('SMART/Health недоступен: контроллер не поддерживает команду.');
  end;
end;

procedure PrintFlash(const F: TFlashIdResult);
var
  I: Integer;
begin
  if not F.Attempted then
    OutLn('Flash ID не запрашивался.')
  else if F.Supported then
  begin
    OutLn('Контроллер: ' + F.ControllerName);
    if F.Message <> '' then
      OutLn(F.Message);
    if Length(F.Banks) = 0 then
      OutLn('Банки NAND не обнаружены.')
    else
      for I := 0 to High(F.Banks) do
        OutLn(Format('  Bank%.2d: %-28s %s', [F.Banks[I].BankNum, F.Banks[I].Hex, F.Banks[I].Description]));
  end
  else
  begin
    OutLn('Flash ID не прочитан.');
    if F.ControllerName <> '' then
      OutLn('Контроллер: ' + F.ControllerName);
    OutLn(F.Message);
  end;
end;

function MakeOptions(DoFlash, DoTrim, DoHmb: Boolean; const Force: string): TCollectOptions;
begin
  Result.DoFlash := DoFlash;
  Result.DoTrim := DoTrim;
  Result.DoHmb := DoHmb;
  Result.ForceController := Force;
end;

procedure CmdInfo(const N: Integer);
var
  S: TDriveSnapshot;
begin
  S := CollectSnapshot(FindDrive(N), Db, MakeOptions(False, True, True, ''));
  try
    OutLn('=== ' + S.Info.Model + ' (PhysicalDrive' + IntToStr(S.Info.Index) + ') ===');
    PrintKv(BuildOverviewKV(S));
    Writeln;
    PrintHealth(S);
    if S.Trim.Available then
    begin
      Writeln;
      OutLn('TRIM:');
      PrintKv(BuildTrimKv(S.Trim));
    end;
  finally
    S.Free;
  end;
end;

procedure CmdSmart(const N: Integer);
var
  S: TDriveSnapshot;
begin
  S := CollectSnapshot(FindDrive(N), Db, MakeOptions(False, False, False, ''));
  try
    PrintHealth(S);
  finally
    S.Free;
  end;
end;

procedure CmdFlash(const N: Integer; const Force: string);
var
  S: TDriveSnapshot;
begin
  S := CollectSnapshot(FindDrive(N), Db, MakeOptions(True, False, False, Force));
  try
    OutLn('Модель: ' + S.Info.Model + ', прошивка: ' + S.Info.Firmware);
    PrintFlash(S.Flash);
    if (not S.Flash.Supported) and S.Smart.Available and (S.Smart.ControllerHint <> '') then
      OutLn('По данным SMART контроллер: ' + S.Smart.ControllerHint);
  finally
    S.Free;
  end;
end;

procedure CmdTrim(const N: Integer);
var
  S: TDriveSnapshot;
begin
  S := CollectSnapshot(FindDrive(N), Db, MakeOptions(False, True, False, ''));
  try
    PrintKv(BuildTrimKv(S.Trim));
  finally
    S.Free;
  end;
end;

procedure CmdHmb(const N: Integer);
var
  S: TDriveSnapshot;
begin
  S := CollectSnapshot(FindDrive(N), Db, MakeOptions(False, False, True, ''));
  try
    if not S.Hmb.Available then
      OutLn('HMB: нет данных. ' + S.Hmb.Note)
    else
    begin
      OutLn('HMB поддерживается: ' + IfThen(S.Hmb.Supported, 'да', 'нет'));
      OutLn(Format('  Preferred Size: %d КБ', [S.Hmb.PreferredKB]));
      OutLn(Format('  Minimum Size:   %d КБ', [S.Hmb.MinimumKB]));
      OutLn('  Включён:        ' + IfThen(S.Hmb.Enabled, 'да', 'нет/неизвестно'));
      if S.Hmb.Note <> '' then
        OutLn('  ' + S.Hmb.Note);
    end;
  finally
    S.Free;
  end;
end;

procedure CmdBench(const N: Integer);
var
  Cfg: TBenchConfig;
  Res: TBenchResult;
  Mode: string;
  LastPrint: UInt64;

begin
  Cfg := Default(TBenchConfig);
  Cfg.DriveIndex := N;
  Mode := LowerCase(GetOption('mode', 'read'));
  Cfg.Mode := bmRawRead;
  if (Mode = 'file') or (Mode = 'file-rw') or (Mode = 'rw') then
    Cfg.Mode := bmFileReadWrite;
  Cfg.Seconds := GetOptionInt('seconds', 5);
  Cfg.BlockSize := GetOptionInt('block', 4096);
  Cfg.QueueDepth := GetOptionInt('queue', 4);
  Cfg.FileSizeMB := GetOptionInt('size', 256);
  Cfg.FilePath := GetOption('path', '');
  OutLn(Format('Бенчмарк: %s, блок %d Б, очередь %d, длительность %d с, область %d МБ',
    [IfThen(Cfg.Mode = bmRawRead, 'случайное чтение с диска (read-only)', 'случайные чтение+запись в файл'),
     Cfg.BlockSize, Cfg.QueueDepth, Cfg.Seconds, Cfg.FileSizeMB]));
  LastPrint := GetTickCount64;
  Res := RunBenchmark(Cfg,
    procedure(const DoneOps: UInt64; const ElapsedSec: Double)
    begin
      if GetTickCount64 - LastPrint >= 500 then
      begin
        LastPrint := GetTickCount64;
        OutRaw(#13 + Format('  Выполняется: %d оп/с, %.1f с   ', [Round(DoneOps / ElapsedSec), ElapsedSec]));
      end;
    end,
    nil, nil);
  Writeln;
  if not Res.Ok then
  begin
    OutLn('Ошибка: ' + Res.ErrorMessage);
    Halt(1);
  end;
  OutLn(Format('Операций: %d, передано: %s, время: %.2f с', [Res.Operations, FormatBytes(Res.BytesTransferred), Res.Seconds]));
  OutLn(Format('IOPS: %.0f   Скорость: %.1f МБ/с', [Res.Iops, Res.MBps]));
  OutLn(Format('Задержка: avg %.3f мс, min %.3f мс, max %.3f мс', [Res.AvgLatencyMs, Res.MinLatencyMs, Res.MaxLatencyMs]));
  if Res.Cancelled then
    OutLn('(тест прерван пользователем)');
end;

procedure CmdReport(const N: Integer; const AFileName: string);
var
  S: TDriveSnapshot;
  Opt: TCollectOptions;
begin
  if AFileName = '' then
  begin
    OutLn('Ошибка: укажите файл отчёта (.html, .json или .md)');
    Halt(1);
  end;
  Opt := DefaultCollectOptions;
  S := CollectSnapshot(FindDrive(N), Db, Opt);
  try
    SaveReport(S, AFileName);
    OutLn('Отчёт сохранён: ' + ExpandFileName(AFileName));
  finally
    S.Free;
  end;
end;

procedure CmdErase(const N: Integer);
var
  D: TDriveInfo;
  Kind: string;
  Confirm: string;
  Dev: TStorageDevice;
  Err: string;
  K: TSecureEraseKind;
begin
  Confirm := GetOption('confirm', '');
  Kind := LowerCase(GetOption('kind', 'user'));
  if Confirm <> 'ERASE' then
  begin
    OutLn('ВНИМАНИЕ: Secure Erase уничтожает ВСЕ данные на накопителе без возможности восстановления.');
    OutLn('Для подтверждения добавьте: --confirm=ERASE');
    Halt(1);
  end;
  if Kind = 'crypto' then
    K := seCrypto
  else if Kind = 'user' then
    K := seUserData
  else
  begin
    OutLn('Ошибка: --kind=user|crypto');
    Halt(1);
  end;
  D := FindDrive(N);
  Dev := TStorageDevice.Create(D);
  try
    if Dev.NvmeSecureErase(K, Err) then
      OutLn('Команда Secure Erase (Format NVM, SES=' + IntToStr(Ord(K) + 1) + ') отправлена. Перезагрузите/переподключите накопитель.')
    else
    begin
      OutLn('Ошибка: ' + Err);
      Halt(1);
    end;
  finally
    Dev.Free;
  end;
end;

var
  Cmd, Force, OutFile: string;
  N: Integer;
begin
  SetConsoleOutputCP(CP_UTF8);
  SetConsoleCP(CP_UTF8);

  if ParamCount < 1 then
  begin
    PrintUsage;
    Halt(1);
  end;

  Cmd := LowerCase(ParamStr(1));
  Db := TNandDatabase.Create;
  try
    if not Db.LoadDefault then
      OutLn('Предупреждение: база NAND не загружена: ' + Db.ErrorMessage);

    if (Cmd = 'help') or (Cmd = '--help') or (Cmd = '-h') then
      PrintUsage
    else if Cmd = 'list' then
      PrintDriveList
    else
    begin
      if ParamCount < 2 then
      begin
        OutLn('Ошибка: укажите номер накопителя. См. ssdchecker_cli list');
        Halt(1);
      end;
      if not TryStrToInt(ParamStr(2), N) then
      begin
        OutLn('Ошибка: номер накопителя должен быть числом');
        Halt(1);
      end;
      if Cmd = 'info' then
        CmdInfo(N)
      else if Cmd = 'smart' then
        CmdSmart(N)
      else if Cmd = 'flash' then
      begin
        Force := LowerCase(GetOption('controller', 'auto'));
        if Force = 'auto' then
          Force := '';
        if (Force = '') and (ParamCount >= 3) and not ParamStr(3).StartsWith('--') then
          Force := LowerCase(ParamStr(3));
        CmdFlash(N, Force);
      end
      else if Cmd = 'trim' then
        CmdTrim(N)
      else if Cmd = 'hmb' then
        CmdHmb(N)
      else if Cmd = 'bench' then
        CmdBench(N)
      else if Cmd = 'report' then
      begin
        OutFile := GetOption('out', '');
        if (OutFile = '') and (ParamCount >= 3) then
          OutFile := ParamStr(3);
        CmdReport(N, OutFile);
      end
      else if Cmd = 'erase' then
        CmdErase(N)
      else
      begin
        OutLn('Неизвестная команда: ' + Cmd);
        PrintUsage;
        Halt(1);
      end;
    end;
  finally
    Db.Free;
  end;
end.
