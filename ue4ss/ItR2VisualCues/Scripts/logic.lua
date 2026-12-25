-- ItR2 VisualCues, the logic: view angles, the call gesture, noise arcs, point cues, text
-- lines, settings and the network protocol. Plain Lua with no game calls, so that
-- tools/visualcues_test.lua can check it offline. Distances are in metres, times in seconds,
-- directions in Unreal's axes (x forward, y right, z up).
local L = {}

---------------------------------------------------------------------------------------------
-- Settings: one table describes every key; settings.txt is written from it.
---------------------------------------------------------------------------------------------
local function B(key, def, why) return { key = key, kind = "bool", def = def, why = why } end
local function N(key, def, min, max, why) return { key = key, kind = "num", def = def, min = min, max = max, why = why } end
local function C(key, def, choices, why) return { key = key, kind = "choice", def = def, choices = choices, why = why } end
local function T(key, def, why) return { key = key, kind = "text", def = def, why = why } end

L.SPEC = {
    "General",
    B("enabled", true, "Everything on or off. Off: nothing is drawn, nothing is sent."),
    B("overlay", true, "The small text panel at the bottom left of the desktop window. Never drawn in the headset."),
    N("view_angle", 60, 20, 150, "Degrees left or right of where you face that count as in view. Nothing is drawn for anything inside it; up and down do not count."),

    "Enemy noise",
    B("noise", true, "A slim arc at the edge of your view toward an enemy you would hear beside or behind you. Orange; red and pulsing when close or closing in."),
    N("noise_max_markers", 2, 1, 3, "Most noise arcs at once. Noises from one direction share one arc; the nearest directions win."),
    N("noise_range_meters", 20, 2, 100, "Enemies farther away get no arc (gunfire has its own range below)."),
    N("noise_urgent_meters", 6, 0, 50, "Closer than this the arc is red and pulses. 0 = never."),
    N("noise_walk_meters", 12, 1, 50, "How far off the footsteps of a walking enemy count as audible. A running one counts up to noise_range_meters."),
    B("noise_footsteps", true, "A moving enemy makes footsteps. One that stands still makes none."),
    B("noise_voices", true, "Enemy voices, attacks and reloads."),
    B("noise_idle", true, "The constant sound a fragment makes while it is near."),
    B("gunfire", true, "A red arc, SHOTS, toward an enemy shooting outside your view."),
    B("friend_gunfire", true, "A green arc with the player's name toward another player shooting outside your view."),
    N("gunfire_range_meters", 80, 5, 300, "Gunfire farther away gets no arc."),
    N("noise_duration_seconds", 2.5, 0.5, 30, "How long an arc stays after the enemy's last sound."),
    N("noise_max_seconds", 6, 0, 120, "An arc fades after this long even if the enemy keeps making noise. 0 = never."),
    N("noise_repeat_seconds", 4, 0, 120, "After that, the same enemy gets no new arc for this long."),
    B("boss", true, "A pink arc with the word BOSS toward the cube boss when it makes a sound outside your view."),
    N("boss_range_meters", 80, 5, 300, "Farther away it gets no arc."),

    "The world",
    B("anomalies", true, "A violet arc toward an anomaly humming or discharging outside your view, once as you come near."),
    N("anomaly_range_meters", 12, 2, 60, "Anomalies farther away get no arc."),
    B("mission_items", true, "A violet arc toward a mission item that beeps or hums outside your view, once as you come near."),
    N("mission_item_range_meters", 12, 2, 60, "Mission items farther away get no arc."),
    B("tide", true, "A small TIDE ALARM line when your tablet's tide alarm starts, and TIDE when the tide itself begins."),
    N("tide_notice_seconds", 6, 1, 30, "How long those lines stay."),
    B("mask", true, "The time left on your anti-distortion mask in a distortion zone: when you go in and every minute, then red and counting once the bracelet beeps for danger. Also NO MASK and MASK EMPTY."),
    B("sound_rules", false, "Arcs for other game sounds whose name contains one of sound_rule_words (doors, explosions)."),
    T("sound_rule_words", "door=DOOR, explosion=BLAST, flare=FLARE", "word=LABEL pairs, separated by commas. log_sounds shows the real names."),
    N("sound_rule_range_meters", 40, 2, 300, "Such sounds farther away get no arc."),

    "The call",
    B("call", true, "Double-click a thumbstick to call the other VisualCues players to you. The host needs the mod too."),
    C("call_thumbstick", "left", { "left", "right", "either" }, "Which stick's click sends the call: left, right or either. The game uses the stick clicks too (see README)."),
    C("call_press", "double", { "double", "single", "hold" }, "double, single, or hold."),
    N("call_double_click_seconds", 0.45, 0.15, 1.5, "Two clicks closer together than this are a double click."),
    N("call_hold_seconds", 0.6, 0.1, 5, "How long to hold the stick in, with call_press = hold."),
    T("call_extra_key", "", "One more key that counts as the left stick's click, by its Unreal name (for example Gamepad_LeftThumbstick). Empty = none."),
    B("call_show_incoming", true, "Show other players' calls. Off for a hearing player who only wants to send them."),
    B("call_sent_flash", true, "A small line when your call went out."),
    B("call_haptics", true, "A short buzz in the hand that clicked."),
    N("call_duration_seconds", 8, 1, 120, "How long the caller's arc stays. A new call restarts it."),
    N("call_cooldown_seconds", 1.5, 0.5, 60, "No second call inside this time."),
    N("call_clear_meters", 0, 0, 100, "Above 0: the caller's arc goes away once you are this close and facing them."),
    N("call_facing_angle", 30, 5, 90, "How squarely you must face the caller for that."),
    B("call_in_view_marker", true, "A faint thin circle on a caller you are looking at: the only thing ever drawn on something in view."),

    "Route marks",
    B("route_marks", true, "Hold a laser pointer in your hand (not on a gun), switch it on, pull the trigger: a numbered point everybody with the mod sees."),
    N("route_max", 9, 1, 9, "How many points each player can set."),
    N("route_range_meters", 300, 10, 2000, "How far off a point can be set."),
    N("route_clear_seconds", 1, 0.4, 5, "Holding the trigger this long takes all your points away."),
    N("route_size", 1, 0.4, 3, "Size of the points."),
    N("route_seconds", 60, 0, 3600, "A player's points fade away together, this long after the last one was set. 0: they stay."),

    "How it looks",
    N("hud_size", 1, 0.3, 3, "Size of arcs and text."),
    N("hud_opacity", 0.5, 0.15, 1, "How solid arcs and text are."),
    N("hud_ring_degrees", 24, 8, 40, "Radius of the ring the arcs sit on, as an angle from straight ahead."),
    N("hud_text_degrees", 28, 0, 40, "How far below straight ahead the text lines sit."),
    N("hud_distance", 1.2, 0.4, 5, "How far in front of your eyes the cues float, in metres."),

    "Keys and logs",
    B("keys", true, "Ctrl+Shift+1 test arc, Ctrl+Shift+2 send a call, Ctrl+Shift+3 fake an incoming call."),
    B("log_sounds", false, "Write the game sounds the mod can see to the session log, for tuning."),
    B("log_verbose", false, "More detail in the session log."),
}

local BY_KEY = {}
for _, e in ipairs(L.SPEC) do if type(e) == "table" then BY_KEY[e.key] = e end end

local function show(e, v)
    if e.kind == "bool" then return v and "on" or "off" end
    if e.kind == "num" then return string.format("%g", v) end
    return tostring(v)
end

function L.default_settings_text()
    local out = {
        "# ItR2 VisualCues settings. Saved changes are picked up within two seconds, also while the game runs.",
        "# Lines are key = value. A line starting with # is a comment. The defaults need no editing.",
    }
    for _, e in ipairs(L.SPEC) do
        if type(e) == "string" then
            out[#out + 1] = ""
            out[#out + 1] = "# ---- " .. e .. " ----"
        else
            local extra = ""
            if e.kind == "bool" then extra = " (on or off)"
            elseif e.kind == "num" then extra = string.format(" (%g to %g)", e.min, e.max) end
            out[#out + 1] = ""
            out[#out + 1] = "# " .. e.why .. extra
            out[#out + 1] = (e.key .. " = " .. show(e, e.def)):gsub("%s+$", "")
        end
    end
    return table.concat(out, "\n") .. "\n"
end

-- Returns the settings table and a list of remarks (unknown keys, values out of range).
function L.parse_settings(text)
    local s, notes = {}, {}
    for k, e in pairs(BY_KEY) do s[k] = e.def end
    for line in (text or ""):gmatch("[^\r\n]+") do
        local k, v = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
        if k and not line:match("^%s*#") then
            local e = BY_KEY[k:lower()]
            if not e then notes[#notes + 1] = "unknown setting " .. k
            elseif e.kind == "bool" then
                local low = v:lower()
                if low == "on" or low == "true" or low == "1" or low == "yes" then s[e.key] = true
                elseif low == "off" or low == "false" or low == "0" or low == "no" then s[e.key] = false
                else notes[#notes + 1] = string.format("%s = %s is not on or off; using %s", e.key, v, show(e, e.def)) end
            elseif e.kind == "num" then
                local n = tonumber((v:gsub(",", ".")))
                if not n or n ~= n then notes[#notes + 1] = string.format("%s = %s is not a number; using %s", e.key, v, show(e, e.def))
                elseif n < e.min or n > e.max then
                    s[e.key] = math.max(e.min, math.min(e.max, n))
                    notes[#notes + 1] = string.format("%s = %s is outside %g to %g; using %s", e.key, v, e.min, e.max, show(e, s[e.key]))
                else s[e.key] = n end
            elseif e.kind == "choice" then
                local low, ok = v:lower(), false
                for _, c in ipairs(e.choices) do if c == low then ok = true end end
                if ok then s[e.key] = low else notes[#notes + 1] = string.format("%s = %s is not one of %s; using %s", e.key, v, table.concat(e.choices, ", "), e.def) end
            else s[e.key] = v end
        end
    end
    return s, notes
end

function L.changed_settings(old, new)
    local out = {}
    for _, e in ipairs(L.SPEC) do
        if type(e) == "table" and old[e.key] ~= new[e.key] then out[#out + 1] = e.key .. " = " .. show(e, new[e.key]) end
    end
    return out
end

-- "door=DOOR, explosion=BLAST" -> { {"door", "DOOR"}, ... }
function L.parse_rules(text)
    local out = {}
    for pair in (text or ""):gmatch("[^,]+") do
        local w, label = pair:match("^%s*([^=]-)%s*=%s*(.-)%s*$")
        if w and w ~= "" and label ~= "" and #out < 20 then out[#out + 1] = { w:lower(), label:sub(1, 12) } end
    end
    return out
end
function L.match_rule(rules, name)
    name = (name or ""):lower()
    for _, r in ipairs(rules) do if name:find(r[1], 1, true) then return r[2] end end
    return nil
end

---------------------------------------------------------------------------------------------
-- What counts as in view, and where the arc for something outside it goes. Only the
-- left-right angle counts. Closer than a metre measured flat, a source is above or below
-- you and has no side to turn to, so it counts as in view.
---------------------------------------------------------------------------------------------
L.OVERHEAD = 1.0
function L.yaw(x, y) return math.deg(math.atan(y, x)) end
function L.delta(a, b)
    local d = math.fmod(b - a, 360)
    if d > 180 then d = d - 360 elseif d <= -180 then d = d + 360 end
    return d
end

-- The flat direction the head faces. Looking straight down (or up), the top of the head
-- points the way you face (or away from it).
function L.flat_forward(f, u, last)
    local x, y = f.x, f.y
    if x * x + y * y < 0.04 and u then
        local s = f.z < 0 and 1 or -1
        x, y = u.x * s, u.y * s
    end
    local len = math.sqrt(x * x + y * y)
    if len < 1e-3 then return last or { x = 1, y = 0 } end
    return { x = x / len, y = y / len }
end

-- head = { x, y, z, flat = {x, y} }. Returns degrees (right positive, 180 behind), the flat
-- distance and the full distance, in metres.
function L.bearing(head, p)
    local dx, dy, dz = p.x - head.x, p.y - head.y, (p.z or head.z) - head.z
    local flat = math.sqrt(dx * dx + dy * dy)
    return L.delta(L.yaw(head.flat.x, head.flat.y), L.yaw(dx, dy)), flat, math.sqrt(flat * flat + dz * dz)
end
function L.in_view(bearing, flat, view_angle) return flat < L.OVERHEAD or math.abs(bearing) <= view_angle end
function L.sees(head, p, view_angle)
    local b, flat = L.bearing(head, p)
    return L.in_view(b, flat, view_angle)
end
-- Eight sectors of 45 degrees: 0 ahead, 2 right, 4 behind, 6 left.
function L.sector(b)
    local v = b / 45
    local s = v >= 0 and math.floor(v + 0.5) or math.ceil(v - 0.5)
    return s % 8
end
local WORDS = { [0] = "ahead", "ahead-right", "right", "behind-right", "behind", "behind-left", "left", "ahead-left" }
function L.sector_word(s) return WORDS[s] or "?" end
function L.where(head, p)
    local b, _, dist = L.bearing(head, p)
    return string.format("%.1f m, %s (%.0f deg)", dist, L.sector_word(L.sector(b)), b)
end

---------------------------------------------------------------------------------------------
-- The call gesture. A click while the other stick is also held in never counts.
---------------------------------------------------------------------------------------------
function L.new_stick() return { left = { prev = -100 }, right = { prev = -100 } } end
local function edge(st, now, down, other, cfg)
    if not down then st.last, st.since, st.fired = false, nil, false; return false end
    local is_edge = not st.last
    st.last = true
    if is_edge then st.since = now end
    if other then st.prev, st.fired = -100, true; return false end
    if st.fired then return false end
    if cfg.call_press == "single" then
        if is_edge then st.fired = true; return true end
    elseif cfg.call_press == "hold" then
        if now - st.since >= cfg.call_hold_seconds then st.fired = true; return true end
    elseif is_edge then
        if now - st.prev <= cfg.call_double_click_seconds then st.prev, st.fired = -100, true; return true end
        st.prev = now
    end
    return false
end
-- Returns "left" or "right" when the call was asked for, else nil.
function L.stick(s, now, l, r, cfg)
    local w, hit = cfg.call_thumbstick, nil
    if w ~= "right" and edge(s.left, now, l, r, cfg) then hit = "left" end
    if w ~= "left" and edge(s.right, now, r, l, cfg) then hit = hit or "right" end
    return hit
end

---------------------------------------------------------------------------------------------
-- What an enemy's signals mean.
---------------------------------------------------------------------------------------------
-- Footsteps from movement: the actor's place is sampled every 0.4 s or so; its speed over
-- that time says whether it walks. Works the same on the host and on a client.
L.WALK, L.RUN, L.TELEPORT = 0.6, 3.0, 15 -- m/s
function L.mover(m, now, p)
    if not m.at then m.at, m.x, m.y, m.speed = now, p.x, p.y, 0; return 0 end
    local dt = now - m.at
    if dt >= 0.35 then
        local v = math.sqrt((p.x - m.x) ^ 2 + (p.y - m.y) ^ 2) / dt
        if v > L.TELEPORT or dt > 3 then v = 0 end -- placed, streamed in, or not watched for a while
        m.at, m.x, m.y, m.speed = now, p.x, p.y, v
    end
    return m.speed
end
-- How far an enemy's steps carry. `loud` is the game's own footstep volume where it has
-- one (mimics: 0.35 creeping, 0.5 slow, 1 walking, 1.5 running, measured 2026-12-17).
-- Below walking pace nothing used to count, and a creeping mimic gave no cue at all
-- though the game plays its quiet steps (the user, 2026-12-17): quiet steps carry
-- QUIET metres at least.
L.CREEP, L.QUIET = 0.1, 5
function L.footstep_range(speed, cfg, loud)
    if speed < L.CREEP then return 0 end
    local walk = math.min(cfg.noise_walk_meters, cfg.noise_range_meters)
    if speed >= L.RUN then return cfg.noise_range_meters end
    if loud then return math.min(cfg.noise_range_meters, math.max(L.QUIET, walk * loud)) end
    if speed >= L.WALK then return walk end
    return math.min(walk, L.QUIET)
end

-- A component that plays short sounds. While one plays it is evidence; one that claims to
-- play for longer than `limit` is a constant player (a MetaSound that never finishes), which
-- says nothing about whether you would hear it.
function L.oneshot(o, now, playing, limit)
    if not playing then o.since = nil; return false end
    o.since = o.since or now
    if now - o.since > limit then
        if not o.constant then o.constant = true; return false, true end
        return false
    end
    return true
end

-- Whose sound is it? The nearest enemy within `radius`, unless a player is nearer to it.
function L.attribute(p, enemies, players, radius)
    local best, bd = nil, radius
    for _, e in pairs(enemies) do
        if e.pos then
            local d = math.sqrt((e.pos.x - p.x) ^ 2 + (e.pos.y - p.y) ^ 2 + (e.pos.z - p.z) ^ 2)
            if d < bd then best, bd = e, d end
        end
    end
    if not best then return nil end
    for _, q in ipairs(players) do
        if math.sqrt((q.x - p.x) ^ 2 + (q.y - p.y) ^ 2 + (q.z - p.z) ^ 2) < bd then return nil end
    end
    return best, bd
end

---------------------------------------------------------------------------------------------
-- Enemy noise: one entry per enemy, one arc per direction.
---------------------------------------------------------------------------------------------
function L.new_noise() return { entries = {}, quiet = {}, shown = {}, reports = 0, arcs = 0 } end

-- An enemy made a sound you could hear. Returns "new" when that starts a cue.
function L.noise_report(n, now, key, kind, pos, head, cfg)
    if not cfg.noise or not head then return nil end
    if n.quiet[key] then
        if now < n.quiet[key] then return nil end
        n.quiet[key] = nil
    end
    n.reports = n.reports + 1
    local b, flat, dist = L.bearing(head, pos)
    local e = n.entries[key]
    if L.in_view(b, flat, cfg.view_angle) then n.entries[key] = nil; return "in view" end
    local fresh = not e
    if fresh then
        e = { key = key, started = now, last_dist = dist, last_at = now }
        n.entries[key] = e
    end
    e.pos, e.dist, e.kind, e.till = pos, dist, kind, now + cfg.noise_duration_seconds
    return fresh and "new" or "more"
end

-- where(key) gives an enemy's place now, or nil once it is gone. Returns the arcs to draw
-- and the log lines for arcs that just appeared.
function L.noise_tick(n, now, head, cfg, where)
    local cues, lines = {}, {}
    for k, t in pairs(n.quiet) do if now >= t then n.quiet[k] = nil end end
    local dirs = {}
    for key, e in pairs(n.entries) do
        local p = cfg.noise and now < e.till and where(key) or nil
        if cfg.noise_max_seconds > 0 and now - e.started >= cfg.noise_max_seconds then
            n.quiet[key] = now + cfg.noise_repeat_seconds
            p = nil
        end
        local b, flat, dist
        if p then
            b, flat, dist = L.bearing(head, p)
            if L.in_view(b, flat, cfg.view_angle) then p = nil end
        end
        if not p then n.entries[key] = nil
        else
            e.pos, e.dist = p, dist
            if now - e.last_at >= 0.5 then
                e.closing = e.last_dist - dist >= 1
                e.last_dist, e.last_at = dist, now
            end
            local s = L.sector(b)
            local d = dirs[s]
            if not d then d = { sector = s, near = e, started = e.started, till = e.till }; dirs[s] = d end
            if dist < d.near.dist then d.near = e end
            d.started, d.till = math.min(d.started, e.started), math.max(d.till, e.till)
            d.closing = d.closing or e.closing
        end
    end
    local order = {}
    for _, d in pairs(dirs) do order[#order + 1] = d end
    table.sort(order, function(a, b) if a.near.dist ~= b.near.dist then return a.near.dist < b.near.dist end return a.sector < b.sector end)
    for i = 1, math.min(#order, cfg.noise_max_markers) do
        local d = order[i]
        local close = cfg.noise_urgent_meters > 0 and d.near.dist <= cfg.noise_urgent_meters
        if now >= (n.shown[d.sector] or -1) then
            n.arcs = n.arcs + 1
            lines[#lines + 1] = string.format("noise arc %s: %s, %.1f m%s%s", L.sector_word(d.sector), d.near.kind, d.near.dist,
                close and ", close" or "", d.closing and ", closing in" or "")
        end
        n.shown[d.sector] = d.till
        cues[#cues + 1] = { key = "noise" .. d.sector, pos = d.near.pos, color = close and "urgent" or "noise",
            started = d.started, till = d.till, priority = close and 55 or 50, urgent = close or d.closing or false }
    end
    return cues, lines
end

---------------------------------------------------------------------------------------------
-- Cues at one place (calls, anomalies, mission items, the boss, sound rules).
---------------------------------------------------------------------------------------------
function L.new_points() return { list = {}, again = {} } end
-- Raises or refreshes a cue. With `gap`, the same key raises nothing for that long after
-- the cue began, however often it is reported.
function L.point_raise(ps, now, key, cue, seconds, gap)
    if gap then
        if now < (ps.again[key] or -1) then return false end
        ps.again[key] = now + gap
    end
    cue.key, cue.started, cue.till = key, now, now + seconds
    ps.list[key] = cue
    return true
end
-- For something that goes on (a burst): the cue there already lasts longer and moves along,
-- without starting over. Returns "new" when there was none.
function L.point_keep(ps, now, key, cue, seconds)
    local c = ps.list[key]
    if c and now < c.till then c.pos, c.till = cue.pos, now + seconds; return "more" end
    L.point_raise(ps, now, key, cue, seconds)
    return "new"
end
-- Who fired: the player nearest to the gun, within arm's reach. players: { pos, ... }
function L.shooter(p, players)
    local best, bd = nil, 1.5
    for _, q in ipairs(players) do
        local d = q.pos and math.sqrt((q.pos.x - p.x) ^ 2 + (q.pos.y - p.y) ^ 2 + (q.pos.z - p.z) ^ 2) or 99
        if d < bd then best, bd = q, d end
    end
    return best
end
function L.point_tick(ps, now)
    local out = {}
    for key, c in pairs(ps.list) do
        if now >= c.till then ps.list[key] = nil else out[#out + 1] = c end
    end
    for key, t in pairs(ps.again) do if now >= t and not ps.list[key] then ps.again[key] = nil end end
    table.sort(out, function(a, b) return a.key < b.key end)
    return out
end

function L.reached(head, pos, cfg)
    if cfg.call_clear_meters <= 0 then return false end
    local b, flat, dist = L.bearing(head, pos)
    return dist <= cfg.call_clear_meters and (flat < 0.1 or math.abs(b) <= cfg.call_facing_angle)
end

-- Cut a UTF-8 string to at most n bytes without splitting a character.
function L.utf8_cut(s, n)
    if #s <= n then return s end
    while n > 0 and (s:byte(n + 1) or 0) >= 0x80 and (s:byte(n + 1) or 0) < 0xC0 do n = n - 1 end
    return s:sub(1, n)
end
-- The caller's name as one word on the arc.
function L.short_name(name)
    local w = (name or ""):match("^%s*(%S+)")
    if not w then return "CALL" end
    return L.utf8_cut(w, 12)
end

---------------------------------------------------------------------------------------------
-- The tide, from your tablet's alarm and the game's tide sound.
---------------------------------------------------------------------------------------------
-- Returns the line to show when something begins. The first look only sets the state, unless
-- the alarm is already going (you loaded in during it).
function L.tide(t, alarm, wave)
    local out = nil
    if wave and not t.wave then out = "TIDE" elseif alarm and not t.alarm then out = "TIDE ALARM" end
    t.alarm, t.wave = alarm or false, wave or false
    return out
end

---------------------------------------------------------------------------------------------
-- The mask in a distortion zone, for the beeping of the bracelet: m.inside, m.worn, m.left
-- (seconds, nil while not known), m.danger (seconds, from where the game beeps for danger).
-- Called twice a second; returns the text to show, its colour, for how long, and whether it is
-- news for the log.
---------------------------------------------------------------------------------------------
function L.mask(t, m)
    if not m.inside then t.state, t.minute = nil, nil; return nil end
    if not m.worn then
        local new = t.state ~= "none"
        t.state = "none"
        if new then return "NO MASK", "urgent", 5, true end
        return nil
    end
    if not m.left then return nil end
    if m.left <= 0 then
        local new = t.state ~= "empty"
        t.state = "empty"
        return "MASK EMPTY", "urgent", 1.5, new
    end
    local s = math.ceil(m.left)
    local text = string.format("MASK %d:%02d", s // 60, s % 60)
    if m.left <= m.danger then
        local new = t.state ~= "danger"
        t.state = "danger"
        return text, "urgent", 1.5, new
    end
    local minute = math.ceil(m.left / 60) -- 2:00 to 1:01 is one minute
    local show = t.state ~= "on" or minute < t.minute
    t.state, t.minute = "on", minute
    if show then return text, "text", 5, true end
    return nil
end

---------------------------------------------------------------------------------------------
-- Text lines low in the view: two at most, newest at the bottom.
---------------------------------------------------------------------------------------------
-- With a key, a line of the same key gets the new text (a countdown).
function L.flash(lines, now, text, color, seconds, key)
    for _, l in ipairs(lines) do
        if key and l.key == key then l.text, l.color, l.till = text, color, math.max(l.till, now + seconds); return end
        if l.text == text and now < l.till then l.color, l.till = color, math.max(l.till, now + seconds); return end
    end
    lines[#lines + 1] = { text = text, color = color, till = now + seconds, key = key }
    while #lines > 2 do table.remove(lines, 1) end
end
function L.flash_tick(lines, now)
    for i = #lines, 1, -1 do if now >= lines[i].till then table.remove(lines, i) end end
    return lines
end

---------------------------------------------------------------------------------------------
-- Layout: what the HUD draws this frame, as angles.
---------------------------------------------------------------------------------------------
L.COLORS = {
    call = { 0.30, 0.90, 1.00 }, noise = { 1.00, 0.50, 0.15 }, urgent = { 1.00, 0.22, 0.18 },
    friend = { 0.35, 1.00, 0.50 }, boss = { 1.00, 0.30, 0.80 }, world = { 0.75, 0.55, 1.00 }, text = { 1.00, 1.00, 1.00 },
    -- route marks: one colour a player, the same on every PC
    mark1 = { 0.25, 1.00, 0.45 }, mark2 = { 1.00, 0.85, 0.15 }, mark3 = { 0.35, 0.75, 1.00 }, mark4 = { 1.00, 0.45, 0.85 },
}
function L.alpha(now, started, till, opacity, urgent, on_target)
    local age, left, a = now - started, till - now, opacity
    if age < 0.6 then a = opacity * (0.7 + 0.6 * math.abs(math.sin(age * 10)))
    elseif urgent then a = opacity * (0.85 + 0.5 * math.abs(math.sin(age * 6))) end
    if on_target then a = a * 0.6 end
    if left < 0.6 then a = a * math.max(0, left / 0.6) end
    return math.max(0, math.min(1, a))
end
L.MAX_ARCS = 6
-- Returns a list of { shape = "arc", angle = degrees clockwise from the top, label } and
-- { shape = "circle", x, y = tangents right and up }, the most important first.
function L.layout(now, cues, head, cfg)
    local order, out = {}, {}
    for _, c in ipairs(cues) do order[#order + 1] = c end
    table.sort(order, function(a, b) if a.priority ~= b.priority then return a.priority > b.priority end return a.key < b.key end)
    local ring = math.tan(math.rad(cfg.hud_ring_degrees))
    local circle = false
    for _, c in ipairs(order) do
        if now < c.till then
            local b, flat = L.bearing(head, c.pos)
            if not L.in_view(b, flat, cfg.view_angle) then
                if #out < L.MAX_ARCS then
                    out[#out + 1] = { shape = "arc", key = c.key, angle = b, label = c.label or "", color = c.color,
                        alpha = L.alpha(now, c.started, c.till, cfg.hud_opacity, c.urgent) }
                end
            elseif c.show_in_view and not circle and head.f then
                local d = { x = c.pos.x - head.x, y = c.pos.y - head.y, z = c.pos.z - head.z }
                local fwd = d.x * head.f.x + d.y * head.f.y + d.z * head.f.z
                if fwd > 0.05 then
                    local rx, uy = (d.x * head.r.x + d.y * head.r.y + d.z * head.r.z) / fwd, (d.x * head.u.x + d.y * head.u.y + d.z * head.u.z) / fwd
                    if math.sqrt(rx * rx + uy * uy) <= ring then
                        circle = true
                        out[#out + 1] = { shape = "circle", key = c.key, x = rx, y = uy, color = c.color,
                            alpha = L.alpha(now, c.started, c.till, cfg.hud_opacity, false, true) }
                    end
                end
            end
        end
    end
    return out
end

---------------------------------------------------------------------------------------------
-- Route marks: { [player id] = { name, list = { pos, ... } } }; a mark's number is its place
-- in the list, so taking one away counts the later ones down.
---------------------------------------------------------------------------------------------
L.MAX_MARKS = 9
function L.new_marks() return {} end
function L.mark_color(id) return (math.tointeger(id) or 0) % 4 + 1 end
-- k: the number it gets (nil: the next). Returns the number, or nil when it does not fit.
function L.mark_add(store, id, k, pos, name)
    local p = store[id] or { list = {} }
    k = k or #p.list + 1
    if k < 1 or k > L.MAX_MARKS or k > #p.list + 1 then return nil end
    p.name, p.list[k], store[id] = name or p.name, { x = pos.x, y = pos.y, z = pos.z }, p
    return k
end
function L.mark_erase(store, id, k)
    local p = store[id]
    if not p or not p.list[k] then return false end
    table.remove(p.list, k)
    if #p.list == 0 then store[id] = nil end
    return true
end
function L.marks_list(store)
    local out = {}
    for id, p in pairs(store) do for k, pos in ipairs(p.list) do out[#out + 1] = { id = id, k = k, pos = pos, name = p.name } end end
    table.sort(out, function(a, b) if a.id ~= b.id then return a.id < b.id end return a.k < b.k end)
    while #out > 36 do table.remove(out) end
    return out
end
-- What pulling the trigger does: "erase", k when the beam is on one of your marks (they are
-- seen through walls, so a wall between does not matter), "add", "full", or "none".
function L.mark_press(list, from, dir, hit, max)
    local best, best_off = nil, nil
    for k, p in ipairs(list) do
        local d = { x = p.x - from.x, y = p.y - from.y, z = p.z - from.z }
        local along = d.x * dir.x + d.y * dir.y + d.z * dir.z
        if along > 0.2 then
            local off = math.sqrt(math.max(0, d.x * d.x + d.y * d.y + d.z * d.z - along * along)) / math.max(0.2, 0.03 * along)
            if off <= 1 and (not best or off < best_off) then best, best_off = k, off end
        end
    end
    if best then return "erase", best end
    if not hit then return "none" end
    if #list >= math.min(max, L.MAX_MARKS) then return "full" end
    return "add"
end
-- A trigger: "press" once when pulled, "hold" once when still pulled `hold` seconds later.
-- It must have been let go first: one pulled from the start never counts.
function L.new_trigger() return { down = true, held = true, at = 0 } end
function L.trigger(t, now, value, hold)
    if t.down then
        if value < 0.35 then t.down = false
        elseif not t.held and now - t.at >= hold then t.held = true; return "hold" end
    elseif value > 0.65 and now - t.at >= 0.25 then
        t.down, t.held, t.at = true, false, now
        return "press"
    end
    return nil
end
-- How solid one player's marks are, `age` seconds after the last of them was set: full for the
-- first half of their life, then fading to nothing. In steps, for fewer redraws.
function L.mark_alpha(age, life)
    if life <= 0 then return 1 end
    return math.floor(math.max(0, math.min(1, 2 * (1 - age / life))) * 20 + 0.5) / 20
end
-- How wide a mark is to the eye (width over distance): 3.4 degrees up to 5 m, then smaller with
-- the distance, 1.1 degrees from 25 m on, where a number can still just be read in a headset.
-- (It was 5 degrees at any distance: far too big far away, the user in co-op, 2026-12-19.)
function L.mark_angle(dist) return math.max(0.02, math.min(0.06, 0.06 * (5 / dist) ^ 0.7)) end
-- How to place a mark's picture: turned to the head.
function L.mark_view(head, p, size)
    local x, y, z = head.x - p.x, head.y - p.y, head.z - p.z
    local flat = math.sqrt(x * x + y * y)
    local dist = math.sqrt(flat * flat + z * z)
    return { yaw = math.deg(math.atan(y, x)), pitch = math.deg(math.atan(z, flat)), dist = dist, width = math.max(dist, 0.5) * L.mark_angle(math.max(dist, 0.5)) * size }
end

---------------------------------------------------------------------------------------------
-- The network protocol. Every message is text starting with the prefix.
--   client -> host   H|<version>          I have the mod
--                    C|<n>                I call (n: 0 to 99, counts up)
--   host -> client   W|<version>|<n>      the host has the mod; n other players have it
--                    A|<n>|<count>        your call n went to count players
--                    C|<id>|<n>|<x>|<y>|<z>|<name>   player id calls, from there (cm)
-- Route marks, from 0.2.0 on (an older mod drops them as bad messages):
--   client -> host   M|<k>|<x>|<y>|<z>    my mark k is there (cm)
--                    E|<k>    X           my mark k is gone; all are gone
--   host -> client   M|<id>|<k>|<x>|<y>|<z>|<name>    E|<id>|<k>    X|<id>
---------------------------------------------------------------------------------------------
L.PFX = "ItR2Vc1|"
L.MAX_MESSAGE = 200
function L.clean_name(s)
    s = tostring(s or ""):gsub("[%c|]", " "):gsub("^%s+", ""):gsub("%s+$", "")
    s = L.utf8_cut(s, 40)
    return s ~= "" and s or "Teammate"
end
local function version(s) return s and #s <= 12 and s:match("^%d+%.%d+%.%d+$") or nil end
local function int(s, lo, hi)
    if not s or #s > 12 or not s:match("^%-?%d+$") then return nil end
    local n = tonumber(s)
    return n and n >= lo and n <= hi and math.tointeger(n) or nil
end
function L.msg_hello(v) return L.PFX .. "H|" .. v end
function L.msg_call(n) return L.PFX .. "C|" .. n end
function L.msg_welcome(v, n) return L.PFX .. "W|" .. v .. "|" .. n end
function L.msg_ack(n, count) return L.PFX .. "A|" .. n .. "|" .. count end
function L.msg_relay(id, n, p, name)
    local function cm(v) return string.format("%d", math.floor(v * 100 + 0.5)) end
    return table.concat({ L.PFX .. "C", id, n, cm(p.x), cm(p.y), cm(p.z), L.clean_name(name) }, "|")
end
local function cms(p) return string.format("%d|%d|%d", math.floor(p.x * 100 + 0.5), math.floor(p.y * 100 + 0.5), math.floor(p.z * 100 + 0.5)) end
function L.msg_mark(op, k, pos)
    if op == "add" then return L.PFX .. "M|" .. k .. "|" .. cms(pos) end
    return L.PFX .. (op == "erase" and "E|" .. k or "X")
end
function L.msg_mark_relay(op, id, k, pos, name)
    if op == "add" then return L.PFX .. "M|" .. id .. "|" .. k .. "|" .. cms(pos) .. "|" .. L.clean_name(name) end
    return L.PFX .. (op == "erase" and "E|" .. id .. "|" .. k or "X|" .. id)
end
-- Is version a at least b?
function L.version_at_least(a, b)
    local x, y = {}, {}
    for n in tostring(a or ""):gmatch("%d+") do x[#x + 1] = tonumber(n) end
    for n in b:gmatch("%d+") do y[#y + 1] = tonumber(n) end
    for i = 1, 3 do if (x[i] or 0) ~= y[i] then return (x[i] or 0) > y[i] end end
    return true
end
local function body(text)
    if type(text) ~= "string" or #text > L.MAX_MESSAGE or text:sub(1, #L.PFX) ~= L.PFX then return nil end
    return text:sub(#L.PFX + 1)
end
function L.is_ours(text) return type(text) == "string" and text:sub(1, #L.PFX) == L.PFX end
local FAR = 10000000 -- cm: 100 km, well beyond any level
local function place(x, y, z)
    x, y, z = int(x, -FAR, FAR), int(y, -FAR, FAR), int(z, -FAR, FAR)
    return x and y and z and { x = x / 100, y = y / 100, z = z / 100 } or nil
end
-- What a client may send to the host.
function L.parse_to_host(text)
    local b = body(text)
    if not b then return nil end
    local v = version(b:match("^H|([^|]*)$"))
    if v then return { kind = "hello", version = v } end
    local n = int(b:match("^C|([^|]*)$"), 0, 99)
    if n then return { kind = "call", n = n } end
    local k, x, y, z = b:match("^M|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    local pos = place(x, y, z)
    if int(k, 1, L.MAX_MARKS) and pos then return { kind = "mark", op = "add", k = int(k, 1, L.MAX_MARKS), pos = pos } end
    k = int(b:match("^E|([^|]*)$"), 1, L.MAX_MARKS)
    if k then return { kind = "mark", op = "erase", k = k } end
    if b == "X" then return { kind = "mark", op = "clear" } end
    return nil
end
-- What the host may send to a client.
function L.parse_to_client(text)
    local b = body(text)
    if not b then return nil end
    local v, c = b:match("^W|([^|]*)|([^|]*)$")
    if version(v) and int(c, 0, 64) then return { kind = "welcome", version = v, others = int(c, 0, 64) } end
    local n
    n, c = b:match("^A|([^|]*)|([^|]*)$")
    if int(n, 0, 99) and int(c, 0, 64) then return { kind = "ack", n = int(n, 0, 99), count = int(c, 0, 64) } end
    local id, s, x, y, z, name = b:match("^C|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    id, s, x, y, z = int(id, 0, 2147483647), int(s, 0, 99), int(x, -FAR, FAR), int(y, -FAR, FAR), int(z, -FAR, FAR)
    if id and s and x and y and z then
        return { kind = "call", id = id, n = s, pos = { x = x / 100, y = y / 100, z = z / 100 }, name = L.clean_name(name) }
    end
    local k
    id, k, x, y, z, name = b:match("^M|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    id, k = int(id, 0, 2147483647), int(k, 1, L.MAX_MARKS)
    local pos = place(x, y, z)
    if id and k and pos then return { kind = "mark", op = "add", id = id, k = k, pos = pos, name = L.clean_name(name) } end
    id, k = b:match("^E|([^|]*)|([^|]*)$")
    id, k = int(id, 0, 2147483647), int(k, 1, L.MAX_MARKS)
    if id and k then return { kind = "mark", op = "erase", id = id, k = k } end
    id = int(b:match("^X|([^|]*)$"), 0, 2147483647)
    if id then return { kind = "mark", op = "clear", id = id } end
    return nil
end

-- A token bucket: `rate` a second, `burst` at once.
function L.allow(b, now, rate, burst)
    b.n = math.min(burst, (b.n or burst) + (now - (b.at or now)) * rate)
    b.at = now
    if b.n < 1 then return false end
    b.n = b.n - 1
    return true
end

return L
