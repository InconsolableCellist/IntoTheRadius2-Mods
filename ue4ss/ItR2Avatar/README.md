# ItR2 Avatars

Version 0.2.5. Swaps the player bodies in Into the Radius 2 for your VRChat avatars, and shows you
the avatars your friends wear. A test build: if something looks wrong, we want to hear about it.
How to install: `HOW-TO-INSTALL.md`.

No avatars come with the mod. Make yours with the **ItR2 avatar kit** (a separate download: Unity
exports the avatar, the kit builds it with Unreal Engine 5.5), and install friends' avatars with the
`Install-Avatar.cmd` in the zip they give you. Everyone needs the same avatars installed.

The mod folder is `IntoTheRadius2\Binaries\Win64\ue4ss\Mods\ItR2Avatar` in the game's folder.

## Choose your avatar

Each player chooses their own avatar, and everyone else with the mod sees that choice.
Choose yours in either of two ways:

- In the game, press **F2** until you have the avatar you want (see the panel below), or
- open `settings.txt` in the mod folder with Notepad and change the `avatar =` line
  to the name of an installed avatar, then save. The installed avatars are the
  `avatar.<name> = ...` lines in `avatars.txt`.

For the choices to reach the other players, **the host (the player whose game the
others join) must have the mod too**. Everyone needs the same avatars installed.

### avatars.txt (optional)

The file holds your own lines; no update replaces it. Installing an avatar adds its
`avatar.<name> = ...` line here; leave those alone. Otherwise you only need it in two cases:

- **Players whose choice doesn't arrive**, because they don't have the mod or the host
  doesn't. Give them an avatar on your screen with a line like this:

      player.SteamName = TheirAvatarName

- **To overrule a player's own choice on your screen only:**

      force.SteamName = none

Use the Steam name exactly as the panel shows it (capital letters don't matter). A
line that starts with `#` is switched off; delete the `#` to switch it on. Save with
Ctrl+S. Changes show up within about two seconds, without restarting.

## Your own settings (settings.txt, optional)

`settings.txt` is in the same folder and works without any changes. Each line
has a comment above it saying what it does. The ones you might change:

- `avatar = auto` wears the avatar from your line in avatars.txt, else the first by name. Put an avatar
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

## The panel and the keys

Start the game from Steam as usual. Once you are in a level, a small dark panel
appears in the **top left corner of the game window on your monitor**. It does
not appear in the headset. It looks like this:

    ItR2 Avatars 0.2.5
    You: MyAvatar
    F2 next avatar   F3 avatar on/off   T-pose 1.5 s: rebuild
    Net: synced through the host
    FriendsSteamName: TheirAvatar (their choice)

- **You:** shows the avatar you're wearing, or "avatar off".
- **Net:** whether choices are being shared:
  - "you host; 1 other player with the mod" (you are the host);
  - "synced through the host" (it works);
  - "no answer: the host may not have the mod" (avatars.txt is used instead);
  - "off" if `net = off`.
- Each other player gets one line: their Steam name, then what they wear on your
  screen. It says **(their choice)** when the choice came from their PC. If it says
  **no mod** or **not in avatars.txt**, their choice didn't arrive; you can give
  them an avatar in avatars.txt.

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

## If something goes wrong

- **The game won't start, or crashes right after installing:** delete
  `IntoTheRadius2\Binaries\Win64\dwmapi.dll` and start the game again. That
  turns the whole mod off. Then send us the files listed below.
- **No panel:** check that `IntoTheRadius2\Binaries\Win64\dwmapi.dll` and the
  `ue4ss` folder are there.
- **Your friend has no avatar on your screen:** look at the panel's Net line and
  your friend's line. If the host has no mod, or your friend has no mod, add
  `player.TheirSteamName = AvatarName` to avatars.txt.
- **Your friend's choice shows as "file missing":** they chose an avatar you don't
  have installed.

### What to send us

Easiest: "Save all logs" in the mod manager. By hand, from the mod folder (`IntoTheRadius2\Binaries\Win64\ue4ss\Mods\ItR2Avatar`):

- `status.md`. While the game runs, it is updated every five seconds with what
  the panel shows, every player, your settings and the last few events.
- The newest `session-<date>-<time>.md` file, the log of that game session.

And from `IntoTheRadius2\Binaries\Win64\ue4ss`:

- `UE4SS.log`.

A screenshot or phone photo of what looks wrong helps too.

The mod never touches your saves, whether it is installed or not.
