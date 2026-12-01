<#
.SYNOPSIS
    restore.ps1 - Undo the toolkit using a step010 backup.

.DESCRIPTION
    Removes the protective ACLs and firewall rules, then re-imports the registry
    keys and config files saved by step010.

    Note: restoring .reg files can bring back the Sogou PDF registration. That is
    the point of a restore - only use it if you actually want Sogou back.

.PARAMETER BackupDir
    A backups\step010_<timestamp> folder. Defaults to the newest one.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\restore.ps1 -WhatIf
    powershell -ExecutionPolicy Bypass -File .\restore.ps1
#>
param(
    [string]$BackupDir,
    [switch]$WhatIf
)

$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot 'common.ps1')

if (-not $BackupDir) {
    $root = Join-Path $PSScriptRoot 'backups'
    $BackupDir = Get-ChildItem $root -Directory -Filter 'step010_*' -ErrorAction SilentlyContinue |
                 Sort-Object Name -Descending | Select-Object -First 1 -ExpandProperty FullName
}
if (-not $BackupDir -or -not (Test-Path $BackupDir)) {
    Write-Host 'No step010 backup folder found. Nothing to restore.' -ForegroundColor Red
    exit 1
}

Write-Host "Restoring from: $BackupDir"
if ($WhatIf) { Write-Host '(WhatIf: showing what would happen, changing nothing)' -ForegroundColor Yellow }

$LogPath = Join-Path $PSScriptRoot ("logs\restore_" + (Get-Date -Format 'yyyyMMdd_HHmmss') + ".log")
Start-Log -Path $LogPath
Write-Log "restore started from $BackupDir"

# ---- 1. Drop the protections first, otherwise the .reg imports may be blocked ----
if (Test-Admin) {
    foreach ($d in @((Join-Path $env:LOCALAPPDATA 'sogoupdf'), (Join-Path $env:LOCALAPPDATA 'fastpdf_sogou'))) {
        if ($WhatIf) { Write-Log "would unlock folder: $d" }
        else { Remove-DirectoryDenyWrite -Path $d; Write-Log "unlocked folder: $d" }
    }
    if ($WhatIf) { Write-Log 'would remove firewall rules' }
    else { Remove-UpdaterFirewallBlock; Write-Log 'firewall rules removed' }

    $sogouDir = Get-SogouInputDir
    if ($sogouDir) {
        Get-ChildItem -Path $sogouDir -Recurse -Include 'PinyinUp.exe', 'SGDownload.exe', 'Install64.exe' -ErrorAction SilentlyContinue |
            ForEach-Object { if ($WhatIf) { Write-Log "would unlock $($_.FullName)" } else { Remove-FileDenyAces -File $_.FullName } }
    }
    if (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager') {
        $pf = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name PendingFileRenameOperations -ErrorAction SilentlyContinue).PendingFileRenameOperations
        if ($pf -and ($pf -join ' ') -match 'kfastpic') { Write-Log 'note: pending boot-time deletes for kfastpic are still queued (they will run at next boot)' 'WARN' }
    }
} else {
    Write-Log 'not elevated: folder/firewall protections were not lifted' 'WARN'
}

# ---- 2. Re-import registry ----
$regFile = Get-ChildItem $BackupDir -Filter '*.reg' -ErrorAction SilentlyContinue
foreach ($f in $regFile) {
    if ($WhatIf) { Write-Log "would import $($f.Name)"; continue }
    $r = reg.exe import $f.FullName 2>&1
    if ($LASTEXITCODE -eq 0) { Write-Log "imported $($f.Name)" }
    else { Write-Log "FAILED import $($f.Name): $r" 'ERROR' }
}

# ---- 3. Re-import config files ----
# step010 flattened paths like C__Users__<user>__AppData__LocalLow__SogouPY__env.ini
$mapping = [ordered]@{}
$userRoot = Get-SogouUserRoot
if ($userRoot) {
    $k1 = ($userRoot + '\env.ini') -replace '[\\/:]', '_'
    $mapping[$k1.TrimStart('_')] = Join-Path $userRoot 'env.ini'
    $k2 = ($userRoot + '\Components\ComponentConfig.ini') -replace '[\\/:]', '_'
    $mapping[$k2.TrimStart('_')] = Join-Path $userRoot 'Components\ComponentConfig.ini'
    $k3 = ($userRoot + '\extension.conf') -replace '[\\/:]', '_'
    $mapping[$k3.TrimStart('_')] = Join-Path $userRoot 'extension.conf'
}
$sogouDir = Get-SogouInputDir
if ($sogouDir) {
    $k4 = ($sogouDir + '\Components\ComponentConfig.ini') -replace '[\\/:]', '_'
    $mapping[$k4.TrimStart('_')] = Join-Path $sogouDir 'Components\ComponentConfig.ini'
}

foreach ($name in $mapping.Keys) {
    $src = Join-Path $BackupDir $name
    if (-not (Test-Path $src)) { continue }
    $dst = $mapping[$name]
    if ($WhatIf) { Write-Log "would restore $src -> $dst"; continue }
    try {
        Copy-Item -LiteralPath $src -Destination $dst -Force -ErrorAction Stop
        Write-Log "restored $dst"
    } catch { Write-Log "FAILED restore $dst : $($_.Exception.Message)" 'ERROR' }
}

Write-Log 'restore finished'
Write-Host ''
Write-Host 'Restore finished. A reboot is required if Sogou PDF files were restored to a locked folder.' -ForegroundColor Yellow
if (-not $env:SOGOU_NO_PAUSE) { Write-Host "Press Enter to close..." -NoNewline; $null = Read-Host }
