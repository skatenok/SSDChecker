unit SSD.Utils;

interface

uses
  System.SysUtils, System.Classes, System.IOUtils, System.Types;

function FormatBytes(ABytes: Int64): string;
function FormatBytesShort(ABytes: Int64): string;
function HexBytes(const AData: TBytes; ACount: Integer = -1; APrefix: Boolean = True): string;
function Le16(const AData: TBytes; AOffset: Integer): Word;
function Le32(const AData: TBytes; AOffset: Integer): Cardinal;
function Le64(const AData: TBytes; AOffset: Integer): UInt64;
function AsciiTrim(const AData: TBytes; AOffset, ALength: Integer): string;
function AtaString(const AData: TBytes; AOffset, ALength: Integer): string;
function JsonEscape(const S: string): string;
function HtmlEscape(const S: string): string;
function LoadTextUtf8(const AFileName: string): string;
procedure SaveTextUtf8(const AFileName, AText: string);
function FindDataFile(const AName: string): string;
function BytesToUInt64Le(const AData: TBytes; AOffset: Integer): UInt64;
function UtcNowIso: string;
procedure SetDiagDriveContext(const AContext: string);
{ Возвращает каталог диагностики текущего диска: diag\ГГГГ-ММ-ДД\<диск>.
  Старые каталоги за прошлые дни не удаляются. }
function DiagDirectory: string;
procedure SaveDiagDump(const AName: string; const AData: TBytes);
procedure SaveDiagText(const AName, AText: string);

implementation

uses
  SSD.I18n;

function FormatBytes(ABytes: Int64): string;
var
  V: Double;
  I: Integer;
  Units: array[0..4] of string;
begin
  Units[0] := Localize('Б', 'B');
  Units[1] := Localize('КБ', 'KB');
  Units[2] := Localize('МБ', 'MB');
  Units[3] := Localize('ГБ', 'GB');
  Units[4] := Localize('ТБ', 'TB');
  V := ABytes;
  I := 0;
  while (Abs(V) >= 1000) and (I < High(Units)) do
  begin
    V := V / 1000;
    Inc(I);
  end;
  if I = 0 then
    Result := Format('%.0f %s', [V, Units[I]])
  else
    Result := Format('%.1f %s', [V, Units[I]]);
end;

function FormatBytesShort(ABytes: Int64): string;
begin
  Result := FormatBytes(ABytes);
end;

function HexBytes(const AData: TBytes; ACount: Integer; APrefix: Boolean): string;
var
  I: Integer;
  P: string;
begin
  if (ACount < 0) or (ACount > Length(AData)) then
    ACount := Length(AData);
  if APrefix then
    P := '0x'
  else
    P := '';
  Result := '';
  for I := 0 to ACount - 1 do
  begin
    if I > 0 then
      Result := Result + ',';
    Result := Result + P + IntToHex(AData[I], 2);
  end;
end;

function Le16(const AData: TBytes; AOffset: Integer): Word;
begin
  Result := Word(AData[AOffset]) or (Word(AData[AOffset + 1]) shl 8);
end;

function Le32(const AData: TBytes; AOffset: Integer): Cardinal;
begin
  Result := Cardinal(AData[AOffset]) or (Cardinal(AData[AOffset + 1]) shl 8) or
    (Cardinal(AData[AOffset + 2]) shl 16) or (Cardinal(AData[AOffset + 3]) shl 24);
end;

function Le64(const AData: TBytes; AOffset: Integer): UInt64;
begin
  Result := UInt64(Le32(AData, AOffset)) or (UInt64(Le32(AData, AOffset + 4)) shl 32);
end;

function BytesToUInt64Le(const AData: TBytes; AOffset: Integer): UInt64;
begin
  Result := Le64(AData, AOffset);
end;

function AsciiTrim(const AData: TBytes; AOffset, ALength: Integer): string;
var
  I: Integer;
  Ch: Char;
begin
  Result := '';
  for I := AOffset to AOffset + ALength - 1 do
  begin
    if (I < 0) or (I >= Length(AData)) then
      Break;
    if (AData[I] >= 32) and (AData[I] < 127) then
      Ch := Char(AData[I])
    else
      Ch := ' ';
    Result := Result + Ch;
  end;
  Result := Result.Trim;
end;

function AtaString(const AData: TBytes; AOffset, ALength: Integer): string;
var
  I: Integer;
  Hi, Lo: Byte;
begin
  Result := '';
  I := 0;
  while I + 1 < ALength do
  begin
    if AOffset + I + 1 >= Length(AData) then
      Break;
    Hi := AData[AOffset + I + 1];
    Lo := AData[AOffset + I];
    if (Hi >= 32) and (Hi < 127) then
      Result := Result + Char(Hi)
    else
      Result := Result + ' ';
    if (Lo >= 32) and (Lo < 127) then
      Result := Result + Char(Lo)
    else
      Result := Result + ' ';
    Inc(I, 2);
  end;
  Result := Result.Trim;
end;

function JsonEscape(const S: string): string;
var
  I: Integer;
  C: Char;
begin
  Result := '';
  for I := 1 to Length(S) do
  begin
    C := S[I];
    case C of
      '"': Result := Result + '\"';
      '\': Result := Result + '\\';
      #8: Result := Result + '\b';
      #9: Result := Result + '\t';
      #10: Result := Result + '\n';
      #12: Result := Result + '\f';
      #13: Result := Result + '\r';
    else
      if Ord(C) < 32 then
        Result := Result + '\u' + IntToHex(Ord(C), 4)
      else
        Result := Result + C;
    end;
  end;
end;

function HtmlEscape(const S: string): string;
begin
  Result := S;
  Result := StringReplace(Result, '&', '&amp;', [rfReplaceAll]);
  Result := StringReplace(Result, '<', '&lt;', [rfReplaceAll]);
  Result := StringReplace(Result, '>', '&gt;', [rfReplaceAll]);
  Result := StringReplace(Result, '"', '&quot;', [rfReplaceAll]);
end;

function LoadTextUtf8(const AFileName: string): string;
var
  SL: TStrings;
begin
  SL := TStringList.Create;
  try
    SL.LoadFromFile(AFileName, TEncoding.UTF8);
    Result := SL.Text;
  finally
    SL.Free;
  end;
end;

procedure SaveTextUtf8(const AFileName, AText: string);
var
  Dir: string;
begin
  Dir := ExtractFileDir(AFileName);
  if (Dir <> '') and not TDirectory.Exists(Dir) then
    TDirectory.CreateDirectory(Dir);
  // UTF-8 without BOM: valid for HTML, JSON and Markdown consumers
  TFile.WriteAllBytes(AFileName, TEncoding.UTF8.GetBytes(AText));
end;

function FindDataFile(const AName: string): string;
var
  ExeDir: string;
  Candidates: array[0..4] of string;
  I: Integer;
begin
  ExeDir := ExtractFilePath(ParamStr(0));
  Candidates[0] := IncludeTrailingPathDelimiter(ExeDir) + 'data\' + AName;
  Candidates[1] := IncludeTrailingPathDelimiter(ExeDir) + AName;
  Candidates[2] := IncludeTrailingPathDelimiter(GetCurrentDir) + 'data\' + AName;
  Candidates[3] := IncludeTrailingPathDelimiter(GetCurrentDir) + AName;
  Candidates[4] := IncludeTrailingPathDelimiter(ExtractFileDir(ExeDir)) + 'data\' + AName;
  for I := Low(Candidates) to High(Candidates) do
    if TFile.Exists(Candidates[I]) then
      Exit(Candidates[I]);
  Result := '';
end;

var
  GDiagDriveContext: string = '';

procedure SetDiagDriveContext(const AContext: string);
begin
  GDiagDriveContext := AContext;
end;

function SanitizeDiagComponent(const S: string): string;
var
  I: Integer;
  C: Char;
begin
  Result := '';
  for I := 1 to Length(S) do
  begin
    C := S[I];
    if C in ['\', '/', ':', '*', '?', '"', '<', '>', '|'] then
      Continue;
    if C = ' ' then
      Result := Result + '_'
    else if Ord(C) >= 32 then
      Result := Result + C;
  end;
  Result := Trim(Result);
  while (Length(Result) > 0) and (Result[Length(Result)] = '.') do
    Delete(Result, Length(Result), 1);
  if Length(Result) > 100 then
    Result := Copy(Result, 1, 100);
  if Result = '' then
    Result := 'disk';
end;

function DiagDirectory: string;
var
  Scope: string;
begin
  Scope := GDiagDriveContext;
  if Scope = '' then
    Scope := 'unknown';
  Result := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) + 'diag\' +
    FormatDateTime('yyyy-mm-dd', Now) + '\' + SanitizeDiagComponent(Scope);
end;

procedure SaveDiagDump(const AName: string; const AData: TBytes);
var
  DiagDir, FileName: string;
begin
  try
    DiagDir := DiagDirectory;
    if not TDirectory.Exists(DiagDir) then
      TDirectory.CreateDirectory(DiagDir);
    FileName := IncludeTrailingPathDelimiter(DiagDir) + AName;
    TFile.WriteAllBytes(FileName, AData);
  except
    // Diagnostics must never break the main flow
  end;
end;

procedure SaveDiagText(const AName, AText: string);
var
  DiagDir, FileName: string;
begin
  try
    DiagDir := DiagDirectory;
    if not TDirectory.Exists(DiagDir) then
      TDirectory.CreateDirectory(DiagDir);
    FileName := IncludeTrailingPathDelimiter(DiagDir) + AName;
    TFile.WriteAllText(FileName, AText, TEncoding.UTF8);
  except
    // Diagnostics must never break the main flow
  end;
end;

function UtcNowIso: string;
var
  Y, M, D: Word;
  H, Mi, S, Ms: Word;
begin
  DecodeDate(Now, Y, M, D);
  DecodeTime(Now, H, Mi, S, Ms);
  Result := Format('%.4d-%.2d-%.2d %.2d:%.2d:%.2d', [Y, M, D, H, Mi, S]);
end;

end.
