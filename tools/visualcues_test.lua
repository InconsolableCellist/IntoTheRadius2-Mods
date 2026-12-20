-- Offline checks of ItR2 VisualCues (run with lua 5.4 from the repo root:
--   lua tools/visualcues_test.lua [folder of the mod]).
-- Part 1 checks logic.lua. Part 2 runs the real main.lua, sounds.lua, hud.lua and net.lua
-- against a small stand-in for the game: fake players, enemies, widgets and a fake network.
-- It shows that the code runs and decides correctly, not that the game behaves like the
-- stand-in; only a run of the game can show that.
-- The version the mod says it has, plain and as a pattern
local VER = io.open("ue4ss/ItR2VisualCues/Scripts/main.lua"):read("a"):match('local VERSION = "([^"]+)"')
local VER_P = VER:gsub("%.", "%%.")
local ROOT = (arg[1] or "ue4ss/ItR2VisualCues"):gsub("[\\/]$", "")
local n, fails = 0, 0
local function check(what, got, want)
    n = n + 1
    if got ~= want then fails = fails + 1; print(string.format("FAIL %s: got %s, want %s", what, tostring(got), tostring(want)))
    else print("ok   " .. what) end
end
local function near(what, got, want, by) check(what, type(got) == "number" and math.abs(got - want) <= (by or 0.01) and "near" or got, "near") end
local function read(path) local f = assert(io.open(path, "r")); local s = f:read("a"); f:close(); return s end

---------------------------------------------------------------------------------------------
-- Part 1: logic.lua
---------------------------------------------------------------------------------------------
local L = assert(loadfile(ROOT .. "/Scripts/logic.lua"))()
local D = L.parse_settings("")

-- Settings
check("settings.txt is the one the mod writes", read(ROOT .. "/settings.txt") == L.default_settings_text(), true)
local _, notes = L.parse_settings(L.default_settings_text())
check("defaults parse without remarks", #notes, 0)
check("defaults: no change after a round trip", #L.changed_settings(D, (L.parse_settings(L.default_settings_text()))), 0)
check("default view angle", D.view_angle, 60)
check("default arcs", D.noise_max_markers, 2)
check("default call stick", D.call_thumbstick .. " " .. D.call_press, "left double")
check("sound rules off by default", D.sound_rules, false)
local s
s, notes = L.parse_settings("view_angle = 400\r\nnoise = OFF\r\nhud_opacity = 0,4\ncall_press = triple\nfoo = 1\n# tide = off\ngunfire = maybe\nhud_size=abc")
check("too large is clamped", s.view_angle, 150)
check("off in any case", s.noise, false)
check("decimal comma", s.hud_opacity, 0.4)
check("bad choice keeps the default", s.call_press, "double")
check("commented line ignored", s.tide, true)
check("bad on/off keeps the default", s.gunfire, true)
check("bad number keeps the default", s.hud_size, 1)
check("remarks: clamp, choice, unknown, on/off, number", #notes, 5)
check("rules", L.match_rule(L.parse_rules("door=DOOR, Explosion=BLAST, =x, y="), "MS_Mine_explosion"), "BLAST")
check("rules: bad pairs dropped", #L.parse_rules("door=DOOR, =x, y="), 1)
check("rules: no match", L.match_rule(L.parse_rules("door=DOOR"), "MS_Tide"), nil)

-- Directions: x forward, y right
local function head_at(yaw, x, y)
    local r = math.rad(yaw or 0)
    return { x = x or 0, y = y or 0, z = 1.7, flat = { x = math.cos(r), y = math.sin(r) }, f = { x = math.cos(r), y = math.sin(r), z = 0 },
        r = { x = -math.sin(r), y = math.cos(r), z = 0 }, u = { x = 0, y = 0, z = 1 } }
end
local h = head_at(0)
near("right is +90", (L.bearing(h, { x = 0, y = 5, z = 0 })), 90)
near("left is -90", (L.bearing(h, { x = 0, y = -5, z = 0 })), -90)
near("behind is 180", math.abs((L.bearing(h, { x = -5, y = 0, z = 0 }))), 180)
near("bearing follows the head", (L.bearing(head_at(90), { x = 0, y = 5, z = 0 })), 0)
near("across the +-180 seam", (L.bearing(head_at(170), { x = math.cos(math.rad(-170)) * 5, y = math.sin(math.rad(-170)) * 5, z = 0 })), 20)
check("59 degrees is in view", L.in_view(59, 5, 60), true)
check("61 degrees is not", L.in_view(-61, 5, 60), false)
check("straight above is in view", L.in_view(180, 0.5, 60), true)
check("behind a wall or on the ceiling ahead: in view all the same", L.sees(h, { x = 5, y = 1, z = 9 }, 60), true)
check("sectors", table.concat({ L.sector(0), L.sector(22), L.sector(23), L.sector(90), L.sector(180), L.sector(-180), L.sector(-90), L.sector(-23) }, " "), "0 0 1 2 4 4 6 7")
check("words", L.sector_word(3) .. " " .. L.sector_word(5), "behind-right behind-left")
local ff = L.flat_forward({ x = 0.01, y = 0, z = -1 }, { x = 0, y = 1, z = 0 })
near("looking at your feet: the head's top points the way", ff.y, 1)
ff = L.flat_forward({ x = 0, y = 0, z = 1 }, { x = 0, y = 1, z = 0 })
near("looking straight up: away from it", ff.y, -1)

-- The gesture
local function clicks(cfg, list) -- list of { time, left, right }
    local st, out = L.new_stick(), {}
    for _, c in ipairs(list) do local hit = L.stick(st, c[1], c[2], c[3], cfg); if hit then out[#out + 1] = hit .. "@" .. c[1] end end
    return table.concat(out, " ")
end
check("one click: nothing", clicks(D, { { 0, true }, { 0.1, false }, { 2, false } }), "")
check("double click", clicks(D, { { 0, true }, { 0.1, false }, { 0.3, true }, { 0.35, true }, { 0.4, false } }), "left@0.3")
check("two slow clicks: nothing", clicks(D, { { 0, true }, { 0.1, false }, { 0.6, true }, { 0.7, false } }), "")
check("three clicks: one call", clicks(D, { { 0, true }, { 0.1, false }, { 0.2, true }, { 0.3, false }, { 0.4, true }, { 0.5, false } }), "left@0.2")
check("right stick ignored by default", clicks(D, { { 0, false, true }, { 0.1, false, false }, { 0.2, false, true } }), "")
check("both sticks in: nothing", clicks(D, { { 0, true }, { 0.1, false }, { 0.2, true, true }, { 0.3, true, false }, { 0.4, false } }), "")
check("either: right", clicks(setmetatable({ call_thumbstick = "either" }, { __index = D }), { { 0, false, true }, { 0.1 }, { 0.2, false, true } }), "right@0.2")
check("hold", clicks(setmetatable({ call_press = "hold" }, { __index = D }), { { 0, true }, { 0.5, true }, { 0.61, true }, { 0.8, true } }), "left@0.61")
check("single", clicks(setmetatable({ call_press = "single" }, { __index = D }), { { 0, true }, { 0.1, true }, { 0.2, false } }), "left@0")

-- Movement and sounds
local m = {}
L.mover(m, 0, { x = 0, y = 0 })
near("a standing enemy has no speed", L.mover(m, 0.4, { x = 0, y = 0 }), 0)
near("walking", L.mover(m, 0.8, { x = 0.6, y = 0 }), 1.5)
check("standing: no footsteps", L.footstep_range(0, D), 0)
check("shuffling in place: no footsteps", L.footstep_range(0.05, D), 0)
check("creeping carries 5 m", L.footstep_range(0.15, D), 5)
check("creeping, the game's volume 0.35: 5 m", L.footstep_range(0.15, D, 0.35), 5)
check("slow, the game's volume 0.5: 6 m", L.footstep_range(0.56, D, 0.5), 6)
check("walking, the game's volume 1: 12 m", L.footstep_range(1.5, D, 1), 12)
check("running, volume 1.5: the full 20 m", L.footstep_range(3.8, D, 1.5), 20)
check("walking carries 12 m", L.footstep_range(1.5, D), 12)
check("running carries 20 m", L.footstep_range(4, D), 20)
near("placed elsewhere: not a step", L.mover(m, 1.2, { x = 60, y = 0 }), 0)
local o = {}
check("a short sound counts", (L.oneshot(o, 0, true, 5)), true)
check("for its length", (L.oneshot(o, 4, true, 5)), true)
check("a component that never stops does not", (L.oneshot(o, 6, true, 5)), false)
check("and is reported once", select(2, L.oneshot(o, 7, true, 5)), nil)
L.oneshot(o, 8, false, 5)
check("after a stop it counts again", (L.oneshot(o, 9, true, 5)), true)
local foes = { { pos = { x = 5, y = 0, z = 0 } }, { pos = { x = 9, y = 0, z = 0 } } }
check("a sound belongs to the enemy beside it", (L.attribute({ x = 5.5, y = 0, z = 0 }, foes, {}, 2)), foes[1])
check("not to one farther than the radius", (L.attribute({ x = 2, y = 0, z = 0 }, foes, {}, 2)), nil)
check("not when a player is nearer to it", (L.attribute({ x = 5.5, y = 0, z = 0 }, foes, { { x = 5.6, y = 0, z = 0 } }, 2)), nil)

-- Noise arcs
local function noise_run(list, cfg, at) -- list of { key, x, y }
    local N = L.new_noise()
    local pos = {}
    for _, e in ipairs(list) do pos[e[1]] = { x = e[2], y = e[3], z = 1 }; L.noise_report(N, 0, e[1], "footsteps", pos[e[1]], h, cfg or D) end
    return N, (L.noise_tick(N, at or 0.1, h, cfg or D, function(k) return pos[k] end)), pos
end
local N, cues = noise_run({ { 1, 10, 0 }, { 2, 8, 3 } })
check("enemies in view: nothing", #cues, 0)
N, cues = noise_run({ { 1, -10, 0 }, { 2, -8, 0.5 }, { 3, 0, 9 } })
check("one arc per direction", #cues, 2)
near("the nearest enemy leads the arc", cues[1].pos.x, -8)
N, cues = noise_run({ { 1, -10, 0 }, { 2, 0, 9 }, { 3, 0, -8 } })
check("two arcs at most", #cues, 2)
check("the nearest directions win", cues[1].pos.y, -8)
N, cues = noise_run({ { 1, -5, 0 } })
check("close: red and pulsing", cues[1].color .. " " .. tostring(cues[1].urgent), "urgent true")
N, cues = noise_run({ { 1, -15, 0 } })
check("farther: orange, quiet", cues[1].color .. " " .. tostring(cues[1].urgent), "noise false")
local pos
N, cues, pos = noise_run({ { 1, -15, 0 } })
pos[1].x = -12
cues = L.noise_tick(N, 0.7, h, D, function() return pos[1] end)
check("closing in: pulses", cues[1].urgent, true)
check("turn to look and it goes", #L.noise_tick(N, 0.8, head_at(180), D, function() return pos[1] end), 0)
N, cues, pos = noise_run({ { 1, -15, 0 } })
check("quiet for 2.5 s: gone", #L.noise_tick(N, 2.6, h, D, function() return pos[1] end), 0)
N, cues, pos = noise_run({ { 1, -15, 0 } })
for t = 1, 6 do L.noise_report(N, t, 1, "footsteps", pos[1], h, D); cues = L.noise_tick(N, t, h, D, function() return pos[1] end) end
check("noise without end: the arc goes after 6 s", #cues, 0)
check("and the enemy is left alone", L.noise_report(N, 8, 1, "footsteps", pos[1], h, D), nil)
check("for 4 s", L.noise_report(N, 10.1, 1, "footsteps", pos[1], h, D), "new")
check("a dead enemy's arc goes", #L.noise_tick(N, 10.2, h, D, function() return nil end), 0)
check("noise off", L.noise_report(L.new_noise(), 0, 1, "x", { x = -5, y = 0, z = 0 }, h, setmetatable({ noise = false }, { __index = D })), nil)

-- Point cues, text lines, the tide
local P = L.new_points()
check("a point cue", L.point_raise(P, 0, "a", {}, 4, 60), true)
check("not again within its gap", L.point_raise(P, 5, "a", {}, 4, 60), false)
check("it ends", #L.point_tick(P, 5), 0)
check("and may come back later", L.point_raise(P, 61, "a", {}, 4, 60), true)
local T = {}
L.flash(T, 0, "a", "text", 2); L.flash(T, 0, "b", "text", 2); L.flash(T, 0, "c", "text", 2); L.flash(T, 1, "c", "text", 2)
check("two lines at most, the newest last", #T .. T[1].text .. T[2].text, "2bc")
check("the same text again extends its line", #L.flash_tick(T, 2.5), 1)
local W = {}
check("no alarm", L.tide(W, false, false), nil)
check("alarm", L.tide(W, true, false), "TIDE ALARM")
check("once", L.tide(W, true, false), nil)
check("the tide itself", L.tide(W, true, true), "TIDE")
check("afterwards", L.tide(W, false, false), nil)
local mt = {}
local function mask(inside, worn, left) local t, c, _, new = L.mask(mt, { inside = inside, worn = worn, left = left, danger = 30 }); return t and (t .. " " .. c .. (new and " new" or "")) end
check("mask: outside nothing", mask(false), nil)
check("mask: none on", mask(true, false), "NO MASK urgent new")
check("mask: said once", mask(true, false), nil)
check("mask: on, time not known yet", mask(true, true), nil)
check("mask: the time going in", mask(true, true, 124.2), "MASK 2:05 text new")
check("mask: then quiet", mask(true, true, 121), nil)
check("mask: at two minutes", mask(true, true, 119.8), "MASK 2:00 text new")
check("mask: quiet again", mask(true, true, 70), nil)
check("mask: danger", mask(true, true, 29.5), "MASK 0:30 urgent new")
check("mask: counting", mask(true, true, 8.1), "MASK 0:09 urgent")
check("mask: empty", mask(true, true, 0), "MASK EMPTY urgent new")
check("mask: out again", mask(false), nil)
local ml = {}
L.flash(ml, 0, "MASK 0:30", "urgent", 1.5, "mask"); L.flash(ml, 1, "MASK 0:29", "urgent", 1.5, "mask")
check("mask: one line that counts", #ml .. ml[1].text, "1MASK 0:29")

-- Layout
local function cue(x, y, more) local c = { key = "k", pos = { x = x, y = y, z = 1.7 }, started = 0, till = 8, priority = 1, color = "call" }; for k, v in pairs(more or {}) do c[k] = v end return c end
local out = L.layout(1, { cue(0, 5) }, h, D)
check("right of you: an arc", out[1].shape, "arc")
near("on the right side of the ring", out[1].angle, 90)
check("in view: nothing", #L.layout(1, { cue(5, 0) }, h, D), 0)
out = L.layout(1, { cue(10, 1, { show_in_view = true }) }, h, D)
check("a caller in view: the thin circle", out[1].shape, "circle")
near("at the caller", out[1].x, 0.1)
check("a caller in view but outside the ring: nothing", #L.layout(1, { cue(10, 9, { show_in_view = true }) }, h, D), 0)
local many = {}
for i = 1, 9 do many[i] = cue(-5, i, { key = "k" .. i, priority = i }) end
out = L.layout(1, many, h, D)
check("six arcs at most", #out, 6)
check("the most important first", out[1].key, "k9")
near("opacity at rest", L.alpha(3, 0, 8, 0.5), 0.5)
near("fades at the end", L.alpha(7.7, 0, 8, 0.5), 0.25)
check("reached: off by default", L.reached(h, { x = 1, y = 0, z = 1.7 }, D), false)
check("reached: near and facing", L.reached(h, { x = 4, y = 0, z = 1.7 }, setmetatable({ call_clear_meters = 6 }, { __index = D })), true)
check("reached: not behind you", L.reached(h, { x = -4, y = 0, z = 1.7 }, setmetatable({ call_clear_meters = 6 }, { __index = D })), false)

-- Protocol
check("hello", L.msg_hello("0.1.0"), "ItR2Vc1|H|0.1.0")
check("hello parsed", L.parse_to_host("ItR2Vc1|H|0.1.0").version, "0.1.0")
check("call parsed", L.parse_to_host("ItR2Vc1|C|7").n, 7)
for _, bad in ipairs({ "ItR2Av1|VoltexRex", "ItR2Vc2|H|0.1.0", "ItR2Vc1|", "ItR2Vc1|H|", "ItR2Vc1|H|1.0", "ItR2Vc1|H|0.1.0|x", "ItR2Vc1|C|100", "ItR2Vc1|C|-1", "ItR2Vc1|C|1.5",
    "ItR2Vc1|C|7|8", "ItR2Vc1|C|1e1", "Default", "ItR2Vc1|H|" .. string.rep("1", 300) }) do
    check("host refuses " .. bad:sub(1, 30), L.parse_to_host(bad), nil)
end
check("host refuses what is not text", L.parse_to_host(nil), nil)
local r = L.parse_to_client(L.msg_relay(257, 3, { x = -12.345, y = 6, z = 0.5 }, "Plasma Fox"))
check("relay: who", r.id .. " " .. r.name, "257 Plasma Fox")
near("relay: where", r.pos.x, -12.35, 0.011)
check("relay: a separator in the name is harmless", L.parse_to_client(L.msg_relay(1, 3, { x = 0, y = 0, z = 0 }, "a|b\nc")).name, "a b c")
check("relay: an empty name", L.parse_to_client(L.msg_relay(1, 3, { x = 0, y = 0, z = 0 }, "")).name, "Teammate")
check("relay: a long name is cut", #L.parse_to_client(L.msg_relay(1, 3, { x = 0, y = 0, z = 0 }, string.rep("x", 300))).name, 40)
check("a name is never cut inside a letter", L.utf8_cut("ab\xD0\x96", 3), "ab")
check("short name", L.short_name("  Plasma Fox"), "Plasma")
check("relay fits the limit", #L.msg_relay(2147483647, 99, { x = -99999, y = -99999, z = -99999 }, string.rep("x", 300)) <= L.MAX_MESSAGE, true)
check("welcome", L.parse_to_client("ItR2Vc1|W|0.1.0|2").others, 2)
check("ack", L.parse_to_client("ItR2Vc1|A|5|2").count, 2)
for _, bad in ipairs({ "hello", "ItR2Vc1|W|x|2", "ItR2Vc1|W|0.1.0|999", "ItR2Vc1|A|5|", "ItR2Vc1|C|1|1|1|1|x", "ItR2Vc1|C|1|1|nan|0|0|x", "ItR2Vc1|C|1|1|99999999999|0|0|x", "ItR2Vc1|C|-1|1|0|0|0|x",
    "ItR2Vc1|C|1|1|0|0|0|" .. string.rep("x", 300) }) do
    check("client refuses " .. bad:sub(1, 34), L.parse_to_client(bad), nil)
end
local b, ok = {}, 0
for _ = 1, 10 do if L.allow(b, 0, 1, 3) then ok = ok + 1 end end
check("rate limit: three at once", ok, 3)
check("rate limit: one more a second later", L.allow(b, 1, 1, 3), true)

-- Route marks
do
    local st, at0, fw = L.new_marks(), { x = 0, y = 0, z = 1 }, { x = 1, y = 0, z = 0 }
    check("marks: the first is 1", L.mark_add(st, 5, nil, { x = 10, y = 0, z = 1 }, "Ann"), 1)
    check("marks: then 2", L.mark_add(st, 5, nil, { x = 0, y = 10, z = 1 }), 2)
    check("marks: no gaps", L.mark_add(st, 5, 4, { x = 0, y = 0, z = 0 }), nil)
    check("marks: aimed at one, it goes", select(2, L.mark_press(st[5].list, at0, fw, { x = 30, y = 0, z = 1 }, 9)), 1)
    check("marks: just beside it, a new one", L.mark_press(st[5].list, at0, { x = 0.995, y = 0.0998, z = 0 }, { x = 30, y = 3, z = 1 }, 9), "add")
    check("marks: one behind you is not aimed at", L.mark_press({ { x = -5, y = 0, z = 1 } }, at0, fw, { x = 3, y = 0, z = 1 }, 9), "add")
    check("marks: the sky", L.mark_press({}, at0, fw, nil, 9), "none")
    check("marks: no more than the setting", L.mark_press({ { x = 0, y = 9, z = 0 } }, at0, fw, { x = 3, y = 0, z = 1 }, 1), "full")
    L.mark_erase(st, 5, 1)
    check("marks: the later one counts down", L.marks_list(st)[1].k .. " " .. L.marks_list(st)[1].pos.y, "1 10")
    L.mark_erase(st, 5, 1)
    check("marks: none left", next(st), nil)
    local t, got = L.new_trigger(), {}
    for _, e in ipairs({ { 1, 1 }, { 2, 1 }, { 3, 0 }, { 4, 1 }, { 4.5, 1 }, { 5.1, 1 }, { 7, 1 }, { 8, 0.5 }, { 9, 0 }, { 10, 0.5 }, { 11, 1 }, { 11.1, 0 } }) do
        local x = L.trigger(t, e[1], e[2], 1); if x then got[#got + 1] = x .. e[1] end
    end
    check("trigger: pulled from the start does not count; press, hold once, press", table.concat(got, " "), "press4 hold5.1 press11")
    near("marks: turned to the head", L.mark_view({ x = 0, y = 0, z = 1 }, { x = 10, y = 0, z = 1 }, 1).yaw, 180)
    near("marks: near, 0.06 of the distance", L.mark_angle(3), 0.06)
    near("marks: smaller to the eye at 10 m", L.mark_angle(10), 0.0369, 0.001)
    near("marks: smallest far away", L.mark_angle(200), 0.02)
    check("marks: solid for half their time", L.mark_alpha(30, 60), 1)
    near("marks: then fading", L.mark_alpha(45, 60), 0.5)
    check("marks: then gone", L.mark_alpha(61, 60), 0)
    check("marks: with 0 they stay", L.mark_alpha(9999, 0), 1)
    local m = L.parse_to_host(L.msg_mark("add", 3, { x = -12.345, y = 6, z = 0.5 }))
    check("marks: to the host and back", m.op .. m.k, "add3"); near("marks: where", m.pos.x, -12.35, 0.011)
    check("marks: erase", L.parse_to_host(L.msg_mark("erase", 2)).k, 2)
    check("marks: clear", L.parse_to_host(L.msg_mark("clear")).op, "clear")
    m = L.parse_to_client(L.msg_mark_relay("add", 257, 3, { x = 1, y = 2, z = 3 }, "a|b"))
    check("marks: relay", m.id .. m.k .. m.name .. m.pos.z, "2573a b3.0")
    check("marks: relay erase", L.parse_to_client(L.msg_mark_relay("erase", 257, 3)).k, 3)
    check("marks: relay clear", L.parse_to_client(L.msg_mark_relay("clear", 257)).id, 257)
    for _, bad in ipairs({ "M|0|1|1|1", "M|10|1|1|1", "M|1|1|1", "M|1|x|1|1", "M|1|99999999999|1|1", "E|0", "E|", "X|1" }) do check("marks: host refuses " .. bad, L.parse_to_host("ItR2Vc1|" .. bad), nil) end
    for _, bad in ipairs({ "M|1|0|1|1|1|x", "M|1|1|1|1|nan|x", "E|1", "X|", "X" }) do check("marks: client refuses " .. bad, L.parse_to_client("ItR2Vc1|" .. bad), nil) end
    check("versions", tostring(L.version_at_least("0.2.0", "0.2.0")) .. tostring(L.version_at_least("0.1.9", "0.2.0")) .. tostring(L.version_at_least("1.0.0", "0.2.0")), "truefalsetrue")
end

---------------------------------------------------------------------------------------------
-- Part 2: the whole mod against a stand-in for the game
---------------------------------------------------------------------------------------------
-- Game objects are userdata to UE4SS, so the stand-ins are too: light userdata that all
-- share one metatable and look themselves up here. Calling an unknown method is an error.
local OBJ, KEEP, next_addr = {}, {}, 0x10000
local function obj(class, fields)
    local anchor = {}
    local fn = function() return anchor end
    KEEP[#KEEP + 1] = fn -- keeps the id below from being used again
    local u = debug.upvalueid(fn, 1)
    next_addr = next_addr + 64
    OBJ[u] = { class = class, f = fields or {}, addr = next_addr, live = true, calls = {} }
    return u
end
local function fname(text) return { ToString = function() return text end, name = text } end
local CLASSES = {}
local COMMON = {
    IsValid = function(u) return OBJ[u].live end,
    GetAddress = function(u) return OBJ[u].addr end,
    GetClass = function(u)
        local c = OBJ[u].class
        CLASSES[c] = CLASSES[c] or obj("Class", { GetFName = function() return fname(c) end })
        return CLASSES[c]
    end,
    GetFName = function(u) return fname(OBJ[u].f.name or OBJ[u].class) end,
    GetFullName = function(u) return OBJ[u].class .. " " .. OBJ[u].addr end,
}
debug.setmetatable(obj("None"), {
    __index = function(u, k)
        local o = OBJ[u]
        if o.reused then o.reused = o.reused + 1 end
        if o.f[k] ~= nil then return o.f[k] end
        return COMMON[k]
    end,
    __newindex = function(u, k, v) OBJ[u].f[k] = v end,
})
local function V(x, y, z) return { X = x * 100, Y = y * 100, Z = z * 100 } end

local clock = 100
local WIDGET = { -- what the HUD and the panel may call; each call is counted
    Image = { "SetRenderTransformAngle", "SetVisibility" }, Border = { "SetBrushColor", "SetPadding", "SetContentColorAndOpacity", "SetRenderTransformAngle", "SetVisibility", "SetContent" },
    CanvasPanel = { "SetVisibility" }, TextBlock = { "SetFont", "SetJustification", "SetShadowOffset", "SetShadowColorAndOpacity", "SetText", "SetVisibility", "SetColorAndOpacity", "SetRenderOpacity" },
    VerticalBox = { "SetVisibility" }, Slot = { "SetAlignment", "SetPosition", "SetSize", "SetAutoSize", "SetAnchors" },
}
local function widget(class, parent)
    local u
    local f = { GetParent = function() return parent end, Font = { Size = 24 } }
    for _, name in ipairs(WIDGET[class]) do f[name] = function(_, ...) local c = OBJ[u].calls; c[name] = { ... }; c.n = (c.n or 0) + 1 end end
    if class == "CanvasPanel" then
        f.AddChildToCanvas = function(_, child) local s = widget("Slot", u); OBJ[child].f.Slot = s; OBJ[child].f.GetParent = function() return u end; return s end
    end
    u = obj(class, f)
    return u
end

-- One PC with the mod installed.
local function new_world(tag, authority, opts)
    opts = opts or {}
    local w = { tag = tag, hooks = {}, keys = {}, files = {}, log = {}, finds = 0, enemies = {}, anomalies = {}, items = {}, pawns = {}, tablets = {}, pcs = {}, down = {}, sent = 0, widgets = {}, comps = {} }
    for k, v in pairs(opts.files or {}) do w.files[k] = v end
    local statics = {}
    local function static(path, class, f) statics[path] = obj(class or "Class", f or {}); OBJ[statics[path]].path = path; return statics[path] end
    local lists = {
        ["/Script/Engine.PlayerController"] = function() return w.pcs end,
        ["/Script/IntoTheRadius2.RadiusAICharacterBase"] = function() return w.enemies end,
        ["/Script/IntoTheRadius2.AnomalyBase"] = function() return w.anomalies end,
        ["/Script/IntoTheRadius2.RadiusPlayerCharacter"] = function() return w.pawns end,
        ["/Game/ITR2/BPs/Items/Equipment/Tablet/BP_Tablet.BP_Tablet_C"] = function() return w.tablets end,
        ["/Game/ITR2/BPs/Items/Equipment/Anti_Distortion_Helmets/BPA_ADH.BPA_ADH_C"] = function() return w.masks or {} end,
        ["/Game/ITR2/BPs/Items/MissionItems/BP_MissionItem3.BP_MissionItem3_C"] = function() return w.items end,
    }
    for path in pairs(lists) do static(path) end
    static("/Script/IntoTheRadius2.RadiusNonHumanAICharacter"); static("/Script/IntoTheRadius2.RadiusAIPawnBase")
    static("/Script/Engine.AudioComponent"); static("/Script/UMG.WidgetComponent")
    static("/Script/Engine.Default__GameplayStatics", "GameplayStatics", { GetAllActorsOfClass = function(_, ctx, cls, out)
        assert(OBJ[ctx].live, "dead context")
        if opts.no_quick_find then return end
        for i, a in ipairs((lists[OBJ[cls].path] or function() return {} end)()) do out[i] = { get = function() return a end } end
    end })
    if not opts.no_material then static("/Game/ITR2/MaterialLibrary/UI/M_Widget3DPassThrough_NoDepth.M_Widget3DPassThrough_NoDepth", "Material") end
    static("/Script/AssetRegistry.Default__AssetRegistryHelpers", "Helpers", { GetAsset = function() return nil end })
    for _, c in ipairs({ "Image", "Border", "CanvasPanel", "TextBlock" }) do static("/Script/UMG." .. c, "Class", { widget = c }) end
    static("/Game/ITR2/BPs/Player/WBP_PlayerDebug.WBP_PlayerDebug_C")
    static("/Script/UMG.Default__WidgetBlueprintLibrary", "Lib", { Create = function()
        local canvas = widget("CanvasPanel")
        local v = widget("VerticalBox", canvas); OBJ[v].f.Slot = widget("Slot", canvas)
        local border = widget("Border", v)
        local u
        u = obj("WBP_PlayerDebug_C", { PlayerName_txt = widget("TextBlock", border), Ping_txt = widget("TextBlock", v), TextBlock = widget("TextBlock", v),
            AddToViewport = function() w.panel = u end, SetVisibility = function() end, RemoveFromParent = function() w.panel = nil end })
        return u
    end })
    local W2 = "/Game/ITR2/BPs/AI/Enemies/Mimic/BP_RadiusNPCCharacterMimicBase.BP_RadiusNPCCharacterMimicBase_C:"
    for _, f in ipairs({ "OnStartFire", "OnStartBurstFire", "OnStopFire", "Multicast_Reload" }) do static(W2 .. f, "Function") end
    static("/Script/IntoTheRadius2.RadiusFirearmComponent:MulticastShootProjectile", "Function")
    for _, f in ipairs({ "PlaySoundAtLocation", "SpawnSoundAtLocation", "SpawnSoundAttached" }) do static("/Script/Engine.GameplayStatics:" .. f, "Function") end
    w.MIMIC, w.statics = W2, statics
    static("/Script/Engine.Default__KismetSystemLibrary", "Lib", { LineTraceSingle = function(_, ctx, from, to, _, _, _, _, hit)
        assert(OBJ[ctx].live, "dead context")
        if not w.dot then return false end
        hit.ImpactPoint = V(w.dot.x, w.dot.y, w.dot.z)
        return true
    end })

    -- The player: a pawn with a VR camera, looking along +x from (0, 0).
    function w.pawn(pid, name, x, y, yaw)
        local p = { x = x, y = y, yaw = yaw or 0 }
        local function dir(a) return function() local r = math.rad(p.yaw + a); return { X = math.cos(r), Y = math.sin(r), Z = 0 } end end
        local cam = obj("ReplicatedVRCameraComponent", { name = "VR Replicated Camera", K2_GetComponentLocation = function() return V(p.x, p.y, 1.7) end,
            GetForwardVector = dir(0), GetRightVector = dir(90), GetUpVector = function() return { X = 0, Y = 0, Z = 1 } end })
        local ps = obj("PlayerState", { GetPlayerId = function() return pid end, GetPlayerName = function() return fname(name) end })
        local u
        u = obj("BP_RadiusPlayerCharacter_Gameplay_C", { VRReplicatedCamera = cam, PlayerState = ps, K2_GetActorLocation = function() return V(p.x, p.y, 0) end,
            BPC_PlayerPostProcess = obj("PP", { TideAudioStarted = false }),
            BPC_PlayerBracelet = obj("Bracelet", { InsideDistortion = false, DangerTimeThreshold = 20 }),
            AddComponentByClass = function(_, cls, manual, xf, deferred)
                assert(cls == statics["/Script/UMG.WidgetComponent"] and manual and deferred, "unexpected component")
                if opts.no_component then return nil end
                local c, o = nil, { visible = true, redraws = 0, xf = xf }
                c = obj("WidgetComponent", { K2_AttachToComponent = function(_, to) o.parent = to end, SetCollisionEnabled = function(_, v) o.collision = v end,
                    SetGenerateOverlapEvents = function() end, SetCastShadow = function() end, SetOnlyOwnerSee = function() end, SetHiddenInSceneCapture = function() end, SetTranslucentSortPriority = function() end,
                    SetDrawSize = function(_, s) o.size = s end, SetWidget = function(_, wd) o.widget = wd end, SetVisibility = function(_, v) o.visible = v end, IsVisible = function() return o.visible end,
                    RequestRedraw = function() o.redraws = o.redraws + 1 end, GetRenderTarget = function() return obj("RT") end, GetMaterialInstance = function() return obj("MID") end,
                    K2_SetWorldLocationAndRotation = function(_, at, rot) o.at, o.rot = at, rot end, SetWorldScale3D = function(_, s) o.scale = s.X end,
                    K2_DestroyComponent = function() OBJ[c].live = false end })
                o.obj = c
                w.comps[#w.comps + 1] = o
                return c
            end, FinishAddComponent = function() end })
        p.obj, p.ps, p.cam, p.pid, p.name = u, ps, cam, pid, name
        return p
    end
    -- A laser pointer in the right hand, as the game has it: its trigger switches the laser.
    function w.pointer(p)
        local path = "/Game/ITR2/BPs/Items/Firearms/Attachments/Illumination/BPA_Attachment_Pointer.BPA_Attachment_Pointer_C"
        local cls = statics[path] or static(path)
        local q = { dir = { 1, 0 } }
        q.obj = obj("BP_Att_Pointer_small_Red_C", { bIsOn = true, IsA = function(_, c) return c == cls end, K2_GetActorLocation = function() return V(p.x, p.y, 1) end,
            GetActorForwardVector = function()
                local d = w.dot or { x = p.x + 1, y = p.y, z = 1 }
                local x, y, z = d.x - p.x, d.y - p.y, d.z - 1
                local l = math.sqrt(x * x + y * y + z * z)
                return { X = x / l, Y = y / l, Z = z / l }
            end,
            OnUsed = function(u) OBJ[u].f.bIsOn = not OBJ[u].f.bIsOn; q.used = (q.used or 0) + 1 end, DoChangeState = function(u, v) OBJ[u].f.bIsOn = v end })
        q.held = true
        OBJ[p.obj].f.TriggerAlphaRight, OBJ[p.obj].f.TriggerAlphaLeft = 0.0, 0.0
        OBJ[p.obj].f.RightMotionController = obj("Grip", { GetGrippedActors = function(_, out) if q.held then out[1] = { get = function() return q.obj end } end end })
        OBJ[p.obj].f.LeftMotionController = obj("Grip", { GetGrippedActors = function() end })
        function q.pull(v) OBJ[p.obj].f.TriggerAlphaRight = v; if v == 1 and q.toggles then OBJ[q.obj].f.OnUsed(q.obj) end end
        return q
    end
    -- The route marks showing: "number distance" from their texts.
    function w.points()
        local out = {}
        for _, c in ipairs(w.comps) do
            if c.at and c.visible and OBJ[c.obj].live then out[#out + 1] = string.format("%.0f,%.0f", c.at.X / 100, c.at.Y / 100) end
        end
        table.sort(out)
        return table.concat(out, " ")
    end
    function w.pc(p, is_local)
        local u
        u = obj("BP_RadiusPlayerController_C", { Pawn = p.obj, PlayerState = p.ps, IsLocalController = function() return is_local end, HasAuthority = function() return authority end,
            IsInputKeyDown = function(_, k) return w.down[k.KeyName.name] == true end, SetHapticsByValue = function(_, f) w.buzz = f end,
            ServerCamera = function(_, f) w.sent = w.sent + 1; w.net("sc", u, f.name) end, ClientMessage = function(_, t) w.sent = w.sent + 1; w.net("cm", u, t) end })
        return u
    end
    w.net = function() end
    -- The engine's own player object: one for the whole game, naming the current controller.
    w.lp = obj("LocalPlayer", setmetatable({}, { __index = function(_, k)
        if k ~= "PlayerController" then return nil end
        for _, u in ipairs(w.pcs) do if OBJ[u].live and OBJ[u].f.IsLocalController() then return u end end
    end }))

    -- The dev game copy's path, for the harness; the files themselves come from ROOT.
    local DEV = "C:/dev/itr2-mod/game/Mods/ItR2VisualCues"
    local base = opts.dev and DEV or ROOT
    w.base = base
    -- What UE4SS gives a mod.
    local env = setmetatable({
        print = function(t) w.log[#w.log + 1] = (t:gsub("\n$", "")) end,
        os = setmetatable({ clock = function() return clock end, remove = function(p) w.files[p] = nil end }, { __index = os }),
        io = { open = function(p, mode)
            p = p:gsub("\\", "/")
            if mode == "w" then w.files[p] = ""; return { write = function(self, ...) w.files[p] = w.files[p] .. table.concat({ ... }); return self end, flush = function() end, close = function() end } end
            if w.files[p] then return { read = function() return w.files[p] end, close = function() end } end
            return nil
        end, lines = function(p) return w.files[p:gsub("\\", "/")]:gmatch("[^\n]+") end },
        FindFirstOf = function() return nil end,
        FName = fname, FText = function(t) return t end, EFindName = { FNAME_Add = 1 },
        Key = { ONE = "1", TWO = "2", THREE = "3" }, ModifierKey = { CONTROL = "c", SHIFT = "s" },
        RegisterKeyBind = function(k, mods, fn) assert(#mods == 2); w.keys[k] = fn end,
        ExecuteInGameThread = function(fn) fn() end,
        LoopAsync = function() error("LoopAsync must never be used") end,
        NotifyOnNewObject = function() error("not expected") end,
        LoopInGameThreadAfterFrames = function(_, fn) local old = w.frame; w.frame = old and function() old(); fn() end or fn end,
        LoopInGameThreadWithDelay = function(_, fn) local old = w.poll; w.poll = old and function() old(); fn() end or fn end,
        RegisterHook = function(path, fn) assert(statics[path] or path:find("PlayerController"), "no such function " .. path); w.hooks[path] = fn; return 1, 2 end,
        StaticFindObject = function(path) return statics[path] end,
        StaticConstructObject = function(cls, outer)
            if opts.no_construct then return nil end
            assert(OBJ[outer], "outer"); return widget(OBJ[cls].f.widget)
        end,
        FindAllOf = function(name)
            w.finds = w.finds + 1
            if name == "LocalPlayer" then return { w.lp } end
            for path, list in pairs(lists) do if path:match("([^./]+)$") == name then return list() end end
            return nil
        end,
        LoadAsset = function() end,
    }, { __index = _G })
    env.loadfile = function(p) return load(read(p:sub(1, #base) == base and ROOT .. p:sub(#base + 1) or p), "@" .. p, "t", env) end
    function w.start() return env.loadfile(base .. "/Scripts/main.lua")() end
    function w.hook(path, ...)
        local a = { ... }
        for i, v in ipairs(a) do a[i] = { get = function() return v end } end
        w.hooks[path](table.unpack(a))
    end
    function w.has(pattern)
        local c = 0
        for _, l in ipairs(w.log) do if l:find(pattern) then c = c + 1 end end
        for p, t in pairs(w.files) do if p:find("session%-") then for l in t:gmatch("[^\n]+") do if l:find(pattern) and l:find("cue ") then c = c + 1 end end end end
        return c
    end
    function w.hud() return w.comps[#w.comps] end
    -- The arcs showing now, as their angles.
    function w.arcs()
        local hud, out = w.hud(), {}
        if not hud or not hud.visible or not OBJ[hud.obj].live then return out end
        for u, o in pairs(OBJ) do
            local c = o.calls
            if o.class == "Border" and c.SetRenderTransformAngle and c.SetVisibility and c.SetVisibility[1] == 3 and o.world == nil then out[#out + 1] = c.SetRenderTransformAngle[1] end
        end
        table.sort(out)
        return out
    end
    return w
end
local frames = 0
local function run(worlds, seconds, each)
    local till = clock + seconds
    while clock < till - 1e-6 do
        frames = frames + 1
        clock = clock + 1 / 90
        if each then each() end
        for _, w in ipairs(worlds) do
            w.frame()
            if frames % 9 == 0 then w.poll() end
        end
    end
end
local function wipe_widgets() for _, o in pairs(OBJ) do if o.class == "Border" then o.world = "old" end end end
local function enemy(class, x, y, parts)
    local e = { x = x, y = y }
    local f = parts or {}
    f.K2_GetActorLocation = function() return V(e.x, e.y, 1) end
    f.bHidden = false
    f.K2_GetComponentsByClass = function() return e.comps or {} end
    e.obj = obj(class, f)
    return e
end
local function audio(name)
    local a = { on = false }
    a.obj = obj("AudioComponent", { name = name, IsPlaying = function() return a.on end })
    return a
end
local function no_errors(w, what)
    local bad = nil
    for _, l in ipairs(w.log) do if l:find("error") or l:find("FAILED") or l:find("failed") or l:find("ERROR") then bad = bad or l end end
    check(what, bad, nil)
end

-- Single player
local w = new_world("solo", true)
local me = w.pawn(256, "Deaf Fox", 0, 0)
w.pawns, w.pcs = { me.obj }, { w.pc(me, true) }
w.start()
check("starts and says so", w.has("ItR2 VisualCues " .. VER_P .. " loaded"), 1)
check("writes settings.txt when it is missing", w.files[ROOT .. "/settings.txt"], L.default_settings_text())
run({ w }, 3)
no_errors(w, "three quiet seconds without an error")
check("finds actors the quick way", w.has("the quick way"), 1)
check("searches every object only once", w.finds, 1)
check("no HUD is built while there is nothing to show", #w.comps, 0)
check("desktop panel is up", w.panel ~= nil, true)
local slot = OBJ[OBJ[OBJ[w.panel].f.PlayerName_txt].f.GetParent()].f.GetParent()
slot = OBJ[OBJ[slot].f.Slot].calls
check("at the bottom left", slot.SetAnchors[1].Minimum.X .. " " .. slot.SetAnchors[1].Minimum.Y .. ", " .. slot.SetPosition[1].X .. " " .. slot.SetPosition[1].Y, "0 1, 12 -12")
check("with the version", OBJ[OBJ[w.panel].f.PlayerName_txt].calls.SetText[1]:match("^[^\n]+"), "ItR2 VisualCues " .. VER)
-- A mimic behind you
local voice, gun = audio("AttachedSound"), audio("FireAudio")
local render = obj("BPC_AIActionRender_C", { AttachedSound = voice.obj, ActionRenderInfo = { ActionTag = { TagName = fname("None") }, RandSoundsArrayIndex = 0 } })
local firearm = obj("RadiusAIFirearmComponent", { AudioComponent = gun.obj, CurrentAmmoInClip = 30 })
local mimic = enemy("BP_RadiusNPCCharacterMimicAssault_C", -10, 0, { BPC_AIActionRender = render, RadiusAIFirearm = firearm })
w.enemies = { mimic.obj }
run({ w }, 5)
check("a silent, standing enemy gives nothing", #w.comps + w.has("cue noise"), 0)
run({ w }, 2, function() mimic.x = mimic.x + 1.5 / 90 end)
check("a walking one gives an arc", #w.arcs(), 1)
near("at the bottom of the ring", math.abs(w.arcs()[1]), 180, 1)
check("the log has distance and direction", w.has("cue noise: footsteps from mimic .*, %d+%.%d m, behind"), 1)
check("and says the HUD was drawn", w.has("HUD drawn: 1 shape"), 1)
check("the HUD is on the camera", w.hud().parent, me.cam)
check("and touches nothing", w.hud().collision, 0)
check("drawn over everything", w.has("drawn over everything"), 1)
run({ w }, 3)
check("it stops, the arc goes", #w.arcs(), 0)
check("and the HUD is hidden", w.hud().visible, false)
local idle = w.hud().redraws
run({ w }, 2)
check("a hidden HUD is not redrawn", w.hud().redraws, idle)
run({ w }, 3) -- past the quiet time
me.yaw = 180
run({ w }, 2, function() mimic.x = mimic.x + 1 / 90 end)
check("walking in view gives nothing", #w.arcs(), 0)
me.yaw, mimic.x = 0, -10
run({ w }, 1)
voice.on = true
run({ w }, 0.5)
check("its voice gives an arc", #w.arcs(), 1)
voice.on = false
run({ w }, 4)
mimic.x = -50
run({ w }, 1)
voice.on = true
run({ w }, 1)
check("a voice 50 m away does not", #w.arcs(), 0)
voice.on = false
w.hook(w.MIMIC .. "OnStartFire", mimic.obj)
run({ w }, 0.5)
check("gunfire 50 m away does", #w.arcs(), 1)
check("named in the log", w.has("cue shots: mimic %("), 1)
w.hook(w.MIMIC .. "OnStopFire", mimic.obj)
run({ w }, 4)
check("cease fire ends it", #w.arcs(), 0)
gun.on = true
run({ w }, 40)
check("a gun component that never stops is found out", w.has("its gun's sound component never stops"), 1)
run({ w }, 1)
check("and gives nothing more", #w.arcs(), 0)
OBJ[firearm].f.CurrentAmmoInClip = 25
run({ w }, 0.5)
check("but the clip counting down does", #w.arcs(), 1)
run({ w }, 4)
-- A sound a blueprint plays beside the mimic
mimic.x = -10
run({ w }, 1)
local boom = obj("MetaSoundSource", { name = "MS_Mimic_Death" })
w.hook("/Script/Engine.GameplayStatics:PlaySoundAtLocation", obj("CDO"), mimic.obj, boom, V(-10, 0.5, 1))
run({ w }, 0.3)
check("a sound played at the enemy counts as its noise", #w.arcs(), 1)
OBJ[mimic.obj].live, w.enemies = false, {}
run({ w }, 1.2)
check("a dead enemy's arc goes at once", #w.arcs(), 0)
no_errors(w, "no errors around a destroyed enemy")
-- Anomaly, mission item, tide
local hum = audio("Audio"); hum.on = true
local anomaly = enemy("BP_Anomaly_Statica_C", 0, 8); anomaly.comps = { hum.obj }
w.anomalies = { anomaly.obj }
run({ w }, 40) -- a new anomaly is found within half a minute
run({ w }, 4)
check("an anomaly humming beside you gives an arc", w.has("cue anomaly: BP_Anomaly_Statica_C, 8%.%d m, right"), 1)
run({ w }, 20)
check("once", w.has("cue anomaly: BP"), 1)
w.anomalies = {}
local beep = audio("MS_Mission_Item_Idle"); beep.on = true
local item = enemy("BP_MissionItem3_C", 0, -6); item.comps = { beep.obj }
OBJ[item.obj].f.GetAttachParentActor = function() return nil end
w.items = { item.obj }
run({ w }, 4)
check("a beeping mission item gives an arc", w.has("cue item: BP_MissionItem3_C, .*left"), 1)
w.items = {}
local tablet = enemy("BP_Tablet_C", 0.3, 0, { TideAlarm = false, TideBeeperOn = true })
w.tablets = { tablet.obj }
run({ w }, 3)
check("no alarm, no line", w.has("cue tide"), 0)
OBJ[tablet.obj].f.TideAlarm = true
run({ w }, 3)
run({ w }, 6)
check("the tablet's alarm gives one line", select(2, w.files[ROOT .. "/status.md"]:gsub("cue tide: TIDE ALARM", "")), 1)
run({ w }, 8)
-- The mask: the time used counts up here; another player's mask lies 5 m away
local bracelet = OBJ[OBJ[w.pawns[1]].f.BPC_PlayerBracelet].f
local mk = enemy("BP_ADH_1_C", 0.1, 0, { bOnTheHead = true, CurrentDischargeTime = 10, WorkingTime = 60, ChargePercent = 0.8 })
local far_mk = enemy("BP_ADH_1_C", 5, 0, { bOnTheHead = true, CurrentDischargeTime = 0, WorkingTime = 60, ChargePercent = 1 })
w.masks = { far_mk.obj, mk.obj }
run({ w }, 3); check("mask: outside no line", w.has("cue mask"), 0)
bracelet.InsideDistortion = true
for _ = 1, 35 do OBJ[mk.obj].f.CurrentDischargeTime = OBJ[mk.obj].f.CurrentDischargeTime + 1; run({ w }, 1) end
local function told(t) return select(2, w.files[ROOT .. "/status.md"]:gsub(t, "")) end
run({ w }, 5)
check("mask: the time going in", told("cue mask: MASK 0:4%d"), 1)
check("mask: red from the game's own threshold", told("cue mask: MASK 0:20") + told("cue mask: MASK 0:19"), 1)
w.masks = { far_mk.obj }; run({ w }, 7)
check("mask: taken off", told("cue mask: NO MASK"), 1)
check("mask: no errors", w.has("failed"), 0)
bracelet.InsideDistortion = false; w.masks = {}; run({ w }, 7)
OBJ[w.pawns[1]].f.TriggerAlphaLeft = 1; run({ w }, 20)
check("trigger watch: says so once", w.has("Trigger left: pulled for 15 s says the game %(1.00%); the controller's click says not pulled"), 1)
OBJ[w.pawns[1]].f.TriggerAlphaLeft = 0; run({ w }, 2)
check("trigger watch: and when let go", w.has("Trigger left: let go again"), 1)
-- Keys and the gesture, alone
w.keys["1"](); run({ w }, 1)
near("Ctrl+Shift+1: an arc on the right", w.arcs()[1], 90, 1)
run({ w }, 5)
w.keys["3"](); run({ w }, 1)
near("Ctrl+Shift+3: a call behind you", math.abs(w.arcs()[1] or 0), 180, 1)
run({ w }, 9)
local function click(world, key)
    for _ = 1, 2 do world.down[key] = true; run({ world }, 0.06); world.down[key] = nil; run({ world }, 0.1) end
end
click(w, "OculusTouch_Left_Thumbstick_Click")
check("a double click with nobody there says so", w.has("not sent, nobody else here has VisualCues"), 1)
check("and sends nothing", w.sent, 0)
check("the controller is recognised", w.has("stick clicks come from OculusTouch_Left"), 1)
w.files[ROOT .. "/settings.txt"] = "enabled = off\n"
run({ w }, 3)
w.keys["1"](); run({ w }, 1)
check("enabled = off, picked up live: nothing is drawn", #w.arcs(), 0)
w.files[ROOT .. "/settings.txt"] = "hud_size = 2\noverlay = off\n"
run({ w }, 3)
check("overlay = off takes the panel away", w.panel, nil)
w.keys["1"](); run({ w }, 1)
check("a new size rebuilds the HUD", #w.comps, 2)
check("status.md is written", w.files[ROOT .. "/status.md"] ~= nil and w.files[ROOT .. "/status.md"]:find("Signals seen", 1, true) ~= nil, true)
-- A level change: everything the mod held is gone
-- The old objects' memory has gone to others, so they still pass for valid (this crashed the
-- game once): the mod must not touch any of them again.
local old = { me.obj, me.cam, w.pcs[1], w.hud().obj, mimic.obj, w.panel }
for _, p in ipairs(old) do OBJ[p].f, OBJ[p].class, OBJ[p].reused = {}, "SomethingElse", 0 end
w.enemies = {}
w.pawns, w.pcs, w.tablets = {}, {}, {}
local searches = w.finds
run({ w }, 5)
check("while a level loads: one search of all objects a second", w.finds - searches <= 5, true)
me = w.pawn(256, "Deaf Fox", 0, 0)
w.pawns, w.pcs = { me.obj }, { w.pc(me, true) }
run({ w }, 2)
w.keys["1"](); run({ w }, 1)
check("after a level change the HUD is on the new camera", w.hud().parent, me.cam)
local touched = 0
for _, p in ipairs(old) do touched = touched + OBJ[p].reused; OBJ[p].reused = nil end
check("nothing of the old level was touched", touched, 0)
no_errors(w, "no errors over the whole single-player run")

-- Things the game may refuse
local function broken(opts)
    wipe_widgets()
    local x = new_world("broken", true, opts)
    local p = x.pawn(1, "X", 0, 0)
    x.pawns, x.pcs = { p.obj }, { x.pc(p, true) }
    x.start(); run({ x }, 2)
    for _ = 1, 12 do x.keys["1"](); run({ x }, 1) end
    return x
end
local x = broken({ no_material = true })
check("no depth-free material: still drawn, and said", x.has("near things can cover it") > 0 and #x.arcs(), 1)
x = broken({ no_construct = true })
check("no arcs possible: falls back to text", x.has("HUD built: text only"), 1)
check("with the direction", OBJ[OBJ[x.hud().widget].f.PlayerName_txt].calls.SetText[1], "right TEST >")
x = broken({ no_component = true })
check("no panel possible: says so and gives up", x.has("FAILED: nothing can be drawn in the headset"), 1)
check("no quick find: the slow way, rarely", (function() local y = broken({ no_quick_find = true }); return y.has("the slow way") == 1 and y.finds < 60 end)(), true)

check("no harness outside the dev copy", w.has("harness"), 0)

-- Sound rules, off by default
wipe_widgets()
x = new_world("rules", true, { files = { [ROOT .. "/settings.txt"] = "sound_rules = on\nsound_rule_words = door=DOOR\n" } })
me = x.pawn(1, "X", 0, 0)
x.pawns, x.pcs = { me.obj }, { x.pc(me, true) }
x.start(); run({ x }, 6)
x.hook("/Script/Engine.GameplayStatics:PlaySoundAtLocation", obj("CDO"), me.obj, obj("SoundWave", { name = "MS_Door_Open" }), V(0, 10, 1))
run({ x }, 0.5)
check("a sound rule raises its label", x.has("cue sound rule: MS_Door_Open, 10%.%d m, right"), 1)

-- The dev harness, in the dev copy with its control file
local function dev(control)
    wipe_widgets()
    local y = new_world("dev", true, { dev = true, files = control and { ["C:/dev/itr2-mod/control/visualcues.txt"] = control } or {} })
    local p = y.pawn(1, "X", 0, 0)
    y.pawns, y.pcs = { p.obj }, { y.pc(p, true) }
    y.start()
    return y
end
x = dev(nil)
check("no control file: no harness", x.has("harness"), 0)
x = dev("script = 1\nreport = 5\nspawn = nosuch\nsettle = 2\n")
run({ x }, 35)
check("harness: test arc, fake call and call are run", x.has("harness: step test arc") + x.has("harness: step fake call") + x.has("harness: step send a call"), 3)
check("harness: the cost is logged", x.has("harness: cost .*frame %d") >= 5, true)
check("harness: the HUD was drawn", x.has("HUD drawn"), 1)
check("harness: no error of its own", x.has("harness: error"), 0)
-- (the pictures and the spawn need the real engine: the stand-in has neither)

-- Another player shoots
wipe_widgets()
x = new_world("shots", true)
me = x.pawn(1, "X", 0, 0)
local ann = x.pawn(2, "Ann", -20, 0)
x.pawns, x.pcs = { me.obj, ann.obj }, { x.pc(me, true) }
x.start(); run({ x }, 8)
local function gun_at(px, py) return obj("RadiusFirearmComponent", { K2_GetComponentLocation = function() return { X = px * 100, Y = py * 100, Z = 140 } end }) end
local SHOT = "/Script/IntoTheRadius2.RadiusFirearmComponent:MulticastShootProjectile"
x.hook(SHOT, gun_at(0.5, 0)); run({ x }, 0.5)
check("shots: your own gives nothing", #x.arcs(), 0)
x.hook(SHOT, gun_at(-10, 8)); run({ x }, 0.5)
check("shots: a gun nobody holds gives nothing", #x.arcs(), 0)
for _ = 1, 6 do x.hook(SHOT, gun_at(-19.6, 0.2)); run({ x }, 0.3) end
near("shots: a friend behind you, an arc there", math.abs(x.arcs()[1] or 0), 180, 2)
check("shots: one cue for the burst, with the name", x.has("cue shots: Ann, "), 1)
run({ x }, 3); check("shots: gone soon after", #x.arcs(), 0)
ann.x = 20; run({ x }, 0.5); x.hook(SHOT, gun_at(19.6, 0.2)); run({ x }, 0.5)
check("shots: not for one you are looking at", #x.arcs(), 0)
no_errors(x, "shots: no errors")

-- Route marks, alone
wipe_widgets()
x = new_world("route", true)
me = x.pawn(1, "X", 0, 0)
x.pawns, x.pcs = { me.obj }, { x.pc(me, true) }
x.start(); run({ x }, 2)
local q = x.pointer(me)
local function pull(seconds) q.pull(1); run({ x }, seconds or 0.1); q.pull(0); run({ x }, 0.3) end
q.pull(1); run({ x }, 1); q.pull(0); run({ x }, 0.5)
x.dot = { x = 20, y = 0, z = 0 }
check("route: a trigger pulled to pick it up marks nothing", x.points(), "")
pull()
check("route: a point where the dot is", x.points(), "20,0")
near("route: turned to you", math.abs(x.comps[#x.comps].rot.Yaw), 180)
near("route: its size", x.comps[#x.comps].scale * 192 / 100, 20.1 * L.mark_angle(20.1), 0.02)
x.dot = { x = 0, y = 30, z = 0 }; pull()
check("route: the second", x.points(), "0,30 20,0")
q.toggles = true
x.dot = { x = 15, y = 15, z = 0 }; pull()
check("route: the trigger also switches the laser: still a point", x.points(), "0,30 15,15 20,0")
check("route: and the laser is on again", OBJ[q.obj].f.bIsOn, true)
x.dot = { x = 20, y = 0, z = 0 }; pull()
check("route: aimed at the first, it goes", x.points(), "0,30 15,15")
check("route: said so", x.has("Route: point 1 taken away"), 1)
x.dot = nil; pull()
check("route: at the sky the game switches it off, and it stays off", OBJ[q.obj].f.bIsOn, false)
x.dot = { x = 5, y = 5, z = 0 }; pull()
check("route: the pull that switches it on marks nothing", x.points() .. tostring(OBJ[q.obj].f.bIsOn), "0,30 15,15true")
pull(1.3)
check("route: holding takes them all away", x.points(), "")
for i = 1, 11 do x.dot = { x = 10 * math.cos(i / 2), y = 10 * math.sin(i / 2), z = 0 }; pull() end
check("route: nine at most", select(2, x.points():gsub(",", "")), 9)
q.held = false; run({ x }, 0.5); x.dot = { x = -3, y = 0, z = 0 }; pull()
check("route: put away, the trigger is the game's alone", select(2, x.points():gsub(",", "")), 9)
local gone = {}
for _, c in ipairs(x.comps) do gone[#gone + 1] = c.obj end
gone[#gone + 1] = q.obj; gone[#gone + 1] = me.obj; gone[#gone + 1] = me.cam; gone[#gone + 1] = x.pcs[1]
for _, o in ipairs(gone) do OBJ[o].reused = 0 end
me = x.pawn(1, "X", 0, 0)
x.pawns, x.pcs = { me.obj }, { x.pc(me, true) }
run({ x }, 3)
touched = 0
for _, o in ipairs(gone) do touched = touched + OBJ[o].reused; OBJ[o].reused = nil; OBJ[o].live = false end
check("route: gone with the level", x.points(), "")
check("route: and nothing of it touched", touched, 0)
q = x.pointer(me); run({ x }, 0.5)
x.dot = { x = 8, y = 0, z = 0 }; pull()
check("route: the next level starts at 1", x.points(), "8,0")
run({ x }, 40); check("route: still there after 40 s", x.points(), "8,0")
run({ x }, 25); check("route: faded away after a minute", x.points(), "")
check("route: said so once", x.has("Route: your points faded"), 1)
pull(); check("route: and starts at 1 again", x.points(), "8,0")
no_errors(x, "route: no errors")

-- Three PCs: a host and two clients with the mod, and a guest without it
local function net_game(host_has_mod)
    wipe_widgets()
    local wire = {}
    local players = { { 256, "Host", 0, 0 }, { 257, "Ann|e\n", -20, 0 }, { 258, "Bob", 0, 15 }, { 259, "Guest", 5, 5 } }
    local all = {}
    for i = 1, 4 do
        local y = new_world(players[i][2], i == 1)
        y.me, y.index = nil, i
        for j, p in ipairs(players) do
            local pw = y.pawn(p[1], p[2], p[3], p[4])
            y.pawns[j] = pw.obj
            if j == i then y.me = pw end
            y["p" .. j] = pw
            -- The host has everybody's controller, a client only its own.
            if i == 1 or j == i then y["pc" .. j] = y.pc(pw, j == i); y.pcs[#y.pcs + 1] = y["pc" .. j] end
        end
        all[i] = y
    end
    for i, y in ipairs(all) do
        y.net = function(kind, pc, text) wire[#wire + 1] = { from = i, kind = kind, pc = pc, text = text } end
    end
    local mods = host_has_mod and { all[1], all[2], all[3] } or { all[2], all[3] }
    for _, y in ipairs(mods) do y.start() end
    local function deliver()
        local now = wire; wire = {}
        for _, m in ipairs(now) do
            if m.kind == "sc" then -- client -> host
                all[1].got = (all[1].got or 0) + 1
                local f = all[1].hooks["/Script/Engine.PlayerController:ServerCamera"]
                if f then all[1].hook("/Script/Engine.PlayerController:ServerCamera", all[1]["pc" .. m.from], fname(m.text)) end
            else
                for j = 1, 4 do if all[1]["pc" .. j] == m.pc then
                    all[j].got = (all[j].got or 0) + 1
                    if all[j].hooks["/Script/Engine.PlayerController:ClientMessage"] then all[j].hook("/Script/Engine.PlayerController:ClientMessage", all[j]["pc" .. j], fname(m.text)) end
                end end
            end
        end
    end
    return all, function(seconds) run(mods, seconds, deliver) end
end
local all, go = net_game(true)
local H, A, B, G = all[1], all[2], all[3], all[4]
go(6)
check("net: the host knows both", H.has("has VisualCues " .. VER_P), 2)
check("net: the client knows the host", A.has("The host has VisualCues " .. VER_P .. ": calls work"), 1)
local function double(y) for _ = 1, 2 do y.down.ValveIndex_Left_Thumbstick_Click = true; go(0.06); y.down.ValveIndex_Left_Thumbstick_Click = nil; go(0.1) end end
double(A); go(0.5)
check("net: a client's call reaches the host", H.has("Call received from Ann e, 20%.%d m, behind"), 1)
check("net: and the other client", B.has("Call received from Ann e"), 1)
check("net: the caller hears how many", A.has("Call sent to 2 players"), 1)
check("net: the caller does not call himself", A.has("Call received"), 0)
check("net: the hand buzzed", A.buzz ~= nil, true)
go(10)
double(H); go(0.5)
check("net: the host's call reaches both", A.has("Call received from Host") + B.has("Call received from Host"), 2)
go(10)
for _ = 1, 5 do double(A) end
go(1)
check("net: a storm of clicks is held back", H.has("Call received from Ann e") <= 3, true)
check("net: the guest without the mod got nothing", G.got, nil)
local before = H.has("Call received")
for _, bad in ipairs({ "ItR2Vc1|C|7|1", "ItR2Vc1|C|999", "ItR2Vc1|X", "ItR2Av1|VoltexRex", "ThirdPerson", "ItR2Vc1|C|" .. string.rep("9", 400) }) do
    H.hook("/Script/Engine.PlayerController:ServerCamera", H.pc2, fname(bad))
end
A.hook("/Script/Engine.PlayerController:ClientMessage", A.pc2, fname("ItR2Av1|T|1:Rex"))
check("net: rubbish and the avatar mod's messages are ignored", H.has("Call received"), before)
local quiet = A.sent
go(120)
check("net: two quiet minutes cost a client two messages at most", A.sent - quiet <= 2, true)
-- Route marks over the net
local qa, qh = A.pointer(A.me), H.pointer(H.me)
go(0.5)
local function shoot(y, q, px, py, s) y.dot = { x = px, y = py, z = 0 }; q.pull(1); go(s or 0.1); q.pull(0); go(0.4) end
shoot(A, qa, 40, 3); shoot(A, qa, 50, 9)
check("route net: the client sees its own", A.points(), "40,3 50,9")
check("route net: so does the host", H.points(), "40,3 50,9")
check("route net: and the other client", B.points(), "40,3 50,9")
check("route net: with the name", B.has("Route: Ann e marked point 2"), 1)
shoot(H, qh, 0, 70)
check("route net: the host's reaches both", A.points() .. "/" .. B.points(), "0,70 40,3 50,9/0,70 40,3 50,9")
shoot(A, qa, 40, 3)
check("route net: one taken away is gone everywhere", H.points() .. "/" .. B.points(), "0,70 50,9/0,70 50,9")
shoot(H, qh, 0, -70, 1.4)
check("route net: holding clears only your own", A.points() .. "/" .. B.points() .. "/" .. H.points(), "50,9/50,9/50,9")
check("route net: the guest without the mod got nothing", G.got, nil)
OBJ[H.pc2].live = false
go(2)
check("route net: who leaves takes his points along", H.points() .. B.points(), "")
check("net: a player who left is forgotten", H.files[ROOT .. "/status.md"]:find("1 other player with VisualCues", 1, true) ~= nil or (go(6) or H.files[ROOT .. "/status.md"]:find("1 other player with VisualCues", 1, true) ~= nil), true)
for _, y in ipairs({ H, A, B }) do no_errors(y, "net: no errors on " .. y.tag:gsub("%c", "")) end
-- The host without the mod
all, go = net_game(false)
H, A = all[1], all[2]
go(25)
double(A); go(1)
check("no mod on the host: the call says why", A.has("not sent, no answer from the host: it needs VisualCues too"), 1)
check("no mod on the host: the panel says so", OBJ[OBJ[A.panel].f.PlayerName_txt].calls.SetText[1]:find("CALLS DO NOT WORK HERE", 1, true) ~= nil, true)
go(95)
check("no mod on the host: few messages in two minutes", A.sent <= 9, true)
local qn = A.pointer(A.me); go(0.5); local sent = A.sent
A.dot = { x = 4, y = 4, z = 0 }; qn.pull(1); go(0.2); qn.pull(0); go(0.3)
check("no mod on the host: you still see your own point", A.points(), "4,4")
check("no mod on the host: it says only you do, and sends nothing", A.has("the host needs VisualCues") + (A.sent - sent), 1)
no_errors(A, "no mod on the host: no errors")

print(string.format("%d checks, %d failures", n, fails))
os.exit(fails == 0 and 0 or 1)
