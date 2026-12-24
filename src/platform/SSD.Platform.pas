unit SSD.Platform;

{ Windows storage access layer: drive enumeration, ATA/SCSI pass-through,
  NVMe protocol queries and NVMe vendor admin commands. }

interface

uses
  System.SysUtils, Winapi.Windows, SSD.Types, SSD.WinApi;

type
  EStorageError = class(Exception);

  TStorageDevice = class
  private
    FInfo: TDriveInfo;
    FHandle: THandle;
    FHasWriteAccess: Boolean;
    function EnsureHandle(AWantWrite: Boolean; out AError: string): THandle;
    function QueryProperty(APropertyId, AQueryType: Cardinal; ABuffer: Pointer; ABufferSize: Cardinal;
      out AReturned: Cardinal): Boolean;
    function QueryProtocolNvme(APropertyId, ADataType, ARequestValue, ARequestSubValue: Cardinal;
      ADataLength: Cardinal; out AData: TBytes; out AReturned: Cardinal): Boolean;
  public
    constructor Create(const AInfo: TDriveInfo);
    destructor Destroy; override;

    property Info: TDriveInfo read FInfo;

    function ReadAtaIdentify: TAtaIdentifyInfo;
    function ReadAtaSmart: TSmartInfo;
    function ReadNvmeIdentify: TNvmeIdentifyInfo;
    function ReadNvmeHealth: TNvmeHealth;
    function ReadNvmeHmb: THmbInfo;
    function ReadTrimInfo: TTrimInfo;

    { Low-level pass-through primitives. All return False and fill AError on failure. }
    function AtaPassThrough(const ATaskfile: TAtaTaskfile; const ADataOut: TBytes;
      ADataInLen: Cardinal; out ADataIn: TBytes; out AError: string;
      AUseDma: Boolean = False): Boolean;
    function ScsiAtaPassThrough16(AProtocol: Byte; const ARegs: TAtaTaskfile;
      const ADataOut: TBytes; ADataInLen: Cardinal; out ADataIn: TBytes;
      out AError: string): Boolean;
    { Универсальная SCSI pass-through команда с 16-байтовым CDB
      (IOCTL_SCSI_PASS_THROUGH_DIRECT с буферизованным резервным путём). }
    function ScsiPassThrough(const ACdb: TBytes; const ADataOut: TBytes;
      ADataInLen: Cardinal; out ADataIn: TBytes; out AError: string): Boolean;
    function NvmeAdmin(AOpcode: Byte; ANSID, ACDW10, ACDW11, ACDW12, ACDW13, ACDW14,
      ACDW15, ADataInLen: Cardinal; const ADataOut: TBytes; out ADataIn: TBytes;
      out AError: string): Boolean;
    function NvmeSecureErase(AKind: TSecureEraseKind; out AError: string): Boolean;

    class function EnumerateDrives: TArray<TDriveInfo>;
  end;

function MakeAtaTaskfile(ACommand, AFeatures, ACount, ALbaLow, ALbaMid, ALbaHigh, ADevice: Byte): TAtaTaskfile;
function AccessErrorMessage(AErrorCode: Cardinal): string;

implementation

uses
  System.IOUtils, System.StrUtils, SSD.Smart, SSD.Utils;

function MakeAtaTaskfile(ACommand, AFeatures, ACount, ALbaLow, ALbaMid, ALbaHigh, ADevice: Byte): TAtaTaskfile;
begin
  Result.Features := AFeatures;
  Result.SectorCount := ACount;
  Result.SectorNumber := ALbaLow;
  Result.CylinderLow := ALbaMid;
  Result.CylinderHigh := ALbaHigh;
  Result.DeviceHead := ADevice;
  Result.Command := ACommand;
  Result.PrevFeatures := 0;
  Result.PrevSectorCount := 0;
  Result.PrevSectorNumber := 0;
  Result.PrevCylinderLow := 0;
  Result.PrevCylinderHigh := 0;
  Result.UsePrevious := False;
end;

function AccessErrorMessage(AErrorCode: Cardinal): string;
begin
  if AErrorCode = ERROR_ACCESS_DENIED then
    Result := 'Отказано в доступе. Запустите программу от имени администратора (код 5).'
  else
    Result := Format('%s (код %d)', [SysErrorMessage(AErrorCode), AErrorCode]);
end;

function AlignUp(AValue, AAlign: NativeUInt): NativeUInt; inline;
begin
  Result := (AValue + AAlign - 1) and not (AAlign - 1);
end;

function GetAnsiZ(ABuffer: PByte; ABufferSize, AOffset: Integer): string;
var
  P: PAnsiChar;
  Len: Integer;
begin
  Result := '';
  if (AOffset <= 0) or (AOffset >= ABufferSize) then
    Exit;
  P := PAnsiChar(ABuffer + AOffset);
  Len := 0;
  while (AOffset + Len < ABufferSize) and (Len < 256) and (P[Len] <> #0) do
    Inc(Len);
  SetString(Result, P, Len);
  Result := Result.Trim;
end;

function PtrToUInt64(P: Pointer): UInt64; inline;
begin
  Result := UInt64(P);
end;

function ReadUInt32At(ABuffer: PByte; AOffset: Integer): Cardinal; inline;
begin
  Result := PCardinal(ABuffer + AOffset)^;
end;

procedure WriteUInt32At(ABuffer: PByte; AOffset: Integer; AValue: Cardinal); inline;
begin
  PCardinal(ABuffer + AOffset)^ := AValue;
end;

function TStorageDevice.EnsureHandle(AWantWrite: Boolean; out AError: string): THandle;
var
  ExistingRw: Boolean;
begin
  AError := '';
  ExistingRw := FHasWriteAccess;
  if (FHandle <> INVALID_HANDLE_VALUE) and ((not AWantWrite) or ExistingRw) then
    Exit(FHandle);

  if FHandle <> INVALID_HANDLE_VALUE then
  begin
    CloseHandle(FHandle);
    FHandle := INVALID_HANDLE_VALUE;
  end;

  FHandle := CreateFile(PChar(FInfo.DevicePath), GENERIC_READ or GENERIC_WRITE,
    FILE_SHARE_READ or FILE_SHARE_WRITE, nil, OPEN_EXISTING, 0, 0);
  if FHandle <> INVALID_HANDLE_VALUE then
  begin
    FHasWriteAccess := True;
    Exit(FHandle);
  end;

  // Read-only or attribute-only access fallback (works for metadata queries without admin rights)
  FHandle := CreateFile(PChar(FInfo.DevicePath), GENERIC_READ,
    FILE_SHARE_READ or FILE_SHARE_WRITE, nil, OPEN_EXISTING, 0, 0);
  if FHandle <> INVALID_HANDLE_VALUE then
  begin
    FHasWriteAccess := False;
    if not AWantWrite then
      Exit(FHandle);
  end;

  if FHandle = INVALID_HANDLE_VALUE then
  begin
    FHandle := CreateFile(PChar(FInfo.DevicePath), 0,
      FILE_SHARE_READ or FILE_SHARE_WRITE, nil, OPEN_EXISTING, 0, 0);
    if FHandle <> INVALID_HANDLE_VALUE then
      FHasWriteAccess := False;
  end;

  if FHandle = INVALID_HANDLE_VALUE then
  begin
    AError := AccessErrorMessage(GetLastError);
    Exit(INVALID_HANDLE_VALUE);
  end;
  if AWantWrite and not FHasWriteAccess then
  begin
    AError := 'Отказано в доступе. Запустите программу от имени администратора (код 5).';
    Exit(INVALID_HANDLE_VALUE);
  end;
  Result := FHandle;
end;

constructor TStorageDevice.Create(const AInfo: TDriveInfo);
begin
  inherited Create;
  FInfo := AInfo;
  FHandle := INVALID_HANDLE_VALUE;
  FHasWriteAccess := False;
  // Диагностика группируется по дню и диску, чтобы дампы одного диска
  // не перезаписывались при переключении на другой диск.
  SetDiagDriveContext(Format('disk%d_%s_%s', [AInfo.Index, AInfo.Model, AInfo.Serial]));
end;

destructor TStorageDevice.Destroy;
begin
  if FHandle <> INVALID_HANDLE_VALUE then
    CloseHandle(FHandle);
  inherited;
end;

class function TStorageDevice.EnumerateDrives: TArray<TDriveInfo>;
var
  I: Integer;
  H: THandle;
  Path, Model, Vendor, Product: string;
  Buf: TBytes;
  Returned: Cardinal;
  Info: TDriveInfo;
  Desc: PByte;
  DescSize, BusVal, VendorOff, ProductOff, SerialOff, SerialOff2: Integer;
  LenBuf: Int64;
  LenInfoSize: Cardinal;
  BytesPerSector: Cardinal;
  SeekBuf: TBytes;
  SeekKnown, SeekPenalty: Boolean;
begin
  SetLength(Result, 0);
  for I := 0 to 31 do
  begin
    Path := '\\.\PhysicalDrive' + IntToStr(I);
    H := CreateFile(PChar(Path), 0, FILE_SHARE_READ or FILE_SHARE_WRITE, nil, OPEN_EXISTING, 0, 0);
    if H = INVALID_HANDLE_VALUE then
      Continue;
    Info := Default(TDriveInfo);
    Info.Index := I;
    Info.DevicePath := Path;
    Info.Bus := dbUnknown;
    Info.BusName := BusNames[dbUnknown];
    Info.IsSsd := False;
    Info.IsNvme := False;
    try
      // 1. Storage device descriptor (model, serial, bus type)
      SetLength(Buf, 1024);
      ZeroMemory(PByte(Buf), Length(Buf));
      PCardinal(@Buf[0])^ := StorageDeviceProperty;
      PCardinal(@Buf[4])^ := 0; // PropertyStandardQuery
      Returned := 0;
      if DeviceIoControl(H, IOCTL_STORAGE_QUERY_PROPERTY, PByte(Buf), 12 + 4, PByte(Buf), Length(Buf), Returned, nil) and (Returned >= 36) then
      begin
        Desc := PByte(Buf);
        DescSize := Length(Buf);
        BusVal := ReadUInt32At(Desc, 28);
        Info.Bus := BusFromOrdinal(BusVal);
        Info.BusName := BusNames[Info.Bus];
        VendorOff := Integer(ReadUInt32At(Desc, 12));
        ProductOff := Integer(ReadUInt32At(Desc, 16));
        SerialOff := Integer(ReadUInt32At(Desc, 24));
        Vendor := GetAnsiZ(Desc, DescSize, VendorOff);
        Product := GetAnsiZ(Desc, DescSize, ProductOff);
        if Vendor <> '' then
          Model := (Vendor + ' ' + Product).Trim
        else
          Model := Product;
        Info.Model := Model;
        Info.Serial := GetAnsiZ(Desc, DescSize, SerialOff);
        SerialOff2 := Integer(ReadUInt32At(Desc, 20));
        Info.Firmware := GetAnsiZ(Desc, DescSize, SerialOff2);
      end;

      // 2. Size
      LenBuf := 0;
      LenInfoSize := 0;
      if DeviceIoControl(H, IOCTL_DISK_GET_LENGTH_INFO, nil, 0, @LenBuf, SizeOf(LenBuf), LenInfoSize, nil) then
        Info.SizeBytes := LenBuf;

      // 3. Geometry (sector size, fallback size)
      SetLength(Buf, 64);
      ZeroMemory(PByte(Buf), Length(Buf));
      Returned := 0;
      if DeviceIoControl(H, IOCTL_DISK_GET_DRIVE_GEOMETRY_EX, nil, 0, PByte(Buf), Length(Buf), Returned, nil) and (Returned >= 32) then
      begin
        BytesPerSector := ReadUInt32At(PByte(Buf), 20);
        Info.SectorSize := BytesPerSector;
        if Info.SizeBytes <= 0 then
          Info.SizeBytes := PInt64(@Buf[24])^;
      end;
      if Info.SectorSize = 0 then
        Info.SectorSize := 512;

      // 4. Seek penalty -> SSD/HDD
      SetLength(SeekBuf, 32);
      ZeroMemory(PByte(SeekBuf), Length(SeekBuf));
      PCardinal(@SeekBuf[0])^ := StorageDeviceSeekPenaltyProperty;
      PCardinal(@SeekBuf[4])^ := 0;
      Returned := 0;
      SeekKnown := DeviceIoControl(H, IOCTL_STORAGE_QUERY_PROPERTY, PByte(SeekBuf), 12 + 4, PByte(SeekBuf), Length(SeekBuf), Returned, nil) and (Returned >= 12);
      if SeekKnown then
      begin
        SeekPenalty := PByte(@SeekBuf[8])^ <> 0;
        Info.IsSsd := not SeekPenalty;
      end;
      Info.IsNvme := Info.Bus = dbNvme;
      if Info.IsNvme then
        Info.IsSsd := True;
      if Info.IsSsd then
        Info.MediaType := 'SSD'
      else if SeekKnown then
        Info.MediaType := 'HDD'
      else
        Info.MediaType := '';

      if (Info.SizeBytes > 0) or (Info.Model <> '') then
      begin
        SetLength(Result, Length(Result) + 1);
        Result[High(Result)] := Info;
      end;
    finally
      CloseHandle(H);
    end;
  end;
end;

function TStorageDevice.QueryProperty(APropertyId, AQueryType: Cardinal; ABuffer: Pointer;
  ABufferSize: Cardinal; out AReturned: Cardinal): Boolean;
var
  H: THandle;
  Err: string;
  Query: array[0..1] of Cardinal;
begin
  Result := False;
  AReturned := 0;
  H := EnsureHandle(False, Err);
  if H = INVALID_HANDLE_VALUE then
    Exit;
  Query[0] := APropertyId;
  Query[1] := AQueryType;
  Result := DeviceIoControl(H, IOCTL_STORAGE_QUERY_PROPERTY, @Query, SizeOf(Query),
    ABuffer, ABufferSize, AReturned, nil);
end;

function TStorageDevice.QueryProtocolNvme(APropertyId, ADataType, ARequestValue,
  ARequestSubValue, ADataLength: Cardinal; out AData: TBytes; out AReturned: Cardinal): Boolean;
var
  H: THandle;
  Err: string;
  Buf: TBytes;
  Total: Integer;
  DescOffset, DataOff, DataLen: Cardinal;
begin
  Result := False;
  SetLength(AData, 0);
  AReturned := 0;
  H := EnsureHandle(False, Err);
  if H = INVALID_HANDLE_VALUE then
    Exit;
  Total := 8 + 40 + Integer(ADataLength);
  SetLength(Buf, Total);
  ZeroMemory(PByte(Buf), Total);
  PCardinal(@Buf[0])^ := APropertyId;
  PCardinal(@Buf[4])^ := 0; // PropertyStandardQuery
  // STORAGE_PROTOCOL_SPECIFIC_DATA starts at offset 8
  PCardinal(@Buf[8 + 0])^ := ProtocolTypeNvme;
  PCardinal(@Buf[8 + 4])^ := ADataType;
  PCardinal(@Buf[8 + 8])^ := ARequestValue;
  PCardinal(@Buf[8 + 12])^ := ARequestSubValue;
  PCardinal(@Buf[8 + 16])^ := 40;
  PCardinal(@Buf[8 + 20])^ := ADataLength;
  PCardinal(@Buf[8 + 24])^ := 0;
  AReturned := 0;
  if not DeviceIoControl(H, IOCTL_STORAGE_QUERY_PROPERTY, PByte(Buf), Total, PByte(Buf), Total, AReturned, nil) then
    Exit;
  if AReturned < 8 + 40 then
    Exit;
  DescOffset := 8;
  DataOff := ReadUInt32At(PByte(Buf), DescOffset + 16);
  DataLen := ReadUInt32At(PByte(Buf), DescOffset + 20);
  if (DataOff < 40) or (DataLen = 0) then
    Exit;
  if DescOffset + DataOff + DataLen > Cardinal(Length(Buf)) then
  begin
    if DescOffset + DataOff >= Cardinal(Length(Buf)) then
      Exit;
    DataLen := Cardinal(Length(Buf)) - DescOffset - DataOff;
  end;
  SetLength(AData, DataLen);
  CopyMemory(PByte(AData), PByte(Buf) + DescOffset + DataOff, DataLen);
  Result := True;
end;

function TStorageDevice.ReadNvmeIdentify: TNvmeIdentifyInfo;
var
  Data: TBytes;
  Returned: Cardinal;
  Ok: Boolean;
  Err: string;
  H: THandle;
begin
  Result := Default(TNvmeIdentifyInfo);
  Result.ErrorMessage := '';
  Ok := QueryProtocolNvme(StorageAdapterProtocolSpecificProperty, NVMeDataTypeIdentify, 1, 0, 4096, Data, Returned);
  if not Ok then
  begin
    // Some stacks only accept the device-level property for Identify
    Ok := QueryProtocolNvme(StorageDeviceProtocolSpecificProperty, NVMeDataTypeIdentify, 1, 0, 4096, Data, Returned);
    if not Ok then
    begin
      H := EnsureHandle(False, Err);
      if H = INVALID_HANDLE_VALUE then
        Result.ErrorMessage := Err
      else
        Result.ErrorMessage := 'NVMe Identify недоступен: ' + AccessErrorMessage(GetLastError);
      Exit;
    end;
  end;
  if Length(Data) < 512 then
  begin
    Result.ErrorMessage := 'NVMe Identify: неожиданный размер ответа';
    Exit;
  end;
  Result.Available := True;
  Result.Raw := Data;
  Result.VID := Le16(Data, 0);
  Result.SSVID := Le16(Data, 2);
  Result.Serial := AsciiTrim(Data, 4, 20);
  Result.Model := AsciiTrim(Data, 24, 40);
  Result.Firmware := AsciiTrim(Data, 64, 8);
  if Length(Data) >= 520 then
  begin
    Result.Namespaces := Le32(Data, 516);
    Result.Oncs := Le16(Data, 520);
    Result.DatasetManagementSupported := (Result.Oncs and $0004) <> 0;
  end;
  if Length(Data) >= 280 then
  begin
    // HMPRE/HMMIN are expressed in 4 KiB units by the NVMe specification
    Result.HmbPreferredKB := Le32(Data, 272) * 4;
    Result.HmbMinimumKB := Le32(Data, 276) * 4;
  end;
end;

function TStorageDevice.ReadNvmeHealth: TNvmeHealth;
var
  Data: TBytes;
  Returned: Cardinal;
  Ok: Boolean;
  Err: string;
  H: THandle;
begin
  Result := Default(TNvmeHealth);
  Ok := QueryProtocolNvme(StorageDeviceProtocolSpecificProperty, NVMeDataTypeLogPage, 2, 0, 512, Data, Returned);
  if not Ok then
    Ok := QueryProtocolNvme(StorageAdapterProtocolSpecificProperty, NVMeDataTypeLogPage, 2, 0, 512, Data, Returned);
  if not Ok then
  begin
    H := EnsureHandle(False, Err);
    if H = INVALID_HANDLE_VALUE then
      Result.ErrorMessage := Err
    else
      Result.ErrorMessage := 'NVMe SMART/Health log недоступен: ' + AccessErrorMessage(GetLastError);
    Result.Overall := hlUnknown;
    Result.Summary := 'Нет данных';
    Exit;
  end;
  Result := ParseNvmeHealthLog(Data);
end;

function TStorageDevice.ReadNvmeHmb: THmbInfo;
var
  Id: TNvmeIdentifyInfo;
  Buf: TBytes;
  H: THandle;
  Err: string;
  Total, Returned: Cardinal;
  Fixed: Cardinal;
begin
  Result := Default(THmbInfo);
  Id := ReadNvmeIdentify;
  if not Id.Available then
  begin
    Result.Available := False;
    Result.Note := Id.ErrorMessage;
    Exit;
  end;
  Result.Available := True;
  Result.PreferredKB := Id.HmbPreferredKB;
  Result.MinimumKB := Id.HmbMinimumKB;
  Result.Supported := (Id.HmbPreferredKB > 0) or (Id.HmbMinimumKB > 0);
  Result.Note := '';

  // Get Features: Host Memory Buffer (FID 0x0D)
  H := EnsureHandle(False, Err);
  if H <> INVALID_HANDLE_VALUE then
  begin
    Total := 8 + 40;
    SetLength(Buf, Total);
    ZeroMemory(PByte(Buf), Total);
    PCardinal(@Buf[0])^ := StorageDeviceProtocolSpecificProperty;
    PCardinal(@Buf[4])^ := 0;
    PCardinal(@Buf[8 + 0])^ := ProtocolTypeNvme;
    PCardinal(@Buf[8 + 4])^ := NVMeDataTypeFeature;
    PCardinal(@Buf[8 + 8])^ := $0D;
    PCardinal(@Buf[8 + 12])^ := 0;
    PCardinal(@Buf[8 + 16])^ := 0;
    PCardinal(@Buf[8 + 20])^ := 0;
    Returned := 0;
    if DeviceIoControl(H, IOCTL_STORAGE_QUERY_PROPERTY, PByte(Buf), Total, PByte(Buf), Total, Returned, nil)
      and (Returned >= 8 + 40) then
    begin
      Fixed := ReadUInt32At(PByte(Buf), 8 + 24);
      Result.Enabled := (Fixed and 1) <> 0;
      Result.Note := Format('HMB Feature (0x0D): 0x%.8X', [Fixed]);
    end
    else
      Result.Note := 'Get Features (HMB) недоступен драйвером';
  end
  else
    Result.Note := Err;
  if Result.Enabled then
    Result.Note := Result.Note + '; HMB включён'
  else
    Result.Note := Result.Note + '; HMB выключен или статус неизвестен';
end;

function TStorageDevice.ReadTrimInfo: TTrimInfo;
var
  Buf: TBytes;
  Returned: Cardinal;
  Ok: Boolean;
  Id: TAtaIdentifyInfo;
  NvId: TNvmeIdentifyInfo;
begin
  Result := Default(TTrimInfo);
  SetLength(Buf, 32);
  ZeroMemory(PByte(Buf), Length(Buf));
  Ok := QueryProperty(StorageDeviceTrimProperty, 0, PByte(Buf), Length(Buf), Returned) and (Returned >= 12);
  if Ok then
  begin
    Result.Available := True;
    Result.TrimEnabled := PByte(@Buf[8])^ <> 0;
    Result.Supported := Result.TrimEnabled;
  end;
  if FInfo.IsNvme then
  begin
    // On NVMe, TRIM is Dataset Management (Deallocate): check Identify Controller ONCS bit 2
    NvId := ReadNvmeIdentify;
    if NvId.Available then
    begin
      Result.Available := True;
      Result.Supported := NvId.DatasetManagementSupported;
      Result.TrimEnabled := Result.Supported;
      Result.DeterministicTrim := False;
      Result.Note := Format('NVMe Dataset Management (Deallocate): %s; ONCS=0x%.4X',
        [IfThen(Result.Supported, 'поддерживается', 'не поддерживается'), NvId.Oncs]);
      Exit;
    end;
  end
  else
  begin
    Id := ReadAtaIdentify;
    if Id.Available then
    begin
      Result.Available := True;
      Result.Supported := Result.Supported or Id.TrimSupported;
      if not Ok then
        Result.TrimEnabled := Id.TrimSupported;
      Result.DeterministicTrim := Id.DeterministicTrim;
      Result.ReadZeroAfterTrim := Id.DeterministicTrim;
    end;
  end;
  if Result.Available then
  begin
    if Result.Supported then
      Result.Note := 'TRIM / Deallocate поддерживается'
    else
      Result.Note := 'TRIM не поддерживается или отключён';
    if Result.DeterministicTrim then
      Result.Note := Result.Note + '; детерминированное чтение после TRIM';
  end
  else
    Result.Note := 'Не удалось получить информацию о TRIM (нужны права администратора?)';
end;

procedure FillAtaTaskfile(P: PAtaPassThroughEx; const ATaskfile: TAtaTaskfile);
begin
  P^.CurrentTaskFile[0] := ATaskfile.Features;
  P^.CurrentTaskFile[1] := ATaskfile.SectorCount;
  P^.CurrentTaskFile[2] := ATaskfile.SectorNumber;
  P^.CurrentTaskFile[3] := ATaskfile.CylinderLow;
  P^.CurrentTaskFile[4] := ATaskfile.CylinderHigh;
  P^.CurrentTaskFile[5] := ATaskfile.DeviceHead;
  P^.CurrentTaskFile[6] := ATaskfile.Command;
  P^.CurrentTaskFile[7] := 0;
  ZeroMemory(@P^.PreviousTaskFile[0], 8);
  if ATaskfile.UsePrevious then
  begin
    P^.PreviousTaskFile[0] := ATaskfile.PrevFeatures;
    P^.PreviousTaskFile[1] := ATaskfile.PrevSectorCount;
    P^.PreviousTaskFile[2] := ATaskfile.PrevSectorNumber;
    P^.PreviousTaskFile[3] := ATaskfile.PrevCylinderLow;
    P^.PreviousTaskFile[4] := ATaskfile.PrevCylinderHigh;
    P^.AtaFlags := P^.AtaFlags or ATA_FLAGS_48BIT_COMMAND;
  end;
end;

// Classic buffered ATA pass-through (IOCTL_ATA_PASS_THROUGH). This is the most
// compatible path on Windows (smartmontools uses it as the primary ATA ioctl).
function AtaTryBuffered(H: THandle; const ATaskfile: TAtaTaskfile; const ADataOut: TBytes;
  ADataInLen: Cardinal; AUseDma: Boolean; out ADataIn: TBytes; out AError: string): Boolean;
var
  Base: Pointer;
  P: PAtaPassThroughEx;
  MaxLen, DataOff, Total: Integer;
  Returned: Cardinal;
  Flags: Word;
  ErrCode: Cardinal;
  Status, ErrReg: Byte;
begin
  Result := False;
  SetLength(ADataIn, 0);
  AError := '';
  MaxLen := Length(ADataOut);
  if Integer(ADataInLen) > MaxLen then
    MaxLen := ADataInLen;
  if MaxLen > 0 then
    DataOff := 512
  else
    DataOff := 64;
  Total := DataOff + MaxLen;
  Base := VirtualAlloc(nil, Total, MEM_COMMIT or MEM_RESERVE, PAGE_READWRITE);
  if Base = nil then
  begin
    AError := 'не удалось выделить буфер';
    Exit;
  end;
  try
    ZeroMemory(Base, Total);
    P := PAtaPassThroughEx(Base);
    P^.Length := SizeOf(TAtaPassThroughEx);
    Flags := 0;
    if Length(ADataOut) > 0 then
      Flags := ATA_FLAGS_DATA_OUT
    else if ADataInLen > 0 then
      Flags := ATA_FLAGS_DATA_IN;
    if AUseDma then
      Flags := Flags or ATA_FLAGS_USE_DMA;
    P^.AtaFlags := Flags;
    P^.DataTransferLength := MaxLen;
    P^.TimeOutValue := 30;
    P^.DataBufferOffset := DataOff;
    if Length(ADataOut) > 0 then
      CopyMemory(PByte(Base) + DataOff, PByte(ADataOut), Length(ADataOut));
    FillAtaTaskfile(P, ATaskfile);

    Returned := 0;
    if not DeviceIoControl(H, IOCTL_ATA_PASS_THROUGH, Base, Total, Base, Total, Returned, nil) then
    begin
      ErrCode := GetLastError;
      AError := AccessErrorMessage(ErrCode);
      Exit;
    end;
    Status := P^.CurrentTaskFile[6];
    ErrReg := P^.CurrentTaskFile[0];
    if (Status and $09) <> 0 then
    begin
      AError := Format('ошибка выполнения (status=0x%.2X, error=0x%.2X)', [Status, ErrReg]);
      Exit;
    end;
    // For DATA_OUT requests Windows may report only the ATA_PASS_THROUGH_EX
    // header size (e.g. 48) in Returned even though the command succeeded;
    // require full length only for data-in transfers.
    if (ADataInLen > 0) and (Length(ADataOut) = 0) and (Returned < Cardinal(ADataInLen)) then
    begin
      AError := Format('неполный ответ (%d из %d байт)', [Returned, ADataInLen]);
      Exit;
    end;
    if ADataInLen > 0 then
    begin
      SetLength(ADataIn, ADataInLen);
      CopyMemory(PByte(ADataIn), PByte(Base) + DataOff, ADataInLen);
    end;
    Result := True;
  finally
    VirtualFree(Base, 0, MEM_RELEASE);
  end;
end;

// Direct ATA pass-through (IOCTL_ATA_PASS_THROUGH_DIRECT) with a page-aligned
// buffer and 4K data offset. Used as the last resort when buffered I/O fails.
function AtaTryDirect(H: THandle; const ATaskfile: TAtaTaskfile; const ADataOut: TBytes;
  ADataInLen: Cardinal; AUseDma: Boolean; out ADataIn: TBytes; out AError: string): Boolean;
var
  Base: Pointer;
  P: PAtaPassThroughEx;
  Total, DataOff, MaxLen: Integer;
  Returned: Cardinal;
  Flags: Word;
  ErrCode: Cardinal;
begin
  Result := False;
  SetLength(ADataIn, 0);
  AError := '';
  MaxLen := Length(ADataOut);
  if Integer(ADataInLen) > MaxLen then
    MaxLen := ADataInLen;
  DataOff := 4096;
  Total := DataOff + MaxLen;
  if Total < DataOff + 512 then
    Total := DataOff + 512;
  Base := VirtualAlloc(nil, Total, MEM_COMMIT or MEM_RESERVE, PAGE_READWRITE);
  if Base = nil then
  begin
    AError := 'не удалось выделить выровненный буфер';
    Exit;
  end;
  try
    ZeroMemory(Base, Total);
    P := PAtaPassThroughEx(Base);
    P^.Length := SizeOf(TAtaPassThroughEx);
    Flags := 0;
    if Length(ADataOut) > 0 then
      Flags := ATA_FLAGS_DATA_OUT or ATA_FLAGS_DRDY_REQUIRED
    else if ADataInLen > 0 then
      Flags := ATA_FLAGS_DATA_IN or ATA_FLAGS_DRDY_REQUIRED;
    if AUseDma then
      Flags := Flags or ATA_FLAGS_USE_DMA;
    P^.AtaFlags := Flags;
    P^.DataTransferLength := MaxLen;
    P^.TimeOutValue := 30;
    P^.DataBufferOffset := DataOff;
    if Length(ADataOut) > 0 then
      CopyMemory(PByte(Base) + DataOff, PByte(ADataOut), Length(ADataOut));
    FillAtaTaskfile(P, ATaskfile);

    Returned := 0;
    if DeviceIoControl(H, IOCTL_ATA_PASS_THROUGH_DIRECT, Base, Total, Base, Total, Returned, nil) then
    begin
      if ADataInLen > 0 then
      begin
        SetLength(ADataIn, ADataInLen);
        CopyMemory(PByte(ADataIn), PByte(Base) + DataOff, ADataInLen);
      end;
      Result := True;
    end
    else
    begin
      ErrCode := GetLastError;
      AError := AccessErrorMessage(ErrCode);
    end;
  finally
    VirtualFree(Base, 0, MEM_RELEASE);
  end;
end;

function TStorageDevice.AtaPassThrough(const ATaskfile: TAtaTaskfile; const ADataOut: TBytes;
  ADataInLen: Cardinal; out ADataIn: TBytes; out AError: string; AUseDma: Boolean): Boolean;
var
  H: THandle;
  Err, DirectErr: string;
  Data: TBytes;
  MaxLen, Blocks: Integer;
  Compatible: Boolean;
  Proto: Byte;
begin
  Result := False;
  SetLength(ADataIn, 0);
  AError := '';
  H := EnsureHandle(True, AError);
  if H = INVALID_HANDLE_VALUE then
    Exit;

  MaxLen := Length(ADataOut);
  if Integer(ADataInLen) > MaxLen then
    MaxLen := ADataInLen;
  Blocks := (MaxLen + 511) div 512;
  // SCSI ATA PASS-THROUGH(16) takes the transfer length from the Sector Count
  // register, so it can only be used when the count matches the data size.
  Compatible := (MaxLen = 0) or (ATaskfile.SectorCount = Blocks);

  // 1) Buffered ATA pass-through (primary, most compatible)
  if AtaTryBuffered(H, ATaskfile, ADataOut, ADataInLen, AUseDma, Data, Err) then
  begin
    ADataIn := Data;
    Exit(True);
  end;
  AError := Format('ATA 0x%.2X: %s', [ATaskfile.Command, Err]);

  // 2) SAT ATA PASS-THROUGH(16) via SCSI port
  if Compatible then
  begin
    if MaxLen = 0 then
      Proto := SAT_PROTO_NON_DATA
    else if Length(ADataOut) > 0 then
      Proto := SAT_PROTO_PIO_OUT
    else
      Proto := SAT_PROTO_PIO_IN;
    if ScsiAtaPassThrough16(Proto, ATaskfile, ADataOut, ADataInLen, Data, Err) then
    begin
      ADataIn := Data;
      Exit(True);
    end;
    AError := AError + ' | SCSI: ' + Err;
  end;

  // 3) Direct ATA pass-through with page-aligned buffer
  if AtaTryDirect(H, ATaskfile, ADataOut, ADataInLen, AUseDma, Data, DirectErr) then
  begin
    ADataIn := Data;
    Exit(True);
  end;
  AError := AError + ' | direct: ' + DirectErr;
end;

function TStorageDevice.ScsiAtaPassThrough16(AProtocol: Byte; const ARegs: TAtaTaskfile;
  const ADataOut: TBytes; ADataInLen: Cardinal; out ADataIn: TBytes; out AError: string): Boolean;
var
  H: THandle;
  Base: Pointer;
  Spt: PScsiPassThroughDirect;
  SptBuf: PScsiPassThrough;
  Sense, DataPtr: PByte;
  MaxLen, TransferLen, DataOff, Total, BufferedDataOff, BufferedSenseOff, BufferedTotal: Integer;
  Cdb, Cdb12: array[0..15] of Byte;
  Returned, ErrCode: Cardinal;
  IsWrite, IsRead: Boolean;
  ScsiStatus, AtaStatus, AtaError: Byte;
  SenseBytes: TBytes;
begin
  Result := False;
  SetLength(ADataIn, 0);
  AError := '';
  H := EnsureHandle(True, AError);
  if H = INVALID_HANDLE_VALUE then
    Exit;

  IsWrite := Length(ADataOut) > 0;
  IsRead := (not IsWrite) and (ADataInLen > 0);
  MaxLen := Length(ADataOut);
  if Integer(ADataInLen) > MaxLen then
    MaxLen := ADataInLen;
  if MaxLen > 0 then
    TransferLen := Integer(AlignUp(MaxLen, 512))
  else
    TransferLen := 0;

  // Page-aligned buffer: SCSI_PASS_THROUGH_DIRECT also requires DMA-aligned data
  DataOff := 512;
  BufferedSenseOff := 64;
  BufferedDataOff := 96;
  BufferedTotal := BufferedDataOff + TransferLen;
  Total := DataOff + TransferLen + 32;
  if BufferedTotal > Total then
    Total := BufferedTotal;
  Base := VirtualAlloc(nil, Total, MEM_COMMIT or MEM_RESERVE, PAGE_READWRITE);
  if Base = nil then
  begin
    AError := 'SCSI ATA PASS-THROUGH: не удалось выделить выровненный буфер';
    Exit;
  end;
  try
    FillChar(Cdb, SizeOf(Cdb), 0);
    Cdb[0] := $85; // ATA PASS-THROUGH(16)
    Cdb[1] := (AProtocol shl 1) and $FE;
    if ARegs.UsePrevious then
    begin
      Cdb[1] := Cdb[1] or 1; // EXTEND=1 (48-bit command)
      Cdb[3] := ARegs.PrevFeatures;
      Cdb[5] := ARegs.PrevSectorCount;
      Cdb[7] := ARegs.PrevSectorNumber;
      Cdb[9] := ARegs.PrevCylinderLow;
      Cdb[11] := ARegs.PrevCylinderHigh;
    end;
    if IsRead then
      Cdb[2] := $2E // CK_COND=1, T_DIR=1, BYT_BLOK=1, T_LENGTH=2
    else if IsWrite then
      Cdb[2] := $26
    else
      Cdb[2] := $20;
    Cdb[4] := ARegs.Features;
    Cdb[6] := ARegs.SectorCount;
    Cdb[8] := ARegs.SectorNumber;
    Cdb[10] := ARegs.CylinderLow;
    Cdb[12] := ARegs.CylinderHigh;
    Cdb[13] := ARegs.DeviceHead;
    Cdb[14] := ARegs.Command;

    // Attempt 1: SCSI_PASS_THROUGH_DIRECT (DMA buffer pointer)
    ZeroMemory(Base, Total);
    Spt := PScsiPassThroughDirect(Base);
    Spt^.Length := SizeOf(TScsiPassThroughDirect);
    Spt^.CdbLength := 16;
    Spt^.SenseInfoLength := 32;
    if IsWrite then
      Spt^.DataIn := SCSI_IOCTL_DATA_OUT
    else if IsRead then
      Spt^.DataIn := SCSI_IOCTL_DATA_IN
    else
      Spt^.DataIn := SCSI_IOCTL_DATA_UNSPECIFIED;
    Spt^.DataTransferLength := TransferLen;
    Spt^.TimeOutValue := 30;
    Spt^.DataBuffer := PByte(Base) + DataOff;
    Spt^.SenseInfoOffset := 56;
    CopyMemory(@Spt^.Cdb[0], @Cdb[0], 16);
    if IsWrite then
      CopyMemory(PByte(Base) + DataOff, PByte(ADataOut), Length(ADataOut));

    Returned := 0;
    if DeviceIoControl(H, IOCTL_SCSI_PASS_THROUGH_DIRECT, Base, Total, Base, Total, Returned, nil) then
    begin
      ScsiStatus := Spt^.ScsiStatus;
      Sense := PByte(Base) + 56;
      DataPtr := PByte(Base) + DataOff;
    end
    else
    begin
      ErrCode := GetLastError;
      // Attempt 2: buffered SCSI_PASS_THROUGH (ATA PASS-THROUGH(12), as VLO
      // does). Some USB-SATA bridges and storage filter drivers reject
      // IOCTL_SCSI_PASS_THROUGH_DIRECT with ERROR_INVALID_FUNCTION (1), but
      // accept the buffered variant when offsets and buffer length match
      // the classic 12-byte CDB layout: sense at +64, data at +96.
      ZeroMemory(Base, Total);
      SptBuf := PScsiPassThrough(Base);
      SptBuf^.Length := SizeOf(TScsiPassThrough);
      SptBuf^.SenseInfoLength := 32;
      if IsWrite then
        SptBuf^.DataIn := SCSI_IOCTL_DATA_OUT
      else if IsRead then
        SptBuf^.DataIn := SCSI_IOCTL_DATA_IN
      else
        SptBuf^.DataIn := SCSI_IOCTL_DATA_UNSPECIFIED;
      SptBuf^.DataTransferLength := TransferLen;
      SptBuf^.TimeOutValue := 30;
      SptBuf^.DataBufferOffset := BufferedDataOff;
      SptBuf^.SenseInfoOffset := Cardinal(BufferedSenseOff);
      if not ARegs.UsePrevious then
      begin
        FillChar(Cdb12, SizeOf(Cdb12), 0);
        Cdb12[0] := $A1; // ATA PASS-THROUGH(12)
        Cdb12[1] := (AProtocol shl 1) and $FE;
        if IsRead then
          Cdb12[2] := $0E
        else if IsWrite then
          Cdb12[2] := $06
        else
          Cdb12[2] := $00;
        Cdb12[3] := ARegs.Features;
        Cdb12[5] := ARegs.SectorCount;
        Cdb12[6] := ARegs.SectorNumber;
        Cdb12[7] := ARegs.CylinderLow;
        Cdb12[8] := ARegs.CylinderHigh;
        Cdb12[9] := ARegs.DeviceHead;
        Cdb12[10] := ARegs.Command;
        SptBuf^.CdbLength := 12;
        CopyMemory(@SptBuf^.Cdb[0], @Cdb12[0], 12);
      end
      else
      begin
        SptBuf^.CdbLength := 16;
        CopyMemory(@SptBuf^.Cdb[0], @Cdb[0], 16);
      end;
      if IsWrite then
        CopyMemory(PByte(Base) + BufferedDataOff, PByte(ADataOut), Length(ADataOut));

      Returned := 0;
      if not DeviceIoControl(H, IOCTL_SCSI_PASS_THROUGH, Base, BufferedTotal, Base, BufferedTotal, Returned, nil) then
      begin
        AError := 'SCSI ATA PASS-THROUGH: ' + AccessErrorMessage(ErrCode) +
          '; buffered: ' + AccessErrorMessage(GetLastError);
        Exit;
      end;
      ScsiStatus := SptBuf^.ScsiStatus;
      Sense := PByte(Base) + SptBuf^.SenseInfoOffset;
      DataPtr := PByte(Base) + SptBuf^.DataBufferOffset;
    end;

    if ScsiStatus = 0 then
    begin
      if IsRead then
      begin
        SetLength(ADataIn, ADataInLen);
        CopyMemory(PByte(ADataIn), DataPtr, ADataInLen);
      end;
      Result := True;
      Exit;
    end;

    // CHECK CONDITION: when CK_COND=1 an ATA result descriptor is returned in sense data.
    // Most vendor commands complete with ATA error bit clear and only carry result registers.
    AtaStatus := 0;
    AtaError := 0;
    if (Sense[0] and $7F) = $72 then
    begin
      if (Sense[8] = $09) and (Sense[9] = $0C) then
      begin
        AtaError := Sense[11];
        AtaStatus := Sense[21];
      end;
    end
    else if (Sense[0] and $7F) = $70 then
    begin
      if (Sense[12] and $0F) = $09 then
      begin
        AtaError := Sense[14];
        AtaStatus := Sense[21];
      end;
    end;

    if (ScsiStatus = 2) and (AtaStatus and $01 = 0) and (AtaError = 0) and ((Sense[0] and $7F) in [$70, $72])
      and ((Sense[2] and $0F) = 0) then
    begin
      if IsRead and (ADataInLen > 0) then
      begin
        SetLength(ADataIn, ADataInLen);
        CopyMemory(PByte(ADataIn), DataPtr, ADataInLen);
      end;
      Result := True;
      Exit;
    end;

    SetLength(SenseBytes, 18);
    CopyMemory(PByte(SenseBytes), Sense, 18);
    AError := Format('SCSI status=0x%.2X, ATA status=0x%.2X, error=0x%.2X, sense=%s',
      [ScsiStatus, AtaStatus, AtaError, HexBytes(SenseBytes, 18, False)]);
  finally
    VirtualFree(Base, 0, MEM_RELEASE);
  end;
end;

function TStorageDevice.ScsiPassThrough(const ACdb: TBytes; const ADataOut: TBytes;
  ADataInLen: Cardinal; out ADataIn: TBytes; out AError: string): Boolean;
var
  H: THandle;
  Base: Pointer;
  Spt: PScsiPassThroughDirect;
  SptBuf: PScsiPassThrough;
  Sense, DataPtr: PByte;
  MaxLen, DataOff, Total, BufferedDataOff, BufferedSenseOff, BufferedTotal: Integer;
  Returned, ErrCode: Cardinal;
  IsWrite, IsRead: Boolean;
  ScsiStatus: Byte;
  SenseBytes: TBytes;
begin
  Result := False;
  SetLength(ADataIn, 0);
  AError := '';
  if (Length(ACdb) = 0) or (Length(ACdb) > 16) then
  begin
    AError := 'SCSI CDB: invalid CDB length';
    Exit;
  end;
  H := EnsureHandle(True, AError);
  if H = INVALID_HANDLE_VALUE then
    Exit;

  IsWrite := Length(ADataOut) > 0;
  IsRead := (not IsWrite) and (ADataInLen > 0);
  MaxLen := Length(ADataOut);
  if Integer(ADataInLen) > MaxLen then
    MaxLen := ADataInLen;

  DataOff := 512;
  BufferedSenseOff := 64;
  BufferedDataOff := 96;
  BufferedTotal := BufferedDataOff + MaxLen + 32;
  Total := DataOff + MaxLen + 32;
  if BufferedTotal > Total then
    Total := BufferedTotal;
  if Total < 1024 then
    Total := 1024;
  Base := VirtualAlloc(nil, Total, MEM_COMMIT or MEM_RESERVE, PAGE_READWRITE);
  if Base = nil then
  begin
    AError := 'SCSI pass-through: VirtualAlloc failed';
    Exit;
  end;
  try
    ZeroMemory(Base, Total);
    Spt := PScsiPassThroughDirect(Base);
    Spt^.Length := SizeOf(TScsiPassThroughDirect);
    Spt^.CdbLength := Length(ACdb);
    Spt^.SenseInfoLength := 32;
    if IsWrite then
      Spt^.DataIn := SCSI_IOCTL_DATA_OUT
    else if IsRead then
      Spt^.DataIn := SCSI_IOCTL_DATA_IN
    else
      Spt^.DataIn := SCSI_IOCTL_DATA_UNSPECIFIED;
    Spt^.DataTransferLength := MaxLen;
    Spt^.TimeOutValue := 30;
    Spt^.DataBuffer := PByte(Base) + DataOff;
    Spt^.SenseInfoOffset := 56;
    CopyMemory(@Spt^.Cdb[0], @ACdb[0], Length(ACdb));
    if IsWrite then
      CopyMemory(PByte(Base) + DataOff, PByte(ADataOut), Length(ADataOut));

    Returned := 0;
    if DeviceIoControl(H, IOCTL_SCSI_PASS_THROUGH_DIRECT, Base, Total, Base, Total, Returned, nil) then
    begin
      ScsiStatus := Spt^.ScsiStatus;
      Sense := PByte(Base) + 56;
      DataPtr := PByte(Base) + DataOff;
    end
    else
    begin
      ErrCode := GetLastError;
      ZeroMemory(Base, Total);
      SptBuf := PScsiPassThrough(Base);
      SptBuf^.Length := SizeOf(TScsiPassThrough);
      SptBuf^.CdbLength := Length(ACdb);
      SptBuf^.SenseInfoLength := 32;
      if IsWrite then
        SptBuf^.DataIn := SCSI_IOCTL_DATA_OUT
      else if IsRead then
        SptBuf^.DataIn := SCSI_IOCTL_DATA_IN
      else
        SptBuf^.DataIn := SCSI_IOCTL_DATA_UNSPECIFIED;
      SptBuf^.DataTransferLength := MaxLen;
      SptBuf^.TimeOutValue := 30;
      SptBuf^.DataBufferOffset := BufferedDataOff;
      SptBuf^.SenseInfoOffset := Cardinal(BufferedSenseOff);
      CopyMemory(@SptBuf^.Cdb[0], @ACdb[0], Length(ACdb));
      if IsWrite then
        CopyMemory(PByte(Base) + BufferedDataOff, PByte(ADataOut), Length(ADataOut));
      Returned := 0;
      if not DeviceIoControl(H, IOCTL_SCSI_PASS_THROUGH, Base, BufferedTotal, Base, BufferedTotal, Returned, nil) then
      begin
        AError := 'SCSI pass-through: ' + AccessErrorMessage(ErrCode) +
          '; buffered: ' + AccessErrorMessage(GetLastError);
        Exit;
      end;
      ScsiStatus := SptBuf^.ScsiStatus;
      Sense := PByte(Base) + SptBuf^.SenseInfoOffset;
      DataPtr := PByte(Base) + SptBuf^.DataBufferOffset;
    end;

    if ScsiStatus = 0 then
    begin
      if IsRead then
      begin
        SetLength(ADataIn, ADataInLen);
        CopyMemory(PByte(ADataIn), DataPtr, ADataInLen);
      end;
      Result := True;
      Exit;
    end;

    SetLength(SenseBytes, 18);
    CopyMemory(PByte(SenseBytes), Sense, 18);
    AError := Format('SCSI status=0x%.2X, sense=%s',
      [ScsiStatus, HexBytes(SenseBytes, 18, False)]);
  finally
    VirtualFree(Base, 0, MEM_RELEASE);
  end;
end;
function TStorageDevice.NvmeAdmin(AOpcode: Byte; ANSID, ACDW10, ACDW11, ACDW12, ACDW13,
  ACDW14, ACDW15, ADataInLen: Cardinal; const ADataOut: TBytes; out ADataIn: TBytes;
  out AError: string): Boolean;
var
  H: THandle;
  Buf: TBytes;
  DataOff, Total, MaxData: Integer;
  P: PByte;
  Returned, RetStatus, ErrCode: Cardinal;
  ErrCodeWin: Cardinal;
begin
  Result := False;
  SetLength(ADataIn, 0);
  AError := '';
  H := EnsureHandle(True, AError);
  if H = INVALID_HANDLE_VALUE then
    Exit;

  MaxData := Length(ADataOut);
  if Integer(ADataInLen) > MaxData then
    MaxData := ADataInLen;
  DataOff := Integer(AlignUp(88, 8)); // 80 header + 64-byte command = 144
  Total := DataOff + MaxData;
  if Total < DataOff + 8 then
    Total := DataOff + 8;
  SetLength(Buf, Total);
  ZeroMemory(PByte(Buf), Total);
  P := PByte(Buf);

  WriteUInt32At(P, 0, STORAGE_PROTOCOL_STRUCTURE_VERSION);
  WriteUInt32At(P, 4, STORAGE_PROTOCOL_COMMAND_SIZE);
  WriteUInt32At(P, 8, ProtocolTypeNvme);
  WriteUInt32At(P, 12, STORAGE_PROTOCOL_COMMAND_FLAG_ADAPTER_REQUEST);
  WriteUInt32At(P, 16, 0); // ReturnStatus
  WriteUInt32At(P, 20, 0); // ErrorCode
  WriteUInt32At(P, 24, STORAGE_PROTOCOL_COMMAND_LENGTH_NVME);
  WriteUInt32At(P, 28, 0); // ErrorInfoLength
  WriteUInt32At(P, 32, Length(ADataOut)); // DataToDeviceTransferLength
  WriteUInt32At(P, 36, ADataInLen);       // DataFromDeviceTransferLength
  WriteUInt32At(P, 40, 30);               // TimeOutValue (seconds)
  WriteUInt32At(P, 44, 0);                // ErrorInfoOffset
  if Length(ADataOut) > 0 then
    WriteUInt32At(P, 48, DataOff)
  else
    WriteUInt32At(P, 48, 0);
  if ADataInLen > 0 then
    WriteUInt32At(P, 52, DataOff)
  else
    WriteUInt32At(P, 52, 0);
  WriteUInt32At(P, 56, STORAGE_PROTOCOL_SPECIFIC_NVME_ADMIN_COMMAND);
  WriteUInt32At(P, 60, 0);
  WriteUInt32At(P, 64, 0);
  WriteUInt32At(P, 68, 0);
  WriteUInt32At(P, 72, 0);
  WriteUInt32At(P, 76, 0);

  // NVME_COMMAND at offset 80
  P[80] := AOpcode;
  WriteUInt32At(P, 84, ANSID);
  WriteUInt32At(P, 80 + 40, ACDW10);
  WriteUInt32At(P, 80 + 44, ACDW11);
  WriteUInt32At(P, 80 + 48, ACDW12);
  WriteUInt32At(P, 80 + 52, ACDW13);
  WriteUInt32At(P, 80 + 56, ACDW14);
  WriteUInt32At(P, 80 + 60, ACDW15);
  if Length(ADataOut) > 0 then
    CopyMemory(P + DataOff, PByte(ADataOut), Length(ADataOut));

  Returned := 0;
  if not DeviceIoControl(H, IOCTL_STORAGE_PROTOCOL_COMMAND, P, Total, P, Total, Returned, nil) then
  begin
    ErrCodeWin := GetLastError;
    AError := Format('NVMe vendor cmd 0x%.2X: %s', [AOpcode, AccessErrorMessage(ErrCodeWin)]);
    Exit;
  end;
  RetStatus := ReadUInt32At(P, 16);
  if RetStatus <> 0 then
  begin
    ErrCode := ReadUInt32At(P, 20);
    AError := Format('NVMe vendor cmd 0x%.2X отклонена: ReturnStatus=%d, ErrorCode=0x%x',
      [AOpcode, RetStatus, ErrCode]);
    Exit;
  end;
  if ADataInLen > 0 then
  begin
    SetLength(ADataIn, ADataInLen);
    CopyMemory(PByte(ADataIn), P + DataOff, ADataInLen);
  end;
  Result := True;
end;

function TStorageDevice.ReadAtaIdentify: TAtaIdentifyInfo;
var
  Data, ScsiData: TBytes;
  Err, ScsiErr: string;
  TF: TAtaTaskfile;
begin
  Result := Default(TAtaIdentifyInfo);
  Result.ErrorMessage := '';
  TF := MakeAtaTaskfile($EC, 0, 1, 0, 0, 0, $E0);
  if not AtaPassThrough(TF, nil, 512, Data, Err) then
  begin
    // Fallback: ATA PASS-THROUGH(16) via SCSI port (works on controllers that reject ATA_PASS_THROUGH)
    if ScsiAtaPassThrough16(SAT_PROTO_PIO_IN, TF, nil, 512, ScsiData, ScsiErr) then
      Data := ScsiData
    else
    begin
      if Pos('Отказано в доступе', Err) > 0 then
        Result.ErrorMessage := Err
      else
        Result.ErrorMessage := Err + ' / SCSI fallback: ' + ScsiErr;
      Exit;
    end;
  end;
  if Length(Data) < 512 then
  begin
    Result.ErrorMessage := 'ATA IDENTIFY: пустой ответ';
    Exit;
  end;
  SaveDiagDump('ata_identify.bin', Data);
  Result := ParseAtaIdentify(Data);
end;

function TStorageDevice.ReadAtaSmart: TSmartInfo;
var
  Data, Thresh, ScsiData: TBytes;
  Err, ScsiErr: string;
  TF: TAtaTaskfile;
begin
  Result := Default(TSmartInfo);
  TF := MakeAtaTaskfile($B0, $D0, 1, 1, $4F, $C2, $A0);
  if not AtaPassThrough(TF, nil, 512, Data, Err) then
  begin
    // Fallback: ATA PASS-THROUGH(16) via SCSI port
    if ScsiAtaPassThrough16(SAT_PROTO_PIO_IN, TF, nil, 512, ScsiData, ScsiErr) then
      Data := ScsiData
    else
    begin
      if Pos('Отказано в доступе', Err) > 0 then
        Result.ErrorMessage := Err
      else
        Result.ErrorMessage := Err + ' / SCSI fallback: ' + ScsiErr;
      Result.Overall := hlUnknown;
      Result.Summary := 'SMART недоступен';
      Exit;
    end;
  end;
  if Length(Data) = 512 then
    SaveDiagDump('ata_smart.bin', Data);

  // ATA SMART READ THRESHOLDS (subcommand 0xD1). The threshold values live
  // in a separate 512-byte table; a failure here just leaves them unknown (0).
  SetLength(Thresh, 0);
  TF := MakeAtaTaskfile($B0, $D1, 1, 1, $4F, $C2, $A0);
  if not AtaPassThrough(TF, nil, 512, Thresh, Err) or (Length(Thresh) <> 512) then
  begin
    SetLength(Thresh, 0);
    TF := MakeAtaTaskfile($B0, $D1, 1, 0, $4F, $C2, $A0);
    if not AtaPassThrough(TF, nil, 512, Thresh, Err) or (Length(Thresh) <> 512) then
      SetLength(Thresh, 0);
  end;
  if Length(Thresh) = 512 then
  begin
    SaveDiagDump('ata_smart_thresholds.bin', Thresh);
    Result := ParseAtaSmart(Data, Thresh);
  end
  else
    Result := ParseAtaSmart(Data);
  ApplyAtaSmartQuirks(Result, FInfo.Model);
end;

function TStorageDevice.NvmeSecureErase(AKind: TSecureEraseKind; out AError: string): Boolean;
var
  Data: TBytes;
  SES: Cardinal;
begin
  if not FInfo.IsNvme then
  begin
    AError := 'Secure Erase (Format NVM) доступен только для NVMe накопителей';
    Exit(False);
  end;
  if AKind = seCrypto then
    SES := 2
  else
    SES := 1;
  // Format NVM (opcode 0x80): NSID = FFFFFFFFh (all namespaces), CDW10 bits 31:29 = SES
  Result := NvmeAdmin($80, $FFFFFFFF, SES shl 29, 0, 0, 0, 0, 0, 0, nil, Data, AError);
end;

end.
