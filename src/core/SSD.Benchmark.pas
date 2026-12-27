unit SSD.Benchmark;

{ Random read/write benchmark.
  - bmRawRead: read-only random reads from \\.\PhysicalDriveN (safe, no writes)
  - bmFileReadWrite: random read+write on a temporary test file (unbuffered I/O)
  Uses unbuffered I/O (FILE_FLAG_NO_BUFFERING) with 4096-byte aligned buffers. }

interface

uses
  System.SysUtils, System.Classes, SSD.Types;

function RunBenchmark(const ACfg: TBenchConfig; AProgress: TBenchProgressProc = nil;
  ACancel: TBenchCancelFunc = nil; APump: TBenchPumpProc = nil): TBenchResult;

implementation

uses
  Winapi.Windows, SSD.WinApi, SSD.I18n;

const
  FILE_FLAG_NO_BUFFERING_ = $20000000;

type
  TBenchShared = class
  public
    Stop: Boolean;
    constructor Create;
  end;

  TBenchWorker = class(TThread)
  private
    FIndex: Integer;
    FPath: string;
    FIsWrite: Boolean;
    FBlockSize: Cardinal;
    FAreaBytes: UInt64;
    FBaseOffset: UInt64;
    FHandle: THandle;
    FShared: TBenchShared;
    OpenError: string;
    procedure OpenFile;
  public
    Ops: UInt64;
    Bytes: UInt64;
    LatencySumTicks: Double;
    LatencyMinTicks: Int64;
    LatencyMaxTicks: Int64;
    constructor Create(AIndex: Integer; const APath: string; AIsWrite: Boolean;
      ABlockSize: Cardinal; AAreaBytes, ABaseOffset: UInt64; AShared: TBenchShared);
    procedure Execute; override;
  end;

constructor TBenchShared.Create;
begin
  inherited;
  Stop := False;
end;

constructor TBenchWorker.Create(AIndex: Integer; const APath: string; AIsWrite: Boolean;
  ABlockSize: Cardinal; AAreaBytes, ABaseOffset: UInt64; AShared: TBenchShared);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FIndex := AIndex;
  FPath := APath;
  FIsWrite := AIsWrite;
  FBlockSize := ABlockSize;
  FAreaBytes := AAreaBytes;
  FBaseOffset := ABaseOffset;
  FShared := AShared;
  FHandle := INVALID_HANDLE_VALUE;
  LatencyMinTicks := High(Int64);
  LatencyMaxTicks := 0;
end;

procedure TBenchWorker.OpenFile;
var
  Access, ShareMode, Flags: Cardinal;
begin
  if FIsWrite then
  begin
    Access := GENERIC_READ or GENERIC_WRITE;
    ShareMode := FILE_SHARE_READ or FILE_SHARE_WRITE;
  end
  else
  begin
    Access := GENERIC_READ;
    ShareMode := FILE_SHARE_READ or FILE_SHARE_WRITE;
  end;
  Flags := FILE_FLAG_NO_BUFFERING_;
  FHandle := CreateFile(PChar(FPath), Access, ShareMode, nil, OPEN_EXISTING, Flags, 0);
  if FHandle = INVALID_HANDLE_VALUE then
  begin
    if GetLastError = ERROR_ACCESS_DENIED then
      OpenError := Localize(
        'Отказано в доступе. Запустите программу от имени администратора (код 5).',
        'Access denied. Run the application as administrator (code 5).')
    else
      OpenError := Format(Localize('%s (код %d)', '%s (code %d)'), [SysErrorText(GetLastError), GetLastError]);
  end;
end;

procedure TBenchWorker.Execute;
var
  Raw, Buf: PByte;
  ReadCount: DWORD;
  Overlapped: TOverlapped;
  T0, T1, Freq, Lat: Int64;
  Offset: UInt64;
  Ok: BOOL;
  I: Integer;
  RngState: UInt32;
  NumBlocks: UInt64;
begin
  OpenFile;
  if FHandle = INVALID_HANDLE_VALUE then
    Exit;

  GetMem(Raw, FBlockSize + 4096);
  try
    Buf := PByte((NativeUInt(Raw) + 4095) and not NativeUInt(4095));
    RngState := Cardinal(GetCurrentThreadId) xor (Cardinal(FIndex + 1) * $9E3779B1);
    if RngState = 0 then
      RngState := $1234567;
    for I := 0 to Integer(FBlockSize) - 1 do
    begin
      RngState := RngState xor (RngState shl 13);
      RngState := RngState xor (RngState shr 17);
      RngState := RngState xor (RngState shl 5);
      Buf[I] := Byte(RngState and $FF);
    end;

    QueryPerformanceFrequency(Freq);
    NumBlocks := FAreaBytes div FBlockSize;
    while not FShared.Stop do
    begin
      // Fast xorshift for offset selection (thread-local, deterministic)
      RngState := RngState xor (RngState shl 13);
      RngState := RngState xor (RngState shr 17);
      RngState := RngState xor (RngState shl 5);
      if NumBlocks > 0 then
        Offset := FBaseOffset + (UInt64(RngState) mod NumBlocks) * FBlockSize
      else
        Offset := FBaseOffset;

      ZeroMemory(@Overlapped, SizeOf(Overlapped));
      Overlapped.Offset := DWORD(Offset and $FFFFFFFF);
      Overlapped.OffsetHigh := DWORD(Offset shr 32);

      QueryPerformanceCounter(T0);
      if FIsWrite then
        Ok := WriteFile(FHandle, Buf^, FBlockSize, ReadCount, @Overlapped)
      else
        Ok := ReadFile(FHandle, Buf^, FBlockSize, ReadCount, @Overlapped);
      QueryPerformanceCounter(T1);
      if not Ok then
      begin
        // Stop the whole run on first I/O error
        FShared.Stop := True;
        Break;
      end;
      Lat := T1 - T0;
      Inc(Ops);
      Inc(Bytes, ReadCount);
      LatencySumTicks := LatencySumTicks + Lat;
      if Lat < LatencyMinTicks then
        LatencyMinTicks := Lat;
      if Lat > LatencyMaxTicks then
        LatencyMaxTicks := Lat;
    end;
  finally
    CloseHandle(FHandle);
    FreeMem(Raw);
  end;
end;

function AlignUp64(AValue, AAlign: UInt64): UInt64; inline;
begin
  Result := (AValue + AAlign - 1) div AAlign * AAlign;
end;

function RunBenchmark(const ACfg: TBenchConfig; AProgress: TBenchProgressProc;
  ACancel: TBenchCancelFunc; APump: TBenchPumpProc): TBenchResult;
var
  Shared: TBenchShared;
  Workers: array of TBenchWorker;
  I: Integer;
  Path: string;
  IsWrite: Boolean;
  AreaBytes, BaseOffset, DiskSize: UInt64;
  H: THandle;
  Len: Int64;
  Returned: Cardinal;
  WorkersDone: Boolean;
  TStart, TNow, TStop, Freq: Int64;
  Elapsed: Double;
  TotalOps, TotalBytes: UInt64;
  SumTicks, AvgTicks: Double;
  MinTicks, MaxTicks: Int64;
  CancelledByUser: Boolean;
  FileCreated: Boolean;
  ErrCode: Cardinal;
begin
  Result := Default(TBenchResult);
  Result.Ok := False;
  CancelledByUser := False;
  FileCreated := False;
  Shared := nil;
  try
    // Validate parameters
    if (ACfg.BlockSize < 4096) or (ACfg.BlockSize > 1048576) or (ACfg.BlockSize mod 4096 <> 0) then
    begin
      Result.ErrorMessage := Localize('Размер блока должен быть кратен 4096 (4 КБ .. 1 МБ)',
        'Block size must be a multiple of 4096 (4 KB .. 1 MB)');
      Exit;
    end;
    if (ACfg.QueueDepth < 1) or (ACfg.QueueDepth > 64) then
    begin
      Result.ErrorMessage := Localize('Глубина очереди должна быть от 1 до 64',
        'Queue depth must be between 1 and 64');
      Exit;
    end;
    if (ACfg.Seconds < 1) or (ACfg.Seconds > 600) then
    begin
      Result.ErrorMessage := Localize('Длительность теста должна быть от 1 до 600 секунд',
        'Test duration must be between 1 and 600 seconds');
      Exit;
    end;
    if ACfg.FileSizeMB < 16 then
    begin
      Result.ErrorMessage := Localize('Размер области теста должен быть не менее 16 МБ',
        'Test area size must be at least 16 MB');
      Exit;
    end;
    AreaBytes := UInt64(ACfg.FileSizeMB) * 1024 * 1024;
    BaseOffset := 0;
    IsWrite := False;

    if ACfg.Mode = bmRawRead then
    begin
      Path := '\\.\PhysicalDrive' + IntToStr(ACfg.DriveIndex);
      H := CreateFile(PChar(Path), GENERIC_READ, FILE_SHARE_READ or FILE_SHARE_WRITE, nil, OPEN_EXISTING, 0, 0);
      if H = INVALID_HANDLE_VALUE then
      begin
        ErrCode := GetLastError;
        if ErrCode = ERROR_ACCESS_DENIED then
          Result.ErrorMessage := Localize(
            'Отказано в доступе. Запустите программу от имени администратора (код 5).',
            'Access denied. Run the application as administrator (code 5).')
        else
          Result.ErrorMessage := Format(Localize('%s (код %d)', '%s (code %d)'), [SysErrorText(ErrCode), ErrCode]);
        Exit;
      end;
      try
        Len := 0;
        Returned := 0;
        if not DeviceIoControl(H, IOCTL_DISK_GET_LENGTH_INFO, nil, 0, @Len, SizeOf(Len), Returned, nil) or (Len <= 0) then
        begin
          Result.ErrorMessage := Localize('Не удалось определить размер диска: ',
            'Failed to determine the disk size: ') + SysErrorText(GetLastError);
          Exit;
        end;
        DiskSize := UInt64(Len);
        if AreaBytes > DiskSize then
          AreaBytes := (DiskSize div ACfg.BlockSize) * ACfg.BlockSize;
        if AreaBytes < ACfg.BlockSize * 16 then
        begin
          Result.ErrorMessage := Localize('Диск слишком мал для выбранной области теста',
            'The disk is too small for the selected test area');
          Exit;
        end;
        // Pick a random aligned window inside the disk (read-only, any location is safe)
        if DiskSize > AreaBytes then
          BaseOffset := UInt64(GetTickCount64) mod ((DiskSize - AreaBytes) div ACfg.BlockSize) * ACfg.BlockSize
        else
          BaseOffset := 0;
      finally
        CloseHandle(H);
      end;
    end
    else
    begin
      // File-based read+write test
      Path := ACfg.FilePath;
      if Path = '' then
        Path := IncludeTrailingPathDelimiter(GetEnvironmentVariable('TEMP')) + 'ssdchecker_bench.tmp';
      if FileExists(Path) then
      begin
        // Do not overwrite an arbitrary user file; require a dedicated temp file name
        Path := ExtractFilePath(Path) + 'ssdchecker_bench_' + FormatDateTime('yyyymmdd_hhnnss', Now) + '.tmp';
      end;
      H := CreateFile(PChar(Path), GENERIC_READ or GENERIC_WRITE, 0, nil, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, 0);
      if H = INVALID_HANDLE_VALUE then
      begin
        ErrCode := GetLastError;
        Result.ErrorMessage := Localize('Не удалось создать тестовый файл: ',
          'Failed to create the test file: ') + Format(Localize('%s (код %d)', '%s (code %d)'),
          [SysErrorText(ErrCode), ErrCode]);
        Exit;
      end;
      FileCreated := True;
      try
        // Preallocate the file so random reads and writes operate inside the chosen area
        if not SetFilePointerEx(H, Int64(AreaBytes), nil, FILE_BEGIN) or not SetEndOfFile(H) then
        begin
          Result.ErrorMessage := Localize('Не удалось задать размер тестового файла: ',
            'Failed to set the test file size: ') + SysErrorText(GetLastError);
          Exit;
        end;
      finally
        CloseHandle(H);
      end;
      IsWrite := True;
    end;

    Shared := TBenchShared.Create;
    SetLength(Workers, ACfg.QueueDepth);
    for I := 0 to ACfg.QueueDepth - 1 do
      Workers[I] := TBenchWorker.Create(I, Path, IsWrite, ACfg.BlockSize, AreaBytes, BaseOffset, Shared);
    for I := 0 to High(Workers) do
      Workers[I].Start;

    QueryPerformanceFrequency(Freq);
    QueryPerformanceCounter(TStart);
    TStop := TStart;

    repeat
      Sleep(20);
      WorkersDone := True;
      for I := 0 to High(Workers) do
        if not Workers[I].Finished then
        begin
          WorkersDone := False;
          Break;
        end;
      QueryPerformanceCounter(TNow);
      Elapsed := (TNow - TStart) / Freq;
      if Assigned(AProgress) then
      begin
        TotalOps := 0;
        for I := 0 to High(Workers) do
          Inc(TotalOps, Workers[I].Ops);
        AProgress(TotalOps, Elapsed);
      end;
      if Assigned(APump) then
        APump();
      if (not WorkersDone) and ((Elapsed >= ACfg.Seconds) or (Assigned(ACancel) and ACancel())) then
      begin
        if Assigned(ACancel) and ACancel() then
          CancelledByUser := True;
        Shared.Stop := True;
        QueryPerformanceCounter(TStop);
      end;
    until WorkersDone;

    QueryPerformanceCounter(TNow);
    if TStop = TStart then
      TStop := TNow;

    TotalOps := 0;
    TotalBytes := 0;
    SumTicks := 0;
    MinTicks := High(Int64);
    MaxTicks := 0;
    for I := 0 to High(Workers) do
    begin
      Workers[I].WaitFor;
      Inc(TotalOps, Workers[I].Ops);
      Inc(TotalBytes, Workers[I].Bytes);
      SumTicks := SumTicks + Workers[I].LatencySumTicks;
      if Workers[I].LatencyMinTicks < MinTicks then
        MinTicks := Workers[I].LatencyMinTicks;
      if Workers[I].LatencyMaxTicks > MaxTicks then
        MaxTicks := Workers[I].LatencyMaxTicks;
      if (Workers[I].OpenError <> '') and (Result.ErrorMessage = '') then
        Result.ErrorMessage := Workers[I].OpenError;
    end;

    Elapsed := (TStop - TStart) / Freq;
    if Elapsed < 0.000001 then
      Elapsed := 0.000001;
    Result.Operations := TotalOps;
    Result.BytesTransferred := TotalBytes;
    Result.Seconds := Elapsed;
    Result.Iops := TotalOps / Elapsed;
    Result.MBps := (TotalBytes / 1e6) / Elapsed;
    if TotalOps > 0 then
    begin
      AvgTicks := SumTicks / TotalOps;
      Result.AvgLatencyMs := AvgTicks / Freq * 1000;
      if MinTicks <> High(Int64) then
        Result.MinLatencyMs := MinTicks / Freq * 1000;
      Result.MaxLatencyMs := MaxTicks / Freq * 1000;
    end;
    Result.Cancelled := CancelledByUser;
    if Result.ErrorMessage <> '' then
      Result.Ok := False
    else if (Result.Operations = 0) and not CancelledByUser then
    begin
      Result.ErrorMessage := Localize('Ни одна операция не выполнена (ошибка ввода-вывода)',
        'No operations completed (I/O error)');
      Result.Ok := False;
    end
    else
      Result.Ok := True;
  finally
    for I := 0 to High(Workers) do
      Workers[I].Free;
    Shared.Free;
    if FileCreated then
      System.SysUtils.DeleteFile(Path);
  end;
end;

end.
