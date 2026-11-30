#requires -Version 5.1
[CmdletBinding()]
param(
    [switch]$Timer,
    [switch]$Inventory,
    [switch]$SkipShaCheck
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if (!$Timer -and !$Inventory) {
    throw 'Select -Timer, -Inventory, or both.'
}

function Set-GrayMatterTimerFix([byte[]]$Image) {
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

function Set-GrayMatterInventoryFix([byte[]]$Image) {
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

function Get-GrayMatterImageHash([byte[]]$Image) {
    $stream = [IO.MemoryStream]::new($Image, $false)
    try {
        (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash
    } finally {
        $stream.Dispose()
    }
}

function Get-GrayMatterPeChecksum([byte[]]$Image) {
    # The caller clears the PE checksum field before summing.
    $words = [uint16[]]::new([int][Math]::Ceiling($Image.Length / 2.0))
    [Buffer]::BlockCopy($Image, 0, $words, 0, $Image.Length)
    [uint64]$sum = 0
    foreach ($word in $words) {
        $sum += $word
    }
    $sum = ($sum -band 0xFFFF) + ($sum -shr 16)
    $sum = ($sum -band 0xFFFF) + ($sum -shr 16)
    [uint32]($sum + $Image.Length)
}

$stockHash = '58B5BB424E471D7341E5724CDAF1E3BD1A6C2109CEF224B4C4C8518F9B8AC25D'
$gamePath = Join-Path $PSScriptRoot 'Game.exe'
$backupPath = Join-Path $PSScriptRoot 'Game.exe.backup'
$checksumOffset = 0x170

if (![IO.File]::Exists($gamePath)) {
    throw 'Place Patch-GrayMatter.ps1 in the folder containing Game.exe.'
}

$lockPath = Join-Path $PSScriptRoot '.gray-matter-patch.lock'
$lock = [IO.FileStream]::new($lockPath, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite,
    [IO.FileShare]::None, 1, [IO.FileOptions]::DeleteOnClose)
try {
    $original = [IO.File]::ReadAllBytes($gamePath)
    $hasBackup = [IO.File]::Exists($backupPath)
    if (!$SkipShaCheck) {
        $gameHash = Get-GrayMatterImageHash $original
        $backupHash = if ($hasBackup) { (Get-FileHash -LiteralPath $backupPath -Algorithm SHA256).Hash }
        if ($gameHash -ne $stockHash -and $backupHash -ne $stockHash) {
            throw 'Neither Game.exe nor Game.exe.backup matches the supported stock Steam SHA-256. Use -SkipShaCheck for a compatible modified build.'
        }
        if ($hasBackup -and $backupHash -ne $stockHash) {
            Write-Warning 'The existing Game.exe.backup does not match the supported stock Steam build. The patcher will preserve it.'
        }
    }

    if ($original.Length -lt ($checksumOffset + 4) -or
        [BitConverter]::ToUInt16($original, 0) -ne 0x5A4D -or
        [BitConverter]::ToInt32($original, 0x3C) -ne 0x118 -or
        [BitConverter]::ToUInt32($original, 0x118) -ne 0x4550 -or
        [BitConverter]::ToUInt16($original, 0x11C) -ne 0x14C -or
        [BitConverter]::ToUInt16($original, 0x130) -ne 0x10B) {
        throw 'Unsupported Game.exe. Expected the 32-bit PE header used by the Steam build.'
    }

    $patched = [byte[]]$original.Clone()
    $results = @(
        if ($Timer) { Set-GrayMatterTimerFix $patched }
        if ($Inventory) { Set-GrayMatterInventoryFix $patched }
    )
    if (!($results.Changed -contains $true)) {
        $results.Message | Write-Output
        return
    }

    [Array]::Clear($patched, $checksumOffset, 4)
    $checksum = Get-GrayMatterPeChecksum $patched
    [Array]::Copy([BitConverter]::GetBytes($checksum), 0, $patched, $checksumOffset, 4)

    $tempPath = Join-Path $PSScriptRoot ('.gray-matter-patch-' + [Guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [IO.File]::WriteAllBytes($tempPath, $patched)
        $current = [IO.File]::ReadAllBytes($gamePath)
        if ([Convert]::ToBase64String($original) -cne [Convert]::ToBase64String($current)) {
            throw 'Game.exe changed while the patcher was running.'
        }

        try {
            if ([IO.File]::Exists($backupPath)) {
                [IO.File]::Replace($tempPath, $gamePath, [NullString]::Value)
            } else {
                [IO.File]::Replace($tempPath, $gamePath, $backupPath)
            }
        } catch [IO.IOException] {
            throw "Could not replace Game.exe. Close Gray Matter and wait for any Steam update to finish. $($_.Exception.Message)"
        }
    } finally {
        [IO.File]::Delete($tempPath)
    }

    $results.Message | Write-Output
    Write-Output "Backup: $backupPath"
} finally {
    $lock.Dispose()
}
