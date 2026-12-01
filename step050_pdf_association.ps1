<#
.SYNOPSIS
    step050 - Set a clean default PDF handler.

.DESCRIPTION
    Removes the Sogou file associations left behind and points the document types
    at a reader you actually use.

    .pdf is special on Windows: Explorer keeps FileExts\.pdf\UserChoice under a
    deny-ACL and silently rebuilds it, so it can only be emptied, not deleted.
    This step empties it and sets HKCU\Software\Classes\.pdf instead, which is
    what the shell falls back to.

.PARAMETER Handler
    Registry ProgID of the default PDF handler. Auto-detected when omitted.

.PARAMETER OtherTypes
    Extra extensions to unlink from Sogou (no default handler is set for these).

.PARAMETER LogPath
    Optional log file.
#>
param(
    [string]$Handler,
    [string[]]$OtherTypes = @('epub', 'mobi', 'caj', 'azw3', 'ofd'),
    [string]$LogPath
)

$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot 'common.ps1')

if (-not $LogPath) {
    $LogPath = Join-Path $PSScriptRoot ("logs\step050_" + (Get-Date -Format 'yyyyMMdd_HHmmss') + ".log")
}
Start-Log -Path $LogPath
Write-Log "step050 started"

$me = Get-CurrentUserName

# ---- 1. Unlink the hijacked types ----
foreach ($ext in (@('pdf') + $OtherTypes)) {
    $cls = "HKCU:\SOFTWARE\Classes\.$ext"
    if (-not (Test-Path $cls)) { continue }

    $def = (Get-ItemProperty -Path $cls -Name '(default)' -ErrorAction SilentlyContinue).'(default)'
    if ($def -match 'sogoupdf') {
        Remove-ItemProperty -Path $cls -Name '(default)' -ErrorAction SilentlyContinue
        Write-Log ".$ext default cleared (was $def)"
    }

    $ow = Join-Path $cls 'OpenWithProgids'
    if (Test-Path $ow) {
        foreach ($n in @((Get-Item $ow).GetValueNames() | Where-Object { $_ -match 'sogoupdf' })) {
            Remove-ItemProperty -Path $ow -Name $n -ErrorAction SilentlyContinue
            Write-Log ".$ext removed OpenWithProgids\$n"
        }
    }

    $se = Join-Path $cls 'ShellEx'
    if (Test-Path $se) {
        foreach ($sub in @(Get-ChildItem $se -ErrorAction SilentlyContinue)) {
            $clsid = (Get-ItemProperty -Path $sub.PSPath -Name '(default)' -ErrorAction SilentlyContinue).'(default)'
            # 54849B2B... is the Sogou PDF preview handler
            if ($clsid -eq '{54849B2B-5FAA-49BA-AF41-099E788EA869}') {
                Remove-Item -Path $sub.PSPath -Recurse -Force -ErrorAction SilentlyContinue
                Write-Log ".$ext removed Sogou preview ShellEx"
            }
        }
    }

    # Empty (do not delete) the UserChoice key: Windows protects and recreates it.
    $uc = "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\FileExts\.$ext\UserChoice"
    if (Test-Path $uc) {
        foreach ($v in @((Get-Item $uc).GetValueNames())) {
            reg.exe delete "HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\FileExts\.$ext\UserChoice" /v $v /f 2>&1 | Out-Null
        }
        $left = (Get-Item $uc).GetValueNames()
        if ($left.Count -eq 0) { Write-Log ".$ext UserChoice values cleared" }
        else { Write-Log ".$ext UserChoice still has: $($left -join ', ')" 'WARN' }
    }
}

# ---- 2. Pick a PDF handler ----
if (-not $Handler) {
    $candidates = @()
    foreach ($k in @('HKCU:\SOFTWARE\Classes', 'HKLM:\SOFTWARE\Classes')) {
        $candidates += Get-ChildItem $k -ErrorAction SilentlyContinue |
                      Where-Object { $_.PSChildName -match '\.pdf$' -and $_.PSChildName -notmatch 'sogou|WorkBuddy' } |
                      Select-Object -ExpandProperty PSChildName
    }
    $preferred = @('ZoteroReader.pdf', 'MSEdgePDF', 'Acrobat.Document.DC', 'SumatraPDF.pdf')
    foreach ($p in $preferred) {
        if ($candidates -contains $p) { $Handler = $p; break }
    }
    if (-not $Handler -and $candidates.Count -gt 0) { $Handler = $candidates[0] }
}

if ($Handler) {
    $cmd = $null
    foreach ($hive in @('HKCU:\SOFTWARE\Classes', 'HKLM:\SOFTWARE\Classes')) {
        $c = (Get-ItemProperty -Path "$hive\$Handler\shell\open\command" -Name '(default)' -ErrorAction SilentlyContinue).'(default)'
        if ($c) { $cmd = $c; break }
    }
    try {
        Set-ItemProperty -Path 'HKCU:\SOFTWARE\Classes\.pdf' -Name '(default)' -Value $Handler -ErrorAction Stop
        $ow = 'HKCU:\SOFTWARE\Classes\.pdf\OpenWithProgids'
        if (-not (Test-Path $ow)) { New-Item -Path $ow -Force | Out-Null }
        if (-not ((Get-Item $ow).GetValueNames() -contains $Handler)) {
            reg.exe add 'HKCU\SOFTWARE\Classes\.pdf\OpenWithProgids' /v $Handler /t REG_NONE /d '' /f 2>&1 | Out-Null
        }
        Write-Log ".pdf default -> $Handler"
        if ($cmd) { Write-Log "  open command: $cmd" }
        if (-not $cmd) { Write-Log "  WARNING: no open command registered for $Handler" 'WARN' }
    } catch { Write-Log "FAILED to set .pdf handler: $($_.Exception.Message)" 'ERROR' }
} else {
    Write-Log 'no PDF handler found; .pdf left unset (Windows will ask on first open)' 'WARN'
}

# ---- 3. Refresh the shell so the change takes effect ----
try {
    Add-Type -Namespace W32 -Name Sh -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("shell32.dll")]
public static extern void SHChangeNotify(int eventId, int flags, System.IntPtr item1, System.IntPtr item2);
'@
    [W32.Sh]::SHChangeNotify(0x08000000, 0x0000, [IntPtr]::Zero, [IntPtr]::Zero)  # SHCNE_ASSOCCHANGED
    Write-Log 'shell association cache refreshed'
} catch { Write-Log "could not notify shell: $($_.Exception.Message)" 'WARN' }

Write-Log 'step050 finished' 'OK'
if (-not $env:SOGOU_NO_PAUSE) { Write-Host ''; Write-Host "Press Enter to close..." -NoNewline; $null = Read-Host }
