# Making a mod work with the ItR2 Mod Manager

Zip it any of the usual ways; the manager finds the mod by its files:

| In the zip | Goes to |
|---|---|
| `MyMod\Scripts\main.lua` or `MyMod\dlls\main.dll`, with everything in `MyMod` | `ue4ss\Mods\MyMod` |
| the same without a folder around it | `ue4ss\Mods\<name of the zip, without its version>` |
| `...\Mods\MyMod\...` at any depth, also the full path from `IntoTheRadius2` | `ue4ss\Mods\MyMod` |
| `.pak`, `.ucas`, `.utoc` | `Content\Paks\~mods` (`LogicMods` if they are in a folder of that name) |

The full path from `IntoTheRadius2` is best: that zip can also be dragged in by hand. One zip per mod, with the
version in its name, please. Anything else in the zip is left out; a `README` beside a single mod
goes along with it.

## mod.json

Optional, in the mod's folder (`MyMod\mod.json`). Every line is optional too, except that a file
with a mistake in it is ignored as a whole.

```json
{
  "name": "My Mod",
  "version": "1.2.0",
  "author": "Your name",
  "about": "One line: what it does.",
  "readme": "README.md",
  "settings": "settings.txt",
  "keep": ["config.lua"]
}
```

| Line | Without it |
|---|---|
| `name` | the folder's name |
| `version` | `local VERSION = "1.2.0"` or `local NAME, VERSION = "MyMod", "1.2.0"` in `Scripts\main.lua`, else none is shown |
| `about` | the first line of `main.lua` if it is `-- MyMod: what it does` |
| `author` | not shown |
| `readme` | the first `README`, `.md` or `.txt`, in the folder |
| `settings` | `settings.txt` |
| `keep` | nothing more than below |

**Updates never replace** `settings.txt`, `avatars.txt`, `enabled.txt`, `mods.txt`, `UE4SS-settings.ini` and
what `keep` names. If your settings are in another file, name it there, or an update overwrites it
(the manager saves the old one, and "Undo last install" brings it back).

"Save all logs" takes `status.md`, the settings and the three newest `session-*.md` from mods with a
mod.json, `UE4SS.log` and the game's newest crash reports.

A new mod is switched on when it is installed, with an empty `enabled.txt`. One the player switched
off stays off. Pak mods cannot have a mod.json: they are listed by file name and can be switched.
