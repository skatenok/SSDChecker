unit SSD.FlashId.Common;

interface

uses
  System.SysUtils, SSD.Types, SSD.NandDb;

function IsBankEmpty(const AData: TBytes): Boolean;
function IsKnownMfrId(AId: Byte): Boolean;
function DecodeBank(const Fid: TBytes; ABankNum: Integer; ADb: TNandDatabase): TFlashBank;
function BankFromData(ABankNum: Integer; const AData: TBytes; AOffset: Integer = 0): TFlashBank;

implementation

uses
  SSD.Utils;

function IsBankEmpty(const AData: TBytes): Boolean;
var
  I: Integer;
  AllZero, AllFF: Boolean;
begin
  if Length(AData) = 0 then
    Exit(True);
  AllZero := True;
  AllFF := True;
  for I := 0 to High(AData) do
  begin
    if AData[I] <> 0 then
      AllZero := False;
    if AData[I] <> $FF then
      AllFF := False;
  end;
  Result := AllZero or AllFF;
end;

function IsKnownMfrId(AId: Byte): Boolean;
begin
  Result := AId in [$01, $04, $07, $20, $2C, $45, $4A, $51, $89, $92, $98, $9B, $AD, $B5,
    $C2, $C8, $EC, $EF];
end;

function BankFromData(ABankNum: Integer; const AData: TBytes; AOffset: Integer): TFlashBank;
var
  Fid: TBytes;
  I: Integer;
begin
  SetLength(Fid, 8);
  for I := 0 to 7 do
    if AOffset + I < Length(AData) then
      Fid[I] := AData[AOffset + I]
    else
      Fid[I] := 0;
  Result := MakeFlashBank(ABankNum, Fid);
end;

function DecodeBank(const Fid: TBytes; ABankNum: Integer; ADb: TNandDatabase): TFlashBank;
var
  Dec: TDecodedFlash;
begin
  Result := MakeFlashBank(ABankNum, Fid);
  if ADb = nil then
    Exit;
  Dec := ADb.Decode(Result.FlashId);
  Result.Manufacturer := Dec.Manufacturer;
  Result.Tech := Dec.Tech;
  Result.CellType := Dec.CellType;
  Result.PageSize := Dec.PageSize;
  Result.Description := Dec.Description;
  Result.Known := Dec.Known;
end;

end.
