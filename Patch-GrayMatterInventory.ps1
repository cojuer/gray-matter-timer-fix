#requires -Version 5.1
[CmdletBinding()]
param(
    [ValidateRange(1, 65535)]
    [int]$VerticalResolution,

    [switch]$SkipShaCheck
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'GrayMatterPatch.Common.ps1')

if (!$PSBoundParameters.ContainsKey('VerticalResolution')) {
    $documents = [Environment]::GetFolderPath('MyDocuments')
    if (!$documents) {
        throw 'Could not locate Documents. Pass -VerticalResolution or save a resolution in config.exe.'
    }
    $profilePath = Join-Path $documents 'GrayMatter\Profile.dat'
    if (!(Test-Path -LiteralPath $profilePath -PathType Leaf)) {
        throw "No profile found at '$profilePath'. Pass -VerticalResolution or save a resolution in config.exe."
    }
    $profileBytes = [IO.File]::ReadAllBytes($profilePath)
    if ($profileBytes.Length -lt 12 -or [BitConverter]::ToUInt16($profileBytes, 10) -eq 0) {
        throw "Could not read the resolution from '$profilePath'. Pass -VerticalResolution or save a resolution in config.exe."
    }
    $VerticalResolution = [BitConverter]::ToUInt16($profileBytes, 10)
    $resolutionSource = $profilePath
} else {
    $resolutionSource = '-VerticalResolution'
}

$cutoff = [Math]::Max(1, [int][Math]::Round(200 * $VerticalResolution / 720.0, [MidpointRounding]::AwayFromZero))
$signatureOffset = 0x28E26F
$immediateOffset = 0x28E278
$prefix = '8D-4D-D8-E8-49-A1-D8-FF-05'
$suffix = '50-6A-FF-6A-02-8B-85-EC-FD-FF-FF-8B-48-18-51-6A-13-8B-4D-80-E8-6B-95-D9-FF'

Write-Output "Vertical resolution: $VerticalResolution ($resolutionSource)"
Invoke-GrayMatterPatch -GameDirectory $PSScriptRoot -SkipShaCheck:$SkipShaCheck -Patch {
    param([byte[]]$Image)

    if ($Image.Length -lt ($immediateOffset + 4 + 25) -or
        [BitConverter]::ToString($Image, $signatureOffset, 9) -ne $prefix -or
        [BitConverter]::ToString($Image, ($immediateOffset + 4), 25) -ne $suffix) {
        throw 'Unsupported Game.exe. The inventory instruction signature did not match.'
    }

    $currentCutoff = [BitConverter]::ToInt32($Image, $immediateOffset)
    if ($currentCutoff -eq $cutoff) {
        return @{ Changed = $false; Message = "Inventory cutoff already set to $cutoff px." }
    }

    [Array]::Copy([BitConverter]::GetBytes([int]$cutoff), 0, $Image, $immediateOffset, 4)
    return @{ Changed = $true; Message = "Inventory cutoff changed from $currentCutoff to $cutoff px." }
}
