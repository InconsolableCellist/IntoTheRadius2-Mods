# ItR2 CrashFix

Into the Radius 2 can crash in its own code that decides which distant scenery to draw. The
crash is in a faster, cached version of that code which the game has on from the start.
This mod keeps the game on the standard Unreal version. It may cost a little speed. Version 0.1.1.
Tried in the game: the setting stays off through the menu and hub loads. Whether the crash is gone
is for longer co-op sessions to show.

It only helps against this one crash, and only on the PC it is installed on.

Needs UE4SS. Copy this folder to `IntoTheRadius2\Binaries\Win64\ue4ss\Mods\ItR2CrashFix`. The
empty `enabled.txt` in it switches the mod on; `mods.txt` needs no line.

`ue4ss\UE4SS.log` should say `[ItR2CrashFix] working: the cached method is off`.
To switch the mod off, delete the folder and restart the game.
