unit SSD.QuickTest;

{ Быстрая проверка наличия реального хранения (аналог ValiDrive):
  - создаёт временный файл (или несколько файлов на FAT32) на всё свободное
    место в выбранной папке и проверяет 576 равномерно распределённых
    участков по 64 КБ (на очень маленьких томах размер участка уменьшается);
  - сначала записывает во все участки уникальные случайные данные, затем
    читает их обратно в другом порядке и сравнивает — это позволяет выявить
    «закольцованное» или фиктивное пространство;
  - исходные файлы пользователя не затрагиваются;
  - после проверки (в том числе при отмене или ошибке) созданные файлы
    автоматически удаляются. }

interface

uses
  System.SysUtils;

type
  TQuickCellStatus = (qcsPending, qcsValidated, qcsReadError, qcsWriteError,
    qcsNoStorage);
  TQuickCheckPhase = (qcpWrite, qcpRead, qcpCleanup);

  TQuickCheckResult = record
    Ok: Boolean;
    Cancelled: Boolean;
    ErrorMessage: string;
    Folder: string;
    Files: TArray<string>;
    FilesDeleted: Integer;
    DeleteError: string;
    TargetBytes: UInt64;
    BlockSize: Cardinal;
    Cells: TArray<TQuickCellStatus>;
    ValidatedCount: Integer;
    ReadErrorCount: Integer;
    WriteErrorCount: Integer;
    NoStorageCount: Integer;
    ElapsedSec: Double;
  end;

  TQuickProgressProc = reference to procedure(ACellIndex: Integer;
    AStatus: TQuickCellStatus; APhase: TQuickCheckPhase;
    ADone, ATotal: Integer);
  TQuickCancelFunc = reference to function: Boolean;

const
  QCHECK_COLS = 32;
  QCHECK_ROWS = 18;
  QCHECK_CELL_COUNT = QCHECK_COLS * QCHECK_ROWS;
  QCHECK_BLOCK_SIZE = 64 * 1024;
  QCHECK_MIN_BLOCK_SIZE = 4096;
  QCHECK_PREFIX = 'ssdchecker_qcheck_';
  QCHECK_EXT = '.bin';
  QCHECK_RESERVE_BYTES = 16 * 1024 * 1024;

function QuickCheckPlanBytes(AFreeBytes, ALimitBytes: UInt64): UInt64;
function QuickCheckBlockSize(ATargetBytes: UInt64): Cardinal;
function QuickCheckCellOffset(ATargetBytes: UInt64; ACellIndex, ACellCount: Integer;
  ABlockSize: Cardinal): UInt64;
function QuickCheckIsTestFileName(const AFileName: string): Boolean;
function QuickCheckFindFiles(const AFolder: string): TArray<string>;
function RunQuickCheck(const AFolder: string; ALimitBytes: UInt64 = 0;
  AProgress: TQuickProgressProc = nil;
  ACancel: TQuickCancelFunc = nil): TQuickCheckResult;

implementation

uses
  Winapi.Windows, System.Classes, System.IOUtils, System.Math,
  SSD.H2Test, SSD.I18n;

function SetFileValidData(hFile: THandle; ValidDataLength: Int64): BOOL; stdcall;
  external 'kernel32.dll' name 'SetFileValidData';

function EnableManageVolumePrivilege: Boolean;
var
  Token: THandle;
  TP: TTokenPrivileges;
  Len: DWORD;
begin
  Result := False;
  if not OpenProcessToken(GetCurrentProcess, TOKEN_ADJUST_PRIVILEGES or TOKEN_QUERY, Token) then
    Exit;
  try
    TP.PrivilegeCount := 1;
    if not LookupPrivilegeValue(nil, SE_MANAGE_VOLUME_NAME, TP.Privileges[0].Luid) then
      Exit;
    TP.Privileges[0].Attributes := SE_PRIVILEGE_ENABLED;
    Len := 0;
    Result := AdjustTokenPrivileges(Token, False, TP, SizeOf(TP), nil, Len) and
      (GetLastError = ERROR_SUCCESS);
  finally
    CloseHandle(Token);
  end;
end;

function QuickCheckPlanBytes(AFreeBytes, ALimitBytes: UInt64): UInt64;
var
  Usable: UInt64;
begin
  Result := 0;
  if AFreeBytes <= QCHECK_RESERVE_BYTES then
    Exit;
  Usable := AFreeBytes - QCHECK_RESERVE_BYTES;
  if (ALimitBytes > 0) and (ALimitBytes < Usable) then
    Usable := ALimitBytes;
  // Выравниваем по минимальному сектору 4 КБ.
  Result := (Usable div QCHECK_MIN_BLOCK_SIZE) * QCHECK_MIN_BLOCK_SIZE;
end;

function QuickCheckBlockSize(ATargetBytes: UInt64): Cardinal;
begin
  Result := QCHECK_BLOCK_SIZE;
  while (Result > QCHECK_MIN_BLOCK_SIZE) and
    (ATargetBytes < UInt64(QCHECK_CELL_COUNT) * Result) do
    Result := Result div 2;
end;

function QuickCheckCellOffset(ATargetBytes: UInt64; ACellIndex, ACellCount: Integer;
  ABlockSize: Cardinal): UInt64;
var
  Span, Off: UInt64;
begin
  Result := 0;
  if (ACellCount <= 0) or (ABlockSize = 0) or (ATargetBytes < ABlockSize) then
    Exit;
  if ACellCount = 1 then
    Exit;
  Span := ATargetBytes - ABlockSize;
  Off := (Span * UInt64(ACellIndex)) div UInt64(ACellCount - 1);
  Off := (Off div QCHECK_MIN_BLOCK_SIZE) * QCHECK_MIN_BLOCK_SIZE;
  if Off > Span then
    Off := (Span div QCHECK_MIN_BLOCK_SIZE) * QCHECK_MIN_BLOCK_SIZE;
  Result := Off;
end;

function QuickCheckIsTestFileName(const AFileName: string): Boolean;
begin
  Result := (Length(AFileName) > Length(QCHECK_PREFIX) + Length(QCHECK_EXT)) and
    SameText(Copy(AFileName, 1, Length(QCHECK_PREFIX)), QCHECK_PREFIX) and
    SameText(ExtractFileExt(AFileName), QCHECK_EXT);
end;

function QuickCheckFindFiles(const AFolder: string): TArray<string>;
var
  Dir, Pattern: string;
  Found: TArray<string>;
  I, N: Integer;
begin
  SetLength(Result, 0);
  Dir := Trim(AFolder);
  while (Length(Dir) > 3) and (Dir[Length(Dir)] in ['\', '/']) do
    Delete(Dir, Length(Dir), 1);
  if (Dir = '') or not DirectoryExists(Dir) then
    Exit;
  Pattern := QCHECK_PREFIX + '*' + QCHECK_EXT;
  try
    Found := TDirectory.GetFiles(Dir, Pattern);
  except
    Exit;
  end;
  N := 0;
  for I := 0 to High(Found) do
    if QuickCheckIsTestFileName(ExtractFileName(Found[I])) then
    begin
      SetLength(Result, N + 1);
      Result[N] := Found[I];
      Inc(N);
    end;
end;

function MakeQuickPath(const AFolder, ABaseName: string; AFileIndex: Integer): string;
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
    Name := Name + QCHECK_EXT;
    if not FileExists(Name) then
      Break;
    Inc(Serial);
  until Serial > 10000;
  Result := Name;
end;

procedure QuickFillPattern(ABuf: PByte; ASize: Cardinal; ASeed: Cardinal);
var
  P: PCardinal;
  S: Cardinal;
  I, N, Tail: Integer;
begin
  S := ASeed;
  if S = 0 then
    S := $9E3779B9;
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
    ABuf[N * 4 + I] := Byte(S shr ((I mod 4) * 8));
end;

function CellSeed(ASalt: Cardinal; ACell: Integer): Cardinal;
begin
  Result := ASalt xor Cardinal(ACell) * Cardinal($9E3779B1) xor
    Cardinal(Cardinal(ACell) shr 16);
  if Result = 0 then
    Result := $5A17C3E1;
end;

function BuildOrder(ACount: Integer; ASeed: Cardinal): TArray<Integer>;
var
  I, J, T: Integer;
  S: Cardinal;
begin
  SetLength(Result, ACount);
  for I := 0 to ACount - 1 do
    Result[I] := I;
  S := ASeed;
  if S = 0 then
    S := $1234567;
  for I := ACount - 1 downto 1 do
  begin
    S := S xor (S shl 13);
    S := S xor (S shr 17);
    S := S xor (S shl 5);
    J := Integer(S mod Cardinal(I + 1));
    T := Result[I];
    Result[I] := Result[J];
    Result[J] := T;
  end;
end;

function CreateQuickHandle(const APath: string; out ADirect: Boolean;
  out AError: string): THandle;
var
  ErrCode: Cardinal;
begin
  AError := '';
  ADirect := True;
  Result := CreateFile(PChar(APath), GENERIC_READ or GENERIC_WRITE,
    FILE_SHARE_READ, nil, CREATE_NEW,
    FILE_ATTRIBUTE_TEMPORARY or FILE_FLAG_NO_BUFFERING, 0);
  if Result <> INVALID_HANDLE_VALUE then
    Exit;
  ErrCode := GetLastError;
  // Некоторые ФС/драйверы не поддерживают unbuffered-режим — пробуем обычный.
  if (ErrCode = ERROR_INVALID_PARAMETER) or (ErrCode = ERROR_NOT_SUPPORTED) then
  begin
    ADirect := False;
    Result := CreateFile(PChar(APath), GENERIC_READ or GENERIC_WRITE,
      FILE_SHARE_READ, nil, CREATE_NEW, FILE_ATTRIBUTE_TEMPORARY, 0);
    if Result <> INVALID_HANDLE_VALUE then
      Exit;
    ErrCode := GetLastError;
  end;
  AError := Format(Localize('Не удалось создать файл %s: %s (код %d)',
    'Failed to create file %s: %s (code %d)'),
    [APath, SysErrorText(ErrCode), ErrCode]);
end;

function PrepareQuickFile(const APath: string; ASize: UInt64;
  var AFullAllocate: Boolean; out ADirect: Boolean; out AError: string): THandle;
var
  ErrCode: Cardinal;
  Bytes: DWORD;
begin
  Result := INVALID_HANDLE_VALUE;
  ADirect := True;
  AError := '';

  // Если процессу доступна привилегия управления томом (запуск от имени
  // администратора на NTFS), выделяем файл целиком без нулевой записи:
  // так проверяются реальные участки по всему объёму.
  if AFullAllocate then
  begin
    Result := CreateQuickHandle(APath, ADirect, AError);
    if Result <> INVALID_HANDLE_VALUE then
    begin
      if SetFilePointerEx(Result, Int64(ASize), nil, FILE_BEGIN) and
        SetEndOfFile(Result) and
        SetFileValidData(Result, Int64(ASize)) then
        Exit;
      ErrCode := GetLastError;
      CloseHandle(Result);
      Result := INVALID_HANDLE_VALUE;
      DeleteFile(PChar(APath));
    end;
    AFullAllocate := False;
  end;

  // Без прав администратора используем разреженный файл: запись идёт только
  // в 576 выбранных участков и не требует нулевой записи гигабайтных промежутков.
  Result := CreateQuickHandle(APath, ADirect, AError);
  if Result = INVALID_HANDLE_VALUE then
    Exit;
  if not DeviceIoControl(Result, FSCTL_SET_SPARSE, nil, 0, nil, 0, Bytes, nil) then
  begin
    ErrCode := GetLastError;
    CloseHandle(Result);
    Result := INVALID_HANDLE_VALUE;
    DeleteFile(PChar(APath));
    AError := Format(Localize(
      'Быстрая проверка на этой файловой системе требует прав администратора (NTFS) или не поддерживается: %s (код %d)',
      'The quick check on this file system requires administrator rights (NTFS) or is not supported: %s (code %d)'),
      [SysErrorText(ErrCode), ErrCode]);
    Exit;
  end;
  if (not SetFilePointerEx(Result, Int64(ASize), nil, FILE_BEGIN)) or
    (not SetEndOfFile(Result)) then
  begin
    ErrCode := GetLastError;
    CloseHandle(Result);
    Result := INVALID_HANDLE_VALUE;
    DeleteFile(PChar(APath));
    AError := Format(Localize(
      'Не удалось выделить место под файл %s: %s (код %d)',
      'Failed to allocate space for %s: %s (code %d)'),
      [ExtractFileName(APath), SysErrorText(ErrCode), ErrCode]);
    Exit;
  end;
end;

function RunQuickCheck(const AFolder: string; ALimitBytes: UInt64;
  AProgress: TQuickProgressProc; ACancel: TQuickCancelFunc): TQuickCheckResult;
var
  Folder, BaseName, Path, Err, DelErr: string;
  FreeBytes, TargetBytes, CumStart, LocalOff, GlobalOff: UInt64;
  Sizes: TArray<UInt64>;
  Handles: array of THandle;
  CellFile: array[0..QCHECK_CELL_COUNT - 1] of Integer;
  CellLocal: array[0..QCHECK_CELL_COUNT - 1] of UInt64;
  Written: array[0..QCHECK_CELL_COUNT - 1] of Boolean;
  Status: array[0..QCHECK_CELL_COUNT - 1] of TQuickCellStatus;
  OrderWrite, OrderRead: TArray<Integer>;
  RawRead, RawPattern: Pointer;
  ReadBuf, PatternBuf: PByte;
  BlockSize: Cardinal;
  CellCount, I, J, K, FileIdx, Done, Deleted: Integer;
  DoneBytes: Cardinal;
  H: THandle;
  Cancelled: Boolean;
  StartTick, EndTick, Freq: Int64;
  Direct, FullAllocate: Boolean;
  Salt: Cardinal;

  procedure Emit(AIndex: Integer; AStatus: TQuickCellStatus;
    APhase: TQuickCheckPhase; ADone: Integer);
  begin
    if (AIndex >= 0) and (AIndex < CellCount) then
      Status[AIndex] := AStatus;
    if Assigned(AProgress) then
      AProgress(AIndex, AStatus, APhase, ADone, CellCount);
  end;

  procedure CleanupFiles;
  var
    N: Integer;
    P, Msg: string;
  begin
    for N := 0 to High(Handles) do
      if (Handles[N] <> INVALID_HANDLE_VALUE) and (Handles[N] <> 0) then
      begin
        CloseHandle(Handles[N]);
        Handles[N] := INVALID_HANDLE_VALUE;
      end;
    Deleted := 0;
    DelErr := '';
    for N := 0 to High(Result.Files) do
    begin
      P := Result.Files[N];
      if not FileExists(P) then
        Continue;
      if System.SysUtils.DeleteFile(P) then
        Inc(Deleted)
      else
      begin
        Msg := SysErrorText(GetLastError);
        if Msg = '' then
          Msg := Localize('неизвестная ошибка', 'unknown error');
        if DelErr <> '' then
          DelErr := DelErr + '; ';
        DelErr := DelErr + P + ': ' + Msg;
      end;
    end;
    Result.FilesDeleted := Deleted;
    Result.DeleteError := DelErr;
  end;

begin
  Result := Default(TQuickCheckResult);
  Folder := Trim(AFolder);
  while (Length(Folder) > 3) and (Folder[Length(Folder)] in ['\', '/']) do
    Delete(Folder, Length(Folder), 1);
  Result.Folder := Folder;
  CellCount := QCHECK_CELL_COUNT;
  SetLength(Result.Cells, CellCount);
  for I := 0 to CellCount - 1 do
  begin
    Result.Cells[I] := qcsPending;
    Status[I] := qcsPending;
    Written[I] := False;
    CellFile[I] := 0;
    CellLocal[I] := 0;
  end;
  BlockSize := QCHECK_BLOCK_SIZE;
  Result.BlockSize := BlockSize;

  if Folder = '' then
  begin
    Result.ErrorMessage := Localize('Не указана папка для быстрой проверки.',
      'No folder specified for the quick check.');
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
  TargetBytes := QuickCheckPlanBytes(FreeBytes, ALimitBytes);
  BlockSize := QuickCheckBlockSize(TargetBytes);
  Result.BlockSize := BlockSize;
  if (TargetBytes < UInt64(CellCount) * BlockSize) or (BlockSize < QCHECK_MIN_BLOCK_SIZE) then
  begin
    Result.ErrorMessage := Localize(
      'Недостаточно свободного места для быстрой проверки (нужно минимум около 2,4 МБ).',
      'Not enough free space for the quick check (at least about 2.4 MB is required).');
    Exit;
  end;
  Result.TargetBytes := TargetBytes;

  QueryPerformanceFrequency(Freq);
  QueryPerformanceCounter(StartTick);
  RawRead := nil;
  RawPattern := nil;
  SetLength(Handles, 0);
  Cancelled := False;
  try
    GetMem(RawRead, BlockSize + 4096);
    GetMem(RawPattern, BlockSize + 4096);
    ReadBuf := PByte((NativeUInt(RawRead) + 4095) and not NativeUInt(4095));
    PatternBuf := PByte((NativeUInt(RawPattern) + 4095) and not NativeUInt(4095));

    // Планируем файлы с учётом ограничения ФС (FAT32 — файлы до 4 ГБ).
    Sizes := H2TestPlanFileSizes(TargetBytes, H2TestMaxFileBytes(Folder), BlockSize);
    if Length(Sizes) = 0 then
    begin
      Result.ErrorMessage := Localize('Не удалось спланировать файлы быстрой проверки.',
        'Failed to plan quick check files.');
      Exit;
    end;

    BaseName := QCHECK_PREFIX + FormatDateTime('yyyymmdd_hhnnss', Now) + '_' +
      IntToStr(GetCurrentProcessId);
    SetLength(Handles, Length(Sizes));
    for I := 0 to High(Handles) do
      Handles[I] := INVALID_HANDLE_VALUE;

    Salt := Cardinal(GetTickCount64 and $FFFFFFFF);
    FullAllocate := EnableManageVolumePrivilege();

    // Создаём файлы и задаём им полный размер (данные пишутся только в 576 мест).
    for I := 0 to High(Sizes) do
    begin
      Path := MakeQuickPath(Folder, BaseName, I);
      H := PrepareQuickFile(Path, Sizes[I], FullAllocate, Direct, Err);
      if H = INVALID_HANDLE_VALUE then
      begin
        Result.ErrorMessage := Err;
        Exit;
      end;
      Handles[I] := H;
      SetLength(Result.Files, Length(Result.Files) + 1);
      Result.Files[High(Result.Files)] := Path;
    end;

    // Привязываем каждый участок к файлу и смещению внутри него.
    for I := 0 to CellCount - 1 do
    begin
      GlobalOff := QuickCheckCellOffset(TargetBytes, I, CellCount, BlockSize);
      CumStart := 0;
      FileIdx := 0;
      for J := 0 to High(Sizes) do
      begin
        if GlobalOff < CumStart + Sizes[J] then
        begin
          FileIdx := J;
          Break;
        end;
        Inc(CumStart, Sizes[J]);
      end;
      CellFile[I] := FileIdx;
      CellLocal[I] := GlobalOff - CumStart;
    end;

    OrderWrite := BuildOrder(CellCount, Salt);
    OrderRead := BuildOrder(CellCount, Salt xor $A5A5A5A5);
    if Assigned(AProgress) then
      AProgress(-1, qcsPending, qcpWrite, 0, CellCount);

    // Фаза записи: пишем уникальный случайный узор в каждый участок.
    Done := 0;
    for K := 0 to High(OrderWrite) do
    begin
      if Assigned(ACancel) and ACancel() then
      begin
        Cancelled := True;
        Break;
      end;
      I := OrderWrite[K];
      QuickFillPattern(PatternBuf, BlockSize, CellSeed(Salt, I));
      if (not SetFilePointerEx(Handles[CellFile[I]], Int64(CellLocal[I]), nil, FILE_BEGIN)) or
        (not WriteFile(Handles[CellFile[I]], PatternBuf^, BlockSize, DoneBytes, nil)) or
        (DoneBytes <> BlockSize) then
      begin
        Emit(I, qcsWriteError, qcpWrite, Done + 1);
      end
      else
      begin
        Written[I] := True;
        Emit(-1, qcsPending, qcpWrite, Done + 1);
      end;
      Inc(Done);
    end;

    // Сбрасываем буферы файлов перед чтением, чтобы не проверять кэш ОС.
    if not Cancelled then
      for I := 0 to High(Handles) do
        if Handles[I] <> INVALID_HANDLE_VALUE then
          FlushFileBuffers(Handles[I]);

    // Фаза чтения: читаем участки в другом порядке и сравниваем данные.
    if not Cancelled then
    begin
      Done := 0;
      if Assigned(AProgress) then
        AProgress(-1, qcsPending, qcpRead, 0, CellCount);
      for K := 0 to High(OrderRead) do
      begin
        if Assigned(ACancel) and ACancel() then
        begin
          Cancelled := True;
          Break;
        end;
        I := OrderRead[K];
        if not Written[I] then
        begin
          if Status[I] <> qcsWriteError then
            Emit(I, qcsWriteError, qcpRead, Done + 1);
          Inc(Done);
          Continue;
        end;
        QuickFillPattern(PatternBuf, BlockSize, CellSeed(Salt, I));
        if (not SetFilePointerEx(Handles[CellFile[I]], Int64(CellLocal[I]), nil, FILE_BEGIN)) or
          (not ReadFile(Handles[CellFile[I]], ReadBuf^, BlockSize, DoneBytes, nil)) or
          (DoneBytes <> BlockSize) then
          Emit(I, qcsReadError, qcpRead, Done + 1)
        else if not CompareMem(ReadBuf, PatternBuf, BlockSize) then
          Emit(I, qcsNoStorage, qcpRead, Done + 1)
        else
          Emit(I, qcsValidated, qcpRead, Done + 1);
        Inc(Done);
      end;
    end;
  finally
    CleanupFiles;
    if RawRead <> nil then
      FreeMem(RawRead);
    if RawPattern <> nil then
      FreeMem(RawPattern);
  end;

  if Assigned(AProgress) and not Cancelled then
    AProgress(-1, qcsPending, qcpCleanup, CellCount, CellCount);

  QueryPerformanceCounter(EndTick);
  if Freq > 0 then
    Result.ElapsedSec := (EndTick - StartTick) / Freq
  else
    Result.ElapsedSec := 0;
  Result.Cancelled := Cancelled;
  for I := 0 to CellCount - 1 do
  begin
    Result.Cells[I] := Status[I];
    case Status[I] of
      qcsValidated: Inc(Result.ValidatedCount);
      qcsReadError: Inc(Result.ReadErrorCount);
      qcsWriteError: Inc(Result.WriteErrorCount);
      qcsNoStorage: Inc(Result.NoStorageCount);
    end;
  end;
  Result.Ok := (not Cancelled) and (Result.ErrorMessage = '') and
    (Result.DeleteError = '') and (Result.ValidatedCount = CellCount);
end;

end.
