unit SSD.NandDb;

{ Open, data-driven NAND Flash ID decoder.
  Decode rules and tables are ported from ssd-flash-id (MIT license),
  which is based on VLO's research: https://github.com/pseudolabel/ssd-flash-id
  Tables live in data/nand_db.json and can be extended without recompiling. }

interface

uses
  System.SysUtils, System.Classes, System.JSON, System.Generics.Collections, SSD.Types;

type
  TDecodedFlash = record
    Known: Boolean;
    Manufacturer: string;
    Tech: string;
    CellType: string;
    PageSize: string;
    Description: string;
  end;

  TNandPattern = record
    Desc: string;
    Offset: Integer;
    Bytes: TBytes;
  end;

  TNandPatternGroup = record
    Name: string;
    ManufacturerIds: TArray<Integer>;
    Patterns: TArray<TNandPattern>;
  end;

  TNandDatabase = class
  private
    FLoaded: Boolean;
    FError: string;
    FVersion: string;
    FManufacturers: TDictionary<Integer, string>;
    FGroups: TArray<TNandPatternGroup>;
    FToshiba: TDictionary<Integer, string>;
    FHynix: TDictionary<Integer, string>;
    FSamsungRtl: TDictionary<Integer, string>;
    FSamsungSmi: TDictionary<Integer, string>;
    procedure Clear;
    function LoadIntDict(const Obj: TJSONObject): TDictionary<Integer, string>;
    function Lookup(Dict: TDictionary<Integer, string>; Key: Integer; out Value: string): Boolean;
    function GroupIndex(const Name: string): Integer;
    function MatchPattern(GroupIdx: Integer; const Fid: TBytes; out Desc: string): Boolean;
    function IdentifyMicronIntel(const Fid: TBytes): string;
    function IdentifyYmtc(const Fid: TBytes): string;
    function IdentifyToshiba(const Fid: TBytes): string;
    function IdentifyHynix(const Fid: TBytes): string;
    function IdentifySamsung(const Fid: TBytes): string;
    function CellType(const Fid: TBytes): string;
    function PageSize(const Fid: TBytes): string;
  public
    constructor Create;
    destructor Destroy; override;
    function Load(const FileName: string): Boolean;
    function LoadDefault: Boolean;
    function Decode(const Fid: TBytes): TDecodedFlash;
    property Loaded: Boolean read FLoaded;
    property Version: string read FVersion;
    property ErrorMessage: string read FError;
  end;

function MakeFlashBank(ABankNum: Integer; const AFlashId: TBytes): TFlashBank;

implementation

uses
  System.IOUtils, SSD.Utils, SSD.I18n;

function MakeFlashBank(ABankNum: Integer; const AFlashId: TBytes): TFlashBank;
var
  Fid: TBytes;
  I: Integer;
begin
  SetLength(Fid, 8);
  for I := 0 to 7 do
    if I < Length(AFlashId) then
      Fid[I] := AFlashId[I]
    else
      Fid[I] := 0;
  Result.BankNum := ABankNum;
  Result.FlashId := Fid;
  Result.Hex := HexBytes(Fid, 8, True);
  Result.Description := 'Unknown';
  Result.Manufacturer := '';
  Result.Tech := '';
  Result.CellType := '';
  Result.PageSize := '';
  Result.Known := False;
end;

constructor TNandDatabase.Create;
begin
  inherited Create;
  FManufacturers := TDictionary<Integer, string>.Create;
  FToshiba := TDictionary<Integer, string>.Create;
  FHynix := TDictionary<Integer, string>.Create;
  FSamsungRtl := TDictionary<Integer, string>.Create;
  FSamsungSmi := TDictionary<Integer, string>.Create;
end;

destructor TNandDatabase.Destroy;
begin
  Clear;
  FreeAndNil(FManufacturers);
  FreeAndNil(FToshiba);
  FreeAndNil(FHynix);
  FreeAndNil(FSamsungRtl);
  FreeAndNil(FSamsungSmi);
  inherited;
end;

procedure TNandDatabase.Clear;
begin
  FManufacturers.Clear;
  FToshiba.Clear;
  FHynix.Clear;
  FSamsungRtl.Clear;
  FSamsungSmi.Clear;
  SetLength(FGroups, 0);
  FLoaded := False;
end;

function TNandDatabase.LoadIntDict(const Obj: TJSONObject): TDictionary<Integer, string>;
var
  Pair: TJSONPair;
  Key: Integer;
begin
  Result := TDictionary<Integer, string>.Create;
  if Obj = nil then
    Exit;
  for Pair in Obj do
  begin
    if TryStrToInt(Pair.JsonString.Value, Key) then
      Result.AddOrSetValue(Key, Pair.JsonValue.Value);
  end;
end;

function TNandDatabase.Load(const FileName: string): Boolean;
var
  Text: string;
  RootVal: TJSONValue;
  Root, ManObj, TosObj, HynObj, SRtlObj, SSmiObj: TJSONObject;
  GroupsArr: TJSONArray;
  GVal, PVal: TJSONValue;
  GObj, PObj: TJSONObject;
  PatsArr: TJSONArray;
  IdsArr: TJSONArray;
  I, J: Integer;
  G: TNandPatternGroup;
  Pat: TNandPattern;
  HexStr: string;
  B: Integer;
  Tmp: TDictionary<Integer, string>;
  Pair2: TPair<Integer, string>;
begin
  Result := False;
  FError := '';
  Clear;
  try
    if not TFile.Exists(FileName) then
      raise Exception.Create(Localize('Файл базы NAND не найден: ', 'NAND database file not found: ') + FileName);
    Text := LoadTextUtf8(FileName);
    RootVal := TJSONObject.ParseJSONValue(Text);
    if RootVal = nil then
      raise Exception.Create(Localize('Некорректный JSON в базе NAND', 'Invalid JSON in the NAND database'));
    try
      Root := RootVal as TJSONObject;
      FVersion := Root.GetValue('version').Value;

      ManObj := Root.GetValue('manufacturers') as TJSONObject;
      Tmp := LoadIntDict(ManObj);
      try
        for Pair2 in Tmp do
          FManufacturers.AddOrSetValue(Pair2.Key, Pair2.Value);
      finally
        Tmp.Free;
      end;

      GroupsArr := Root.GetValue('pattern_groups') as TJSONArray;
      SetLength(FGroups, GroupsArr.Count);
      for I := 0 to GroupsArr.Count - 1 do
      begin
        GVal := GroupsArr[I];
        GObj := GVal as TJSONObject;
        G.Name := GObj.GetValue('name').Value;

        IdsArr := GObj.GetValue('manufacturer_ids') as TJSONArray;
        SetLength(G.ManufacturerIds, IdsArr.Count);
        for J := 0 to IdsArr.Count - 1 do
          G.ManufacturerIds[J] := StrToInt(IdsArr[J].Value);

        PatsArr := GObj.GetValue('patterns') as TJSONArray;
        SetLength(G.Patterns, PatsArr.Count);
        for J := 0 to PatsArr.Count - 1 do
        begin
          PVal := PatsArr[J];
          PObj := PVal as TJSONObject;
          Pat.Desc := PObj.GetValue('desc').Value;
          Pat.Offset := StrToInt(PObj.GetValue('offset').Value);
          HexStr := PObj.GetValue('bytes').Value;
          SetLength(Pat.Bytes, Length(HexStr) div 2);
          for B := 0 to Length(Pat.Bytes) - 1 do
            Pat.Bytes[B] := StrToInt('$' + Copy(HexStr, B * 2 + 1, 2));
          G.Patterns[J] := Pat;
        end;
        FGroups[I] := G;
      end;

      TosObj := Root.GetValue('toshiba_sandisk_tech') as TJSONObject;
      HynObj := Root.GetValue('hynix_tech') as TJSONObject;
      SRtlObj := Root.GetValue('samsung_tech_rtl') as TJSONObject;
      SSmiObj := Root.GetValue('samsung_tech_smi_extra') as TJSONObject;

      Tmp := LoadIntDict(TosObj);
      try
        for Pair2 in Tmp do
          FToshiba.AddOrSetValue(Pair2.Key, Pair2.Value);
      finally
        Tmp.Free;
      end;
      Tmp := LoadIntDict(HynObj);
      try
        for Pair2 in Tmp do
          FHynix.AddOrSetValue(Pair2.Key, Pair2.Value);
      finally
        Tmp.Free;
      end;
      Tmp := LoadIntDict(SRtlObj);
      try
        for Pair2 in Tmp do
          FSamsungRtl.AddOrSetValue(Pair2.Key, Pair2.Value);
      finally
        Tmp.Free;
      end;
      Tmp := LoadIntDict(SSmiObj);
      try
        for Pair2 in Tmp do
          FSamsungSmi.AddOrSetValue(Pair2.Key, Pair2.Value);
      finally
        Tmp.Free;
      end;

      FLoaded := True;
      Result := True;
    finally
      RootVal.Free;
    end;
  except
    on E: Exception do
    begin
      FError := E.Message;
      FLoaded := False;
      Result := False;
    end;
  end;
end;

function TNandDatabase.LoadDefault: Boolean;
var
  FileName: string;
begin
  FileName := FindDataFile('nand_db.json');
  if FileName = '' then
  begin
    FError := Localize('Файл data\nand_db.json не найден рядом с программой',
      'File data\nand_db.json was not found next to the application');
    FLoaded := False;
    Exit(False);
  end;
  Result := Load(FileName);
end;

function TNandDatabase.Lookup(Dict: TDictionary<Integer, string>; Key: Integer; out Value: string): Boolean;
begin
  Result := Dict.TryGetValue(Key, Value);
end;

function TNandDatabase.GroupIndex(const Name: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(FGroups) do
    if SameText(FGroups[I].Name, Name) then
      Exit(I);
  Result := -1;
end;

function TNandDatabase.MatchPattern(GroupIdx: Integer; const Fid: TBytes; out Desc: string): Boolean;
var
  P: TNandPattern;
  I, J, Off: Integer;
  Match: Boolean;
begin
  Result := False;
  Desc := '';
  if (GroupIdx < 0) or (GroupIdx > High(FGroups)) then
    Exit;
  for I := 0 to High(FGroups[GroupIdx].Patterns) do
  begin
    P := FGroups[GroupIdx].Patterns[I];
    Off := P.Offset;
    if Off + Length(P.Bytes) > Length(Fid) then
      Continue;
    Match := True;
    for J := 0 to High(P.Bytes) do
      if Fid[Off + J] <> P.Bytes[J] then
      begin
        Match := False;
        Break;
      end;
    if Match then
    begin
      Desc := P.Desc;
      Exit(True);
    end;
  end;
end;

function TNandDatabase.IdentifyMicronIntel(const Fid: TBytes): string;
var
  Desc: string;
begin
  if MatchPattern(GroupIndex('micron_intel_spectek'), Fid, Desc) then
    Result := Desc
  else
    Result := '';
end;

function TNandDatabase.IdentifyYmtc(const Fid: TBytes): string;
var
  Desc, GenStr: string;
  HasDesc, HasGen: Boolean;
  GenBits: Integer;
begin
  HasDesc := MatchPattern(GroupIndex('ymtc'), Fid, Desc);
  if Length(Fid) > 4 then
    GenBits := (Fid[4] shr 4) and 7
  else
    GenBits := 0;
  GenStr := '';
  case GenBits of
    1: GenStr := '3dv2-64L';
    2: GenStr := '3dv3-128L';
    3: GenStr := '3dv4';
    4: GenStr := '3dv5';
  end;
  HasGen := GenStr <> '';
  if HasDesc and HasGen then
    Result := GenStr + Desc
  else if HasDesc then
    Result := Desc
  else if HasGen then
    Result := GenStr
  else
    Result := '';
end;

function TNandDatabase.IdentifyToshiba(const Fid: TBytes): string;
begin
  if Length(Fid) < 6 then
    Exit('');
  if not Lookup(FToshiba, Fid[5] and $27, Result) then
    Result := '';
end;

function TNandDatabase.IdentifyHynix(const Fid: TBytes): string;
begin
  if Length(Fid) < 6 then
    Exit('');
  if not Lookup(FHynix, Fid[5], Result) then
    Result := '';
end;

function TNandDatabase.IdentifySamsung(const Fid: TBytes): string;
begin
  if Length(Fid) < 6 then
    Exit('');
  if Lookup(FSamsungSmi, Fid[5], Result) then
    Exit;
  if not Lookup(FSamsungRtl, Fid[5] and $7F, Result) then
    Result := '';
end;

function TNandDatabase.CellType(const Fid: TBytes): string;
var
  CellBits: Integer;

  function GeneralCell: string;
  begin
    case CellBits of
      0: Result := 'SLC';
      1: Result := 'MLC';
      2: Result := 'TLC';
      3: Result := 'QLC';
    else
      Result := '';
    end;
  end;

begin
  Result := '';
  if Length(Fid) < 3 then
    Exit;
  CellBits := (Fid[2] shr 2) and 3;
  if (Fid[0] in [$2C, $89, $B5]) and (Fid[1] in [$05, $09]) then
  begin
    case CellBits of
      1: Result := 'TLC';
      2: Result := 'QLC';
      3: Result := 'PLC';
    end;
    Exit;
  end;
  if (Fid[0] = $9B) and (Length(Fid) >= 5) and (Fid[1] = $D5) and (Fid[2] = $58) and
    (Fid[3] = $8D) and (Fid[4] = $20) then
  begin
    Result := 'QLC';
    Exit;
  end;
  Result := GeneralCell;
end;

function TNandDatabase.PageSize(const Fid: TBytes): string;
begin
  Result := '';
  if Length(Fid) < 4 then
    Exit;
  case Fid[0] of
    $98, $45, $EC, $AD:
      case Fid[3] and 3 of
        0: Result := '2k';
        1: Result := '4k';
        2: Result := '8k';
        3: Result := '16k';
      end;
    $9B:
      case Fid[3] and 1 of
        0: Result := '8k';
        1: Result := '16k';
      end;
  end;
end;

function TNandDatabase.Decode(const Fid: TBytes): TDecodedFlash;
var
  MfrId: Integer;
  MfrName, Tech, MfrStr: string;
begin
  Result.Known := False;
  Result.Manufacturer := '';
  Result.Tech := '';
  Result.CellType := '';
  Result.PageSize := '';
  Result.Description := 'Unknown';
  if Length(Fid) < 6 then
    Exit;

  MfrId := Fid[0];
  if not FManufacturers.TryGetValue(MfrId, MfrName) then
    MfrName := 'Unknown';

  Tech := '';
  case MfrId of
    $2C, $89, $B5: Tech := IdentifyMicronIntel(Fid);
    $9B: Tech := IdentifyYmtc(Fid);
    $98, $45: Tech := IdentifyToshiba(Fid);
    $AD: Tech := IdentifyHynix(Fid);
    $EC: Tech := IdentifySamsung(Fid);
  end;

  Result.Manufacturer := MfrName;
  Result.Tech := Tech;
  Result.CellType := CellType(Fid);
  Result.PageSize := PageSize(Fid);

  MfrStr := MfrName;
  if Tech <> '' then
    MfrStr := MfrStr + ' ' + Tech;
  if Result.CellType <> '' then
    MfrStr := MfrStr + ' ' + Result.CellType;
  if Result.PageSize <> '' then
    MfrStr := MfrStr + ' ' + Result.PageSize;
  Result.Description := MfrStr;
  Result.Known := (MfrName <> 'Unknown') or (Tech <> '');
end;

end.
