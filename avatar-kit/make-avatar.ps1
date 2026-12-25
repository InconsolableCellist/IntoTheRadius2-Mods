# ItR2 avatar kit: turns an After the Fall avatar file (.navatar) into an avatar for the ItR2
# Avatars mod. Usage (or drag the .navatar onto Make-Avatar.cmd):
#
#   powershell -ExecutionPolicy Bypass -File make-avatar.ps1 <file.navatar> [-Name <Name>]
#       [-Fit <file.fit.txt>] [-Engine <UE 5.5 folder>] [-Install] [-Game <game folder>]
#
# Needs Unreal Engine 5.5 (free, from the Epic Games Launcher). Everything else is in the kit:
# the converter runs on the engine's own Python, with Pillow from the kit's pylib folder.
#
# Steps, the same as the build of the avatars that came with the mod up to 0.2.4:
#   1. tools\navatar_to_gltf.py: the .navatar as a .glb, its bones re-expressed against the game
#      body's skeleton (data\skel-body-ref.txt), with the gear fit of the fit file.
#   2. tools\dynamics.py: the avatar's PhysBone chains from its .manifest.json, if there is one.
#   3. The cooking project (work\ue\IntoTheRadius2) imports the .glb (Scripts\import_avatar.py),
#      builds the retarget rig and anim blueprint (Scripts\build_retarget.py, with the
#      ItR2AvatarTools plugin) and cooks. Each avatar has its own chunk, so its own pak.
#   4. tools\slots_alpha.py: blend modes for the slot list the mod reads.
#   5. out\<Name>: the pak, the slot list and the avatar's line for avatars.txt, laid out like
#      the game folder, with Install-Avatar.cmd, and the same as a zip to give to friends.
param(
    [Parameter(Mandatory = $true, Position = 0)][string]$Navatar,
    [string]$Name,
    [string]$Fit,
    [string]$Engine,
    [switch]$Install,
    [string]$Game
)
$ErrorActionPreference = 'Stop'
$Kit = $PSScriptRoot
$KitVersion = (Get-Content (Join-Path $Kit 'VERSION.txt') -ErrorAction SilentlyContinue | Select-Object -First 1)

function Say([string]$m) { Write-Host $m }
function Fail([string]$m) { Write-Host ''; Write-Host "FAILED: $m" -ForegroundColor Red; exit 1 }

# ------------------------------------------------------------------ inputs
$Navatar = (Resolve-Path -LiteralPath $Navatar -ErrorAction SilentlyContinue).Path
if (-not $Navatar -or -not $Navatar.ToLower().EndsWith('.navatar')) { Fail "give the path of a .navatar file (the After the Fall export of your avatar)" }
$base = [IO.Path]::GetFileNameWithoutExtension($Navatar)
$manifest = Join-Path (Split-Path $Navatar) "$base.manifest.json"
if (-not $Name) { $Name = $base }
# The name is a folder and asset name in the pak, a file name and a key in avatars.txt: letters,
# digits and _ only, starting with a letter, at most 40 characters.
$Name = ($Name -replace '[^A-Za-z0-9_]', '')
if ($Name -match '^[0-9_]') { $Name = 'A' + $Name }
if ($Name.Length -gt 40) { $Name = $Name.Substring(0, 40) }
if ($Name.Length -lt 2) { Fail "the avatar needs a name of letters and digits: add -Name <Name>" }
if (@('Shared', 'GameBodyProxy') -contains $Name) { Fail "$Name is taken by the mod's own files: add -Name <another name>" }

# Chunk id from the name, so two people's avatars never share one: 1000 to 8999.
$h = [uint32]2166136261
foreach ($c in $Name.ToLower().ToCharArray()) { $h = [uint32](([uint64]($h -bxor [uint32][char]$c) * 16777619) % 4294967296) }
$Chunk = 1000 + ($h % 8000)

if (-not $Fit) {
    $own = Join-Path (Split-Path $Navatar) "$base.fit.txt"
    $Fit = if (Test-Path $own) { $own } else { Join-Path $Kit 'default.fit.txt' }
}
if (-not (Test-Path $Fit)) { Fail "no fit file at $Fit" }

# ------------------------------------------------------------------ Unreal Engine 5.5
function Find-Engine {
    $cands = @()
    if ($Engine) { $cands += $Engine }
    try { $cands += (Get-ItemProperty 'HKLM:\SOFTWARE\EpicGames\Unreal Engine\5.5' -ErrorAction Stop).InstalledDirectory } catch {}
    try { $b = Get-ItemProperty 'HKCU:\SOFTWARE\Epic Games\Unreal Engine\Builds' -ErrorAction Stop; $b.PSObject.Properties | Where-Object { $_.Name -like '5.5*' } | ForEach-Object { $cands += $_.Value } } catch {}
    $dat = Join-Path $env:ProgramData 'Epic\UnrealEngineLauncher\LauncherInstalled.dat'
    if (Test-Path $dat) {
        try { ((Get-Content $dat -Raw | ConvertFrom-Json).InstallationList | Where-Object { $_.AppName -eq 'UE_5.5' }) | ForEach-Object { $cands += $_.InstallLocation } } catch {}
    }
    $cands += @("$env:ProgramFiles\Epic Games\UE_5.5", "$env:USERPROFILE\Epic Games\UE_5.5", 'C:\Epic Games\UE_5.5', 'D:\Epic Games\UE_5.5')
    foreach ($c in $cands) { if ($c -and (Test-Path (Join-Path $c 'Engine\Binaries\Win64\UnrealEditor-Cmd.exe'))) { return (Resolve-Path $c).Path } }
    return $null
}
$UE = Find-Engine
if (-not $UE) { Fail "Unreal Engine 5.5 was not found. Install it from the Epic Games Launcher (Unreal Engine > Library > + > 5.5), or give its folder with -Engine `"C:\...\UE_5.5`"" }
$Editor = Join-Path $UE 'Engine\Binaries\Win64\UnrealEditor-Cmd.exe'
$UAT = Join-Path $UE 'Engine\Build\BatchFiles\RunUAT.bat'
$Py = Join-Path $UE 'Engine\Binaries\ThirdParty\Python3\Win64\python.exe'
if (-not (Test-Path $Py)) { Fail "the engine's Python is missing ($Py)" }

# ------------------------------------------------------------------ work folders
# Unreal cannot write a cooked file whose path is 260 characters or longer, and the cook nests
# about 200 characters below the kit folder.
if ($Kit.Length -gt 50) { Fail "the kit folder's path is too long for Unreal ($($Kit.Length) characters; at most 50). Move the kit folder somewhere short, such as C:\ItR2AvatarKit, and run it from there." }
$Work = Join-Path $Kit 'work'
$Proj = Join-Path $Work 'ue\IntoTheRadius2'
$Avatars = Join-Path $Work 'avatars'
$Logs = Join-Path $Work 'logs'
New-Item -ItemType Directory -Force $Proj, $Avatars, $Logs | Out-Null
# The project's files come from the kit every time; its Content (what earlier runs made) stays.
Copy-Item (Join-Path $Kit 'ue\IntoTheRadius2\*') $Proj -Recurse -Force
$uproject = Join-Path $Proj 'IntoTheRadius2.uproject'
$env:PYTHONPATH = Join-Path $Kit 'pylib'
$env:PYTHONUTF8 = '1'

Say "ItR2 avatar kit $KitVersion"
Say "  avatar file  $Navatar"
Say "  name         $Name (chunk $Chunk)"
Say "  fit          $Fit"
Say "  engine       $UE"
Say ''

# -s: not the user's own site-packages; Pillow comes from the kit's pylib (PYTHONPATH).
function Run-PyLib([string]$what, [string]$script, [string[]]$a) {
    Say $what
    & $Py -s $script @a
    if ($LASTEXITCODE -ne 0) { Fail "$what (exit $LASTEXITCODE)" }
}
# Runs a program with its output in a log file, as the program wrote it (UTF-8 for Unreal).
function Run-Logged([string]$exe, [string]$argLine, [string]$log) {
    $p = Start-Process -FilePath $exe -ArgumentList $argLine -NoNewWindow -Wait -PassThru -RedirectStandardOutput $log -RedirectStandardError "$log.err"
    return $p.ExitCode
}
function Run-Editor([string]$what, [string]$tag, [string]$scriptArgs) {
    Say "$what (Unreal Engine, a few minutes the first time)"
    $log = Join-Path $Logs "$tag.log"
    $script = (Join-Path $Proj 'Scripts').Replace('\', '/') + '/' + $scriptArgs
    $null = Run-Logged $Editor "`"$uproject`" -run=pythonscript `"-script=$script`" -unattended -nop4 -nosplash -NullRHI -stdout -FullStdOutLogOutput" $log
    return $log
}

$tools = Join-Path $Kit 'tools'
$glb = Join-Path $Avatars "$Name.glb"
Copy-Item $Fit (Join-Path $Avatars "$Name.fit.txt") -Force

# 1. .navatar -> .glb
Run-PyLib "1/6 converting the avatar" (Join-Path $tools 'navatar_to_gltf.py') @($Navatar, $glb, '--retarget', (Join-Path $Kit 'data\skel-body-ref.txt'), '--fit', $Fit, '--short-names')

# 2. PhysBones
$dyn = Join-Path $Avatars "$Name.dynamics.txt"
if (Test-Path $manifest) { Run-PyLib "2/6 reading its PhysBones" (Join-Path $tools 'dynamics.py') @($manifest, $Navatar, $glb, $dyn) }
else { Say "2/6 no $base.manifest.json beside the .navatar: no PhysBones (tails and ears will not swing)"; Remove-Item $dyn -ErrorAction SilentlyContinue }

# 3. import (the game body stand-in first, once)
$content = Join-Path $Proj 'Content\Mods\ItR2Avatars'
if (-not (Test-Path (Join-Path $content 'GameBodyProxy\GameBodyProxy.uasset'))) {
    Copy-Item (Join-Path $Kit 'data\GameBodyProxy.glb') $Avatars -Force
    $log = Run-Editor "3/6 importing the game body stand-in" 'import-GameBodyProxy' ("import_avatar.py " + (Join-Path $Avatars 'GameBodyProxy.glb').Replace('\', '/') + " GameBodyProxy")
    if (-not (Select-String -Path $log -SimpleMatch 'final /Game/Mods/ItR2Avatars/GameBodyProxy/' -Quiet)) { Fail "the stand-in did not import; see $log" }
}
Remove-Item (Join-Path $content $Name) -Recurse -Force -ErrorAction SilentlyContinue
$log = Run-Editor "3/6 importing $Name" "import-$Name" ("import_avatar.py " + $glb.Replace('\', '/') + " $Name $Chunk")
if (-not (Select-String -Path $log -SimpleMatch "final /Game/Mods/ItR2Avatars/$Name/" -Quiet)) { Fail "the avatar did not import; see $log" }

# 4. retarget rig and anim blueprint
$log = Run-Editor "4/6 building its retarget and anim blueprint" "retarget-$Name" "build_retarget.py $Name 1"
if (-not (Select-String -Path $log -SimpleMatch 'compile ok' -Quiet)) { Fail "the anim blueprint did not compile; see $log" }

# slot blend modes
$slots = Join-Path $Avatars "$Name.slots.txt"
if (-not (Test-Path $slots)) { Fail "the import wrote no slot list ($slots)" }
Run-PyLib "4/6 slot blend modes" (Join-Path $tools 'slots_alpha.py') @($glb, $slots)

# 5. cook
Say "5/6 cooking (10 to 40 minutes the first time, while shaders compile; later runs are quicker)"
$cookLog = Join-Path $Logs 'cook.log'
$null = Run-Logged $env:ComSpec "/c `"`"$UAT`" BuildCookRun -project=`"$uproject`" -noP4 -platform=Win64 -clientconfig=Shipping -cook -stage -pak -iostore -compressed -skipbuild -nocompileeditor -nodebuginfo -unattended -utf8output -NoCodeSign`"" $cookLog
$paks = Join-Path $Proj 'Saved\StagedBuilds\Windows\IntoTheRadius2\Content\Paks'
foreach ($e in 'pak', 'ucas', 'utoc') {
    if (-not (Test-Path (Join-Path $paks "pakchunk$Chunk-Windows.$e"))) { Fail "the cook made no pakchunk$Chunk-Windows.$e; see $cookLog" }
}

# 6. output
Say "6/6 writing out\$Name"
$out = Join-Path $Kit "out\$Name"
Remove-Item $out -Recurse -Force -ErrorAction SilentlyContinue
$pakDir = Join-Path $out 'IntoTheRadius2\Content\Paks\~mods'
$modDir = Join-Path $out 'IntoTheRadius2\Binaries\Win64\ue4ss\Mods\ItR2Avatar\avatars'
New-Item -ItemType Directory -Force $pakDir, $modDir | Out-Null
foreach ($e in 'pak', 'ucas', 'utoc') { Copy-Item (Join-Path $paks "pakchunk$Chunk-Windows.$e") (Join-Path $pakDir "pakchunk$Chunk-ItR2Avatar-$Name-Windows_P.$e") }
Copy-Item $slots $modDir
$line = "avatar.$Name = /Game/Mods/ItR2Avatars/$Name/$Name.$Name | /Game/Mods/ItR2Avatars/$Name/ABP_$Name.ABP_$($Name)_C | $Name.slots.txt"
[IO.File]::WriteAllText((Join-Path $modDir "$Name.avatar.txt"), "# The line Install-Avatar.cmd adds to avatars.txt (made by the ItR2 avatar kit $KitVersion)`r`n$line`r`n")
Copy-Item (Join-Path $Kit 'install-avatar.ps1'), (Join-Path $Kit 'Install-Avatar.cmd') $out
$readme = @"
$Name, an avatar for the ItR2 Avatars mod (made with the ItR2 avatar kit $KitVersion).

Install: close the game, then double-click Install-Avatar.cmd. It copies the files into the game
folder and adds this line to avatars.txt in the mod folder:

$line

By hand: drag the IntoTheRadius2 folder into the game folder (Steam: right-click Into the
Radius 2 > Manage > Browse local files), then add the line above to
IntoTheRadius2\Binaries\Win64\ue4ss\Mods\ItR2Avatar\avatars.txt.

Everyone who should see this avatar needs it installed, and the ItR2 Avatars mod.
"@
[IO.File]::WriteAllText((Join-Path $out 'README.txt'), ($readme -replace "`r?`n", "`r`n"))
$zip = Join-Path $Kit "out\ItR2-Avatar-$Name.zip"
Remove-Item $zip -ErrorAction SilentlyContinue
Compress-Archive -Path (Join-Path $out '*') -DestinationPath $zip
Say ''
Say "Done: $zip"
Say "  give this zip to everyone who should see the avatar; they run Install-Avatar.cmd in it."

if ($Install) {
    $a = @('-ExecutionPolicy', 'Bypass', '-File', (Join-Path $out 'install-avatar.ps1'))
    if ($Game) { $a += @('-Game', $Game) }
    & powershell.exe @a
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}
