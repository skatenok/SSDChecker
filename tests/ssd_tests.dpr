program ssd_tests;

{ Lightweight self-contained test runner for SSD Checker (no DUnit dependency). }

{$APPTYPE CONSOLE}

uses
  System.SysUtils,
  System.IOUtils,
  Winapi.Windows,
  SSD.Types,
  SSD.Utils,
  SSD.NandDb,
  SSD.Smart,
  SSD.Benchmark,
  SSD.Service,
  SSD.Report,
  SSD.Crypto.Aes, SSD.FlashId.Sata;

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
  TestBenchmarkFile;
  TestReport;
  TestSandforceUnlock;
  WriteLn;
  WriteLn(Format('Result: %d passed, %d failed', [Passed, Failed]));
  if Failed > 0 then
    Halt(1);
end.
