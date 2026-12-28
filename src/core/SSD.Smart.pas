unit SSD.Smart;

{ Parsers for ATA IDENTIFY DEVICE, ATA SMART READ DATA and NVMe SMART/Health log. }

interface

uses
  System.SysUtils, SSD.Types;

function ParseAtaIdentify(const Buf: TBytes): TAtaIdentifyInfo;
function ParseAtaSmart(const Buf: TBytes): TSmartInfo; overload;
function ParseAtaSmart(const Buf: TBytes; AIsSsd: Boolean): TSmartInfo; overload;
function ParseAtaSmart(const Buf, AThresholds: TBytes): TSmartInfo; overload;
function ParseAtaSmart(const Buf, AThresholds: TBytes; AIsSsd: Boolean): TSmartInfo; overload;
function ParseNvmeHealthLog(const Buf: TBytes): TNvmeHealth;
procedure ApplyAtaSmartQuirks(var AInfo: TSmartInfo; const AModel: string);
function NvmeCriticalWarningText(AWarning: Byte): string;
function AtaAttrName(AId: Byte): string;
function AtaAttrHelp(AId: Byte): string;
function NvmeHealthFieldHelp(AIndex: Integer): string;
function SmartStatusText(AStatus: TSmartAttrStatus; const AFallback: string): string;

implementation

uses
  SSD.Utils, SSD.I18n;

function WordAt(const Buf: TBytes; AIndex: Integer): Word;
begin
  if (AIndex * 2 + 1) < Length(Buf) then
    Result := Word(Buf[AIndex * 2]) or (Word(Buf[AIndex * 2 + 1]) shl 8)
  else
    Result := 0;
end;

function ParseAtaIdentify(const Buf: TBytes): TAtaIdentifyInfo;
var
  W: Word;
begin
  Result := Default(TAtaIdentifyInfo);
  if Length(Buf) < 512 then
  begin
    Result.ErrorMessage := Localize('ATA IDENTIFY: недостаточно данных',
      'ATA IDENTIFY: insufficient data');
    Exit;
  end;
  Result.Available := True;
  Result.Serial := AtaString(Buf, 20, 20);
  Result.Firmware := AtaString(Buf, 46, 8);
  Result.Model := AtaString(Buf, 54, 40);

  W := WordAt(Buf, 82);
  Result.SmartSupported := (W and $0001) <> 0;
  Result.NcqSupported := (W and $0400) <> 0;
  W := WordAt(Buf, 85);
  Result.SmartSupported := Result.SmartSupported or ((W and $0001) <> 0);
  W := WordAt(Buf, 83);
  Result.Lba48 := (W and $0400) <> 0;

  W := WordAt(Buf, 169);
  Result.TrimSupported := (W and $0001) <> 0;
  W := WordAt(Buf, 69);
  Result.DeterministicTrim := (W and $4000) <> 0;

  Result.RotationRate := WordAt(Buf, 217);
  if Result.RotationRate = 1 then
    Result.RotationRate := 0; // 0 = non-rotating / SSD

  W := WordAt(Buf, 76);
  Result.QueueDepth := Integer(W and $1F) + 1;
  if Result.QueueDepth > 32 then
    Result.QueueDepth := 32;

  case WordAt(Buf, 168) and $0F of
    1: Result.FormFactor := '5.25"';
    2: Result.FormFactor := '3.5"';
    3: Result.FormFactor := '2.5"';
    4: Result.FormFactor := '1.8"';
    5: Result.FormFactor := '1.8"';
    6: Result.FormFactor := 'mSATA';
    7: Result.FormFactor := 'CompactFlash';
    8: Result.FormFactor := '2.5" (7mm)';
  else
    Result.FormFactor := '';
  end;
end;

function AtaAttrName(AId: Byte): string;
begin
  case AId of
    1: Result := Localize('Ошибки чтения (Raw Read Error Rate)', 'Raw Read Error Rate');
    3: Result := Localize('Время раскрутки (Spin-Up Time)', 'Spin-Up Time');
    4: Result := Localize('Число запусков/остановок', 'Start/Stop Count');
    5: Result := Localize('Переназначенные сектора', 'Reallocated Sectors Count');
    7: Result := Localize('Ошибки поиска дорожки', 'Seek Error Rate');
    9: Result := Localize('Часы работы (Power-On Hours)', 'Power-On Hours');
    10: Result := Localize('Ошибки раскрутки', 'Spin Retry Count');
    11: Result := Localize('Ошибки ретраев калибровки', 'Calibration Retry Count');
    12: Result := Localize('Циклы включения/выключения', 'Power Cycle Count');
    160: Result := Localize('Ошибки выполнения записи (vendor)', 'Vendor Write Failures');
    161: Result := Localize('Ошибки выполнения чтения (vendor)', 'Vendor Read Failures');
    163: Result := Localize('Число циклов стирания (vendor)', 'Erase Cycle Count (vendor)');
    164: Result := Localize('Число циклов стирания (vendor)', 'Erase Cycle Count (vendor)');
    165: Result := Localize('Накопленные ошибки чтения (vendor)', 'Accumulated Read Errors (vendor)');
    166: Result := Localize('Накопленные ошибки записи (vendor)', 'Accumulated Write Errors (vendor)');
    167: Result := Localize('Среднее время стирания (vendor)', 'Average Erase Time (vendor)');
    168: Result := Localize('Среднее число стираний (vendor)', 'Average Erase Count (vendor)');
    169: Result := Localize('Остаточный ресурс (vendor)', 'Remaining Life (vendor)');
    170: Result := Localize('Доступные резервные блоки (vendor)', 'Available Reserved Blocks (vendor)');
    171: Result := 'Program Fail Count';
    172: Result := 'Erase Fail Count';
    173: Result := 'Wear Leveling Count';
    174: Result := 'Unexpected Power Loss Count';
    175: Result := 'Program Fail Count (chip)';
    176: Result := 'Erase Fail Count (chip)';
    177: Result := 'Wear Leveling Count';
    178: Result := 'Used Reserved Block Count (chip)';
    179: Result := 'Used Reserved Block Count (total)';
    180: Result := 'Unused Reserved Block Count (total)';
    181: Result := 'Program Fail Count (total)';
    182: Result := 'Erase Fail Count (total)';
    183: Result := 'Runtime Bad Block';
    184: Result := 'End-to-End Error';
    185: Result := 'Head Stability';
    187: Result := Localize('Неисправимые ошибки (Reported Uncorrectable)', 'Reported Uncorrectable Errors');
    188: Result := Localize('Таймауты команд (Command Timeout)', 'Command Timeout');
    190: Result := Localize('Температура (Airflow)', 'Airflow Temperature');
    191: Result := 'G-Sense Error Rate';
    192: Result := Localize('Аварийные парковки (Power-off Retract)', 'Power-off Retract Count');
    193: Result := 'Load/Unload Cycle Count';
    194: Result := Localize('Температура', 'Temperature');
    195: Result := Localize('Аппаратное восстановление ECC', 'Hardware ECC Recovered');
    196: Result := Localize('События переназначения', 'Reallocation Event Count');
    197: Result := Localize('Текущие нестабильные сектора', 'Current Pending Sector Count');
    198: Result := Localize('Неисправимые сектора (оффлайн)', 'Offline Uncorrectable');
    199: Result := Localize('Ошибки CRC по UDMA', 'UDMA CRC Error Count');
    200: Result := Localize('Ошибки Multi-Zone (Write)', 'Multi-Zone Error Rate (Write)');
    201: Result := 'Soft Read Error Rate';
    208: Result := 'Soft ECC Correction';
    231: Result := Localize('Остаток ресурса SSD (SSD Life Left)', 'SSD Life Left');
    232: Result := 'Endurance Remaining / Available Reserved Space';
    233: Result := Localize('Износ NAND (Media Wearout Indicator)', 'Media Wearout Indicator');
    234: Result := Localize('Среднее число стираний NAND', 'Average NAND Erase Count');
    235: Result := Localize('Среднее число стираний NAND', 'Average NAND Erase Count');
    241: Result := Localize('Всего записано (LBA)', 'Total LBAs Written');
    242: Result := Localize('Всего прочитано (LBA)', 'Total LBAs Read');
    244: Result := Localize('Всего записано (другое)', 'Total Written (other)');
    245: Result := Localize('Всего прочитано (другое)', 'Total Read (other)');
  else
    Result := Format(Localize('Атрибут 0x%.2X', 'Attribute 0x%.2X'), [AId]);
  end;
end;

function SmartStatusText(AStatus: TSmartAttrStatus; const AFallback: string): string;
begin
  case AStatus of
    sasOk: Result := 'OK';
    sasFailing: Result := Localize('FAIL', 'FAIL');
  sasWarning:
    begin
      if (AFallback = 'Ошибки CRC') or (AFallback = 'CRC errors') then
        Result := Localize('Ошибки CRC', 'CRC errors')
      else if (AFallback = 'На грани') or (AFallback = 'Failing') then
        Result := Localize('На грани', 'Failing')
      else
        Result := Localize('Проверить', 'Check');
    end;
  else
    if AFallback <> '' then
      Result := AFallback
    else
      Result := 'OK';
  end;
end;

function AtaAttrHelp(AId: Byte): string;
begin
  case AId of
    1: Result := Localize(
      'Частота ошибок чтения, которые возникают до коррекции ECC. Единичные ошибки нормальны и исправляются контроллером. Быстрый рост значения или падение нормализованного показателя ниже порога указывает на износ NAND/поверхности; сделайте резервную копию и проверьте диск.',
      'Rate of read errors detected before ECC correction. A few errors are normal and are corrected by the controller. A rapid increase or a normalized value falling below the threshold indicates NAND/surface wear; back up your data and check the drive.');
    3: Result := Localize(
      'Среднее время раскрутки шпинделя (для механических HDD).',
      'Average spin-up time of the platters (for mechanical HDDs).');
    4: Result := Localize(
      'Число циклов запуска и остановки шпинделя HDD.',
      'Number of spindle start/stop cycles (HDDs).');
    5: Result := Localize(
      'Сектора, которые не удалось прочитать или записать, заменены на резервные. Запас резервных секторов ограничен, поэтому рост счётчика означает продолжающуюся деградацию носителя. Сделайте копию важных данных и следите за динамикой.',
      'Sectors that could not be read or written have been replaced from the spare pool. The spare pool is limited, so a growing count means ongoing media degradation. Back up important data and monitor the value.');
    7: Result := Localize(
      'Ошибки поиска дорожки при позиционировании головок HDD. Для SSD значение обычно зависит от прошивки. У HDD заметный рост может указывать на износ механики, слабое питание или проблемы поверхности.',
      'Seek errors while positioning HDD heads. On SSDs the value is usually firmware-specific. On HDDs a noticeable increase may indicate mechanical wear, weak power, or surface problems.');
    9: Result := Localize(
      'Суммарное время работы накопителя под питанием.',
      'Total time the drive has been powered on.');
    10: Result := Localize(
      'Число неудачных попыток раскрутить шпиндель HDD, после которых потребовался повтор. Рост счётчика указывает на износ механики или нехватку питания; важные данные лучше сразу скопировать.',
      'Number of failed HDD spindle spin-up attempts that required a retry. A growing count points to mechanical wear or insufficient power; back up important data promptly.');
    11: Result := Localize(
      'Число повторных калибровок механических головок HDD после неудачной попытки. Рост значения — признак проблем с механикой или питанием накопителя.',
      'Number of HDD head recalibration retries after a failed attempt. A rising value indicates mechanical or power-supply problems.');
    12: Result := Localize(
      'Число полных циклов включения и выключения питания накопителя.',
      'Number of full power-on/power-off cycles.');
    160: Result := Localize(
      'Вендорский счётчик ошибок записи; точный смысл зависит от модели и прошивки. Если значение растёт, проверьте SATA-кабель, питание и сделайте резервную копию данных.',
      'Vendor-specific write error counter; the exact meaning depends on the model and firmware. If the value grows, check the SATA cable and power, and back up your data.');
    161: Result := Localize(
      'Вендорский счётчик ошибок чтения; точный смысл зависит от модели и прошивки. Если значение растёт, проверьте SATA-кабель, питание и сделайте резервную копию данных.',
      'Vendor-specific read error counter; the exact meaning depends on the model and firmware. If the value grows, check the SATA cable and power, and back up your data.');
    163, 164: Result := Localize(
      'Вендорский счётчик циклов стирания блоков NAND.',
      'Vendor-specific NAND block erase cycle counter.');
    165: Result := Localize(
      'Вендорский счётчик накопленных ошибок чтения. Рост значения может говорить об износе NAND или проблемах с интерфейсом; проверьте кабель и состояние резервных блоков.',
      'Vendor-specific accumulated read error counter. A growing value may indicate NAND wear or interface problems; check the cable and spare block health.');
    166: Result := Localize(
      'Вендорский счётчик накопленных ошибок записи. Рост значения может говорить об износе NAND или проблемах с интерфейсом; проверьте кабель и состояние резервных блоков.',
      'Vendor-specific accumulated write error counter. A growing value may indicate NAND wear or interface problems; check the cable and spare block health.');
    167: Result := Localize(
      'Среднее время операции стирания блока NAND.',
      'Average NAND block erase time.');
    168: Result := Localize(
      'Среднее число циклов стирания блоков NAND.',
      'Average number of NAND block erase cycles.');
    169: Result := Localize(
      'Вендорская оценка остаточного ресурса накопителя.',
      'Vendor-specific estimate of remaining drive endurance.');
    170: Result := Localize(
      'Число доступных резервных блоков NAND, которые контроллер может использовать для замены.',
      'Number of available spare NAND blocks the controller can use for replacement.');
    171: Result := Localize(
      'Число неудачных операций записи (программирования) в NAND. Рост счётчика означает, что контроллер всё чаще не может записать данные в ячейки; проверьте резервные блоки и сделайте резервную копию.',
      'Number of failed NAND program (write) operations. A growing counter means the controller is increasingly unable to write cells; check spare blocks and back up your data.');
    172: Result := Localize(
      'Число неудачных операций стирания блоков NAND. Рост значения указывает на износ или деградацию памяти; проверьте резервные блоки и другие счётчики ошибок NAND.',
      'Number of failed NAND block erase operations. A growing value indicates memory wear or degradation; check spare blocks and other NAND error counters.');
    173: Result := Localize(
      'Индекс выравнивания износа: среднее число циклов стирания блоков NAND.',
      'Wear leveling count: average number of NAND block erase cycles.');
    174: Result := Localize(
      'Число отключений питания без штатного завершения работы (обрыв питания, зависание, жёсткое выключение). Такие события могут приводить к потере данных и повреждению файловой системы; проверьте кабель питания/БП и используйте безопасное извлечение.',
      'Number of power losses without a proper shutdown (power drop, freeze, hard power-off). Such events can cause data loss and file-system corruption; check the power cable/PSU and use safe removal.');
    175: Result := Localize(
      'Число ошибок программирования кристаллов NAND (по чипам). Рост значения указывает на деградацию памяти; проверьте общий счётчик ошибок NAND и резервные блоки.',
      'NAND program fail count per chip. A growing value indicates memory degradation; check the total NAND error counter and spare blocks.');
    176: Result := Localize(
      'Число ошибок стирания блоков NAND (по чипам). Рост значения указывает на деградацию памяти; проверьте общий счётчик ошибок NAND и резервные блоки.',
      'NAND erase fail count per chip. A growing value indicates memory degradation; check the total NAND error counter and spare blocks.');
    177: Result := Localize(
      'Среднее число циклов стирания блоков NAND.',
      'Average number of NAND block erase cycles.');
    178, 179, 180: Result := Localize(
      'Число занятых или неиспользованных резервных блоков NAND.',
      'Number of used or unused reserved NAND blocks.');
    181: Result := Localize(
      'Общее число ошибок программирования NAND за всё время работы. Рост счётчика — признак износа или сбоев памяти; сделайте резервную копию и следите за резервными блоками.',
      'Total NAND program fail count over the drive lifetime. A growing counter indicates wear or memory faults; back up your data and monitor spare blocks.');
    182: Result := Localize(
      'Общее число ошибок стирания NAND за всё время работы. Рост счётчика — признак износа или сбоев памяти; сделайте резервную копию и следите за резервными блоками.',
      'Total NAND erase fail count over the drive lifetime. A growing counter indicates wear or memory faults; back up your data and monitor spare blocks.');
    183: Result := Localize(
      'Блоки NAND, признанные плохими уже во время работы накопителя. Они исключаются из использования за счёт резервного фонда; рост значения означает продолжающуюся деградацию памяти.',
      'NAND blocks marked bad during drive operation. They are retired using the spare pool; a growing value means ongoing memory degradation.');
    184: Result := Localize(
      'Ошибки сквозной проверки целостности данных (End-to-End) между контроллером и NAND. Ненулевое или растущее значение — серьёзный признак сбоя контроллера, прошивки или памяти: сделайте резервную копию и рассмотрите замену накопителя.',
      'End-to-end data integrity errors between the controller and NAND. A non-zero or growing value is a serious sign of a controller, firmware, or memory fault: back up your data and consider replacing the drive.');
    185: Result := Localize(
      'Показатель стабильности позиционирования головок HDD. Отклонение от нормы или рост ошибок указывает на механические проблемы и требует резервной копии.',
      'HDD head stability indicator. A deviation from normal or rising error count indicates mechanical problems and calls for a backup.');
    187: Result := Localize(
      'Сектора, которые не удалось прочитать и которые контроллер признал неисправимыми. Данные в этих секторах могут быть потеряны безвозвратно. Скопируйте важные файлы, проверьте поверхность; рост счётчика — повод заменить накопитель.',
      'Sectors that could not be read and were reported as uncorrectable by the controller. Data in these sectors may be lost permanently. Copy important files and check the surface; a growing counter is a reason to replace the drive.');
    188: Result := Localize(
      'Команды, которые не завершились за отведённое время и были сброшены контроллером. Причины: плохой или плохо вставленный SATA-кабель, переходник, порт, слабое питание или сбой прошивки/контроллера. Проверьте подключение и питание; если счётчик растёт — диагностируйте накопитель.',
      'Commands that did not complete within the timeout and were aborted by the controller. Causes include a bad or loose SATA cable, adapter, port, weak power, or firmware/controller failure. Check the connection and power; if the counter grows, diagnose the drive.');
    190: Result := Localize(
      'Температура внутри корпуса накопителя (датчик Airflow) в градусах Цельсия.',
      'Drive internal/airflow temperature sensor in degrees Celsius.');
    191: Result := Localize(
      'Ошибки, вызванные ударом или вибрацией (G-Sense Error Rate). Рост значения говорит о механических воздействиях на накопитель; проверьте крепление и избегайте вибраций.',
      'Errors caused by shock or vibration (G-Sense Error Rate). A growing value means mechanical impact on the drive; check its mounting and avoid vibration.');
    192: Result := Localize(
      'Число аварийных парковок головок при отключении питания. Рост значения указывает на частые обрывы питания или проблемы с механикой HDD.',
      'Number of emergency head retractions on power loss. A growing value indicates frequent power interruptions or HDD mechanical problems.');
    193: Result := Localize(
      'Число циклов загрузки и выгрузки головок HDD.',
      'Number of HDD head load/unload cycles.');
    194: Result := Localize(
      'Текущая температура накопителя в градусах Цельсия.',
      'Current drive temperature in degrees Celsius.');
    195: Result := Localize(
      'Ошибки чтения, которые контроллер исправил аппаратным ECC. Единичные исправления допустимы; быстрый рост указывает на износ NAND или проблемы поверхности — сделайте резервную копию.',
      'Read errors corrected by hardware ECC. Occasional corrections are normal; a rapid increase indicates NAND wear or surface problems — back up your data.');
    196: Result := Localize(
      'Число операций переназначения секторов в резервную область. Рост счётчика означает, что диск вынужден постоянно заменять повреждённые сектора; следите за атрибутами 5, 197 и 198.',
      'Number of sector reallocations into the spare area. A growing counter means the drive keeps replacing damaged sectors; monitor attributes 5, 197, and 198.');
    197: Result := Localize(
      'Сектора, которые пока не удалось надёжно прочитать или записать; диск отложил их замену. Иногда они исчезают после полной перезаписи, но если счётчик остаётся или растёт — это признак повреждения поверхности/NAND и риска потери данных. Сделайте резервную копию.',
      'Sectors that could not be reliably read or written yet; the drive has deferred their reallocation. They sometimes disappear after a full overwrite, but if the counter stays or grows, it indicates surface/NAND damage and a risk of data loss. Back up your data.');
    198: Result := Localize(
      'Сектора, которые не удалось прочитать при внутреннем оффлайн-сканировании накопителя. Они уже неисправимы и исключены из работы; рост значения указывает на деградацию поверхности/NAND.',
      'Sectors that could not be read during the drive internal offline scan. They are already uncorrectable and retired from use; a growing value indicates surface/NAND degradation.');
    199: Result := Localize(
      'Число ошибок контрольной суммы (CRC) при передаче данных по кабелю между накопителем и контроллером/платой. Это НЕ износ SSD: чаще всего виноват плохой, повреждённый или плохо вставленный SATA-кабель, переходник, USB-адаптер, порт или нестабильное питание. Растущий счётчик может вызывать зависания, ошибки чтения/записи и повреждение данных. Замените кабель, попробуйте другой порт SATA и проверьте питание; после устранения причины счётчик обычно перестаёт расти (старое значение может не сбрасываться).',
      'Number of CRC (checksum) errors while transferring data over the cable between the drive and the controller or motherboard. This is NOT SSD wear: the usual cause is a bad, damaged, or loose SATA cable, adapter, USB bridge, port, or unstable power. A growing counter can cause freezes, read/write errors, and data corruption. Replace the cable, try another SATA port, and check power; once fixed, the counter should stop growing (the old value may not reset).');
    200: Result := Localize(
      'Ошибки записи при переходе между зонами (чаще встречается у HDD). Рост значения может указывать на проблемы поверхности, механики или питания.',
      'Write errors when switching between zones (more common on HDDs). A growing value may indicate surface, mechanical, or power problems.');
    201: Result := Localize(
      'Ошибки чтения, которые были исправлены программными средствами. Единичные случаи допустимы; быстрый рост указывает на износ NAND или ухудшение качества сигнала.',
      'Read errors corrected by software means. Occasional cases are acceptable; a rapid increase indicates NAND wear or signal quality degradation.');
    208: Result := Localize(
      'Число исправлений ошибок ECC программными методами. Рост значения говорит о деградации NAND или проблемах чтения; следите за резервными блоками и ошибками целостности.',
      'Number of soft ECC corrections. A growing value indicates NAND degradation or read problems; monitor spare blocks and integrity errors.');
    231: Result := Localize(
      'Остаточный ресурс SSD в процентах по оценке контроллера.',
      'Remaining SSD life left as estimated by the controller.');
    232: Result := Localize(
      'Оставшийся ресурс или доступное резервное пространство в процентах.',
      'Endurance remaining or available reserved space, in percent.');
    233: Result := Localize(
      'Показатель износа NAND: чем выше значение, тем сильнее износ памяти.',
      'NAND media wearout indicator: a higher value means more flash wear.');
    234, 235: Result := Localize(
      'Среднее число циклов стирания блоков NAND.',
      'Average number of NAND block erase cycles.');
    241: Result := Localize(
      'Общий объём данных, записанных на накопитель (в LBA).',
      'Total amount of data written to the drive in LBAs.');
    242: Result := Localize(
      'Общий объём данных, прочитанных с накопителя (в LBA).',
      'Total amount of data read from the drive in LBAs.');
    244: Result := Localize(
      'Всего записано в дополнительных единицах вендора.',
      'Total written in additional vendor units.');
    245: Result := Localize(
      'Всего прочитано в дополнительных единицах вендора.',
      'Total read in additional vendor units.');
  else
    Result := Localize(
      'Атрибут SMART, назначение которого зависит от модели накопителя и прошивки.',
      'SMART attribute whose meaning depends on the drive model and firmware.');
  end;
end;

function NvmeHealthFieldHelp(AIndex: Integer): string;
begin
  case AIndex of
    0: Result := Localize(
      'Битовая маска критических предупреждений контроллера NVMe. Бит 0 — резервных блоков NAND меньше порога; 1 — превышен температурный порог; 2 — деградация надёжности NAND; 3 — накопитель переведён в режим только для чтения; 4 — сбой резервного питания/кэша; 5 — постоянная память только для чтения. Ненулевое значение требует внимания: сделайте резервную копию и проверьте журнал SMART.',
      'Bitmask of NVMe critical warnings. Bit 0 — available spare below threshold; 1 — temperature threshold exceeded; 2 — NAND reliability degraded; 3 — drive switched to read-only mode; 4 — volatile memory backup failed; 5 — persistent memory region read-only. A non-zero value needs attention: back up your data and check the SMART log.');
    1: Result := Localize(
      'Текущая температура контроллера NVMe по данным SMART/Health log. Приближение к порогу или длительная работа на высокой температуре ускоряет износ и вызывает троттлинг.',
      'Current NVMe controller temperature from the SMART/Health log. Approaching the threshold or sustained high temperature accelerates wear and causes throttling.');
    2: Result := Localize(
      'Доля резервных блоков NAND, доступных для замены изношенных. Если значение опускается ниже порога, контроллер выдаёт предупреждение и может ограничить запись. Быстрое снижение — признак деградации памяти.',
      'Share of spare NAND blocks available to replace worn blocks. If it falls below the threshold, the controller raises a warning and may limit writes. A rapid decline indicates memory degradation.');
    3: Result := Localize(
      'Оценка использованного ресурса накопителя в процентах (зависит от контроллера и прошивки). 100% — не точная дата отказа, а расчётный ресурс; после этого следите за резервом, ошибками целостности и температурой.',
      'Estimated percentage of drive endurance used (controller/firmware dependent). 100% is not an exact failure date but the estimated rated endurance; after that, watch spare blocks, integrity errors, and temperature.');
    4: Result := Localize(
      'Объём данных, прочитанных хостом, в единицах по 512 000 байт.',
      'Amount of data read by the host, in 512,000-byte units.');
    5: Result := Localize(
      'Объём данных, записанных хостом, в единицах по 512 000 байт.',
      'Amount of data written by the host, in 512,000-byte units.');
    6: Result := Localize(
      'Общее число команд чтения, полученных контроллером от хоста.',
      'Total number of host read commands received by the controller.');
    7: Result := Localize(
      'Общее число команд записи, полученных контроллером от хоста.',
      'Total number of host write commands received by the controller.');
    8: Result := Localize(
      'Суммарное время, в течение которого контроллер был занят обработкой I/O, в минутах.',
      'Total time the controller was busy processing I/O, in minutes.');
    9: Result := Localize(
      'Число циклов включения питания накопителя.',
      'Number of drive power cycles.');
    10: Result := Localize(
      'Суммарное время работы накопителя под питанием, в часах.',
      'Total drive power-on time in hours.');
    11: Result := Localize(
      'Число отключений питания без штатного завершения работы. Резкие обрывы питания могут приводить к потере данных и повреждению файловой системы; проверьте кабель питания/БП и используйте безопасное извлечение.',
      'Number of power losses without a proper shutdown. Abrupt power loss can cause data loss and file-system corruption; check the power cable/PSU and use safe removal.');
    12: Result := Localize(
      'Число ошибок целостности данных и носителя, обнаруженных контроллером (неисправимые ошибки чтения/записи NAND). Любое ненулевое значение — серьёзный признак: сделайте резервную копию, проверьте журнал ошибок; при росте — замените накопитель.',
      'Number of media and data integrity errors detected by the controller (uncorrectable NAND read/write errors). Any non-zero value is a serious sign: back up your data and check the error log; if it grows, replace the drive.');
    13: Result := Localize(
      'Счётчик всех записей в журнале ошибок NVMe, включая исправимые и служебные события. Сам по себе не означает отказ; важны рост, характер ошибок и показатели Media Errors / Critical Warning.',
      'Counter of all entries in the NVMe error log, including correctable and informational events. It does not mean failure by itself; the growth rate, error types, and Media Errors / Critical Warning values matter.');
    14: Result := Localize(
      'Суммарное время работы при температуре выше предупреждающего порога. Длительный перегрев ускоряет износ и вызывает троттлинг; проверьте охлаждение корпуса и радиатор накопителя.',
      'Total time spent above the warning temperature threshold. Prolonged overheating accelerates wear and causes throttling; check case cooling and the drive heatsink.');
    15: Result := Localize(
      'Суммарное время работы при температуре выше критического порога. В этом режиме накопитель может сбрасывать скорость или аварийно отключаться; срочно проверьте охлаждение и вентиляцию.',
      'Total time spent above the critical temperature threshold. In this mode the drive may throttle or shut down; check cooling and airflow immediately.');
    16: Result := Localize(
      'Host Memory Buffer — область системной памяти хоста, которую контроллер NVMe использует как кэш.',
      'Host Memory Buffer — host system memory used by the NVMe controller as a cache.');
  else
    Result := Localize(
      'Показатель состояния NVMe SMART/Health.',
      'An NVMe SMART/Health indicator.');
  end;
end;

function FindAsciiHint(const AData: TBytes; const APatterns: array of string): string;
var
  I, J, K: Integer;
  Match: Boolean;
begin
  Result := '';
  for J := Low(APatterns) to High(APatterns) do
  begin
    if Length(APatterns[J]) = 0 then
      Continue;
    for I := 0 to High(AData) - Length(APatterns[J]) + 1 do
    begin
      Match := True;
      for K := 1 to Length(APatterns[J]) do
        if AData[I + K - 1] <> Ord(APatterns[J][K]) then
        begin
          Match := False;
          Break;
        end;
      if Match then
        Exit(APatterns[J]);
    end;
  end;
end;

function ThresholdCanFail(AId: Byte): Boolean;
begin
  // Only these attributes have a meaningful normalized threshold on the vast
  // majority of drives. Vendors use odd thresholds (often > value) for purely
  // informational attributes such as 9 (Power-On Hours) or 247/251 counters.
  Result := AId in [5, 183, 184, 187, 197, 198, 199, 231, 232, 233];
end;

function ParseAtaSmart(const Buf: TBytes): TSmartInfo;
var
  NoThresholds: TBytes;
begin
  Result := ParseAtaSmart(Buf, NoThresholds, False);
end;

function ParseAtaSmart(const Buf: TBytes; AIsSsd: Boolean): TSmartInfo;
var
  NoThresholds: TBytes;
begin
  Result := ParseAtaSmart(Buf, NoThresholds, AIsSsd);
end;

function ParseAtaSmart(const Buf, AThresholds: TBytes): TSmartInfo;
begin
  Result := ParseAtaSmart(Buf, AThresholds, False);
end;

function ParseAtaSmart(const Buf, AThresholds: TBytes; AIsSsd: Boolean): TSmartInfo;
var
  I, Off: Integer;
  A: TSmartAttr;
  Raw: UInt64;
  AnyFail, AnyWarn: Boolean;
  FailCnt, WarnCnt: Integer;
  Has173, Has246, Has248, Has251: Boolean;
  Thresholds: array[0..255] of Byte;
begin
  Result := Default(TSmartInfo);
  if Length(Buf) < 362 then
  begin
    Result.ErrorMessage := Localize('ATA SMART: недостаточно данных',
      'ATA SMART: insufficient data');
    Exit;
  end;
  // ATA SMART READ THRESHOLDS has the same 30 x 12-byte table layout as
  // READ DATA, but byte 1 of each entry holds the threshold and the rest is
  // reserved. Thresholds are not part of the READ DATA attribute entries.
  FillChar(Thresholds, SizeOf(Thresholds), 0);
  if Length(AThresholds) >= 362 then
    for I := 0 to 29 do
    begin
      Off := 2 + I * 12;
      if AThresholds[Off] <> 0 then
        Thresholds[AThresholds[Off]] := AThresholds[Off + 1];
    end;
  Result.Available := True;
  // Some controllers (e.g. Silicon Motion) embed the controller name in SMART data
  Result.ControllerHint := FindAsciiHint(Buf,
    ['SM2259', 'SM2258', 'SM2257', 'SM2256', 'SM2255', 'SM2250', 'SM2246', 'SM2244']);
  SetLength(Result.Attributes, 0);
  AnyFail := False;
  AnyWarn := False;
  FailCnt := 0;
  WarnCnt := 0;
  Has173 := False;
  Has246 := False;
  Has248 := False;
  Has251 := False;

  for I := 0 to 29 do
  begin
    Off := 2 + I * 12;
    A := Default(TSmartAttr);
    A.Id := Buf[Off];
    if A.Id = 0 then
      Continue;
    if A.Id = 173 then
      Has173 := True
    else if A.Id = 246 then
      Has246 := True
    else if A.Id = 248 then
      Has248 := True
    else if A.Id = 251 then
      Has251 := True;
    // A.Flags = Buf[Off+1] or Buf[Off+2] shl 8;
    A.Value := Buf[Off + 3];
    A.Worst := Buf[Off + 4];
    A.Threshold := Thresholds[A.Id];
    // ATA SMART attribute entry: 6 raw bytes at offsets 5..10.
    Raw := UInt64(Buf[Off + 5]) or (UInt64(Buf[Off + 6]) shl 8) or
      (UInt64(Buf[Off + 7]) shl 16) or (UInt64(Buf[Off + 8]) shl 24) or
      (UInt64(Buf[Off + 9]) shl 32) or (UInt64(Buf[Off + 10]) shl 40);
    A.Raw := Raw;
    A.RawHex := IntToHex(Raw, 12);
    A.Name := AtaAttrName(A.Id);
    A.RawDisplay := IntToStr(Raw);
    case A.Id of
      190, 194:
        begin
          if Raw and $FFFF <= 200 then
            A.RawDisplay := Format('%d °C', [Raw and $FFFF])
          else if Raw and $FF <= 200 then
            A.RawDisplay := Format('%d °C', [Raw and $FF]);
        end;
      9:
        A.RawDisplay := Format('%d ' + Localize('ч', 'h'), [Raw]);
      241, 242:
        A.RawDisplay := Format('%d (%s)', [Raw, FormatBytes(Int64(Raw) * 512)]);
      244, 245:
        A.RawDisplay := Format('%d (%s)', [Raw, FormatBytes(Int64(Raw) * 512)]);
      232:
        // Some vendors (e.g. ADATA) report raw=0 for attribute 232 while the
        // normalized VALUE still carries the real remaining percentage.
        if (Raw = 0) and (A.Value > 0) then
          A.RawDisplay := Format('%d%% ' + Localize('(норм.)', '(norm.)'), [A.Value]);
    end;

    A.Status := sasOk;
    A.StatusText := 'OK';
    // VALUE=0 is a reserved/unknown normalized value on many drives and must
    // not be treated as a threshold failure. ADATA SU650 also reports
    // attribute 232 with VALUE/WORST/THRESH = 100/100/100, where equality is
    // healthy and must not be interpreted as "value <= threshold".
    if ThresholdCanFail(A.Id) and (A.Threshold > 0) and (A.Value > 0) and
      (((A.Id = 232) and (A.Threshold >= 100)) and (A.Value < A.Threshold) or
       (not ((A.Id = 232) and (A.Threshold >= 100))) and (A.Value <= A.Threshold)) then
    begin
      A.Status := sasFailing;
      A.StatusText := 'FAIL';
      AnyFail := True;
      Inc(FailCnt);
    end
    else
    begin
      // Сырые счётчики секторов, как в CrystalDiskInfo: у SSD ненулевые raw
      // не переводят накопитель в «Внимание» — состояние оценивается по
      // нормализованным значениям и порогам производителя. У HDD предупреждаем
      // по 5/197/198 (переназначенные, ожидающие и неисправимые сектора);
      // 187 и 196 бывают большими и на исправных дисках, поэтому только порог.
      if (not AIsSsd) and (A.Id in [5, 197, 198]) and (Raw > 0) then
      begin
        A.Status := sasWarning;
        A.StatusText := Localize('Проверить', 'Check');
        AnyWarn := True;
        Inc(WarnCnt);
      end
      else if (A.Id = 199) and (Raw > 0) then
      begin
        A.Status := sasWarning;
        A.StatusText := Localize('Ошибки CRC', 'CRC errors');
        AnyWarn := True;
        Inc(WarnCnt);
      end
      else if ThresholdCanFail(A.Id) and (A.Threshold > 0) and (A.Value > 0) and
        not ((A.Id = 232) and (A.Threshold >= 100) and (A.Value >= A.Threshold)) and
        (A.Value <= A.Threshold + 3) then
      begin
        A.Status := sasWarning;
        A.StatusText := Localize('На грани', 'Failing');
        AnyWarn := True;
        Inc(WarnCnt);
      end;
    end;
    SetLength(Result.Attributes, Length(Result.Attributes) + 1);
    Result.Attributes[High(Result.Attributes)] := A;
  end;

  // Signature of DRAM-less Silicon Motion SATA controllers (SM2258XT/SM2259XT):
  // attribute 173 (Wear Leveling) together with vendor counters 246/248/251.
  if (Result.ControllerHint = '') and Has173 and (Has246 or Has248 or Has251) then
    Result.ControllerHint := Localize(
      'Silicon Motion SM2258XT / SM2259XT (по SMART)',
      'Silicon Motion SM2258XT / SM2259XT (from SMART)');

  if AnyFail then
  begin
    Result.Overall := hlBad;
    Result.Summary := Format(Localize(
      'Есть атрибуты ниже порога: %d. Рекомендуется резервная копия.',
      'Attributes below threshold: %d. Back up the data.'),
      [FailCnt]);
  end
  else if AnyWarn then
  begin
    Result.Overall := hlWarning;
    Result.Summary := Format(Localize(
      'Есть атрибуты, требующие внимания: %d.',
      'Attributes requiring attention: %d.'),
      [WarnCnt]);
  end
  else
  begin
    Result.Overall := hlGood;
    Result.Summary := Localize('SMART-атрибуты в норме.', 'SMART attributes are normal.');
  end;
end;

function DecodeAtaPowerOnHours(const ARaw: UInt64; const AModel: string;
  out AHours: UInt64; out ANote: string): Boolean;
const
  MAX_HOURS = 500000;
var
  M: string;
  H32, H24, Source: UInt64;
begin
  AHours := ARaw;
  ANote := '';
  Result := True;
  M := UpperCase(Trim(AModel));

  // Intel 520/330 (SandForce) store hours in the low 32 bits
  // (msec24hour32) and firmware 400i/300i adds a constant +894794 h offset.
  if (Pos('INTEL SSDSC2CW', M) = 1) or (Pos('INTEL SSDSC2CT', M) = 1) then
  begin
    H32 := ARaw and $FFFFFFFF;
    if H32 >= 894794 then
      Dec(H32, 894794);
    AHours := H32;
    Exit;
  end;

  // Standard 6-byte little-endian hours.
  if ARaw <= MAX_HOURS then
    Exit;

  // msec24hour32 (other SandForce) or vendor data in the high bytes:
  // the actual hour count is in the low 32 bits.
  H32 := ARaw and $FFFFFFFF;
  if H32 <= MAX_HOURS then
  begin
    AHours := H32;
    Exit;
  end;

  // raw24(raw8): low 24 bits are hours, upper bytes are vendor fields.
  H24 := ARaw and $FFFFFF;
  if (ARaw > $FFFFFF) and (H24 <= MAX_HOURS) then
  begin
    AHours := H24;
    Exit;
  end;

  // Legacy 32-bit minute/half-minute/second counters. If upper bytes carry
  // milliseconds or vendor data, inspect the low 32 bits of the counter.
  if ARaw > $FFFFFFFF then
    Source := H32
  else
    Source := ARaw;
  if (Source > MAX_HOURS) and (Source <= MAX_HOURS * 60) then
  begin
    AHours := Source div 60;
    ANote := Localize('мин.', 'min.');
    Exit;
  end;
  if (Source > MAX_HOURS) and (Source <= MAX_HOURS * 120) then
  begin
    AHours := Source div 120;
    ANote := Localize('полумин.', 'half-min.');
    Exit;
  end;
  if (Source > MAX_HOURS) and (Source <= MAX_HOURS * 3600) then
  begin
    AHours := Source div 3600;
    ANote := Localize('сек.', 'sec.');
    Exit;
  end;

  // No plausible interpretation: keep the raw value, mark it as uncertain.
  AHours := ARaw;
  ANote := '?';
  Result := False;
end;

procedure ApplyAtaSmartQuirks(var AInfo: TSmartInfo; const AModel: string);
var
  I: Integer;
  Hours: UInt64;
  Note: string;
begin
  for I := 0 to High(AInfo.Attributes) do
    if AInfo.Attributes[I].Id = 9 then
    begin
      DecodeAtaPowerOnHours(AInfo.Attributes[I].Raw, AModel, Hours, Note);
      if Note = '' then
        AInfo.Attributes[I].RawDisplay := Format('%d ' + Localize('ч', 'h'), [Hours])
      else
        AInfo.Attributes[I].RawDisplay := Format('%d ' + Localize('ч', 'h') + ' (%s)', [Hours, Note]);
    end;
end;

function NvmeCriticalWarningText(AWarning: Byte): string;
var
  Parts: string;
begin
  Parts := '';
  if (AWarning and $01) <> 0 then
    Parts := Parts + Localize('Недостаточно резервных блоков; ', 'Available spare is low; ');
  if (AWarning and $02) <> 0 then
    Parts := Parts + Localize('Температура выше порога; ', 'Temperature above threshold; ');
  if (AWarning and $04) <> 0 then
    Parts := Parts + Localize('Деградация надёжности NAND; ', 'NAND reliability degraded; ');
  if (AWarning and $08) <> 0 then
    Parts := Parts + Localize('Только чтение; ', 'Read-only mode; ');
  if (AWarning and $10) <> 0 then
    Parts := Parts + Localize('Отказ резервного блока томa; ', 'Volume backup failed; ');
  if (AWarning and $20) <> 0 then
    Parts := Parts + Localize('Перегрев (температурный сенсор); ', 'Overheating (temperature sensor); ');
  if (AWarning and $40) <> 0 then
    Parts := Parts + Localize('Высокая задержка обслуживания; ', 'High service latency; ');
  if Parts = '' then
    Result := Localize('Нет', 'None')
  else
    Result := Parts.TrimRight([' ', ';']);
end;

function ParseNvmeHealthLog(const Buf: TBytes): TNvmeHealth;
var
  TmpKelvin: Integer;
begin
  Result := Default(TNvmeHealth);
  if Length(Buf) < 192 then
  begin
    Result.ErrorMessage := Localize('NVMe SMART log: недостаточно данных',
      'NVMe SMART log: insufficient data');
    Exit;
  end;
  Result.Available := True;
  Result.CriticalWarning := Buf[0];
  TmpKelvin := Integer(Word(Buf[1]) or (Word(Buf[2]) shl 8));
  if TmpKelvin >= 273 then
    Result.TemperatureC := TmpKelvin - 273
  else
    Result.TemperatureC := -1;
  Result.AvailableSpare := Buf[3];
  Result.SpareThreshold := Buf[4];
  Result.PercentageUsed := Buf[5];

  // 128-bit counters: use low 64 bits (sufficient for any realistic drive)
  Result.DataUnitsRead := Le64(Buf, 32);
  Result.DataUnitsWritten := Le64(Buf, 48);
  Result.HostReadCommands := Le64(Buf, 64);
  Result.HostWriteCommands := Le64(Buf, 80);
  Result.ControllerBusyTime := Le64(Buf, 96);
  Result.PowerCycles := Le64(Buf, 112);
  Result.PowerOnHours := Le64(Buf, 128);
  Result.UnsafeShutdowns := Le64(Buf, 144);
  Result.MediaErrors := Le64(Buf, 160);
  Result.ErrorLogEntries := Le64(Buf, 176);
  if Length(Buf) >= 200 then
  begin
    Result.WarningTempTime := Le32(Buf, 192);
    Result.CriticalTempTime := Le32(Buf, 196);
  end;

  if Result.CriticalWarning <> 0 then
  begin
    Result.Overall := hlBad;
    Result.Summary := 'Critical Warning: ' + NvmeCriticalWarningText(Result.CriticalWarning);
  end
  else if (Result.PercentageUsed >= 100) or
    ((Result.SpareThreshold > 0) and (Result.AvailableSpare < Result.SpareThreshold)) or
    (Result.MediaErrors > 0) then
  begin
    Result.Overall := hlWarning;
    Result.Summary := Format(Localize(
      'Использовано ресурса: %d%%, резерв: %d%% (порог %d%%), ошибок медиа: %d.',
      'Life used: %d%%, spare: %d%% (threshold %d%%), media errors: %d.'),
      [Result.PercentageUsed, Result.AvailableSpare, Result.SpareThreshold, Result.MediaErrors]);
  end
  else if Result.PercentageUsed >= 90 then
  begin
    Result.Overall := hlWarning;
    Result.Summary := Format(Localize('Износ %d%% — ресурс подходит к концу.',
      'Wear %d%% — endurance is almost exhausted.'), [Result.PercentageUsed]);
  end
  else
  begin
    Result.Overall := hlGood;
    Result.Summary := Format(Localize(
      'Использовано ресурса: %d%%, резерв: %d%%, критических предупреждений нет.',
      'Life used: %d%%, spare: %d%%, no critical warnings.'),
      [Result.PercentageUsed, Result.AvailableSpare]);
  end;
end;

end.
