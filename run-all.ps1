<#
.SYNOPSIS
    run-all.ps1 - Run steps 010 through 060 in order.

.DESCRIPTION
    step010  back up registry keys and config files
    step020  remove Sogou PDF
    step030  turn off telemetry / cloud input / ads / auto-update in the IME
    step040  block it from coming back (ACLs, firewall, service)
    step050  set a clean default PDF handler
    step060  verify and write a report

    Run with -WhatIf-style caution: this script modifies the system. Read
    README.md first.

.PARAMETER Handler
    PDF handler ProgID for step050. Auto-detected when omitted.

.PARAMETER KeepUserData
    Pass through to step020: keep the fastpdf_sogou / xpdf data folders.

.PARAMETER SkipBackup
    Not recommended. Skips step010.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\run-all.ps1
#>
param(
    [string]$Handler,
    [switch]$KeepUserData,
    [switch]$SkipBackup
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

$env:SOGOU_NO_PAUSE = '1'   # run non-interactively; only the last step pauses

function Invoke-Step {
    param([string]$Name, [string[]]$ExtraArgs = @())
    $path = Join-Path $PSScriptRoot $Name
    if (-not (Test-Path $path)) { throw "missing script: $path" }
    Write-Host ''
    Write-Host ('=' * 72)
    Write-Host "RUN $Name $($ExtraArgs -join ' ')"
    Write-Host ('=' * 72)
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $path @ExtraArgs
    if ($LASTEXITCODE -ne 0) { throw "$Name exited with code $LASTEXITCODE" }
}

try {
    if (-not $SkipBackup) { Invoke-Step 'step010_backup.ps1' }
    else { Write-Host 'step010 skipped by request' -ForegroundColor Yellow }

    $pdfArgs = @()
    if ($KeepUserData) { $pdfArgs += '-KeepUserData' }
    Invoke-Step 'step020_remove_pdf.ps1' -ExtraArgs $pdfArgs
    Invoke-Step 'step030_tame_ime.ps1'
    Invoke-Step 'step040_block_reinstall.ps1'

    $a = @()
    if ($Handler) { $a += @('-Handler', $Handler) }
    Invoke-Step 'step050_pdf_association.ps1' -ExtraArgs $a

    Invoke-Step 'step060_verify.ps1'

    Write-Host ''
    Write-Host 'All steps finished. See .\reports\ for the latest verification report.' -ForegroundColor Green
} catch {
    Write-Host ''
    Write-Host "STOPPED: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host 'Nothing further was changed. Fix the problem and re-run; backups from step010 are untouched.' -ForegroundColor Yellow
    exit 1
}
