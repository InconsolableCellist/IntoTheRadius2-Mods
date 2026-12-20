# Into the Radius 2 mods: avatars, VisualCues, BedFix

Close the game first. Every player needs the same package, above all the host.

## With the mod manager

Start `ItR2ModManager.exe` and drop this zip on it, still zipped. It shows what will change,
saves the files it replaces, and can undo it. "Save all logs" makes one zip for a bug report.

## By hand

1. Steam: right-click Into the Radius 2 > Manage > Browse local files.
2. Unzip this file, open its `ItR2Mods` folder, and drag the `IntoTheRadius2` folder into the
   game folder, the one that already has an `IntoTheRadius2` folder. Say yes to replacing.

Your settings, your avatar choice and other mods' on/off list are not in this zip, so they stay.
The loader (UE4SS) and its own settings file are replaced.

## Switching mods off by hand

- All: rename `IntoTheRadius2\Binaries\Win64\dwmapi.dll` to `dwmapi.dll.off`.
- One: delete `enabled.txt` in its folder under `ue4ss\Mods`, and if `ue4ss\Mods\mods.txt` has a
  line for it, change the 1 to 0.
