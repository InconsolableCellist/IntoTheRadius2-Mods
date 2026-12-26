# Into the Radius 2 mods

Mods for **Into the Radius 2**, the VR survival shooter by CM Games, on Steam (PC VR). They run on
[UE4SS](https://github.com/UE4SS-RE/RE-UE4SS), which comes inside every mod's zip.

**Avatars** lets you wear your VRChat avatar in the game, and see the avatars your friends wear.
No avatars come with it: the **avatar kit** builds yours from the same files the After the Fall and
Dungeons of Eternity avatar mods use.

**VisualCues** shows Deaf and hard-of-hearing players what they can't hear, quietly, at the edge of
the view: enemies walking or shooting nearby, anomalies, the tide alarm, friends' gunfire and
calls. It also adds route marks with a hand-held laser pointer, and the mask's time left in a
distortion zone. A port of the After the Fall mod of the same name.

**BedFix** makes co-op sleeping work within 10 m of the bed, instead of the game's 2 m.

**CrashFix** keeps the game off the cached version of its distant-scenery code, which crashed a
player's game.

**Mod Manager** switches mods on and off, installs and updates them from their zips, and saves all
the logs in one go when something breaks.

## The mods

| Mod | Version | Do your friends need it? |
|---|---|---|
| [Avatars](ue4ss/ItR2Avatar/README.md) | 0.2.5 | To see your avatar, yes, and the avatar too. For choices to reach everyone, the host needs the mod |
| [VisualCues](ue4ss/ItR2VisualCues/README.md) | 0.2.4 | Only for calls and route marks |
| [BedFix](ue4ss/ItR2BedFix/README.md) | 0.1.1 | Best on every player's PC |
| [CrashFix](ue4ss/ItR2CrashFix/README.md) | 0.1.1 | No. It only helps the PC it is on |
| [Mod Manager](manager) | 0.2.3 | No |

Each mod's page has its settings, keys and troubleshooting. Tested so far: Avatars, VisualCues and BedFix
in VR co-op (VisualCues' route marks, calls, anomaly arcs, mask timer and shot arcs all seen
working), CrashFix through menu and hub loads. Not yet tried in the game: avatars built with the kit.

## Installing

Close the game first.

- **With the Mod Manager:** start `ItR2ModManager.exe` and drop the mod zips on it, still zipped.
- **By hand:** in Steam, right-click Into the Radius 2 > Manage > Browse local files. Open a mod's
  zip and drag its `IntoTheRadius2` folder into the window Steam opened, next to the
  `IntoTheRadius2` folder already there. Say yes to replacing.

Every zip is complete by itself, with the loader, and works with or without the others, in any
order. None holds settings, so installing or updating keeps yours.

**Off again:** delete `enabled.txt` in the mod's folder, `IntoTheRadius2\Binaries\Win64\ue4ss\Mods\<mod>`.
All mods at once: rename `IntoTheRadius2\Binaries\Win64\dwmapi.dll` to `dwmapi.dll.off`.

**Linux (Proton, Steam Deck):** set the game's launch options in Steam to
`WINEDLLOVERRIDES="dwmapi=n,b" %command%`, or no mod loads.

**Logs:** `IntoTheRadius2\Binaries\Win64\ue4ss\UE4SS.log`, and each mod's `status.md` and
`session-*.md` in its folder. "Save all logs" in the Mod Manager collects them.

## Your avatar

1. Export your avatar from its Unity project with the exporter in the kit: **Tools > Foxipso > DoE
   Avatar Export > Export Selected Avatar + Neutral File (After the Fall)**. That writes
   `<name>.navatar` and `<name>.manifest.json`.
2. Install **Unreal Engine 5.5** (free, from the Epic Games Launcher).
3. Unzip the avatar kit to a short path such as `C:\ItR2AvatarKit` and drag the `.navatar` onto
   `Make-Avatar.cmd`. The first build takes 20 to 60 minutes.
4. Run `Install-Avatar.cmd` in the result, and give its zip to your friends.

The full guide is the kit's [README](avatar-kit/README.md).

## The repository

| Path | What |
|---|---|
| `ue4ss/` | the mods (Lua, run by UE4SS), one folder each; `ItR2MeshProbe` and `ItR2Recon` are research tools |
| `avatar-kit/` | the avatar kit's scripts and guide |
| `tools/` | the `.navatar` converter, the retarget maths, and offline tests of the mods' logic |
| `ue/` | the Unreal project avatars are cooked in, its scripts, and the ItR2AvatarTools plugin |
| `fit/` | the gear fit of the avatars built so far |
| `manager/` | the Mod Manager (Rust) |
| `package/` | the install notes that go into every zip |
| `scripts/` | packaging and the development set-up |

Nothing from the game is in this repository: no dumps, generated headers, paks, binaries or
screenshots. The development scripts expect a working folder at `C:\dev\itr2-mod` with the game's
dumps and the Unreal project.

## Use at your own risk

These are unofficial mods, not made or supported by CM Games. Back up your saves before trying
them. The mods don't change your saves, stats or damage, and Avatars and VisualCues only send their
own small messages between players who have them.

## AI disclosure

The code in this project was written largely with the help of AI-assisted coding tools.
