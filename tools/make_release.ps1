param(
    [string]$Version = '1.1.4',
    [switch]$SkipBuild,
    [switch]$SkipInstaller
)

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$bin = Join-Path $root 'bin'
$dist = Join-Path $root 'dist'

if (-not $SkipBuild) {
    & (Join-Path $root 'build.ps1')
}

$stageName = "SSDChecker-$Version-win64"
$stage = Join-Path $dist $stageName
if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
New-Item -ItemType Directory -Force -Path $stage, (Join-Path $stage 'data'), (Join-Path $stage 'styles') | Out-Null

$files = @(
    @{ Src = 'SSD_Checker.exe'; Dst = 'SSD_Checker.exe' },
    @{ Src = 'ssdchecker_cli.exe'; Dst = 'ssdchecker_cli.exe' },
    @{ Src = 'ssdchecker.ico'; Dst = 'ssdchecker.ico' },
    @{ Src = 'data\nand_db.json'; Dst = 'data\nand_db.json' },
    @{ Src = 'styles\Windows11_Modern_Dark.vsf'; Dst = 'styles\Windows11_Modern_Dark.vsf' },
    @{ Src = 'styles\Windows11_Modern_Light.vsf'; Dst = 'styles\Windows11_Modern_Light.vsf' }
)
foreach ($f in $files) {
    $src = Join-Path $bin $f.Src
    if (-not (Test-Path $src)) { throw "Missing build artifact: $src" }
    $dst = Join-Path $stage $f.Dst
    New-Item -ItemType Directory -Force -Path (Split-Path $dst -Parent) | Out-Null
    Copy-Item $src $dst -Force
}

$zip = Join-Path $dist "SSDChecker-$Version-win64.zip"
if (Test-Path $zip) { Remove-Item $zip -Force }
Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $zip -CompressionLevel Optimal

if (-not $SkipInstaller) {
    $iscc = $null
    $cmd = Get-Command 'ISCC.exe' -ErrorAction SilentlyContinue
    if ($cmd) { $iscc = $cmd.Source }
    if (-not $iscc) {
        foreach ($cand in @(
            'C:\Program Files (x86)\Inno Setup 6\ISCC.exe',
            'C:\Program Files\Inno Setup 6\ISCC.exe'
        )) {
            if (Test-Path $cand) { $iscc = $cand; break }
        }
    }
    if (-not $iscc) {
        Write-Warning 'ISCC.exe (Inno Setup 6) не найден — установщик не собран, portable ZIP готов.'
    } else {
        $iss = Join-Path $root 'installer\SSDChecker.iss'
        $version4 = $Version
        while (($version4.Split('.')).Count -lt 4) { $version4 += '.0' }
        & $iscc "/DMyAppVersion=$Version" "/DMyAppVersion4=$version4" "/DSourceDir=$stage" "/DOutputDir=$dist" $iss
        if ($LASTEXITCODE -ne 0) { throw 'Inno Setup compilation failed' }
    }
}

Write-Output 'Release artifacts:'
Get-ChildItem $dist | Where-Object { -not $_.PSIsContainer } |
    Select-Object Name, @{n = 'SizeMB'; e = { [math]::Round($_.Length / 1MB, 2) } } | Format-Table -AutoSize
