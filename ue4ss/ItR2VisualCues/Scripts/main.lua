-- ItR2 VisualCues: shows a Deaf or hard-of-hearing player what a hearing player would hear
-- in Into the Radius 2, quietly, at the edge of the view, and lets players call each other.
-- A port of the After the Fall mod of the same name; README.md has the rules and settings.
--
-- The parts: logic.lua (angles, arcs, gesture, protocol, settings; no game calls, tested
-- offline), sounds.lua (what the game is playing), hud.lua (the panel in front of the eyes),
-- net.lua (calls), marks.lua (route marks), this file (the game's objects, keys, desktop panel, files, the loops).
--
-- All work runs on the game thread. LoopAsync runs its callback on UE4SS's own thread, and
-- two threads in one Lua state crashed the game (avatar mod, 2026-12-13): never use it here.
-- The game's input is only read, never blocked or changed.

local VERSION = "0.2.3"
local NAME = "ItR2 VisualCues"
local TAG = "[ItR2VisualCues] "
local MODDIR = (debug.getinfo(1, "S").source:match("^@(.*[\\/])") or ""):gsub("[Ss]cripts[\\/]$", "")
-- The dev harness only ever loads in the dev game copy, never from a real install.
local HARNESS_FILE = [[C:\dev\itr2-mod\control\visualcues.txt]]
local HARNESS = MODDIR:lower():find("itr2-mod", 1, true) ~= nil and io.open(HARNESS_FILE, "r") or nil
if HARNESS then HARNESS:close() end

local M = { VERSION = VERSION, NAME = NAME, MODDIR = MODDIR, HARNESS_FILE = HARNESS_FILE, clock = os.clock }
local function part(name)
    local chunk, err = loadfile(MODDIR .. "Scripts/" .. name .. ".lua")
    if not chunk then error(TAG .. "cannot load " .. name .. ".lua: " .. tostring(err), 0) end
    return chunk(M)
end
local L = part("logic")
M.L = L

---------------------------------------------------------------------------------------------
-- Logging: the UE4SS log and session-<time>.md.
---------------------------------------------------------------------------------------------
local S = L.parse_settings("")
M.S = function() return S end
local session, session_name = nil, "session-" .. os.date("%Y%m%d-%H%M%S") .. ".md"
local function write_line(msg) if session then session:write("- ", os.date("%H:%M:%S"), " ", msg, "\n"); session:flush() end end
-- A % in the message (a sound or player name) must not break anything.
local function fmt(f, ...) if select("#", ...) == 0 then return f end local ok, s = pcall(string.format, f, ...) return ok and s or f end
local function log(f, ...) local msg = fmt(f, ...); print(TAG .. msg .. "\n"); write_line(msg) end
local function vlog(f, ...) if S.log_verbose then log(f, ...) end end
local EVENTS = {}
local function event(f, ...)
    local msg = fmt(f, ...)
    table.insert(EVENTS, 1, os.date("%H:%M:%S ") .. msg)
    while #EVENTS > 12 do table.remove(EVENTS) end
    log("%s", msg)
end
local function read_file(path) local f = io.open(path, "r"); if not f then return nil end local s = f:read("a"); f:close(); return s end
do -- keep the last five session logs (sessions.txt lists them, as in the avatar mod)
    local list = {}
    for l in (read_file(MODDIR .. "sessions.txt") or ""):gmatch("[^\r\n]+") do if l:match("^session%-[%d%-]+%.md$") then list[#list + 1] = l end end
    list[#list + 1] = session_name
    while #list > 5 do os.remove(MODDIR .. table.remove(list, 1)) end
    local f = io.open(MODDIR .. "sessions.txt", "w")
    if f then f:write(table.concat(list, "\n"), "\n"); f:close() end
    session = io.open(MODDIR .. session_name, "w")
    if session then session:write("# ", NAME, " ", VERSION, " session ", os.date("%Y-%m-%d %H:%M:%S"), "\n\n") end
end
log("%s %s loaded from %s%s", NAME, VERSION, MODDIR, HARNESS and " (dev harness on)" or "")

local function safe(fn, ...)
    local ok, r = pcall(fn, ...)
    if ok then return r end
    return nil
end
local function valid(o)
    if o == nil or type(o) ~= "userdata" then return false end
    local ok, r = pcall(function() return o:IsValid() end)
    return ok and r == true
end
local function addr(o) return o:GetAddress() end
M.log, M.vlog, M.event, M.safe, M.valid, M.addr = log, vlog, event, safe, valid, addr

---------------------------------------------------------------------------------------------
-- settings.txt
---------------------------------------------------------------------------------------------
local SETTINGS_PATH = MODDIR .. "settings.txt"
local settings_text, rules = nil, {}
local function load_settings()
    local text = read_file(SETTINGS_PATH)
    if text == settings_text and text then return end
    if not text then
        text = L.default_settings_text()
        local f = io.open(SETTINGS_PATH, "w")
        if f then f:write(text); f:close() end
        log("settings.txt was missing; wrote the defaults")
    end
    local first, old, notes = settings_text == nil, S, nil
    settings_text = text
    S, notes = L.parse_settings(text)
    rules = L.parse_rules(S.sound_rule_words)
    for _, n in ipairs(notes) do log("settings.txt: %s", n) end
    local changed = L.changed_settings(old, S)
    if first then log("settings: %s", #changed > 0 and table.concat(changed, ", ") or "all defaults")
    elseif #changed > 0 then event("settings.txt: %s", table.concat(changed, ", ")) end
end
load_settings()
M.wants_sounds = function() return S.enabled and (S.noise or S.boss or S.anomalies or S.sound_rules or S.log_sounds or S.friend_gunfire) end

---------------------------------------------------------------------------------------------
-- Finding things in the game
---------------------------------------------------------------------------------------------
function M.get_asset(path)
    local o = safe(function() return StaticFindObject(path) end)
    if valid(o) then return o end
    local pkg, name = path:match("^(.-)%.([^./]+)$")
    local helpers = StaticFindObject("/Script/AssetRegistry.Default__AssetRegistryHelpers")
    return safe(function() return helpers:GetAsset({ PackageName = FName(pkg, EFindName.FNAME_Add), AssetName = FName(name, EFindName.FNAME_Add) }) end)
end
-- UE4SS hands an array back as a table (of objects, or of wrappers with get()) or as a TArray.
local function to_list(arr)
    local out = {}
    local function add(e)
        if valid(e) then out[#out + 1] = e
        elseif type(e) == "userdata" or type(e) == "table" then
            local o = safe(function() return e:get() end)
            if valid(o) then out[#out + 1] = o end
        end
    end
    if type(arr) == "table" then for _, e in ipairs(arr) do add(e) end
    elseif arr ~= nil then safe(function() arr:ForEach(function(_, e) add(e) end) end) end
    return out
end
M.to_list = to_list
function M.components(actor, class)
    local cls = StaticFindObject(class)
    return valid(cls) and to_list(safe(function() return actor:K2_GetComponentsByClass(cls) end)) or {}
end

-- Your player controller. It dies with every level, and its memory is soon something else's,
-- which IsValid() cannot tell: keeping it crashed the game while a level loaded (second test
-- run). The engine's LocalPlayer lives as long as the game and always names the current one,
-- so that is what is kept. When it names another, everything remembered of the old level is
-- dropped without being touched.
local pc_cache, pc_key, lp, lp_asked = nil, nil, nil, -1
local on_new_level = {}
M.on_new_level = function(fn) on_new_level[#on_new_level + 1] = fn end
local function local_pc()
    if not valid(lp) then
        lp = nil
        if os.clock() - lp_asked >= 1 then -- walks every object: once a second at most
            lp_asked = os.clock()
            for _, o in ipairs(FindAllOf("LocalPlayer") or {}) do if valid(o) and not lp then lp = o end end
        end
    end
    local pc = lp and lp.PlayerController or nil
    if not valid(pc) then pc = nil end
    -- By name as well: the next level's controller can land on the very same address (seen in
    -- the Forest run).
    local key = pc and addr(pc) .. pc:GetFullName() or nil
    if key ~= pc_key then
        pc_key = key
        for _, fn in ipairs(on_new_level) do fn() end
    end
    pc_cache = pc
    return pc
end
M.local_pc = local_pc

-- All actors of a class. The engine keeps them by class, so this is quick; UE4SS's own
-- FindAllOf walks every object in the game. The first call checks the quick way on the
-- player controllers, of which there is always one.
local finder = nil
function M.actors(class)
    local cls = StaticFindObject(class)
    local pc = local_pc()
    if not valid(cls) or not pc then return {} end
    if finder ~= "slow" then
        local gs = StaticFindObject("/Script/Engine.Default__GameplayStatics")
        local function ask(c)
            local out = {}
            local ok = pcall(function() gs:GetAllActorsOfClass(pc, c, out) end)
            return ok and to_list(out) or {}
        end
        if not finder then
            finder = #ask(StaticFindObject("/Script/Engine.PlayerController")) > 0 and "quick" or "slow"
            log("finding actors the %s way", finder)
        end
        if finder == "quick" then return ask(cls) end
    end
    local out = {}
    for _, a in ipairs(FindAllOf(class:match("([^./]+)$")) or {}) do if valid(a) then out[#out + 1] = a end end
    return out
end

function M.pc_pid(pc)
    local ps = safe(function() return pc.PlayerState end)
    if not valid(ps) then return nil end
    local id = safe(function() return ps:GetPlayerId() end) or safe(function() return ps.PlayerId end)
    return type(id) == "number" and math.tointeger(id) or nil
end
function M.pc_name(pc)
    local ps = safe(function() return pc.PlayerState end)
    local n = valid(ps) and safe(function() return ps:GetPlayerName():ToString() end) or nil
    return n ~= "" and n or nil
end
local function pawn_point(p) -- the head when the pawn has its VR camera, else the pawn
    local cam = safe(function() return p.VRReplicatedCamera end)
    local v = valid(cam) and cam:K2_GetComponentLocation() or p:K2_GetActorLocation()
    return { x = v.X / 100, y = v.Y / 100, z = v.Z / 100 }
end
function M.pc_pos(pc)
    local p = safe(function() return pc.Pawn end)
    return valid(p) and safe(pawn_point, p) or nil
end

---------------------------------------------------------------------------------------------
-- Your head, the other players
---------------------------------------------------------------------------------------------
local head, pawn, camera = nil, nil, nil
local function read_head()
    local pc = local_pc()
    local p = pc and pc.Pawn or nil
    if not valid(p) then head, pawn, camera = nil, nil, nil; return end
    pawn, camera = p, safe(function() return p.VRReplicatedCamera end) -- asked anew each time: cheap, and never stale
    if not valid(camera) then camera = nil; head = nil; return end
    local c, f, u, r = camera:K2_GetComponentLocation(), camera:GetForwardVector(), camera:GetUpVector(), camera:GetRightVector()
    local last = head and head.flat
    head = { x = c.X / 100, y = c.Y / 100, z = c.Z / 100, f = { x = f.X, y = f.Y, z = f.Z }, u = { x = u.X, y = u.Y, z = u.Z }, r = { x = r.X, y = r.Y, z = r.Z } }
    head.flat = L.flat_forward(head.f, head.u, last)
end
M.head = function() return head end
M.pawn = function() return pawn end

local W = part("sounds")(M)
M.W = W
local players = {} -- other players' pawns: { pawn, pid }
local function refresh_players()
    players = {}
    for _, p in ipairs(M.actors("/Script/IntoTheRadius2.RadiusPlayerCharacter")) do
        if not valid(pawn) or addr(p) ~= addr(pawn) then
            local ps = safe(function() return p.PlayerState end)
            players[#players + 1] = { pawn = p, pid = valid(ps) and safe(function() return math.tointeger(ps:GetPlayerId()) end) or nil,
                name = valid(ps) and safe(function() return ps:GetPlayerName():ToString() end) or nil }
        end
    end
end
local function place_players()
    W.players = { head }
    for _, p in ipairs(players) do
        p.pos = valid(p.pawn) and safe(pawn_point, p.pawn) or nil
        if p.pos then W.players[#W.players + 1] = p.pos end
    end
end

---------------------------------------------------------------------------------------------
-- Cues
---------------------------------------------------------------------------------------------
local noise, points, lines, H = L.new_noise(), L.new_points(), {}, nil
H = part("hud")(M)
M.H, M.noise, M.points = H, noise, points
M.on_new_level(function()
    head, pawn, camera, players = nil, nil, nil, {}
    noise.entries, noise.quiet, points.list = {}, {}, {}
    W.forget()
    H.forget()
end)
local counts = { calls_in = 0, calls_out = 0, points = 0 }
local function cue(f, ...) write_line(fmt(f, ...)); if M.on_cue then M.on_cue(fmt(f, ...)) end end

-- A shot outside your view: one arc a direction for enemies, one for each friend.
local function shots(key, pos, label, color, what)
    if not S.enabled or not head or not pos or L.sees(head, pos, S.view_angle) then return end
    local _, _, d = L.bearing(head, pos)
    if d > S.gunfire_range_meters then return end
    if L.point_keep(points, os.clock(), key, { pos = pos, label = label, color = color, priority = 60 }, 2) == "new" then
        counts.points = counts.points + 1
        cue("cue shots: %s, %s", what, L.where(head, pos))
    end
end
M.on_player_shot = function(pos)
    if not S.friend_gunfire or not head then return end
    local list = { { pos = head, me = true } }
    for _, p in ipairs(players) do list[#list + 1] = p end
    local p = L.shooter(pos, list)
    if not p or p.me then return end
    W.signal("another player's shot")
    shots("shots" .. (p.pid or "?"), p.pos, L.short_name(p.name or "FRIEND"), "friend", p.name or "another player")
end

M.on_enemy = function(e, kind)
    if not S.enabled or not head then return end
    if kind == "gunfire" then
        if S.noise then shots("shots " .. L.sector((L.bearing(head, e.pos))), e.pos, "SHOTS", "urgent", fmt("%s (%s)", e.kind, e.name)) end
        return
    end
    if L.noise_report(noise, os.clock(), e.key, kind, e.pos, head, S) == "new" then
        cue("cue noise: %s from %s (%s), %s", kind, e.kind, e.name, L.where(head, e.pos))
    end
end
-- A cue at one place. `quiet` seconds must pass before the same thing raises another.
local function point(key, pos, label, color, priority, seconds, quiet, what)
    if not S.enabled or not head or not pos or L.sees(head, pos, S.view_angle) then return false end
    if not L.point_raise(points, os.clock(), key, { pos = pos, label = label, color = color, priority = priority }, seconds, quiet) then return false end
    counts.points = counts.points + 1
    cue("cue %s, %s", what, L.where(head, pos))
    return true
end
M.on_boss = function(e, kind)
    if not S.boss then return end
    local key = "boss" .. e.key
    point(key, e.pos, "BOSS", "boss", 70, 4, 6, "boss: " .. kind)
    local c = points.list[key]
    if c then c.pos = e.pos end
end
M.on_world = function(w)
    point("world" .. w.key, w.pos, w.label, "world", w.kind == "anomaly" and 45 or 40, 4, 60, w.kind .. ": " .. w.name)
end
M.on_discharge = function(ev)
    local w = W.worlds[ev.who]
    if not S.anomalies or not w or not head or not valid(w.actor) then return end
    W.signal("anomaly event", w.name)
    w.pos = W.pos_of(w.actor)
    local _, _, d = L.bearing(head, w.pos)
    if d <= S.anomaly_range_meters * 1.5 then point("burst" .. w.key, w.pos, w.label, "world", 46, 3, 5, "anomaly discharge: " .. w.name) end
end
M.on_sound = function(ev)
    if not head then return end
    local e, d = L.attribute(ev.pos, W.enemies, W.players, 2)
    local _, _, dist = L.bearing(head, ev.pos)
    if S.log_sounds and dist < 60 then write_line(fmt("sound %s, %s%s", ev.name, L.where(head, ev.pos), e and fmt(" -> %s at %.1f m", e.name, d) or "")) end
    if e then
        W.signal("sound near an enemy", ev.name)
        if S.noise_voices and dist <= S.noise_range_meters and e.kind ~= "boss" then M.on_enemy(e, "sound " .. ev.name) end
    elseif S.sound_rules and dist <= S.sound_rule_range_meters and dist > 1.5 then
        local label = L.match_rule(rules, ev.name)
        if label then point("rule" .. label .. L.sector(L.bearing(head, ev.pos)), ev.pos, label, "world", 40, 3, 4, "sound rule: " .. ev.name) end
    end
end

local mask_state = {}
local function mask_tick()
    if not S.mask or not head or not valid(pawn) then return end
    local text, color, seconds, new = L.mask(mask_state, W.mask(pawn, head))
    if text then L.flash(lines, os.clock(), text, color, seconds, "mask") end
    if new then event("cue mask: %s", text) end
end

local tide_state = {}
local function tide_tick()
    if not S.tide or not head or not valid(pawn) then return end
    local text = L.tide(tide_state, W.tide(pawn, head))
    if text then L.flash(lines, os.clock(), text, "text", S.tide_notice_seconds); event("cue tide: %s", text) end
end

---------------------------------------------------------------------------------------------
-- The call
---------------------------------------------------------------------------------------------
local last_call, last_hand, buzz_till = -100, nil, nil
local function buzz(hand, on)
    local pc = local_pc()
    if pc then safe(function() pc:SetHapticsByValue(on and 0.6 or 0, on and 0.7 or 0, hand == "right" and 1 or 0) end) end
end
M.on_call = function(id, name, pos)
    counts.calls_in = counts.calls_in + 1
    event("Call received from %s%s%s", name, head and (", " .. L.where(head, pos)) or "", S.call_show_incoming and "" or "; not shown (call_show_incoming = off)")
    if not S.call_show_incoming then return end
    L.point_raise(points, os.clock(), "call" .. id, { pos = pos, id = id, call = true, label = L.short_name(name), color = "call", priority = 100,
        show_in_view = S.call_in_view_marker }, S.call_duration_seconds)
    L.flash(lines, os.clock(), name .. " calls you", "call", 2.5)
end
M.on_sent = function(count)
    local now = os.clock()
    if not count then event("Call: the host did not answer"); L.flash(lines, now, "No answer", "text", 2); return end
    if count == 0 then event("Call: nobody else here has VisualCues"); L.flash(lines, now, "Nobody to call", "text", 2); return end
    counts.calls_out = counts.calls_out + 1
    event("Call sent to %d player%s", count, count == 1 and "" or "s")
    if S.call_sent_flash then L.flash(lines, now, "Call sent", "call", 1.2) end
    if S.call_haptics and last_hand then buzz(last_hand, true); buzz_till = { now + 0.15, last_hand } end
end
M.flash = function(now, text, color, seconds) L.flash(lines, now, text, color, seconds) end
M.buzz_once = function(hand) buzz(hand, true); buzz_till = { os.clock() + 0.08, hand } end
local MARKS = part("marks")(M)
M.marks, M.trigger = MARKS, MARKS.trigger -- the harness may replace the trigger
M.on_new_level(MARKS.forget)
local NET = part("net")(M)
M.NET = NET
NET.install()
local function send_call(source)
    if not S.enabled or not S.call then return end
    local now = os.clock()
    if now - last_call < S.call_cooldown_seconds then return end
    last_call, last_hand = now, (source == "left" or source == "right") and source or nil
    local ok, why = NET.call()
    log("call from %s: %s", source == "key" and "Ctrl+Shift+2" or source .. " stick", ok and "on its way" or "not sent, " .. why)
    if not ok then event("Call not sent: %s", why); L.flash(lines, now, "Nobody to call", "text", 2) end
end

-- The thumbstick clicks, read from the engine's key state by the names Unreal gives each
-- controller. Reading leaves the game's own use of the click alone.
local STICKS = {
    left = { "OculusTouch_Left_Thumbstick_Click", "ValveIndex_Left_Thumbstick_Click", "MixedReality_Left_Thumbstick_Click", "Vive_Left_Trackpad_Click" },
    right = { "OculusTouch_Right_Thumbstick_Click", "ValveIndex_Right_Thumbstick_Click", "MixedReality_Right_Thumbstick_Click", "Vive_Right_Trackpad_Click" },
}
local KEYS, stick, stick_seen, family = {}, L.new_stick(), {}, nil
for side, names in pairs(STICKS) do KEYS[side] = {}; for i, n in ipairs(names) do KEYS[side][i] = { KeyName = FName(n) } end end
local extra_name, extra_key = "", nil
local function stick_down(pc, side)
    for i, k in ipairs(KEYS[side]) do
        if (not family or family == i) and pc:IsInputKeyDown(k) == true then
            if not family then family = i; log("stick clicks come from %s", STICKS[side][i]) end
            return true
        end
    end
    if side == "left" and S.call_extra_key ~= "" then
        if extra_name ~= S.call_extra_key then extra_name = S.call_extra_key; extra_key = { KeyName = FName(extra_name) } end
        if pc:IsInputKeyDown(extra_key) == true then return true end
    end
    return false
end
M.stick_down = stick_down -- the harness may replace it
local function stick_tick(now)
    if not S.enabled or not S.call then return end
    local pc, w = local_pc(), S.call_thumbstick
    if not pc then return end
    local l = M.stick_down(pc, "left")
    -- The other stick matters only while this one is in.
    local r = (w ~= "left" or l) and M.stick_down(pc, "right") or false
    if l and not stick_seen.left then stick_seen.left = true; log("left stick click seen") end
    if r and not stick_seen.right then stick_seen.right = true; log("right stick click seen") end
    local hit = L.stick(stick, now, l, r, S)
    if hit then send_call(hit) end
end

-- What the game itself does with the stick clicks, from its input mappings (once, for the
-- log and status.md: the class dumps do not say).
local clash, mapping_tries = nil, 0
local function read_mappings()
    if clash or mapping_tries >= 6 then return end
    mapping_tries = mapping_tries + 1
    local found = {}
    for _, n in ipairs({ "Common", "LeftHanded", "RightHanded" }) do
        local path = "/Game/ITR2/Configurations/Input/RadiusInputContext_" .. n .. ".RadiusInputContext_" .. n
        local ctx = safe(function() return StaticFindObject(path) end)
        if valid(ctx) then
            safe(function()
                ctx.Mappings:ForEach(function(_, e)
                    local m = e:get()
                    local key = m.Key.KeyName:ToString()
                    if key:find("Thumbstick_Click") or key:find("Trackpad_Click") then
                        found[#found + 1] = n .. ": " .. key .. " = " .. (valid(m.Action) and m.Action:GetFName():ToString() or "?")
                    end
                end)
            end)
        end
    end
    if #found > 0 then
        clash = found
        for _, f in ipairs(found) do log("the game's own use of a stick click: %s", f) end
    end
end

---------------------------------------------------------------------------------------------
-- Keys (UE4SS reads them only while the game window is in front)
---------------------------------------------------------------------------------------------
local function test_arc()
    if not head then log("test arc: no head position yet"); return end
    -- A point 15 m to your right. (The original marked the nearest enemy; here that would
    -- give away a silent one.)
    local p = { x = head.x - head.flat.y * 15, y = head.y + head.flat.x * 15, z = head.z }
    L.point_raise(points, os.clock(), "test", { pos = p, label = "TEST", color = "boss", priority = 90 }, 5)
    event("Test arc: 15 m to your right, 5 s")
end
local function fake_call()
    if not head then log("fake call: no head position yet"); return end
    M.on_call(0, "Test", { x = head.x - head.flat.x * 8, y = head.y - head.flat.y * 8, z = head.z })
end
M.keys = { test_arc, function() send_call("key") end, fake_call }
for i, k in ipairs({ Key.ONE, Key.TWO, Key.THREE }) do
    RegisterKeyBind(k, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
        ExecuteInGameThread(function()
            if not S.keys or not S.enabled then return end
            local ok, e = pcall(M.keys[i])
            if not ok then log("Ctrl+Shift+%d failed: %s", i, tostring(e)) end
        end)
    end)
end

---------------------------------------------------------------------------------------------
-- The desktop panel: bottom left (the avatar mod's is at the top left), never in the
-- headset. Made from the game's own player-debug widget, like the avatar mod's.
---------------------------------------------------------------------------------------------
local PANEL = "/Game/ITR2/BPs/Player/WBP_PlayerDebug.WBP_PlayerDebug_C"
function M.panel_class()
    local cls = StaticFindObject(PANEL)
    if not valid(cls) then M.get_asset(PANEL); cls = StaticFindObject(PANEL) end
    if not valid(cls) then safe(function() LoadAsset(PANEL) end); cls = StaticFindObject(PANEL) end
    return cls
end
-- The widget's root canvas and the one thing in it that holds the texts.
function M.canvas_child(w)
    local child = w.PlayerName_txt
    for _ = 1, 8 do
        local parent = safe(function() return child:GetParent() end)
        if not valid(parent) then return nil, nil end
        if parent:GetClass():GetFName():ToString() == "CanvasPanel" then return child, parent end
        child = parent
    end
    return nil, nil
end
-- Leave only the name text, left-aligned in a dark box, at one place of the canvas.
function M.pin_text(w, anchor, align, at, dark)
    safe(function() w.Ping_txt:SetText(FText("")) end)
    safe(function() w.TextBlock:SetText(FText("")) end)
    safe(function() w.PlayerName_txt:SetJustification(0) end)
    local box = w.PlayerName_txt
    for _ = 1, 8 do
        if not valid(box) or box:GetClass():GetFName():ToString() == "Border" then break end
        box = safe(function() return box:GetParent() end)
    end
    if valid(box) then
        safe(function() box:SetBrushColor({ R = 0, G = 0, B = 0, A = dark }) end)
        safe(function() box:SetPadding({ Left = 10, Top = 6, Right = 10, Bottom = 6 }) end)
    end
    local child = M.canvas_child(w)
    local slot = child and safe(function() return child.Slot end)
    if not valid(slot) then return false end
    slot:SetAnchors({ Minimum = anchor, Maximum = anchor })
    slot:SetAlignment(align)
    slot:SetPosition(at)
    slot:SetAutoSize(true)
    return true
end

local panel = {}
local function call_gesture()
    local how = ({ double = "double-click", single = "click", hold = "hold in" })[S.call_press]
    return how .. " " .. (S.call_thumbstick == "either" and "either" or "the " .. S.call_thumbstick) .. " thumbstick"
end
local function panel_lines()
    if not S.enabled then return { NAME .. " " .. VERSION, "Off (enabled = off in settings.txt)" } end
    local on = {}
    for _, p in ipairs({ { "noise", "enemy noise" }, { "gunfire", "gunfire" }, { "friend_gunfire", "friends' gunfire" }, { "boss", "boss" }, { "anomalies", "anomalies" }, { "mission_items", "mission items" }, { "tide", "tide" }, { "mask", "mask" }, { "sound_rules", "sound rules" } }) do
        if S[p[1]] and (p[1] ~= "gunfire" or S.noise) then on[#on + 1] = p[2] end
    end
    return {
        NAME .. " " .. VERSION,
        "Cues: " .. (#on > 0 and table.concat(on, ", ") or "none"),
        "Headset: " .. (head and H.state or "waiting for a level"),
        "Net: " .. NET.line(),
        "Call: " .. (S.call and call_gesture() or "off"),
        "Route: " .. MARKS.line(),
        S.keys and "Ctrl+Shift+ 1 test arc  2 call  3 fake call" or nil,
    }
end
M.panel_lines, M.panel = panel_lines, panel
M.on_new_level(function() panel.widget, panel.shown = nil, nil end)
local function panel_update()
    local text = table.concat(panel_lines(), "\n")
    if not S.overlay then
        if valid(panel.widget) then safe(function() panel.widget:RemoveFromParent() end) end
        panel.widget, panel.shown = nil, nil
        return
    end
    if panel.failed then return end
    if not valid(panel.widget) then
        local pc = local_pc()
        if not pc then return end
        local cls = M.panel_class()
        local w = valid(cls) and safe(function() return StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary"):Create(pc, cls, pc) end)
        if not valid(w) then
            panel.fails = (panel.fails or 0) + 1 -- it can fail once while a level loads
            if panel.fails < 5 then return end
            panel.failed = true
            log("desktop panel: the game's text widget could not be made; status.md has the same lines")
            return
        end
        local ok = M.pin_text(w, { X = 0, Y = 1 }, { X = 0, Y = 1 }, { X = 12, Y = -12 }, 0.6)
        safe(function() w:SetVisibility(3) end) -- never takes a click
        w:AddToViewport(1000)
        if not ok then
            safe(function() w:SetAnchorsInViewport({ Minimum = { X = 0, Y = 1 }, Maximum = { X = 0, Y = 1 } }) end)
            safe(function() w:SetAlignmentInViewport({ X = 0, Y = 1 }) end)
        end
        panel.widget, panel.shown = w, nil
        log("desktop panel made, bottom left%s", ok and "" or " (by the viewport: the widget has no canvas)")
    end
    if panel.shown ~= text then
        safe(function() panel.widget.PlayerName_txt:SetText(FText(text)) end)
        panel.shown = text
    end
end

---------------------------------------------------------------------------------------------
-- status.md, every five seconds
---------------------------------------------------------------------------------------------
M.perf = {} -- by step: how often, seconds in all, the longest
local errors = {}
local function write_status()
    local out = { "# " .. NAME .. " status, " .. os.date("%Y-%m-%d %H:%M:%S"), "", "```", table.concat(panel_lines(), "\n"), "```", "" }
    local function add(f, ...) out[#out + 1] = "- " .. fmt(f, ...) end
    local n, m = 0, 0
    for _ in pairs(W.enemies) do n = n + 1 end
    for _ in pairs(W.worlds) do m = m + 1 end
    add("enemies known: %d; anomalies and mission items known: %d; other players: %d", n, m, #players)
    add("noise reports %d, noise arcs %d, other cues %d, calls sent %d, received %d", noise.reports, noise.arcs, counts.points, counts.calls_out, counts.calls_in)
    add("HUD: %s; updates %d, redraws %d", H.state, H.draws, H.redraws)
    add("%s", W.hook_line())
    add("net: %s; sent %d, received %d, errors %d", NET.line(), NET.tx, NET.rx, NET.errors)
    for name, p in pairs(M.perf) do if p.n > 0 then add("Lua time, %s: %.3f ms on average, %.0f at most, over %d", name, 1000 * p.t / p.n, 1000 * p.max, p.n) end end
    for where, e in pairs(errors) do add("ERRORS in %s: %d, last: %s", where, e.n, e.last) end
    for _, c in ipairs(clash or { "the game's use of the stick clicks: not read yet" }) do add("%s", c) end
    out[#out + 1] = "\n## Signals seen\n"
    local names = {}
    for k in pairs(W.signals) do names[#names + 1] = k end
    table.sort(names)
    for _, k in ipairs(names) do add("%s: %d", k, W.signals[k]) end
    out[#out + 1] = "\n## Recent events\n"
    for _, e in ipairs(EVENTS) do add("%s", e) end
    out[#out + 1] = "\nThe full log of this session: " .. session_name
    local f = io.open(MODDIR .. "status.md", "w")
    if f then f:write(table.concat(out, "\n"), "\n"); f:close() end
end
M.write_status = write_status

---------------------------------------------------------------------------------------------
-- The loops
---------------------------------------------------------------------------------------------
local UNTIMED = { enemy = true, world = true } -- one of many; their loops are timed
local function run(where, fn, ...)
    local t0 = os.clock()
    local ok, err = pcall(fn, ...)
    if not UNTIMED[where] then
        local p, t = M.perf[where] or { n = 0, t = 0, max = 0 }, os.clock() - t0
        M.perf[where] = p
        p.n, p.t, p.max = p.n + 1, p.t + t, math.max(p.max, t)
    end
    if not ok then
        local e = errors[where] or { n = 0 }
        errors[where] = e
        e.n, e.last = e.n + 1, tostring(err)
        if e.n <= 5 then log("error in %s: %s", where, e.last) end
    end
end

M.run = run

-- Every frame: the stick, and the HUD thirty times a second while something shows.
local drawn_at = -1
local function frame()
    local now = os.clock()
    stick_tick(now)
    if S.enabled then run("route input", MARKS.input, now, pawn) end
    if buzz_till and now >= buzz_till[1] then buzz(buzz_till[2], false); buzz_till = nil end
    if now - drawn_at < 0.033 then return end
    drawn_at = now
    L.flash_tick(lines, now)
    if MARKS.any() or MARKS.shown ~= 0 and MARKS.shown then -- once more after the last one went
        read_head()
        run("route marks", MARKS.draw, now, head, pawn)
    end
    local busy = next(noise.entries) ~= nil or next(points.list) ~= nil or #lines > 0
    if not busy or not S.enabled then
        if H.visible then H.draw({}, {}, now, S) end
        return
    end
    read_head()
    if not head or not H.ensure(pawn, camera, S) then return end
    local cues, new = L.noise_tick(noise, now, head, S, W.enemy_pos)
    for _, l in ipairs(new) do cue("%s", l) end
    for _, c in ipairs(L.point_tick(points, now)) do
        if c.call and L.reached(head, c.pos, S) then points.list[c.key] = nil else cues[#cues + 1] = c end
    end
    H.draw(L.layout(now, cues, head, S), lines, now, S)
end

-- Ten times a second: everything else, spread out so that no single step is long.
local tick, last_pc = 0, nil
local function poll()
    tick = tick + 1
    local slow = finder == "slow" and 5 or 1 -- FindAllOf is dear: ask less often
    if tick % 20 == 4 then load_settings() end
    if tick % 10 == 5 then run("net", NET.tick) end
    if tick % 10 == 6 then run("panel", panel_update) end
    if tick % 50 == 8 then run("status", write_status) end
    if not S.enabled then return end
    read_head()
    if NET.pc_name ~= last_pc then -- another level or session: forget what was there
        last_pc, noise.entries, noise.quiet, points.list = NET.pc_name, {}, {}, {}
    end
    if not head then return end
    local now = os.clock()
    if tick % 50 == 3 then run("hooks", W.hook_up) end
    if tick % 2 == 1 then run("route hands", MARKS.look, pawn) end
    if tick % 100 == 13 then run("mappings", read_mappings) end
    -- Three classes of enemies, one at a time, each once a second.
    local turn = ({ [0] = 1, [3] = 2, [6] = 3 })[tick % (10 * slow)]
    if turn and (S.noise or S.boss) then run("find enemies", W.refresh_enemies, turn) end
    if tick % (10 * slow) == 2 then refresh_players() end
    if tick % (10 * slow) == 7 and (S.anomalies or S.mission_items) then run("find anomalies and items", W.refresh_world) end
    if tick % 2 == 0 then place_players() end
    if tick % (10 * slow) == 9 then run("tide", tide_tick) end
    if tick % (5 * slow) == 3 then run("mask", mask_tick) end
    if tick % 10 == 4 and valid(pawn) then run("trigger watch", MARKS.watch, now, pawn) end
    W.drain(now, head)
    if S.noise or S.boss then
        run("enemies", W.poll_enemies, now, head)
    end
    run("anomalies and items", W.poll_worlds, now, head)
    for _, c in pairs(points.list) do -- a caller moves
        if c.call then for _, p in ipairs(players) do if p.pid == c.id and p.pos then c.pos = p.pos end end end
    end
end
M.frame, M.poll = frame, poll
LoopInGameThreadAfterFrames(1, function() run("frame", frame) end)
LoopInGameThreadWithDelay(100, function() run("poll", poll) end)

if HARNESS then
    local chunk, err = loadfile(MODDIR .. "Scripts/harness.lua")
    local ok, e = false, err
    if chunk then ok, e = pcall(chunk, M) end
    if not ok then log("harness not running: %s", tostring(e)) end
end
