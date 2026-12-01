<#
.SYNOPSIS
    step030 - Clean up Sogou Input: telemetry, cloud input, ads, promos, auto-update.

.DESCRIPTION
    Edits the user config (env.ini) and the store.user registry block. The IME
    itself keeps working; only the noise and the data collection are switched off.
    Every key is written both in the normal section and in [SyncMode] as a local
    value, so the cloud copy cannot re-enable it.

.PARAMETER LogPath
    Optional log file.
#>
param(
    [string]$LogPath
)

$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot 'common.ps1')

if (-not $LogPath) {
    $LogPath = Join-Path $PSScriptRoot ("logs\step030_" + (Get-Date -Format 'yyyyMMdd_HHmmss') + ".log")
}
Start-Log -Path $LogPath
Write-Log "step030 started (user=$(Get-CurrentUserName))"

$userRoot = Get-SogouUserRoot

# ---- 1. env.ini ----
# 0 = off. CloudProcessDam is inverted: 1 = block cloud processing.
$envSettings = [ordered]@{
    # telemetry / data upload
    'SendUserExperience'          = 0
    'LearnNewWord'                = 0
    'LearnFreq'                   = 0
    'EnglishInput_LearnNewWord'   = 0
    'CloudProcessDam'             = 1
    'CloudSwitch'                 = 0
    'EnableCloudRequest'          = 0
    'EnableCloudProcessProtect'   = 0
    # ads / promos / extraneous UI
    'EnableAdsDispatch'           = 0
    'ShowRecomandTipIcon'         = 0
    'RecomandAppCnt'              = 0
    'EnableStatusSkinPop'         = 0
    'EnableImePop'                = 0
    'EnableAiPicComp'             = 0
    'EnableWangzaiGuideWnd'       = 0
    'CandWangzaiSwitch'           = 0
    'CandWangzaiIconSwitch'       = 0
    'HintWangzaiComp'             = 0
    'ShowVoiceBtn'                = 0
    'ShowSearchBtn'               = 0
    'EnableHolidayTip'            = 0
    'EnableAddressSearch'         = 0
    # update
    'AutoUpdate'                  = 0
    'AutoUpdateNewVersion'        = 0
    'UpdateTimesToday'            = 0
}

$envPath = Join-Path $userRoot 'env.ini'
if (Test-Path $envPath) {
    $doc = Read-TextAuto -Path $envPath
    $changed = 0
    foreach ($k in $envSettings.Keys) {
        $rx = "(?m)^$([regex]::Escape($k))=(.*)$"
        $m = [regex]::Match($doc.Text, $rx)
        if ($m.Success) {
            $old = $m.Groups[1].Value.Trim()
            if ($old -ne "$($envSettings[$k])") {
                Write-Log "env.ini $k : $old -> $($envSettings[$k])"
                $changed++
            }
        }
    }
    $newText = Set-IniValues -Text $doc.Text -Values $envSettings -Section 'SyncMode' -AlsoSetSectionMode
    Write-TextSameEncoding -Path $envPath -Text $newText -Encoding $doc.Encoding
    Write-Log "env.ini written ($changed existing value(s) changed, $($envSettings.Count) keys enforced)"
} else {
    Write-Log "env.ini not found at $envPath (is Sogou Input installed?)" 'WARN'
}

# ---- 2. store.user registry ----
$store = 'HKCU:\SOFTWARE\SogouInput.store.user'
if (Test-Path $store) {
    $dwordSettings = [ordered]@{
        'pdf_enable'                         = 0   # Sogou PDF entry point
        'aivoice_enable'                     = 0
        'aivoice_bycloud'                    = 0
        'ichatenable'                        = 0
        'gamecenterenable'                   = 0
        'writespiritenable'                  = 0
        'petautorun'                         = 0
        'systoast_enable'                    = 0
        'usafenable'                         = 0
        'gamecenterstatistics'               = 0
        'imepopswitchstatistics'             = 0
        'pdfstatistics'                      = 0
        'medicalservicestatistics'           = 0
        'lawyerservicestatistics'            = 0
        'layoutresourcemismatchstatistics'   = 0
        'umodecommitstatistics'              = 0
        'large_model_statusbar_ichatclick'   = 0
        'wizardpromotion'                    = 0
        'EnableShowJumpSogou'               = 0
    }
    foreach ($k in $dwordSettings.Keys) {
        $cur = (Get-ItemProperty -Path $store -Name $k -ErrorAction SilentlyContinue).$k
        try {
            Set-ItemProperty -Path $store -Name $k -Value $dwordSettings[$k] -Type DWord -ErrorAction Stop
            if ($null -ne $cur -and $cur -ne $dwordSettings[$k]) {
                Write-Log "store.user $k : $cur -> $($dwordSettings[$k])"
            }
        } catch { Write-Log "FAILED store.user $k : $($_.Exception.Message)" 'ERROR' }
    }
    Write-Log "store.user settings enforced ($($dwordSettings.Count) keys)"

    # PDF extension switches live in sub-keys
    $subSwitches = @(
        @{ Path = "$store\pdf_switch";              Name = 'enable_360';       Value = 0;        Type = 'DWord' }
        @{ Path = "$store\pdf_switch\sdkcc";        Name = 'caj_menu_enable';  Value = '0';      Type = 'String' }
        @{ Path = "$store\pdf_switch\sdklc";        Name = 'caj_menu_enable';  Value = 0;        Type = 'DWord' }
        @{ Path = "$store\biz_shellext\biz_pdf";    Name = 'pdf_menu';         Value = 0;        Type = 'DWord' }
        @{ Path = "$store\biz_shellext\biz_pdf";    Name = 'wpspdf.exe';       Value = 0;        Type = 'DWord' }
    )
    foreach ($s in $subSwitches) {
        if (-not (Test-Path $s.Path)) { continue }
        try {
            Set-ItemProperty -Path $s.Path -Name $s.Name -Value $s.Value -Type $s.Type -ErrorAction Stop
            Write-Log "store.user $($s.Name) -> $($s.Value)"
        } catch { Write-Log "FAILED $($s.Path) $($s.Name): $($_.Exception.Message)" 'WARN' }
    }
} else {
    Write-Log "store.user registry key absent" 'SKIP'
}

# ---- 3. News / push notifications ----
$ppup = 'HKCU:\SOFTWARE\SogouInput.ppup'
if (Test-Path $ppup) {
    foreach ($n in @('NewsSwitch', 'NewsNewUser', 'NewsDisabledEx')) {
        try { Set-ItemProperty -Path $ppup -Name $n -Value 0 -Type DWord -ErrorAction Stop; Write-Log "ppup $n -> 0" }
        catch { Write-Log "FAILED ppup $n" 'WARN' }
    }
}

# ---- 4. BT upload ----
$root = 'HKCU:\SOFTWARE\SogouInput'
if (Test-Path $root) {
    try { Set-ItemProperty -Path $root -Name 'UpUseBT' -Value 0 -Type DWord -ErrorAction Stop; Write-Log 'UpUseBT -> 0' }
    catch { Write-Log 'FAILED UpUseBT' 'WARN' }
}

# ---- 5. Bundled component switches ----
$compFiles = @(
    (Join-Path $userRoot 'Components\ComponentConfig.ini')
)
$sogouDir = Get-SogouInputDir
if ($sogouDir) { $compFiles += (Join-Path $sogouDir 'Components\ComponentConfig.ini') }

$comps = [ordered]@{
    'IChatCom'           = 0
    'ISGPetCom'          = 0
    'PicFaceCom'         = 0
    'SystemBeautifyCom'  = 0
    'BizCenterCom'       = 0
    'GameCenterCom'      = 0
}

foreach ($f in $compFiles) {
    if (-not (Test-Path $f)) { continue }
    $doc = Read-TextAuto -Path $f
    $hits = 0
    foreach ($k in $comps.Keys) {
        $rx = "(?m)^$k=.*$"
        if ($doc.Text -match $rx) {
            $doc.Text = [regex]::Replace($doc.Text, $rx, "$k=$($comps[$k])")
            $hits++
        }
    }
    if ($hits -gt 0) {
        Write-TextSameEncoding -Path $f -Text $doc.Text -Encoding $doc.Encoding
        Write-Log "components disabled in $f ($hits keys)"
    } else {
        # The encrypted ComponentConfig.ini in the install dir has no plain keys;
        # leave it alone, it is re-derived from the one above.
        Write-Log "no plain component keys in $f (skipped)" 'SKIP'
    }
}

Write-Log 'step030 finished' 'OK'
if (-not $env:SOGOU_NO_PAUSE) { Write-Host ''; Write-Host "Press Enter to close..." -NoNewline; $null = Read-Host }
