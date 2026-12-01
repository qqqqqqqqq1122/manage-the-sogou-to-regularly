<#
.SYNOPSIS
    step040 - Block Sogou from coming back.

.DESCRIPTION
    Three independent layers, so removing one does not undo the others:
      1. Deny-write ACL on the folders Sogou PDF rebuilds itself into, plus
         deny-execute on the bundled pdfsdk so it cannot re-register itself.
      2. Outbound firewall blocks and deny-write on the updater binaries.
      3. The SogouSvc service set to Disabled.

.PARAMETER LogPath
    Optional log file.
#>
param(
    [string]$LogPath
)

$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot 'common.ps1')

if (-not $LogPath) {
    $LogPath = Join-Path $PSScriptRoot ("logs\step040_" + (Get-Date -Format 'yyyyMMdd_HHmmss') + ".log")
}
Start-Log -Path $LogPath
Exit-UnlessAdmin -Parameters @{ LogPath = $LogPath }

Write-Log "step040 started (elevated)"

# ---- 1. Folder choke points ----
$guardDirs = @(
    (Join-Path $env:LOCALAPPDATA 'sogoupdf'),
    (Join-Path $env:LOCALAPPDATA 'fastpdf_sogou')
)
foreach ($d in $guardDirs) {
    try {
        if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
        Set-DirectoryDenyWrite -Path $d
        Write-Log "write-locked folder: $d"
    } catch { Write-Log "FAILED folder lock $d : $($_.Exception.Message)" 'ERROR' }
}

# ---- 2. Deny-execute on the bundled PDF binaries ----
$sogouDir = Get-SogouInputDir
$pdfExes = @()
if ($sogouDir) {
    $pdfExes += Get-ChildItem -Path (Join-Path $sogouDir 'Components') -Recurse -Filter 'pdfsdk.exe' -ErrorAction SilentlyContinue |
                Select-Object -ExpandProperty FullName
    $pdfExes += Get-ChildItem -Path (Join-Path $sogouDir 'Components') -Recurse -Filter 'kdumprep*.exe' -ErrorAction SilentlyContinue |
                Select-Object -ExpandProperty FullName
}
foreach ($f in $pdfExes) {
    if (Set-FileDenyExecute -File $f) { Write-Log "execute-denied: $f" }
    else { Write-Log "FAILED deny-exec $f" 'WARN' }
}

# ---- 3. Updater binaries: firewall + deny-write ----
$updaters = @()
if ($sogouDir) {
    foreach ($n in @('PinyinUp.exe', 'SGDownload.exe', 'Install64.exe')) {
        $p = Get-ChildItem -Path $sogouDir -Recurse -Filter $n -ErrorAction SilentlyContinue |
             Select-Object -First 1 -ExpandProperty FullName
        if ($p) { $updaters += $p }
    }
}
if ($updaters.Count -gt 0) {
    try {
        Set-UpdaterFirewallBlock -Programs $updaters
        Write-Log "firewall: outbound blocked for $($updaters.Count) updater(s)"
    } catch { Write-Log "FAILED firewall rules: $($_.Exception.Message)" 'ERROR' }
    foreach ($u in $updaters) {
        if (Set-FileDenyWrite -File $u) { Write-Log "write-denied: $u" }
        else { Write-Log "FAILED deny-write $u" 'WARN' }
    }
} else {
    Write-Log 'no updater binaries found' 'SKIP'
}

# ---- 4. Service ----
if (Get-Service -Name 'SogouSvc' -ErrorAction SilentlyContinue) {
    if (Set-ServiceStartType -Name 'SogouSvc' -StartType 'disabled') { Write-Log 'SogouSvc -> Disabled' }
    else { Write-Log 'FAILED to disable SogouSvc' 'ERROR' }
} else {
    Write-Log 'SogouSvc not present' 'SKIP'
}

# ---- 5. Registry keys it recreates ----
foreach ($sub in @('SOFTWARE\sogoupdf', 'SOFTWARE\Classes\WOW6432Node\CLSID\{54849B2B-5FAA-49BA-AF41-099E788EA869}')) {
    try {
        Set-RegistryDenyWrite -SubKey $sub -Identity (Get-CurrentUserName)
        Write-Log "write-denied reg key: HKCU\$sub"
    } catch { Write-Log "FAILED reg lock HKCU\$sub : $($_.Exception.Message)" 'WARN' }
}

# ---- 6. Verify ----
$fails = 0
foreach ($d in $guardDirs) {
    $probe = Join-Path $d '_probe.tmp'
    try { [IO.File]::WriteAllText($probe, 'x'); Remove-Item $probe -Force; Write-Log "VERIFY FAILED: still writable $d" 'ERROR'; $fails++ }
    catch { Write-Log "verify ok: $d is write-protected" }
}
foreach ($u in $updaters) {
    $rule = Get-NetFirewallRule -DisplayName ('Block Sogou Update - ' + (Split-Path $u -Leaf)) -ErrorAction SilentlyContinue
    if ($rule) { Write-Log "verify ok: firewall rule for $(Split-Path $u -Leaf)" }
    else { Write-Log "VERIFY FAILED: no firewall rule for $(Split-Path $u -Leaf)" 'ERROR'; $fails++ }
}

if ($fails -eq 0) { Write-Log 'step040 finished, all checks passed' 'OK' }
else { Write-Log "step040 finished with $fails failed check(s)" 'WARN' }
if (-not $env:SOGOU_NO_PAUSE) { Write-Host ''; Write-Host "Press Enter to close..." -NoNewline; $null = Read-Host }
