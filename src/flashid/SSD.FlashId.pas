unit SSD.FlashId;

{ Flash ID orchestrator: chooses the reader for NVMe or SATA devices,
  decodes banks through the open NAND database. }

interface

uses
  System.SysUtils, SSD.Types, SSD.Platform, SSD.NandDb, SSD.FlashId.Nvme,
  SSD.FlashId.Sata;

type
  TFlashIdReader = class
  private
    FDb: TNandDatabase;
    function DecodeBanks(const ARawBanks: TArray<TBytes>; const AFamily, AController: string;
      ASupported: Boolean; const AMessage: string): TFlashIdResult;
    function ReadNvme(Dev: TStorageDevice; const AForce: string): TFlashIdResult;
    function ReadSata(Dev: TStorageDevice; const AForce: string;
      AAllowS17Unlock: Boolean): TFlashIdResult;
  public
    constructor Create(ADb: TNandDatabase);
    function Read(Dev: TStorageDevice; const AForceFamily: string = '';
      AAllowS17Unlock: Boolean = False): TFlashIdResult;
  end;

implementation

uses
  SSD.FlashId.Common, SSD.Utils, SSD.I18n;

constructor TFlashIdReader.Create(ADb: TNandDatabase);
begin
  inherited Create;
  FDb := ADb;
end;

function TFlashIdReader.DecodeBanks(const ARawBanks: TArray<TBytes>; const AFamily,
  AController: string; ASupported: Boolean; const AMessage: string): TFlashIdResult;
var
  I: Integer;
  Raw: string;
begin
  Result := Default(TFlashIdResult);
  Result.Attempted := True;
  Result.Supported := ASupported;
  Result.ControllerFamily := AFamily;
  Result.ControllerName := AController;
  Result.Message := AMessage;
  SetLength(Result.Banks, Length(ARawBanks));
  Raw := '';
  for I := 0 to High(ARawBanks) do
  begin
    Result.Banks[I] := DecodeBank(ARawBanks[I], I, FDb);
    if Raw <> '' then
      Raw := Raw + sLineBreak;
    Raw := Raw + Format('Bank%.2d: %s', [Result.Banks[I].BankNum, Result.Banks[I].Hex]);
  end;
  Result.Raw := Raw;
end;

function TFlashIdReader.ReadNvme(Dev: TStorageDevice; const AForce: string): TFlashIdResult;
var
  Family, Ctrl: string;
  Id: TNvmeIdentifyInfo;
  Res: TNvmeFlashResult;
  Display: string;
begin
  Id := Dev.ReadNvmeIdentify;
  if not Id.Available then
  begin
    Result := Default(TFlashIdResult);
    Result.Attempted := True;
    Result.Message := Localize('NVMe Identify недоступен: ', 'NVMe Identify unavailable: ') + Id.ErrorMessage;
    Exit;
  end;
  if ReadNvmeFlashId(Dev, Id, AForce, Res) then
  begin
    Family := Res.Family;
    Ctrl := Res.ControllerName;
    Display := Format('%s (%s)', [Ctrl, NvmeFamilyDisplay(Family)]);
    Result := DecodeBanks(Res.Banks, Family, Display, True, '');
    if Length(Res.Banks) = 0 then
      Result.Message := Localize('Flash ID прочитан, но банки NAND не обнаружены',
        'Flash ID was read, but no NAND banks were detected');
  end
  else
  begin
    Family := Res.Family;
    Ctrl := Res.ControllerName;
    Display := '';
    if Family <> '' then
      Display := Format('%s (%s)', [Ctrl, NvmeFamilyDisplay(Family)])
    else if Ctrl <> '' then
      Display := Ctrl;
    Result := DecodeBanks(nil, Family, Display, False, Res.Error);
  end;
end;

function TrySataFamily(Dev: TStorageDevice; const AFamily: string;
  AAllowS17Unlock: Boolean; out R: TSataFlashResult): Boolean;
begin
  R := Default(TSataFlashResult);
  if AFamily = 'smi' then
    Result := ReadSmiSataFlashId(Dev, R)
  else if AFamily = 'maxio' then
    Result := ReadMaxioSataFlashId(Dev, R)
  else if AFamily = 'phison' then
    Result := ReadPhisonSataFlashId(Dev, AAllowS17Unlock, R)
  else if AFamily = 'yeestor' then
    Result := ReadYeestorSataFlashId(Dev, R)
  else if (AFamily = 'rtl') or (AFamily = 'realtek') then
    Result := ReadRealtekSataFlashId(Dev, R)
  else if AFamily = 'sandforce' then
    Result := ReadSandforceSataFlashId(Dev, R)
  else
  begin
    R.Error := Localize('неизвестное семейство SATA-контроллера: ', 'unknown SATA controller family: ') + AFamily;
    Result := False;
  end;
end;

function TFlashIdReader.ReadSata(Dev: TStorageDevice; const AForce: string;
  AAllowS17Unlock: Boolean): TFlashIdResult;
var
  F, Display, UName, UMsg: string;
  Candidates: TArray<string>;
  I: Integer;
  R: TSataFlashResult;
  Errors: string;
  IdFid: TSataFlashResult;
begin
  Result := Default(TFlashIdResult);
  Result.Attempted := True;
  F := LowerCase(AForce);
  if F = 'realtek' then
    F := 'rtl';
  if (F <> '') and (F <> 'smi') and (F <> 'maxio') and (F <> 'phison') and
    (F <> 'yeestor') and (F <> 'rtl') and (F <> 'sandforce') then
  begin
    Result.Message := Format(Localize(
      'Неизвестный тип SATA-контроллера: %s (доступно: smi, maxio, phison, yeestor, rtl, sandforce)',
      'Unknown SATA controller type: %s (available: smi, maxio, phison, yeestor, rtl, sandforce)'), [AForce]);
    Exit;
  end;

  // Known unsupported SATA controllers: do not send vendor probes to them.
  if DetectUnsupportedSataController(Dev.Info.Model, Dev.Info.Firmware,
    Dev.Info.SizeBytes, UName, UMsg) then
  begin
    Result := DecodeBanks(nil, 'marvell', UName, False, UMsg);
    Exit;
  end;

  if F <> '' then
    Candidates := [F]
  else if IsPhisonS17Firmware(Dev.Info.Firmware) then
    Candidates := ['phison']
  else
    Candidates := ['smi', 'maxio', 'phison', 'yeestor', 'rtl', 'sandforce'];

  Errors := '';
  for I := 0 to High(Candidates) do
  begin
    R := Default(TSataFlashResult);
    if TrySataFamily(Dev, Candidates[I], AAllowS17Unlock, R) then
    begin
      Display := R.ControllerName;
      if Pos(LowerCase(SataFamilyDisplay(R.Family)), LowerCase(Display)) = 0 then
        Display := Format('%s (%s)', [Display, SataFamilyDisplay(R.Family)]);
      Result := DecodeBanks(R.Banks, R.Family, Display, True, '');
      if Length(R.Banks) = 0 then
        Result.Message := Localize('Flash ID прочитан, но банки NAND не обнаружены',
          'Flash ID was read, but no NAND banks were detected');
      Exit;
    end;
    // Controller positively identified but Flash ID is unavailable
    // (e.g. Phison S11 VUC locked): report controller instead of "not defined".
    if R.Detected and (R.ControllerName <> '') then
    begin
      Display := R.ControllerName;
      if Pos(LowerCase(SataFamilyDisplay(R.Family)), LowerCase(Display)) = 0 then
        Display := Format('%s (%s)', [Display, SataFamilyDisplay(R.Family)]);
      if R.Error = '' then
        R.Error := Localize('Flash ID недоступен для этого контроллера',
          'Flash ID is not available for this controller');
      Result := DecodeBanks(nil, R.Family, Display, False, R.Error);
      Result.NeedsUnlock := R.NeedsUnlock;
      Exit;
    end;
    if Errors <> '' then
      Errors := Errors + ' | ';
    if R.Error <> '' then
      Errors := Errors + R.Error
    else
      Errors := Errors + Candidates[I] + Localize(': неизвестная ошибка', ': unknown error');
  end;

  // Last resort in auto mode: some controllers expose Flash ID in ATA IDENTIFY
  if F = '' then
  begin
    IdFid := Default(TSataFlashResult);
    if TryFlashIdFromAtaIdentify(Dev, IdFid) then
    begin
      Result := DecodeBanks(IdFid.Banks, '', IdFid.ControllerName + ' (SATA)', True, '');
      Exit;
    end;
  end;

  if Errors = '' then
    Errors := Localize('нет поддерживаемого контроллера', 'no supported controller');
  if F <> '' then
    Result := DecodeBanks(nil, F, '', False, Errors)
  else
    Result := DecodeBanks(nil, '', '', False,
      Localize('SATA Flash ID не прочитан. Попытки: ', 'SATA Flash ID was not read. Attempts: ') + Errors);
end;

function TFlashIdReader.Read(Dev: TStorageDevice; const AForceFamily: string;
  AAllowS17Unlock: Boolean): TFlashIdResult;
begin
  if Dev.Info.IsNvme then
    Result := ReadNvme(Dev, AForceFamily)
  else if (AForceFamily = '') and (Dev.Info.IsFlash or Dev.Info.IsMemoryCard) then
  begin
    // У USB-флешек и кардридеров нет ATA/NVMe-интерфейса: стандартные
    // SCSI-команды не отдают Flash ID NAND. Не заваливаем пользователя
    // перебором SATA-контроллеров и не путаем это с нехваткой прав.
    Result := Default(TFlashIdResult);
    Result.Attempted := True;
    Result.Message := Localize(
      'USB-контроллер не передаёт Flash ID стандартными командами (ограничение USB-накопителя, а не прав администратора)',
      'The USB controller does not expose Flash ID via standard commands (a USB drive limitation, not an administrator rights issue)');
  end
  else
    Result := ReadSata(Dev, AForceFamily, AAllowS17Unlock);
end;

end.
