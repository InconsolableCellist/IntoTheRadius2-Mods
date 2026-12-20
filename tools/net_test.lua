-- Offline checks of the network sync protocol and the avatar choice rules in
-- ue4ss/ItR2Avatar/Scripts/main.lua (run with lua 5.4: lua net_test.lua [path to main.lua]).
local path = arg[1] or [[C:\git\ItR2-Mods\ue4ss\ItR2Avatar\Scripts\main.lua]]
local src = assert(io.open(path)):read("a")
local proto = assert(src:match("%-%- PROTO_BEGIN\n(.-)%-%- PROTO_END"))
local choice = assert(src:match("%-%- CHOICE_BEGIN[^\n]*\n(.-)%-%- CHOICE_END"))
local P = assert(load('local PFX = "ItR2Av1|"\n' .. proto ..
    "\nreturn { clean_name = clean_name, parse_choice = parse_choice, encode_table = encode_table, decode_table = decode_table }"))()
local env = setmetatable({}, { __index = _G })
local C = assert(load("local S, cfg, PRESETS, PRESET_NAMES = ...\n" .. choice ..
    "\nreturn { choice_for = choice_for, NET = NET }", "choice", "t", env))

local fails, n = 0, 0
local function check(what, got, want)
    n = n + 1
    if got ~= want then fails = fails + 1; print(string.format("FAIL %s: got %s, want %s", what, tostring(got), tostring(want)))
    else print("ok   " .. what) end
end

-- Names
check("clean: AtF file name", P.clean_name("Rex_Quest_12_No_Feathers_Modified_FurCheeks"), "Rex_Quest_12_No_Feathers_Modified_FurCheeks")
check("clean: off", P.clean_name("-"), "-")
check("clean: separator refused", P.clean_name("Rex|1:Volt"), nil)
check("clean: space refused", P.clean_name("Rex X"), nil)
check("clean: control char refused", P.clean_name("Rex\n"), nil)
check("clean: empty refused", P.clean_name(""), nil)
check("clean: 65 chars refused", P.clean_name(string.rep("a", 65)), nil)
check("clean: 64 chars kept", P.clean_name(string.rep("a", 64)), string.rep("a", 64))
-- Client -> host
check("parse: choice", P.parse_choice("ItR2Av1|VoltexRex"), "VoltexRex")
check("parse: off", P.parse_choice("ItR2Av1|-"), "-")
check("parse: other camera style", P.parse_choice("ThirdPerson"), nil)
check("parse: other version", P.parse_choice("ItR2Av2|VoltexRex"), nil)
check("parse: bad name", P.parse_choice("ItR2Av1|../x"), nil)
check("parse: not a string", P.parse_choice(nil), nil)
-- Host -> clients, round trip
local by, nm = { [256] = "Rex_Quest_12_No_Feathers_Modified_FurCheeks", [257] = "VoltexRex", [258] = "-" }, { [259] = true, [257] = true }
local text = P.encode_table(by, nm)
check("encode: text", text, "ItR2Av1|T|256:Rex_Quest_12_No_Feathers_Modified_FurCheeks|257:VoltexRex|258:-|259:!")
local t, m, c = P.decode_table(text)
check("decode: 256", t[256], "Rex_Quest_12_No_Feathers_Modified_FurCheeks")
check("decode: 257 chose (no-mod mark ignored for a player with a choice)", t[257], "VoltexRex")
check("decode: 258 off", t[258], "-")
check("decode: 259 no mod", m[259], true)
check("decode: 259 no choice", t[259], nil)
check("decode: count", c, 4)
check("encode: empty", P.encode_table({}, {}), "ItR2Av1|T|")
check("decode: empty table", (select(3, P.decode_table("ItR2Av1|T|"))), 0)
check("decode: not ours", P.decode_table("hello"), nil)
check("decode: chat line that starts like ours but no T|", P.decode_table("ItR2Av1|X|1:Rex"), nil)
check("decode: too long", P.decode_table("ItR2Av1|T|" .. string.rep("1:Rex|", 700)), nil)
local big = {}
for i = 1, 100 do big[#big + 1] = i .. ":Rex" end
local tb, _, cb = P.decode_table("ItR2Av1|T|" .. table.concat(big, "|"))
check("decode: capped at 64 entries", tb[65], nil)
check("decode: bad entry dropped", (P.decode_table("ItR2Av1|T|1:Re x|2:Rex"))[1], nil)
check("decode: good entry kept beside a bad one", (P.decode_table("ItR2Av1|T|1:Re x|2:Rex"))[2], "Rex")

-- Choice rules
local PRESETS = { Rex_Quest_12_No_Feathers_Modified_FurCheeks = {}, RexFTSPSlessmaterialslots = {}, VoltexRex = {} }
local NAMES = { "RexFTSPSlessmaterialslots", "Rex_Quest_12_No_Feathers_Modified_FurCheeks", "VoltexRex" }
local function setup(S, cfg)
    return C(S, cfg, PRESETS, NAMES)
end
local S = { enabled = "on", avatar = "auto" }
local cfg = { ["player.SteamName"] = "Rex_Quest_12_No_Feathers_Modified_FurCheeks", ["force.Griefer"] = "none", default = "none" }
local R = setup(S, cfg)
local cf, NET = R.choice_for, R.NET
local function ch(name, is_local, pid) local a, why, src = cf(name, is_local, pid); return a or why end
check("local auto uses own player line", ch("SteamName", true), "Rex_Quest_12_No_Feathers_Modified_FurCheeks")
check("local auto without a line: first by name", ch("Someone", true), "RexFTSPSlessmaterialslots")
S.avatar = "voltexrex"
check("local choice, any case", ch("SteamName", true), "VoltexRex")
S.avatar = "Missing"
check("local choice not installed", ch("SteamName", true), "file missing: Missing")
S.enabled = "off"
check("local off", ch("SteamName", true), "avatar off")
S.enabled, S.avatar = "on", "auto"
check("remote without sync, listed", ch("SteamName", false, 7), "Rex_Quest_12_No_Feathers_Modified_FurCheeks")
check("remote without sync, not listed", ch("Friend", false, 8), "not in avatars.txt")
NET.by_pid[7] = "VoltexRex"
check("remote synced choice beats player line", ch("SteamName", false, 7), "VoltexRex")
NET.by_pid[7] = "voltexREX"
check("remote synced choice, any case", ch("SteamName", false, 7), "VoltexRex")
NET.by_pid[7] = "-"
check("remote chose off", ch("SteamName", false, 7), "avatar off (their choice)")
NET.by_pid[7] = "NotInstalledHere"
check("remote chose an avatar we lack", ch("SteamName", false, 7), "file missing: NotInstalledHere (their choice)")
NET.by_pid[9] = "VoltexRex"
check("force none beats their choice", ch("Griefer", false, 9), "normal body (avatars.txt force)")
NET.no_mod[8] = true
check("remote without the mod, not listed", ch("Friend", false, 8), "no mod")
cfg["player.Friend"] = "VoltexRex"
check("remote without the mod, listed", ch("Friend", false, 8), "VoltexRex")
check("name not known yet", ch(nil, false, nil), "name not known yet")
local _, _, srcname = cf("Friend", false, 8)
check("source shown for a fallback", srcname, "avatars.txt, no mod")

-- ------------------------------------------------------------------------------------------
-- Two (or three) PCs: the real net block from main.lua, loaded once per PC with fake
-- PlayerControllers, a fake clock and a fake network between them.
-- ------------------------------------------------------------------------------------------
local netblock = assert(src:match("%-%- NET_BEGIN[^\n]*\n(.-)%-%- NET_END"))
local clock = 0
local wire = {}   -- messages in flight: { to = pc object, fn = name, arg = string }
local function new_pc(world, pid, name, is_local, authority)
    local pc = { pid = pid, name = name, is_local = is_local, authority = authority, world = world }
    pc.PlayerState = { GetPlayerId = function() return pc.pid end, GetPlayerName = function() return { ToString = function() return pc.name end } end }
    function pc:IsLocalController() return self.is_local end
    function pc:HasAuthority() return self.authority end
    function pc:GetFullName() return world.tag .. ":PC_" .. self.pid end
    function pc:ServerCamera(fname)
        world.sent_sc = (world.sent_sc or 0) + 1
        if self.authority then world.hooks.sc(self, fname) -- the host's own call runs locally
        else wire[#wire + 1] = { to = self.server_twin, fn = "sc", arg = fname } end
    end
    function pc:ClientMessage(text, typ, life)
        world.sent_cm = (world.sent_cm or 0) + 1
        wire[#wire + 1] = { to = self.client_twin, fn = "cm", arg = text }
    end
    return pc
end
local function new_world(tag, has_mod, choice)
    local w = { tag = tag, pcs = {}, hooks = {}, has_mod = has_mod, choice = choice, events = {} }
    if not has_mod then return w end
    local Sx = { net = "on" }
    local function rh(path, fn)
        if path:find("ServerCamera") then
            w.hooks.sc = function(pc, fname) fn({ get = function() return pc end }, { get = function() return fname end }) end
        elseif path:find("ClientMessage") then
            w.hooks.cm = function(pc, text) fn({ get = function() return pc end }, { get = function() return { ToString = function() return text end } end }) end
        end
    end
    local Mx = {}
    local envw = setmetatable({
        FindAllOf = function() return w.pcs end,
        FName = function(x) return { ToString = function() return x end } end,
        RegisterHook = rh,
        os = { clock = function() return clock end },
    }, { __index = _G })
    -- The mod's quick lookups, here over this world's controllers.
    envw.actors = function() return w.pcs end
    envw.my_pc = function() for _, pc in ipairs(w.pcs) do if pc:IsLocalController() then return pc end end end
    local chunk = assert(load("local S, M, NET, log, vlog, event, safe, valid, local_rec, choice_for = ...\n" .. netblock, tag, "t", envw))
    local NETx = { by_pid = {}, host_seen = false, no_mod = {} }
    chunk(Sx, Mx, NETx, function() end, function() end, function(f, ...) w.events[#w.events + 1] = string.format(f, ...) end,
        function(f) local ok, v = pcall(f); if ok then return v end end,
        function(o) return o ~= nil end,
        function() return nil end,
        function() return w.choice end)
    w.S, w.M, w.NET = Sx, Mx, NETx
    return w
end
-- host H (pid 256), client A (pid 257) with the mod, client B (pid 258) without it.
local H = new_world("H", true, "Rex_Quest_12_No_Feathers_Modified_FurCheeks")
local A = new_world("A", true, "VoltexRex")
local B = new_world("B", false, nil)
H.pcs = { new_pc(H, 256, "Host", true, true), new_pc(H, 257, "A", false, true), new_pc(H, 258, "B", false, true) }
A.pcs = { new_pc(A, 257, "A", true, false) }
B.pcs = { new_pc(B, 258, "B", true, false) }
A.pcs[1].server_twin = H.pcs[2]
H.pcs[2].client_twin = A.pcs[1]
H.pcs[3].client_twin = B.pcs[1]
local function deliver()
    local q = wire; wire = {}
    for _, m in ipairs(q) do
        local w = m.to.world
        if w.has_mod then
            if m.fn == "sc" then w.hooks.sc(m.to, m.arg) else w.hooks.cm(m.to, m.arg) end
        else
            w.unread = (w.unread or 0) + 1 -- a PC without the mod: the engine's own handling only
        end
    end
end
local function run(seconds)
    for _ = 1, seconds do
        clock = clock + 1
        H.M.net_tick(); A.M.net_tick()
        deliver()
    end
end
run(5)
check("sim: host knows A's choice", H.NET.by_pid[257], "VoltexRex")
check("sim: A got the host's choice", A.NET.by_pid[256], "Rex_Quest_12_No_Feathers_Modified_FurCheeks")
check("sim: A sees itself acknowledged", A.NET.by_pid[257], "VoltexRex")
local a_sends = A.NET.sends
run(30)
check("sim: A stops sending once acknowledged", A.NET.sends, a_sends)
check("sim: B (no mod) marked after 20 s", H.NET.no_mod[258], true)
check("sim: A learns B has no mod", A.NET.no_mod[258], true)
check("sim: B never got anything", B.unread, nil)
check("sim: host panel line", H.M.net_line(), "you host; 1 other player with the mod")
check("sim: client panel line", A.M.net_line(), "synced through the host")
-- A presses F2
A.choice = "RexFTSPSlessmaterialslots"
run(3)
check("sim: host sees A's new choice", H.NET.by_pid[257], "RexFTSPSlessmaterialslots")
check("sim: A's new choice is acknowledged", A.NET.by_pid[257], "RexFTSPSlessmaterialslots")
-- A turns the avatar off
A.choice = nil
run(3)
check("sim: A off reaches the host", H.NET.by_pid[257], "-")
-- host changes
H.choice = "VoltexRex"
run(2)
check("sim: host F2 reaches A", A.NET.by_pid[256], "VoltexRex")
local per_min = H.NET.tx
run(60)
check("sim: host heartbeat at most 7 tables a minute when nothing changes", (H.NET.tx - per_min) <= 7, true)
-- A leaves
table.remove(H.pcs, 2)
run(2)
check("sim: A's entry dropped when A leaves", H.NET.by_pid[257], nil)
-- A client on a host without the mod
clock = 0
local H2 = new_world("H2", false, nil)
local C = new_world("C", true, "VoltexRex")
H2.pcs = { new_pc(H2, 300, "H2", true, true), new_pc(H2, 301, "C", false, true) }
C.pcs = { new_pc(C, 301, "C", true, false) }
C.pcs[1].server_twin = H2.pcs[2]
for _ = 1, 120 do clock = clock + 1; C.M.net_tick(); deliver() end
check("sim: host without the mod: client says so", C.M.net_line(), "no answer: the host may not have the mod (avatars.txt is used)")
check("sim: host without the mod: client backs off (<= 12 sends in 2 minutes)", C.NET.sends <= 12, true)
check("sim: host without the mod only saw camera styles", H2.unread, C.NET.sends)
-- settings net = off
local D = new_world("D", true, "VoltexRex")
D.S.net = "off"
D.pcs = { new_pc(D, 400, "D", true, false) }
D.pcs[1].server_twin = H.pcs[1]
for _ = 1, 10 do clock = clock + 1; D.M.net_tick(); deliver() end
check("sim: net = off sends nothing", D.sent_sc, nil)

print(string.format("%d checks, %d failures", n, fails))
os.exit(fails == 0 and 0 or 1)
