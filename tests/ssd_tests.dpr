program ssd_tests;

{ Lightweight self-contained test runner for SSD Checker (no DUnit dependency). }

{$APPTYPE CONSOLE}

uses
  System.SysUtils,
  System.IOUtils,
  System.Math,
  Winapi.Windows,
  SSD.Types,
  SSD.Utils,
  SSD.NandDb,
  SSD.Smart,
  SSD.Benchmark,
  SSD.H2Test,
  SSD.QuickTest,
  SSD.Service,
  SSD.Report,
  SSD.Crypto.Aes, SSD.PhisonS17, SSD.FlashId.Sata, SSD.FlashId.Nvme, SSD.Platform, SSD.FlashId, SSD.UsbDb, SSD.I18n;

var
  Passed, Failed: Integer;

procedure Check(ACondition: Boolean; const AName: string);
begin
  if ACondition then
  begin
    Inc(Passed);
    WriteLn('  [OK]   ', AName);
  end
  else
  begin
    Inc(Failed);
    WriteLn('  [FAIL] ', AName);
  end;
end;

function BytesOf(const AValues: array of Byte): TBytes;
var
  I: Integer;
begin
  SetLength(Result, Length(AValues));
  for I := 0 to High(AValues) do
    Result[I] := AValues[I];
end;

procedure TestNandDb;
var
  Db: TNandDatabase;
  D: TDecodedFlash;
begin
  WriteLn('NAND database');
  Db := TNandDatabase.Create;
  try
    Check(Db.LoadDefault, 'database loaded: ' + Db.ErrorMessage);

    D := Db.Decode(BytesOf([$89, $D3, $AC, $32, $C6, 0, 0, 0]));
    Check((D.Manufacturer = 'Intel') and (D.Tech = '144L(N38A)') and (D.CellType = 'QLC'),
      'Intel 144L N38A QLC: ' + D.Description);

    D := Db.Decode(BytesOf([$2C, $C3, $08, $32, $EA, $30, 0, 0]));
    Check((D.Manufacturer = 'Micron') and (D.Tech = '176L(B47R)') and (D.CellType = 'TLC'),
      'Micron 176L B47R: ' + D.Description);

    D := Db.Decode(BytesOf([$EC, $A1, $08, $02, $00, $4E, 0, 0]));
    Check((D.Tech = '3dv7-176L') and (D.PageSize = '8k'), 'Samsung 3dv7-176L: ' + D.Description);

    D := Db.Decode(BytesOf([$EC, $A1, $08, $02, $00, $86, 0, 0]));
    Check(D.Tech = '3dv6e-136L', 'Samsung SMI extra table: ' + D.Description);

    D := Db.Decode(BytesOf([$98, $A1, $08, $02, $00, $23, 0, 0]));
    Check((D.Manufacturer = 'Toshiba/Kioxia') and (D.Tech = '112L BiCS5') and (D.PageSize = '8k'),
      'Toshiba BiCS5: ' + D.Description);

    D := Db.Decode(BytesOf([$AD, $A1, $08, $02, $00, $65, 0, 0]));
    Check((D.Manufacturer = 'SK Hynix') and (D.Tech = '3dv7-176L'), 'SK Hynix 3dv7: ' + D.Description);

    D := Db.Decode(BytesOf([$9B, $D5, $58, $8D, $20, 0, 0, 0]));
    Check((D.Manufacturer = 'YMTC') and (D.CellType = 'QLC'), 'YMTC special QLC: ' + D.Description);

    D := Db.Decode(BytesOf([$89, $09, $28, $32, $C2, 0, 0, 0]));
    Check((D.Tech = '192L(Q5171A)') and (D.CellType = 'QLC'), 'Intel 192L special cell type: ' + D.Description);

    D := Db.Decode(BytesOf([$12, $34, $56, $78, $9A, $BC, 0, 0]));
    Check((not D.Known) and D.Description.StartsWith('Unknown'), 'unknown FID: ' + D.Description);
  finally
    Db.Free;
  end;
end;

procedure TestAtaSmart;
var
  Buf, Thresh: TBytes;
  Info: TSmartInfo;
  procedure ClearBuffers;
  begin
    FillChar(PByte(Buf)^, 512, 0);
    FillChar(PByte(Thresh)^, 512, 0);
  end;
  procedure PutAttr(AIndex: Integer; AId, AValue, AWorst: Byte; ARaw: UInt64);
  var
    Off: Integer;
  begin
    Off := 2 + AIndex * 12;
    Buf[Off] := AId;
    Buf[Off + 3] := AValue;
    Buf[Off + 4] := AWorst;
    Buf[Off + 5] := Byte(ARaw and $FF);
    Buf[Off + 6] := Byte((ARaw shr 8) and $FF);
    Buf[Off + 7] := Byte((ARaw shr 16) and $FF);
    Buf[Off + 8] := Byte((ARaw shr 24) and $FF);
    Buf[Off + 9] := Byte((ARaw shr 32) and $FF);
    Buf[Off + 10] := Byte((ARaw shr 40) and $FF);
  end;
  procedure PutThreshold(AIndex: Integer; AId, AThreshold: Byte);
  var
    Off: Integer;
  begin
    Off := 2 + AIndex * 12;
    Thresh[Off] := AId;
    Thresh[Off + 1] := AThreshold;
  end;
begin
  WriteLn('ATA SMART parser');
  SetLength(Buf, 512);
  SetLength(Thresh, 512);

  // Standard 12-byte attribute layout plus separate READ THRESHOLDS page.
  ClearBuffers;
  PutAttr(0, 5, 100, 100, 0);
  PutAttr(1, 194, 70, 50, 40);
  PutThreshold(0, 5, 10);
  Info := ParseAtaSmart(Buf, Thresh);
  Check(Info.Available and (Length(Info.Attributes) = 2), 'two attributes parsed');
  Check(Info.Overall = hlGood, 'healthy attributes -> good');
  Check(Info.Attributes[1].RawDisplay.StartsWith('40'), 'temperature raw display: ' + Info.Attributes[1].RawDisplay);

  ClearBuffers;
  PutAttr(0, 5, 100, 100, 0);
  PutAttr(1, 197, 100, 100, 2);
  PutThreshold(0, 5, 10);
  PutThreshold(1, 197, 5);
  Info := ParseAtaSmart(Buf, Thresh);
  Check(Info.Overall = hlWarning, 'pending sectors raw>0 -> warning');

  // SSD: ненулевые raw 5/187/197 при здоровых нормализованных значениях
  // не должны давать «Внимание» — как в CrystalDiskInfo для SSD.
  ClearBuffers;
  PutAttr(0, 5, 95, 95, 24);
  PutThreshold(0, 5, 10);
  PutAttr(1, 187, 99, 99, 4976);
  PutThreshold(1, 187, 0);
  PutAttr(2, 197, 100, 100, 2);
  PutThreshold(2, 197, 5);
  Info := ParseAtaSmart(Buf, Thresh, True);
  Check((Info.Overall = hlGood) and (Info.Attributes[0].Status = sasOk) and
    (Info.Attributes[1].Status = sasOk) and (Info.Attributes[2].Status = sasOk),
    'SSD raw sector counters with healthy normalized values -> good');

  // HDD: 187 сам по себе не даёт «Внимание» без выхода за порог.
  ClearBuffers;
  PutAttr(0, 5, 100, 100, 0);
  PutThreshold(0, 5, 10);
  PutAttr(1, 187, 100, 100, 12);
  Info := ParseAtaSmart(Buf, Thresh, False);
  Check(Info.Overall = hlGood, 'HDD raw 187 alone -> good');

  ClearBuffers;
  PutAttr(0, 231, 5, 5, 0);
  PutThreshold(0, 231, 10);
  Info := ParseAtaSmart(Buf, Thresh);
  Check(Info.Overall = hlBad, 'value below threshold -> bad');

  // ADATA-style attribute 232: normalized VALUE=0 is reserved/unknown and
  // raw=0 with VALUE>0 must display the normalized remaining percentage.
  ClearBuffers;
  PutAttr(0, 232, 0, 0, 0);
  PutThreshold(0, 232, 10);
  Info := ParseAtaSmart(Buf, Thresh);
  Check(Info.Overall = hlGood, 'attribute 232 value=0 does not fail health');
  ClearBuffers;
  PutAttr(0, 232, 100, 100, 0);
  PutThreshold(0, 232, 10);
  Info := ParseAtaSmart(Buf, Thresh);
  Check((Info.Overall = hlGood) and (Info.Attributes[0].RawDisplay = '100% (норм.)'),
    'attribute 232 raw=0 shows normalized value: ' + Info.Attributes[0].RawDisplay);
  // ADATA SU650 reports VALUE=100, WORST=100, THRESH=100 for attribute 232.
  ClearBuffers;
  PutAttr(0, 232, 100, 100, 0);
  PutThreshold(0, 232, 100);
  Info := ParseAtaSmart(Buf, Thresh);
  Check((Info.Overall = hlGood) and (Info.Attributes[0].Status = sasOk),
    'ADATA attribute 232 100/100/100 is healthy');

  // SMI SM2258XT/SM2259XT style table: informational attributes have thresholds
  // greater than their normalized value and must not mark the drive as failing.
  ClearBuffers;
  PutAttr(0, 9, 100, 100, 80);
  PutThreshold(0, 9, 184);
  PutAttr(1, 12, 100, 100, 6);
  PutThreshold(1, 12, 151);
  PutAttr(2, 173, 96, 96, 0);
  PutThreshold(2, 173, 41);
  PutAttr(3, 246, 100, 100, 169809710);
  PutThreshold(3, 246, 76);
  PutAttr(4, 247, 100, 100, 5306553);
  PutThreshold(4, 247, 114);
  Info := ParseAtaSmart(Buf, Thresh);
  Check(Info.Overall = hlGood, 'informational attributes do not fail health');
  Check(Pos('Silicon Motion', Info.ControllerHint) > 0, 'SMI controller hint: ' + Info.ControllerHint);

  // Crucial BX500 (CT2000BX500SSD1): attribute 9 raw 0x50CA = 20682 hours.
  // Previously raw byte 0 (0xCA = 202) was misread as the threshold and the
  // next five bytes as the raw value, displaying "80 ч".
  ClearBuffers;
  PutAttr(0, 9, 100, 100, $50CA);
  Info := ParseAtaSmart(Buf, Thresh);
  Check(Info.Attributes[0].RawDisplay = '20682 ч', 'BX500 power-on hours: ' + Info.Attributes[0].RawDisplay);
  Check((Info.Attributes[0].Threshold = 0) and (Info.Attributes[0].Status = sasOk), 'BX500 attr 9 threshold/status');

  // Intel 520 (SSDSC2CW, firmware 400i): msec24hour32 raw format
  // (low 32 bits hours, high 16 bits milliseconds) plus the firmware offset
  // bug of 894794 hours: 0x000EABBD = 961469 -> 961469 - 894794 = 66675 h.
  ClearBuffers;
  PutAttr(0, 9, 0, 0, (UInt64($27A2) shl 32) or $0EABBD);
  Info := ParseAtaSmart(Buf, Thresh);
  ApplyAtaSmartQuirks(Info, 'INTEL SSDSC2CW120A3');
  Check(Info.Attributes[0].RawDisplay = '66675 ч', 'Intel 520 power-on hours: ' + Info.Attributes[0].RawDisplay);

  // Fixed firmware without the 894794 offset (e.g. 27265 real hours).
  ClearBuffers;
  PutAttr(0, 9, 0, 0, (UInt64($27A2) shl 32) or 27265);
  Info := ParseAtaSmart(Buf, Thresh);
  ApplyAtaSmartQuirks(Info, 'INTEL SSDSC2CW180A');
  Check(Info.Attributes[0].RawDisplay = '27265 ч', 'Intel 520 fixed firmware hours: ' + Info.Attributes[0].RawDisplay);

  // Generic msec24hour32 (other SandForce) without Intel offset.
  ClearBuffers;
  PutAttr(0, 9, 0, 0, (UInt64($27A2) shl 32) or 12345);
  Info := ParseAtaSmart(Buf, Thresh);
  ApplyAtaSmartQuirks(Info, 'OCZ-AGILITY3');
  Check(Info.Attributes[0].RawDisplay = '12345 ч', 'generic msec24hour32 hours: ' + Info.Attributes[0].RawDisplay);

  // Vendor data in high 32 bits, real hours in low 32 bits.
  ClearBuffers;
  PutAttr(0, 9, 0, 0, (UInt64($ABCD1234) shl 32) or 4321);
  Info := ParseAtaSmart(Buf, Thresh);
  ApplyAtaSmartQuirks(Info, 'Generic SATA SSD');
  Check(Info.Attributes[0].RawDisplay = '4321 ч', 'vendor high bytes ignored: ' + Info.Attributes[0].RawDisplay);

  // raw24(raw8): low 24 bits hours, top byte vendor data.
  ClearBuffers;
  PutAttr(0, 9, 0, 0, UInt64($12003039)); // low 24 bits = 12345
  Info := ParseAtaSmart(Buf, Thresh);
  ApplyAtaSmartQuirks(Info, 'Generic SSD');
  Check(Info.Attributes[0].RawDisplay = '12345 ч', 'raw24 hours: ' + Info.Attributes[0].RawDisplay);

  // Legacy minutes counter: 3,600,000 min = 60,000 h.
  ClearBuffers;
  PutAttr(0, 9, 0, 0, 3600000);
  Info := ParseAtaSmart(Buf, Thresh);
  ApplyAtaSmartQuirks(Info, 'Maxtor 6Y080L0');
  Check(Info.Attributes[0].RawDisplay = '60000 ч (мин.)', 'minutes counter: ' + Info.Attributes[0].RawDisplay);

  // Half-minute counter: 36,000,000 half-minutes = 300,000 h.
  ClearBuffers;
  PutAttr(0, 9, 0, 0, 36000000);
  Info := ParseAtaSmart(Buf, Thresh);
  ApplyAtaSmartQuirks(Info, 'Legacy HDD');
  Check(Info.Attributes[0].RawDisplay = '300000 ч (полумин.)', 'half-minute counter: ' + Info.Attributes[0].RawDisplay);

  // Seconds counter: 720,000,000 s = 200,000 h.
  ClearBuffers;
  PutAttr(0, 9, 0, 0, 720000000);
  Info := ParseAtaSmart(Buf, Thresh);
  ApplyAtaSmartQuirks(Info, 'Legacy HDD');
  Check(Info.Attributes[0].RawDisplay = '200000 ч (сек.)', 'seconds counter: ' + Info.Attributes[0].RawDisplay);

  // Completely implausible raw value stays visible but marked uncertain.
  ClearBuffers;
  PutAttr(0, 9, 0, 0, (UInt64($FFFFFFFF) shl 32) or $FFFFFFFF);
  Info := ParseAtaSmart(Buf, Thresh);
  ApplyAtaSmartQuirks(Info, 'Unknown Drive');
  Check(Pos('(?)', Info.Attributes[0].RawDisplay) > 0, 'unknown hours marked uncertain: ' + Info.Attributes[0].RawDisplay);
end;

procedure TestNvmeHealth;
var
  Buf: TBytes;
  H: TNvmeHealth;
begin
  WriteLn('NVMe health parser');
  SetLength(Buf, 512);
  FillChar(PByte(Buf)^, 512, 0);
  Buf[1] := Byte(313 and $FF); // 273 + 40 = 313
  Buf[2] := Byte(313 shr 8);
  Buf[3] := 100; // available spare
  Buf[4] := 10;  // threshold
  Buf[5] := 5;   // percentage used
  // PowerOnHours = 123 at offset 128
  Buf[128] := 123;
  H := ParseNvmeHealthLog(Buf);
  Check(H.Available and (H.TemperatureC = 40), 'temperature 40 C');
  Check((H.AvailableSpare = 100) and (H.SpareThreshold = 10) and (H.PercentageUsed = 5), 'spare/used fields');
  Check(H.PowerOnHours = 123, 'power-on hours');
  Check(H.Overall = hlGood, 'healthy NVMe -> good');

  Buf[0] := $04; // reliability degraded
  H := ParseNvmeHealthLog(Buf);
  Check(H.Overall = hlBad, 'critical warning -> bad');

  Buf[0] := 0;
  Buf[5] := 95;
  H := ParseNvmeHealthLog(Buf);
  Check(H.Overall = hlWarning, '95% used -> warning');
end;

procedure TestAtaIdentify;
var
  Buf: TBytes;
  Id: TAtaIdentifyInfo;
  procedure PutAtaStr(AOffset: Integer; const S: string);
  var
    I: Integer;
  begin
    for I := 1 to Length(S) do
      if Odd(I) then
        Buf[AOffset + I] := Ord(S[I])
      else
        Buf[AOffset + I - 2] := Ord(S[I]);
  end;
begin
  WriteLn('ATA IDENTIFY parser');
  SetLength(Buf, 512);
  FillChar(PByte(Buf)^, 512, 0);
  PutAtaStr(54, 'TEST SSD MODEL');
  PutAtaStr(20, 'SN12345');
  PutAtaStr(46, 'FW1.0');
  Buf[169 * 2] := 1;          // TRIM supported
  Buf[69 * 2 + 1] := $40;     // deterministic read after trim
  Buf[83 * 2 + 1] := $04;     // LBA48
  Id := ParseAtaIdentify(Buf);
  Check(Id.Available and (Id.Model = 'TEST SSD MODEL'), 'model: ' + Id.Model);
  Check((Id.Serial = 'SN12345') and (Id.Firmware = 'FW1.0'), 'serial/firmware');
  Check(Id.TrimSupported and Id.DeterministicTrim and Id.Lba48, 'trim/deterministic/lba48 bits');
end;

procedure TestSmartHelp;
var
  OldLang: TUiLanguage;
begin
  WriteLn('SMART attribute help texts');
  OldLang := CurrentUiLanguage;
  try
    CurrentUiLanguage := ulRussian;
    Check((Pos('время работы', AtaAttrHelp(9)) > 0) and
      (Pos('износ', AtaAttrHelp(233)) > 0) and
      (Pos('ресурс', NvmeHealthFieldHelp(3)) > 0) and
      (Pos('Host Memory Buffer', NvmeHealthFieldHelp(16)) > 0),
      'Russian SMART help texts');
    Check((Pos('НЕ износ SSD', AtaAttrHelp(199)) > 0) and
      (Pos('SATA-кабель', AtaAttrHelp(199)) > 0) and
      (Pos('резервную копию', AtaAttrHelp(197)) > 0) and
      (Pos('резервную копию', NvmeHealthFieldHelp(12)) > 0),
      'Russian error explanations');
    CurrentUiLanguage := ulEnglish;
    Check((Pos('powered on', AtaAttrHelp(9)) > 0) and
      (Pos('wear', AtaAttrHelp(233)) > 0) and
      (Pos('endurance', NvmeHealthFieldHelp(3)) > 0),
      'English SMART help texts');
    Check((Pos('NOT SSD wear', AtaAttrHelp(199)) > 0) and
      (Pos('SATA cable', AtaAttrHelp(199)) > 0) and
      (Pos('ack up', AtaAttrHelp(197)) > 0) and
      (Pos('ack up', NvmeHealthFieldHelp(12)) > 0),
      'English error explanations');
  finally
    CurrentUiLanguage := OldLang;
  end;
end;

procedure TestBenchmarkFile;
var
  Cfg: TBenchConfig;
  Res: TBenchResult;
  Path: string;
begin
  WriteLn('Benchmark (file mode, 16 MB, 1 second)');
  Path := IncludeTrailingPathDelimiter(GetEnvironmentVariable('TEMP')) + 'ssdchecker_test_bench.tmp';
  Cfg := Default(TBenchConfig);
  Cfg.Mode := bmFileReadWrite;
  Cfg.FilePath := Path;
  Cfg.FileSizeMB := 16;
  Cfg.BlockSize := 4096;
  Cfg.QueueDepth := 2;
  Cfg.Seconds := 1;
  Res := RunBenchmark(Cfg);
  WriteLn(Format('  ops=%d iops=%.0f mbps=%.1f avg=%.3f ms', [Res.Operations, Res.Iops, Res.MBps, Res.AvgLatencyMs]));
  Check(Res.Ok, 'benchmark completed: ' + Res.ErrorMessage);
  Check(Res.Operations > 0, 'operations > 0');
  Check(not FileExists(Path), 'temporary file removed');
end;

procedure TestH2Test;
var
  Dir, Err: string;
  FreeBytes: UInt64;
  Cfg: TH2TestConfig;
  Res: TH2TestResult;
  Samples, Deleted, I: Integer;
  Sizes: TArray<UInt64>;
  Total, Sum, LastDone: UInt64;
  Files: TArray<string>;
  LastElapsed: Double;
begin
  WriteLn('H2Test sequential write/verify (1 MB)');
  Res := Default(TH2TestResult);
  Check(H2TestPlanBytes(1024 * 1024 * 1024, 0, 1024 * 1024) =
    1024 * 1024 * 1024 - H2TEST_RESERVE_BYTES, 'plan uses reserve of 16 MB');
  Check(H2TestPlanBytes(1024 * 1024 * 1024, 100, 1024 * 1024) =
    100 * 1024 * 1024, 'plan respects limit 100 MB');

  Sizes := H2TestPlanFileSizes(100 * 1024 * 1024, 0, 1024 * 1024);
  Check((Length(Sizes) = 1) and (Sizes[0] = 100 * 1024 * 1024),
    'unlimited file size writes one file');
  Sizes := H2TestPlanFileSizes(100 * 1024 * 1024, 40 * 1024 * 1024, 1024 * 1024);
  Sum := 0;
  for I := 0 to High(Sizes) do
  begin
    Inc(Sum, Sizes[I]);
    Check(Sizes[I] <= 40 * 1024 * 1024, 'split file fits FS limit');
  end;
  Check((Length(Sizes) = 3) and (Sum = 100 * 1024 * 1024),
    '100 MB split into three balanced files');
  Total := UInt64(7900) * 1024 * 1024;
  Sizes := H2TestPlanFileSizes(Total, UInt64(4) * 1024 * 1024 * 1024 - 1,
    1024 * 1024);
  Check((Length(Sizes) = 2) and (Sizes[0] + Sizes[1] = Total),
    'FAT32 7.9 GB is split into two files');
  Check((Sizes[0] <= UInt64(4) * 1024 * 1024 * 1024 - 1) and
    (Sizes[1] <= UInt64(4) * 1024 * 1024 * 1024 - 1),
    'FAT32 files stay below 4 GB limit');
  Sizes := H2TestPlanFileSizes(10 * 1024 * 1024 + 12345, 4 * 1024 * 1024,
    1024 * 1024);
  Check((Length(Sizes) = 3) and (Sizes[0] = 4 * 1024 * 1024) and
    (Sizes[1] = 3 * 1024 * 1024) and (Sizes[2] = 3 * 1024 * 1024),
    'file plan is block-aligned');
  Check(H2TestIsTestFileName('ssdchecker_h2test_20261225_000001_001.bin'),
    'own test file prefix recognized');
  Check(not H2TestIsTestFileName('important.bin'), 'foreign file ignored');

  Dir := IncludeTrailingPathDelimiter(GetEnvironmentVariable('TEMP')) +
    'ssdchecker_test_h2_' + IntToStr(GetCurrentProcessId);
  ForceDirectories(Dir);
  try
    Check(H2TestGetFreeBytes(Dir, FreeBytes, Err) and (FreeBytes > 1024 * 1024),
      'free space available: ' + Err);
    Cfg := Default(TH2TestConfig);
    Cfg.Folder := Dir;
    Cfg.LimitMB := 1;
    Cfg.BlockSize := H2TEST_DEFAULT_BLOCK;
    Samples := 0;
    LastDone := 0;
    LastElapsed := 0;
    Res := RunH2Test(Cfg,
      procedure(const ASample: TH2TestSample; APhase: TH2TestPhase;
        ADoneBytes, ATotalBytes: UInt64; AElapsedSec: Double)
      begin
        Inc(Samples);
        LastDone := ASample.DoneBytes;
        LastElapsed := ASample.ElapsedSec;
      end,
      nil, nil);
    Check(Res.Ok and (not Res.Cancelled), 'write/verify completed: ' + Res.ErrorMessage);
    Check(Res.TotalBytes = 1024 * 1024, 'planned size is 1 MB');
    Check(Length(Res.Files) = 1, 'one test file created');
    Check(Res.VerifiedBytes = Res.TotalBytes, 'all bytes read back');
    Check((Res.ErrorCount = 0) and (Res.FirstError = ''), 'no data mismatches');
    Check(Samples > 0, 'speed samples emitted');
    Check((LastDone = Res.TotalBytes) and (LastElapsed > 0),
      'raw sample stores done bytes and elapsed time');
    Files := H2TestFindFiles(Dir);
    Check(Length(Files) = 1, 'created file left for user deletion');
    Check(H2TestDeleteFiles(Files, Deleted, Err) and (Deleted = 1),
      'test file deleted: ' + Err);
    Check(Length(H2TestFindFiles(Dir)) = 0, 'folder has no test files after delete');
  finally
    Files := H2TestFindFiles(Dir);
    if Length(Files) > 0 then
      H2TestDeleteFiles(Files, Deleted, Err);
    for I := 0 to High(Res.Files) do
      if FileExists(Res.Files[I]) then
        System.SysUtils.DeleteFile(Res.Files[I]);
    RemoveDir(Dir);
  end;
end;

procedure TestHtGraphResampling;
var
  Raw, Res: TArray<TH2TestSample>;
  Total, MB: UInt64;
  I: Integer;

  procedure AddRaw(AOffsetMB: UInt64; AElapsedSec: Double);
  var
    S: TH2TestSample;
  begin
    S := Default(TH2TestSample);
    S.Phase := htpWrite;
    S.DoneBytes := AOffsetMB * MB;
    S.ElapsedSec := AElapsedSec;
    S.Fraction := S.DoneBytes / Total;
    SetLength(Raw, Length(Raw) + 1);
    Raw[High(Raw)] := S;
  end;

begin
  WriteLn('H2 graph precision resampling');
  MB := 1000000;
  Total := 500 * MB;
  Raw := nil;
  // Интервалы: 100 МБ/с, 100 МБ/с, 100 МБ/с, 200 МБ/с.
  AddRaw(100, 1.0);
  AddRaw(200, 2.0);
  AddRaw(300, 3.0);
  AddRaw(500, 4.0);

  Res := BuildHtGraphSeries(Raw, htpWrite, hpmTime, 2.0, Total, 0, 1, 1000);
  Check((Length(Res) = 2) and (Abs(Res[0].SpeedMBps - 100) < 0.01) and
    (Abs(Res[1].SpeedMBps - 150) < 0.01),
    'time precision 2 s aggregates buckets');
  Check((Abs(Res[0].Fraction - 0.4) < 0.001) and
    (Abs(Res[1].Fraction - 1.0) < 0.001),
    'time buckets keep volume fraction position');

  Res := BuildHtGraphSeries(Raw, htpWrite, hpmBytes, 200 * MB, Total, 0, 1, 1000);
  Check((Length(Res) = 3) and (Abs(Res[0].SpeedMBps - 100) < 0.01) and
    (Abs(Res[1].SpeedMBps - (400.0 / 3.0)) < 0.01) and
    (Abs(Res[2].SpeedMBps - 200) < 0.01),
    'block-size precision 200 MB aggregates by volume');
  Check((Abs(Res[0].Fraction - 0.4) < 0.001) and
    (Abs(Res[1].Fraction - 0.8) < 0.001) and
    (Abs(Res[2].Fraction - 1.0) < 0.001),
    'byte buckets have expected volume fractions');

  Res := BuildHtGraphSeries(Raw, htpWrite, hpmTime, 1.0, Total, 0.4, 0.8, 1000);
  Check(Length(Res) > 0, 'view range returns points');
  I := 0;
  while I <= High(Res) do
  begin
    Check((Res[I].Fraction >= 0.4 - 1e-9) and (Res[I].Fraction <= 0.8 + 1e-9),
      'resampled point is clipped to view range');
    Inc(I);
  end;

  Res := BuildHtGraphSeries(Raw, htpWrite, hpmBytes, MB, Total, 0, 1, 5);
  Check((Length(Res) >= 1) and (Length(Res) <= 7),
    'block-size precision is capped by pixel budget: ' + IntToStr(Length(Res)));

  Res := BuildHtGraphSeries(Raw, htpVerify, hpmTime, 1.0, Total, 0, 1, 1000);
  Check(Length(Res) = 0, 'other phase returns empty series');
  Res := BuildHtGraphSeries(nil, htpWrite, hpmTime, 1.0, Total, 0, 1, 1000);
  Check(Length(Res) = 0, 'empty raw samples return empty series');
end;

procedure TestQuickCheck;
var
  Dir, Err: string;
  Res: TQuickCheckResult;
  I, CancelCount: Integer;
  Off, PrevOff: UInt64;
  Files: TArray<string>;
begin
  WriteLn('Quick check (ValiDrive-like)');
  Check(QuickCheckPlanBytes(1024 * 1024 * 1024, 0) = UInt64(1008) * 1024 * 1024,
    'quick plan reserves 16 MB and aligns');
  Check(QuickCheckPlanBytes(1024 * 1024 * 1024, 128 * 1024 * 1024) = UInt64(128) * 1024 * 1024,
    'quick plan respects limit');

  PrevOff := 0;
  for I := 0 to QCHECK_CELL_COUNT - 1 do
  begin
    Off := QuickCheckCellOffset(128 * 1024 * 1024, I, QCHECK_CELL_COUNT, QCHECK_BLOCK_SIZE);
    if I = 0 then
      Check(Off = 0, 'first sample at offset 0');
    if I > 0 then
      if Off <= PrevOff then
        Check(False, 'sample offsets must increase');
    if (Off mod QCHECK_MIN_BLOCK_SIZE) <> 0 then
      Check(False, 'sample offset must be 4K aligned');
    PrevOff := Off;
  end;
  Off := QuickCheckCellOffset(128 * 1024 * 1024, QCHECK_CELL_COUNT - 1,
    QCHECK_CELL_COUNT, QCHECK_BLOCK_SIZE);
  Check(Off + QCHECK_BLOCK_SIZE <= UInt64(128) * 1024 * 1024,
    'last sample stays inside target file');

  Dir := IncludeTrailingPathDelimiter(GetEnvironmentVariable('TEMP')) +
    'ssdchecker_test_quick_' + IntToStr(GetCurrentProcessId);
  if DirectoryExists(Dir) then
  begin
    Files := QuickCheckFindFiles(Dir);
    if Length(Files) > 0 then
      for I := 0 to High(Files) do
        System.SysUtils.DeleteFile(Files[I]);
    RemoveDir(Dir);
  end;
  ForceDirectories(Dir);
  try
    Res := RunQuickCheck(Dir, 128 * 1024 * 1024);
    Check(Res.Ok and (not Res.Cancelled) and (Res.ErrorMessage = ''),
      'quick check completed: ' + Res.ErrorMessage);
    Check((Res.ValidatedCount = QCHECK_CELL_COUNT) and
      (Res.ReadErrorCount = 0) and (Res.WriteErrorCount = 0) and
      (Res.NoStorageCount = 0),
      'all 576 quick-check samples validated');
    Check((Res.FilesDeleted = Length(Res.Files)) and (Res.DeleteError = '') and
      (Length(QuickCheckFindFiles(Dir)) = 0),
      'quick-check files deleted automatically');
    Check((Res.TargetBytes = UInt64(128) * 1024 * 1024) and
      (Res.BlockSize = QCHECK_BLOCK_SIZE) and (Length(Res.Cells) = QCHECK_CELL_COUNT),
      'quick-check result metadata');

    CancelCount := 0;
    Res := RunQuickCheck(Dir, 128 * 1024 * 1024, nil,
      function: Boolean
      begin
        Inc(CancelCount);
        Result := CancelCount > 4;
      end);
    Check(Res.Cancelled and (Length(QuickCheckFindFiles(Dir)) = 0) and
      (Res.FilesDeleted = Length(Res.Files)),
      'cancelled quick check cleans up files');
  finally
    Files := QuickCheckFindFiles(Dir);
    if Length(Files) > 0 then
      for I := 0 to High(Files) do
        System.SysUtils.DeleteFile(Files[I]);
    RemoveDir(Dir);
  end;
end;

procedure TestReport;
var
  S: TDriveSnapshot;
  Info: TDriveInfo;
  Json, Html, Md: string;
begin
  WriteLn('Report exporters');
  Info := Default(TDriveInfo);
  Info.Index := 0;
  Info.DevicePath := '\\.\PhysicalDrive0';
  Info.Model := 'Test "SSD" <Model>';
  Info.Firmware := 'FW1';
  Info.Serial := 'SN1';
  Info.BusName := 'NVMe';
  Info.MediaType := 'SSD';
  Info.SizeBytes := 1000000000;
  Info.SectorSize := 512;
  Info.IsSsd := True;
  Info.IsNvme := True;
  S := TDriveSnapshot.Create(Info);
  try
    S.CollectedAt := '2026-01-01 00:00:00';
    Json := BuildReportJson(S);
    Html := BuildReportHtml(S);
    Md := BuildReportMarkdown(S);
    Check(Json.Contains('"model": "Test \"SSD\" <Model>"'), 'JSON escaping');
    Check(Html.StartsWith('<!DOCTYPE html>') and Html.Contains('SSD Checker'), 'HTML generated');
    Check(Md.StartsWith('# SSD Checker') and Md.Contains('Test "SSD" <Model>'), 'Markdown generated');
  finally
    S.Free;
  end;
end;

procedure TestUnsupportedSata;
var
  Name, Msg, Found: string;
  S: TDriveSnapshot;
  Info: TDriveInfo;
  Kv: TKeyValueArray;
  I: Integer;
begin
  WriteLn('Unsupported SATA controllers');
  Check(DetectUnsupportedSataController('SanDisk Ultra II 240GB', 'X41200RL',
    Int64(240) * 1024 * 1024 * 1024, Name, Msg), 'SanDisk Ultra II 240GB detected');
  Check(Pos('88SS9190', Name) > 0, 'SanDisk Ultra II 240GB controller: ' + Name);
  Check(Pos('не поддерживается', Msg) > 0, 'unsupported message: ' + Msg);
  Check(DetectUnsupportedSataController('SanDisk Ultra II 480GB', 'X41200RL',
    Int64(480) * 1024 * 1024 * 1024, Name, Msg) and (Pos('88SS9189', Name) > 0),
    'SanDisk Ultra II 480GB controller: ' + Name);
  Check(not DetectUnsupportedSataController('Crucial BX500', 'M6CR060',
    Int64(480) * 1024 * 1024 * 1024, Name, Msg), 'supported Crucial BX500 not classified unsupported');
  Check(not DetectUnsupportedSataController('MSI S270 480GB', 'SHFME0.0',
    Int64(480) * 1024 * 1024 * 1024, Name, Msg), 'MSI S270 firmware SH... is not unsupported');
  Check(IsPhisonS17Firmware('SHFME0.0'), 'firmware SH... detected as Phison S17');
  Check(not IsPhisonS17Firmware('SBFM61.5'), 'S11 firmware SBFM not classified as S17');

  Info := Default(TDriveInfo);
  Info.Model := 'SanDisk Ultra II 240GB';
  S := TDriveSnapshot.Create(Info);
  try
    S.Flash.Attempted := True;
    S.Flash.Supported := False;
    S.Flash.ControllerName := 'Marvell 88SS9190 (SanDisk Ultra II, custom firmware)';
    S.Flash.Message := 'Flash ID не поддерживается: проприетарный контроллер Marvell/SanDisk.';
    Kv := BuildOverviewKV(S);
    Found := '';
    for I := 0 to High(Kv) do
      if Kv[I].Key = 'NAND Flash' then
        Found := Kv[I].Value;
    Check((Found = S.Flash.Message) and (Pos('Не определён', Found) = 0),
      'unsupported NAND Flash overview: ' + Found);
  finally
    S.Free;
  end;
end;

procedure TestProprietaryControllers;
var
  Name, Msg: string;
  Info: TDriveInfo;
  NvmeId: TNvmeIdentifyInfo;
  Dev: TStorageDevice;
  Db: TNandDatabase;
  Reader: TFlashIdReader;
  SRes: TFlashIdResult;
  NRes: TNvmeFlashResult;
  Sab: Int64;
  Ok: Boolean;
begin
  WriteLn('Proprietary controllers');
  Sab := Int64(500) * 1024 * 1024 * 1024;

  // SATA: Samsung и WD/SanDisk определяются по модели до vendor-команд.
  Check(DetectUnsupportedSataController('Samsung SSD 870 EVO 500GB', 'SVT02B6Q', Sab,
    Name, Msg) and (Name = 'Samsung') and (Pos('проприетарный контроллер Samsung', Msg) > 0),
    'Samsung SATA detected: ' + Msg);
  Check(DetectUnsupportedSataController('SAMSUNG MZ7LN512HMJP-000L7', 'EXT03X0Q', Sab,
    Name, Msg) and (Name = 'Samsung'), 'Samsung OEM SATA detected');
  Check(DetectUnsupportedSataController('WDC WDS100T2B0A-00SM50', '411020WD', Sab,
    Name, Msg) and (Name = 'WD/SanDisk') and
    (Pos('проприетарный контроллер WD/SanDisk', Msg) > 0),
    'WD SATA detected: ' + Msg);
  Check(DetectUnsupportedSataController('SanDisk SSD PLUS 480GB', 'UF4500RL', Sab,
    Name, Msg) and (Name = 'WD/SanDisk'), 'SanDisk SATA detected');
  Check(not DetectUnsupportedSataController('Crucial MX500 500GB', 'M3CR045',
    Sab, Name, Msg), 'Crucial MX500 is not classified proprietary');
  Check(DetectUnsupportedSataController('SK hynix SL308 250GB', '2.00', Sab,
    Name, Msg) and (Name = 'SK hynix') and
    (Pos('проприетарный контроллер SK hynix', Msg) > 0),
    'SK hynix SATA detected: ' + Msg);
  Check(DetectUnsupportedSataController('SHGS31-500GS', '1.00', Sab,
    Name, Msg) and (Name = 'SK hynix'), 'SK hynix Gold S31 SATA detected');

  Info := Default(TDriveInfo);
  Info.Model := 'Samsung SSD 870 EVO 500GB';
  Info.Firmware := 'SVT02B6Q';
  Info.Bus := dbSata;
  Info.IsSsd := True;
  Info.SizeBytes := Sab;
  Db := TNandDatabase.Create;
  Dev := TStorageDevice.Create(Info);
  Reader := TFlashIdReader.Create(Db);
  try
    SRes := Reader.Read(Dev);
    Check(SRes.Attempted and (not SRes.Supported) and (SRes.ControllerName = 'Samsung') and
      (Pos('проприетарный контроллер Samsung', SRes.Message) > 0) and
      (Pos('SMI', SRes.Message) = 0) and (Pos('Phison', SRes.Message) = 0) and
      (Pos('SandForce', SRes.Message) = 0),
      'Samsung SATA skips all vendor probes: ' + SRes.Message);
  finally
    Reader.Free;
    Dev.Free;
    Db.Free;
  end;

  // NVMe: проверка по VID/SSVID и модели, включая ручной выбор семейства.
  NvmeId := Default(TNvmeIdentifyInfo);
  NvmeId.Available := True;
  NvmeId.VID := $144D;
  NvmeId.SSVID := $144D;
  NvmeId.Model := 'Samsung SSD 970 EVO Plus 1TB';
  Check(DetectUnsupportedNvmeController(NvmeId, Name, Msg) and
    (Name = 'Samsung NVMe') and (Pos('проприетарный контроллер Samsung', Msg) > 0),
    'Samsung NVMe detected by VID: ' + Msg);

  Info := Default(TDriveInfo);
  Info.IsNvme := True;
  Dev := TStorageDevice.Create(Info);
  try
    Ok := ReadNvmeFlashId(Dev, NvmeId, '', NRes);
    Check((not Ok) and (Pos('проприетарный контроллер Samsung', NRes.Error) > 0) and
      (Pos('NVMe controller', NRes.Error) = 0),
      'Samsung NVMe returns concise unsupported error: ' + NRes.Error);
    Ok := ReadNvmeFlashId(Dev, NvmeId, 'phison', NRes);
    Check((not Ok) and (Pos('проприетарный контроллер Samsung', NRes.Error) > 0),
      'Samsung NVMe blocked even with forced family');

    NvmeId := Default(TNvmeIdentifyInfo);
    NvmeId.Available := True;
    NvmeId.VID := $15B7;
    NvmeId.SSVID := $15B7;
    NvmeId.Model := 'WD_BLACK SN850X 1000GB';
    Ok := ReadNvmeFlashId(Dev, NvmeId, '', NRes);
    Check((not Ok) and (Pos('проприетарный контроллер WD/SanDisk', NRes.Error) > 0) and
      (NRes.ControllerName = 'WD/SanDisk NVMe'),
      'WD/SanDisk NVMe detected: ' + NRes.Error);

    // Проверка по модели, если VID/SSVID не указаны.
    NvmeId := Default(TNvmeIdentifyInfo);
    NvmeId.Available := True;
    NvmeId.Model := 'Samsung SSD 980 PRO 1TB';
    Check(DetectUnsupportedNvmeController(NvmeId, Name, Msg),
      'Samsung NVMe detected by model without VID');
    NvmeId.Model := 'SanDisk Extreme Pro 1TB';
    Check(DetectUnsupportedNvmeController(NvmeId, Name, Msg),
      'SanDisk NVMe detected by model without VID');

    // SK hynix: собственные контроллеры и OEM-серии.
    NvmeId := Default(TNvmeIdentifyInfo);
    NvmeId.Available := True;
    NvmeId.VID := $1C5F;
    NvmeId.SSVID := $1C5F;
    NvmeId.Model := 'PC401 NVMe SK hynix 512GB';
    Ok := ReadNvmeFlashId(Dev, NvmeId, '', NRes);
    Check((not Ok) and (Pos('проприетарный контроллер SK hynix', NRes.Error) > 0) and
      (NRes.ControllerName = 'SK hynix NVMe'),
      'SK hynix NVMe detected by VID: ' + NRes.Error);
    NvmeId := Default(TNvmeIdentifyInfo);
    NvmeId.Available := True;
    NvmeId.Model := 'SHPP41-2000GM';
    Check(DetectUnsupportedNvmeController(NvmeId, Name, Msg) and
      (Pos('проприетарный контроллер SK hynix', Msg) > 0),
      'SK hynix Platinum P41 detected by model');
    NvmeId.Model := 'SOLIDIGM SSDPFKKW010X7';
    Check(DetectUnsupportedNvmeController(NvmeId, Name, Msg) and
      (Pos('проприетарный контроллер SK hynix', Msg) > 0),
      'Solidigm P44 Pro (SK hynix controller) detected');
    NvmeId.Model := 'SOLIDIGM SSDPFKNU010TZ';
    Check(not DetectUnsupportedNvmeController(NvmeId, Name, Msg),
      'Solidigm P41 Plus (SMI controller) not blocked as proprietary');

    // Intel Optane и серверные Intel/Solidigm NVMe.
    NvmeId := Default(TNvmeIdentifyInfo);
    NvmeId.Available := True;
    NvmeId.VID := $8086;
    NvmeId.SSVID := $8086;
    NvmeId.Model := 'INTEL SSDPED1D480GA';
    Ok := ReadNvmeFlashId(Dev, NvmeId, '', NRes);
    Check((not Ok) and (Pos('проприетарный контроллер Intel Optane', NRes.Error) > 0) and
      (NRes.ControllerName = 'Intel Optane NVMe'),
      'Intel Optane 900P detected: ' + NRes.Error);
    NvmeId.Model := 'INTEL OPTANE MEMORY';
    Check(DetectUnsupportedNvmeController(NvmeId, Name, Msg),
      'Intel Optane Memory detected by name');
    NvmeId.Model := 'INTEL SSDPEKNW512G8';
    Check(not DetectUnsupportedNvmeController(NvmeId, Name, Msg),
      'Intel 660p (SMI controller) not blocked as Optane');

    // Micron/Crucial P5 и P5 Plus; P3 Plus на Phison не блокируется.
    NvmeId := Default(TNvmeIdentifyInfo);
    NvmeId.Available := True;
    NvmeId.VID := $C0A9;
    NvmeId.SSVID := $C0A9;
    NvmeId.Model := 'CT1000P5SSD8';
    Check(DetectUnsupportedNvmeController(NvmeId, Name, Msg) and
      (Pos('проприетарный контроллер Micron/Crucial', Msg) > 0),
      'Crucial P5 detected: ' + Msg);
    NvmeId.Model := 'CT1000P5PSSD8';
    Ok := ReadNvmeFlashId(Dev, NvmeId, '', NRes);
    Check((not Ok) and (Pos('проприетарный контроллер Micron/Crucial', NRes.Error) > 0) and
      (NRes.ControllerName = 'Micron/Crucial NVMe'),
      'Crucial P5 Plus detected: ' + NRes.Error);
    NvmeId.Model := 'CT1000P3PSSD8';
    Check(not DetectUnsupportedNvmeController(NvmeId, Name, Msg),
      'Crucial P3 Plus (Phison controller) not blocked as Micron proprietary');

    // Kioxia/Toshiba OEM XG и Apple OEM SSD.
    NvmeId := Default(TNvmeIdentifyInfo);
    NvmeId.Available := True;
    NvmeId.VID := $1E0F;
    NvmeId.SSVID := $1E0F;
    NvmeId.Model := 'KXG60ZNV1T02 TOSHIBA';
    Check(DetectUnsupportedNvmeController(NvmeId, Name, Msg) and
      (Pos('проприетарный контроллер Kioxia/Toshiba', Msg) > 0),
      'Kioxia XG6 detected: ' + Msg);
    NvmeId.Model := 'KIOXIA-EXCERIA PLUS G2 SSD';
    Check(not DetectUnsupportedNvmeController(NvmeId, Name, Msg),
      'Kioxia Exceria (Phison controller) not blocked as proprietary');
    NvmeId := Default(TNvmeIdentifyInfo);
    NvmeId.Available := True;
    NvmeId.VID := $106B;
    NvmeId.SSVID := $106B;
    NvmeId.Model := 'APPLE SSD AP1024N';
    Check(DetectUnsupportedNvmeController(NvmeId, Name, Msg) and
      (Pos('проприетарный контроллер Apple', Msg) > 0),
      'Apple NVMe detected: ' + Msg);

    // Обычный неизвестный вендор не должен считаться проприетарным.
    NvmeId := Default(TNvmeIdentifyInfo);
    NvmeId.Available := True;
    NvmeId.VID := $C0A9;
    NvmeId.SSVID := $C0A9;
    NvmeId.Model := 'Test NVMe Controller';
    Check(not DetectUnsupportedNvmeController(NvmeId, Name, Msg),
      'unknown NVMe vendor is not misclassified as proprietary');
  finally
    Dev.Free;
  end;
end;

procedure TestUsbMessages;
var
  S: TDriveSnapshot;
  Info: TDriveInfo;
  Kv: TKeyValueArray;
  I: Integer;
  Identify, Summary, UsbVid, UsbSpeed, UsbVendor, UsbController,
    ScsiInq, ScsiVpd: string;
  Guess: TUsbControllerGuess;
  Db: TNandDatabase;
  Dev: TStorageDevice;
  Reader: TFlashIdReader;
  FRes: TFlashIdResult;
  Data: TBytes;
  V, D: Word;
  Vendor, Product, Rev: string;
  Ver, DevType: Byte;
  Function MakeInquiry: TBytes;
  var
    J: Integer;
    S: AnsiString;
  begin
    SetLength(Result, 36);
    FillChar(Result[0], 36, 0);
    Result[2] := 4;
    S := 'NETAC   ';
    for J := 0 to 7 do
      Result[8 + J] := Ord(S[J + 1]);
    S := 'OnlyDisk        ';
    for J := 0 to 15 do
      Result[16 + J] := Ord(S[J + 1]);
    S := '3.20';
    for J := 0 to 3 do
      Result[32 + J] := Ord(S[J + 1]);
  end;
begin
  WriteLn('USB flash diagnostics messages');
  Check(UsbSpeedDisplay(2).Contains('480'), 'USB High-Speed is 480 Mbit/s: ' + UsbSpeedDisplay(2));
  Check(UsbSpeedDisplay(3).Contains('5 Гбит'), 'USB SuperSpeed is 5 Gbit/s: ' + UsbSpeedDisplay(3));
  Check(UsbSpeedDisplay(4).Contains('10 Гбит'), 'USB SuperSpeed+ is 10 Gbit/s: ' + UsbSpeedDisplay(4));
  Check(ParseUsbInstanceVidPid('USB\VID_0DD8&PID_3801\FC0337D111EEE', V, D) and
    (V = $0DD8) and (D = $3801), 'USB VID/PID parsed from instance id');
  Check(not ParseUsbInstanceVidPid('USBSTOR\DISK&VEN_NETAC&PROD_ONLYDISK', V, D),
    'USBSTOR id is not treated as USB VID/PID');
  Guess := GuessUsbController($0DD8, $3801);
  Check(Guess.Known and Guess.VendorName.Contains('Netac') and
    Guess.ControllerHint.Contains('FC3379'),
    'USB DB Netac 0DD8:3801 -> FirstChip hint: ' + Guess.ControllerHint);
  Guess := GuessUsbController($05E3, $0764);
  Check(Guess.Known and Guess.VendorName.Contains('Genesys') and
    Guess.ControllerHint.Contains('Card Reader'),
    'USB DB Genesys 05E3:0764 -> card reader hint: ' + Guess.ControllerHint);
  Guess := GuessUsbController($090C, $9999);
  Check(Guess.Known and Guess.VendorName.Contains('Silicon Motion') and
    Guess.ControllerHint.Contains('SMI'),
    'USB DB VID 090C -> SMI family hint: ' + Guess.ControllerHint);
  Guess := GuessUsbController($FFFF, $FFFF, 'Generic MassStorageClass');
  Check((not Guess.Known) and Guess.VendorName.Contains('неизвестный') and
    Guess.ControllerHint.Contains('Generic USB Mass Storage'),
    'USB DB unknown VID/PID fallback: ' + Guess.VendorName + ' / ' + Guess.ControllerHint);
  Data := MakeInquiry;
  Check(ParseScsiInquiry(Data, Vendor, Product, Rev, Ver, DevType) and
    (Vendor = 'NETAC') and (Product = 'OnlyDisk') and (Rev = '3.20') and (Ver = 4),
    'SCSI INQUIRY parsed: ' + Vendor + '/' + Product + '/' + Rev);
  Check(ParseScsiVpdSupported(BytesOf([0, 0, 0, 3, $00, $80, $83])) = '00 80 83',
    'SCSI VPD supported pages parsed');
  Check(ParseScsiVpdSerial(BytesOf([0, $80, 0, 4, Ord('A'), Ord('B'), Ord('C'), 32])) = 'ABC',
    'SCSI VPD page 0x80 serial parsed');
  Data := BytesOf([0, $83, 0, 12, 2, 8, 0, 8, Ord('N'), Ord('A'), Ord('N'), Ord('D'),
    Ord('1'), Ord('2'), Ord('3'), Ord('4')]);
  Check((Pos('SCSI name', ParseScsiVpdIdentifiers(Data)) > 0) and
    (Pos('NAND1234', ParseScsiVpdIdentifiers(Data)) > 0),
    'SCSI VPD page 0x83 identifier parsed: ' + ParseScsiVpdIdentifiers(Data));

  Info := Default(TDriveInfo);
  Info.Model := 'Netac OnlyDisk';
  Info.Bus := dbUsb;
  Info.MediaType := 'Flash';
  Info.IsFlash := True;
  S := TDriveSnapshot.Create(Info);
  try
    S.AtaId.ErrorMessage := 'ATA 0xEC: Такой запрос не поддерживается (код 50) | SCSI: status=0x02';
    S.Smart.ErrorMessage := 'ATA 0xB0: Такой запрос не поддерживается (код 50)';
    S.UsbPassport.IsUsb := True;
    S.UsbPassport.Available := True;
    S.UsbPassport.HasVidPid := True;
    S.UsbPassport.Vid := $0DD8;
    S.UsbPassport.Pid := $3801;
    Guess := GuessUsbController($0DD8, $3801);
    S.UsbPassport.VendorName := Guess.VendorName;
    S.UsbPassport.ControllerHint := Guess.ControllerHint;
    S.UsbPassport.SpeedText := UsbSpeedDisplay(2);
    S.UsbPassport.ScsiInquiryOk := True;
    S.UsbPassport.ScsiVendor := 'NETAC';
    S.UsbPassport.ScsiProduct := 'OnlyDisk';
    S.UsbPassport.ScsiRevision := '3.20';
    S.UsbPassport.ScsiVersion := 4;
    S.UsbPassport.VpdSupportedPages := '00 80 83';
    S.UsbPassport.VpdSerial := 'FC0337D111EEE';
    S.UsbPassport.VpdIdentifiers := '[SCSI name] NAND1234';
    Kv := BuildOverviewKV(S);
    Identify := '';
    UsbVid := '';
    UsbVendor := '';
    UsbController := '';
    UsbSpeed := '';
    ScsiInq := '';
    ScsiVpd := '';
    for I := 0 to High(Kv) do
    begin
      if Kv[I].Key = 'Identify' then Identify := Kv[I].Value;
      if Kv[I].Key = 'USB VID / PID' then UsbVid := Kv[I].Value;
      if Kv[I].Key = 'USB производитель' then UsbVendor := Kv[I].Value;
      if Kv[I].Key = 'USB контроллер (предположение)' then UsbController := Kv[I].Value;
      if Kv[I].Key = 'USB скорость' then UsbSpeed := Kv[I].Value;
      if Kv[I].Key = 'SCSI INQUIRY' then ScsiInq := Kv[I].Value;
      if Kv[I].Key = 'SCSI VPD' then ScsiVpd := Kv[I].Value;
    end;
    Check((Pos('USB-накопитель', Identify) > 0) and
      (Pos('нужны права', Identify) = 0),
      'USB Identify does not blame admin rights: ' + Identify);
    Check(UsbVid = '0x0DD8 / 0x3801', 'USB passport VID/PID row: ' + UsbVid);
    Check((Pos('Netac', UsbVendor) > 0) and (Pos('FC3379', UsbController) > 0),
      'USB passport vendor/controller guess rows: ' + UsbVendor + ' / ' + UsbController);
    Check(Pos('480', UsbSpeed) > 0, 'USB passport speed row: ' + UsbSpeed);
    Check((Pos('NETAC OnlyDisk 3.20', ScsiInq) > 0) and (Pos('SCSI version 4', ScsiInq) > 0),
      'USB passport SCSI INQUIRY row: ' + ScsiInq);
    Check((Pos('00 80 83', ScsiVpd) > 0) and (Pos('S/N: FC0337D111EEE', ScsiVpd) > 0) and
      (Pos('ID: [SCSI name] NAND1234', ScsiVpd) > 0),
      'USB passport SCSI VPD row: ' + ScsiVpd);
    Summary := BuildSummaryText(S);
    Check((Pos('USB-накопитель', Summary) > 0) and
      (Pos('запустите программу от имени администратора', LowerCase(Summary)) = 0),
      'USB summary does not demand admin rights');
  finally
    S.Free;
  end;

  Info := Default(TDriveInfo);
  Info.Model := 'SATA SSD';
  Info.Bus := dbSata;
  S := TDriveSnapshot.Create(Info);
  try
    S.AtaId.ErrorMessage :=
      'ATA 0xEC: Отказано в доступе. Запустите программу от имени администратора (код 5). | SCSI: ...';
    Kv := BuildOverviewKV(S);
    Identify := '';
    for I := 0 to High(Kv) do
      if Kv[I].Key = 'Identify' then
        Identify := Kv[I].Value;
    Check(Pos('Отказано в доступе', Identify) > 0,
      'access denied Identify reports admin rights: ' + Identify);
  finally
    S.Free;
  end;

  Info := Default(TDriveInfo);
  Info.Model := 'Netac OnlyDisk';
  Info.Bus := dbUsb;
  Info.MediaType := 'Flash';
  Info.IsFlash := True;
  Db := TNandDatabase.Create;
  Dev := TStorageDevice.Create(Info);
  Reader := TFlashIdReader.Create(Db);
  try
    FRes := Reader.Read(Dev);
    Check(FRes.Attempted and (not FRes.Supported) and
      (Pos('USB-контроллер', FRes.Message) > 0) and
      (Pos('SATA Flash ID', FRes.Message) = 0),
      'USB flash uses concise Flash ID message: ' + FRes.Message);
  finally
    Reader.Free;
    Dev.Free;
    Db.Free;
  end;
end;

procedure TestS17Protocol;
var
  Data, Challenge, Resp, Key, Iv, Plain, Cipher, SessionKey: TBytes;
  Desc, DescCopy: TBytes;
  I: Integer;
  Ok: Boolean;
  Crc: Word;
  Code, SubCode: Byte;

  function HexBytes(const S: string): TBytes;
  var
    J: Integer;
    function Nib(C: Char): Byte;
    begin
      if C in ['0'..'9'] then Result := Ord(C) - Ord('0')
      else if C in ['A'..'F'] then Result := Ord(C) - Ord('A') + 10
      else Result := Ord(C) - Ord('a') + 10;
    end;
  begin
    SetLength(Result, Length(S) div 2);
    for J := 0 to High(Result) do
      Result[J] := (Nib(S[J * 2 + 1]) shl 4) or Nib(S[J * 2 + 2]);
  end;

  function BytesToHex(const B: TBytes; AStart, ACount: Integer): string;
  var
    J: Integer;
  begin
    Result := '';
    for J := AStart to AStart + ACount - 1 do
      Result := Result + IntToHex(B[J], 2);
  end;

begin
  WriteLn('Phison S17 protocol');
  // CRC16-CCITT, полином 0x1021, начальное значение 0, без финального XOR.
  Data := HexBytes('313233343536373839');
  Check(S17Crc16(Data, 0, Length(Data)) = $31C3, 'S17 CRC16-CCITT vector');

  // Дескриптор VUC: тип D2, длина 512, опкод 0x90, дополнительное поле 1.
  Desc := S17BuildVucDescriptor(S17_OP_FLASHINFO, S17_DESC_READ, 512, 1, 0);
  Check((Length(Desc) = 64) and (Desc[0] = $D2) and (Desc[$28] = $80) and
    (Desc[$30] = $90) and (Desc[$34] = 1), 'S17 VUC descriptor layout');
  DescCopy := Copy(Desc, 0, 64);
  DescCopy[$3E] := 0;
  DescCopy[$3F] := 0;
  Crc := S17Crc16(DescCopy, 0, 64);
  Check((Desc[$3E] = Byte(Crc shr 8)) and (Desc[$3F] = Byte(Crc and $FF)),
    'S17 VUC descriptor CRC16 placement');

  // Статус VUC: code=((st[15]&1)<<7)|(st[14]>>1), sub=(st[15]>>1)&7.
  Data := nil;
  SetLength(Data, 16);
  FillChar(Data[0], 16, 0);
  Data[14] := $16; // code 0x0B = 0x16 >> 1
  Data[15] := $02; // sub = (0x02 >> 1) & 7 = 1
  Ok := S17ParseVucStatus(Data, Code, SubCode);
  Check(Ok and (Code = $0B) and (SubCode = 1) and S17IsAcceptedStatus(Code, SubCode),
    'S17 VUC accepted status 0x0B/1');
  Data[14] := 0;
  Data[15] := $00;
  Ok := S17ParseVucStatus(Data, Code, SubCode);
  Check(Ok and (Code = 0) and (SubCode = 0) and S17IsAcceptedStatus(Code, SubCode),
    'S17 VUC accepted status 0/0');
  Data[14] := $20; // code 0x10
  Data[15] := $00; // sub 0
  Ok := S17ParseVucStatus(Data, Code, SubCode);
  Check(Ok and (Code = $10) and (SubCode = 0) and (not S17IsAcceptedStatus(Code, SubCode)),
    'S17 VUC rejected status 0x10/0');

  // NIST FIPS-197 AES-256: один блок, IV = 0.
  Key := HexBytes('000102030405060708090A0B0C0D0E0F101112131415161718191A1B1C1D1E1F');
  Iv := HexBytes('00000000000000000000000000000000');
  Plain := HexBytes('00112233445566778899AABBCCDDEEFF');
  Cipher := Aes256CbcEncrypt(Key, Iv, Plain);
  Check(BytesToHex(Cipher, 0, 16) = '8EA2B7CA516745BFEAFC49904B496089',
    'AES-256 CBC FIPS-197 block vector');

  // Вектор из VLO oracle: первые 512 байт challenge, вторая половина нулевая,
  // корректный CRC challenge = 0xF3732BFC (little-endian FC 2B 73 F3).
  Challenge := HexBytes(
    '112E4B6884A3BEDDFB1431526E89A4C7E5FA1F3C50778AA9CFE005263A5D7093' +
    'B9C6E3002C4B567593BCD9FA06214C6F8D92B7D4F81F22416788ADCED2F5183B' +
    '417E9BB8D4F3EE0D2B446182BED9F417352A4F6C80A7DAF91F3055766A8DA0C3' +
    'E91633507C9B86A5C3EC092A56719CBFDDC2E704284F7291B7D8FD1E0225486B' +
    'B18EEBC824031E7D5BB491F2CE290467455ABF9CF0D72A096F40A5869AFDD033' +
    '196643A08CEBF6D5331C795AA681ECCF2D32177458BF82E1C7280D6E7255B89B' +
    'E1DE3B1874534EAD8BE4C1221E7954B7958AEFCC20077A59BF90F5D6CA2D0063' +
    '49B693F0DC3B2605634CA98AF6D13C1F7D6247A488EFD23117785DBEA285E8CB' +
    '516E0B28C4E3FE9DBB5471122EC9E487A5BA5F7C1037CAE98FA045667A1D30D3' +
    'F986A3406C0B1635D3FC99BA46610C2FCDD2F794B85F620127C8ED8E92B5587B' +
    '013EDBF894B3AE4D6B0421C2FE99B457756A0F2CC0E79AB95F7015362ACDE083' +
    'A95673103CDBC6E583AC496A1631DCFF9D82A744680F32D1F798BD5E4265082B' +
    'F1CEAB8864435E3D1BF4D1B28E694427051AFFDCB0976A492F00E5C6DABD9073' +
    '592603E0CCABB695735C391AE6C1AC8F6D72573418FFC2A187684D2E3215F8DB' +
    'A19E7B5834130EEDCBA481625E3914F7D5CAAF8C60473A19FFD0B5968A6D4023' +
    '09F6D3B09C7B6645230CE9CAB6917C5F3D2207E4C8AF927157381DFEE2C5A88B');
  SetLength(Challenge, 1024); // остальные байты нулевые
  Challenge[1020] := $FC;
  Challenge[1021] := $2B;
  Challenge[1022] := $73;
  Challenge[1023] := $F3;
  Ok := S17BuildUnlockResponse(Challenge, 1, Resp, SessionKey);
  Check(Ok and (Length(Resp) = 512), 'S17 key1 unlock response generated');
  Check(Ok and (Length(SessionKey) = 32), 'S17 session key generated');
  Desc := S17BuildVucDescriptor(S17_OP_FLASHINFO, S17_DESC_READ, 512, 1, 0);
  DescCopy := S17TransformVucDescriptor(Desc, SessionKey);
  Check((DescCopy[0] = $E2) and (DescCopy[$30] <> Desc[$30]),
    'S17 VUC descriptor is AES-obfuscated with session key');
  Desc := S17BuildVucDescriptor(S17_OP_SYSINFO, S17_DESC_READ, 4096, 0, 0);
  DescCopy := S17TransformVucDescriptor(Desc, SessionKey);
  Check((DescCopy[0] = $D2) and (DescCopy[$30] = $80) and (DescCopy[$3E] = Desc[$3E]),
    'S17 exempt VUC descriptor stays unchanged');
  Check(Ok and (BytesToHex(Resp, 0, 32) =
    '923CDB7DF5E008A6A60F8ABE01F31386C7A234E015BD02B9B5A44F046F51D43A'),
    'S17 unlock response AES-256-CBC matches VLO oracle');
  Check(Ok and (BytesToHex(Resp, 256, 16) = '941B066C81DBA79F5B9DCC31ADA02D1C'),
    'S17 unlock response middle RSA part matches VLO oracle');
  Check(Ok and (BytesToHex(Resp, 508, 4) = '3FE546AB'),
    'S17 unlock response CRC32 matches VLO oracle');
  Challenge[1023] := 0;
  Check(not S17BuildUnlockResponse(Challenge, 1, Resp, SessionKey),
    'S17 invalid challenge CRC rejected');
end;

procedure TestDiagLayout;
var
  D1, D2, DateStr: string;
begin
  WriteLn('Diagnostics layout');
  DateStr := FormatDateTime('yyyy-mm-dd', Now);
  SetDiagDriveContext('disk1_Model A_SN:1');
  D1 := DiagDirectory;
  Check(Pos('\diag\' + DateStr + '\disk1_Model_A_SN1', D1) > 0,
    'diag path includes day and sanitized drive: ' + D1);
  SetDiagDriveContext('disk2_Model B_SN2');
  D2 := DiagDirectory;
  Check((D1 <> D2) and (Pos('\diag\' + DateStr + '\disk2_Model_B_SN2', D2) > 0),
    'different drives use separate diag directories: ' + D2);
end;

procedure TestSandforceUnlock;
var
  Key: TBytes;
  Block, Expected: TBytes;
  Packet, Resp: TBytes;
  KeyName: string;
  I: Integer;
  Ok: Boolean;

  function HexBytes(const S: string): TBytes;
  var
    I: Integer;
    function Nib(C: Char): Byte;
    begin
      if C in ['0'..'9'] then Result := Ord(C) - Ord('0')
      else if C in ['A'..'F'] then Result := Ord(C) - Ord('A') + 10
      else Result := Ord(C) - Ord('a') + 10;
    end;
  begin
    SetLength(Result, Length(S) div 2);
    for I := 0 to High(Result) do
      Result[I] := (Nib(S[I * 2 + 1]) shl 4) or Nib(S[I * 2 + 2]);
  end;

  function BytesToHex(const B: TBytes; AStart, ACount: Integer): string;
  var
    I: Integer;
  begin
    Result := '';
    for I := AStart to AStart + ACount - 1 do
      Result := Result + IntToHex(B[I], 2);
  end;

begin
  // NIST FIPS-197 AES-128 test vector (ECB single block)
  Key := HexBytes('000102030405060708090A0B0C0D0E0F');
  Block := HexBytes('00112233445566778899AABBCCDDEEFF');
  Expected := HexBytes('69C4E0D86A7B0430D8CDB78070B4C55A');
  Block := Aes128EncryptBlock(Key, Block);
  Check(BytesToHex(Block, 0, 16) = BytesToHex(Expected, 0, 16), 'AES-128 FIPS-197 block vector');

  // SandForce AES-128-CBC challenge vector (default key, plaintext 0x00..0xFF)
  Key := HexBytes('0B3F5E6C6FE14A5E8434156F72EEB95A');
  Block := HexBytes('FA8D465483C6EDD8375A9DC13E691B04');
  SetLength(Resp, 256);
  for I := 0 to 255 do
    Resp[I] := Byte(I);
  Packet := Aes128CbcEncrypt(Key, Block, Resp);
  Expected := HexBytes('B1239A8153FDA3BDDE8CD5EF6971AE84FF71CE24965C2C3C71CC1D6889205C04');
  Ok := BytesToHex(Packet, 0, 32) = BytesToHex(Expected, 0, 32);
  Expected := HexBytes('12847D46674199107FFF6CDFE7055E906846CB054C8710E7ED0595C6D3FD275F');
  Ok := Ok and (BytesToHex(Packet, 32, 32) = BytesToHex(Expected, 0, 32));
  Check(Ok, 'SandForce AES-128-CBC default key vector');

  // Unlock packet: Intel CID1=180 selects the Intel key ("Suzy&RichBergin ")
  SetLength(Resp, 512);
  FillChar(Resp[0], 512, 0);
  Resp[4] := 0;
  Resp[8] := 180;
  Resp[9] := 0;
  Resp[12] := 0;
  Resp[13] := 0;
  for I := 0 to 255 do
    Resp[256 + I] := Byte(I);
  Packet := BuildSandforceUnlockPacket(Resp, KeyName);
  Check((Length(Packet) = 512) and (KeyName = 'intel'), 'Intel CID selects Intel unlock key: ' + KeyName);
  Check((Packet[0] = $01) and (Packet[1] = $C0) and (Packet[2] = $01), 'unlock packet header');
  Ok := True;
  for I := 3 to 255 do
    if Packet[I] <> 0 then
      Ok := False;
  Check(Ok, 'unlock packet header area zeroed');
  Expected := HexBytes('2F9DAE01307E44EC1DEE49B4765E43FC02782B5DFFF681954F479411156055AC');
  Check(BytesToHex(Packet, 256, 32) = BytesToHex(Expected, 0, 32), 'Intel unlock key CBC ciphertext');

  // Unknown CID falls back to default key
  Resp[8] := 1;
  Packet := BuildSandforceUnlockPacket(Resp, KeyName);
  Check((Length(Packet) = 512) and (KeyName = 'default'), 'unknown CID uses default key');
  Expected := HexBytes('B1239A8153FDA3BDDE8CD5EF6971AE84FF71CE24965C2C3C71CC1D6889205C04');
  Check(BytesToHex(Packet, 256, 32) = BytesToHex(Expected, 0, 32), 'default key CBC ciphertext');

  // Controller series + HW revision from log 0xE1 (Intel 520 dump)
  FillChar(Resp[0], 512, 0);
  Resp[$28] := $00;
  Resp[$29] := $20;
  Resp[$2A] := $BB;
  Resp[$2B] := $26;
  Check(SandforceControllerName(Resp) = 'SandForce SF-2000 (HW Rev 200026BB)',
    'SandForce controller name: ' + SandforceControllerName(Resp));
end;

begin
  SetConsoleOutputCP(CP_UTF8);
  Passed := 0;
  Failed := 0;
  WriteLn('SSD Checker tests');
  WriteLn('==================');
  TestNandDb;
  TestAtaSmart;
  TestNvmeHealth;
  TestAtaIdentify;
  TestSmartHelp;
  TestBenchmarkFile;
  TestH2Test;
  TestHtGraphResampling;
  TestQuickCheck;
  TestReport;
  TestUnsupportedSata;
  TestProprietaryControllers;
  TestUsbMessages;
  TestS17Protocol;
  TestDiagLayout;
  TestSandforceUnlock;
  WriteLn;
  WriteLn(Format('Result: %d passed, %d failed', [Passed, Failed]));
  if Failed > 0 then
    Halt(1);
end.
