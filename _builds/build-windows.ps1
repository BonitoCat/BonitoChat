param(
    [string]$Version
)

$ErrorActionPreference = 'Stop'

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RootDir = Split-Path -Parent $ScriptDir
$OutputDir = Join-Path $ScriptDir 'output'
$Pubspec = Join-Path $RootDir 'pubspec.yaml'

$VersionLine = Select-String -Path $Pubspec -Pattern '^version:\s*(.+)$' | Select-Object -First 1
$FullVersion = $VersionLine.Matches[0].Groups[1].Value.Trim()
$CurrentVersion = ($FullVersion -split '\+')[0]
$CurrentBuild = 0
if ($FullVersion -match '\+(\d+)$') {
    $CurrentBuild = [int]$Matches[1]
}

Write-Host "Current version: $CurrentVersion (build $CurrentBuild)"

if (-not $Version) {
    $Version = Read-Host "Enter new version number [$CurrentVersion]"
    if (-not $Version) {
        $Version = $CurrentVersion
    }
}

$BuildNumber = $CurrentBuild + 1
if ($Version -eq $CurrentVersion) {
    $BuildNumber = $CurrentBuild
}

Write-Host "Building version: $Version (build $BuildNumber)"

(Get-Content $Pubspec) -replace '^version:.*$', "version: $Version+$BuildNumber" | Set-Content $Pubspec -Encoding UTF8

New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null

Push-Location $RootDir
try {
    Write-Host '=========================================='
    Write-Host 'Building Windows release...'
    Write-Host '=========================================='
    flutter build windows --release --build-name=$Version --build-number=$BuildNumber
    if ($LASTEXITCODE -ne 0) {
        throw 'flutter build windows failed'
    }
}
finally {
    Pop-Location
}

$Iscc = @(
    "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
    "$env:ProgramFiles\Inno Setup 6\ISCC.exe",
    "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1

if (-not $Iscc) {
    throw 'Inno Setup 6 not found. Install it from https://jrsoftware.org/isdl.php (or: winget install JRSoftware.InnoSetup)'
}

Write-Host '=========================================='
Write-Host 'Building installer...'
Write-Host '=========================================='

$SourceDir = Join-Path $RootDir 'build\windows\x64\runner\Release'
& $Iscc "/DAppVersion=$Version" "/DSourceDir=$SourceDir" "/DOutputDir=$OutputDir" (Join-Path $ScriptDir 'windows\bonitochat.iss')
if ($LASTEXITCODE -ne 0) {
    throw 'Inno Setup failed'
}

Write-Host '=========================================='
Write-Host "Build complete! Generated outputs in ${OutputDir}:"
Write-Host '=========================================='
Get-ChildItem $OutputDir
