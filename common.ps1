# common.ps1
# Shared helpers for the Sogou cleanup toolkit.
# This is a helper file, not a numbered pipeline step.

$script:LogPath = $null

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $pr = New-Object Security.Principal.WindowsPrincipal($id)
    return $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Restart-Elevated {
    param(
        [Parameter(Mandatory)][string]$ScriptPath,
        [hashtable]$Parameters = @{}
    )
    $argv = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $ScriptPath + '"'))
    foreach ($k in $Parameters.Keys) {
        $v = $Parameters[$k]
        if ($v -is [switch] -or $v -is [bool]) {
            if ($v) { $argv += "-$k" }
        }
        elseif ($null -ne $v -and "$v" -ne '') {
            if ("$v" -match '\s') { $argv += "-$k", ('"' + $v + '"') }
            else { $argv += "-$k", "$v" }
        }
    }
    $p = Start-Process -FilePath powershell.exe -Verb RunAs -ArgumentList ($argv -join ' ') -Wait -PassThru
    return $p.ExitCode
}

function Exit-UnlessAdmin {
    param([hashtable]$Parameters = @{})
    if (-not (Test-Admin)) {
        $code = Restart-Elevated -ScriptPath $PSCommandPath -Parameters $Parameters
        exit $code
    }
}

function Get-CurrentUserName {
    return [Security.Principal.WindowsIdentity]::GetCurrent().Name
}

function Start-Log {
    param([string]$Path)
    $script:LogPath = $Path
    $dir = Split-Path $Path -Parent
    if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    Set-Content -Path $Path -Value ("# Sogou cleanup log - " + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')) -Encoding UTF8
}

function Write-Log {
    param([string]$Message, [string]$Level = 'INFO')
    $line = "[{0}] {1,-5} {2}" -f (Get-Date -Format 'HH:mm:ss'), $Level, $Message
    Write-Host $line
    if ($script:LogPath) { Add-Content -Path $script:LogPath -Value $line -Encoding UTF8 }
}

function New-StepFolder {
    param([string]$StepName)
    $root = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
    $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    $dir = Join-Path (Join-Path $root 'backups') "${StepName}_$stamp"
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    return $dir
}

# ---------- Sogou discovery ----------

function Get-SogouInputDir {
    foreach ($k in @('HKLM:\SOFTWARE\WOW6432Node\SogouInput', 'HKLM:\SOFTWARE\SogouInput')) {
        $v = (Get-ItemProperty -Path $k -Name '(default)' -ErrorAction SilentlyContinue).'(default)'
        if ($v -and (Test-Path $v)) { return $v }
    }
    return $null
}

function Get-SogouUserRoot {
    return (Join-Path $env:USERPROFILE 'AppData\LocalLow\SogouPY')
}

function Get-KnownSogouPdfPaths {
    $local    = $env:LOCALAPPDATA
    $roaming  = $env:APPDATA
    return @(
        (Join-Path $local   'sogoupdf'),
        (Join-Path $local   'fastpdf_sogou'),
        (Join-Path $local   'kfastpic_sogou'),
        (Join-Path $roaming 'xpdf')
    )
}

# ---------- Registry helpers ----------

function Backup-RegistryKey {
    param([string]$Path, [string]$OutDir, [string]$Name)
    if (-not (Test-Path $Path)) { return $false }
    $file = Join-Path $OutDir "$Name.reg"
    $r = reg.exe export $Path $file /y 2>&1
    return ($LASTEXITCODE -eq 0)
}

function Remove-RegistryDenyAces {
    param([string]$SubKey, [string]$Hive = 'CurrentUser')
    $base = if ($Hive -eq 'CurrentUser') { [Microsoft.Win32.Registry]::CurrentUser } else { [Microsoft.Win32.Registry]::LocalMachine }
    try {
        $k = $base.OpenSubKey($SubKey, [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,
                              [System.Security.AccessControl.RegistryRights]'ChangePermissions')
        if (-not $k) { return $false }
        $sec = $k.GetAccessControl('Access')
        $n = 0
        foreach ($r in @($sec.GetAccessRules($true, $true, [Security.Principal.NTAccount]))) {
            if ($r.AccessControlType -eq 'Deny') { [void]$sec.RemoveAccessRule($r); $n++ }
        }
        if ($n -gt 0) { $k.SetAccessControl($sec) }
        $k.Close()
        return ($n -gt 0)
    }
    catch { return $false }
}

function Remove-RegistryKeyForce {
    param([string]$Path)
    if (-not (Test-Path $Path)) { return $true }
    $sub = $Path -replace '^HKCU:\\', ''
    [void](Remove-RegistryDenyAces -SubKey $sub)
    try { Remove-Item -Path $Path -Recurse -Force -ErrorAction Stop; return $true }
    catch { return $false }
}

function Set-RegistryDenyWrite {
    param([string]$SubKey, [string]$Identity)
    $base = [Microsoft.Win32.Registry]::CurrentUser
    $k = $base.CreateSubKey($SubKey, [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree)
    if (-not $k) { throw "cannot open/create HKCU\$SubKey" }
    $sec = $k.GetAccessControl('Access')
    foreach ($r in @($sec.GetAccessRules($true, $true, [Security.Principal.NTAccount]))) {
        if ($r.AccessControlType -eq 'Deny' -and $r.IdentityReference.Value -eq $Identity) {
            [void]$sec.RemoveAccessRule($r)
        }
    }
    $rule = New-Object System.Security.AccessControl.RegistryAccessRule(
        $Identity, 'SetValue,CreateSubKey', 'ContainerInherit,ObjectInherit', 'InheritOnly', 'Deny')
    $sec.AddAccessRule($rule)
    $k.SetAccessControl($sec)
    $k.Close()
}

# ---------- File system helpers ----------

function Set-DirectoryDenyWrite {
    param([string]$Path)
    if (-not (Test-Path $Path)) { New-Item -ItemType Directory -Path $Path -Force | Out-Null }
    $me = Get-CurrentUserName
    $di = New-Object System.IO.DirectoryInfo($Path)
    $sec = $di.GetAccessControl('Access')
    $sec.SetAccessRuleProtection($true, $true)
    foreach ($r in @($sec.GetAccessRules($true, $true, [Security.Principal.NTAccount]))) {
        if ($r.AccessControlType -eq 'Deny' -and $r.IdentityReference.Value -eq $me) { [void]$sec.RemoveAccessRule($r) }
    }
    $rights = 'CreateFiles,CreateDirectories,WriteData,AppendData'
    $sec.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($me, $rights, 'None', 'None', 'Deny')))
    $sec.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($me, $rights, 'ContainerInherit,ObjectInherit', 'InheritOnly', 'Deny')))
    $di.SetAccessControl($sec)
}

function Remove-DirectoryDenyWrite {
    param([string]$Path)
    if (-not (Test-Path $Path)) { return }
    $di = New-Object System.IO.DirectoryInfo($Path)
    $sec = $di.GetAccessControl('Access')
    $n = 0
    foreach ($r in @($sec.GetAccessRules($true, $false, [Security.Principal.NTAccount]))) {
        if ($r.AccessControlType -eq 'Deny') { [void]$sec.RemoveAccessRule($r); $n++ }
    }
    if ($n -gt 0) { $di.SetAccessControl($sec) }
}

function Set-FileDenyExecute {
    param([string]$File)
    if (-not (Test-Path $File)) { return $false }
    $me = Get-CurrentUserName
    $fi = New-Object System.IO.FileInfo($File)
    $sec = $fi.GetAccessControl('Access')
    foreach ($r in @($sec.GetAccessRules($true, $false, [Security.Principal.NTAccount]))) {
        if ($r.AccessControlType -eq 'Deny' -and $r.IdentityReference.Value -eq $me) { [void]$sec.RemoveAccessRule($r) }
    }
    $sec.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($me, 'ExecuteFile', 'None', 'None', 'Deny')))
    $fi.SetAccessControl($sec)
    return $true
}

function Set-FileDenyWrite {
    param([string]$File)
    if (-not (Test-Path $File)) { return $false }
    $me = Get-CurrentUserName
    $fi = New-Object System.IO.FileInfo($File)
    $sec = $fi.GetAccessControl('Access')
    foreach ($r in @($sec.GetAccessRules($true, $false, [Security.Principal.NTAccount]))) {
        if ($r.AccessControlType -eq 'Deny' -and $r.IdentityReference.Value -eq $me) { [void]$sec.RemoveAccessRule($r) }
    }
    $sec.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($me, 'Write,Modify,Delete', 'None', 'None', 'Deny')))
    $fi.SetAccessControl($sec)
    return $true
}

function Remove-FileDenyAces {
    param([string]$File)
    if (-not (Test-Path $File)) { return }
    $fi = New-Object System.IO.FileInfo($File)
    $sec = $fi.GetAccessControl('Access')
    $n = 0
    foreach ($r in @($sec.GetAccessRules($true, $false, [Security.Principal.NTAccount]))) {
        if ($r.AccessControlType -eq 'Deny') { [void]$sec.RemoveAccessRule($r); $n++ }
    }
    if ($n -gt 0) { $fi.SetAccessControl($sec) }
}

function Remove-PathForce {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $true }
    [void](Remove-DirectoryDenyWrite -Path $Path)
    try { Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop; return $true } catch {}
    Get-ChildItem -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue |
        Sort-Object FullName -Descending | ForEach-Object {
            try { $_.Attributes = 'Normal' } catch {}
            try { if ($_.PSIsContainer) { Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction Stop }
                  else { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction Stop } } catch {}
        }
    try { Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop; return $true } catch {}
    return $false
}

function Add-PendingDelete {
    param([string[]]$Files)
    $key = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager'
    $existing = (Get-ItemProperty -Path $key -Name PendingFileRenameOperations -ErrorAction SilentlyContinue).PendingFileRenameOperations
    $list = New-Object System.Collections.Generic.List[string]
    if ($existing) { foreach ($e in $existing) { $list.Add($e) } }
    foreach ($f in $Files) {
        $list.Add('\??\' + $f)
        $list.Add('')
    }
    Set-ItemProperty -Path $key -Name PendingFileRenameOperations -Value ([string[]]$list.ToArray()) -Type MultiString
}

# ---------- Text file helpers ----------

function Read-TextAuto {
    param([string]$Path)
    $bytes = [IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        $enc = New-Object System.Text.UTF8Encoding($true)
        return @{ Text = $enc.GetString($bytes, 3, $bytes.Length - 3); Encoding = $enc }
    }
    try {
        $enc = [Text.Encoding]::GetEncoding(936)
        return @{ Text = $enc.GetString($bytes); Encoding = $enc }
    } catch {
        $enc = [Text.Encoding]::Default
        return @{ Text = $enc.GetString($bytes); Encoding = $enc }
    }
}

function Write-TextSameEncoding {
    param([string]$Path, [string]$Text, $Encoding)
    [IO.File]::WriteAllText($Path, $Text, $Encoding)
}

function Set-IniValues {
    <#
      Sets Key=Value in an INI-style text. Works line by line so nothing else in
      the file is rewritten.
        - keys already present get their value replaced in place
        - missing keys are inserted just before [Section] (or appended)
        - with -AlsoSetSectionMode, the same keys inside [Section] are forced from
          "Key=remote" (cloud-synced) to the local value
    #>
    param(
        [string]$Text,
        [hashtable]$Values,
        [string]$Section = 'SyncMode',
        [switch]$AlsoSetSectionMode
    )

    $lines = $Text -split "`r?`n"
    $seen = @{}
    $out = New-Object System.Collections.Generic.List[string]
    $sectionFound = $false
    $insertAt = -1

    for ($i = 0; $i -lt $lines.Count; $i++) {
        $line = $lines[$i]
        $trim = $line.Trim()

        if ($trim -eq "[$Section]") {
            if (-not $sectionFound) { $insertAt = $out.Count; $sectionFound = $true }
            $out.Add($line)
            continue
        }

        # A top-level "Key=Value" line. Replacing it in every section is what makes
        # -AlsoSetSectionMode work: [SyncMode] entries are "Key=remote" and become
        # the local value, so the cloud copy can no longer win.
        if ($trim -match '^([^=;#\[\]]+)=(.*)$') {
            $key = $Matches[1].Trim()
            if ($Values.ContainsKey($key)) {
                $seen[$key] = $true
                $out.Add("$key=$($Values[$key])")
                continue
            }
        }
        $out.Add($line)
    }

    $missing = @($Values.Keys | Where-Object { -not $seen.ContainsKey($_) })
    if ($missing.Count -gt 0) {
        $block = New-Object System.Collections.Generic.List[string]
        foreach ($k in $missing) { $block.Add("$k=$($Values[$k])") }
        if ($insertAt -ge 0) {
            $out.InsertRange($insertAt, $block)
        } else {
            if ($out.Count -gt 0 -and $out[$out.Count - 1] -ne '') { $out.Add('') }
            $out.AddRange($block)
        }
    }

    return ($out -join "`r`n")
}

# ---------- Firewall / service helpers ----------

function Set-UpdaterFirewallBlock {
    param([string[]]$Programs)
    foreach ($p in $Programs) {
        if (-not (Test-Path $p)) { continue }
        $name = 'Block Sogou Update - ' + (Split-Path $p -Leaf)
        Remove-NetFirewallRule -DisplayName $name -ErrorAction SilentlyContinue
        New-NetFirewallRule -DisplayName $name -Direction Outbound -Program $p -Action Block -Profile Any | Out-Null
    }
}

function Remove-UpdaterFirewallBlock {
    Get-NetFirewallRule -DisplayName 'Block Sogou Update - *' -ErrorAction SilentlyContinue |
        Remove-NetFirewallRule -ErrorAction SilentlyContinue
}

function Set-ServiceStartType {
    param([string]$Name, [string]$StartType)
    $r = sc.exe config $Name start= $StartType 2>&1
    return ($LASTEXITCODE -eq 0)
}
