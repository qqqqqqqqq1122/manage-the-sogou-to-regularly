# Test helper: exercise the shared helpers on a temp copy of a real-ish env.ini
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'common.ps1')

$tmp = Join-Path $env:TEMP ('sogou_test_' + [guid]::NewGuid().ToString('N') + '.ini')
$sample = @"
[Setting]
FontSize=24
LearnNewWord=1
AutoUpdate=1
CloudSendNum=0

[SyncMode]
LearnNewWord=remote
AutoUpdate=remote
FontSize=remote
"@
[IO.File]::WriteAllText($tmp, $sample, [Text.Encoding]::GetEncoding(936))

$vals = @{ 'LearnNewWord' = 0; 'AutoUpdate' = 0; 'CloudSwitch' = 0; 'EnableAdsDispatch' = 0 }
$doc = Read-TextAuto -Path $tmp
$new = Set-IniValues -Text $doc.Text -Values $vals -Section 'SyncMode' -AlsoSetSectionMode
Write-TextSameEncoding -Path $tmp -Text $new -Encoding $doc.Encoding

$check = Read-TextAuto -Path $tmp
Write-Host '--- result ---'
$check.Text -split "`r?`n" | ForEach-Object { Write-Host "  $_" }

$result = $check.Text -replace "`r", ''
$ok = $true
function Fail($m) { Write-Host "FAIL $m" -ForegroundColor Red; $script:ok = $false }
if ($result -notmatch '(?m)^LearnNewWord=0$')          { Fail 'LearnNewWord' }
if ($result -notmatch '(?m)^AutoUpdate=0$')            { Fail 'AutoUpdate' }
if ($result -match '^(LearnNewWord|AutoUpdate)=remote') { Fail 'remote left in SyncMode' }
if ($result -notmatch '(?m)^CloudSwitch=0$')           { Fail 'CloudSwitch missing' }
if ($result -notmatch '(?m)^FontSize=remote$')         { Fail 'unrelated SyncMode key touched' }
if ($result -notmatch '(?m)^FontSize=24$')             { Fail 'FontSize value lost' }
if ($result -notmatch '(?m)^CloudSendNum=0$')          { Fail 'ordinary setting lost' }
$dup = ($result -split "`r?`n" | Where-Object { $_ -match '^(CloudSwitch|EnableAdsDispatch)=' })
if ($dup.Count -ne 2) { Fail "duplicate inserted keys ($($dup.Count) lines)" }

Remove-Item $tmp -Force
if ($ok) { Write-Host 'ALL OK' -ForegroundColor Green } else { Write-Host 'FAILURES' -ForegroundColor Red; exit 1 }
