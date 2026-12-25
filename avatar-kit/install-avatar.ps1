# Installs an avatar made with the ItR2 avatar kit: copies the IntoTheRadius2 folder beside this
# script into the game folder and adds the avatar's line to avatars.txt in the ItR2Avatar mod
# folder (replacing an older line for the same avatar). The game must be closed.
#
#   powershell -ExecutionPolicy Bypass -File install-avatar.ps1 [-Game <Into the Radius 2 folder>]
param([string]$Game)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot

function Fail([string]$m) { Write-Host ''; Write-Host "FAILED: $m" -ForegroundColor Red; exit 1 }

function Find-Game {
    $roots = @()
    try { $roots += (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction Stop).SteamPath } catch {}
    $roots += @("${env:ProgramFiles(x86)}\Steam", "$env:ProgramFiles\Steam")
    $libs = @()
    foreach ($r in $roots) {
        if (-not $r) { continue }
        $libs += $r
        $vdf = Join-Path $r 'steamapps\libraryfolders.vdf'
        if (Test-Path $vdf) {
            foreach ($m in [regex]::Matches((Get-Content $vdf -Raw), '"path"\s+"([^"]+)"')) { $libs += ($m.Groups[1].Value -replace '\\\\', '\') }
        }
    }
    foreach ($l in $libs) {
        $g = Join-Path $l 'steamapps\common\IntoTheRadius2'
        if (Test-Path (Join-Path $g 'IntoTheRadius2')) { return $g }
    }
    return $null
}

if (-not $Game) { $Game = Find-Game }
if (-not $Game -or -not (Test-Path (Join-Path $Game 'IntoTheRadius2'))) {
    Fail "Into the Radius 2 was not found. Give its folder: install-avatar.ps1 -Game `"D:\SteamLibrary\steamapps\common\IntoTheRadius2`" (Steam: right-click the game > Manage > Browse local files shows it)"
}
if (Get-Process -Name 'IntoTheRadius2*' -ErrorAction SilentlyContinue) { Fail "close the game first" }

$src = Join-Path $here 'IntoTheRadius2'
$lineFile = Get-ChildItem (Join-Path $src 'Binaries\Win64\ue4ss\Mods\ItR2Avatar\avatars') -Filter '*.avatar.txt' | Select-Object -First 1
if (-not $lineFile) { Fail "this folder holds no avatar (no avatars\*.avatar.txt)" }
$line = (Get-Content $lineFile.FullName | Where-Object { $_ -match '^avatar\.' } | Select-Object -First 1)
$key = ($line -split '=', 2)[0].Trim()
$name = $key.Substring('avatar.'.Length)

$mod = Join-Path $Game 'IntoTheRadius2\Binaries\Win64\ue4ss\Mods\ItR2Avatar'
if (-not (Test-Path (Join-Path $mod 'Scripts\main.lua'))) { Write-Host "Note: the ItR2 Avatars mod is not installed in $Game yet. The avatar is installed anyway; install the mod to see it." -ForegroundColor Yellow }

Copy-Item $src $Game -Recurse -Force
$txt = Join-Path $mod 'avatars.txt'
$lines = @()
if (Test-Path $txt) { $lines = @(Get-Content $txt | Where-Object { -not ($_ -match ('^\s*' + [regex]::Escape($key) + '\s*=')) }) }
$lines += $line
[IO.File]::WriteAllText($txt, (($lines -join "`r`n") + "`r`n"))
Write-Host "Installed $name into $Game"
Write-Host "  avatars.txt has: $line"
Write-Host "  In the game: F2 switches to the next avatar, or put  avatar = $name  in settings.txt."
