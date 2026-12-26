# VisualCues for Into the Radius 2

Version 0.2.4. Tried in VR co-op (2026-12-19 and 2026-12-20): route marks, calls, anomaly arcs,
the mask timer and the arcs for enemy and friendly shots all work.

For Deaf and hard-of-hearing players. It shows, quietly and at the edge of your view, what a
hearing player would hear: an enemy walking or shooting behind you, an anomaly humming beside
you, the tide alarm. And it lets players call each other. A port of the After the Fall mod.

## The rules it keeps

- **Parity with hearing, not a wallhack.** An enemy gets an arc only while it makes a sound
  you could hear from where you stand. One that stands still and silent gets nothing.
- **Nothing is drawn on what you can see.** Inside `view_angle` (60 degrees to each side)
  there is no arc. The one exception is the faint circle on a friend who calls you.
- **Your game is only read.** Input is never blocked or changed.

## What you see

| Cue | Looks like | When |
|---|---|---|
| Enemy noise | slim orange arc, red and pulsing within 6 m or when closing in | footsteps (12 m walking, 20 m running), voices, attacks, reloads, a fragment's constant sound |
| Enemy gunfire | red arc, SHOTS | a mimic shooting, up to 80 m |
| Friend's gunfire | green arc with the name | another player shooting, up to 80 m |
| Boss | pink arc, BOSS | the cube makes a sound, up to 80 m |
| Anomaly, mission item | violet arc, ANOMALY or ITEM | it hums, beeps or discharges within 12 m; once as you come near |
| Mask | MASK 2:00, then red and counting; NO MASK, MASK EMPTY | you wear an anti-distortion mask in a distortion zone; red from where the bracelet's beeping gets urgent |
| Tide | one small line, TIDE ALARM or TIDE | your tablet's alarm starts; the tide begins |
| A call | cyan arc with the caller's name, and "<name> calls you" | another player calls |

Up is ahead, right is right, the bottom of the ring is behind you. At most two noise arcs show
at once, each fades after 6 s, and the same enemy then gets no new one for 4 s.

## Calling

Double-click the **left thumbstick**. Every other player with the mod sees where you are for 8 s.

- **The host must have the mod.** The host's game passes calls on. If the host does not have
  it, nobody's call arrives, and the desktop panel says `CALLS DO NOT WORK HERE`. All other
  cues still work.
- Players without the mod are sent nothing and see nothing. A host without it may get a
  harmless line about an unknown camera style in its log.
- **The game uses the stick clicks too.** With right-handed Touch controllers the left click
  toggles running and the right click opens the in-game menu; on the Index the right one jumps. The mod cannot and does not stop that: a
  double click on the left stick toggles running twice, which leaves it as it was. `status.md` lists the game's
  bindings once the mod has read them. `call_press = hold` is the other choice.

## Route marks

Show a plan instead of saying it. Take one of the game's **laser pointers** (a weapon attachment)
in your hand, not on a gun, and switch it on:

- **Trigger**: a numbered point where the dot is: 1, 2, 3, up to 9 (`route_max`).
- **Trigger on one of your points**: it goes, and the later ones count down.
- **Hold the trigger for a second**: all of yours go.
- **Trigger at the sky**: nothing is marked; the game's own trigger works as ever (it may
  switch the laser off).

Every player with the mod sees the points, through walls, with their distance. Each player has
a colour. A player's points fade away together a minute after the last one was set
(`route_seconds`; 0 keeps them), and go when you leave the level or the game. They get smaller
with the distance (`route_size` scales them). The host needs version 0.2.0 or later too;
otherwise only you see your points, and the mod says so.

## Install

The zip brings everything, UE4SS included: drag its `IntoTheRadius2` folder into the game folder,
or drop the zip on the mod manager. By hand: the mod goes to
`IntoTheRadius2\Binaries\Win64\ue4ss\Mods\ItR2VisualCues`, and the empty `enabled.txt` in it
switches it on; `mods.txt` needs no line. It works with or without ItR2Avatar. Leave
`Scripts\harness.lua` out of a release: it is for development.

## On the desktop

A small panel at the bottom left of the game window (never in the headset) shows the version,
the cues that are on, and the state of the headset display and of calls. With the game window
in front:

- **Ctrl+Shift+1** test arc, 15 m to your right for 5 s
- **Ctrl+Shift+2** send a call
- **Ctrl+Shift+3** fake an incoming call from 8 m behind you

`settings.txt` explains every setting; saved changes apply within two seconds. Beside it the
mod writes `status.md` (every 5 s) and `session-<time>.md` (the last five are kept).

## What it does not cover

- Sounds the game's own C++ code plays without a component, so anything not in the table:
  bullets passing, grenades, the detector's beeps.
- Speech and radio: the game has subtitles.
- Whether a wall muffles a sound. The ranges are plain distances.

Left out from the After the Fall version: the swarm warning (no hordes here, and no sound that
announces one), COMBAT / OUT OF COMBAT (no combat music was found, and what the enemies are
thinking is not something you hear), arcs for named special enemies except the boss, teammate
downed (no such state was found), and arcs for handles (doors can be had with `sound_rules`).

## How it draws

One flat panel on the VR camera, 1.2 m ahead, made of the game's own widgets and its own
"no depth" widget material, so that walls and the gun in your hand do not cover it. Chosen
because materials cooked outside the game do not load in it. If the arcs cannot be built, the
panel shows words ("behind-left"); if no panel can be made, the desktop panel says so.

## Tests

From the repository's root: `lua tools/visualcues_test.lua` (Lua 5.4). It checks the logic and
runs the whole mod against a stand-in for the game, alone and as four networked PCs. That
proves the code's decisions, not that the game behaves like the stand-in.

In the game (2026-12-14, flat window, Forest zone, with and without ItR2Avatar): arcs came from
real fragments and creeps (steps, running, voices, attacks, idle sound); a mimic's shots were
recognised, though it stood in view, where no arc belongs. 24 level changes without an error. The
Lua takes about 0.1 ms a frame, and 0.7 ms ten times a second (5 to 10 ms at worst). Not seen yet: the headset
picture, a call between two PCs, the boss, anomalies, mission items, a real tide.
