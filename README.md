# Gray Matter timer fix

Gray Matter runs with low FPS after Windows has been running for several days. This script patches  supported local installation (tested for Steam version). The patcher is a PowerShell script (no network calls) and small cmd wrapper. 

## Apply the patch

1. Save [Patch-GrayMatter.cmd](Patch-GrayMatter.cmd) and [Patch-GrayMatter.ps1](Patch-GrayMatter.ps1) next to `Game.exe`.
2. Double-click `Patch-GrayMatter.cmd`. The window stays open so you can read the result.
3. Launch the game as usual through Steam.

The script backs up the original as `Game.exe.backup` beside `Game.exe` and replaces `Game.exe` with the patched version. If Steam restores original executable, you can run the patcher again.

You can also run the PowerShell script without `.cmd` wrapper from the game folder:

```powershell
.\Patch-GrayMatter.ps1
```

To undo changes, manually replace patched binary with version from backup.

## Troubleshooting

If PowerShell says the downloaded script is unsigned, review the script and run this from the game folder to remove its download marker. [Microsoft's Unblock-File documentation](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.utility/unblock-file?view=powershell-5.1)

```powershell
Unblock-File -LiteralPath .\Patch-GrayMatter.ps1
```

Then double-click `Patch-GrayMatter.cmd` again.

## Issue and solutions 

Reason for this issue:
- game uses legacy instructions for floating-point calculations (x87);
- x87 instructions are controlled by per-thread register called x87 FPU control word. This register governs precision, rounding and etc.
- Direct3D 9 sets control word to use single-precision for performance purposes;
- loss of precision causes the function getting clock time to produce heavily rounded values in milliseconds: for example, if it produced value A ms, the next distinct timestamp could be A + 128ms.
- gaps between time values influence periods between frames causing game to run in low FPS.

Patcher solution: increase precision temporarily when calculating time.

Other possible solutions without patching are:
- restarting computer;
- providing fake time to application as discussed here: [Community report and uptime workaround](https://steamcommunity.com/app/61520/discussions/0/583932755647277897/)

## What changes

| File offset | Bytes changed | Purpose |
| --- | ---: | --- |
| `0x170–0x171` | 2 | PE checksum, from `0x00410709` to `0x004191DC` |
| `0x1A6B63–0x1A6B9C` | 58 | Timer routine, preferred virtual addresses `0x005A7763–0x005A779C` |

### Assembly before the patch

```asm
lea     ecx, [ebp-8]
push    ecx
call    dword ptr [0074319Ch]       ; Second counter sample, unused
fild    qword ptr [ebp-10h]
mov     edx, [ebp-14h]
fild    qword ptr [edx+18h]
fdivp   st(1), st                   ; ticks / frequency
fmul    qword ptr [007BB7A8h]       ; multiply by 1000.0
fnstcw  word ptr [ebp-16h]
movzx   eax, word ptr [ebp-16h]
or      eax, 0C00h
mov     dword ptr [ebp-1Ch], eax
fldcw   word ptr [ebp-1Ch]          ; truncate for the integer conversion
fistp   qword ptr [ebp-24h]
fldcw   word ptr [ebp-16h]
mov     eax, [ebp-24h]
mov     esp, ebp
pop     ebp
ret
```

### Assembly after the patch

```asm
fnstcw  word ptr [ebp-16h]
mov     ax, word ptr [ebp-16h]
and     ah, 0F3h                    ; round to nearest
or      ah, 03h                     ; extended precision
mov     word ptr [ebp-1Ch], ax
fldcw   word ptr [ebp-1Ch]          ; set control word with extended precision
fild    qword ptr [ebp-10h]
fmul    qword ptr [007BB7A8h]       ; ticks * 1000.0
mov     edx, [ebp-14h]
fild    qword ptr [edx+18h]
fdivp   st(1), st                   ; divide by frequency
or      byte ptr [ebp-1Bh], 0Ch
fldcw   word ptr [ebp-1Ch]          ; truncate for the integer conversion
fistp   qword ptr [ebp-24h]
fldcw   word ptr [ebp-16h]          ; restore original settings
mov     eax, [ebp-24h]
mov     esp, ebp
pop     ebp
ret
int     3                           ; padding
```
