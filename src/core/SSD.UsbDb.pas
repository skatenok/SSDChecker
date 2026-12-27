unit SSD.UsbDb;

{ Небольшая офлайн-база VID/PID для USB-накопителей и кардридеров.
  Она не опрашивает устройство и не заменяет фирменные утилиты: записи
  дают только производителя по VID и предположительное семейство
  контроллера по VID/PID. Точное определение требует фирменных команд. }

interface

uses
  System.SysUtils, SSD.I18n;

type
  TUsbControllerGuess = record
    Known: Boolean;
    VendorName: string;
    ControllerHint: string;
  end;

function GuessUsbController(AVid, APid: Word;
  const AProduct: string = ''): TUsbControllerGuess;

implementation

type
  TUsbPidEntry = record
    Vid, Pid: Word;
    VendorName: string;
    ControllerHint: string;
  end;

  TUsbVidEntry = record
    Vid: Word;
    VendorName: string;
    ControllerHint: string;
  end;

const
  // Сначала проверяются точные пары VID/PID с известным семейством контроллера.
  PidEntries: array[0..7] of TUsbPidEntry = (
    (Vid: $0DD8; Pid: $3801; VendorName: 'Netac Technology Co., Ltd';
     ControllerHint: ''),
    (Vid: $05E3; Pid: $0764; VendorName: 'Genesys Logic, Inc.';
     ControllerHint: ''),
    (Vid: $05E3; Pid: $0723; VendorName: 'Genesys Logic, Inc.';
     ControllerHint: ''),
    (Vid: $090C; Pid: $1000; VendorName: 'Silicon Motion (SMI)';
     ControllerHint: ''),
    (Vid: $13FE; Pid: $4100; VendorName: 'Phison Electronics';
     ControllerHint: ''),
    (Vid: $13FE; Pid: $4200; VendorName: 'Phison Electronics';
     ControllerHint: ''),
    (Vid: $058F; Pid: $6362; VendorName: 'Alcor Micro';
     ControllerHint: ''),
    (Vid: $058F; Pid: $6387; VendorName: 'Alcor Micro';
     ControllerHint: '')
  );

  // Общие сведения по VID производителя USB-контроллера/накопителя.
  VidEntries: array[0..18] of TUsbVidEntry = (
    (Vid: $0DD8; VendorName: 'Netac Technology Co., Ltd'; ControllerHint: ''),
    (Vid: $05E3; VendorName: 'Genesys Logic, Inc.'; ControllerHint: ''),
    (Vid: $090C; VendorName: 'Silicon Motion (SMI)'; ControllerHint: ''),
    (Vid: $13FE; VendorName: 'Phison Electronics'; ControllerHint: ''),
    (Vid: $058F; VendorName: 'Alcor Micro'; ControllerHint: ''),
    (Vid: $0BDA; VendorName: 'Realtek Semiconductor'; ControllerHint: ''),
    (Vid: $152D; VendorName: 'JMicron Technology'; ControllerHint: ''),
    (Vid: $1F75; VendorName: 'Innostor Technology'; ControllerHint: ''),
    (Vid: $04FC; VendorName: 'Sunplus Innovation Technology'; ControllerHint: ''),
    (Vid: $0781; VendorName: 'SanDisk'; ControllerHint: ''),
    (Vid: $0951; VendorName: 'Kingston Technology'; ControllerHint: ''),
    (Vid: $125F; VendorName: 'ADATA Technology'; ControllerHint: ''),
    (Vid: $8564; VendorName: 'Transcend Information'; ControllerHint: ''),
    (Vid: $154B; VendorName: 'PNY Technologies'; ControllerHint: ''),
    (Vid: $04E8; VendorName: 'Samsung Electronics'; ControllerHint: ''),
    (Vid: $0930; VendorName: 'Toshiba / Kioxia'; ControllerHint: ''),
    (Vid: $054C; VendorName: 'Sony'; ControllerHint: ''),
    (Vid: $05DC; VendorName: 'Lexar Media'; ControllerHint: ''),
    (Vid: $18A5; VendorName: 'Verbatim'; ControllerHint: '')
  );

function PidControllerText(AVid, APid: Word): string;
begin
  Result := '';
  if (AVid = $0DD8) and (APid = $3801) then
    Result := Localize(
      'вероятно FirstChip FC3379 (семейство FirstChip; по базе VID/PID)',
      'likely FirstChip FC3379 (FirstChip family; from the VID/PID database)')
  else if (AVid = $05E3) and (APid = $0764) then
    Result := Localize(
      'Genesys Logic USB 3.0 Card Reader (семейство GL82x/GL32x; вероятно)',
      'Genesys Logic USB 3.0 Card Reader (GL82x/GL32x family; likely)')
  else if (AVid = $05E3) and (APid = $0723) then
    Result := Localize(
      'Genesys Logic GL827L (кардридер SD/MMC/MS)',
      'Genesys Logic GL827L (SD/MMC/MS card reader)')
  else if (AVid = $090C) and (APid = $1000) then
    Result := Localize(
      'вероятно USB-контроллер SMI (семейство SM32xx/ISM)',
      'likely an SMI USB controller (SM32xx/ISM family)')
  else if (AVid = $13FE) and ((APid = $4100) or (APid = $4200)) then
    Result := Localize(
      'вероятно USB-контроллер Phison (PS2251/PS2300 и др.)',
      'likely a Phison USB controller (PS2251/PS2300 etc.)')
  else if (AVid = $058F) and (APid = $6362) then
    Result := Localize(
      'вероятно кардридер/контроллер Alcor Micro (AU63xx)',
      'likely an Alcor Micro card reader/controller (AU63xx)')
  else if (AVid = $058F) and (APid = $6387) then
    Result := Localize(
      'вероятно USB-контроллер Alcor Micro (AU698x/AU699x)',
      'likely an Alcor Micro USB controller (AU698x/AU699x)');
end;

function VidControllerText(AVid: Word): string;
begin
  Result := '';
  case AVid of
    $0DD8: Result := Localize('контроллер по VID не определён (нужна фирменная проба)',
      'controller is not determined by VID (a vendor-specific probe is required)');
    $05E3: Result := Localize('вероятно USB-контроллер Genesys Logic (кардридер/флешка)',
      'likely a Genesys Logic USB controller (card reader/flash drive)');
    $090C: Result := Localize('вероятно USB-контроллер SMI (SM32xx/ISM)',
      'likely an SMI USB controller (SM32xx/ISM)');
    $13FE: Result := Localize('вероятно USB-контроллер Phison (PS2251/PS2300 и др.)',
      'likely a Phison USB controller (PS2251/PS2300 etc.)');
    $058F: Result := Localize('вероятно USB-контроллер/кардридер Alcor Micro (AU698x/AU699x, AU63xx)',
      'likely an Alcor Micro USB controller/card reader (AU698x/AU699x, AU63xx)');
    $0BDA: Result := Localize('вероятно USB-контроллер/кардридер Realtek',
      'likely a Realtek USB controller/card reader');
    $152D: Result := Localize('вероятно USB-мост/контроллер JMicron',
      'likely a JMicron USB bridge/controller');
    $1F75: Result := Localize('вероятно USB-флеш-контроллер Innostor (IS903/IS917 и др.)',
      'likely an Innostor USB flash controller (IS903/IS917 etc.)');
    $04FC: Result := Localize('вероятно USB-контроллер/кардридер Sunplus',
      'likely a Sunplus USB controller/card reader');
    $0781: Result := Localize('фирменный контроллер SanDisk/WD (стандартно не раскрывается)',
      'proprietary SanDisk/WD controller (not exposed via standard commands)');
    $0951: Result := Localize('контроллер зависит от модели (часто Phison/SMI)',
      'controller depends on the model (often Phison/SMI)');
    $125F, $8564, $154B, $04E8, $0930, $054C, $05DC, $18A5:
      Result := Localize('контроллер зависит от модели', 'controller depends on the model');
  end;
end;

function GuessUsbController(AVid, APid: Word;
  const AProduct: string): TUsbControllerGuess;
var
  I: Integer;
  P: string;
begin
  Result := Default(TUsbControllerGuess);
  for I := 0 to High(PidEntries) do
    if (PidEntries[I].Vid = AVid) and (PidEntries[I].Pid = APid) then
    begin
      Result.Known := True;
      Result.VendorName := PidEntries[I].VendorName;
      Result.ControllerHint := PidControllerText(AVid, APid);
      Exit;
    end;

  for I := 0 to High(VidEntries) do
    if VidEntries[I].Vid = AVid then
    begin
      Result.Known := True;
      Result.VendorName := VidEntries[I].VendorName;
      Result.ControllerHint := VidControllerText(AVid);
      Exit;
    end;

  P := LowerCase(AProduct);
  Result.Known := False;
  Result.VendorName := Format(Localize('неизвестный производитель (VID 0x%.4X)',
    'unknown vendor (VID 0x%.4X)'), [AVid]);
  if (Pos('massstorageclass', P) > 0) or (Pos('mass storage', P) > 0) then
    Result.ControllerHint := Localize(
      'Generic USB Mass Storage — контроллер не раскрывается стандартными командами',
      'Generic USB Mass Storage — the controller is not exposed via standard commands')
  else if (Pos('card reader', P) > 0) or (Pos('cardreader', P) > 0) then
    Result.ControllerHint := Localize(
      'кардридер — контроллер не определён (нет точной пары VID/PID в базе)',
      'card reader — controller not determined (no exact VID/PID pair in the database)')
  else
    Result.ControllerHint := Localize(
      'не определён (нет в базе VID/PID; требуется фирменная проба)',
      'not determined (no VID/PID entry in the database; a vendor-specific probe is required)');
end;

end.
