<#
.SYNOPSIS
    step020 - Remove Sogou PDF (the bundled "PDF编辑转换器" / fastpdf).

.DESCRIPTION
    Stops its processes, deletes the install folders, uninstall entry, COM/preview
    handler registrations and ProgIDs. Run step010 first so everything here is
    recoverable.

.PARAMETER KeepUserData
    Keep the data folders (fastpdf_sogou, xpdf). Default: delete them.

.PARAMETER LogPath
    Optional log file.
#>
param(
    [switch]$KeepUserData,
    [string]$LogPath
)

$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot 'common.ps1')

if (-not $LogPath) {
    $LogPath = Join-Path $PSScriptRoot ("logs\step020_" + (Get-Date -Format 'yyyyMMdd_HHmmss') + ".log")
}
Start-Log -Path $LogPath
Exit-UnlessAdmin -Parameters @{ KeepUserData = [bool]$KeepUserData; LogPath = $LogPath }

Write-Log "step020 started (elevated)"
$me = Get-CurrentUserName

# ---- 1. Kill the PDF daemons ----
$procNames = @('pdfsdk', 'fastpdf', 'picpreview', 'SogouPdfAssist')
foreach ($n in $procNames) {
    $ps = Get-Process -Name $n -ErrorAction SilentlyContinue
    foreach ($p in $ps) {
        try { Stop-Process -Id $p.Id -Force -ErrorAction Stop; Write-Log "stopped $($p.ProcessName) [$($p.Id)]" }
        catch { Write-Log "could not stop $($p.ProcessName) [$($p.Id)]: $($_.Exception.Message)" 'WARN' }
    }
}

# ---- 2. Unlock + delete the folders ----
$paths = Get-KnownSogouPdfPaths
$unlocked = @()
foreach ($p in $paths) {
    if (-not (Test-Path $p)) { Write-Log "skip (absent): $p" 'SKIP'; continue }
    [void](Remove-DirectoryDenyWrite -Path $p)
    $unlocked += $p
}

foreach ($p in $unlocked) {
    $name = Split-Path $p -Leaf
    if ($KeepUserData -and $name -ne 'sogoupdf') {
        Write-Log "kept user data: $p" 'SKIP'
        continue
    }
    if (Remove-PathForce -Path $p) {
        Write-Log "deleted: $p"
    } else {
        # Something holds a DLL (usually explorer). Rename, then queue for boot delete.
        $old = $p + '_old'
        try {
            if (Test-Path $old) { [void](Remove-PathForce -Path $old) }
            Rename-Item -LiteralPath $p -NewName (Split-Path $old -Leaf) -ErrorAction Stop
            $left = Get-ChildItem -LiteralPath $old -Recurse -Force -File -ErrorAction SilentlyContinue | Select-Object -ExpandProperty FullName
            if ($left) { Add-PendingDelete -Files $left }
            Write-Log "locked by another process; renamed to $old and queued $($left.Count) file(s) for boot-time delete" 'WARN'
        } catch {
            Write-Log "FAILED to delete or rename $p : $($_.Exception.Message)" 'ERROR'
        }
    }
}

# Recreate the choke-point folder and lock it (step040 locks it too; doing it here
# means the window where it can rebuild is as small as possible).
$guard = Join-Path $env:LOCALAPPDATA 'sogoupdf'
try {
    if (-not (Test-Path $guard)) { New-Item -ItemType Directory -Path $guard -Force | Out-Null }
    Write-Log "guard folder present: $guard"
} catch { Write-Log "could not create guard folder: $($_.Exception.Message)" 'WARN' }

# ---- 3. Registry ----
$keysToDelete = @(
    'HKCU:\SOFTWARE\sogoupdf'
    'HKCU:\SOFTWARE\sogoupdfsdk'
    'HKCU:\SOFTWARE\fastpdf'
    'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\sogoupdf'
    'HKCU:\SOFTWARE\Classes\WOW6432Node\CLSID\{54849B2B-5FAA-49BA-AF41-099E788EA869}'
)
foreach ($k in $keysToDelete) {
    if (Remove-RegistryKeyForce -Path $k) { Write-Log "removed reg: $k" }
    else { Write-Log "FAILED reg: $k" 'ERROR' }
}

# ProgIDs for the file types it hijacked
foreach ($ext in @('pdf', 'epub', 'mobi', 'caj', 'azw3', 'ofd')) {
    $k = "HKCU:\SOFTWARE\Classes\sogoupdf.exe.$ext"
    if (Remove-RegistryKeyForce -Path $k) { Write-Log "removed ProgID: sogoupdf.exe.$ext" }
}

# ---- 4. HKLM preview handler + ProgID ----
$ph = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\PreviewHandlers'
try {
    Remove-ItemProperty -Path $ph -Name '{54849B2B-5FAA-49BA-AF41-099E788EA869}' -ErrorAction Stop
    Write-Log 'removed HKLM PreviewHandlers entry (fastpdf)'
} catch {
    if ($_.Exception -is [System.Management.Automation.ItemNotFoundException]) { Write-Log 'HKLM PreviewHandlers entry already gone' 'SKIP' }
    else { Write-Log "FAILED PreviewHandlers: $($_.Exception.Message)" 'ERROR' }
}

foreach ($k in @('HKLM:\SOFTWARE\Classes\PDFPrevHndlr.PDFPreviewHandler',
                 'HKLM:\SOFTWARE\Classes\PDFPrevHndlr.PDFPreviewHandler.1',
                 'HKLM:\SOFTWARE\WOW6432Node\Classes\CLSID\{54849B2B-5FAA-49BA-AF41-099E788EA869}',
                 'HKLM:\SOFTWARE\Classes\CLSID\{54849B2B-5FAA-49BA-AF41-099E788EA869}')) {
    if (Test-Path $k) {
        try { Remove-Item -Path $k -Recurse -Force -ErrorAction Stop; Write-Log "removed: $k" }
        catch { Write-Log "FAILED $k : $($_.Exception.Message)" 'ERROR' }
    }
}

# ---- 5. Windows metadata leftovers ----
$meta = @(
    'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\CloudStore\Store\DefaultAccount\Cloud\{fb740678-0538-4aab-acd4-29d6249cca53}$windows.data.apps.appmetadata$appmetadatalist\windows.data.apps.appmetadata$sogoupdf'
    'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\CloudStore\Store\DefaultAccount\Current\{fb740678-0538-4aab-acd4-29d6249cca53}$windows.data.apps.appmetadata$appmetadatalist\windows.data.apps.appmetadata$sogoupdf'
)
foreach ($k in $meta) {
    if (Test-Path -LiteralPath $k) {
        try { Remove-Item -LiteralPath $k -Recurse -Force -ErrorAction Stop; Write-Log 'removed Windows app-metadata entry' }
        catch { Write-Log "could not remove metadata entry: $($_.Exception.Message)" 'WARN' }
    }
}

Write-Log 'step020 finished' 'OK'
if (-not $env:SOGOU_NO_PAUSE) { Write-Host ''; Write-Host "Press Enter to close..." -NoNewline; $null = Read-Host }
