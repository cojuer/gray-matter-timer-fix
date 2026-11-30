#requires -Version 5.1
[CmdletBinding()]
param(
    [switch]$SkipShaCheck
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'GrayMatterPatch.Common.ps1')

$offset = 0x1A6B63
$stockInstructions = '8D-4D-F8-51-FF-15-9C-31-74-00-DF-6D-F0-8B-55-EC-DF-6A-18-DE-F9-DC-0D-A8-B7-7B-00-D9-7D-EA-0F-B7-45-EA-0D-00-0C-00-00-89-45-E4-D9-6D-E4-DF-7D-DC-D9-6D-EA-8B-45-DC-8B-E5-5D-C3'
$timerPatch = [byte[]](
    0xD9, 0x7D, 0xEA, 0x66, 0x8B, 0x45, 0xEA, 0x80, 0xE4, 0xF3,
    0x80, 0xCC, 0x03, 0x66, 0x89, 0x45, 0xE4, 0xD9, 0x6D, 0xE4,
    0xDF, 0x6D, 0xF0, 0xDC, 0x0D, 0xA8, 0xB7, 0x7B, 0x00, 0x8B,
    0x55, 0xEC, 0xDF, 0x6A, 0x18, 0xDE, 0xF9, 0x80, 0x4D, 0xE5,
    0x0C, 0xD9, 0x6D, 0xE4, 0xDF, 0x7D, 0xDC, 0xD9, 0x6D, 0xEA,
    0x8B, 0x45, 0xDC, 0x8B, 0xE5, 0x5D, 0xC3, 0xCC
)

Invoke-GrayMatterPatch -GameDirectory $PSScriptRoot -SkipShaCheck:$SkipShaCheck -Patch {
    param([byte[]]$Image)

    if ($Image.Length -lt ($offset + $timerPatch.Length)) {
        throw 'Unsupported Game.exe. The timer instruction block is missing.'
    }

    $currentInstructions = [BitConverter]::ToString($Image, $offset, $timerPatch.Length)
    if ($currentInstructions -eq [BitConverter]::ToString($timerPatch)) {
        return @{ Changed = $false; Message = 'Timer fix already applied.' }
    }
    if ($currentInstructions -ne $stockInstructions) {
        throw 'Unsupported Game.exe. The timer instructions match neither the stock nor the patched block.'
    }

    [Array]::Copy($timerPatch, 0, $Image, $offset, $timerPatch.Length)
    return @{ Changed = $true; Message = 'Applied the timer fix.' }
}
