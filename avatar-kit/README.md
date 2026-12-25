# ItR2 avatar kit

Makes your VRChat avatar into an avatar for the **ItR2 Avatars** mod for Into the Radius 2. Two
steps: Unity exports the avatar as an After the Fall avatar file (`.navatar`), then this kit
builds it into a pak for Into the Radius 2 with Unreal Engine. You end up with a zip that you
install, and give to everyone who should see the avatar.

## What you need

- Windows.
- **Unity** with your VRChat avatar's project, the same as for the After the Fall and Dungeons of
  Eternity avatar mods.
- **Unreal Engine 5.5**, free: in the Epic Games Launcher, Unreal Engine > Library > the + next
  to Engine Versions > 5.5. It needs about 60 GB of disk, and you never have to open it: the kit
  runs it in the background. Nothing else needs installing: the kit uses the engine's own Python.
- About 10 GB free beside the kit for its work folder.
- The ItR2 Avatars mod 0.2.5 or later in the game.

## 1. Export the avatar from Unity

1. Open your avatar's Unity project and import `unity\Avatar Exporter (DoE + AtF).unitypackage`
   from this kit (Assets > Import Package > Custom Package).
2. Select your avatar in the scene, then click **Tools > Foxipso > DoE Avatar Export > Export
   Selected Avatar + Neutral File (After the Fall)**.
3. It writes two files into the `DoEExport` folder: `<name>.navatar` and `<name>.manifest.json`.
   Keep them together. (If you already made After the Fall avatar files, those work as they are.)

## 2. Build it for Into the Radius 2

1. Unzip the kit to a **short path**, such as `C:\ItR2AvatarKit`. Unreal can't write files whose
   path is longer than 260 characters, and the build nests deep below the kit folder, so the
   kit stops with a message if its folder's path is longer than 50 characters.
2. Drag your `.navatar` file onto **Make-Avatar.cmd**.
3. Wait. The first build takes 20 to 60 minutes, most of it while Unreal compiles shaders. Later
   builds take a few minutes. A window shows each step, from 1/6 to 6/6.
4. When it says **Done**, `out\` holds `ItR2-Avatar-<Name>.zip` and the same as a folder,
   `out\<Name>`.

The avatar's name is the `.navatar` file's name with only letters, digits and `_` kept. To choose
another, run it from a command prompt:

    Make-Avatar.cmd "C:\path\to\MyAvatar.navatar" -Name MyAvatar

## 3. Install it, and share it

Close the game, then double-click **Install-Avatar.cmd** in `out\<Name>` (or in the zip, after
unzipping it). It finds the game through Steam, copies the files in, and adds the avatar's line to
`avatars.txt` in the mod folder. In the game, press **F2** until you wear it, or put
`avatar = <Name>` in the mod's `settings.txt`.

Give the zip to everyone who should see your avatar. They unzip it and run Install-Avatar.cmd the
same way. Everyone needs the ItR2 Avatars mod, and to see each other's choices, the host does too.

`Make-Avatar.cmd <file.navatar> -Install` builds and installs in one go.

## Fit

The game's vest, straps and pouches sit on the game body's chest. If your avatar's chest or belly
covers them, or its knees look too bent, copy `default.fit.txt` next to your `.navatar` as
`<same name>.fit.txt`, change it (each line says what it does), and build again. The kit uses that
file instead of the default.

## If something goes wrong

The window names the step and the log that failed, all in `work\logs`. The cook's log is
`work\logs\cook.log`; search it for `Error:`. Common causes:

- **Unreal Engine 5.5 was not found:** install it, or add `-Engine "D:\Epic Games\UE_5.5"`.
- **The kit folder's path is too long:** move the kit, as in step 2.1.
- **No PhysBones:** the `.manifest.json` was not next to the `.navatar`. The avatar still works;
  tails and ears just don't swing.

Send the logs with a report. Delete the `work` folder to start completely fresh.

## What's in the kit

- `make-avatar.ps1`, `Make-Avatar.cmd`: the build.
- `install-avatar.ps1`, `Install-Avatar.cmd`: the installer that goes into every avatar zip.
- `tools\`: the converter from `.navatar` to glTF, and the PhysBone and blend-mode readers.
- `ue\IntoTheRadius2\`: the Unreal project the avatar is cooked in, its import and retarget scripts,
  and the ItR2AvatarTools plugin (source and a build for UE 5.5).
- `data\`: the game body's bone list and a stand-in mesh made from it, which the avatar is fitted
  and retargeted to.
- `pylib\`: Pillow, for the engine's Python to read the avatar's textures.
- `unity\`: the Unity exporter.

The kit's source is in the repository, in `avatar-kit`, `tools` and `ue`.
