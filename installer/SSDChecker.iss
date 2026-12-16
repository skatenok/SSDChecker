; Inno Setup script for SSD Checker (GitHub Releases installer)
; Build via tools\make_release.ps1 or:
;   iscc /DMyAppVersion=1.1.2 /DMyAppVersion4=1.1.2.0 /DSourceDir=<staging> /DOutputDir=<dist> installer\SSDChecker.iss

#ifndef MyAppVersion
  #define MyAppVersion "1.1.2"
#endif

#ifndef MyAppVersion4
  #define MyAppVersion4 "1.1.2.0"
#endif

#ifndef SourceDir
  #define SourceDir "..\bin"
#endif

#ifndef OutputDir
  #define OutputDir "..\dist"
#endif

[Setup]
AppId={{7F2B9C74-5D61-4E0B-9A58-2D8C4A1E6F30}
AppMutex=SSDCheckerAppMutex
AppName=SSD Checker
AppVersion={#MyAppVersion}
AppVerName=SSD Checker {#MyAppVersion}
AppPublisher=skatenok
AppPublisherURL=https://github.com/skatenok
AppSupportURL=https://github.com/skatenok/SSDChecker
AppUpdatesURL=https://github.com/skatenok/SSDChecker/releases
DefaultDirName={autopf}\SSD Checker
DefaultGroupName=SSD Checker
DisableProgramGroupPage=yes
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir={#OutputDir}
OutputBaseFilename=SSDChecker-Setup-{#MyAppVersion}
SetupIconFile={#SourceDir}\ssdchecker.ico
UninstallDisplayIcon={app}\SSD_Checker.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
VersionInfoVersion={#MyAppVersion4}
VersionInfoDescription=SSD Checker Setup
VersionInfoProductName=SSD Checker
VersionInfoProductVersion={#MyAppVersion4}
VersionInfoCompany=skatenok

[Languages]
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"

[Types]
Name: "full"; Description: "Полная установка"
Name: "compact"; Description: "Только графическая версия"
Name: "custom"; Description: "Выборочная установка"; Flags: iscustom

[Components]
Name: "cli"; Description: "Консольная версия (ssdchecker_cli.exe)"; Types: full

[Tasks]
Name: "desktopicon"; Description: "Создать ярлык на рабочем столе"; GroupDescription: "Дополнительно:"; Flags: unchecked

[Files]
Source: "{#SourceDir}\SSD_Checker.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#SourceDir}\ssdchecker_cli.exe"; DestDir: "{app}"; Components: cli; Flags: ignoreversion
Source: "{#SourceDir}\ssdchecker.ico"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#SourceDir}\data\nand_db.json"; DestDir: "{app}\data"; Flags: ignoreversion
Source: "{#SourceDir}\styles\Windows11_Modern_Dark.vsf"; DestDir: "{app}\styles"; Flags: ignoreversion
Source: "{#SourceDir}\styles\Windows11_Modern_Light.vsf"; DestDir: "{app}\styles"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\SSD Checker"; Filename: "{app}\SSD_Checker.exe"; IconFilename: "{app}\ssdchecker.ico"; WorkingDir: "{app}"
Name: "{autodesktop}\SSD Checker"; Filename: "{app}\SSD_Checker.exe"; IconFilename: "{app}\ssdchecker.ico"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\SSD_Checker.exe"; Description: "Запустить SSD Checker"; Flags: nowait postinstall runasoriginaluser

[UninstallDelete]
Type: filesandordirs; Name: "{app}\diag"
