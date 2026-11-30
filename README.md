# Gray Matter fixes

PowerShell patcher for the Steam release of Gray Matter. It includes fixes for the timer, inventory, and journal.

## Contents

- [Timer fix](#timer-fix)
- [Inventory fix](#inventory-fix)
- [Journal fix](#journal-fix)

## Download and run

Close the game and save [Patch-GrayMatter.ps1](Patch-GrayMatter.ps1) beside `Game.exe`. Save the launcher you want in the same folder and double-click it.

| Apply | Launcher |
| --- | --- |
| Timer fix | [Patch-GrayMatter.cmd](Patch-GrayMatter.cmd) |
| Resolution fixes (inventory and journal) | [Patch-GrayMatterResolution.cmd](Patch-GrayMatterResolution.cmd) |
| All fixes | [Patch-GrayMatterAll.cmd](Patch-GrayMatterAll.cmd) |

Run the script directly in PowerShell to select any combination of `-Timer`, `-Inventory`, and `-Journal`. For a compatible modified build, add `-SkipShaCheck` to any launcher or to the PowerShell command. The selected patches still check their expected instruction bytes.

```powershell
.\Patch-GrayMatter.ps1 -Timer -Inventory -Journal
```

## Timer fix

The timer fix addresses low FPS after long Windows uptimes.

### Apply the timer fix

Double-click [Patch-GrayMatter.cmd](Patch-GrayMatter.cmd) or run `.\Patch-GrayMatter.ps1 -Timer`, then launch the game through Steam.

The script backs up the original as `Game.exe.backup` beside `Game.exe` and replaces `Game.exe` with the patched version. If Steam restores original executable, you can run the patcher again.


To undo changes, manually replace patched binary with version from backup.

### Timer issue and solutions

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

### What the timer patch changes

| File offset | Bytes changed | Purpose |
| --- | ---: | --- |
| `0x1A6B63–0x1A6B9C` | 58 | Timer routine, preferred virtual addresses `0x005A7763–0x005A779C` |

#### Assembly before the patch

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

#### Assembly after the patch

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

## Inventory fix

The inventory bar closes when the cursor reaches a fixed distance of 200 pixels below the viewport's top. At higher resolutions, the bar grows while that distance stays fixed. With this fix, the game calculates the proper cutoff in runtime.

### Apply the inventory fix

Double-click [Patch-GrayMatterResolution.cmd](Patch-GrayMatterResolution.cmd) to apply the inventory and journal fixes together. For the inventory fix on its own, run `.\Patch-GrayMatter.ps1 -Inventory`. Then launch the game through Steam.

The script backs up the original as `Game.exe.backup` beside `Game.exe` and replaces `Game.exe` with the patched version. If Steam restores original executable, you can run the patcher again.

To undo changes, manually replace patched binary with version from backup.

### What the inventory patch changes

| File offset | Bytes changed | Purpose |
| --- | ---: | --- |
| `0x28E269–0x28E28A` | 34 | Calculates the hide threshold as `viewportTop + round(200 × viewportHeight / 720)` |

The patch rewrites the existing instruction block in place and recalculates the PE checksum.

## Journal fix

At higher resolutions, Sam's diary uses the screen font scale when it measures and draws handwriting onto a fixed-size page texture. This makes text overflow and pushes entries and dividers out of place. The fix uses the original `1.0` font scale for both operations, then restores the screen font scale.

### Apply the journal fix

Double-click [Patch-GrayMatterResolution.cmd](Patch-GrayMatterResolution.cmd) to apply both resolution fixes. For the journal fix on its own, run `.\Patch-GrayMatter.ps1 -Journal`.

### What the journal patch changes

The patch rewrites the diary text-drawing helper and redirects three measurement calls to a helper in the executable's existing code-section padding. The patcher updates the code section's declared size and recalculates the PE checksum.

### Troubleshooting

If PowerShell says the downloaded script is unsigned, review it and remove its download marker from the game folder. Then run the launcher again. [Microsoft's Unblock-File documentation](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.utility/unblock-file?view=powershell-5.1)

```powershell
Unblock-File -LiteralPath .\Patch-GrayMatter.ps1
```
