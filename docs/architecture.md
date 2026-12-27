# Архитектура SSD Checker

## Слои

```text
src/
  app/        VCL-интерфейс (SSD_Checker.dpr, SSD.MainForm.pas)
  cli/        консольный интерфейс (ssdchecker_cli.dpr)
  core/       платформенно-независимая логика
    SSD.Types.pas      общие типы данных
    SSD.Utils.pas      форматирование, hex, UTF-8 файлы, поиск data-файлов
    SSD.NandDb.pas     загрузка data/nand_db.json и декодирование Flash ID
    SSD.Smart.pas      парсеры ATA IDENTIFY, ATA SMART, NVMe SMART/Health
    SSD.Benchmark.pas  random I/O бенчмарк (raw read / файл)
    SSD.Service.pas    сборка снимка накопителя, сводки и таблиц для UI
    SSD.Report.pas     экспорт отчётов HTML / JSON / Markdown
  platform/   доступ к «железу» Windows
    SSD.WinApi.pas     IOCTL, структуры ATA/SCSI/NVMe
    SSD.Platform.pas   TStorageDevice: перечисление дисков, pass-through, NVMe
  flashid/    чтение Flash ID
    SSD.FlashId.Common.pas
    SSD.FlashId.Nvme.pas   SMI, Phison, Maxio (NVMe)
    SSD.FlashId.Sata.pas   SMI, Maxio/JMicron (MAS0902/MAS1102), Phison S11 VUC
    SSD.FlashId.pas        выбор ридера, декодирование через NAND DB
data/
  nand_db.json  открытая база декодирования NAND (правится без пересборки)
```

Ключевой принцип: **весь низкоуровневый доступ изолирован в `platform/`**. Ядро и UI работают только с `TStorageDevice` и структурами из `SSD.Types`, поэтому:

- логика декодирования и отчётов тестируется без реального диска (см. `tests/ssd_tests.dpr`);
- при необходимости платформенный слой можно заменить (например, на Linux-бэкенд с ioctl), не трогая UI и базу;
- вендорские ридеры получают уже открытый `TStorageDevice` и возвращают только сырые 8-байтовые Flash ID, а декодирование выполняет единый `TNandDatabase`.

## Поток данных

```text
GUI / CLI
   │  TCollectOptions (Flash, TRIM, HMB, force controller)
   ▼
SSD.Service.CollectSnapshot
   ├─ TStorageDevice.ReadNvmeIdentify / ReadAtaIdentify   → модель, прошивка, серийник
   ├─ ReadNvmeHealth / ReadAtaSmart                        → здоровье
   ├─ ReadTrimInfo / ReadNvmeHmb                           → TRIM, HMB
   └─ TFlashIdReader.Read                                  → Flash ID (сырые банки)
            └─ TNandDatabase.Decode(8 байт)                → производитель, техпроцесс,
                                                             тип ячеек, размер страницы
   ▼
TDriveSnapshot ──► SSD.Report (HTML/JSON/MD)
               └─► SSD.Service.BuildOverviewKV / BuildSummaryText (GUI, CLI)
```

## Доступ к оборудованию (Windows)

| Операция | Механизм |
|---|---|
| Перечисление накопителей | `CreateFile(\\.\PhysicalDriveN, 0)` + `IOCTL_STORAGE_QUERY_PROPERTY` (StorageDeviceProperty), `IOCTL_DISK_GET_LENGTH_INFO`, `IOCTL_DISK_GET_DRIVE_GEOMETRY_EX`, StorageDeviceSeekPenaltyProperty |
| ATA IDENTIFY / SMART / вендорские ATA-команды SMI и Maxio | `IOCTL_ATA_PASS_THROUGH_DIRECT` |
| Phison S11 VUC (system info 0x13, flash ID 0x15) | `IOCTL_SCSI_PASS_THROUGH_DIRECT` с CDB ATA PASS-THROUGH(16) |
| NVMe Identify, SMART/Health log, HMB Get Features | `IOCTL_STORAGE_QUERY_PROPERTY` с `StorageAdapter/DeviceProtocolSpecificProperty` |
| NVMe вендорские admin-команды (SMI 0xC2, Phison 0xD2, Maxio 0xC1/C2) | `IOCTL_STORAGE_PROTOCOL_COMMAND` (`STORAGE_PROTOCOL_COMMAND`) |
| Secure Erase NVMe (Format NVM, opcode 0x80) | `IOCTL_STORAGE_PROTOCOL_COMMAND`, NSID=FFFFFFFFh, SES=1 (user) / 2 (crypto) |
| TRIM | `StorageDeviceTrimProperty` + ATA Identify word 169 bit 0 / NVMe Identify ONCS bit 2 |
| Бенчмарк | `CreateFile` + `ReadFile`/`WriteFile` с `OVERLAPPED`-смещением, `FILE_FLAG_NO_BUFFERING`, выровненные буферы 4096; очередь = пул потоков |

### Права доступа

- Перечисление дисков, NVMe Identify/SMART/Health/TRIM/HMB и файловый бенчмарк работают **без администратора** (проверено на Windows 11).
- ATA pass-through, SCSI pass-through, NVMe vendor-команды (Flash ID), чтение raw-диска и Secure Erase требуют запуска от имени администратора. Без прав программа не падает, а показывает понятное сообщение «Отказано в доступе… (код 5)».

## Безопасность по умолчанию

- Диагностика только читает данные; по умолчанию бенчмарк — **чтение с диска** (read-only).
- Файловый бенчмарк создаёт собственный временный файл в `%TEMP%` (или выбранной папке) и удаляет его после теста; чужие файлы не перезаписываются.
- Secure Erase:
  - только для NVMe;
  - двойное подтверждение: выбор типа операции и ввод слова `ERASE`;
  - в CLI требуется явный флаг `--confirm=ERASE`.
- Phison S11: читаются только VUC 0x13 (system info) и 0x15 (Flash ID All). Разблокировка VUC (перевод в engineering mode, unlock-последовательность) намеренно не выполняется; для заблокированных дисков выводится сообщение с режимом и ключом.
- SMI SATA: читаются SMART-FID и magic LBA (0xAA/0x55AA) — только чтение.

## Поддерживаемые контроллеры Flash ID (MVP)

| Интерфейс | Семейство | Команды |
|---|---|---|
| NVMe | Silicon Motion SM22xx/SM25xx/SM83xx | vendor admin 0xC2 (cdw10=0x200, cdw12=0x40, cdw13=1), 2 КБ |
| NVMe | Phison E7–E31 | vendor admin 0xD2 (system info 4 КБ с CRC16-CDMA в CDW15, затем fallback по банкам) |
| NVMe | Maxio MAP1xxx | vendor admin 0xC1/0xC2 (bulk FID + по каналам/CE) |
| SATA | Silicon Motion SM2246/SM2256/SM2258/SM2259/SM2259XT2/SM2259XT3 | magic-LBA `0x00AA → 0xAA00 → 0x0055 → 0x5500 → 0x55AA` (READ SECTORS 0x20, Device 0xE0) → vendor mailbox: WRITE SECTORS 0x30 (LBA 0x000789, data F0 04 + ISP page, Count=1) → READ SECTORS 0x55AA → Flash ID 8 байт по смещению 0xF0. Дополнительно: vendor-SMART 0xB0 (Features=1 → Features=0, LBA 0x004FC2) и fallback 0xAA/0x55AA |
| SATA | Maxio/JMicron MAS0902/MAS1102 | ATA vendor 0x88/0x86 (FID/каналы), unlock SET FEATURES |
| NVMe | Realtek RTS5762/63, RTS5765/66/72 | unlock 0xFC (cdw13=0x0050FFFF), FID 0xFA (V1: cdw13=0x00410000; V2: cdw12=0xAFF03860, cdw13=0x00010001) |
| NVMe | Marvell 88NV1160/1140 | info 0xFE (cdw15=0xA1), запрос 0xFD (cdw14=0x6299, cdw15=0x50), чтение 0xFE |
| NVMe | Innogrit IG5208/5216/5220/5236/5266 | vendor 0xF2 (GRIT/INNO magic), FID по DID |
| NVMe | Tenafe TC2200/TC2201 | конфиг 0xC1, чтение 0xC2 |
| SATA | Yeestor/SiliconGo | READ DMA (0xC8) с magic LBA 0x55/0x00/0xAA |
| SATA | Realtek RTS5732/5733/5735 | 48-bit ATA: 0xFC (prefix), 0xFA (FID / FID2) |
| SATA | SandForce SF-1xxx/2xxx | SMART magic WRITE LOG 0xE0 (`[1]=0xC0`) → READ LOG 0xE0/0xE1/0xE0 → при `lock` AES-128-CBC unlock (ключ по CID1/CID2) → WRITE LOG 0xE0 → повторный magic → WRITE LOG 0xE0 (`[0]=0x34,[1]=0xC0`) → READ LOG 0xE1 (Flash CE + 32×8 байт банков) |
| SATA | Phison PS3111 (S11) | VUC 0x13 (system info), 0x15 (Flash ID All) через SCSI ATA PASS-THROUGH(16) |

Определение семейства NVMe: по префиксам прошивки (`2263ROM:`, `REALTEK_RL…`), модели, VID/SSVID (`0x2646`, `0x10EC`, `0x1987`, `0x1E4B`), затем безопасные пробы Phison/Maxio/Marvell/Innogrit. Для SATA при авторежиме последовательно пробуются SMI → Maxio → Phison S11 → Yeestor → Realtek → SandForce, затем fallback из ATA IDENTIFY (байты 0x127–0x12E).

## База NAND (`data/nand_db.json`)

- `manufacturers` — JEDEC ID → производитель (Micron, Intel, Spectek, Samsung, SK Hynix, Toshiba/Kioxia, SanDisk, YMTC, …).
- `pattern_groups` — таблицы шаблонов (Micron/Intel/Spectek, YMTC): смещение, длина, hex-шаблон → техпроцесс/поколение.
- `toshiba_sandisk_tech`, `hynix_tech`, `samsung_tech_rtl`, `samsung_tech_smi_extra` — таблицы для byte[5] Flash ID.
- Правила типа ячеек и размера страницы зашиты в `SSD.NandDb.pas` (портированы из `ssd-flash-id`, MIT).
- База загружается из `data\nand_db.json` рядом с exe (или из текущего каталога / соседней папки); при отсутствии файла программа работает, но Flash ID не расшифровывается.

## Ограничения текущей версии

- Только Windows x64 (Delphi 13.2, VCL).
- Flash ID: NVMe — SMI, Phison, Maxio, Realtek, Marvell, Innogrit, Tenafe; SATA — SMI, Maxio, Phison S11, Yeestor, Realtek, SandForce + fallback из ATA IDENTIFY. Контроллеры без открытых команд (собственные NVMe-контроллеры WD/SanDisk, Samsung, а также часть noname-решений) не поддерживаются: выводится сообщение с VID/SSVID и списком поддерживаемых семейств.
- SMI SATA: восстановлена ветка VLO `smi_flash_id_ata.exe` для SM2258/SM2259 (включая XT/XT2/XT3). Последовательность: чтение `0x55AA`, затем 5 magic-LBA чтений (`0x00AA → 0xAA00 → 0x0055 → 0x5500 → 0x55AA`; ответ `0x55AA` — страница `ISP/`, где по смещению `0x2E` лежит строка контроллера, например `SM2259XA` → SM2259XT2), затем vendor mailbox: `WRITE SECTORS` (`0x30`) на LBA `0x789` с данными `F0 04` + остаток `ISP/`-страницы (Count=1, Device=0xE0) и чтение `0x55AA`, в ответе которого 8-байтовый Flash ID лежит по смещению `0xF0`. Запись mailbox перебирает транспорты: SCSI ATA PASS-THROUGH(16) `PIO_OUT` (DIRECT, затем буферизованный `IOCTL_SCSI_PASS_THROUGH`), затем буферизованный `IOCTL_ATA_PASS_THROUGH`; дополнительно пробуется payload `F0 04` + нули. Это закрывает случаи, когда `IOCTL_SCSI_PASS_THROUGH_DIRECT` возвращает `Incorrect function` (1), а буферизованный ATA data-out молча игнорируется драйвером. Старый путь vendor-SMART `0xB0` (`Features=1` → `Features=0`) и magic LBA оставлены как fallback. Проверено на Crucial BX500 2 ТБ (SM2259XT2): `Micron 176L(N48R) QLC`.
- SandForce SF-1xxx/2xxx (включая Intel 520, SF-2281): прямой READ LOG 0xE0/0xE1 на залоченном диске возвращает пустой сектор, поэтому выполняется handshake из `sf_flash_id`/`sf_info` (VLO): 1) SMART WRITE LOG (`0xB0`, Features `0xD6`, Count 1, LBA `0x4FC2E0`) 512-байтного нулевого сектора с `[1]=0xC0`; 2) READ LOG (`0xB0`, Features `0xD5`) 0xE0, 0xE1, 0xE0. В журнале 0xE1: `+0x04` — признак разблокировки, `+0x08` — CID1 (Word), `+0x0C` — CID2 (Word), `+0x10` — строка сигнатуры, `+0x100..0x1FF` — challenge. Если `+0x04 = 0`, формируется 512-байтный пакет: первые 256 байт обнуляются, `[0]=0x01,[1]=0xC0,[2]=0x01`, а challenge шифруется AES-128-CBC (IV `FA8D465483C6EDD8375A9DC13E691B04`) с ключом по CID1: 180 — Intel (`Suzy&RichBergin `), 116 — Toshiba, 132/CID2=0x0EFF — Solidata, 154/CID2=0x047F — Mushkin, 154/CID2=0x0494 — OWC, иначе default (`0B3F5E6C6FE14A5E8434156F72EEB95A`). Пакет пишется в лог 0xE0, затем повторяется magic WRITE LOG и чтение 0xE0/0xE1/0xE0; успех — `+0x04 != 0`. 3) Для Flash ID пишется нулевой сектор с `[0]=0x34,[1]=0xC0`, читается журнал 0xE1: байт 0 — Flash CE, далее 32 записи по 8 байт (запись с `record[0] != 0` — валидный Flash ID банка). Имя контроллера берётся из журнала 0xE1: байт `+0x2B` кодирует серию (0x00 — SF-1000, 0x26 — SF-2000, 0x36 — SF-3700, 0x46 — SF-3500, 0x56 — SF-4500), HW Revision собирается из байтов `+0x28..+0x2B` (для Intel 520: `SandForce SF-2000 (HW Rev 200026BB)`). Реализация AES-128 в `src/core/SSD.Crypto.Aes.pas`, проверена тестовыми векторами FIPS-197 и эталонным CBC-вектором из `sf_info.exe`. Проверено на Intel 520 120 ГБ (прошивка 400i): разблокировка Intel-ключом проходит, определяются 16 банков Flash ID; дампы `sf_log_e1_initial.bin`, `sf_unlock.bin`, `sf_log_e1_unlocked.bin`, `sf_fid.bin` сохраняются в `bin\diag\`. Точный SKU чипа (например, SF-2281) прошивка не отдаёт — доступны только серия SF-2000 и HW Revision.
- Диагностические дампы ответов SATA-команд автоматически сохраняются в `bin\diag\` (`smi_magic.bin`, `smi_mail.bin`, `smi_fidpage.bin`, `ata_identify.bin`, `ata_smart.bin` и др.); при `SSDCHECKER_DEBUG=1` в сообщения об ошибках SMI добавляются первые байты ответов.
- ATA-команды выполняются через буферизованный `IOCTL_ATA_PASS_THROUGH`, SCSI ATA PASS-THROUGH(16) (`IOCTL_SCSI_PASS_THROUGH_DIRECT` с fallback на буферизованный `IOCTL_SCSI_PASS_THROUGH`) или `IOCTL_ATA_PASS_THROUGH_DIRECT` с page-aligned буфером (автоперебор, чтобы обходить ошибки `ERROR_NOT_ENOUGH_MEMORY` / `Incorrect function` на разных SATA-драйверах и USB-мостах).
- Secure Erase для SATA (ATA Secure Erase / Sanitize) не реализован.
- Разблокировка Phison S11 VUC, работа с мостами USB-NVMe (JMS583/ASM2362/RTL9210) не проверялись; запросы идут через стандартный `\\.\PhysicalDriveN`.
- Телеметрия и списки дефектов/EC производителей (как в утилитах VLO) не входят в MVP.
- Вендорские последовательности Flash ID реализованы по открытым исследованиям (`ssd-flash-id`, `psychite`); на машине разработки не было накопителей SMI/Phison/Maxio/Realtek/Innogrit и т.д. для живого теста, проверены парсеры, база, NVMe-часть, отчёты и бенчмарк.
- Secure Erase реализован по спецификации NVMe, но в тестах не запускался (операция необратимо уничтожает данные).
- Интерфейс: Per-Monitor V2 DPI awareness с ручным масштабированием дерева контролов (координаты и шрифты) от 96 DPI; длинные сообщения в окнах вывода переносятся по словам.

## План развития

1. Телеметрия и списки дефектов/EC для SMI/Phison/Maxio.
2. Полная последовательность SMI SATA Flash ID (как в VLO smi_flash_id) и поддержка собственных контроллеров WD/Samsung (по мере появления открытых данных).
3. Разблокировка Phison S11 и поддержка USB-мостов.
4. ATA Secure Erase / Sanitize, самотесты SMART.
5. Сравнение отчётов «до/после», история замеров.
6. Опционально — Linux-бэкенд платформенного слоя.
