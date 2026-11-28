#requires -Version 5.1
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$originalHash = '58B5BB424E471D7341E5724CDAF1E3BD1A6C2109CEF224B4C4C8518F9B8AC25D'
$patchedHash = 'E4FFE77929B19A3EFA3C5173F83DA3969C2EC158DD5658721B40B9C98D0BF540'

$gamePath = Join-Path $PSScriptRoot 'Game.exe'
if (!(Test-Path -LiteralPath $gamePath -PathType Leaf)) {
    throw 'Place Patch-GrayMatter.ps1 in the folder containing Game.exe.'
}

# Hash the same bytes that will be patched.
$originalBytes = [System.IO.File]::ReadAllBytes($gamePath)
$inputStream = [System.IO.MemoryStream]::new($originalBytes, $false)
try {
    $inputHash = (Get-FileHash -InputStream $inputStream -Algorithm SHA256).Hash
} finally {
    $inputStream.Dispose()
}

if ($inputHash -eq $patchedHash) {
    Write-Output "Already patched: $gamePath"
    return
}
if ($inputHash -ne $originalHash) {
    throw "Unsupported Game.exe. SHA-256: $inputHash"
}

# This replaces the 58 bytes after the first QueryPerformanceCounter call.
# See README.md for the original and patched instruction sequences.
$timerPatch = [byte[]](
    0xD9, 0x7D, 0xEA, 0x66, 0x8B, 0x45, 0xEA, 0x80, 0xE4, 0xF3,
    0x80, 0xCC, 0x03, 0x66, 0x89, 0x45, 0xE4, 0xD9, 0x6D, 0xE4,
    0xDF, 0x6D, 0xF0, 0xDC, 0x0D, 0xA8, 0xB7, 0x7B, 0x00, 0x8B,
    0x55, 0xEC, 0xDF, 0x6A, 0x18, 0xDE, 0xF9, 0x80, 0x4D, 0xE5,
    0x0C, 0xD9, 0x6D, 0xE4, 0xDF, 0x7D, 0xDC, 0xD9, 0x6D, 0xEA,
    0x8B, 0x45, 0xDC, 0x8B, 0xE5, 0x5D, 0xC3, 0xCC
)
$bytes = [byte[]]$originalBytes.Clone()
[Array]::Copy($timerPatch, 0, $bytes, 0x1A6B63, $timerPatch.Length)

# Set the known PE checksum for this exact patched build (0x004191DC).
$bytes[0x170] = 0xDC
$bytes[0x171] = 0x91

$backupPath = Join-Path $PSScriptRoot 'Game.exe.backup'
$tempPath = Join-Path $PSScriptRoot ('.gray-matter-' + [Guid]::NewGuid().ToString('N') + '.tmp')
$stream = [System.IO.File]::Open($tempPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write)
try {
    try {
        $stream.Write($bytes, 0, $bytes.Length)
    } finally {
        $stream.Dispose()
    }

    $outputHash = (Get-FileHash -LiteralPath $tempPath -Algorithm SHA256).Hash
    if ($outputHash -ne $patchedHash) {
        throw "New executable failed SHA-256 verification. Expected $patchedHash, got $outputHash."
    }

    [System.IO.File]::WriteAllBytes($backupPath, $originalBytes)
    if ((Get-FileHash -LiteralPath $gamePath -Algorithm SHA256).Hash -ne $originalHash) {
        throw "The executable changed while the patcher was running: '$gamePath'."
    }

    try {
        # Replace from the same directory.
        [System.IO.File]::Replace($tempPath, $gamePath, [NullString]::Value)
    } catch [System.IO.IOException] {
        throw "Could not replace '$gamePath'. Close Gray Matter and wait for any Steam update or verification to finish before retrying. $($_.Exception.Message)"
    }
} finally {
    [System.IO.File]::Delete($tempPath)
}

Write-Output "Patched: $gamePath"
Write-Output "Original backup: $backupPath"
Write-Output "SHA-256: $patchedHash"
