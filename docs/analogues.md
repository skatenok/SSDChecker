# Анализ аналогов: утилиты VLO (vlo.name:3000/ssdtool)

Источник: <http://vlo.name:3000/ssdtool/> (автор — Вадим Очкин, VLO), история обновлений — `history.html`.
На странице около 52 инструментов, последние обновления датированы июлем 2026 (SMI flash id 0.569, ASM FW reader 0.211, Phison flash ID 0.845, Maxio NVMe FID 0.382).

## Общие признаки инструментов VLO

- Windows-консольные `.exe` (x86/x64), запуск от имени администратора, работают в том числе из WinPE.
- Формат запуска: `tool <номер_диска>[флаги]`; без параметров печатают список дисков; флаги комбинируются (`2ybw`).
- Результат выводится на экран и дублируется в `*.txt` (часто плюс бинарные дампы `.bin`), в конце — «Press any key» (флаг `y` отключает).
- Штатные операции идут через ATA pass-through / NVMe, а ценная часть (Flash ID, списки дефектов, счётчики стирания, разблокировка) — через **vendor-specific команды** контроллера.
- Исходники закрыты; ценность — в накопленных за 2018–2026 таблицах декодирования NAND и подобранных вендорских командах.

## 1. Идентификация флеш-памяти (ядро коллекции)

| Контроллеры | Утилиты | Что дают |
|---|---|---|
| **Phison** | `phison_flash_id` (S5–S11), `phison_nvme_flash_id2` (E7–E31, S12/S13), `phison_e7_flash_id`, `phison_s12_flash_id`, `phison_usb_pssd_flash_id` (U17/U18) | Flash ID по банкам, модель/прошивка/объём, контроллер, Flash CE/Channel/Interleave/Clk, DRAM/PMIC, PE Cycle Limit, списки дефектов, erase-count, NAND parameter page, SMART; для NVMe — разблокировка E12/E13/E16/E18/E26/E27, телеметрия, HMB; для SATA — сохранение прошивки (`w`) |
| **SMI (Silicon Motion)** | `smi_flash_id` (SATA/PATA/CF/SD), `smi_nvme_flash_id` (SM2260–SM2270, XT-серия, SM2504/2508/8366), `smi_pssd_flash_id` (SM2320), `smi_nvme_drv` | Flash ID, контроллер и признак буфера, Channel/CE/Plane/Die, карты Ch/CE, Fblock/Hblock/Bad/Spare block, телеметрия SM2262/2263XT, SMART, EC/дефекты, ROM mode, сохранение прошивки 2263XT |
| **SandForce** | `sf_info`, `sf_flash_id`, `sf_flash_id_rommode` | Flash ID, сигнатура, HW revision, config string, NAND CE/Page/Block, Max PE, CDU-настройки, manufacturing/grown defect list, panic dump, разблокировка ключами Intel/Toshiba/OWC/Mushkin/Solidata |
| **JMicron / Maxio / Maxiotek** | `jm_id`, `jm_fid`, `maxio_nvme_fid` (MAP1001–MAP1602…) | Firmware ID / Project ID / NAND string из прошивки, тип контроллера, чтение прошивки (`w`), erase-count, SMART, Flash ID по каналам/CE |
| **Realtek** | `rtl_flash_id` (RTS5731/5732/5733/5735), `rtl_nvme_flash_id` (RTS5762–5772) | Flash ID, FwStr, банки, Flash CE Mask, геометрия, MaxPE, fabric/later bad block lists |
| **Marvell** | `mv1120_flash_id`, `mv1160_flash_id`, `repair1120` | Flash ID и ремонт 88NV1120/88NV1160 |
| **Yeestor / Innogrit / Tenafe / Indilinx** | `sg_flash_id`, `innogrit_nvme_flash_id`, `tenafe_nvme_flash_id`, `idx_info` | Flash ID и базовая информация для соответствующих контроллеров |

## 2. Сервисные и ремонтные утилиты

`s11_unlocker`, `repairs10`, `repairs11`, `s9-fixed`, `build-s10-flasher`, `s11-flasher`, `phison_fw_info`, `phison_upd_smart`, `phison_load_cfg_smart_s11`, `sf_cdu_decoder`, `sf_upd_cfg`, `sf_load_cfg`, `sf_pm`, `sf_sata_mode`, `sf_diagkey_reset`, `sf_intel_smart_aa_e8_no_treshold`.

Это уже не диагностика, а низкоуровневое вмешательство: ошибка в командах или прошивке может вывести накопитель из строя (в history самих утилит есть пометки «skip … to prevent halt SSD»).

## 3. Универсальные утилиты

| Утилита | Назначение |
|---|---|
| `nvme-se` | Secure Erase NVMe через Format Unit (User Data / Cryptographic Erase), смена LBA data size (512/4096), поддержка USB-NVMe мостов JMS583, ASM2362/2364, RTL9210 |
| `nvme-hmb` | Информация об HMB-буфере NVMe: preferred/minimum size, включён ли, адрес, число записей |
| `nvme_smart_log` | Периодический лог SMART/телеметрии NVMe (особенно SM2263XT) с записью изменений |
| `ata_ident` + `smd` | Чтение ATA Identify Device и SMART в `id.bin`/`smart.bin`, декодирование SMART (включая Indilinx Barefoot) |
| `trim_info` | Информация о поддержке и состоянии TRIM, включая queued TRIM |
| `rr140209` / `rr200830` (`rab10`, `rafb11`) | Бенчмарк произвольного чтения/записи: очередь до 64, выбор области, блока, выравнивания, сжимаемости; время доступа и скорость |
| `parpg` | Декодер JEDEC/ONFI NAND Parameter Page (ONFI 5.1, JESD230F) |
| `asm_fw_reader`, `jms_fw_reader` | Чтение прошивки USB-мостов ASMedia / JMicron |

## 4. Открытые аналоги и место на рынке

- **`ssd-flash-id`** (Rust, MIT, Linux) — открытый аналог Flash ID-утилит VLO: NVMe (SMI, Realtek, Phison, Maxio, Marvell, Innogrit, Tenafe) и SATA (JMicron/Maxio, SMI, SandForce, Yeestor, Realtek); выводит банки, производителя, техпроцесс, тип ячеек; автоопределение контроллера, `--raw`.
- **Штатные средства**: `smartctl`/`nvme-cli`, CrystalDiskInfo, фирменные SSD Toolbox — закрывают здоровье и общие операции, но не дают Flash ID и списков дефектов NAND.
- **Форумные сборки** (usbdev.ru и т.п.) — в основном старые версии/переупаковки инструментов VLO.
- **`psychite`** (Python, MIT) — открытые исследования VUC-команд Phison S11 (Flash ID, system info, блокировки).

## 5. Выводы, положенные в основу SSD Checker

1. Разделить функциональность на три уровня:
   - стандартный (ATA Identify/SMART, NVMe SMART/Health, TRIM, HMB, Secure Erase, бенчмарк);
   - диагностический (Flash ID и декодирование NAND);
   - сервисный (прошивка, разблокировка) — повышенный риск.
2. Flash ID-ядро должно быть табличным: доступ к устройству → определение контроллера → чтение FID → декодирование по открытой базе → отчёт.
3. Подводные камни: права администратора, зависимость от драйверов/мостов, vendor-команды могут подвешивать диск, антивирусы реагируют на доступ к raw-дискам.
4. Ниша нового инструмента: нативный Windows-инструмент с современным UI, открытой базой декодирования, безопасным режимом по умолчанию (read-only), единым отчётом (здоровье + реальный NAND + ресурс + дефекты).
5. MVP: Identify + SMART, TRIM, HMB, безопасный бенчмарк, Secure Erase с подтверждением, отчёты; Flash ID — для массовых семейств SMI, Phison, Maxio.
