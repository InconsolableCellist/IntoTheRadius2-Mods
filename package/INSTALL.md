# ItR2 Avatars: install

Replaces your player body in Into the Radius 2 with a converted After the Fall
avatar (Rex, RexGothPunk or VoltexRex). Everyone in a co-op session who wants
to see the avatars must install the same files and the same `avatars.txt`.

## Install

1. Close the game. Find the game folder: Steam, right-click Into the Radius 2,
   Manage, Browse local files. It holds a folder called `IntoTheRadius2`.
2. Copy this package's `IntoTheRadius2` folder over the game's `IntoTheRadius2`
   folder, merging folders. Nothing of the game's is replaced; this adds
   - `Binaries\Win64\dwmapi.dll` and `Binaries\Win64\ue4ss\` (UE4SS, the mod loader),
   - `Binaries\Win64\ue4ss\Mods\ItR2Avatar\` (the mod),
   - `Content\Paks\~mods\*ItR2Avatar*` (the avatars).
3. Open `Binaries\Win64\ue4ss\Mods\ItR2Avatar\avatars.txt` in Notepad and pick
   an avatar for each player, by Steam name exactly as the game shows it:

       player.YourSteamName = Rex
       player.YourFriendsName = VoltexRex

   Names are matched without regard to case. Anyone not listed keeps the game's
   body (`default = none`; set `default = Rex` to give everyone Rex).
4. Start the game as usual. The avatar appears about ten seconds after a level
   has loaded.

## What to expect

- You see your avatar's body, not its head; others see all of it.
- Your gear stays on the game's hidden body, so grabbing from pouches works as
  before. The avatars' chests are slimmed to keep the vest and pouches visible.
- Only tested in flat mode so far, not yet in the headset.

## Uninstall

Delete `Binaries\Win64\dwmapi.dll`, `Binaries\Win64\ue4ss\` and the
`*ItR2Avatar*` files in `Content\Paks\~mods\`. If you use other UE4SS mods,
delete only `ue4ss\Mods\ItR2Avatar\` and its line in `ue4ss\Mods\mods.txt`.

If the game does not start after installing, remove `dwmapi.dll` and tell us.
