# Updating ItR2 Avatars to 0.2.0

For anyone who already has an earlier test build, including an earlier 0.2.0. (Builds whose
panel said "0.6.0" or "0.5.0" were renumbered: 0.2.0 is newer.)

1. Close the game.
2. Open the game folder: Steam, right-click Into the Radius 2, Manage, Browse local files.
3. Unzip the `ItR2Avatars-0.2.0` zip you were sent, open the `ItR2Avatars` folder, and drag its
   `IntoTheRadius2` folder into the game folder, as when you installed.
4. When Windows asks, choose **Replace the files in the destination** (for every file).
5. That replaces your `settings.txt`, so pick your avatar again: open
   `IntoTheRadius2\Binaries\Win64\ue4ss\Mods\ItR2Avatar\settings.txt` in Notepad and set
   `avatar = ` to your avatar's name (for example `RexFTSPSlessmaterialslots`), then save.
   Or press F2 in game until it is right; F2 saves it for you.
6. Start the game. The panel at the top left should say **ItR2 Avatars 0.2.0**.

Both players need 0.2.0.

## What changed

Newest:

- Your own muzzle, jaw and eyes no longer show when you look down.
- Elbows swing out, so wrists stay straighter (`elbows = game` in settings.txt turns it off).
- Fingers close properly around grips.
- The paw stays on the gun while you walk (`hand_anchor = off` turns it off).
- The arm patch sits on the avatar's arm.

Before that:

- Wrists no longer twist into a thin cylinder when you turn your palm up.
- Feet stand on the floor instead of an inch or two under it.
- Paws are 80% of their old size, so guns look less tiny.
- The wrist watch follows the avatar's wrist.
- The belly is squeezed much less to clear the plate carrier.
- Blendshapes saved in the avatar file are applied (small ears, hidden hair and so on).

Not fixed yet: the rough "wool blanket" look of the fur.
