<#
.SYNOPSIS
    step010 - Back up all Sogou-related registry keys and config files.

.DESCRIPTION
    Everything this toolkit changes is backed up here first, so restore.ps1 can
    put the machine back. Backups go to .\backups\step010_<timestamp>\.

.PARAMETER LogPath
    Optional log file. Defaults to .\logs\step010_<timestamp>.log
#>
param(
    [string]$LogPath
)

$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot 'common.ps1')

if (-not $LogPath) {
    $LogPath = Join-Path $PSScriptRoot ("logs\step010_" + (Get-Date -Format 'yyyyMMdd_HHmmss') + ".log")
}
Start-Log -Path $LogPath
Write-Log "step010 started (user=$(Get-CurrentUserName))"

$outDir = New-StepFolder -StepName 'step010'
Write-Log "Backup folder: $outDir"

# ---- 1. Registry keys ----
$regKeys = @(
    @{ Reg = 'HKCU\SOFTWARE\sogoupdf';                                                   Name = 'HKCU_sogoupdf' }
    @{ Reg = 'HKCU\SOFTWARE\sogoupdfsdk';                                                Name = 'HKCU_sogoupdfsdk' }
    @{ Reg = 'HKCU\SOFTWARE\fastpdf';                                                    Name = 'HKCU_fastpdf' }
    @{ Reg = 'HKCU\SOFTWARE\kfastpic_sogou';                                             Name = 'HKCU_kfastpic_sogou' }
    @{ Reg = 'HKCU\SOFTWARE\SogouInput';                                                 Name = 'HKCU_SogouInput' }
    @{ Reg = 'HKCU\SOFTWARE\SogouInput.ppup';                                            Name = 'HKCU_SogouInput_ppup' }
    @{ Reg = 'HKCU\SOFTWARE\SogouInput.store.user';                                      Name = 'HKCU_SogouInput_store_user' }
    @{ Reg = 'HKCU\SOFTWARE\Classes';                                                    Name = 'HKCU_Classes' }
    @{ Reg = 'HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\FileExts';         Name = 'HKCU_FileExts' }
    @{ Reg = 'HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\sogoupdf';        Name = 'HKCU_Uninstall_sogoupdf' }
    @{ Reg = 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\PreviewHandlers';           Name = 'HKLM_PreviewHandlers' }
    @{ Reg = 'HKLM\SOFTWARE\WOW6432Node\SogouInput';                                     Name = 'HKLM_WOW64_SogouInput' }
    @{ Reg = 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Run';                       Name = 'HKLM_Run' }
)

$regSaved = 0
foreach ($e in $regKeys) {
    $psPath = $e.Reg -replace '^HKLM\\', 'HKLM:\' -replace '^HKCU\\', 'HKCU:\'
    if (-not (Test-Path $psPath)) {
        Write-Log "skip (absent): $($e.Reg)" 'SKIP'
        continue
    }
    $file = Join-Path $outDir ($e.Name + '.reg')
    reg.exe export $e.Reg $file /y 2>&1 | Out-Null
    if ($LASTEXITCODE -eq 0) {
        Write-Log "saved: $($e.Reg)"
        $regSaved++
    } else {
        Write-Log "FAILED to export: $($e.Reg)" 'ERROR'
    }
}

# ---- 2. Config files ----
$fileTargets = @()
$userRoot = Get-SogouUserRoot
if ($userRoot) {
    $fileTargets += (Join-Path $userRoot 'env.ini')
    $fileTargets += (Join-Path $userRoot 'Components\ComponentConfig.ini')
    $fileTargets += (Join-Path $userRoot 'extension.conf')
}
$sogouDir = Get-SogouInputDir
if ($sogouDir) {
    $fileTargets += (Join-Path $sogouDir 'Components\ComponentConfig.ini')
}

$fileSaved = 0
foreach ($f in $fileTargets) {
    if (-not (Test-Path $f)) { Write-Log "skip (absent): $f" 'SKIP'; continue }
    $flat = ($f -replace '[\\/:]', '_').TrimStart('_')
    $dest = Join-Path $outDir $flat
    try {
        Copy-Item -LiteralPath $f -Destination $dest -Force -ErrorAction Stop
        Write-Log "saved: $f"
        $fileSaved++
    } catch {
        Write-Log "FAILED to copy $f : $($_.Exception.Message)" 'ERROR'
    }
}

# ---- 3. Snapshot of what is installed, for the report ----
$snap = [ordered]@{
    timestamp   = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    user        = (Get-CurrentUserName)
    sogouDir    = $sogouDir
    userRoot    = $userRoot
    backupDir   = $outDir
    regSaved    = $regSaved
    fileSaved   = $fileSaved
}
$snap | ConvertTo-Json -Depth 4 | Set-Content -Path (Join-Path $outDir 'snapshot.json') -Encoding UTF8

Write-Log "registry keys saved: $regSaved, config files saved: $fileSaved"
Write-Log "step010 finished" 'OK'
if (-not $env:SOGOU_NO_PAUSE) { Write-Host ''; Write-Host "Press Enter to close..." -NoNewline; $null = Read-Host }
