# ItR2 Avatars 0.2.0: how to install

This mod swaps the player bodies in Into the Radius 2 for After the Fall avatars.
Three avatars come with it: Rex, RexFTSPSlessmaterialslots and VoltexRex.

Earlier test builds were labelled 0.5.0/0.6.0; renumbered.

**Please read this first.** This is a test build. It has been played once in VR
co-op, and this version fixes what that test found:

- the forearm no longer twists into a thin rope when you turn your hand;
- feet stand on the floor instead of 2 to 5 cm under it;
- the paws are smaller (0.8), so guns no longer look like toys in them;
- the wrist watch follows the avatar's wrist;
- the belly and chest are pressed in much less under the vest;
- ears and other shape settings saved in the avatar now show (a friend's ears);
- your own first-person body costs less to draw.

If something looks wrong, we want to hear about it.

## 1. Close the game

Quit Into the Radius 2 completely before you copy anything.

## 2. Find the game folder

1. Open Steam and go to your Library.
2. Right-click **Into the Radius 2**, then choose **Manage**, then **Browse local files**.
3. A folder opens. Inside it is a folder named **IntoTheRadius2**. In the next
   step you copy into the folder you have open now.

## 3. Copy the files

1. Unzip `ItR2Avatars.zip` anywhere, for example to your Desktop.
2. Open the unzipped `ItR2Avatars` folder. It contains a folder named
   **IntoTheRadius2**.
3. Drag that **IntoTheRadius2** folder into the game folder from step 2, the
   one that already holds a folder named IntoTheRadius2.
4. If Windows asks whether to merge folders or replace files, say **yes**.
   None of the game's own files get replaced. This only adds:
   - `IntoTheRadius2\Binaries\Win64\dwmapi.dll` and the `ue4ss` folder beside it.
     These are UE4SS, the tool that loads the mod.
   - `IntoTheRadius2\Binaries\Win64\ue4ss\Mods\ItR2Avatar`: the mod itself and
     its settings.
   - The avatar files in `IntoTheRadius2\Content\Paks\~mods`.

You'll come back to this folder later. It is the mod folder:

    IntoTheRadius2\Binaries\Win64\ue4ss\Mods\ItR2Avatar

## 4. Choose your avatar

Each player chooses their own avatar, and everyone else with the mod sees that choice.
Choose yours in either of two ways:

- In the game, press **F2** until you have the avatar you want (see step 6), or
- open `settings.txt` in the mod folder with Notepad and change the `avatar =` line
  to one of these names, then save:
  - **Rex_Quest_12_No_Feathers_Modified_FurCheeks**
  - **RexFTSPSlessmaterialslots**
  - **VoltexRex**

For the choices to reach the other players, **the host (the player whose game the
others join) must have the mod too**. Everyone needs the same avatars installed.

### avatars.txt (optional)

You only need `avatars.txt` in two cases:

- **Players whose choice doesn't arrive**, because they don't have the mod or the host
  doesn't. Give them an avatar on your screen with a line like this:

      player.SteamName = VoltexRex

- **To overrule a player's own choice on your screen only:**

      force.SteamName = none

Use the Steam name exactly as the panel shows it (capital letters don't matter). A
line that starts with `#` is switched off; delete the `#` to switch it on. Save with
Ctrl+S. Changes show up within about two seconds, without restarting.

## 5. Your own settings (settings.txt, optional)

`settings.txt` is in the same folder and works without any changes. Each line
has a comment above it saying what it does. The ones you might change:

- `avatar = auto` wears the avatar from your line in avatars.txt. Put an avatar
  name here instead to choose one for yourself.
- `enabled = on` / `off` turns your avatar on or off, the same as the F3 key.
- `overlay = on` / `off` shows or hides the panel at the top left.
- `first_person_body = full` / `off` controls whether you see your own avatar's
  body when you look down.
- `hide_head = on` hides your own avatar's head from your view, so it doesn't
  block the camera. Other players still see it.
- `tpose_rebind = on` turns on the T-pose rebuild (see below).
- `material = game` uses the game's skin shader on the avatar. `own` uses plain
  colour from the avatar's textures, without the game's skin detail.
- `scale = 1.0` (advanced) makes the whole avatar bigger or smaller, from 0.8 to
  1.2. Your hands follow your controllers, so below about 0.95 the paws no longer
  sit exactly where your hands are, and above 1.05 your eyes are no longer at the
  avatar's eyes. Leave it at 1.0 unless you know you want it. The paws are already
  made smaller when the avatars are built; that isn't a setting.
- `net = on` shares your choice with the other players and shows theirs. With
  `off`, nothing is sent and avatars.txt decides what the others wear on your screen.
- `log_verbose = off`: leave it off unless we ask you to turn it on.

Saved changes are picked up within about two seconds, even while the game runs.

## 6. Start the game and check the panel

Start the game from Steam as usual. Once you are in a level, a small dark panel
appears in the **top left corner of the game window on your monitor**. It does
not appear in the headset. It looks like this:

    ItR2 Avatars 0.2.0
    You: Rex_Quest_12_No_Feathers_Modified_FurCheeks
    F2 next avatar   F3 avatar on/off   T-pose 1.5 s: rebuild
    Net: synced through the host
    FriendsSteamName: VoltexRex (their choice)

- **You:** shows the avatar you're wearing, or "avatar off".
- **Net:** whether choices are being shared:
  - "you host; 1 other player with the mod" (you are the host);
  - "synced through the host" (it works);
  - "no answer: the host may not have the mod" (avatars.txt is used instead);
  - "off" if `net = off`.
- Each other player gets one line: their Steam name, then what they wear on your
  screen. It says **(their choice)** when the choice came from their PC. If it says
  **no mod** or **not in avatars.txt**, their choice didn't arrive; you can give
  them an avatar in avatars.txt (step 4).

### Keys (they only work while the game window is in front)

- **F2** switches you to the next avatar. If your avatar is off, F2 turns it
  back on.
- **F3** turns your avatar on or off. Off means the normal game body.

The mod saves your choice to settings.txt, so it is kept next time.

### T-pose rebuild (in VR)

If your avatar looks wrong (the wrong size, twisted, or stuck), stand up
straight and hold both arms out to the sides at shoulder height, like a T, for
about one and a half seconds. The avatar disappears and comes back about a
second later, fitted again. Nobody has tried this in a real headset yet, so
please tell us whether it works.

## 7. If something goes wrong

- **The game won't start, or crashes right after installing:** delete
  `IntoTheRadius2\Binaries\Win64\dwmapi.dll` and start the game again. That
  turns the whole mod off. Then send us the files listed below.
- **No panel:** check that `IntoTheRadius2\Binaries\Win64\dwmapi.dll` and the
  `ue4ss` folder are there (step 3).
- **Your friend has no avatar on your screen:** look at the panel's Net line and
  your friend's line. If the host has no mod, or your friend has no mod, add
  `player.TheirSteamName = AvatarName` to avatars.txt (step 4).
- **Your friend's choice shows as "file missing":** they chose an avatar you don't
  have installed.

### What to send us

From the mod folder (`IntoTheRadius2\Binaries\Win64\ue4ss\Mods\ItR2Avatar`):

- `status.md`. While the game runs, it is updated every five seconds with what
  the panel shows, every player, your settings and the last few events.
- The newest `session-<date>-<time>.md` file, the log of that game session.

And from `IntoTheRadius2\Binaries\Win64\ue4ss`:

- `UE4SS.log`.

A screenshot or phone photo of what looks wrong helps too.

## 8. Uninstall

Delete these from the game folder:

- `IntoTheRadius2\Binaries\Win64\dwmapi.dll`
- the folder `IntoTheRadius2\Binaries\Win64\ue4ss`
- the files in `IntoTheRadius2\Content\Paks\~mods` that have `ItR2Avatar` in
  their names

If you use other UE4SS mods too, keep `dwmapi.dll` and the `ue4ss` folder.
Delete only `ue4ss\Mods\ItR2Avatar`, and the `ItR2Avatar : 1` line in
`ue4ss\Mods\mods.txt`.

The mod never touches your saves, whether it is installed or not.
