# Updating ItR2 Avatars to 0.2.0

For anyone who already has the earlier test build (its panel said "ItR2 Avatars 0.6.0"
or "0.5.0"). Those were renumbered: 0.2.0 is newer.

1. Close the game.
2. Open the game folder: Steam, right-click Into the Radius 2, Manage, Browse local files.
3. Unzip `ItR2Avatars-0.2.0.zip`, open the `ItR2Avatars` folder, and drag its
   `IntoTheRadius2` folder into the game folder, as when you installed.
4. When Windows asks, choose **Replace the files in the destination** (for every file).
5. That replaces your `settings.txt`, so pick your avatar again: open
   `IntoTheRadius2\Binaries\Win64\ue4ss\Mods\ItR2Avatar\settings.txt` in Notepad and set
   `avatar = ` to your avatar's name (for example `RexFTSPSlessmaterialslots`), then save.
   Or press F2 in game until it is right; F2 saves it for you.
6. Start the game. The panel at the top left should say **ItR2 Avatars 0.2.0**.

Both players need 0.2.0.

## What changed

- Wrists no longer twist into a thin cylinder when you turn your palm up.
- Feet stand on the floor instead of an inch or two under it.
- Paws are 80% of their old size, so guns look less tiny.
- The wrist watch follows the avatar's wrist.
- The belly is squeezed much less to clear the plate carrier.
- Blendshapes saved in the avatar file are applied (small ears, hidden hair and so on).

Not fixed yet: the rough "wool blanket" look of the fur, and fingers not wrapping
around holster grips.
