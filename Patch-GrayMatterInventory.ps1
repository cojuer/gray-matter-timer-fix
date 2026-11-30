#requires -Version 5.1
[CmdletBinding()]
param(
    [switch]$SkipShaCheck
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'GrayMatterPatch.Common.ps1')

$offset = 0x28E269
$stockPrefix = '83-7D-80-00-74-2E-8D-4D-D8-E8-49-A1-D8-FF-05-'
$stockSuffix = '-50-6A-FF-6A-02-8B-85-EC-FD-FF-FF-8B-48-18-51'
$followingInstructions = '6A-13-8B-4D-80-E8-6B-95-D9-FF-89-85-98-FD-FF-FF-EB-0A-C7-85-98-FD-FF-FF-00-00-00-00'

# Use the viewport rect already stored at [ebp-28h]. For a positive height,
# (5 * height + 9) / 18 rounds 200 * height / 720 to the nearest pixel.
$runtimeInstructions = [byte[]](
    0x85, 0xC0,                         # test eax, eax (allocation result)
    0x74, 0x30,                         # je   0068EE9Dh (original failure path)
    0x6B, 0x45, 0xE8, 0x05,             # imul eax, [ebp-18h], 5 (height)
    0x83, 0xC0, 0x09,                   # add  eax, 9
    0x99,                               # cdq
    0x6A, 0x12,                         # push 18
    0x59,                               # pop  ecx
    0xF7, 0xF9,                         # idiv ecx
    0x03, 0x45, 0xE0,                   # add  eax, [ebp-20h] (top)
    0x50,                               # push eax (hide Y)
    0x6A, 0xFF,                         # push -1
    0x6A, 0x02,                         # push 2
    0x8B, 0x85, 0xEC, 0xFD, 0xFF, 0xFF, # mov  eax, [ebp-214h]
    0xFF, 0x70, 0x18                    # push dword ptr [eax+18h]
)

Invoke-GrayMatterPatch -GameDirectory $PSScriptRoot -SkipShaCheck:$SkipShaCheck -Patch {
    param([byte[]]$Image)

    if ($Image.Length -lt 0x28E2A7 -or
        [BitConverter]::ToString($Image, 0x28E266, 3) -ne '89-45-80' -or
        [BitConverter]::ToString($Image, 0x28E28B, 28) -ne $followingInstructions) {
        throw 'Unsupported Game.exe. The inventory instruction signature did not match.'
    }

    $current = [BitConverter]::ToString($Image, $offset, $runtimeInstructions.Length)
    if ($current -eq [BitConverter]::ToString($runtimeInstructions)) {
        return @{ Changed = $false; Message = 'Automatic inventory cutoff already applied.' }
    }

    # Accept both the stock operand (200) and the previous fixed-cutoff patch.
    if (!$current.StartsWith($stockPrefix) -or !$current.EndsWith($stockSuffix)) {
        throw 'Unsupported Game.exe. The original inventory cutoff instructions did not match.'
    }

    [Array]::Copy($runtimeInstructions, 0, $Image, $offset, $runtimeInstructions.Length)
    return @{ Changed = $true; Message = 'Applied the automatic inventory cutoff.' }
}
