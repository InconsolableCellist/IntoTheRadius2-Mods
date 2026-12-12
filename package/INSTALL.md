# ItR2 Avatars 0.5.0: how to install

This mod swaps the player bodies in Into the Radius 2 for After the Fall avatars.
Three avatars come with it: Rex, RexFTSPSlessmaterialslots and VoltexRex.

**Please read this first.** So far this has only been tested in flat (desktop)
mode on one PC. The headset (VR) and real co-op over the network are being
tested right now, with you. If something looks wrong, we want to hear about it.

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

## 4. Tell the mod who wears what (avatars.txt)

1. In the mod folder, right-click `avatars.txt` and choose **Open with**, then
   **Notepad**.
2. Near the top are the lines that say who wears what. Each line looks like this:

       player.SteamName = AvatarName

   Add a line for yourself and one for your friend:

       player.SteamName = Rex_Quest_12_No_Feathers_Modified_FurCheeks
       player.YourSteamName = VoltexRex

   A line that starts with `#` is switched off. Delete the `#` to switch it on.
3. The avatar names you can use are listed at the bottom of the file, after
   `avatar.`:
   - **Rex_Quest_12_No_Feathers_Modified_FurCheeks**
   - **RexFTSPSlessmaterialslots**
   - **VoltexRex**
4. Save the file (Ctrl+S).

You and your friend both need the same lines. Each PC uses its own `avatars.txt`
to decide what everyone looks like. If only you list your friend, only you see
their avatar.

Not sure how your friend's Steam name is spelled in the game? Start the game
anyway (step 6). The panel shows the other player's name exactly. Fix the line
and save, and the change shows up within about two seconds. You don't need to
restart. Capital letters don't matter.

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
- `log_verbose = off`: leave it off unless we ask you to turn it on.

Saved changes are picked up within about two seconds, even while the game runs.

## 6. Start the game and check the panel

Start the game from Steam as usual. Once you are in a level, a small dark panel
appears in the **top left corner of the game window on your monitor**. It does
not appear in the headset. It looks like this:

    ItR2 Avatars 0.5.0
    You: Rex_Quest_12_No_Feathers_Modified_FurCheeks
    F2 next avatar   F3 avatar on/off   T-pose 1.5 s: rebuild
    FriendsSteamName: VoltexRex

- **You:** shows the avatar you're wearing, or "avatar off".
- Each other player in the session gets one line: their Steam name, then the
  avatar they wear on your screen. If your avatars.txt has no line for them
  yet, it says **not in avatars.txt**. Copy the name exactly as shown into
  avatars.txt.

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
- **Your friend has no avatar on your screen:** look at the panel. If it says
  "not in avatars.txt", copy the name it shows into avatars.txt.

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
