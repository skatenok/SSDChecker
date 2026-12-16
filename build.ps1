param(
    [switch]$NoTests
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$rsvars = 'C:\Program Files (x86)\Embarcadero\Studio\37.0\bin\rsvars.bat'
if (-not (Test-Path $rsvars)) {
    $found = Get-ChildItem 'C:\Program Files (x86)\Embarcadero\Studio' -Filter 'rsvars.bat' -Recurse -Depth 2 -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($found) { $rsvars = $found.FullName } else { throw 'rsvars.bat not found. Install RAD Studio / Delphi 13 first.' }
}
$bdsDir = Split-Path (Split-Path $rsvars -Parent) -Parent
$styleDir = Join-Path $bdsDir 'Redist\styles\vcl'

# Normalize source encoding: Delphi expects UTF-8 with BOM for non-ASCII literals
Get-ChildItem $root -Recurse -Include *.pas,*.dpr | Where-Object { $_.FullName -notmatch '\\(bin|obj|\.git)\\' } | ForEach-Object {
    $bytes = [IO.File]::ReadAllBytes($_.FullName)
    $text = [Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xFEFF)
    [IO.File]::WriteAllText($_.FullName, $text, (New-Object System.Text.UTF8Encoding($true)))
}

$out = Join-Path $root 'bin'
New-Item -ItemType Directory -Force -Path $out, (Join-Path $out 'data'), (Join-Path $out 'styles') | Out-Null
Copy-Item (Join-Path $root 'data\nand_db.json') (Join-Path $out 'data\nand_db.json') -Force
if (Test-Path (Join-Path $root 'assets\ssdchecker.ico')) {
    Copy-Item (Join-Path $root 'assets\ssdchecker.ico') (Join-Path $out 'ssdchecker.ico') -Force
}
foreach ($styleName in @('Windows11_Modern_Dark.vsf', 'Windows11_Modern_Light.vsf')) {
    $styleSrc = Join-Path $styleDir $styleName
    if (Test-Path $styleSrc) {
        Copy-Item $styleSrc (Join-Path $out ('styles\' + $styleName)) -Force
    } else {
        Write-Warning "VCL style not found: $styleSrc"
    }
}

$unitPath = "$root\src\core;$root\src\platform;$root\src\flashid;$root\src\app;$root\src\cli"
$opts = "-U`"$unitPath`" -E`"$out`" -NU`"$out`" -NSSystem;Vcl;Winapi;Data;Xml`" -B"

$projects = @(
    @{ Dir = (Join-Path $root 'src\cli'); Dpr = 'ssdchecker_cli.dpr' },
    @{ Dir = (Join-Path $root 'src\app'); Dpr = 'SSD_Checker.dpr' }
)
if (-not $NoTests -and (Test-Path (Join-Path $root 'tests\ssd_tests.dpr'))) {
    $projects += @{ Dir = (Join-Path $root 'tests'); Dpr = 'ssd_tests.dpr' }
}

foreach ($p in $projects) {
    Write-Host "== Building $($p.Dpr)"
    $cmd = "call `"$rsvars`" >nul && cd /d `"$($p.Dir)`" && dcc64 $($p.Dpr) $opts"
    $output = cmd /c $cmd 2>&1
    $code = $LASTEXITCODE
    $errs = $output | Where-Object { $_ -match 'Error|Fatal' }
    $summary = $output | Where-Object { $_ -match 'lines,' } | Select-Object -Last 1
    if ($errs) { $errs | ForEach-Object { Write-Host $_ } }
    if ($summary) { Write-Host $summary }
    if ($code -ne 0) { throw "Build failed: $($p.Dpr)" }
}
Write-Host 'Build OK.'
