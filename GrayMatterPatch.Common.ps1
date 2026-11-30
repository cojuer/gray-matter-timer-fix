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

function Invoke-GrayMatterPatch {
    param(
        [string]$GameDirectory,
        [switch]$SkipShaCheck,
        [scriptblock]$Patch
    )

    $stockHash = '58B5BB424E471D7341E5724CDAF1E3BD1A6C2109CEF224B4C4C8518F9B8AC25D'
    $gamePath = Join-Path $GameDirectory 'Game.exe'
    $backupPath = Join-Path $GameDirectory 'Game.exe.backup'
    $checksumOffset = 0x170

    if (![IO.File]::Exists($gamePath)) {
        throw 'Place the patcher and GrayMatterPatch.Common.ps1 in the folder containing Game.exe.'
    }

    $lockPath = Join-Path $GameDirectory '.gray-matter-patch.lock'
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
        $result = & $Patch $patched
        if (!$result.Changed) {
            Write-Output $result.Message
            return
        }

        [Array]::Clear($patched, $checksumOffset, 4)
        $checksum = Get-GrayMatterPeChecksum $patched
        [Array]::Copy([BitConverter]::GetBytes($checksum), 0, $patched, $checksumOffset, 4)

        $tempPath = Join-Path $GameDirectory ('.gray-matter-patch-' + [Guid]::NewGuid().ToString('N') + '.tmp')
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

        Write-Output $result.Message
        Write-Output "Backup: $backupPath"
    } finally {
        $lock.Dispose()
    }
}
