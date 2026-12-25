# ItR2 BedFix

Co-op sleeping in Into the Radius 2: "all explorers must be near the bed" although they are.
The game wants every player within 2 m of the bed; this mod makes it 10 m. Version 0.1.1.
Not yet tried in the game.

Needs UE4SS. Copy this folder to `IntoTheRadius2\Binaries\Win64\ue4ss\Mods\ItR2BedFix`. The
empty `enabled.txt` in it switches the mod on; `mods.txt` needs no line. Best on every player's
PC: it is not known yet whether the game asks on the host's or on the sleeper's.

Each check writes the old radius and every player's distance to `ue4ss\UE4SS.log`.
To switch the mod off, delete the folder.
