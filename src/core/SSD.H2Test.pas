unit SSD.H2Test;

{ Тест записи и проверки свободного места (режим, аналогичный h2testw):
  - последовательно пишет тестовые файлы в выбранную папку на всё свободное место
    (или заданный лимит), затем читает их обратно и сверяет данные;
  - на NTFS/exFAT пишет всё одним файлом, а на FAT32/FAT16 делит объём на
    минимальное число файлов из-за ограничения размера файла;
  - время создания, открытия и закрытия файлов исключается из замера скорости,
    чтобы служебные операции файловой системы не рисовали ложные провалы;
  - созданные файлы не удаляются автоматически, чтобы их можно было удалить
    отдельной кнопкой в интерфейсе;
  - тест работает через файловую систему и не затрагивает таблицу разделов,
    MBR/GPT и пространство перед разделом. }

interface

uses
  System.SysUtils;

type
  TH2TestPhase = (htpWrite, htpVerify);

  TH2TestSample = record
    Phase: TH2TestPhase;
    Fraction: Double;
    SpeedMBps: Double;
    // Накопленные значения на конец интервала — нужны для пересчёта
    // графика под выбранную точность (по времени или по объёму).
    DoneBytes: UInt64;
    ElapsedSec: Double;
  end;

  THtPrecisionMode = (hpmTime, hpmBytes);

  TH2TestConfig = record
    Folder: string;
    LimitMB: Cardinal; // 0 — весь свободный объём с небольшим резервом
    BlockSize: Cardinal;
  end;

  TH2TestResult = record
    Ok: Boolean;
    Cancelled: Boolean;
    ErrorMessage: string;
    Folder: string;
    Files: TArray<string>;
    TotalBytes: UInt64;
    VerifiedBytes: UInt64;
    WriteSeconds: Double;
    ReadSeconds: Double;
    WriteSpeedMBps: Double;
    ReadSpeedMBps: Double;
    ErrorCount: UInt64;
    FirstError: string;
  end;

  TH2TestProgressProc = reference to procedure(const ASample: TH2TestSample;
    APhase: TH2TestPhase; ADoneBytes, ATotalBytes: UInt64; AElapsedSec: Double);
  TH2TestCancelFunc = reference to function: Boolean;
  TH2TestPumpProc = reference to procedure;

const
  H2TEST_PREFIX = 'ssdchecker_h2test_';
  H2TEST_EXT = '.bin';
  H2TEST_DEFAULT_BLOCK = 1024 * 1024;
  H2TEST_RESERVE_BYTES = 16 * 1024 * 1024;

function H2TestGetFreeBytes(const AFolder: string; out AFreeBytes: UInt64;
  out AError: string): Boolean;
function H2TestPlanBytes(AFreeBytes: UInt64; ALimitMB, ABlockSize: Cardinal): UInt64;
function H2TestPlanFileSizes(ATotalBytes, AMaxFileBytes: UInt64;
  ABlockSize: Cardinal): TArray<UInt64>;
function H2TestMaxFileBytes(const AFolder: string): UInt64;
function H2TestIsTestFileName(const AFileName: string): Boolean;
function H2TestFindFiles(const AFolder: string): TArray<string>;
function H2TestDeleteFiles(const AFiles: array of string; out ADeleted: Integer;
  out AError: string): Boolean;
function RunH2Test(const ACfg: TH2TestConfig; AProgress: TH2TestProgressProc = nil;
  ACancel: TH2TestCancelFunc = nil; APump: TH2TestPumpProc = nil): TH2TestResult;
function BuildHtGraphSeries(const ARaw: TArray<TH2TestSample>;
  APhase: TH2TestPhase; AMode: THtPrecisionMode; APrecisionValue: Double;
  ATotalBytes: UInt64; AViewL, AViewR: Double;
  AMaxPoints: Integer): TArray<TH2TestSample>;

implementation

uses
  Winapi.Windows, System.Classes, System.Math, System.IOUtils, SSD.Utils, SSD.I18n;

function H2TestCleanFolder(const AFolder: string): string;
begin
  Result := Trim(AFolder);
  while (Length(Result) > 3) and (Result[Length(Result)] in ['\', '/']) do
    Delete(Result, Length(Result), 1);
end;

function H2TestGetFreeBytes(const AFolder: string; out AFreeBytes: UInt64;
  out AError: string): Boolean;
var
  Dir: string;
  FreeAvail, TotalBytes, TotalFree: TULargeInteger;
begin
  Result := False;
  AFreeBytes := 0;
  AError := '';
  Dir := H2TestCleanFolder(AFolder);
  if Dir = '' then
  begin
    AError := Localize('Папка не указана', 'Folder is not specified');
    Exit;
  end;
  if not DirectoryExists(Dir) then
  begin
    AError := Localize('Папка не найдена: ', 'Folder not found: ') + Dir;
    Exit;
  end;
  if not GetDiskFreeSpaceEx(PChar(Dir), FreeAvail, TotalBytes, @TotalFree) then
  begin
    AError := SysErrorText(GetLastError);
    Exit;
  end;
  AFreeBytes := FreeAvail;
  Result := True;
end;

function H2TestPlanBytes(AFreeBytes: UInt64; ALimitMB, ABlockSize: Cardinal): UInt64;
var
  Usable, Wanted: UInt64;
begin
  Result := 0;
  if ABlockSize = 0 then
    ABlockSize := H2TEST_DEFAULT_BLOCK;
  if AFreeBytes <= H2TEST_RESERVE_BYTES then
    Exit;
  Usable := AFreeBytes - H2TEST_RESERVE_BYTES;
  if ALimitMB > 0 then
  begin
    Wanted := UInt64(ALimitMB) * 1024 * 1024;
    if Wanted < Usable then
      Usable := Wanted;
  end;
  Result := (Usable div ABlockSize) * ABlockSize;
end;

function H2TestPlanFileSizes(ATotalBytes, AMaxFileBytes: UInt64;
  ABlockSize: Cardinal): TArray<UInt64>;
var
  TotalBlocks, MaxBlocks, BaseBlocks, ExtraBlocks, Blocks: UInt64;
  FileCount, I: Integer;
begin
  SetLength(Result, 0);
  if ABlockSize = 0 then
    ABlockSize := H2TEST_DEFAULT_BLOCK;
  TotalBlocks := ATotalBytes div ABlockSize;
  if TotalBlocks = 0 then
    Exit;

  // AMaxFileBytes = 0 означает отсутствие ограничения: пишем одним файлом.
  if AMaxFileBytes = 0 then
  begin
    SetLength(Result, 1);
    Result[0] := TotalBlocks * ABlockSize;
    Exit;
  end;

  MaxBlocks := AMaxFileBytes div ABlockSize;
  if MaxBlocks = 0 then
    MaxBlocks := 1;
  FileCount := Integer((TotalBlocks + MaxBlocks - 1) div MaxBlocks);
  if FileCount < 1 then
    FileCount := 1;

  // Делим объём на примерно равные файлы, чтобы не упираться в предел ФС.
  BaseBlocks := TotalBlocks div UInt64(FileCount);
  ExtraBlocks := TotalBlocks mod UInt64(FileCount);
  SetLength(Result, FileCount);
  for I := 0 to FileCount - 1 do
  begin
    Blocks := BaseBlocks;
    if UInt64(I) < ExtraBlocks then
      Inc(Blocks);
    Result[I] := Blocks * ABlockSize;
  end;
end;

function H2TestIsTestFileName(const AFileName: string): Boolean;
begin
  Result := (Length(AFileName) > Length(H2TEST_PREFIX) + Length(H2TEST_EXT)) and
    SameText(Copy(AFileName, 1, Length(H2TEST_PREFIX)), H2TEST_PREFIX) and
    SameText(ExtractFileExt(AFileName), H2TEST_EXT);
end;

function H2TestFindFiles(const AFolder: string): TArray<string>;
var
  Dir, Pattern: string;
  Found: TArray<string>;
  I, N: Integer;
begin
  SetLength(Result, 0);
  Dir := H2TestCleanFolder(AFolder);
  if (Dir = '') or not DirectoryExists(Dir) then
    Exit;
  Pattern := H2TEST_PREFIX + '*' + H2TEST_EXT;
  try
    Found := TDirectory.GetFiles(Dir, Pattern);
  except
    Exit;
  end;
  N := 0;
  for I := 0 to High(Found) do
    if H2TestIsTestFileName(ExtractFileName(Found[I])) then
    begin
      SetLength(Result, N + 1);
      Result[N] := Found[I];
      Inc(N);
    end;
end;

function H2TestDeleteFiles(const AFiles: array of string; out ADeleted: Integer;
  out AError: string): Boolean;
var
  I: Integer;
  Path, Msg: string;
begin
  ADeleted := 0;
  AError := '';
  for I := 0 to High(AFiles) do
  begin
    Path := AFiles[I];
    // Удаляем только файлы с нашим префиксом — чужие файлы не трогаем.
    if not H2TestIsTestFileName(ExtractFileName(Path)) then
      Continue;
    if not FileExists(Path) then
      Continue;
    if System.SysUtils.DeleteFile(Path) then
      Inc(ADeleted)
    else
    begin
      Msg := SysErrorText(GetLastError);
      if Msg = '' then
        Msg := Localize('неизвестная ошибка', 'unknown error');
      if AError <> '' then
        AError := AError + '; ';
      AError := AError + Path + ': ' + Msg;
    end;
  end;
  Result := AError = '';
end;

procedure FillPattern(ABuf: PByte; ASize: Cardinal; ASeed: Cardinal);
var
  P: PCardinal;
  S: Cardinal;
  I, N, Tail: Integer;
begin
  S := ASeed;
  if S = 0 then
    S := $1234567;
  N := Integer(ASize div 4);
  P := PCardinal(ABuf);
  for I := 0 to N - 1 do
  begin
    S := S xor (S shl 13);
    S := S xor (S shr 17);
    S := S xor (S shl 5);
    P^ := S;
    Inc(P);
  end;
  Tail := Integer(ASize) - N * 4;
  for I := 0 to Tail - 1 do
  begin
    S := S xor (S shl 13);
    S := S xor (S shr 17);
    S := S xor (S shl 5);
    ABuf[N * 4 + I] := Byte(S and $FF);
  end;
end;

function BlockSeed(ASalt: Cardinal; ABlockIndex: UInt64): Cardinal;
begin
  Result := ASalt xor Cardinal(ABlockIndex) xor
    (Cardinal(ABlockIndex shr 32) * Cardinal($9E3779B1));
  if Result = 0 then
    Result := $5A17C3E1;
end;

function MakeUniquePath(const AFolder, ABaseName: string; AFileIndex: Integer): string;
var
  Serial: Integer;
  Name: string;
begin
  Serial := 0;
  repeat
    Name := IncludeTrailingPathDelimiter(AFolder) + ABaseName + '_' +
      Format('%.3d', [AFileIndex]);
    if Serial > 0 then
      Name := Name + '_' + IntToStr(Serial);
    Name := Name + H2TEST_EXT;
    if not FileExists(Name) then
      Break;
    Inc(Serial);
  until Serial > 10000;
  Result := Name;
end;

function H2TestMaxFileBytes(const AFolder: string): UInt64;
var
  Root: string;
  FsName: array[0..MAX_PATH] of Char;
  MaxCompLen, Flags: Cardinal;
begin
  // Неизвестная ФС: безопасный предел 4 ГиБ - 1 байт (как у FAT32).
  Result := UInt64(4) * 1024 * 1024 * 1024 - 1;
  Root := ExtractFileDrive(H2TestCleanFolder(AFolder));
  if Root = '' then
    Exit;
  if Root[Length(Root)] <> PathDelim then
    Root := Root + PathDelim;
  FillChar(FsName, SizeOf(FsName), 0);
  if not GetVolumeInformation(PChar(Root), nil, 0, nil, MaxCompLen, Flags,
    PChar(@FsName[0]), Length(FsName)) then
    Exit;

  if SameText(FsName, 'exFAT') or SameText(FsName, 'NTFS') or
     SameText(FsName, 'ReFS') then
    Result := 0 // без ограничения: весь объём одним файлом
  else if SameText(FsName, 'FAT32') then
    Result := UInt64(4) * 1024 * 1024 * 1024 - 1
  else if SameText(FsName, 'FAT16') or SameText(FsName, 'FAT') then
    Result := UInt64(2) * 1024 * 1024 * 1024 - 1
  else if SameText(FsName, 'FAT12') then
    Result := UInt64(16) * 1024 * 1024 - 1;
end;

function OpenDataFile(const APath: string; AWrite, ACreateNew: Boolean;
  out ADirect: Boolean; out AError: string): THandle;
var
  Access, Flags, Disposition, ErrCode: Cardinal;
begin
  AError := '';
  ADirect := True;
  if AWrite then
    Access := GENERIC_READ or GENERIC_WRITE
  else
    Access := GENERIC_READ;
  if ACreateNew then
    Disposition := CREATE_NEW
  else
    Disposition := OPEN_EXISTING;
  Flags := FILE_FLAG_NO_BUFFERING;
  Result := CreateFile(PChar(APath), Access, FILE_SHARE_READ, nil, Disposition,
    Flags, 0);
  if Result <> INVALID_HANDLE_VALUE then
    Exit;
  ErrCode := GetLastError;
  // На некоторых ФС/устройствах unbuffered-режим недоступен — пробуем обычный ввод-вывод.
  if (ErrCode = ERROR_INVALID_PARAMETER) or (ErrCode = ERROR_NOT_SUPPORTED) then
  begin
    ADirect := False;
    Result := CreateFile(PChar(APath), Access, FILE_SHARE_READ, nil, Disposition, 0, 0);
    if Result <> INVALID_HANDLE_VALUE then
      Exit;
    ErrCode := GetLastError;
  end;
  if ACreateNew then
    AError := Format(Localize('Не удалось создать файл %s: %s (код %d)',
      'Failed to create file %s: %s (code %d)'),
      [APath, SysErrorText(ErrCode), ErrCode])
  else
    AError := Format(Localize('Не удалось открыть файл %s: %s (код %d)',
      'Failed to open file %s: %s (code %d)'),
      [APath, SysErrorText(ErrCode), ErrCode]);
end;

function RunH2Test(const ACfg: TH2TestConfig; AProgress: TH2TestProgressProc;
  ACancel: TH2TestCancelFunc; APump: TH2TestPumpProc): TH2TestResult;
const
  // Базовый сбор графика — максимально подробный (10 точек/с); более
  // крупная точность получается пересчётом в BuildHtGraphSeries.
  SAMPLE_INTERVAL_SEC = 0.1;
var
  Folder, BaseName, Path, Err, IoError: string;
  FreeBytes, TotalBytes, ChunkBytes, PhaseDone, LastSampleBytes: UInt64;
  SampleElapsedSec: Double;
  BlockSize, Salt, Written, ReadCount, ErrCode: Cardinal;
  FileSizes, PlannedSizes: TArray<UInt64>;
  FileIdx, FileCount, BlockIdx: Integer;
  GlobalBlock, BlocksInFile: UInt64;
  Freq, StartTick, PhaseStartTick, LastSampleTick, LastPumpTick, NowTick: Int64;
  WriteOverheadTicks, ReadOverheadTicks: Int64;
  OpStartTick, OpEndTick, CloseStartTick, CloseEndTick: Int64;
  Phase: TH2TestPhase;
  Cancelled: Boolean;
  RawWork, RawRead, RawPattern: Pointer;
  WorkBuf, ReadBuf, PatternBuf: PByte;
  H: THandle;
  Direct: Boolean;
  Sample: TH2TestSample;
  Dt, LastSampleSpeed: Double;

  procedure AddCreatedFile(const APath: string; ASize: UInt64);
  begin
    FileCount := Length(Result.Files);
    SetLength(Result.Files, FileCount + 1);
    Result.Files[FileCount] := APath;
    SetLength(FileSizes, FileCount + 1);
    FileSizes[FileCount] := ASize;
  end;

  procedure EmitSample(AForce: Boolean);
  var
    NowT, DtSec: Int64;
    Done: UInt64;
    SpeedNow: Double;
  begin
    QueryPerformanceCounter(NowT);
    if not AForce then
    begin
      DtSec := NowT - LastSampleTick;
      if (DtSec / Freq) < SAMPLE_INTERVAL_SEC then
        Exit;
    end;
    Done := PhaseDone;
    Dt := (NowT - LastSampleTick) / Freq;
    if Dt <= 0.000001 then
      Dt := 0.000001;
    if (Done = LastSampleBytes) and (LastSampleSpeed > 0) then
      SpeedNow := LastSampleSpeed
    else
    begin
      SpeedNow := ((Done - LastSampleBytes) / 1e6) / Dt;
      if SpeedNow < 0 then
        SpeedNow := 0;
    end;
    LastSampleSpeed := SpeedNow;
    Sample.Phase := Phase;
    SampleElapsedSec := SampleElapsedSec + Dt;
    if TotalBytes > 0 then
      Sample.Fraction := Done / TotalBytes
    else
      Sample.Fraction := 0;
    Sample.SpeedMBps := SpeedNow;
    Sample.DoneBytes := Done;
    Sample.ElapsedSec := SampleElapsedSec;
    if Assigned(AProgress) then
      AProgress(Sample, Phase, Done, TotalBytes, (NowT - StartTick) / Freq);
    LastSampleTick := NowT;
    LastSampleBytes := Done;
  end;

  procedure PumpAndCheckCancel;
  var
    NowT: Int64;
  begin
    if Cancelled then
      Exit;
    NowT := GetTickCount64;
    if NowT - LastPumpTick >= 20 then
    begin
      LastPumpTick := NowT;
      if Assigned(APump) then
        APump();
    end;
    if Assigned(ACancel) and ACancel() then
      Cancelled := True;
  end;

  procedure BeginPhase(APhase: TH2TestPhase);
  begin
    Phase := APhase;
    PhaseDone := 0;
    LastSampleBytes := 0;
    LastSampleSpeed := 0;
    SampleElapsedSec := 0;
    QueryPerformanceCounter(PhaseStartTick);
    LastSampleTick := PhaseStartTick;
  end;

begin
  Result := Default(TH2TestResult);
  Folder := H2TestCleanFolder(ACfg.Folder);
  Result.Folder := Folder;
  BlockSize := ACfg.BlockSize;
  if BlockSize = 0 then
    BlockSize := H2TEST_DEFAULT_BLOCK;
  if (BlockSize < 4096) or (BlockSize > 16 * 1024 * 1024) or (BlockSize mod 4096 <> 0) then
  begin
    Result.ErrorMessage := Localize('Некорректный размер блока теста', 'Invalid test block size');
    Exit;
  end;
  if Folder = '' then
  begin
    Result.ErrorMessage := Localize('Не указана папка для тестовых файлов',
      'Folder for test files is not specified');
    Exit;
  end;
  if not DirectoryExists(Folder) then
  begin
    Result.ErrorMessage := Localize('Папка не найдена: ', 'Folder not found: ') + Folder;
    Exit;
  end;
  if not H2TestGetFreeBytes(Folder, FreeBytes, Err) then
  begin
    Result.ErrorMessage := Err;
    Exit;
  end;
  TotalBytes := H2TestPlanBytes(FreeBytes, ACfg.LimitMB, BlockSize);
  if TotalBytes < BlockSize then
  begin
    Result.ErrorMessage := Localize('Недостаточно свободного места для теста',
      'Not enough free space for the test');
    Exit;
  end;
  Result.TotalBytes := TotalBytes;

  QueryPerformanceFrequency(Freq);
  QueryPerformanceCounter(StartTick);
  LastPumpTick := GetTickCount64;
  Salt := Cardinal(GetTickCount64 and $FFFFFFFF);
  IoError := '';
  Cancelled := False;
  FileCount := 0;
  GlobalBlock := 0;

  // Выровненные буферы для unbuffered-чтения/записи и проверки.
  RawWork := nil;
  RawRead := nil;
  RawPattern := nil;
  GetMem(RawWork, BlockSize + 4096);
  GetMem(RawRead, BlockSize + 4096);
  GetMem(RawPattern, BlockSize + 4096);
  try
    WorkBuf := PByte((NativeUInt(RawWork) + 4095) and not NativeUInt(4095));
    ReadBuf := PByte((NativeUInt(RawRead) + 4095) and not NativeUInt(4095));
    PatternBuf := PByte((NativeUInt(RawPattern) + 4095) and not NativeUInt(4095));

    BaseName := H2TEST_PREFIX + FormatDateTime('yyyymmdd_hhnnss', Now) + '_' +
      IntToStr(GetTickCount64 mod 100000);

    // ---------- Фаза записи ----------
    BeginPhase(htpWrite);
    WriteOverheadTicks := 0;

    // На NTFS/exFAT пишем весь объём одним файлом, на FAT32 делим на
    // минимальное число файлов — так границ файлов почти нет.
    PlannedSizes := H2TestPlanFileSizes(TotalBytes,
      H2TestMaxFileBytes(Folder), BlockSize);
    GlobalBlock := 0;
    for FileIdx := 0 to High(PlannedSizes) do
    begin
      if Cancelled then
        Break;
      ChunkBytes := PlannedSizes[FileIdx];
      if ChunkBytes = 0 then
        Continue;
      Path := MakeUniquePath(Folder, BaseName, FileIdx);

      // Создаём файл сразу в рабочем потоке и без предварительного
      // SetEndOfFile: выделение сотен мегабайт заранее — главный источник
      // долгих пауз на SD-карте. Время создания/закрытия файла исключаем
      // из расчёта скорости, чтобы это не выглядело провалом записи.
      QueryPerformanceCounter(OpStartTick);
      H := OpenDataFile(Path, True, True, Direct, Err);
      QueryPerformanceCounter(OpEndTick);
      Inc(WriteOverheadTicks, OpEndTick - OpStartTick);
      if H = INVALID_HANDLE_VALUE then
      begin
        IoError := Err;
        Break;
      end;
      AddCreatedFile(Path, ChunkBytes);

      // Новый файл — новый интервал замера: пауза на границе файла
      // не должна попадать в первый замер скорости следующего файла.
      LastSampleTick := OpEndTick;
      LastSampleBytes := PhaseDone;
      LastSampleSpeed := 0;

      try
        BlocksInFile := ChunkBytes div BlockSize;
        for BlockIdx := 0 to Integer(BlocksInFile) - 1 do
        begin
          if Cancelled then
            Break;
          PumpAndCheckCancel;
          if Cancelled then
            Break;

          FillPattern(WorkBuf, BlockSize, BlockSeed(Salt, GlobalBlock));
          if (not WriteFile(H, WorkBuf^, BlockSize, Written, nil)) or (Written <> BlockSize) then
          begin
            Err := SysErrorText(GetLastError);
            IoError := Format(Localize('Ошибка записи %s (блок %d): %s (код %d)',
              'Write error %s (block %d): %s (code %d)'),
              [ExtractFileName(Path), BlockIdx, Err, GetLastError]);
            Break;
          end;
          Inc(GlobalBlock);
          Inc(PhaseDone, BlockSize);
          // На границе файла принудительно закрываем интервал замера,
          // чтобы последние блоки файла вошли в график без искажения.
          if BlockIdx = Integer(BlocksInFile) - 1 then
            EmitSample(True)
          else
            EmitSample(False);
          PumpAndCheckCancel;
          if Cancelled then
            Break;
        end;
      finally
        QueryPerformanceCounter(CloseStartTick);
        CloseHandle(H);
        QueryPerformanceCounter(CloseEndTick);
        Inc(WriteOverheadTicks, CloseEndTick - CloseStartTick);
      end;
      if Cancelled or (IoError <> '') then
        Break;
    end;
    QueryPerformanceCounter(NowTick);
    Result.WriteSeconds := Max((NowTick - PhaseStartTick - WriteOverheadTicks) / Freq,
      0.000001);
    Result.WriteSpeedMBps := (PhaseDone / 1e6) / Result.WriteSeconds;

    // Сбрасываем данные всех файлов один раз после фазы записи,
    // а не на каждой границе файла — иначе график получает ложные провалы.
    if (not Cancelled) and (IoError = '') then
    begin
      for FileIdx := 0 to High(Result.Files) do
      begin
        if Assigned(ACancel) and ACancel() then
        begin
          Cancelled := True;
          Break;
        end;
        H := CreateFile(PChar(Result.Files[FileIdx]), GENERIC_WRITE, FILE_SHARE_READ,
          nil, OPEN_EXISTING, 0, 0);
        if H = INVALID_HANDLE_VALUE then
        begin
          ErrCode := GetLastError;
          IoError := Format(Localize('Не удалось открыть %s для сброса данных: %s (код %d)',
            'Failed to open %s for flushing data: %s (code %d)'),
            [ExtractFileName(Result.Files[FileIdx]), SysErrorText(ErrCode), ErrCode]);
          Break;
        end;
        try
          if not FlushFileBuffers(H) then
          begin
            ErrCode := GetLastError;
            IoError := Format(Localize('Ошибка сброса данных %s: %s (код %d)',
              'Data flush error %s: %s (code %d)'),
              [ExtractFileName(Result.Files[FileIdx]), SysErrorText(ErrCode), ErrCode]);
            Break;
          end;
        finally
          CloseHandle(H);
        end;
        if Assigned(APump) then
          APump();
      end;
    end;

    // ---------- Фаза проверки ----------
    if (not Cancelled) and (IoError = '') then
    begin
      BeginPhase(htpVerify);
      ReadOverheadTicks := 0;
      GlobalBlock := 0;
      for FileIdx := 0 to High(Result.Files) do
      begin
        if Cancelled then
          Break;
        QueryPerformanceCounter(OpStartTick);
        H := OpenDataFile(Result.Files[FileIdx], False, False, Direct, Err);
        QueryPerformanceCounter(OpEndTick);
        Inc(ReadOverheadTicks, OpEndTick - OpStartTick);
        if H = INVALID_HANDLE_VALUE then
        begin
          IoError := Err;
          Break;
        end;

        // Как и при записи, открытие/закрытие файла не включаем в замер чтения.
        LastSampleTick := OpEndTick;
        LastSampleBytes := PhaseDone;
        LastSampleSpeed := 0;
        try
          BlocksInFile := FileSizes[FileIdx] div BlockSize;
          for BlockIdx := 0 to Integer(BlocksInFile) - 1 do
          begin
            if Cancelled then
              Break;
            PumpAndCheckCancel;
            if Cancelled then
              Break;

            if (not ReadFile(H, ReadBuf^, BlockSize, ReadCount, nil)) or (ReadCount <> BlockSize) then
            begin
              Err := SysErrorText(GetLastError);
              IoError := Format(Localize('Ошибка чтения %s (блок %d): %s (код %d)',
                'Read error %s (block %d): %s (code %d)'),
                [ExtractFileName(Result.Files[FileIdx]), BlockIdx, Err, GetLastError]);
              Break;
            end;
            FillPattern(PatternBuf, BlockSize, BlockSeed(Salt, GlobalBlock));
            if not CompareMem(ReadBuf, PatternBuf, BlockSize) then
            begin
              Inc(Result.ErrorCount);
              if Result.FirstError = '' then
                Result.FirstError := Format(Localize('Несовпадение данных: %s, смещение %s',
                  'Data mismatch: %s, offset %s'),
                  [ExtractFileName(Result.Files[FileIdx]),
                   FormatBytes(Int64(GlobalBlock) * BlockSize)]);
            end;
            Inc(GlobalBlock);
            Inc(PhaseDone, BlockSize);
            Inc(Result.VerifiedBytes, BlockSize);
            if BlockIdx = Integer(BlocksInFile) - 1 then
              EmitSample(True)
            else
              EmitSample(False);
            PumpAndCheckCancel;
            if Cancelled then
              Break;
          end;
        finally
          QueryPerformanceCounter(CloseStartTick);
          CloseHandle(H);
          QueryPerformanceCounter(CloseEndTick);
          Inc(ReadOverheadTicks, CloseEndTick - CloseStartTick);
        end;
        if Cancelled or (IoError <> '') then
          Break;
      end;
      QueryPerformanceCounter(NowTick);
      Result.ReadSeconds := Max((NowTick - PhaseStartTick - ReadOverheadTicks) / Freq,
        0.000001);
      if PhaseDone > 0 then
        Result.ReadSpeedMBps := (PhaseDone / 1e6) / Result.ReadSeconds;
    end;
  finally
    if RawWork <> nil then
      FreeMem(RawWork);
    if RawRead <> nil then
      FreeMem(RawRead);
    if RawPattern <> nil then
      FreeMem(RawPattern);
  end;

  Result.Cancelled := Cancelled;
  Result.ErrorMessage := IoError;
  if (not Cancelled) and (Result.ErrorMessage = '') and (Result.ErrorCount > 0) then
    Result.ErrorMessage := Result.FirstError;
  Result.Ok := (not Cancelled) and (Result.ErrorMessage = '') and (Result.ErrorCount = 0);
end;

function BuildHtGraphSeries(const ARaw: TArray<TH2TestSample>;
  APhase: TH2TestPhase; AMode: THtPrecisionMode; APrecisionValue: Double;
  ATotalBytes: UInt64; AViewL, AViewR: Double;
  AMaxPoints: Integer): TArray<TH2TestSample>;
var
  I, OutN: Integer;
  PrevDone, CurDone, IntBytes, TotalBytes: UInt64;
  PrevFrac, CurFrac, PrevElapsed, CurElapsed, IntTime: Double;
  TotalTime, ViewSpan, Step, VisibleMetric: Double;
  PosMetric, StopMetric, BucketEnd, PieceEnd: Double;
  BucketBytes, BucketTime, FracAtEnd, PieceBytes, PieceTime: Double;
  HaveAccum, IsBytes: Boolean;
  Sample: TH2TestSample;

  procedure EmitBucket;
  begin
    if (not HaveAccum) or (BucketTime <= 0) then
      Exit;
    if (FracAtEnd < AViewL - 1e-9) or (FracAtEnd > AViewR + 1e-9) then
    begin
      BucketBytes := 0;
      BucketTime := 0;
      HaveAccum := False;
      Exit;
    end;
    Sample := Default(TH2TestSample);
    Sample.Phase := APhase;
    Sample.Fraction := FracAtEnd;
    Sample.SpeedMBps := (BucketBytes / 1e6) / BucketTime;
    SetLength(Result, OutN + 1);
    Result[OutN] := Sample;
    Inc(OutN);
    BucketBytes := 0;
    BucketTime := 0;
    HaveAccum := False;
  end;

begin
  SetLength(Result, 0);
  OutN := 0;
  if Length(ARaw) = 0 then
    Exit;

  TotalTime := 0;
  TotalBytes := ATotalBytes;
  for I := High(ARaw) downto 0 do
    if ARaw[I].Phase = APhase then
    begin
      TotalTime := ARaw[I].ElapsedSec;
      if TotalBytes = 0 then
        TotalBytes := ARaw[I].DoneBytes;
      Break;
    end;
  if TotalTime <= 0 then
    Exit;

  ViewSpan := AViewR - AViewL;
  if ViewSpan <= 1e-9 then
    ViewSpan := 1;
  IsBytes := AMode = hpmBytes;
  Step := APrecisionValue;

  if IsBytes then
  begin
    if Step < 1 then
      Step := H2TEST_DEFAULT_BLOCK;
    if AMaxPoints > 0 then
    begin
      VisibleMetric := TotalBytes * ViewSpan;
      if (VisibleMetric > 0) and (VisibleMetric / Step > AMaxPoints) then
        Step := VisibleMetric / AMaxPoints;
    end;
    if Step < 1 then
      Step := 1;
  end
  else
  begin
    if Step <= 0 then
      Step := 0.25;
    if AMaxPoints > 0 then
    begin
      VisibleMetric := TotalTime * ViewSpan;
      if (VisibleMetric > 0) and (VisibleMetric / Step > AMaxPoints) then
        Step := VisibleMetric / AMaxPoints;
    end;
    if Step < 0.001 then
      Step := 0.001;
  end;

  PrevDone := 0;
  PrevFrac := 0;
  PrevElapsed := 0;
  BucketBytes := 0;
  BucketTime := 0;
  FracAtEnd := 0;
  HaveAccum := False;

  for I := 0 to High(ARaw) do
  begin
    if ARaw[I].Phase <> APhase then
      Continue;
    CurDone := ARaw[I].DoneBytes;
    CurFrac := ARaw[I].Fraction;
    CurElapsed := ARaw[I].ElapsedSec;
    if CurDone < PrevDone then
      CurDone := PrevDone;
    if CurElapsed < PrevElapsed then
      CurElapsed := PrevElapsed;
    IntBytes := CurDone - PrevDone;
    IntTime := CurElapsed - PrevElapsed;

    // Точки вне видимой области не пересчитываем.
    if CurFrac < AViewL - 1e-12 then
    begin
      PrevDone := CurDone;
      PrevFrac := CurFrac;
      PrevElapsed := CurElapsed;
      Continue;
    end;
    if PrevFrac > AViewR + 1e-12 then
      Break;

    if (IntBytes > 0) and (IntTime > 0) then
    begin
      if IsBytes then
      begin
        PosMetric := PrevDone;
        StopMetric := CurDone;
      end
      else
      begin
        PosMetric := PrevElapsed;
        StopMetric := CurElapsed;
      end;

      while PosMetric < StopMetric - 1e-12 do
      begin
        BucketEnd := (Floor(PosMetric / Step) + 1) * Step;
        if BucketEnd <= PosMetric + 1e-12 then
          BucketEnd := PosMetric + Step;
        if BucketEnd < StopMetric then
          PieceEnd := BucketEnd
        else
          PieceEnd := StopMetric;

        if IsBytes then
        begin
          PieceBytes := PieceEnd - PosMetric;
          PieceTime := IntTime * (PieceBytes / IntBytes);
          FracAtEnd := PrevFrac + (CurFrac - PrevFrac) *
            ((PieceEnd - PrevDone) / IntBytes);
        end
        else
        begin
          PieceTime := PieceEnd - PosMetric;
          PieceBytes := IntBytes * (PieceTime / IntTime);
          FracAtEnd := PrevFrac + (CurFrac - PrevFrac) *
            ((PieceEnd - PrevElapsed) / IntTime);
        end;

        BucketBytes := BucketBytes + PieceBytes;
        BucketTime := BucketTime + PieceTime;
        HaveAccum := True;
        PosMetric := PieceEnd;

        if PieceEnd >= BucketEnd - 1e-9 then
          EmitBucket;
      end;
    end;

    PrevDone := CurDone;
    PrevFrac := CurFrac;
    PrevElapsed := CurElapsed;
  end;
  EmitBucket;
end;

end.
