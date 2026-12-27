unit SSD.Types;

{ Common data types for SSD Checker. }

interface

uses
  System.SysUtils;

type
  TDriveBus = (
    dbUnknown, dbScsi, dbAtapi, dbAta, db1394, dbSsa, dbFibre, dbUsb, dbRaid,
    dbiScsi, dbSas, dbSata, dbSd, dbMmc, dbVirtual, dbFileBackedVirtual,
    dbSpaces, dbNvme, dbScm, dbUfs
  );

  THealthLevel = (hlUnknown, hlGood, hlWarning, hlBad);

  TDriveInfo = record
    Index: Integer;
    DevicePath: string;
    Model: string;
    Firmware: string;
    Serial: string;
    BusName: string;
    MediaType: string;
    Bus: TDriveBus;
    SizeBytes: Int64;
    SectorSize: Cardinal;
    IsSsd: Boolean;
    IsFlash: Boolean;
    IsMemoryCard: Boolean;
    IsNvme: Boolean;
  end;

  TAtaIdentifyInfo = record
    Available: Boolean;
    Model: string;
    Serial: string;
    Firmware: string;
    RotationRate: Integer;
    TrimSupported: Boolean;
    DeterministicTrim: Boolean;
    SmartSupported: Boolean;
    NcqSupported: Boolean;
    Lba48: Boolean;
    FormFactor: string;
    QueueDepth: Integer;
    ErrorMessage: string;
  end;

  TSmartAttrStatus = (sasOk, sasWarning, sasFailing, sasUnknown);

  TSmartAttr = record
    Id: Byte;
    Name: string;
    Value: Byte;
    Worst: Byte;
    Threshold: Byte;
    Raw: UInt64;
    RawHex: string;
    RawDisplay: string;
    StatusText: string;
    Status: TSmartAttrStatus;
  end;

  TSmartInfo = record
    Available: Boolean;
    ErrorMessage: string;
    Attributes: TArray<TSmartAttr>;
    ControllerHint: string;
    Overall: THealthLevel;
    Summary: string;
  end;

  TNvmeHealth = record
    Available: Boolean;
    ErrorMessage: string;
    CriticalWarning: Byte;
    TemperatureC: Integer;
    AvailableSpare: Byte;
    SpareThreshold: Byte;
    PercentageUsed: Byte;
    DataUnitsRead: UInt64;
    DataUnitsWritten: UInt64;
    HostReadCommands: UInt64;
    HostWriteCommands: UInt64;
    ControllerBusyTime: UInt64;
    PowerCycles: UInt64;
    PowerOnHours: UInt64;
    UnsafeShutdowns: UInt64;
    MediaErrors: UInt64;
    ErrorLogEntries: UInt64;
    WarningTempTime: UInt64;
    CriticalTempTime: UInt64;
    Overall: THealthLevel;
    Summary: string;
  end;

  TNvmeIdentifyInfo = record
    Available: Boolean;
    ErrorMessage: string;
    VID: Word;
    SSVID: Word;
    Serial: string;
    Model: string;
    Firmware: string;
    Namespaces: Cardinal;
    Oncs: Word;
    DatasetManagementSupported: Boolean;
    HmbPreferredKB: Cardinal;
    HmbMinimumKB: Cardinal;
    Raw: TBytes;
  end;

  TFlashBank = record
    BankNum: Integer;
    FlashId: TBytes;      // always 8 bytes
    Hex: string;
    Description: string;
    Manufacturer: string;
    Tech: string;
    CellType: string;
    PageSize: string;
    Known: Boolean;
  end;

  TFlashIdResult = record
    Attempted: Boolean;
    Supported: Boolean;
    NeedsUnlock: Boolean;
    ControllerName: string;
    ControllerFamily: string;
    Message: string;
    Banks: TArray<TFlashBank>;
    Raw: string;
  end;

  TUsbPassport = record
    Available: Boolean;
    IsUsb: Boolean;
    HasVidPid: Boolean;
    Vid: Word;
    Pid: Word;
    VendorName: string;
    ControllerHint: string;
    DeviceName: string;
    SpeedCode: Integer;
    SpeedText: string;
    ScsiInquiryOk: Boolean;
    ScsiVendor: string;
    ScsiProduct: string;
    ScsiRevision: string;
    ScsiVersion: Byte;
    ScsiError: string;
    VpdSupportedPages: string;
    VpdSerial: string;
    VpdIdentifiers: string;
    VpdError: string;
  end;

  TTrimInfo = record
    Available: Boolean;
    Supported: Boolean;
    TrimEnabled: Boolean;
    DeterministicTrim: Boolean;
    ReadZeroAfterTrim: Boolean;
    Note: string;
  end;

  THmbInfo = record
    Available: Boolean;
    Supported: Boolean;
    Enabled: Boolean;
    PreferredKB: Cardinal;
    MinimumKB: Cardinal;
    Note: string;
  end;

  TSecureEraseKind = (seUserData, seCrypto);

  TBenchMode = (bmRawRead, bmFileReadWrite);

  TBenchConfig = record
    Mode: TBenchMode;
    DriveIndex: Integer;
    FilePath: string;
    FileSizeMB: Cardinal;
    BlockSize: Cardinal;
    QueueDepth: Integer;
    Seconds: Integer;
  end;

  TBenchResult = record
    Ok: Boolean;
    Cancelled: Boolean;
    ErrorMessage: string;
    Operations: UInt64;
    BytesTransferred: UInt64;
    Seconds: Double;
    Iops: Double;
    MBps: Double;
    AvgLatencyMs: Double;
    MinLatencyMs: Double;
    MaxLatencyMs: Double;
  end;

  TBenchProgressProc = reference to procedure(const DoneOps: UInt64; const ElapsedSec: Double);
  TBenchCancelFunc = reference to function: Boolean;
  TBenchPumpProc = reference to procedure;

const
  BusNames: array[TDriveBus] of string = (
    'Unknown', 'SCSI', 'ATAPI', 'ATA', '1394', 'SSA', 'Fibre', 'USB', 'RAID',
    'iSCSI', 'SAS', 'SATA', 'SD', 'MMC', 'Virtual', 'FileBackedVirtual',
    'Spaces', 'NVMe', 'SCM', 'UFS'
  );

function BusFromOrdinal(AValue: Cardinal): TDriveBus;
function HealthLevelText(ALevel: THealthLevel): string;

implementation

uses
  SSD.I18n;

function BusFromOrdinal(AValue: Cardinal): TDriveBus;
begin
  if AValue <= Ord(High(TDriveBus)) then
    Result := TDriveBus(AValue)
  else
    Result := dbUnknown;
end;

function HealthLevelText(ALevel: THealthLevel): string;
begin
  case ALevel of
    hlGood: Result := Localize('Хорошо', 'Good');
    hlWarning: Result := Localize('Внимание', 'Warning');
    hlBad: Result := Localize('Критично', 'Critical');
  else
    Result := Localize('Нет данных', 'No data');
  end;
end;

end.
