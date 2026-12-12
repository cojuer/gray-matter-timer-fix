#requires -Version 5.1
[CmdletBinding()]
param(
    [switch]$Timer,
    [switch]$Inventory,
    [switch]$Journal,
    [switch]$SkipShaCheck
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if (!$Timer -and !$Inventory -and !$Journal) {
    throw 'Select at least one fix with -Timer, -Inventory, or -Journal.'
}

function Set-GrayMatterTimerFix([byte[]]$Image) {
    $offset = 0x1A6B63
    $stockInstructions = '8D-4D-F8-51-FF-15-9C-31-74-00-DF-6D-F0-8B-55-EC-DF-6A-18-DE-F9-DC-0D-A8-B7-7B-00-D9-7D-EA-0F-B7-45-EA-0D-00-0C-00-00-89-45-E4-D9-6D-E4-DF-7D-DC-D9-6D-EA-8B-45-DC-8B-E5-5D-C3'
    $timerPatch = [byte[]](
        0xD9, 0x7D, 0xEA,                   # fnstcw word ptr [ebp-16h] (save the original x87 control word)
        0x66, 0x8B, 0x45, 0xEA,             # mov    ax, [ebp-16h]
        0x80, 0xE4, 0xF3,                   # and    ah, 0F3h (round to nearest)
        0x80, 0xCC, 0x03,                   # or     ah, 03h (extended precision)
        0x66, 0x89, 0x45, 0xE4,             # mov    [ebp-1Ch], ax
        0xD9, 0x6D, 0xE4,                   # fldcw  word ptr [ebp-1Ch] (apply the temporary settings)
        0xDF, 0x6D, 0xF0,                   # fild   qword ptr [ebp-10h] (load counter ticks)
        0xDC, 0x0D, 0xA8, 0xB7, 0x7B, 0x00, # fmul   qword ptr [007BB7A8h] (multiply by 1000.0)
        0x8B, 0x55, 0xEC,                   # mov    edx, [ebp-14h]
        0xDF, 0x6A, 0x18,                   # fild   qword ptr [edx+18h] (load counter frequency)
        0xDE, 0xF9,                         # fdivp  st(1), st (divide by frequency to get milliseconds)
        0x80, 0x4D, 0xE5, 0x0C,             # or     byte ptr [ebp-1Bh], 0Ch (truncate on conversion)
        0xD9, 0x6D, 0xE4,                   # fldcw  word ptr [ebp-1Ch]
        0xDF, 0x7D, 0xDC,                   # fistp  qword ptr [ebp-24h] (store integer milliseconds)
        0xD9, 0x6D, 0xEA,                   # fldcw  word ptr [ebp-16h] (restore the original settings)
        0x8B, 0x45, 0xDC,                   # mov    eax, [ebp-24h] (return the low 32 bits)
        0x8B, 0xE5,                         # mov    esp, ebp
        0x5D,                               # pop    ebp
        0xC3,                               # ret
        0xCC                                # int    3 (pad the original block)
    )

    # The executable must contain the full 58-byte timer routine at this offset.
    if ($Image.Length -lt ($offset + $timerPatch.Length)) {
        throw 'Unsupported Game.exe. The timer instruction block is missing.'
    }

    # Patched bytes mean there is nothing to write. Only the stock bytes can be replaced.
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

    # 0x28E2A7 is the first byte after the checked instructions.
    # 0x28E266 stores the allocation result in [ebp-80h] and leaves it in EAX for our test.
    # 0x28E28B begins the remaining hide-action arguments, constructor call, and failure path.
    if ($Image.Length -lt 0x28E2A7 -or
        [BitConverter]::ToString($Image, 0x28E266, 3) -ne '89-45-80' -or
        [BitConverter]::ToString($Image, 0x28E28B, 28) -ne $followingInstructions) {
        throw 'Unsupported Game.exe. The inventory instruction signature did not match.'
    }

    # Compare the entire rewritten block to detect the runtime fix on reruns.
    $current = [BitConverter]::ToString($Image, $offset, $runtimeInstructions.Length)
    if ($current -eq [BitConverter]::ToString($runtimeInstructions)) {
        return @{ Changed = $false; Message = 'Automatic inventory cutoff already applied.' }
    }

    # Check the original instructions on both sides of the four-byte cutoff operand.
    # Ignoring that operand accepts stock (200) and every previous fixed-cutoff patch.
    if (!$current.StartsWith($stockPrefix) -or !$current.EndsWith($stockSuffix)) {
        throw 'Unsupported Game.exe. The original inventory cutoff instructions did not match.'
    }

    [Array]::Copy($runtimeInstructions, 0, $Image, $offset, $runtimeInstructions.Length)
    return @{ Changed = $true; Message = 'Applied the automatic inventory cutoff.' }
}

function ConvertFrom-HexBytes([string]$Hex) {
    foreach ($pair in ($Hex.Trim() -split '\s+')) {
        [Convert]::ToByte($pair, 16)
    }
}

function Set-GrayMatterJournalFix([byte[]]$Image) {
    $offset = 0x2A2A00
    $textSizeOffset = 0x218
    $helperOffset = 0x341F20

    # Diary text helper at 0x006A3600. Its only caller draws text onto a diary page.
    $stock = [byte[]](ConvertFrom-HexBytes @'
55 8B EC 83 EC 14 89 4D F0 8B 45 10 50 8B 4D F0
81 C1 B4 0B 00 00 E8 15 D4 D7 FF 89 45 FC 6A 00
51 8B CC 89 65 F8 8B 55 18 52 E8 21 E0 D7 FF
8B 45 14 50 51 D9 EE D9 1C 24 83 EC 14 8B CC 89
65 F4 8B 55 0C 52 E8 76 04 D7 FF 89 45 EC 6A 00
8B 45 08 50 8B 4D F0 81 C1 CC 0B 00 00 E8 CF E4
FB FF 50 8B 4D FC E8 E6 E2 FE FF 8B E5 5D C2 14 00
'@)

    # Build the same draw arguments with fewer stack temporaries. Save the global
    # text scale at 0x007FA064, use 1.0 for the texture draw, then restore it.
    $replacement = [byte[]](
        0x55,                                                       # push ebp
        0x8B, 0xEC,                                                 # mov  ebp, esp
        0x53,                                                       # push ebx
        0x56,                                                       # push esi
        0x8B, 0xD9,                                                 # mov  ebx, ecx (keep the diary object)
        0xFF, 0x75, 0x10,                                           # push dword ptr [ebp+10h] (font index)
        0x8D, 0x8B, 0xB4, 0x0B, 0x00, 0x00,                         # lea  ecx, [ebx+0BB4h] (font table)
        0xE8, 0x1B, 0xD4, 0xD7, 0xFF,                               # call 00420A30h (look up the font)
        0x8B, 0xF0,                                                 # mov  esi, eax (keep the font)
        0xFF, 0x35, 0x64, 0xA0, 0x7F, 0x00,                         # push dword ptr [007FA064h] (save the screen font scale)
        0x6A, 0x00,                                                 # push 0
        0x51,                                                       # push ecx (reserve four bytes for the color argument)
        0x8B, 0xCC,                                                 # mov  ecx, esp
        0xFF, 0x75, 0x18,                                           # push dword ptr [ebp+18h] (source color)
        0xE8, 0x26, 0xE0, 0xD7, 0xFF,                               # call 00421650h (construct the color argument)
        0xFF, 0x75, 0x14,                                           # push dword ptr [ebp+14h]
        0x6A, 0x00,                                                 # push 0 (floating-point zero)
        0x83, 0xEC, 0x14,                                           # sub  esp, 14h (reserve the rectangle argument)
        0x8B, 0xCC,                                                 # mov  ecx, esp
        0xFF, 0x75, 0x0C,                                           # push dword ptr [ebp+0Ch] (source rectangle)
        0xE8, 0x84, 0x04, 0xD7, 0xFF,                               # call 00413AC0h (copy the rectangle)
        0x6A, 0x00,                                                 # push 0
        0xFF, 0x75, 0x08,                                           # push dword ptr [ebp+8] (text index)
        0x8D, 0x8B, 0xCC, 0x0B, 0x00, 0x00,                         # lea  ecx, [ebx+0BCCh] (text table)
        0xE8, 0xE4, 0xE4, 0xFB, 0xFF,                               # call 00661B30h (look up the text)
        0x50,                                                       # push eax (text)
        0x8B, 0xCE,                                                 # mov  ecx, esi (font)
        0xC7, 0x05, 0x64, 0xA0, 0x7F, 0x00, 0x00, 0x00, 0x80, 0x3F, # mov  dword ptr [007FA064h], 3F800000h (scale 1.0)
        0xE8, 0xF2, 0xE2, 0xFE, 0xFF,                               # call 00691950h (draw text onto the page texture)
        0x8F, 0x05, 0x64, 0xA0, 0x7F, 0x00,                         # pop  dword ptr [007FA064h] (restore the screen font scale)
        0x5E,                                                       # pop  esi
        0x5B,                                                       # pop  ebx
        0x5D,                                                       # pop  ebp
        0xC2, 0x14, 0x00,                                           # ret  14h (discard the five original arguments)
        0xCC, 0xCC, 0xCC, 0xCC, 0xCC, 0xCC                          # int  3 (six bytes of padding)
    )

    # Pagination measures the two dialogue blocks and the divider with the same
    # global font scale. Route those three calls through a diary-only wrapper
    # that measures at 1.0 and then restores the screen font scale.
    $measurementCalls = @(
        @{ Offset = 0x2A6F41; Stock = 'E8-0A-97-FE-FF'; Patched = 'E8 DA AF 09 00' }
        @{ Offset = 0x2A7079; Stock = 'E8-D2-95-FE-FF'; Patched = 'E8 A2 AE 09 00' }
        @{ Offset = 0x2A74A4; Stock = 'E8-A7-91-FE-FF'; Patched = 'E8 77 AA 09 00' }
    )
    $measureHelper = [byte[]](
        0x55,                                                       # push ebp
        0x8B, 0xEC,                                                 # mov  ebp, esp
        0xFF, 0x35, 0x64, 0xA0, 0x7F, 0x00,                         # push dword ptr [007FA064h] (save the screen font scale)
        0xFF, 0x75, 0x14,                                           # push dword ptr [ebp+14h] (forward the fourth argument)
        0xFF, 0x75, 0x10,                                           # push dword ptr [ebp+10h] (forward the third argument)
        0xFF, 0x75, 0x0C,                                           # push dword ptr [ebp+0Ch] (forward the second argument)
        0xFF, 0x75, 0x08,                                           # push dword ptr [ebp+8] (forward the first argument)
        0xC7, 0x05, 0x64, 0xA0, 0x7F, 0x00, 0x00, 0x00, 0x80, 0x3F, # mov  dword ptr [007FA064h], 3F800000h (scale 1.0)
        0xE8, 0x0C, 0xE7, 0xF4, 0xFF,                               # call 00691250h (measure text in page coordinates)
        0x8F, 0x05, 0x64, 0xA0, 0x7F, 0x00,                         # pop  dword ptr [007FA064h] (restore the screen font scale)
        0x5D,                                                       # pop  ebp
        0xC2, 0x10, 0x00                                            # ret  10h (discard the four original arguments)
    )
    $stockTextSize = 0x341B1D
    # Extend .text into its existing zero-filled file padding to include the helper.
    # The next section starts at the same address and SizeOfImage stays valid.
    $patchedTextSize = $helperOffset - 0x400 + $measureHelper.Length

    # The drawing helper must fit its old block, and the file must contain the full
    # padding range reserved for the measurement helper.
    # The header checks follow in file-offset order.
    # 0x14C  ImageBase. The journal instructions use absolute addresses based at 0x00400000.
    # 0x210  First section name. The measurement helper belongs in the .text code section.
    # 0x21C  .text virtual address relative to ImageBase. Used to locate the helper at runtime.
    # 0x220  .text raw size. Bounds the section's bytes on disk, including padding.
    # 0x224  .text raw file offset. Used to translate the helper's file offset to a virtual address.
    # 0x244  .rdata virtual address. Verifies where the next section begins.
    # Two code signatures follow the header checks.
    # 0x1D80    The setter for the global font multiplier still writes to 0x007FA064.
    # 0x2A2C22  The journal page renderer still calls the drawing helper we replace.
    if ($replacement.Length -ne $stock.Length -or $Image.Length -lt ($helperOffset + $measureHelper.Length) -or
        [BitConverter]::ToUInt32($Image, 0x14C) -ne 0x00400000 -or
        [BitConverter]::ToString($Image, 0x210, 8) -ne '2E-74-65-78-74-00-00-00' -or
        [BitConverter]::ToUInt32($Image, 0x21C) -ne 0x1000 -or
        [BitConverter]::ToUInt32($Image, 0x220) -ne 0x341C00 -or
        [BitConverter]::ToUInt32($Image, 0x224) -ne 0x400 -or
        [BitConverter]::ToUInt32($Image, 0x244) -ne 0x343000 -or
        [BitConverter]::ToString($Image, 0x1D80, 14) -ne '55-8B-EC-D9-45-08-D9-1D-64-A0-7F-00-5D-C3' -or
        [BitConverter]::ToString($Image, 0x2A2C22, 5) -ne 'E8-D9-FD-FF-FF') {
        throw 'Unsupported Game.exe. The Steam build header or journal code signature did not match.'
    }

    # Accept either the stock drawing helper or the existing draw-only fix.
    $current = [BitConverter]::ToString($Image, $offset, $stock.Length)
    $drawPatched = $current -eq [BitConverter]::ToString($replacement)
    if (!$drawPatched -and $current -ne [BitConverter]::ToString($stock)) {
        throw 'Unsupported Game.exe. The original journal text helper did not match.'
    }

    # The extended .text virtual size must have our exact measurement helper.
    # The stock virtual size must have zeros in the padding where we will write it.
    $textSize = [BitConverter]::ToUInt32($Image, $textSizeOffset)
    $helperBytes = [BitConverter]::ToString($Image, $helperOffset, $measureHelper.Length)
    $measurementPatched = $textSize -eq $patchedTextSize
    if ($measurementPatched) {
        if ($helperBytes -ne [BitConverter]::ToString($measureHelper)) {
            throw 'Unsupported Game.exe. The journal measurement helper did not match.'
        }
    } elseif ($textSize -ne $stockTextSize -or $helperBytes -ne [BitConverter]::ToString([byte[]]::new($measureHelper.Length))) {
        throw 'Unsupported Game.exe. The expected executable padding for the measurement helper is unavailable.'
    }

    foreach ($call in $measurementCalls) {
        # Each 5-byte CALL must target the original routine or our helper, as indicated by .text's size.
        $expectedCall = if ($measurementPatched) { $call.Patched.Replace(' ', '-') } else { $call.Stock }
        if ([BitConverter]::ToString($Image, $call.Offset, 5) -ne $expectedCall) {
            throw ('Unsupported Game.exe. The journal measurement call at 0x{0:X} did not match.' -f $call.Offset)
        }
    }
    if ($drawPatched -and $measurementPatched) {
        return @{ Changed = $false; Message = 'Journal text scaling and layout fix already applied.' }
    }

    [Array]::Copy($replacement, 0, $Image, $offset, $replacement.Length)
    [Array]::Copy($measureHelper, 0, $Image, $helperOffset, $measureHelper.Length)
    [Array]::Copy([BitConverter]::GetBytes([uint32]$patchedTextSize), 0, $Image, $textSizeOffset, 4)
    foreach ($call in $measurementCalls) {
        $instruction = [byte[]](ConvertFrom-HexBytes $call.Patched)
        [Array]::Copy($instruction, 0, $Image, $call.Offset, $instruction.Length)
    }
    return @{ Changed = $true; Message = 'Applied the journal text scaling and layout fix.' }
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
    # Keep the low 16 bits and add the carry from above bit 15. Fold again for any new carry.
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

    # Require enough bytes for the checksum and check the Steam build's PE header.
    # 0x00   DOS signature, the ASCII bytes MZ.
    # 0x3C   e_lfanew, the file offset of the PE signature.
    # 0x118  PE signature, the ASCII bytes PE followed by two zero bytes.
    # 0x11C  COFF Machine value 0x014C, which identifies x86.
    # 0x130  Optional Header Magic 0x010B, which identifies PE32.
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
        if ($Journal) { Set-GrayMatterJournalFix $patched }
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
