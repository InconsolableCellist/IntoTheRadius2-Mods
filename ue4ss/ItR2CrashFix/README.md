# ItR2 CrashFix

Into the Radius 2 can crash in its own code that decides which distant scenery to draw. The
crash is in a faster, cached version of that code which the game switches on while playing.
This mod keeps the game on the standard Unreal version. It may cost a little speed. Version 0.1.0.
Not yet tried in the game.

It only helps against this one crash, and only on the PC it is installed on.

Needs UE4SS. Copy this folder to `IntoTheRadius2\Binaries\Win64\ue4ss\Mods\ItR2CrashFix`. The
empty `enabled.txt` in it switches the mod on; `mods.txt` needs no line.

`ue4ss\UE4SS.log` should say `[ItR2CrashFix] working: the cached method is off`.
To switch the mod off, delete the folder and restart the game.
