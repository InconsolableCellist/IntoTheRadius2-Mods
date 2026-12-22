# Installing this mod

Close the game first.

**With the mod manager:** start `ItR2ModManager.exe` and drop the zip on it, still zipped.

**By hand:** Steam: right-click Into the Radius 2 > Manage > Browse local files. Open the zip and
drag its `IntoTheRadius2` folder into the window Steam opened, next to the `IntoTheRadius2` folder
that is already there. Say yes to replacing.

The zip brings all it needs, also the loader (UE4SS). It works with or without our other mods and
in any order. It holds none of your settings and no avatar choice, so those stay as they are.

The version is in the zip's name, and in `Scripts\main.lua` in the mod's folder.

**Off again:** delete `enabled.txt` in the mod's folder (`IntoTheRadius2\Binaries\Win64\ue4ss\Mods`), and
if `mods.txt` there has a line for the mod, change its 1 to 0. All mods at once: rename
`IntoTheRadius2\Binaries\Win64\dwmapi.dll` to `dwmapi.dll.off`.

**Linux (Proton, Steam Deck, Steam Frame):** Proton uses its own `dwmapi.dll` unless told otherwise,
and then no mod loads. In Steam, right-click Into the Radius 2 > Properties > Launch Options, and
enter `WINEDLLOVERRIDES="dwmapi=n,b" %command%`. After a start, `UE4SS.log` in
`IntoTheRadius2\Binaries\Win64\ue4ss` shows the loader ran. The mod manager runs under Wine too
(0.2.3 and later): if OpenGL fails it starts itself again with Vulkan.
