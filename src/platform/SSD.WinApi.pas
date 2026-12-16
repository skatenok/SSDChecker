unit SSD.WinApi;

{ Minimal WinAPI declarations and IOCTL structures used by SSD Checker. }

interface

uses
  Winapi.Windows;

const
  IOCTL_STORAGE_QUERY_PROPERTY     = $002D1400;
  IOCTL_STORAGE_PROTOCOL_COMMAND   = $002DD3C0;
  IOCTL_DISK_GET_LENGTH_INFO       = $0007405C;
  IOCTL_DISK_GET_DRIVE_GEOMETRY_EX = $000700A0;
  IOCTL_SCSI_PASS_THROUGH          = $0004D004;
  IOCTL_SCSI_PASS_THROUGH_DIRECT   = $0004D014;
  IOCTL_ATA_PASS_THROUGH_DIRECT    = $0004D030;
  IOCTL_ATA_PASS_THROUGH           = $0004D02C;

  StorageDeviceProperty = 0;
  StorageAdapterProperty = 1;
  StorageDeviceTrimProperty = 8;
  StorageDeviceSeekPenaltyProperty = 7;
  StorageAdapterProtocolSpecificProperty = 49;
  StorageDeviceProtocolSpecificProperty = 50;

  ProtocolTypeNvme = 3;
  NVMeDataTypeIdentify = 1;
  NVMeDataTypeLogPage = 2;
  NVMeDataTypeFeature = 3;

  STORAGE_PROTOCOL_STRUCTURE_VERSION = 1;
  STORAGE_PROTOCOL_COMMAND_FLAG_ADAPTER_REQUEST = $80000000;
  STORAGE_PROTOCOL_SPECIFIC_NVME_ADMIN_COMMAND = 1;
  STORAGE_PROTOCOL_COMMAND_LENGTH_NVME = 64;
  STORAGE_PROTOCOL_COMMAND_HEADER_SIZE = 80;
  STORAGE_PROTOCOL_COMMAND_SIZE = 84; // sizeof(STORAGE_PROTOCOL_COMMAND) in Windows SDK

  ATA_FLAGS_DRDY_REQUIRED = 1 shl 0;
  ATA_FLAGS_DATA_IN = 1 shl 1;
  ATA_FLAGS_DATA_OUT = 1 shl 2;
  ATA_FLAGS_48BIT_COMMAND = 1 shl 3;
  ATA_FLAGS_USE_DMA = 1 shl 4;

  SCSI_IOCTL_DATA_OUT = 0;
  SCSI_IOCTL_DATA_IN = 1;
  SCSI_IOCTL_DATA_UNSPECIFIED = 2;

  // SAT protocol values (ATA PASS-THROUGH(16) CDB)
  SAT_PROTO_NON_DATA = 3;
  SAT_PROTO_PIO_IN = 4;
  SAT_PROTO_PIO_OUT = 5;
  SAT_PROTO_DMA = 6;

type
  {$ALIGN 8}
  TAtaPassThroughEx = record
    Length: Word;
    AtaFlags: Word;
    PathId: Byte;
    TargetId: Byte;
    Lun: Byte;
    ReservedAsUchar: Byte;
    DataTransferLength: Cardinal;
    TimeOutValue: Cardinal;
    ReservedAsUlong: Cardinal;
    DataBufferOffset: NativeUInt;
    PreviousTaskFile: array[0..7] of Byte;
    CurrentTaskFile: array[0..7] of Byte;
  end;

  TScsiPassThroughDirect = record
    Length: Word;
    ScsiStatus: Byte;
    PathId: Byte;
    TargetId: Byte;
    Lun: Byte;
    CdbLength: Byte;
    SenseInfoLength: Byte;
    DataIn: Byte;
    DataTransferLength: Cardinal;
    TimeOutValue: Cardinal;
    DataBuffer: Pointer;
    SenseInfoOffset: Cardinal;
    Cdb: array[0..15] of Byte;
  end;

  TScsiPassThrough = record
    Length: Word;
    ScsiStatus: Byte;
    PathId: Byte;
    TargetId: Byte;
    Lun: Byte;
    CdbLength: Byte;
    SenseInfoLength: Byte;
    DataIn: Byte;
    DataTransferLength: Cardinal;
    TimeOutValue: Cardinal;
    DataBufferOffset: NativeUInt;
    SenseInfoOffset: Cardinal;
    Cdb: array[0..15] of Byte;
  end;
  {$ALIGN ON}

  PAtaPassThroughEx = ^TAtaPassThroughEx;
  PScsiPassThroughDirect = ^TScsiPassThroughDirect;
  PScsiPassThrough = ^TScsiPassThrough;

  TAtaTaskfile = record
    Features: Byte;
    SectorCount: Byte;
    SectorNumber: Byte; // LBA low (28-bit)
    CylinderLow: Byte;  // LBA mid (28-bit)
    CylinderHigh: Byte; // LBA high (28-bit)
    DeviceHead: Byte;
    Command: Byte;
    // Optional previous registers for 48-bit ATA commands
    PrevFeatures: Byte;
    PrevSectorCount: Byte;
    PrevSectorNumber: Byte;
    PrevCylinderLow: Byte;
    PrevCylinderHigh: Byte;
    UsePrevious: Boolean;
  end;

function IsUserAnAdmin: BOOL; stdcall; external 'shell32.dll' name 'IsUserAnAdmin';

implementation

end.
