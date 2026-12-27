**English** | [Русский](README.ru.md)

# SSD Checker

SSD Checker is a native Windows x64 diagnostic utility built with **Delphi 13 (VCL)**. It provides a single interface for inspecting SSDs, HDDs, USB flash drives, and memory cards:

- drive overview with USB passport data (VID/PID, speed, SCSI INQUIRY/VPD, and controller hints);
- ATA SMART and NVMe SMART/Health monitoring with detailed explanations for every parameter;
- TRIM and HMB checks;
- Flash ID reading and NAND decoding for supported controllers;
- safe random I/O benchmark (raw read or temporary file);
- h2testw-like full-volume write and verification test;
- HTML, JSON, and Markdown reports;
- Russian / English interface, dark / light theme, copyable tables and text blocks;
- console companion `ssdchecker_cli.exe`.

## Features

- **Drive list** with automatic classification of drives as SSD, HDD, USB flash drive (`Flash`), or SD card / card reader (`SD card`), and the `SSD | Flash | HDD | ALL` filter. Both flash drives and memory cards are grouped under `Flash`.
- **Overview** — model, firmware, serial number, interface, capacity, sector size, controller, health summary, form factor, command queue, TRIM/HMB state, and USB passport details (VID/PID, vendor, USB speed, USB device, SCSI INQUIRY, SCSI VPD pages, guessed USB controller).
- **SMART** — ATA SMART attributes for SATA drives and the NVMe SMART/Health log for NVMe drives. Click any row to display a detailed description in the bottom panel. Error attributes explain the likely cause, possible consequences, and what to check.
- **NAND Flash** — Flash ID and NAND decoding for supported controllers, with bank-by-bank output and an optional manual controller-family selection.
- **Tools** — TRIM check, HMB check, random I/O benchmark, and NVMe Secure Erase (Format NVM) with double confirmation.
- **Volume Check** — writes files to free space in the selected folder, then reads and verifies them, similar to `h2testw`. Supports a size limit, preserves the existing partition structure, splits files automatically for FAT32/FAT16, shows an interactive speed chart, and allows saving the chart as PNG. The default target folder is `<volume root>\temp_test_disk`.
- **Report** — saves the current drive snapshot as HTML, JSON, or Markdown.
- **Interface** — Russian / English switch (`RU | EN`), theme switch, high-DPI support, resizable columns, and copy commands in tables and text areas. The default language follows the Windows UI language; a manual choice is remembered for the current user.
- **Diagnostics** — raw command dumps are stored per day and per drive under `diag\YYYY-MM-DD\<disk>\` next to the executable. Existing day folders are never deleted automatically.

## Requirements

- Windows 10/11 x64.
- Administrator rights are required for ATA pass-through, SCSI pass-through, NVMe vendor commands, SMART, TRIM, HMB, Flash ID, Secure Erase, and raw disk access. Without elevation the application still starts, but some data is unavailable.
- Some USB flash drives and card readers do not expose SMART or Flash ID commands; use the volume test to verify their actual capacity.

## Build from source

Requirements:

- Delphi 13 or newer (tested with Delphi 13.2) with VCL styles `Windows11_Modern_Dark.vsf` and `Windows11_Modern_Light.vsf`.

```powershell
.\build.ps1
```

Build outputs go to `bin\`:

```text
SSD_Checker.exe
ssdchecker_cli.exe
ssdchecker.ico
data\nand_db.json
styles\Windows11_Modern_Dark.vsf
styles\Windows11_Modern_Light.vsf
```

Run the unit test suite:

```powershell
.\bin\ssd_tests.exe
```

## Usage

### GUI

```powershell
.\bin\SSD_Checker.exe
```

Optional launch flags:

- `/drive=<N>` — preselect a drive by its PhysicalDrive number;
- `/tab=<N>` — open a specific tab;
- `/noupdate` — skip the automatic update check on startup.

The **Updates** button in the header checks GitHub Releases manually. To disable the automatic check on startup, pass `/noupdate`.

### CLI

```powershell
.\bin\ssdchecker_cli.exe list
.\bin\ssdchecker_cli.exe info 0
.\bin\ssdchecker_cli.exe smart 0
.\bin\ssdchecker_cli.exe trim 0
.\bin\ssdchecker_cli.exe hmb 0
.\bin\ssdchecker_cli.exe flash 0
.\bin\ssdchecker_cli.exe bench 0 --mode=read --seconds=5 --block=4096 --queue=4
.\bin\ssdchecker_cli.exe report 0 report.html
.\bin\ssdchecker_cli.exe erase 0 --kind=user --confirm=ERASE
```

`<N>` is the PhysicalDrive number shown by `list`. The `erase` command is irreversible and requires the explicit `--confirm=ERASE` flag.

## Auto-update

Updates are published through GitHub Releases at <https://github.com/skatenok/SSDChecker>. The application checks for a new release on startup and from the **Updates** button. If GitHub is unreachable, public mirrors `gh-proxy.com` and `gh-proxy.org` are used. For automatic installation, the release must include the setup executable `SSDChecker-Setup-<version>.exe`; the application downloads it, launches the installer in silent mode, and restarts.

## Portable package

```text
SSD_Checker.exe
ssdchecker_cli.exe
ssdchecker.ico
data\nand_db.json
styles\Windows11_Modern_Dark.vsf
styles\Windows11_Modern_Light.vsf
```

## Build a release

```powershell
.\tools\make_release.ps1 -Version 1.2.0
```

The script runs `build.ps1`, creates the portable archive `dist\SSDChecker-1.2.0-win64.zip`, and, if Inno Setup 6 (`ISCC.exe`) is installed, builds the installer `dist\SSDChecker-Setup-1.2.0.exe` using `installer\SSDChecker.iss`. Upload the files from `dist\` to a GitHub Release with the version tag, for example `v1.2.0`.

## Limitations

- Flash ID support: NVMe — SMI, Phison, Maxio, Realtek, Marvell, Innogrit, Tenafe; SATA — SMI, Maxio/JMicron, Phison S11, Phison S17, Yeestor, Realtek, SandForce. Proprietary WD/SanDisk and Samsung controllers are not supported; VID/SSVID and the list of supported families are shown instead.
- Phison S17 (firmware `SH...`): normal scanning and full diagnostics are read-only and do not unlock the controller. Unlocking for Flash ID is performed only by the **Read Flash ID** button after two separate confirmations; this sends engineering ATA/VUC commands (C4/C5/C6) that change the controller state.
- Secure Erase is implemented only for NVMe (Format NVM) with double confirmation. SATA Secure Erase/Sanitize is not implemented.
- Vendor-specific Flash ID commands are executed at your own risk; some firmware versions may fail or behave differently.
- Volume Check writes large temporary files and consumes free space. Make sure important data is backed up and enough free space remains.
- Diagnostic dumps are stored by day and drive under `diag\YYYY-MM-DD\<disk>\` next to the executable; old day folders are never removed.

## Acknowledgements and sources

- Vendor command sequences and part of the NAND decoding tables were researched from **VLO** tools (<http://vlo.name:3000/ssdtool/>), in particular `sf_info`, `sf_flash_id`, and `smi_flash_id_ata`.
- NAND decoding tables and some protocols were ported from the open-source **ssd-flash-id** project (MIT, <https://github.com/pseudolabel/ssd-flash-id>), based on VLO research.
- Phison S11 VUC commands and some system information come from the **psychite** project (MIT, <https://github.com/trulycrisp/psychite>).
- The Phison S17 unlock protocol and key tables were researched from the **VLO** utility `phison_nvme_flash_id4p.dll`; VLO binaries are not included or redistributed.
- NVMe and ATA/SAT specifications.

See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for third-party notices.

## Disclaimer

This is an independent project. SSD names and trademarks belong to their respective owners. Diagnostic commands are used at your own risk. The project is not affiliated with or endorsed by VLO, SSD/controller/NAND manufacturers. Secure Erase permanently destroys data. The software is provided “as is”, without any warranty.
