# SSD Checker

Нативная Windows-утилита на **Delphi (VCL, x64)** для диагностики SSD:

- обзор накопителя, состояние и общая сводка;
- SMART/Health для SATA (ATA SMART-атрибуты) и NVMe (SMART/Health Log);
- проверка TRIM и HMB;
- чтение и расшифровка Flash ID (NAND) для поддерживаемых SATA/NVMe контроллеров;
- безопасный бенчмарк случайного ввода-вывода (чтение с диска или временный файл);
- отчёты в HTML, JSON и Markdown;
- тёмная и светлая темы (по умолчанию — системная), фильтр списка SSD/HDD/ALL, копирование из таблиц и текстовых блоков;
- консольная версия `ssdchecker_cli.exe`.

## Требования

- Windows 10/11 x64.
- Для чтения SMART, TRIM, Flash ID и других ATA/NVMe-команд нужны права администратора. Без них приложение запускается, но часть данных недоступна.

## Сборка из исходников

Требуется установленный Delphi 13 версия и выше  с VCL-стилями `Windows11_Modern_Dark.vsf` / `Windows11_Modern_Light.vsf`.

```powershell
.\build.ps1
```

Результат — в `bin\`: `SSD_Checker.exe`, `ssdchecker_cli.exe`, `data\nand_db.json`, `styles\`.

## Запуск

```powershell
.\bin\SSD_Checker.exe
```

Кнопка **Обновления** в заголовке проверяет новые релизы вручную; при запуске программа также проверяет обновления автоматически (флаг `/noupdate` отключает автопроверку).

Обновления берутся из GitHub Releases репозитория <https://github.com/skatenok/SSDChecker>. При недоступности GitHub используются зеркала `gh-proxy.com`, `gh-proxy.org`, `v6.gh-proxy.com`. Для автообновления в релизе должен быть приложен установщик `SSDChecker-Setup-<версия>.exe`; программа скачивает его, запускает установщик в тихом режиме и перезапускается.

CLI:

```powershell
.\bin\ssdchecker_cli.exe list
.\bin\ssdchecker_cli.exe info 0
.\bin\ssdchecker_cli.exe smart 0
.\bin\ssdchecker_cli.exe trim 0
.\bin\ssdchecker_cli.exe hmb 0
.\bin\ssdchecker_cli.exe flash 0
.\bin\ssdchecker_cli.exe bench 0
.\bin\ssdchecker_cli.exe report 0
```

## Состав portable-сборки

```text
SSD_Checker.exe
ssdchecker_cli.exe
ssdchecker.ico
data\nand_db.json
styles\Windows11_Modern_Dark.vsf
styles\Windows11_Modern_Light.vsf
```

Каталог `diag\` создаётся автоматически при необходимости; в поставку его включать не нужно.

## Сборка релиза

```powershell
.\tools\make_release.ps1 -Version 1.1.2
```

Скрипт собирает проект (`build.ps1`), формирует portable-ZIP `dist\SSDChecker-1.1.2-win64.zip` и, если установлен Inno Setup 6 (`ISCC.exe`), установщик `dist\SSDChecker-Setup-1.1.2.exe` по сценарию `installer\SSDChecker.iss`. Готовые файлы из `dist\` загружаются в GitHub Releases (тег версии, например `v1.1.2`).

## Ограничения

- Flash ID: NVMe — SMI, Phison, Maxio, Realtek, Marvell, Innogrit, Tenafe; SATA — SMI, Maxio/JMicron, Phison S11, Yeestor, Realtek, SandForce. Проприетарные контроллеры WD/SanDisk и Samsung не поддерживаются; выводится VID/SSVID и список поддерживаемых семейств.
- Secure Erase реализован только для NVMe (Format NVM) с двойным подтверждением; SATA Secure Erase/Sanitize не реализован.
- Vendor-specific команды Flash ID выполняются на свой риск; на отдельных прошивках возможны отказы или особенности поведения.
- Диагностические дампы команд сохраняются в `diag\` рядом с exe.

## Благодарности и источники

- Последовательности вендорских команд и часть таблиц расшифровки NAND исследованы по утилитам **VLO** (<http://vlo.name:3000/ssdtool/>), в частности `sf_info`, `sf_flash_id`, `smi_flash_id_ata`.
- Таблицы декодирования NAND и часть протоколов портированы из открытого проекта **ssd-flash-id** (MIT, <https://github.com/pseudolabel/ssd-flash-id>), основанного на исследованиях VLO.
- VUC-команды Phison S11 и часть system info — из проекта **psychite** (MIT, <https://github.com/trulycrisp/psychite>).
- Спецификации NVMe и ATA/SAT.

## Дисклеймер

Проект независимый, названия SSD и товарные знаки принадлежат их владельцам, использование диагностических команд выполняется на свой риск. Проект не связан с VLO, производителями SSD, контроллеров или NAND-памяти и не одобрен ими. Secure Erase необратимо уничтожает данные. Программа поставляется «как есть», без каких-либо гарантий.
