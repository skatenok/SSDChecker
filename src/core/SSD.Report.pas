unit SSD.Report;

{ Unified report exporter: JSON, HTML and Markdown. }

interface

uses
  System.SysUtils, SSD.Types, SSD.Service;

function BuildReportJson(S: TDriveSnapshot): string;
function BuildReportHtml(S: TDriveSnapshot): string;
function BuildReportMarkdown(S: TDriveSnapshot): string;
function SaveReport(S: TDriveSnapshot; const AFileName: string): Boolean;
function ReportFilterString: string;

implementation

uses
  System.Classes, System.StrUtils, SSD.Utils, SSD.Smart, SSD.Platform, SSD.I18n;

function ReportFilterString: string;
begin
  Result := Localize(
    'HTML отчёт (*.html)|*.html|JSON (*.json)|*.json|Markdown (*.md)|*.md',
    'HTML report (*.html)|*.html|JSON (*.json)|*.json|Markdown (*.md)|*.md');
end;

function JsonBool(AValue: Boolean): string;
begin
  if AValue then
    Result := 'true'
  else
    Result := 'false';
end;

function HealthLevelKey(ALevel: THealthLevel): string;
begin
  case ALevel of
    hlGood: Result := 'good';
    hlWarning: Result := 'warning';
    hlBad: Result := 'bad';
  else
    Result := 'unknown';
  end;
end;

function BuildReportJson(S: TDriveSnapshot): string;
var
  L: TStringList;
  Kv: TKeyValueArray;
  I: Integer;
  First: Boolean;

  procedure AddLine(const AText: string);
  begin
    L.Add(AText);
  end;

begin
  L := TStringList.Create;
  try
    AddLine('{');
    AddLine('  "tool": "SSD Checker",');
    AddLine('  "report_version": 1,');
    AddLine('  "generated_at": "' + JsonEscape(IfThen(S.CollectedAt <> '', S.CollectedAt, UtcNowIso)) + '",');
    AddLine('  "drive": {');
    AddLine('    "index": ' + IntToStr(S.Info.Index) + ',');
    AddLine('    "path": "' + JsonEscape(S.Info.DevicePath) + '",');
    AddLine('    "model": "' + JsonEscape(S.Info.Model) + '",');
    AddLine('    "firmware": "' + JsonEscape(S.Info.Firmware) + '",');
    AddLine('    "serial": "' + JsonEscape(S.Info.Serial) + '",');
    AddLine('    "bus": "' + JsonEscape(S.Info.BusName) + '",');
    AddLine('    "media_type": "' + JsonEscape(S.Info.MediaType) + '",');
    AddLine('    "size_bytes": ' + IntToStr(S.Info.SizeBytes) + ',');
    AddLine('    "sector_size": ' + IntToStr(S.Info.SectorSize) + ',');
    AddLine('    "is_ssd": ' + JsonBool(S.Info.IsSsd) + ',');
    AddLine('    "is_nvme": ' + JsonBool(S.Info.IsNvme));
    AddLine('  },');

    AddLine('  "overview": {');
    Kv := BuildOverviewKV(S);
    for I := 0 to High(Kv) do
      AddLine('    "' + JsonEscape(Kv[I].Key) + '": "' + JsonEscape(Kv[I].Value) + '"' +
        IfThen(I < High(Kv), ',', ''));
    AddLine('  },');

    AddLine('  "health": {');
    AddLine('    "level": "' + HealthLevelKey(S.OverallHealth) + '",');
    AddLine('    "level_text": "' + JsonEscape(S.OverallHealthText) + '",');
    AddLine('    "summary": "' + JsonEscape(S.OverallHealthDetails) + '",');
    if S.NvmeHealth.Available then
    begin
      AddLine('    "nvme": {');
      AddLine('      "critical_warning": ' + IntToStr(S.NvmeHealth.CriticalWarning) + ',');
      AddLine('      "temperature_c": ' + IntToStr(S.NvmeHealth.TemperatureC) + ',');
      AddLine('      "available_spare": ' + IntToStr(S.NvmeHealth.AvailableSpare) + ',');
      AddLine('      "spare_threshold": ' + IntToStr(S.NvmeHealth.SpareThreshold) + ',');
      AddLine('      "percentage_used": ' + IntToStr(S.NvmeHealth.PercentageUsed) + ',');
      AddLine('      "data_units_read": ' + IntToStr(S.NvmeHealth.DataUnitsRead) + ',');
      AddLine('      "data_units_written": ' + IntToStr(S.NvmeHealth.DataUnitsWritten) + ',');
      AddLine('      "host_read_commands": ' + IntToStr(S.NvmeHealth.HostReadCommands) + ',');
      AddLine('      "host_write_commands": ' + IntToStr(S.NvmeHealth.HostWriteCommands) + ',');
      AddLine('      "controller_busy_time": ' + IntToStr(S.NvmeHealth.ControllerBusyTime) + ',');
      AddLine('      "power_cycles": ' + IntToStr(S.NvmeHealth.PowerCycles) + ',');
      AddLine('      "power_on_hours": ' + IntToStr(S.NvmeHealth.PowerOnHours) + ',');
      AddLine('      "unsafe_shutdowns": ' + IntToStr(S.NvmeHealth.UnsafeShutdowns) + ',');
      AddLine('      "media_errors": ' + IntToStr(S.NvmeHealth.MediaErrors) + ',');
      AddLine('      "error_log_entries": ' + IntToStr(S.NvmeHealth.ErrorLogEntries));
      AddLine('    },');
    end
    else
      AddLine('    "nvme": null,');
    if S.Smart.Available then
    begin
      AddLine('    "ata_attributes": [');
      for I := 0 to High(S.Smart.Attributes) do
      begin
        AddLine('      {"id": ' + IntToStr(S.Smart.Attributes[I].Id) +
          ', "name": "' + JsonEscape(S.Smart.Attributes[I].Name) +
          '", "value": ' + IntToStr(S.Smart.Attributes[I].Value) +
          ', "worst": ' + IntToStr(S.Smart.Attributes[I].Worst) +
          ', "threshold": ' + IntToStr(S.Smart.Attributes[I].Threshold) +
          ', "raw": ' + IntToStr(S.Smart.Attributes[I].Raw) +
          ', "raw_text": "' + JsonEscape(S.Smart.Attributes[I].RawDisplay) +
          '", "status": "' + JsonEscape(S.Smart.Attributes[I].StatusText) + '"}' +
          IfThen(I < High(S.Smart.Attributes), ',', ''));
      end;
      AddLine('    ]');
    end
    else
      AddLine('    "ata_attributes": []');
    AddLine('  },');

    AddLine('  "trim": {');
    AddLine('    "available": ' + JsonBool(S.Trim.Available) + ',');
    AddLine('    "supported": ' + JsonBool(S.Trim.Supported) + ',');
    AddLine('    "enabled": ' + JsonBool(S.Trim.TrimEnabled) + ',');
    AddLine('    "deterministic": ' + JsonBool(S.Trim.DeterministicTrim) + ',');
    AddLine('    "note": "' + JsonEscape(S.Trim.Note) + '"');
    AddLine('  },');

    AddLine('  "hmb": {');
    AddLine('    "available": ' + JsonBool(S.Hmb.Available) + ',');
    AddLine('    "supported": ' + JsonBool(S.Hmb.Supported) + ',');
    AddLine('    "enabled": ' + JsonBool(S.Hmb.Enabled) + ',');
    AddLine('    "preferred_kb": ' + IntToStr(S.Hmb.PreferredKB) + ',');
    AddLine('    "minimum_kb": ' + IntToStr(S.Hmb.MinimumKB) + ',');
    AddLine('    "note": "' + JsonEscape(S.Hmb.Note) + '"');
    AddLine('  },');

    AddLine('  "flash_id": {');
    AddLine('    "attempted": ' + JsonBool(S.Flash.Attempted) + ',');
    AddLine('    "supported": ' + JsonBool(S.Flash.Supported) + ',');
    AddLine('    "controller": "' + JsonEscape(S.Flash.ControllerName) + '",');
    AddLine('    "controller_family": "' + JsonEscape(S.Flash.ControllerFamily) + '",');
    AddLine('    "message": "' + JsonEscape(S.Flash.Message) + '",');
    AddLine('    "banks": [');
    for I := 0 to High(S.Flash.Banks) do
    begin
      AddLine('      {"bank": ' + IntToStr(S.Flash.Banks[I].BankNum) +
        ', "flash_id": "' + JsonEscape(S.Flash.Banks[I].Hex) +
        '", "manufacturer": "' + JsonEscape(S.Flash.Banks[I].Manufacturer) +
        '", "tech": "' + JsonEscape(S.Flash.Banks[I].Tech) +
        '", "cell_type": "' + JsonEscape(S.Flash.Banks[I].CellType) +
        '", "page_size": "' + JsonEscape(S.Flash.Banks[I].PageSize) +
        '", "description": "' + JsonEscape(S.Flash.Banks[I].Description) + '"}' +
        IfThen(I < High(S.Flash.Banks), ',', ''));
    end;
    AddLine('    ]');
    AddLine('  },');
    AddLine('  "summary_text": "' + JsonEscape(BuildSummaryText(S)) + '"');
    AddLine('}');
    Result := L.Text;
  finally
    L.Free;
  end;
end;

function HtmlKvRows(const AKv: TKeyValueArray): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(AKv) do
    Result := Result + '<tr><td class="k">' + HtmlEscape(AKv[I].Key) + '</td><td>' +
      HtmlEscape(AKv[I].Value) + '</td></tr>' + sLineBreak;
end;

function HealthColor(ALevel: THealthLevel): string;
begin
  case ALevel of
    hlGood: Result := '#22c55e';
    hlWarning: Result := '#f59e0b';
    hlBad: Result := '#ef4444';
  else
    Result := '#64748b';
  end;
end;

function BuildReportHtml(S: TDriveSnapshot): string;
var
  L: TStringList;
  Kv: TKeyValueArray;
  I: Integer;
  LevelColor: string;

  procedure Add(const AText: string);
  begin
    L.Add(AText);
  end;

begin
  L := TStringList.Create;
  try
    LevelColor := HealthColor(S.OverallHealth);
    Add('<!DOCTYPE html>');
    Add('<html lang="ru"><head><meta charset="utf-8">');
    Add('<meta name="viewport" content="width=device-width, initial-scale=1">');
    Add('<title>SSD Checker — ' + HtmlEscape(S.Info.Model) + '</title>');
    Add('<style>');
    Add('*{box-sizing:border-box}body{margin:0;background:#0f1419;color:#e6edf3;font:14px/1.5 "Segoe UI",Roboto,Arial,sans-serif}');
    Add('.wrap{max-width:1100px;margin:0 auto;padding:28px 22px 48px}');
    Add('.top{display:flex;gap:18px;align-items:flex-start;justify-content:space-between;flex-wrap:wrap;margin-bottom:22px}');
    Add('h1{font-size:26px;margin:0 0 6px;font-weight:650;letter-spacing:.2px}h2{font-size:17px;margin:0 0 12px;color:#9ecbff;font-weight:600}');
    Add('.sub{color:#8b949e;font-size:13px}.meta{color:#8b949e;font-size:12px;margin-top:6px}');
    Add('.badge{display:inline-block;padding:8px 14px;border-radius:999px;font-weight:600;color:#0b0f14;background:' + LevelColor + '}');
    Add('.card{background:#161b22;border:1px solid #262e38;border-radius:12px;padding:18px 20px;margin-bottom:16px}');
    Add('table{width:100%;border-collapse:collapse}td{padding:7px 8px;border-bottom:1px solid #212832;vertical-align:top}tr:last-child td{border-bottom:0}');
    Add('td.k{color:#8b949e;width:36%;white-space:nowrap}');
    Add('.mono{font-family:Consolas,"Cascadia Mono",monospace;font-size:13px}pre{background:#0d1117;border:1px solid #212832;border-radius:8px;padding:14px;overflow:auto;font:13px/1.5 Consolas,monospace;color:#c9d1d9}');
    Add('.ok{color:#3fb950}.warn{color:#d29922}.bad{color:#f85149}.muted{color:#8b949e}');
    Add('.grid{display:grid;grid-template-columns:1fr 1fr;gap:16px}@media(max-width:800px){.grid{grid-template-columns:1fr}}');
    Add('</style></head><body><div class="wrap">');

    Add('<div class="top"><div><h1>' + HtmlEscape(S.Info.Model) + '</h1>');
    Add('<div class="sub">' + HtmlEscape(Trim(S.Info.BusName + ' · ' + S.Info.MediaType + ' · ' + FormatBytes(S.Info.SizeBytes))) +
      Localize(' · прошивка ', ' · firmware ') + HtmlEscape(S.Info.Firmware) + '</div>');
    Add('<div class="meta">' + Localize('Отчёт SSD Checker', 'SSD Checker report') + ' · ' +
      HtmlEscape(IfThen(S.CollectedAt <> '', S.CollectedAt, UtcNowIso)) + '</div></div>');
    Add('<div><span class="badge">' + HtmlEscape(S.OverallHealthText) + '</span></div></div>');

    Add('<div class="card"><h2>' + Localize('Обзор', 'Overview') + '</h2><table>');
    Kv := BuildOverviewKV(S);
    Add(HtmlKvRows(Kv));
    Add('</table></div>');

    if S.NvmeHealth.Available then
    begin
      Add('<div class="card"><h2>' + Localize('Здоровье NVMe', 'NVMe health') + '</h2><table>');
      Add(HtmlKvRows(BuildNvmeHealthKv(S.NvmeHealth, S.Hmb)));
      Add('</table></div>');
    end;

    if S.Smart.Available then
    begin
      Add('<div class="card"><h2>' + Localize('SMART-атрибуты (ATA)', 'SMART attributes (ATA)') + '</h2><table>');
      Add('<tr><td class="k"><b>ID</b></td><td><b>' + Localize('Атрибут', 'Attribute') +
        '</b></td><td><b>Value</b></td><td><b>Worst</b></td><td><b>Thr</b></td><td><b>Raw</b></td><td><b>' +
        Localize('Статус', 'Status') + '</b></td></tr>');
      for I := 0 to High(S.Smart.Attributes) do
      begin
        Add('<tr><td>' + IntToStr(S.Smart.Attributes[I].Id) + '</td><td>' +
          HtmlEscape(AtaAttrName(S.Smart.Attributes[I].Id)) +
          '</td><td>' + IntToStr(S.Smart.Attributes[I].Value) + '</td><td>' + IntToStr(S.Smart.Attributes[I].Worst) +
          '</td><td>' + IntToStr(S.Smart.Attributes[I].Threshold) + '</td><td class="mono">' +
          HtmlEscape(S.Smart.Attributes[I].RawDisplay) +
          '</td><td>' + HtmlEscape(SmartStatusText(S.Smart.Attributes[I].Status,
            S.Smart.Attributes[I].StatusText)) + '</td></tr>');
      end;
      Add('</table></div>');
    end;

    if not S.NvmeHealth.Available and not S.Smart.Available then
      Add('<div class="card"><h2>' + Localize('Здоровье', 'Health') + '</h2><p class="muted">' +
        Localize('SMART/Health недоступен: ', 'SMART/Health unavailable: ') +
        HtmlEscape(IfThen(S.NvmeHealth.ErrorMessage <> '', S.NvmeHealth.ErrorMessage, S.Smart.ErrorMessage)) + '</p></div>');

    Add('<div class="card"><h2>NAND Flash</h2>');
    if S.Flash.Attempted and S.Flash.Supported and (Length(S.Flash.Banks) > 0) then
    begin
      Add('<p class="muted">' + Localize('Контроллер: ', 'Controller: ') + '<b>' +
        HtmlEscape(S.Flash.ControllerName) + '</b></p>');
      Add('<table><tr><td class="k"><b>Bank</b></td><td><b>Flash ID</b></td><td><b>' +
        Localize('Расшифровка', 'Decode') + '</b></td></tr>');
      for I := 0 to High(S.Flash.Banks) do
        Add('<tr><td>Bank' + Format('%.2d', [S.Flash.Banks[I].BankNum]) + '</td><td class="mono">' +
          HtmlEscape(S.Flash.Banks[I].Hex) + '</td><td>' + HtmlEscape(S.Flash.Banks[I].Description) + '</td></tr>');
      Add('</table>');
    end
    else
      Add('<p class="muted">' + HtmlEscape(IfThen(S.Flash.Message <> '', S.Flash.Message,
        Localize('Flash ID не запрашивался', 'Flash ID was not requested'))) + '</p>');
    Add('</div>');

    Add('<div class="grid"><div class="card"><h2>TRIM</h2><table>' + HtmlKvRows(BuildTrimKv(S.Trim)) + '</table></div>');
    Add('<div class="card"><h2>' + Localize('Сводка', 'Summary') + '</h2><pre>' +
      HtmlEscape(BuildSummaryText(S)) + '</pre></div></div>');

    Add('</div></body></html>');
    Result := L.Text;
  finally
    L.Free;
  end;
end;

function MdKvTable(const AKv: TKeyValueArray): string;
var
  I: Integer;
begin
  Result := '| ' + Localize('Параметр', 'Parameter') + ' | ' + Localize('Значение', 'Value') +
    ' |' + sLineBreak + '|---|---|' + sLineBreak;
  for I := 0 to High(AKv) do
    Result := Result + '| ' + StringReplace(AKv[I].Key, '|', '\|', [rfReplaceAll]) + ' | ' +
      StringReplace(AKv[I].Value, '|', '\|', [rfReplaceAll]) + ' |' + sLineBreak;
end;

function BuildReportMarkdown(S: TDriveSnapshot): string;
var
  L: TStringList;
  I: Integer;
  Sl: string;

  procedure Add(const AText: string);
  begin
    L.Add(AText);
  end;

begin
  L := TStringList.Create;
  try
    Add('# SSD Checker — ' + S.Info.Model);
    Add('');
    Add(Localize('**Состояние:** ', '**Health:** ') + S.OverallHealthText + ' — ' + S.OverallHealthDetails);
    Add('');
    Add(Localize('Сформировано: ', 'Generated: ') + IfThen(S.CollectedAt <> '', S.CollectedAt, UtcNowIso));
    Add('');
    Add('## ' + Localize('Обзор', 'Overview'));
    Add('');
    Add(MdKvTable(BuildOverviewKV(S)));
    Add('## ' + Localize('Здоровье', 'Health'));
    Add('');
    if S.NvmeHealth.Available then
      Add(MdKvTable(BuildNvmeHealthKv(S.NvmeHealth, S.Hmb)))
    else if S.Smart.Available then
    begin
      Add('| ID | ' + Localize('Атрибут', 'Attribute') + ' | Value | Worst | Thr | Raw | ' +
        Localize('Статус', 'Status') + ' |');
      Add('|---|---|---|---|---|---|---|');
      for I := 0 to High(S.Smart.Attributes) do
        Add(Format('| %d | %s | %d | %d | %d | %s | %s |', [S.Smart.Attributes[I].Id,
          AtaAttrName(S.Smart.Attributes[I].Id), S.Smart.Attributes[I].Value, S.Smart.Attributes[I].Worst,
          S.Smart.Attributes[I].Threshold, S.Smart.Attributes[I].RawDisplay,
          SmartStatusText(S.Smart.Attributes[I].Status, S.Smart.Attributes[I].StatusText)]));
      Add('');
    end
    else
      Add(Localize('SMART/Health недоступен.', 'SMART/Health unavailable.'));
    Add('');
    Add('## NAND Flash');
    Add('');
    if S.Flash.Attempted and S.Flash.Supported and (Length(S.Flash.Banks) > 0) then
    begin
      Add(Localize('Контроллер: ', 'Controller: ') + '**' + S.Flash.ControllerName + '**');
      Add('');
      Add('| Bank | Flash ID | ' + Localize('Расшифровка', 'Decode') + ' |');
      Add('|---|---|---|');
      for I := 0 to High(S.Flash.Banks) do
        Add(Format('| Bank%.2d | `%s` | %s |', [S.Flash.Banks[I].BankNum, S.Flash.Banks[I].Hex, S.Flash.Banks[I].Description]));
    end
    else
      Add(IfThen(S.Flash.Message <> '', S.Flash.Message,
        Localize('Flash ID не запрашивался', 'Flash ID was not requested')));
    Add('');
    Add('## TRIM');
    Add('');
    Add(MdKvTable(BuildTrimKv(S.Trim)));
    Add('## ' + Localize('Сводка', 'Summary'));
    Add('');
    Add('```');
    Sl := BuildSummaryText(S);
    Add(Sl);
    Add('```');
    Add('');
    Result := L.Text;
  finally
    L.Free;
  end;
end;

function SaveReport(S: TDriveSnapshot; const AFileName: string): Boolean;
var
  Ext: string;
  Content: string;
begin
  Ext := LowerCase(ExtractFileExt(AFileName));
  if Ext = '.json' then
    Content := BuildReportJson(S)
  else if (Ext = '.md') or (Ext = '.markdown') then
    Content := BuildReportMarkdown(S)
  else
    Content := BuildReportHtml(S);
  SaveTextUtf8(AFileName, Content);
  Result := True;
end;

end.
