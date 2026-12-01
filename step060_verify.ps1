<#
.SYNOPSIS
    step060 - Verify the result and write a plain-text report.

.DESCRIPTION
    Re-checks every item step020..step050 touched and prints PASS/FAIL per item.
    Read-only: it changes nothing, so it is safe to run any time.

.PARAMETER OutFile
    Report path. Defaults to .\reports\step060_<timestamp>.txt

.PARAMETER LogPath
    Optional log file.
#>
param(
    [string]$OutFile,
    [string]$LogPath
)

$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot 'common.ps1')

if (-not $LogPath) {
    $LogPath = Join-Path $PSScriptRoot ("logs\step060_" + (Get-Date -Format 'yyyyMMdd_HHmmss') + ".log")
}
if (-not $OutFile) {
    $dir = Join-Path $PSScriptRoot 'reports'
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $OutFile = Join-Path $dir ("step060_" + (Get-Date -Format 'yyyyMMdd_HHmmss') + ".txt")
}
Start-Log -Path $LogPath

$results = New-Object System.Collections.Generic.List[object]

function Check {
    param([string]$Name, [scriptblock]$Test, [string]$Detail = '')
    $ok = $false
    try { $ok = [bool](& $Test) } catch { $ok = $false }
    $results.Add([pscustomobject]@{ Item = $Name; Pass = $ok; Detail = $Detail })
    if ($ok) { Write-Log "PASS  $Name" }
    else { Write-Log "FAIL  $Name $Detail" 'WARN' }
}

Write-Log "step060 started"

# --- PDF install gone ---
foreach ($d in (Get-KnownSogouPdfPaths)) {
    $leaf = Split-Path $d -Leaf
    if ($leaf -eq 'sogoupdf' -or $leaf -eq 'fastpdf_sogou') {
        # These two are intentional empty, locked guard folders
        Check "sogoupdf folder '$leaf' is empty" { (Get-ChildItem -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue | Measure-Object).Count -eq 0 } $d
    } else {
        Check "folder removed: $leaf" { -not (Test-Path -LiteralPath $d) } $d
    }
}

Check 'sogoupdf folder is write-protected' {
    $d = Join-Path $env:LOCALAPPDATA 'sogoupdf'
    try { [IO.File]::WriteAllText((Join-Path $d '_probe.tmp'), 'x'); Remove-Item (Join-Path $d '_probe.tmp') -Force; $false }
    catch { $true }
}

# --- Registry ---
foreach ($k in @('HKCU:\SOFTWARE\sogoupdf', 'HKCU:\SOFTWARE\sogoupdfsdk',
                 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\sogoupdf')) {
    Check "registry removed: $($k -replace 'HKCU:\\','')" { -not (Test-Path $k) }
}

Check 'HKLM preview handler entry removed' {
    $ph = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\PreviewHandlers'
    -not ((Get-Item $ph).GetValueNames() -contains '{54849B2B-5FAA-49BA-AF41-099E788EA869}')
}

# --- Associations ---
Check '.pdf not pointing at Sogou' {
    $v = (Get-ItemProperty 'HKCU:\SOFTWARE\Classes\.pdf' -Name '(default)' -ErrorAction SilentlyContinue).'(default)'
    -not "$v".ToLower().Contains('sogou')
}
Check '.epub/.mobi/.caj/.azw3/.ofd unlinked from Sogou' {
    $bad = @('.epub', '.mobi', '.caj', '.azw3', '.ofd') | Where-Object {
        $v = (Get-ItemProperty "HKCU:\SOFTWARE\Classes\$_" -Name '(default)' -ErrorAction SilentlyContinue).'(default)'
        "$v".ToLower().Contains('sogou')
    }
    $bad.Count -eq 0
}

# --- IME settings ---
$envPath = Join-Path (Get-SogouUserRoot) 'env.ini'
if (Test-Path $envPath) {
    $doc = Read-TextAuto -Path $envPath
    $expect = [ordered]@{
        AutoUpdate = '0'; SendUserExperience = '0'; LearnNewWord = '0'
        CloudSwitch = '0'; EnableCloudRequest = '0'; EnableAdsDispatch = '0'
        ShowVoiceBtn = '0'; ShowSearchBtn = '0'
    }
    foreach ($k in $expect.Keys) {
        $m = [regex]::Match($doc.Text, "(?m)^$([regex]::Escape($k))=(.+)$")
        Check "env.ini $k = $($expect[$k])" { $m.Success -and $m.Groups[1].Value.Trim() -eq $expect[$k] } $(if ($m.Success) { "actual: $($m.Groups[1].Value.Trim())" })
    }
} else {
    Write-Log "env.ini not found, skipping IME checks" 'SKIP'
}

# --- Reinstall blocks ---
$sogouDir = Get-SogouInputDir
if ($sogouDir) {
    $updaters = @('PinyinUp.exe', 'SGDownload.exe', 'Install64.exe') | ForEach-Object {
        Get-ChildItem -Path $sogouDir -Recurse -Filter $_ -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName
    } | Where-Object { $_ }
    foreach ($u in $updaters) {
        $leaf = Split-Path $u -Leaf
        # netsh works without elevation, Get-NetFirewallRule does not
        Check "firewall blocks $leaf" {
            $t = (netsh advfirewall firewall show rule name="Block Sogou Update - $leaf" 2>&1) -join "`n"
            $t -match 'Action:\s+Block'
        }
    }
    Check 'pdfsdk.exe cannot execute' {
        $exe = Get-ChildItem -Path (Join-Path $sogouDir 'Components') -Recurse -Filter 'pdfsdk.exe' -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName
        if (-not $exe) { return $true }
        try {
            $si = New-Object Diagnostics.ProcessStartInfo($exe, '/?'); $si.UseShellExecute = $false; $si.CreateNoWindow = $true
            $p = [Diagnostics.Process]::Start($si); if (-not $p.HasExited) { $p.Kill() }; $false
        } catch { $true }
    }
}
Check 'SogouSvc is disabled' {
    if (-not (Get-Service -Name 'SogouSvc' -ErrorAction SilentlyContinue)) { return $true }
    $out = (sc.exe qc SogouSvc 2>&1) -join "`n"
    $out -match '4\s+DISABLED'
}

# --- Report ---
$passed = @($results | Where-Object Pass).Count
$failed = @($results | Where-Object { -not $_.Pass }).Count
$lines = @()
$lines += 'Sogou cleanup verification report'
$lines += 'Generated: ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
$lines += 'Computer:  ' + $env:COMPUTERNAME
$lines += 'User:      ' + (Get-CurrentUserName)
$lines += ('-' * 70)
$lines += ('{0,-62} {1}' -f 'ITEM', 'RESULT')
$lines += ('-' * 70)
foreach ($r in $results) {
    $lines += ('{0,-62} {1}' -f $r.Item, $(if ($r.Pass) { 'PASS' } else { 'FAIL' }))
    if ($r.Detail -and -not $r.Pass) { $lines += ('    -> ' + $r.Detail) }
}
$lines += ('-' * 70)
$lines += "TOTAL: $passed passed, $failed failed, $($results.Count) checks"
if ($failed -eq 0) { $lines += 'RESULT: clean' } else { $lines += 'RESULT: attention needed (see FAIL lines)' }
$lines | Set-Content -Path $OutFile -Encoding UTF8

Write-Log "report written: $OutFile"
Write-Log "summary: $passed passed, $failed failed"
if ($failed -eq 0) { Write-Log 'step060 finished' 'OK' } else { Write-Log 'step060 finished with failures' 'WARN' }

Write-Host ''
Get-Content $OutFile -Encoding UTF8
if (-not $env:SOGOU_NO_PAUSE) { Write-Host ''; Write-Host "Press Enter to close..." -NoNewline; $null = Read-Host }
