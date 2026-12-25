-- ItR2Avatar: wear an After the Fall CustomAvatars avatar in Into the Radius 2.
--
-- A port of the AtF CustomAvatars mod, and its player-facing behaviour matches:
--   - a small panel at the top left of the desktop window (never in the headset):
--     version, your avatar, the keys, the other players and what they wear;
--   - F2 next avatar, F3 your avatar on or off (read while the game window is in front);
--   - hold a T-pose (arms straight out at shoulder height) for 1.5 s to rebuild your avatar;
--   - settings.txt beside this mod, picked up within two seconds while the game runs;
--   - status.md, rewritten every five seconds and starting with what the panel shows,
--     and a session-<time>.md log of the session.
--
-- How an avatar is worn: the game body stays and keeps animating, holding its
-- sockets, holsters and IK, but it is not drawn. A skeletal mesh component with the
-- avatar (cooked into its own pak) is attached to it and driven by the avatar's
-- retarget anim blueprint. Only the locally controlled pawn also gets an owner-only
-- copy without the head, so you never look out through your own muzzle.
--
-- Normal play does nothing heavy: no scene captures, no dumps, no per-frame work
-- and no per-tick logging. The dev test harness (harness.lua) is loaded only in the
-- dev game copy, never from a real install.

local VERSION = "0.2.5"
local LOADED_AT = os.clock()
local NAME = "ItR2 Avatars"
local TAG = "[ItR2Avatar] "

local M = {} -- what the dev harness may use (filled in below)
local MODDIR = (debug.getinfo(1, "S").source:match("^@(.*[\\/])") or ""):gsub("[Ss]cripts[\\/]$", "")
local HARNESS_FILE = [[C:\dev\itr2-mod\control\avatar.txt]]
-- The harness is only for the dev game copy; a real install must never read it
-- (on the dev PC it once made a real VR session run a test and quit).
local HARNESS = MODDIR:lower():find("itr2-mod", 1, true) ~= nil and io.open(HARNESS_FILE, "r") ~= nil

---------------------------------------------------------------------------------------------
-- Logging: the UE4SS log and session-<time>.md. Quiet unless log_verbose = on.
---------------------------------------------------------------------------------------------
local S = {} -- settings.txt
local session, session_name = nil, "session-" .. os.date("%Y%m%d-%H%M%S") .. ".md"
local function stamp() return os.date("%H:%M:%S") end
local function log(fmt, ...)
    local msg = string.format(fmt, ...)
    print(TAG .. msg .. "\n")
    if session then session:write("- ", stamp(), " ", msg, "\n"); session:flush() end
end
local function vlog(fmt, ...) if S.log_verbose == "on" then log(fmt, ...) end end

do
    -- Keep the last five session logs: their names are listed in sessions.txt
    -- (listing a folder from Lua would need a shell, which flashes a window).
    local list = {}
    local f = io.open(MODDIR .. "sessions.txt", "r")
    if f then for l in f:lines() do if l:match("^session%-") then list[#list + 1] = l end end; f:close() end
    list[#list + 1] = session_name
    while #list > 5 do os.remove(MODDIR .. table.remove(list, 1)) end
    f = io.open(MODDIR .. "sessions.txt", "w")
    if f then f:write(table.concat(list, "\n"), "\n"); f:close() end
    session = io.open(MODDIR .. session_name, "w")
    if session then session:write("# ", NAME, " ", VERSION, " session ", os.date("%Y-%m-%d %H:%M:%S"), "\n\n") end
end
log("%s %s loaded from %s%s", NAME, VERSION, MODDIR, HARNESS and " (dev harness on)" or "")

local function safe(fn, ...)
    local ok, r = pcall(fn, ...)
    if ok then return r end
    vlog("error: %s", tostring(r))
    return nil
end
-- No logging here: valid() is asked of objects that may be gone or not UObjects at all.
local function valid(o)
    if o == nil or type(o) ~= "userdata" then return false end
    local ok, r = pcall(function() return o:IsValid() end)
    return ok and r == true
end

-- An object's name, or nil. UE4SS's GetFName reads the object without checking it: on a null
-- object it crashes the game natively, past any pcall. It did twice on 2026-12-17 (19:56,
-- 20:08): slots_keep named the parent of a helmet slot that had none, for its log line.
-- Reproduced 2026-12-18 with the harness's detach_at: same address, UE4SS.dll+0x2c051a.
local function fname(o)
    if not valid(o) then return nil end
    local ok, n = pcall(function() return o:GetFName():ToString() end)
    return ok and n or nil
end

-- Names made once: a bone's name asked for every frame went through the name table each time.
local FN_CACHE = {}
local function FN(n)
    local f = FN_CACHE[n]
    if not f then f = FName(n); FN_CACHE[n] = f end
    return f
end

-- Your player controller and all actors of a class, the quick way. UE4SS's FindAllOf walks
-- every object in the game, and this mod did that up to three times a second to find the
-- players (2026-12-19). The engine's LocalPlayer lives as long as the game and names the
-- current controller, and the engine keeps actors by class. (As in VisualCues.)
local lplayer, lplayer_asked, quick = nil, -1, nil
local function my_pc()
    if not valid(lplayer) then
        lplayer = nil
        if os.clock() - lplayer_asked >= 1 then -- walks every object: once a second at most
            lplayer_asked = os.clock()
            for _, o in ipairs(FindAllOf("LocalPlayer") or {}) do if valid(o) and not lplayer then lplayer = o end end
        end
    end
    local pc = lplayer and safe(function() return lplayer.PlayerController end) or nil
    return valid(pc) and pc or nil
end
local function actors(path)
    local pc, cls = my_pc(), StaticFindObject(path)
    if pc and quick ~= false and valid(cls) then
        local function ask(c)
            local out, list = {}, {}
            if not pcall(function() StaticFindObject("/Script/Engine.Default__GameplayStatics"):GetAllActorsOfClass(pc, c, out) end) then return list end
            local function add(e)
                if valid(e) then list[#list + 1] = e
                else local ok, o = pcall(function() return e:get() end); if ok and valid(o) then list[#list + 1] = o end end
            end
            if type(out) == "table" then for _, e in ipairs(out) do add(e) end
            else pcall(function() out:ForEach(function(_, e) add(e) end) end) end
            return list
        end
        if quick == nil then -- there is always a player controller: does the quick way find it?
            quick = #ask(StaticFindObject("/Script/Engine.PlayerController")) > 0
            log("finding players the %s way", quick and "quick" or "slow")
        end
        if quick then return ask(cls) end
    end
    if not pc then return {} end -- between levels there is nobody to dress
    return FindAllOf(path:match("([^./]+)$")) or {}
end

local function get_asset(path)
    local o = safe(function() return StaticFindObject(path) end)
    if valid(o) then return o end
    local pkg, an = path:match("^(.-)%.([^./]+)$")
    if not pkg then return nil end
    local arh = StaticFindObject("/Script/AssetRegistry.Default__AssetRegistryHelpers")
    return safe(function() return arh:GetAsset({ PackageName = FName(pkg, EFindName.FNAME_Add), AssetName = FName(an, EFindName.FNAME_Add) }) end)
end

---------------------------------------------------------------------------------------------
-- settings.txt (AtF style) and avatars.txt
---------------------------------------------------------------------------------------------
local SETTINGS_PATH = MODDIR .. "settings.txt"
local SETTINGS_DEFAULT = [[
# ItR2 Avatars settings. Saved changes are picked up within two seconds, also while the game runs.
# Lines are key = value. A line starting with # is a comment. The defaults need no editing.

# Which avatar to wear: its After the Fall file name without .navatar (as listed in avatars.txt),
# or auto (your line in avatars.txt, else the first by name). F2 steps to the next one.
avatar = auto

# Your avatar on or off. Off is the plain game on this PC. F3 switches it.
enabled = on

# The small text panel at the top left of the desktop window (on or off). It is never drawn in
# the headset.
overlay = on

# What of your avatar you see when you look down: full (everything but the head) or off.
first_person_body = full

# ---------------------------------------------------------------------------------------------
# Advanced: normally leave these alone.
# ---------------------------------------------------------------------------------------------

# Hide your avatar's head in first person so it does not block the view (on or off).
hide_head = on

# Hold a T-pose (arms straight out at shoulder height) for 1.5 seconds to rebuild your avatar.
tpose_rebind = on

# Size of the whole avatar (1.0 = as made). Advanced: the hands follow your controllers,
# so below about 0.95 the paws no longer sit exactly in your hands. The paws themselves
# are already made smaller (0.8) when the avatars are converted.
scale = 1.0

# Your elbows: natural (they swing out so the wrist stays straight) or game (the game's own, tucked in).
elbows = natural

# Keep the paw exactly on what it holds while you move (on or off).
hand_anchor = on

# The avatar's surface: game (the game's skin shader) or own (plain colour, no skin detail).
material = game

# Share your avatar choice with the other players who have this mod, and show theirs (on or off).
# Needs the mod on the host's PC too: the host passes the choices on.
net = on

# More detail in the session log (on or off).
log_verbose = off

# Log the thumbsticks and what crouch, run and jump do (on or off): for controllers whose
# stick does not work as it should. At most 300 lines a session.
input_log = on

# Ears, tail, hair and the like swing as you move, from the avatar's own VRChat bone
# settings (on or off).
dynamics = on

# Eyes look at the people near you and glance about; the jaw moves while you talk (on or off).
face = on
]]
local S_DEFAULTS = { avatar = "auto", enabled = "on", overlay = "on", first_person_body = "full",
    hide_head = "on", tpose_rebind = "on", net = "on", log_verbose = "off", scale = "1.0", material = "game",
    elbows = "natural", hand_anchor = "on", input_log = "on", dynamics = "on", face = "on" }

local function read_file(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local s = f:read("a"); f:close()
    return s
end

local function parse_kv(text, into)
    for line in (text or ""):gmatch("[^\r\n]+") do
        if not line:match("^%s*#") then
            -- The key is everything before the first "=", so Steam names with spaces work.
            local k, v = line:match("^%s*([^=]-)%s*=%s*(.-)%s*$")
            if k and k ~= "" then into[k] = v end
        end
    end
    return into
end

-- Change one key in settings.txt in place, keeping the comments (F2 and F3 do this).
local settings_text = nil
local function write_setting(key, value)
    local text = read_file(SETTINGS_PATH) or SETTINGS_DEFAULT
    local done = false
    text = text:gsub("([^\r\n]*)", function(line)
        if not done and not line:match("^%s*#") and line:match("^%s*" .. key:gsub("%p", "%%%0") .. "%s*=") then
            done = true
            return key .. " = " .. value
        end
        return line
    end)
    if not done then text = text .. "\n" .. key .. " = " .. value .. "\n" end
    local f = io.open(SETTINGS_PATH, "w")
    if f then f:write(text); f:close() end
    settings_text = text
    S[key] = value
end

local function load_settings()
    local text = read_file(SETTINGS_PATH)
    if not text then
        local f = io.open(SETTINGS_PATH, "w")
        if f then f:write(SETTINGS_DEFAULT); f:close() end
        text = SETTINGS_DEFAULT
        log("settings.txt was missing; wrote the defaults")
    end
    settings_text = text
    local new = {}
    for k, v in pairs(S_DEFAULTS) do new[k] = v end
    parse_kv(text, new)
    for k, v in pairs(new) do new[k] = (k == "avatar") and v or v:lower() end
    return new
end

-- avatars.txt: avatar.<file name> = mesh | anim class | slots, player.<Steam name> = <file name>|none,
-- default = <file name>|none. Each player's avatar is chosen on every PC from this file.
-- avatars.default.txt comes with the mod (since 0.2.5 it brings no avatars); avatars.txt is the
-- player's own, read after it, and no update touches it. Install-Avatar.cmd from the avatar kit
-- adds each installed avatar's avatar.<name> line to it.
local AVATARS_OWN = [[
# ItR2 Avatars: your own lines. No update touches this file. Saved changes are picked up within
# two seconds, also while the game runs. Normally you need nothing here: every player picks
# their own avatar (settings.txt or F2) and the mod shows it to the others.
#
# For players whose choice does not arrive (no mod, or a host without it), and to overrule
# what a player chose, on your PC only (none = the game's own body):
#   player.<Steam name> = <avatar name>
#   force.<Steam name> = <avatar name> or none
#
# Installed avatars: Install-Avatar.cmd (in an avatar made with the ItR2 avatar kit) adds one
# avatar.<name> = ... line per avatar below. Leave those lines alone.
]]
local cfg, PRESETS, PRESET_NAMES = {}, {}, {}
local avatars_text = nil
local function load_avatars()
    avatars_text = read_file(MODDIR .. "avatars.txt")
    if not avatars_text then
        avatars_text = AVATARS_OWN
        local f = io.open(MODDIR .. "avatars.txt", "w")
        if f then f:write(avatars_text); f:close() end
    end
    cfg = parse_kv(read_file(MODDIR .. "avatars.default.txt") or "", {})
    parse_kv(avatars_text, cfg)
    if HARNESS then
        -- Dev harness keys (and test players) override; only in the dev game copy.
        parse_kv(read_file(HARNESS_FILE), cfg)
    end
    PRESETS, PRESET_NAMES = {}, {}
    for k, v in pairs(cfg) do
        local name = k:match("^avatar%.(.+)$")
        if name then
            local mesh, abp, slots = v:match("^%s*(.-)%s*|%s*(.-)%s*|%s*(.-)%s*$")
            if mesh then
                if slots ~= "" and not slots:match("[\\/]") then slots = MODDIR .. "avatars\\" .. slots end
                PRESETS[name] = { name = name, mesh = mesh, abp = abp, slots = slots }
                PRESET_NAMES[#PRESET_NAMES + 1] = name
            end
        end
    end
    table.sort(PRESET_NAMES)
    log("avatars.txt: %d avatars (%s)", #PRESET_NAMES, table.concat(PRESET_NAMES, ", "))
end

S = load_settings()
load_avatars()
log("settings: avatar %s, enabled %s, overlay %s, first_person_body %s, hide_head %s, tpose_rebind %s, log_verbose %s",
    S.avatar, S.enabled, S.overlay, S.first_person_body, S.hide_head, S.tpose_rebind, S.log_verbose)

-- CHOICE_BEGIN (tools/net_test.lua checks this block offline)
-- The avatar name as listed in avatars.txt, whatever its case (nil if not installed here).
local function preset_key(name)
    if not name then return nil end
    if PRESETS[name] then return name end
    local low = name:lower()
    for k in pairs(PRESETS) do if k:lower() == low then return k end end
    return nil
end

-- Network sync state (see the "Network sync" section further down).
local NET = { by_pid = {}, host_seen = false, no_mod = {} }

local function entry(prefix, name)
    if not name then return nil end
    local v = cfg[prefix .. name]
    if v then return v end
    local want = (prefix .. name):lower()
    for k, x in pairs(cfg) do if k:lower() == want then return x end end
    return nil
end

local function player_entry(name)
    if not name then return nil end
    local v = cfg["player." .. name]
    if v then return v end
    local want = ("player." .. name):lower()
    for k, x in pairs(cfg) do if k:lower() == want then return x end end
    return nil
end

-- What a pawn should wear: returns the preset name, or nil with a reason for the panel.
local function choice_for(player_name, is_local, pid)
    if is_local then
        if S.enabled ~= "on" then return nil, "avatar off" end
        local a = S.avatar
        if a == "" or a:lower() == "auto" then
            a = player_entry(player_name)
            if not a or a == "none" then a = PRESET_NAMES[1] end
        end
        if not a then return nil, "no avatar" end
        local k = preset_key(a)
        if not k then return nil, "file missing: " .. a end
        return k
    end
    -- 1. force.<name> in avatars.txt always wins.
    local a, src = entry("force.", player_name), "avatars.txt force"
    -- 2. What the player chose on their own PC (synced over the network).
    local synced = pid and NET.by_pid[pid]
    if not a and synced then
        if synced == "-" then return nil, "avatar off (their choice)", "sync" end
        local k = preset_key(synced)
        if not k then return nil, "file missing: " .. synced .. " (their choice)", "sync" end
        return k, nil, "sync"
    end
    -- 3. player.<name> in avatars.txt, then default.
    if not a then a, src = player_entry(player_name), "avatars.txt" end
    if not a and not player_name then a, src = cfg.unowned, "harness" end -- harness stand-in pawns
    local nomod = pid and NET.no_mod[pid]
    if not a and (cfg.default or "none") == "none" then
        if nomod then return nil, "no mod", "none" end
        return nil, player_name and "not in avatars.txt" or "name not known yet", "none"
    end
    if not a then a, src = cfg.default, "avatars.txt default" end
    if nomod then src = src .. ", no mod" end
    if a == "none" then return nil, "normal body (" .. src .. ")", src end
    local k = preset_key(a)
    if not k then return nil, "file missing: " .. a, src end
    return k, nil, src
end
-- CHOICE_END

---------------------------------------------------------------------------------------------
-- Components of a pawn, without scanning every component in the world
---------------------------------------------------------------------------------------------
local function components_of(actor, class_path)
    local out = {}
    local cls = StaticFindObject(class_path or "/Script/Engine.SceneComponent")
    local arr = valid(cls) and safe(function() return actor:K2_GetComponentsByClass(cls) end)
    -- UE4SS hands a returned TArray back as a Lua table (of objects, or of
    -- wrappers with get()); an out-param TArray has ForEach.
    local function add(e)
        if valid(e) then out[#out + 1] = e
        elseif type(e) == "userdata" or type(e) == "table" then
            local c = safe(function() return e:get() end)
            if valid(c) then out[#out + 1] = c end
        end
    end
    if type(arr) == "table" then
        for _, e in ipairs(arr) do add(e) end
    elseif arr then
        local ok = pcall(function() arr:ForEach(function(_, e) add(e) end) end)
        if not ok then pcall(function() for i = 1, #arr do add(arr[i]) end end) end
    end
    if #out == 0 and not M.comp_warned then
        M.comp_warned = true
        log("components: the pawn's component list came back as %s; falling back to a search", type(arr))
    end
    if #out == 0 then
        -- Slow path (a scan of all components of the class), used once per pawn at most.
        for _, c in ipairs(FindAllOf(class_path and class_path:match("%.(.+)$") or "SceneComponent") or {}) do
            if safe(function() return c:GetOwner() == actor end) then out[#out + 1] = c end
        end
    end
    return out
end
local comp_cache = {} -- actor full name -> its scene components (looked up once)
local function comp_named(actor, name)
    if name == "CharacterMesh0" then
        local m = safe(function() return actor.Mesh end)
        if valid(m) then return m end
    end
    local key = actor:GetFullName()
    if not comp_cache[key] then comp_cache[key] = components_of(actor) end
    for _, c in ipairs(comp_cache[key]) do
        -- A cached component can be gone while a pawn of the same name exists (a new level,
        -- a respawn): then the actor is looked up again.
        if not valid(c) then comp_cache[key] = nil; return comp_named(actor, name) end
        if fname(c) == name then return c end
    end
    for _, c in ipairs(components_of(actor, "/Script/Engine.ActorComponent")) do
        if fname(c) == name then return c end
    end
    return nil
end

---------------------------------------------------------------------------------------------
-- Materials: our cooked materials do not load in the game (stock-engine shaders),
-- so the avatar wears dynamic instances of a game material compiled for skinned
-- meshes, with our cooked textures in it.
---------------------------------------------------------------------------------------------
local function read_slots(path)
    local out = { mode = {} }
    local text = path and read_file(path)
    for line in (text or ""):gmatch("[^\r\n]+") do
        local i, tex, mode = line:match("^(%d+)%s+%S+%s+(%S+)%s*(%S*)")
        if i then
            out[tonumber(i)] = tex ~= "-" and tex or nil
            out.mode[tonumber(i)] = mode ~= "" and mode or "OPAQUE"
        end
    end
    return out
end

local function dress(skc, preset)
    if S.material == "own" then return end -- the avatar's own cooked materials (no game skin shader)
    local gm = get_asset(cfg.gamemat or "/Game/ITR2/Art/Characters/Player/Body/Body_01/Material/BaseMaterial.BaseMaterial")
    if not valid(gm) then log("dress: the game material was not found"); return end
    local slots = read_slots(preset.slots)
    local kml = StaticFindObject("/Script/Engine.Default__KismetMaterialLibrary")
    local flat = get_asset("/Engine/EngineMaterials/DefaultNormal.DefaultNormal")
    local white = get_asset("/Engine/EngineResources/WhiteSquareTexture.WhiteSquareTexture")
    -- Slot modes (4th column of the slots file, from tools/slots_alpha.py): BLEND slots
    -- (glass, eye lenses) would cover what is under them if drawn opaque, so they are
    -- hidden. MASK slots can use the game's masked hair master (mask=1), but it ignores
    -- the texture's colour, so by default they are drawn opaque.
    local hair = cfg.mask == "1" and get_asset("/Game/ITR2/Art/Characters/Player/Body/Body_01/Material/HairMaterial2.HairMaterial2")
    local invis = get_asset("/Game/ITR2/Art/Characters/Pyotr/Materials/InvisMaterial.InvisMaterial")
    local n = safe(function() return skc:GetNumMaterials() end) or 0
    local loaded = 0
    for i = 0, n - 1 do
        local tex = slots[i] and get_asset(slots[i]) or nil
        local mode = slots.mode[i] or "OPAQUE"
        if mode == "BLEND" and valid(invis) then
            skc:SetMaterial(i, invis)
        elseif mode == "MASK" and hair and valid(hair) and valid(tex) then
            local mid = kml:CreateDynamicMaterialInstance(skc, hair, FName("ItR2AvatarMask_" .. i), 0)
            if valid(mid) then mid:SetTextureParameterValue(FName("HairTextures"), tex); skc:SetMaterial(i, mid); loaded = loaded + 1 end
        else
            local mid = kml:CreateDynamicMaterialInstance(skc, gm, FName("ItR2Avatar_" .. i), 0)
            if valid(mid) then
                if valid(tex) then mid:SetTextureParameterValue(FName("Color"), tex); loaded = loaded + 1
                elseif valid(white) then mid:SetTextureParameterValue(FName("Color"), white) end -- untextured: plain white
                if valid(flat) then mid:SetTextureParameterValue(FName("Normal"), flat) end
                skc:SetMaterial(i, mid)
            end
        end
    end
    vlog("dress %s: %d slots, %d textures", tostring(fname(skc)), n, loaded)
end

---------------------------------------------------------------------------------------------
-- Wearing and taking off
---------------------------------------------------------------------------------------------
APPLIED = {}          -- pawn full name -> record (global: the harness reads it)
local EVENTS = {}     -- the last few things that happened, for status.md
local function event(fmt, ...)
    local s = stamp() .. " " .. string.format(fmt, ...)
    table.insert(EVENTS, 1, s)
    while #EVENTS > 12 do table.remove(EVENTS) end
    log("%s", string.format(fmt, ...))
end

-- The game's watch (bracelet, compass and ash screen) is three material sections of the
-- Gloves mesh. With an avatar the Gloves stay drawn with only the glove sections hidden,
-- so the watch stays on the wrist (the paw is where the glove was). Hiding the whole mesh
-- hid the watch too: the user never saw it (2026-12-17).
local function glove_signature(c)
    local names = {}
    for i = 0, (safe(function() return c:GetNumMaterials() end) or 0) - 1 do
        names[#names + 1] = fname(safe(function() return c:GetMaterial(i) end)) or ""
    end
    return names, table.concat(names, "|") .. "|" .. tostring(fname(safe(function() return c.SkeletalMeshAsset end)))
end

local function glove_sections(c, show)
    local mats = {}
    local names = glove_signature(c)
    for i, m in ipairs(names) do
        -- without the explorer suit the hands are bare: one section, Mi_Male_Body_Casual_Arm_01_a
        if m:find("Gloves", 1, true) or m:find("_Arm_", 1, true) then mats[#mats + 1] = i - 1 end
    end
    local lods = safe(function() return c:GetNumLODs() end) or 1
    for lod = 0, math.max(lods, 1) - 1 do
        for sec = 0, 15 do
            for _, mi in ipairs(mats) do safe(function() c:ShowMaterialSection(mi, sec, show, lod) end) end
        end
    end
    return #mats
end

local function set_body_drawn(rec, drawn)
    for _, e in ipairs(rec.stock or {}) do
        if valid(e.c) and e.gloves and S.watch ~= "off" then
            -- the watch stays: only the glove sections come and go
            local n = glove_sections(e.c, drawn)
            rec.glove_sig = (not drawn) and select(2, glove_signature(e.c)) or nil
            rec.glove_n = n
            if not drawn and not rec.watch_logged then rec.watch_logged = true; log("watch kept on the wrist (%d glove sections hidden)", n) end
            e.c:SetCastShadow(drawn and e.shadow or false)
        elseif valid(e.c) then
            if drawn then
                e.c:SetRenderInMainPass(e.main); e.c:SetRenderInDepthPass(e.depth); e.c:SetCastShadow(e.shadow)
            else
                e.c:SetRenderInMainPass(false); e.c:SetRenderInDepthPass(false); e.c:SetCastShadow(false)
            end
        end
    end
end

-- Show the avatar (and hide the game body) or the reverse. The owner-only copy
-- follows the avatar, unless first_person_body = off.
-- The wrist watch (the game's bracelet) is a skinned mesh that follows the game
-- body's bones, and it keeps doing so with an avatar: the avatar's hands are put
-- where the game's are, so the watch is on the paw's wrist. (It used to follow the
-- avatar by bone name, but the avatar lacks most of its 162 bones and the watch was
-- drawn at the world origin: the user never saw it, 2026-12-16.)
local function watch_follow(rec, on)
    local br = safe(function() return rec.pawn.BPC_PlayerBracelet.BraceletMesh end)
    if not valid(br) then return end
    local body = comp_named(rec.pawn, "CharacterMesh0")
    local leader = body
    if valid(leader) then
        safe(function() br:SetLeaderPoseComponent(leader, true, false) end)
        rec.watch = on and br or nil
    end
end

-- The round patch on the right upper arm is a loose mesh on the game body's jacket sleeve. On an
-- avatar's thinner arm and narrower shoulder it hung in the air, so it moves to the avatar's own arm
-- (and back when the avatar comes off). The knife and pouch are real holsters and stay put.
local PATCH_IN = 1.0 -- how far out, against the jacket's (0.85 sank its middle into Rex's arm)
local function patch_follow(rec, on)
    local st = comp_named(rec.pawn, "Stripe_R")
    if not valid(st) or not valid(rec.body) then return end
    local sock = FName("Stripe_Socket_R")
    if not on then
        if not rec.patch then return end
        st:K2_AttachToComponent(rec.body, sock, 2, 2, 1, false)
        rec.patch = nil
        return
    end
    local kml = StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
    local bn = FName("upperarm_twist_01_r")
    if not rec.comp:DoesSocketExist(bn) then bn = FName("upperarm_r") end
    local t = kml:MakeRelativeTransform(rec.body:GetSocketTransform(sock, 0), rec.body:GetSocketTransform(bn, 0))
    local l, q = t.Translation, kml:Quat_Rotator(t.Rotation)
    if not st:K2_AttachToComponent(rec.comp, bn, 2, 2, 1, false) then return end
    -- The bone's X runs along the arm; Y and Z are the way out to the sleeve.
    st:K2_SetRelativeLocationAndRotation({ X = l.X, Y = l.Y * PATCH_IN, Z = l.Z * PATCH_IN }, { Pitch = q.Pitch, Yaw = q.Yaw, Roll = q.Roll }, false, {}, true)
    rec.patch = true
end

-- Things worn on the head hang on scene components the game attaches to the VR camera:
-- the helmet on HeadSlotSocket, a cigarette on MouthSlotSocket. On another player's
-- avatar, whose head is 6 cm lower and turns a little differently, the helmet slid
-- around and the cigarette sat inside the muzzle (the user, 2026-12-17). For other
-- players each slot goes on an avatar bone: the helmet on Head, keeping its offset and
-- turn from the game's head; the mouth on the tongue's tip (just inside the mouth),
-- turned as the game's mouth slot is. Your own stay on your camera, so you reach for
-- them where your head really is.
local SLOTS = {
    { key = "helmet", field = "HeadSlotSocket", bones = { "Head" } },
    -- tip: from the bone, cm forward, up and to the side in the slot's frame, then pitched
    -- (degrees). Tongue3 is deep in a muzzle: a cigarette there was hidden inside it; the
    -- user marked where it belongs, at the lower lip toward the corner, angled down, and
    -- then said it should start inside the muzzle (2026-12-17): eight placements were
    -- photographed; this one has the filter inside and the cigarette leaving at the lip.
    { key = "mouth", field = "MouthSlotSocket", bones = { "Tongue3", "Tongue2", "Tongue1", "Jaw" }, tip = { 0, -1.5, 1.5, -15 } },
}

local function slot_bone(rec, sl)
    for _, b in ipairs(sl.bones) do
        if rec.comp:DoesSocketExist(FName(b)) then return b end
    end
end

local function slot_follow(rec, on)
    rec.slots = rec.slots or {}
    for _, sl in ipairs(SLOTS) do
        local ok, e = pcall(function()
            local hs = safe(function() return rec.pawn[sl.field] end)
            if not valid(hs) then return end
            local st = rec.slots[sl.key]
            if not on then
                if not st then return end
                hs:K2_AttachToComponent(st.parent, FName("None"), 0, 0, 0, false)
                hs:K2_SetRelativeTransform(st.rel, false, {}, true)
                rec.slots[sl.key] = nil
                return
            end
            if st or (rec.is_local and cfg[sl.key .. "_local"] ~= "1") or not valid(rec.comp) or not valid(rec.body) then return end
            local bn = slot_bone(rec, sl)
            if not bn then vlog("%s slot: the avatar has none of %s", sl.key, table.concat(sl.bones, ", ")); return end
            local parent = hs:GetAttachParent()
            if not valid(parent) then return end
            local kml = StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
            local g = rec.body:GetSocketTransform(FName("head"), 0)
            local a = rec.comp:GetSocketTransform(FName("Head"), 0)
            local rel_g = kml:MakeRelativeTransform(hs:K2_GetComponentToWorld(), g)
            -- the game's head as it would be on the avatar: its turn, the avatar's head position
            local g_on_a = { Rotation = g.Rotation, Translation = a.Translation, Scale3D = { X = 1, Y = 1, Z = 1 } }
            local w = kml:ComposeTransforms(rel_g, g_on_a)
            local bt = rec.comp:GetSocketTransform(FName(bn), 0)
            if sl.tip then -- on the bone, moved in the slot's own frame, then pitched
                local o = {}
                for i, k in ipairs({ "forward", "up", "side", "pitch" }) do o[i] = tonumber(cfg[sl.key .. "_" .. k] or "") or sl.tip[i] end
                local fw = kml:TransformDirection(w, { X = 1, Y = 0, Z = 0 })
                local sd = kml:TransformDirection(w, { X = 0, Y = 1, Z = 0 })
                local zx = kml:TransformDirection(w, { X = 0, Y = 0, Z = 1 })
                -- the mouth slot's Z points down on the game body (measured): "up" is whichever
                -- way of it points up in the world
                local up = zx.Z >= 0 and zx or { X = -zx.X, Y = -zx.Y, Z = -zx.Z }
                local p = bt.Translation
                -- droop: forward turned toward down by the angle, Z with it
                local a = math.rad(-o[4])
                local c, sn = math.cos(a), math.sin(a)
                local nx = { X = fw.X * c - up.X * sn, Y = fw.Y * c - up.Y * sn, Z = fw.Z * c - up.Z * sn }
                local nu = { X = up.X * c + fw.X * sn, Y = up.Y * c + fw.Y * sn, Z = up.Z * c + fw.Z * sn }
                local nz = zx.Z >= 0 and nu or { X = -nu.X, Y = -nu.Y, Z = -nu.Z }
                local rot = kml:Conv_RotatorToQuaternion(kml:MakeRotFromXZ(nx, nz))
                w = { Rotation = rot, Scale3D = w.Scale3D, Translation = {
                    X = p.X + fw.X * o[1] + up.X * o[2] + sd.X * o[3],
                    Y = p.Y + fw.Y * o[1] + up.Y * o[2] + sd.Y * o[3],
                    Z = p.Z + fw.Z * o[1] + up.Z * o[2] + sd.Z * o[3] } }
            end
            local rel = kml:MakeRelativeTransform(w, bt)
            rec.slots[sl.key] = { parent = parent, rel = hs:GetRelativeTransform(), rel_a = rel, bone = bn, fixes = 0 }
            if not hs:K2_AttachToComponent(rec.comp, FName(bn), 2, 2, 2, false) then rec.slots[sl.key] = nil; return end
            hs:K2_SetRelativeTransform(rel, false, {}, true)
            vlog("%s slot of %s on the avatar's %s", sl.key, rec.player or "a player", bn)
        end)
        if not ok then log("%s slot: %s", sl.key, tostring(e)) end
    end
end

-- The helmet: in BPC_Head_Slot, or since the game's 1.3 (that slot is gone) whatever hangs on
-- Head_Slot_Parent.
local function worn_helmet(pawn)
    local slot = safe(function() return pawn.BPC_Head_Slot end)
    if valid(slot) then return safe(function() return slot.HolsteredActor end) end
    local hp = safe(function() return pawn.Head_Slot_Parent end)
    if not valid(hp) or hp:GetNumChildrenComponents() < 1 then return nil end
    local c = hp:GetChildComponent(0)
    local a = valid(c) and c:GetOwner() or nil
    return valid(a) and a:GetAddress() ~= pawn:GetAddress() and a or nil
end

-- Per frame: the game (replication, or an item going on or off) can put a slot back on
-- the camera; then the helmet moved with the camera again, most when turning around
-- (the user, 2026-12-17, after the first fix). It is put back on the avatar's bone, and
-- the first times are logged with where it was. Every 2 s the helmet itself is measured
-- against the avatar's head; drift over 1.5 cm or 4 degrees is logged (once a minute).
local function slots_keep(rec, frame)
    if not rec.slots or not rec.shown or not valid(rec.comp) then return end
    for _, sl in ipairs(SLOTS) do
        local st = rec.slots[sl.key]
        local hs = st and safe(function() return rec.pawn[sl.field] end)
        if valid(hs) then
            -- Whether it still hangs on the avatar is asked every frame, on which bone (a text) ten
            -- times less often: the game takes it back by hanging it on its own mesh.
            local par = hs:GetAttachParent()
            local ours = valid(par) and par:GetAddress() == rec.comp:GetAddress()
            local sock = (not ours or frame % 10 == 0) and safe(function() return hs:GetAttachSocketName():ToString() end) or st.bone
            if not (ours and sock == st.bone) then
                st.fixes = st.fixes + 1
                if st.fixes <= 5 or st.fixes % 100 == 0 then
                    log("%s slot of %s was moved to %s (%s), back on the avatar's %s (%d times)", sl.key, rec.player or "a player",
                        tostring(fname(par)), tostring(sock), st.bone, st.fixes)
                end
                if valid(par) then st.parent = par end
                if hs:K2_AttachToComponent(rec.comp, FName(st.bone), 2, 2, 2, false) then
                    hs:K2_SetRelativeTransform(st.rel_a, false, {}, true)
                end
            end
        end
    end
    local h = rec.slots.helmet
    if not h or frame % 60 ~= 0 then return end
    local item = worn_helmet(rec.pawn)
    if not valid(item) then h.item = nil; return end
    local kml = StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
    local r = kml:MakeRelativeTransform(item:GetTransform(), rec.comp:GetSocketTransform(FName("Head"), 0))
    local t, q = r.Translation, kml:Quat_Rotator(r.Rotation)
    if not h.item or h.item.name ~= fname(item) then
        h.item = { name = fname(item), t = t, q = { q.Pitch, q.Yaw, q.Roll }, logged = -1e9 }
        return
    end
    local d = math.sqrt((t.X - h.item.t.X) ^ 2 + (t.Y - h.item.t.Y) ^ 2 + (t.Z - h.item.t.Z) ^ 2)
    local ang = 0
    for i, v in ipairs({ q.Pitch, q.Yaw, q.Roll }) do ang = math.max(ang, math.abs((v - h.item.q[i] + 180) % 360 - 180)) end
    if (d > 1.5 or ang > 4) and frame - h.item.logged > 3600 then
        h.item.logged = frame
        log("helmet of %s drifted %.1f cm, %.0f deg on the avatar's head (slot fixed %d times)", rec.player or "a player", d, ang, h.fixes)
    end
end

-- After a level loads the game sets up the gloves' materials (and so their sections) after the
-- avatar is on: the gloves were found with no glove sections yet and stayed visible until F3
-- was pressed twice (the user, 2026-12-17). Checked every two seconds: when the materials
-- changed, or none were found, the glove sections are hidden again.
local function gloves_recheck(rec)
    if not rec.shown or S.watch == "off" then return end
    for _, e in ipairs(rec.stock or {}) do
        if e.gloves and valid(e.c) then
            local _, sig = glove_signature(e.c)
            if sig ~= rec.glove_sig or (rec.glove_n or 0) == 0 then
                rec.glove_n = glove_sections(e.c, false)
                rec.glove_sig = sig
                log("gloves changed: %d glove sections hidden again", rec.glove_n)
            end
        end
    end
end
M.gloves_recheck = gloves_recheck
M.slot_follow = function(rec, on) slot_follow(rec, on) end
M.set_cfg = function(k, v) cfg[k] = v end

local function show(rec, on)
    rec.shown = on
    if not on then local ok, e = pcall(patch_follow, rec, false); if not ok then vlog("arm patch: %s", tostring(e)) end end
    if valid(rec.comp) then rec.comp:SetVisibility(on, true) end
    if valid(rec.fp) then rec.fp:SetVisibility(on and S.first_person_body ~= "off", true) end
    set_body_drawn(rec, not on)
    if S.watch_follow ~= "off" then watch_follow(rec, on) end
    if on then local ok, e = pcall(patch_follow, rec, true); if not ok then log("arm patch: %s", tostring(e)) end end
    slot_follow(rec, on and S.helmet_follow ~= "off")
end

local function take_off(key, why)
    local rec = APPLIED[key]
    APPLIED[key] = nil
    if not rec or rec.none then return end
    show(rec, false)
    if rec.arms_class and valid(rec.body) then safe(function() rec.body:SetOverridePostProcessAnimBP(nil, true) end) end
    for _, c in ipairs({ rec.comp, rec.fp }) do
        if valid(c) then safe(function() c:K2_DestroyComponent(c) end) end
    end
    vlog("took off %s from %s (%s)", tostring(rec.preset), key, why or "")
end

local function apply(p, is_local, player_name)
    local key = p:GetFullName()
    if APPLIED[key] then return APPLIED[key] end
    local pid = (not is_local) and M.pawn_pid(p) or nil
    local choice, reason, src = choice_for(player_name, is_local, pid)
    local base = { pawn = p, is_local = is_local, player = player_name, why = reason, pid = pid, src = src }
    if not choice then APPLIED[key] = setmetatable({ none = true }, { __index = base }); return nil end
    local preset = PRESETS[choice]
    local b = comp_named(p, "CharacterMesh0")
    local av = get_asset(preset.mesh)
    if not valid(b) or not valid(av) then
        APPLIED[key] = setmetatable({ none = true, why = "file missing: " .. choice }, { __index = base })
        event("%s: avatar %s could not be loaded (body %s, mesh %s)", player_name or "a player", choice, tostring(valid(b)), tostring(valid(av)))
        return nil
    end
    local cls = preset.abp ~= "" and StaticFindObject(preset.abp) or nil
    if preset.abp ~= "" and not valid(cls) then
        get_asset((preset.abp:gsub("_C$", "")))
        cls = StaticFindObject(preset.abp)
    end
    local ident = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = 0, Y = 0, Z = 0 }, Scale3D = { X = 1, Y = 1, Z = 1 } }
    local scale = tonumber(S.scale) or 1.0
    if scale < 0.8 or scale > 1.2 then scale = 1.0 end
    local function make(leader)
        local c = p:AddComponentByClass(StaticFindObject("/Script/Engine.SkeletalMeshComponent"), true, ident, false)
        c:SetVisibility(false, true) -- shown once it follows the body (no bind pose flash)
        c:K2_AttachToComponent(b, FName("None"), 2, 2, 2, false) -- SnapToTarget
        c:SetSkeletalMeshAsset(av)
        if scale ~= 1.0 then c:SetRelativeScale3D({ X = scale, Y = scale, Z = scale }) end
        dress(c, preset)
        if leader then
            -- The first-person copy follows the avatar: one retarget per player, not two.
            c:SetLeaderPoseComponent(leader, true, false)
            return c
        end
        c.VisibilityBasedAnimTickOption = 0 -- AlwaysTickPoseAndRefreshBones
        if valid(cls) then
            -- Retarget Pose From Mesh, source = attach parent: the avatar keeps its own bone lengths.
            c:SetAnimInstanceClass(cls)
        else
            c:SetLeaderPoseComponent(b, true, false)
        end
        return c
    end
    local rec = setmetatable({ body = b, comp = make(), preset = choice, scale = scale, shown = false, born = os.clock(), checks = 0 }, { __index = base })
    if is_local then
        -- A mesh that copies another's pose (leader pose) ignores its own hidden bones, so the
        -- head only goes away on a copy that runs the retarget itself.
        rec.fp = make(S.hide_head == "off" and rec.comp or nil)
        rec.comp:SetOwnerNoSee(true)
        rec.fp:SetOnlyOwnerSee(true)
        rec.fp:SetCastShadow(false)
        if S.hide_head ~= "off" then safe(function() rec.fp:HideBoneByName(FName(cfg.head_bone or "Head"), 0) end) end
    end
    -- The arm pass on the hidden body itself (see "Elbows").
    local arms = "/Game/Mods/ItR2Avatars/Shared/ABP_BodyArms.ABP_BodyArms"
    local acls = StaticFindObject(arms .. "_C")
    if not valid(acls) then get_asset(arms); acls = StaticFindObject(arms .. "_C") end
    if valid(acls) and safe(function() b:SetOverridePostProcessAnimBP(acls, true); return true end) then rec.arms_class = acls
    else log("the body's arm pass did not load; only the avatar's own arms are adjusted") end
    -- The game body keeps animating while it is not drawn (the avatar copies its pose).
    b.VisibilityBasedAnimTickOption = 0
    rec.stock = {}
    local gl = comp_named(p, "Gloves")
    for _, c in ipairs({ b, comp_named(p, "HeadMesh"), gl }) do
        if valid(c) then
            rec.stock[#rec.stock + 1] = { c = c, main = c.bRenderInMainPass ~= false, depth = c.bRenderInDepthPass ~= false, shadow = c.CastShadow ~= false, gloves = c == gl }
        end
    end
    APPLIED[key] = rec
    event("%s (%s) wears %s%s", player_name or "unnamed pawn", is_local and "you" or "other player", choice, src and src ~= "" and (" (" .. src .. ")") or "")
    return rec
end

---------------------------------------------------------------------------------------------
-- Elbows. The game's arm solver pins them to the ribs, so a hand held close to the chest
-- bends hard at the wrist. The avatar's anim blueprint re-bends each arm about the line
-- from shoulder to hand toward a pole written here every frame: the After the Fall mod's
-- rule, down, out and a little back, pulled opposite to where the fingers point, so the
-- forearm comes in behind the hand. The hands do not move.
---------------------------------------------------------------------------------------------
-- out 0.6 -> 1.2 (2026-12-17, the user asked to drive the elbows more): the wrist bends less
-- in 11 of 16 test poses (3 to 9 degrees), the elbows sit 3 to 12 cm further out.
local ELBOW = { out = 1.2, back = 0.4, hand = 1.0, rate = 20 }
M.ELBOW = ELBOW -- the harness tries other values
local function elbow_side(rec, c, o, ax, sd, dt) -- c: the body or the avatar
    local function at(bn)
        local p = c:GetSocketLocation(FN(bn .. sd))
        local sc = c == rec.body and 1.0 or rec.scale or 1.0
        local x, y, z = (p.X - o.X) / sc, (p.Y - o.Y) / sc, (p.Z - o.Z) / sc
        return { x * ax[1].X + y * ax[1].Y + z * ax[1].Z, x * ax[2].X + y * ax[2].Y + z * ax[2].Z, x * ax[3].X + y * ax[3].Y + z * ax[3].Z }
    end
    -- In the mesh's own space: +Y is forward, +Z up, the left side is +X.
    local s, h, m = at("upperarm_"), at("hand_"), at("middle_01_")
    local f = { m[1] - h[1], m[2] - h[2], m[3] - h[3] }
    local fl = math.sqrt(f[1] ^ 2 + f[2] ^ 2 + f[3] ^ 2)
    local n = { h[1] - s[1], h[2] - s[2], h[3] - s[3] }
    local nl = math.sqrt(n[1] ^ 2 + n[2] ^ 2 + n[3] ^ 2)
    if fl < 0.1 or nl < 1 then return nil end
    local side = sd == "l" and 1 or -1
    -- Less outward pull the higher the hands: aiming (hands near shoulder height) the full
    -- pull lifted the elbows too high (the user, 2026-12-17). Full below
    -- about half an arm's drop, 70 % at shoulder height and above.
    local drop = math.max(0, math.min(1, -n[3] / nl / 0.5))
    local out = ELBOW.out * (0.7 + 0.3 * drop)
    local w = { side * out - ELBOW.hand * f[1] / fl, -ELBOW.back - ELBOW.hand * f[2] / fl, -1 - ELBOW.hand * f[3] / fl }
    local d = (w[1] * n[1] + w[2] * n[2] + w[3] * n[3]) / (nl * nl)
    for i = 1, 3 do w[i] = w[i] - d * n[i] end
    local wl = math.sqrt(w[1] ^ 2 + w[2] ^ 2 + w[3] ^ 2)
    local last = rec["pole_" .. sd]
    if wl < 0.15 then
        if not last then return nil end -- the rule points along the arm: keep the last direction
        w = last
    else
        for i = 1, 3 do w[i] = w[i] / wl end
        if last then
            local k = 1 - math.exp(-ELBOW.rate * dt)
            for i = 1, 3 do w[i] = last[i] + (w[i] - last[i]) * k end
        end
    end
    rec["pole_" .. sd] = w
    return { X = s[1] + n[1] / 2 + w[1] * 60, Y = s[2] + n[2] / 2 + w[2] * 60, Z = s[3] + n[3] / 2 + w[3] * 60 }
end

-- The hand on the gun. A gripped item hangs on a physics hand (PhysicsHandLeft/Right) that
-- the hidden body, and so the avatar, only follows: while you walk the body's hand trails it
-- by about a frame of movement (1.3 cm at 2.7 m/s, measured 2026-12-13), and the paw swims
-- on the grip. Returns the offset, in the mesh's space, that puts the avatar's hand on it.
local HAND_OFFSET_MAX = 8 -- cm; further off, the arm cannot follow (a hand stuck behind a wall)
local function hand_offset(rec, c, ax, sd)
    local ph = rec.pawn[sd == "l" and "PhysicsHandLeft" or "PhysicsHandRight"]
    if not valid(ph) then return nil end
    local bn = FN("hand_" .. sd)
    local p, q = ph:GetSocketLocation(bn), c:GetSocketLocation(bn)
    local sc = rec.scale or 1.0
    local x, y, z = (p.X - q.X) / sc, (p.Y - q.Y) / sc, (p.Z - q.Z) / sc
    local was = rec["offset_" .. sd] or { X = 0, Y = 0, Z = 0 } -- already in q
    local o = { X = x * ax[1].X + y * ax[1].Y + z * ax[1].Z + was.X, Y = x * ax[2].X + y * ax[2].Y + z * ax[2].Z + was.Y,
        Z = x * ax[3].X + y * ax[3].Y + z * ax[3].Z + was.Z }
    local len = math.sqrt(o.X ^ 2 + o.Y ^ 2 + o.Z ^ 2)
    if len ~= len then o = { X = 0, Y = 0, Z = 0 }
    elseif len > HAND_OFFSET_MAX then
        -- Let go gradually: full at the limit, nothing at twice the limit.
        local k = math.max(0, 2 - len / HAND_OFFSET_MAX) * HAND_OFFSET_MAX / len
        o = { X = o.X * k, Y = o.Y * k, Z = o.Z * k }
    end
    rec["offset_" .. sd] = o
    return o
end

---------------------------------------------------------------------------------------------
-- Legs. For a shorter (or taller) body height setting the game scales its body's legs
-- (ABP_Main LegsScale, 0.958 at 186 cm, 0.685 at 160). The avatar's legs did not change, so
-- they folded up to reach the game's feet: knees 40 degrees more bent and the chest pushed
-- forward (a friend at a short setting, 2026-12-17). The avatar's legs are scaled the same
-- way now, relative to the scale its fit was tuned at, and each leg is re-solved to where the
-- retarget had put its foot (the game's ankle plus a small offset measured while unscaled).
---------------------------------------------------------------------------------------------
local LEG_REF = 0.958 -- the game's leg scale at which rootlift was tuned (body height 186)
local function legs(rec, c, o, ax, insts)
    rec.leg_tick = (rec.leg_tick or 0) + 1
    if rec.leg_tick % 30 == 1 then
        local ai = safe(function() return rec.body:GetAnimInstance() end)
        local v = valid(ai) and safe(function() return ai.LegsScale.X end)
        rec.leg_k = (v and v > 0.3 and v < 2) and math.max(0.6, math.min(1.2, v / LEG_REF)) or 1.0
    end
    local k = rec.leg_k or 1.0
    local sc = rec.scale or 1.0
    local function local_pos(p)
        local x, y, z = (p.X - o.X) / sc, (p.Y - o.Y) / sc, (p.Z - o.Z) / sc
        return { X = x * ax[1].X + y * ax[1].Y + z * ax[1].Z, Y = x * ax[2].X + y * ax[2].Y + z * ax[2].Z, Z = x * ax[3].X + y * ax[3].Y + z * ax[3].Z }
    end
    local on = math.abs(k - 1) > 0.015 and S.legs ~= "off"
    rec.foot_d = rec.foot_d or { n = 0 }
    local fd = rec.foot_d
    local t = {}
    for _, sd in ipairs({ "l", "r" }) do
        local g = local_pos(rec.body:GetSocketLocation(FN("foot_" .. sd)))
        if not rec.legs_on then
            -- unscaled: where the retarget puts the avatar's ankle against the game's
            local a = local_pos(c:GetSocketLocation(FN("foot_" .. sd)))
            local d = fd[sd] or { X = 0, Y = 0, Z = 0 }
            local w = 1 / math.min(fd.n + 1, 20)
            fd[sd] = { X = d.X + (a.X - g.X - d.X) * w, Y = d.Y + (a.Y - g.Y - d.Y) * w, Z = d.Z + (a.Z - g.Z - d.Z) * w }
        end
        local d = fd[sd] or { X = 0, Y = 0, Z = 0 }
        t[sd] = { X = g.X + d.X, Y = g.Y + d.Y, Z = g.Z + d.Z }
    end
    if not rec.legs_on then fd.n = fd.n + 1 end
    local ready = fd.n >= 10
    if on and ready and not rec.legs_on then
        rec.legs_on = true
        log("legs: the game's are scaled %.3f, the avatar's %.3f (feet %.1f/%.1f cm off the game's ankles)", k * LEG_REF, k,
            math.sqrt(fd.l.X ^ 2 + fd.l.Y ^ 2 + fd.l.Z ^ 2), math.sqrt(fd.r.X ^ 2 + fd.r.Y ^ 2 + fd.r.Z ^ 2))
    elseif not on and rec.legs_on then
        rec.legs_on = false
        log("legs: back to unscaled")
    end
    for _, inst in ipairs(insts) do
        if rec.legs_on then
            inst.LegScale = { X = k, Y = k, Z = k }
            inst.FootScale = { X = 1 / k, Y = 1 / k, Z = 1 / k }
            inst.FootTargetL = t.l; inst.FootTargetR = t.r
            inst.LegAlpha = 1.0
        else
            inst.LegAlpha = 0.0
        end
    end
end

---------------------------------------------------------------------------------------------
-- Face without tracking hardware: the eyes look at the people near (other players, and on
-- their avatars, you), else glance about; the jaw moves while the player talks. Turned
-- through the blueprint's Turn_Jaw / Turn_Eye_L / Turn_Eye_R (component space, added to the
-- pose). Blendshapes cannot show: the game's skin material is not built for morph targets.
-- Voice: whether the player is talking (the game's voice chat sends or relays their voice).
---------------------------------------------------------------------------------------------
local FACE = { mic_t = {}, owners = {}, owners_at = -1e9, logged = 0 }

-- Microphone address -> the full name of the pawn it belongs to, looked up every 3 s.
local function mic_owners(now)
    if now - FACE.owners_at < 3 then return end
    FACE.owners_at, FACE.owners = now, {}
    for _, m in ipairs(safe(function() return FindAllOf("MicrophoneSpeakComponent") end) or {}) do
        if valid(m) then
            local o = safe(function() return m:GetOwner() end)
            local pawn = valid(o) and (safe(function() return o:K2_GetPawn() end) or o) or nil
            if valid(pawn) then FACE.owners[m:GetAddress()] = pawn:GetFullName() end
        end
    end
end
local JAW_DEG = tonumber(cfg and cfg.jaw_deg or nil) or 16   -- fully open
local JAW_SIGN = 1
local EYE_YAW, EYE_PITCH = 28, 18                           -- how far eyes turn from the face

local function v3(x, y, z) return { X = x, Y = y, Z = z } end
local function fsub(a, b) return v3(a.X - b.X, a.Y - b.Y, a.Z - b.Z) end
local function fdot(a, b) return a.X * b.X + a.Y * b.Y + a.Z * b.Z end
local function flen(a) return math.sqrt(fdot(a, a)) end

local function face_hooks(now)
    -- The voice classes load with voice chat, which can be after the level: retried every 10 s,
    -- a dozen times. No volume is reachable (MicrophoneVolumeReceived is only a delegate), so
    -- talking is known from voice being sent (yours) or relayed to this PC (the others').
    if (FACE.tx_hook and FACE.relay_hook) or now < (FACE.hook_retry or 0) or (FACE.hook_tries or 0) >= 12 then return end
    FACE.hook_retry, FACE.hook_tries = now + 10, (FACE.hook_tries or 0) + 1
    local base = "/Script/IntoTheRadius2.MicrophoneSpeakComponent:"
    if not FACE.tx_hook then
        -- The hooks only note the microphone's address and the time: the game crashed inside
        -- UE4SS going through the fog to a new level with face on (2026-12-17, 19:56), and
        -- a hook calling into objects being torn down is the likeliest cause. Which pawn a
        -- microphone belongs to is found in the frame code (mic_owners).
        FACE.tx_hook = pcall(RegisterHook, base .. "Server_TransmitVoiceData", function(self)
            if S.face == "off" then return end
            local ok, a = pcall(function() return self:get():GetAddress() end)
            if ok and a and a ~= 0 then FACE.mic_t[a] = os.clock() end
        end)
    end
    if not FACE.relay_hook then
        FACE.relay_hook = pcall(RegisterHook, base .. "Client_ReceiveVoiceFromServer", function(self, src)
            if S.face == "off" then return end
            local ok, a = pcall(function() local m = src:get(); return valid(m) and m:GetAddress() end)
            if ok and a and a ~= 0 then FACE.mic_t[a] = os.clock() end
        end)
    end
    if FACE.tx_hook and FACE.relay_hook then log("face: voice hooks in (try %d)", FACE.hook_tries)
    elseif FACE.hook_tries == 12 then log("face: voice hooks not found after 12 tries (sent %s, relayed %s); the jaw stays shut", tostring(FACE.tx_hook), tostring(FACE.relay_hook)) end
end

-- How open the jaw should be now (0..1) for this player.
local function jaw_target(rec, now)
    if cfg and cfg.jaw_open then return tonumber(cfg.jaw_open) or 0 end -- the harness sets it
    mic_owners(now)
    local me, at = rec.pawn:GetFullName(), nil
    for a, t in pairs(FACE.mic_t) do
        if FACE.owners[a] == me and (not at or t > at) then at = t end
    end
    if at and FACE.logged < 3 then FACE.logged = FACE.logged + 1; log("face: %s is talking", rec.player or "a player") end
    if not at or now - at > 0.3 then return 0 end
    -- Only that they talk is known: a syllable-like opening, about 4 to 6 a second.
    return 0.3 + 0.35 * math.abs(math.sin(now * 13 + (rec.frame or 0) % 7 * 0.3)) * (0.6 + 0.4 * math.abs(math.sin(now * 3.1)))
end

-- Somewhere to look: the nearest other head in front of this face, within 6 m.
local function eye_target(rec, eye, fwd)
    local best, bd
    local heads = {}
    for _, o in pairs(APPLIED) do
        if o ~= rec and valid(o.comp) then heads[#heads + 1] = safe(function() return o.comp:GetSocketLocation(FN("Head")) end) end
    end
    local pc = my_pc()
    local me = valid(pc) and safe(function() return pc:K2_GetPawn() end)
    if valid(me) and me ~= rec.pawn then
        local cam = comp_named(me, "VR Replicated Camera")
        if cam then heads[#heads + 1] = cam:K2_GetComponentLocation() end
    end
    for _, h in ipairs(heads) do
        if h then
            local d = fsub(h, eye); local l = flen(d)
            if l > 30 and l < 600 and fdot(d, fwd) / l > 0.55 and (not bd or l < bd) then best, bd = h, l end
        end
    end
    return best
end

local function face(rec, c, inst, now, dt)
    if S.face == "off" or not valid(rec.pawn) or not valid(c) then return end
    face_hooks(now)
    rec.face = rec.face or { jaw = 0, yaw = 0, pitch = 0, gyaw = 0, gpitch = 0, next_glance = 0, look_at = nil, look_until = 0 }
    local f = rec.face
    if cfg and cfg.voice_test and FACE.tx_hook and now > (FACE.vt or 0) then
        -- The harness sends voice by hand: the hooks run as they would for a real microphone.
        FACE.vt = now + 1
        local mic = FindFirstOf("MicrophoneSpeakComponent")
        log("face test: sending voice from %s", valid(mic) and mic:GetFullName() or "nothing")
        if valid(mic) then mic:Server_TransmitVoiceData({ 1, 2, 3, 4 }, 4, {}) end
    end
    local cam = comp_named(rec.pawn, "VR Replicated Camera")
    if not cam then return end
    local kml = StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
    local fwd, right, up = cam:GetForwardVector(), cam:GetRightVector(), cam:GetUpVector()
    local ct = c:K2_GetComponentToWorld()
    local function cs(v) return kml:InverseTransformDirection(ct, v) end
    -- Jaw: quick to open, a little slower to close.
    local jt = jaw_target(rec, now)
    local k = jt > f.jaw and math.min(1, dt * 25) or math.min(1, dt * 12)
    f.jaw = f.jaw + (jt - f.jaw) * k
    if c:DoesSocketExist(FN("Jaw")) then
        inst.Turn_Jaw = kml:RotatorFromAxisAndAngle(cs(right), JAW_SIGN * JAW_DEG * f.jaw)
    end
    -- Eyes: a person in front, held for a while; else a glance somewhere near ahead.
    if not c:DoesSocketExist(FN("Eye_L")) then return end
    local eye = c:GetSocketLocation(FN("Eye_L"))
    if now > f.next_glance then
        local t = eye_target(rec, eye, fwd)
        if t and math.random() < 0.75 then
            local d = fsub(t, eye); local l = flen(d)
            f.gyaw = math.deg(math.atan(fdot(d, right), fdot(d, fwd)))
            f.gpitch = math.deg(math.asin(math.max(-1, math.min(1, fdot(d, up) / l))))
            f.next_glance = now + 1.5 + math.random() * 2.5
        else
            -- Wide enough to read as a look (the user preferred 25 deg to 12, 2026-12-17).
            f.gyaw = (math.random() * 2 - 1) * 25
            f.gpitch = (math.random() * 2 - 1) * 9 - 2
            f.next_glance = now + 0.8 + math.random() * 2.2
        end
        f.gyaw = math.max(-EYE_YAW, math.min(EYE_YAW, f.gyaw))
        f.gpitch = math.max(-EYE_PITCH, math.min(EYE_PITCH, f.gpitch))
    end
    if cfg and cfg.eye_yaw then f.gyaw, f.gpitch = tonumber(cfg.eye_yaw) or 0, tonumber(cfg.eye_pitch) or 0 end -- the harness holds them
    -- Saccades: most of the way in a frame or two.
    local ke = math.min(1, dt * 30)
    f.yaw = f.yaw + (f.gyaw - f.yaw) * ke
    f.pitch = f.pitch + (f.gpitch - f.pitch) * ke
    local r = kml:ComposeRotators(kml:RotatorFromAxisAndAngle(cs(up), f.yaw), kml:RotatorFromAxisAndAngle(cs(right), -f.pitch))
    inst.Turn_Eye_L = r
    inst.Turn_Eye_R = r
end

-- How many frames apart another player's avatar is adjusted: every frame within 8 m, where
-- a hand off its gun shows; then every second, and every fourth beyond 25 m. Yours: always.
local function arm_stride(cm)
    if cm < 800 then return 1 elseif cm < 2500 then return 2 end
    return 4
end
M.arm_stride, M.perf = arm_stride, {}
local arm_frame = 0
local function arms()
    local now = os.clock()
    arm_frame = arm_frame + 1
    local turn, me = 0, nil
    for _, rec in pairs(APPLIED) do if rec.is_local and valid(rec.comp) then me = rec.comp:K2_GetComponentLocation() end end
    local natural, anchor = S.elbows ~= "game", S.hand_anchor ~= "off"
    local zero = { X = 0, Y = 0, Z = 0 }
    for _, rec in pairs(APPLIED) do
        if not rec.none and rec.shown and valid(rec.comp) and valid(rec.body) then
            local c = rec.comp
            local o = c:K2_GetComponentLocation()
            if not rec.is_local then
                turn = turn + 1
                local n = me and arm_stride(math.sqrt((o.X - me.X) ^ 2 + (o.Y - me.Y) ^ 2 + (o.Z - me.Z) ^ 2)) or 1
                if (arm_frame + turn) % n ~= 0 then goto next_player end -- by turns, not all in one frame
            end
            do
            local dt = math.max(0.001, math.min(0.1, now - (rec.arm_at or now))); rec.arm_at = now
            local ax = { c:GetForwardVector(), c:GetRightVector(), c:GetUpVector() }
            -- The hidden body first: the avatar copies it, and the knife, pouch and arm patch hang on it.
            local pp = rec.arms_class and rec.body.PostProcessAnimInstance
            pp = pp and valid(pp) and pp or nil
            local from = pp and rec.body or c
            local l = natural and elbow_side(rec, from, o, ax, "l", dt) or nil
            local r = natural and elbow_side(rec, from, o, ax, "r", dt) or nil
            if pp then
                -- Elbows only. The hand is put on the gun once, on the avatar: correcting it here
                -- too made the two corrections chase each other a frame apart (2.7 cm of swim
                -- instead of 0.6, measured 2026-12-14).
                if l then pp.ElbowPoleL = l end
                if r then pp.ElbowPoleR = r end
                pp.ElbowAlphaL = l and 1.0 or 0.0
                pp.ElbowAlphaR = r and 1.0 or 0.0
            end
            local insts = {}
            for _, t in ipairs({ c, rec.fp }) do
                local inst = valid(t) and t:GetAnimInstance() or nil
                if valid(inst) then insts[#insts + 1] = inst end
            end
            local ok, e = pcall(legs, rec, c, o, ax, insts)
            if not ok and not rec.leg_err then rec.leg_err = true; log("legs: %s", tostring(e)) end
            rec.frame = (rec.frame or 0) + 1
            ok, e = pcall(slots_keep, rec, rec.frame)
            if not ok and not rec.helm_err then rec.helm_err = true; log("slots: %s", tostring(e)) end
            local ci = S.face ~= "off" and safe(function() return c:GetAnimInstance() end) or nil
            if valid(ci) then
                ok, e = pcall(face, rec, c, ci, now, dt)
                if not ok and not rec.face_err then rec.face_err = true; log("face: %s", tostring(e)) end
            end
            local hl = anchor and hand_offset(rec, c, ax, "l") or zero
            local hr = anchor and hand_offset(rec, c, ax, "r") or zero
            for i, inst in ipairs(insts) do
                inst.HandOffsetL = hl; inst.HandOffsetR = hr
                if not pp then
                    if l then inst.ElbowPoleL = l end
                    if r then inst.ElbowPoleR = r end
                end
                inst.ElbowAlphaL = (l and not pp) and 1.0 or 0.0
                inst.ElbowAlphaR = (r and not pp) and 1.0 or 0.0
                if S.dynamics == "off" and i == 1 then inst.DynAlpha = 0.0 end -- the blueprint starts at 1
            end
            end
        end
        ::next_player::
    end
end

-- The avatar is shown once its anim instance runs and its pelvis follows the body's
-- (so it is never drawn in its bind pose), and checked again every tick.
local function follows(rec)
    local inst = safe(function() return rec.comp:GetAnimInstance() end)
    if not valid(inst) then return false end
    local a = safe(function() return rec.comp:GetSocketLocation(FN("pelvis")) end)
    local b = safe(function() return rec.body:GetSocketLocation(FN("pelvis")) end)
    if not a or not b then return false end
    local d = math.sqrt((a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2 + (a.Z - b.Z) ^ 2)
    return d < 30
end

local function guard()
    for key, rec in pairs(APPLIED) do
        if not valid(rec.pawn) then
            comp_cache[key] = nil
            APPLIED[key] = nil -- the pawn is gone (level change, respawn); its components went with it
        elseif not rec.none then
            if not valid(rec.comp) or not valid(rec.body) then
                APPLIED[key] = nil
            else
                local ok = follows(rec)
                if ok then rec.checks = rec.checks + 1 else rec.checks = 0 end
                if not rec.shown and rec.checks >= 2 then
                    show(rec, true)
                    vlog("%s: avatar shown", tostring(rec.player))
                elseif rec.shown and not ok then
                    rec.misses = (rec.misses or 0) + 1
                    if rec.misses >= 2 then show(rec, false); rec.misses = 0; vlog("%s: avatar hidden, not following the body", tostring(rec.player)) end
                else
                    rec.misses = 0
                end
            end
        end
    end
end

-- Every player pawn, local or remote, gets its avatar once its player's name is
-- known (or after a few seconds without one).
local first_seen = {}
local rebuild_at = nil -- while set, the local avatar stays off (a rebuild puts it on after this time)
-- The player's Steam name as the game has it (the harness may replace this to fake a late join).
M.pawn_name = function(p)
    local ps = safe(function() return p.PlayerState end)
    local n = valid(ps) and safe(function() return ps:GetPlayerName():ToString() end) or nil
    if n == "" then n = nil end
    return n
end
-- The player's id in this session (PlayerState.PlayerId), the key for synced choices.
M.pawn_pid = function(p)
    local ps = safe(function() return p.PlayerState end)
    if not valid(ps) then return nil end
    local id = safe(function() return ps:GetPlayerId() end) or safe(function() return ps.PlayerId end)
    return type(id) == "number" and id or nil
end
local function watch_pawns()
    for _, p in ipairs(actors("/Game/ITR2/BPs/Player/BP_RadiusPlayerCharacter_Gameplay.BP_RadiusPlayerCharacter_Gameplay_C")) do
        if valid(p) then
            local key = p:GetFullName()
            if not APPLIED[key] then
                first_seen[key] = first_seen[key] or os.clock()
                local is_local = safe(function() return p:IsLocallyControlled() end) == true
                if is_local and rebuild_at then goto continue end
                local pname = M.pawn_name(p)
                if pname or os.clock() - first_seen[key] >= 5 then
                    local ok, err = pcall(apply, p, is_local, pname)
                    if not ok then
                        log("apply failed for %s: %s", tostring(pname), tostring(err))
                        APPLIED[key] = { none = true, pawn = p, is_local = is_local, player = pname, why = "failed" }
                    end
                end
            elseif not APPLIED[key].player and not APPLIED[key].is_local then
                -- Applied before the name was known (a late join): once it is, choose again.
                local pname = M.pawn_name(p)
                if pname then
                    take_off(key, "the player's name arrived")
                    pcall(apply, p, false, pname)
                end
            elseif not APPLIED[key].is_local then
                -- Their choice (or avatars.txt) changed: put the new one on.
                local r = APPLIED[key]
                local pid = M.pawn_pid(p) or r.pid
                local c, why = choice_for(r.player, false, pid)
                if c ~= (not r.none and r.preset or nil) or (c == nil and why ~= r.why) then
                    take_off(key, "their choice changed")
                    if c or why ~= r.why then event("%s now: %s", r.player or "a player", c or why) end
                    pcall(apply, p, false, r.player)
                end
            end
        end
        ::continue::
    end
end

local function local_rec()
    for key, rec in pairs(APPLIED) do if rec.is_local and valid(rec.pawn) then return rec, key end end
    return nil
end

-- Input log. A friend's Valve Index stick did nothing when pushed down (the user,
-- 2026-12-17). The game's mappings for Index (right-handed) put crouch on the right
-- stick's Y and also run-toggle, with a "pressed" trigger, which fires on how far the
-- stick moves either way: pushing down may toggle run as well as crouch. Logged every
-- 250 ms: crouch and sprint changes and each stick crossing half way, with the stick
-- values; Oculus keys too, to compare; and the game's crouch, run and jump actions.
local INPUT_KEYS = { "ValveIndex_Left_Thumbstick_Y", "ValveIndex_Right_Thumbstick_Y", "OculusTouch_Left_Thumbstick_Y", "OculusTouch_Right_Thumbstick_Y" }
local INPUT_EVENTS = { crouch = "InpActEvt_IA_Crouch_Toggle_K2Node_EnhancedInputActionEvent_19",
    run = "InpActEvt_IA_Run_Toggle_K2Node_EnhancedInputActionEvent_31", jump = "InpActEvt_IA_Jump_K2Node_EnhancedInputActionEvent_20" }
local inp = { lines = 0, hooked = false, side = {}, last = {}, held = {} }
local function ilog(fmt, ...)
    if inp.lines >= 300 then return end
    inp.lines = inp.lines + 1
    log("input: " .. fmt .. (inp.lines == 300 and " (input log full)" or ""), ...)
end
local function input_state(pawn)
    local parts = {}
    local pc = safe(function() return pawn:GetController() end)
    if valid(pc) then
        for _, k in ipairs(INPUT_KEYS) do
            local v = safe(function() return pc:GetInputAnalogKeyState({ KeyName = FN(k) }) end)
            if v and math.abs(v) > 0.05 then parts[#parts + 1] = string.format("%s %+.2f", k:gsub("_Thumbstick_Y", ""), v) end
        end
    end
    local mv = safe(function() return pawn.RadiusPlayerMovement end)
    return string.format("sticks Y [%s], crouching %s (wants %s), sprinting %s", table.concat(parts, ", "),
        tostring(safe(function() return mv:IsCrouching() end)), tostring(safe(function() return pawn.bWantsToCrouch end)),
        tostring(safe(function() return mv:IsSprinting() end))), parts
end
-- The game's crouch, run and jump events, as the input system calls them (post-hooks:
-- the state after the game handled the action).
local function input_hooks()
    if cfg.input_hooks == "0" then log("input: hooks off (input_hooks = 0)"); return end
    local base = "/Game/ITR2/BPs/Player/BP_RadiusPlayerCharacter_Gameplay.BP_RadiusPlayerCharacter_Gameplay_C:"
    for name, fn in pairs(INPUT_EVENTS) do
        local ok, e = pcall(RegisterHook, base .. fn, function() end, function(self)
            local p = self:get()
            if not valid(p) or not p:IsLocallyControlled() then return end
            local now = os.clock()
            -- held actions fire every frame: one line, then a count when it stops
            if inp.held[name] and now - inp.held[name].t < 0.3 then
                inp.held[name].t, inp.held[name].n = now, inp.held[name].n + 1
                return
            end
            inp.held[name] = { t = now, n = 1 }
            ilog("%s action; %s", name, (input_state(p)))
        end)
        if not ok then log("input: hook %s failed: %s", name, tostring(e)) end
    end
end

local function input_tick()
    if S.input_log == "off" or inp.lines >= 300 then return end
    local rec = local_rec()
    if not rec then return end
    if not inp.hooked then
        inp.hooked = true
        local ok, e = pcall(input_hooks)
        log("input: logging the sticks, crouch/run/jump and crouch/sprint changes (input_log = on)%s", ok and "" or (": " .. tostring(e)))
    end
    local p = rec.pawn
    local line, parts = input_state(p)
    local mv = safe(function() return p.RadiusPlayerMovement end)
    local st = { crouch = safe(function() return mv:IsCrouching() end), sprint = safe(function() return mv:IsSprinting() end) }
    for k, v in pairs(st) do
        if inp.last[k] ~= nil and v ~= inp.last[k] then ilog("%s now %s; %s", k, tostring(v), line) end
        inp.last[k] = v
    end
    local pc = safe(function() return p:GetController() end)
    if valid(pc) then
        for _, k in ipairs(INPUT_KEYS) do
            local v = safe(function() return pc:GetInputAnalogKeyState({ KeyName = FN(k) }) end) or 0
            local sd = v <= -0.5 and "down" or v >= 0.5 and "up" or nil
            if sd ~= inp.side[k] then
                if sd then ilog("%s pushed %s (%+.2f)", k, sd, v) end
                inp.side[k] = sd
            end
        end
    end
    for name, h in pairs(inp.held) do
        if h.n > 1 and os.clock() - h.t > 0.3 then ilog("%s action held %d frames", name, h.n); h.n = 1 end
    end
    -- Finger tracking: the game's hand animation has a switch for it (Index and the like).
    -- The avatar's fingers follow the body's, which follow these hands (measured 2026-12-17).
    for _, sd in ipairs({ "Left", "Right" }) do
        local ai = safe(function() return p["PhysicsHand" .. sd]:GetAnimInstance() end)
        local ft = valid(ai) and safe(function() return ai.UseFingerTracking end)
        if ft ~= nil and ft ~= inp["ft" .. sd] then
            ilog("finger tracking on the %s hand: %s", sd:lower(), ft and "on" or "off")
            inp["ft" .. sd] = ft
        end
    end
end

-- Take the local avatar off and put it on again (now, or `delay` seconds later).
local function rebuild_local(delay, why)
    local rec, key = local_rec()
    if key then take_off(key, why) end
    rebuild_at = os.clock() + (delay or 0)
    event("rebuild: %s", why)
end

---------------------------------------------------------------------------------------------
-- Keys (UE4SS reads them only while the game window is in front)
---------------------------------------------------------------------------------------------
local function on_f2()
    if #PRESET_NAMES == 0 then event("F2: no avatars in avatars.txt"); return end
    local rec = local_rec()
    local cur = rec and rec.preset or S.avatar
    local idx = 0
    for i, n in ipairs(PRESET_NAMES) do if n == cur then idx = i end end
    local nxt = PRESET_NAMES[idx % #PRESET_NAMES + 1]
    if S.enabled ~= "on" then nxt = (idx > 0) and PRESET_NAMES[idx % #PRESET_NAMES + 1] or PRESET_NAMES[1]; write_setting("enabled", "on") end
    write_setting("avatar", nxt)
    rebuild_local(0, "F2: next avatar " .. nxt)
end
local function on_f3()
    write_setting("enabled", S.enabled == "on" and "off" or "on")
    rebuild_local(0, "F3: avatar " .. S.enabled)
end
RegisterKeyBind(Key.F2, function() ExecuteInGameThread(function() local ok, e = pcall(on_f2); if not ok then log("F2 failed: %s", tostring(e)) end end) end)
RegisterKeyBind(Key.F3, function() ExecuteInGameThread(function() local ok, e = pcall(on_f3); if not ok then log("F3 failed: %s", tostring(e)) end end) end)

---------------------------------------------------------------------------------------------
-- T-pose rebuild: both controllers about at shoulder height (5 to 45 cm below the
-- head), spread at least 0.8 of the head's height above the floor apart, held for
-- 1.5 s, at most once every 10 s (as in AtF CustomAvatars).
---------------------------------------------------------------------------------------------
local function is_tpose(head, l, r, floor_z)
    local height = head.Z - floor_z
    local span = math.sqrt((l.X - r.X) ^ 2 + (l.Y - r.Y) ^ 2)
    local tpose = height > 80 and span > 0.8 * height and
        l.Z < head.Z - 5 and l.Z > head.Z - 45 and r.Z < head.Z - 5 and r.Z > head.Z - 45
    return tpose, height, span
end

local tp = { since = nil, last = -100, anchor = nil }
-- Where the head and the motion controllers are; the harness can replace this to fake them.
local function tpose_sample(rec)
    rec.tp_parts = rec.tp_parts or {
        head = comp_named(rec.pawn, "VR Replicated Camera"),
        left = comp_named(rec.pawn, "Left Grip Motion Controller"),
        right = comp_named(rec.pawn, "Right Grip Motion Controller"),
    }
    local t = rec.tp_parts
    if not (valid(t.head) and valid(t.left) and valid(t.right)) then return nil end
    return t.head:K2_GetComponentLocation(), t.left:K2_GetComponentLocation(), t.right:K2_GetComponentLocation(),
        rec.pawn:K2_GetActorLocation().Z
end

local function watch_tpose(now, rec)
    if S.tpose_rebind ~= "on" or S.enabled ~= "on" or not rec or rec.none then tp.since = nil; return end
    local head, l, r, floor_z = M.tpose_sample(rec)
    if not head then tp.since = nil; return end
    local yes, height, span = is_tpose(head, l, r, floor_z)
    -- Held still: the hands stay within 20 cm of where the hold began.
    if yes and tp.anchor then
        local moved = math.max(math.sqrt((l.X - tp.anchor.l.X) ^ 2 + (l.Y - tp.anchor.l.Y) ^ 2 + (l.Z - tp.anchor.l.Z) ^ 2),
            math.sqrt((r.X - tp.anchor.r.X) ^ 2 + (r.Y - tp.anchor.r.Y) ^ 2 + (r.Z - tp.anchor.r.Z) ^ 2))
        if moved > 20 then yes = false end
    end
    if not yes then tp.since = nil; tp.anchor = nil; return end
    if not tp.since then tp.since = now; tp.anchor = { l = { X = l.X, Y = l.Y, Z = l.Z }, r = { X = r.X, Y = r.Y, Z = r.Z } } end
    if now - tp.since >= 1.5 and now - tp.last > 10 then
        tp.since = nil; tp.anchor = nil; tp.last = now
        rebuild_local(1, string.format("T-pose held 1.5 s: hands %.0f cm apart at %.0f and %.0f cm below the head, head %.0f cm above the floor",
            span, head.Z - l.Z, head.Z - r.Z, height))
    end
end

---------------------------------------------------------------------------------------------
-- The desktop panel: a UMG widget in the game viewport. Viewport widgets are drawn
-- on the desktop window only; the headset shows the 3D scene, not the viewport's
-- widget layer. Made from the game's own player-debug widget, whose text block holds
-- our lines.
---------------------------------------------------------------------------------------------
local panel = { widget = nil, text = nil, shown_text = nil, failed = false }

-- NET_BEGIN (tools/net_test.lua runs this block against fake PlayerControllers)
---------------------------------------------------------------------------------------------
-- Network sync: each player's own choice reaches the others' PCs.
--
-- Two stock engine RPCs of the PlayerController carry it; the game adds no handling of
-- its own to either, and no game function is patched:
--   client -> host: ServerCamera(FName "ItR2Av1|<avatar>" or "ItR2Av1|-" for off). On a
--     host without the mod the engine only sets the sender's camera style to that name.
--     The engine treats only Fixed, ThirdPerson, FreeCam and FirstPerson specially; any
--     other name takes the normal camera path (measured: the view does not move).
--   host -> clients with the mod: ClientMessage(FString "ItR2Av1|T|<id>:<avatar>|...").
--     Only clients that sent ItR2Av1 get it; on a client without the mod it would only
--     be a console line.
-- Players are keyed by PlayerState.PlayerId. Names are checked (letters, digits, _ - .,
-- at most 64), counts and rates are capped, and any error stops sending for the session.
---------------------------------------------------------------------------------------------
local PFX = "ItR2Av1|"
NET.role = nil          -- "host", "client" or nil (no level)
NET.sends, NET.sent, NET.sent_at = 0, nil, -100
NET.table_at, NET.bcast, NET.bcast_at, NET.bcasts = nil, nil, -100, 0
NET.mod_pcs = {}        -- host: remote PlayerController full name -> {pc, pid, at, n}
NET.first_remote = {}   -- host: pid -> when first seen (to call it "no mod" after a while)
NET.rx, NET.tx, NET.errors, NET.stopped = 0, 0, 0, nil

local function net_fail(where, err)
    NET.errors = NET.errors + 1
    log("Net sync: %s failed: %s", where, tostring(err))
    if NET.errors >= 5 and not NET.stopped then
        NET.stopped = "stopped after 5 errors"
        event("Net sync STOPPED for this session (5 errors; last in %s)", where)
    end
end

-- The protocol, as pure functions (tools/net_test.lua checks them offline).
-- PROTO_BEGIN
local function clean_name(s)
    s = tostring(s or "")
    if s == "-" then return s end
    if #s == 0 or #s > 64 or not s:match("^[%w_%-%.]+$") then return nil end
    return s
end
-- A client's choice as it arrives in ServerCamera: the avatar, "-" (off), or nil (not ours / bad).
local function parse_choice(mode)
    if type(mode) ~= "string" or mode:sub(1, #PFX) ~= PFX then return nil end
    return clean_name(mode:sub(#PFX + 1))
end
-- The host's table: "ItR2Av1|T|<id>:<avatar>|..." with "!" for a player without the mod.
local function encode_table(by_pid, no_mod)
    local parts = {}
    for id, av in pairs(by_pid) do parts[#parts + 1] = id .. ":" .. av end
    for id in pairs(no_mod) do if not by_pid[id] then parts[#parts + 1] = id .. ":!" end end
    table.sort(parts)
    return PFX .. "T|" .. table.concat(parts, "|")
end
-- Returns by_pid, no_mod, count; or nil when the text is not a table.
local function decode_table(text)
    if type(text) ~= "string" or text:sub(1, #PFX + 2) ~= PFX .. "T|" or #text > 4000 then return nil end
    local t, nm, n = {}, {}, 0
    for id, av in text:sub(#PFX + 3):gmatch("(%-?%d+):([^|]+)") do
        n = n + 1
        if n > 64 then break end
        if av == "!" then nm[tonumber(id)] = true
        else
            av = clean_name(av)
            if av then t[tonumber(id)] = av end
        end
    end
    return t, nm, n
end
-- PROTO_END

local function local_pc()
    return my_pc()
end

local function pc_pid(pc)
    local ps = safe(function() return pc.PlayerState end)
    if not valid(ps) then return nil end
    local id = safe(function() return ps:GetPlayerId() end) or safe(function() return ps.PlayerId end)
    return type(id) == "number" and id or nil
end

local function my_choice(pc)
    local rec = local_rec()
    if rec then return rec.none and "-" or rec.preset end
    local ps = safe(function() return pc.PlayerState end)
    local name = valid(ps) and safe(function() return ps:GetPlayerName():ToString() end) or nil
    return choice_for(name ~= "" and name or nil, true) or "-"
end

-- Host: a client with the mod sent its choice.
local function on_server_camera(pc, mode)
    if NET.role ~= "host" or S.net ~= "on" or NET.stopped then return end
    if not mode or mode:sub(1, #PFX) ~= PFX then return end
    local av = parse_choice(mode)
    local key = pc:GetFullName()
    local rec = NET.mod_pcs[key] or { n = 0, at = os.clock() }
    rec.n = rec.n + 1
    if rec.n > 120 then return end -- far more than a session needs: ignore
    rec.pc, rec.pid = pc, pc_pid(pc)
    NET.mod_pcs[key] = rec
    NET.rx = NET.rx + 1
    if not av or not rec.pid then vlog("Net sync: drop from %s (%s)", key, tostring(mode)); return end
    if NET.by_pid[rec.pid] ~= av then
        NET.by_pid[rec.pid] = av
        NET.no_mod[rec.pid] = nil
        vlog("Net sync: player #%d chose %s", rec.pid, av)
    end
    NET.bcast = nil -- send the table again now
end

-- Client: the host's table of everyone's choices.
local function on_client_message(text)
    if NET.role ~= "client" or S.net ~= "on" or NET.stopped then return end
    local t, nm, n = decode_table(text)
    if not t then return end
    NET.rx = NET.rx + 1
    NET.host_seen, NET.table_at = true, os.clock()
    NET.by_pid, NET.no_mod = t, nm
    vlog("Net sync: table from the host, %d players", n)
end

local function hooks()
    local ok1, e1 = pcall(RegisterHook, "/Script/Engine.PlayerController:ServerCamera", function(ctx, mode)
        NET.hook_sc = (NET.hook_sc or 0) + 1
        local ok, err = pcall(function() on_server_camera(ctx:get(), mode:get():ToString()) end)
        if not ok then net_fail("receiving a choice", err) end
    end)
    local ok2, e2 = pcall(RegisterHook, "/Script/Engine.PlayerController:ClientMessage", function(ctx, text)
        NET.hook_cm = (NET.hook_cm or 0) + 1
        local ok, err = pcall(function() on_client_message(text:get():ToString()) end)
        if not ok then net_fail("receiving the table", err) end
    end)
    if not ok1 or not ok2 then
        NET.stopped = "hooks failed"
        log("Net sync: hooks failed (%s / %s): sync off this session", tostring(e1), tostring(e2))
    end
end
hooks()

local function net_tick()
    if S.net ~= "on" or NET.stopped then return end
    local pc = local_pc()
    if not pc then NET.role = nil; return end
    local role = safe(function() return pc:HasAuthority() end) and "host" or "client"
    if role ~= NET.role then
        NET.role = role
        NET.sends, NET.sent, NET.host_seen, NET.table_at, NET.bcasts = 0, nil, false, nil, 0
        NET.by_pid, NET.no_mod, NET.mod_pcs, NET.first_remote = {}, {}, {}, {}
        vlog("Net sync: this PC is the %s", role)
    end
    local now = os.clock()
    local mine = my_choice(pc)
    local mypid = pc_pid(pc)
    if role == "client" then
        local acked = mypid and NET.by_pid[mypid] == mine
        local gap = NET.host_seen and 3 or (NET.sends < 6 and 3 or 15)
        if not acked and (mine ~= NET.sent or now - NET.sent_at >= gap) and NET.sends < 100 then
            local ok, err = pcall(function() pc:ServerCamera(FName(PFX .. mine)) end)
            if not ok then net_fail("sending your choice", err); return end
            NET.sends, NET.sent, NET.sent_at, NET.tx = NET.sends + 1, mine, now, NET.tx + 1
            vlog("Net sync: sent your choice %s (%d)", mine, NET.sends)
        end
        return
    end
    -- Host: own choice, players without the mod, and the table to clients with it.
    if mypid then NET.by_pid[mypid] = mine end
    local remote = {}
    for _, p in ipairs(actors("/Script/Engine.PlayerController")) do
        if valid(p) and p ~= pc then
            local id = pc_pid(p)
            if id then
                remote[id] = true
                NET.first_remote[id] = NET.first_remote[id] or now
                local has = false
                for _, r in pairs(NET.mod_pcs) do if r.pid == id then has = true end end
                NET.no_mod[id] = (not has and now - NET.first_remote[id] > 20) or nil
            end
        end
    end
    for id in pairs(NET.by_pid) do if id ~= mypid and not remote[id] then NET.by_pid[id] = nil end end
    local text = encode_table(NET.by_pid, NET.no_mod)
    if text ~= NET.bcast or now - NET.bcast_at >= 10 then
        for key, r in pairs(NET.mod_pcs) do
            if not valid(r.pc) or not remote[r.pid] then
                NET.mod_pcs[key] = nil
            elseif NET.bcasts < 2000 then
                local ok, err = pcall(function() r.pc:ClientMessage(text, FName("ItR2Av"), 0.0) end)
                if not ok then net_fail("sending the table", err); return end
                NET.tx, NET.bcasts = NET.tx + 1, NET.bcasts + 1
            end
        end
        NET.bcast, NET.bcast_at = text, now
    end
end

M.net_line = function()
    if S.net ~= "on" then return "off (settings.txt)" end
    if NET.stopped then return "STOPPED (" .. NET.stopped .. ")" end
    if not NET.role then return "waiting for a level" end
    if NET.role == "host" then
        local n = 0
        for _ in pairs(NET.mod_pcs) do n = n + 1 end
        return string.format("you host; %d other player%s with the mod", n, n == 1 and "" or "s")
    end
    if NET.host_seen then return "synced through the host" end
    if NET.sends >= 6 then return "no answer: the host may not have the mod (avatars.txt is used)" end
    return "asking the host"
end
M.net = NET
M.net_tick = net_tick
-- NET_END

local function panel_lines()
    local lines = { NAME .. " " .. VERSION }
    if os.clock() - LOADED_AT < 120 then
        -- Changelog note, for the first two minutes.
        lines[1] = lines[1] .. ": forearm twist, feet, smaller paws, watch, belly, ears"
        lines[#lines + 1] = "(earlier test builds were labelled 0.5.0/0.6.0; renumbered)"
    end
    local rec = local_rec()
    local you
    if S.enabled ~= "on" then you = "avatar off"
    elseif rec and not rec.none then you = rec.preset .. (rec.shown and "" or " (starting)")
    elseif rec and rec.none then you = rec.why or "no avatar"
    elseif rebuild_at then you = (choice_for(nil, true) or "avatar") .. " (rebuilding)"
    else
        local c, why = choice_for(nil, true)
        you = (c and (c .. " (when you are in a level)")) or why
    end
    lines[#lines + 1] = "You: " .. you
    lines[#lines + 1] = "F2 next avatar   F3 avatar on/off   T-pose 1.5 s: rebuild"
    lines[#lines + 1] = "Net: " .. M.net_line()
    for _, r in pairs(APPLIED) do
        if not r.is_local and valid(r.pawn) then
            local what
            if r.none then what = r.why or "normal body"
            elseif r.src == "sync" then what = r.preset .. " (their choice)"
            else what = r.preset .. (r.src and (" (" .. r.src .. ")") or "") end
            lines[#lines + 1] = (r.player or "Player (name not known yet)") .. ": " .. what
        end
    end
    if #PRESET_NAMES == 0 then lines[#lines + 1] = "! no avatars listed in avatars.txt" end
    return lines
end

-- The game's widget centres its text; ours is left-aligned on a dark box pinned to
-- the top left corner, so it reads over any scene.
local function style_panel(w)
    safe(function() w.Ping_txt:SetText(FText("")) end)
    safe(function() w.TextBlock:SetText(FText("")) end)
    safe(function() w.PlayerName_txt:SetJustification(0) end) -- left
    -- The text's enclosing Border (the widget's box), found by walking up from the text.
    local b = safe(function() return w.PlayerName_txt end)
    for _ = 1, 6 do
        if not valid(b) then break end
        if fname(b:GetClass()) == "Border" then break end
        b = safe(function() return b:GetParent() end)
    end
    if valid(b) and fname(b:GetClass()) == "Border" then
        safe(function() b:SetBrushColor({ R = 0, G = 0, B = 0, A = 0.6 }) end)
        safe(function() b:SetPadding({ Left = 10, Top = 6, Right = 10, Bottom = 6 }) end)
        local slot = safe(function() return b.Slot end)
        if valid(slot) then
            safe(function() slot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 0, Y = 0 } }) end)
            safe(function() slot:SetAlignment({ X = 0, Y = 0 }) end)
            safe(function() slot:SetPosition({ X = 12, Y = 12 }) end)
            safe(function() slot:SetAutoSize(true) end)
        end
        vlog("panel: border slot %s", valid(slot) and fname(slot:GetClass()) or "none")
    end
end

local function panel_update()
    local text = table.concat(panel_lines(), "\n")
    panel.text = text
    if S.overlay ~= "on" then
        if valid(panel.widget) then safe(function() panel.widget:RemoveFromParent() end); panel.widget = nil end
        return
    end
    if panel.failed then return end
    if not valid(panel.widget) then
        local pc = my_pc()
        if not pc then return end
        local cls = StaticFindObject("/Game/ITR2/BPs/Player/WBP_PlayerDebug.WBP_PlayerDebug_C")
        if not valid(cls) then get_asset("/Game/ITR2/BPs/Player/WBP_PlayerDebug.WBP_PlayerDebug_C"); cls = StaticFindObject("/Game/ITR2/BPs/Player/WBP_PlayerDebug.WBP_PlayerDebug_C") end
        if not valid(cls) then
            safe(function() LoadAsset("/Game/ITR2/BPs/Player/WBP_PlayerDebug.WBP_PlayerDebug_C") end)
            cls = StaticFindObject("/Game/ITR2/BPs/Player/WBP_PlayerDebug.WBP_PlayerDebug_C")
        end
        if not valid(cls) then panel.failed = true; log("panel: the game's text widget was not found; the panel is off (status.md has the same lines)"); return end
        local wbl = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
        local w = safe(function() return wbl:Create(pc, cls, pc) end)
        if not valid(w) then panel.failed = true; log("panel: could not create the widget; the panel is off"); return end
        style_panel(w)
        safe(function() w:AddToViewport(1000) end)
        safe(function() w:SetAlignmentInViewport({ X = 0, Y = 0 }) end)
        safe(function() w:SetPositionInViewport({ X = 12, Y = 12 }, true) end)
        panel.widget = w
        panel.shown_text = nil
        vlog("panel created: %s", w:GetFullName())
    end
    if panel.shown_text ~= text then
        safe(function() panel.widget.PlayerName_txt:SetText(FText(text)) end)
        panel.shown_text = text
    end
end

---------------------------------------------------------------------------------------------
-- status.md: rewritten every five seconds; starts with what the panel shows.
---------------------------------------------------------------------------------------------
local function write_status()
    local out = { "# " .. NAME .. " status, " .. os.date("%Y-%m-%d %H:%M:%S"), "", "## Panel", "", "```" }
    out[#out + 1] = panel.text or table.concat(panel_lines(), "\n")
    out[#out + 1] = "```"
    out[#out + 1] = ""
    out[#out + 1] = "## Players"
    out[#out + 1] = ""
    local any = false
    for key, r in pairs(APPLIED) do
        any = true
        out[#out + 1] = string.format("- %s (%s): %s%s", r.player or "unnamed", r.is_local and "you" or "other",
            r.none and (r.why or "normal body") or r.preset, r.none and "" or (r.shown and ", shown" or ", waiting to follow the body"))
    end
    if not any then out[#out + 1] = "- none yet (the main menu, or a level still loading)" end
    out[#out + 1] = ""
    out[#out + 1] = "## Settings"
    out[#out + 1] = ""
    for _, k in ipairs({ "avatar", "enabled", "overlay", "first_person_body", "hide_head", "tpose_rebind", "scale", "material", "net", "log_verbose" }) do
        out[#out + 1] = string.format("- %s = %s", k, tostring(S[k]))
    end
    out[#out + 1] = "- avatars in avatars.txt: " .. (#PRESET_NAMES > 0 and table.concat(PRESET_NAMES, ", ") or "none")
    out[#out + 1] = "- panel: " .. (panel.failed and "FAILED (see the session log)" or (valid(panel.widget) and "drawn" or (S.overlay == "on" and "not yet" or "off")))
    out[#out + 1] = ""
    out[#out + 1] = "## What it costs"
    out[#out + 1] = ""
    for name, p in pairs(M.perf or {}) do
        out[#out + 1] = string.format("- %s: %.3f ms on average, %.0f at most, over %d", name, 1000 * p.t / p.n, 1000 * p.max, p.n)
    end
    out[#out + 1] = ""
    out[#out + 1] = "## Recent events"
    out[#out + 1] = ""
    for _, e in ipairs(EVENTS) do out[#out + 1] = "- " .. e end
    out[#out + 1] = ""
    out[#out + 1] = "The full log of this session: " .. session_name
    local f = io.open(MODDIR .. "status.md", "w")
    if f then f:write(table.concat(out, "\n"), "\n"); f:close() end
end

---------------------------------------------------------------------------------------------
-- Settings and avatars.txt changes, picked up within two seconds
---------------------------------------------------------------------------------------------
local function poll_files()
    local text = read_file(SETTINGS_PATH)
    if text and text ~= settings_text then
        local old = S
        S = load_settings()
        local changed = {}
        for k, v in pairs(S) do if old[k] ~= v then changed[#changed + 1] = k .. " = " .. v end end
        if #changed > 0 then
            event("settings.txt: %s", table.concat(changed, ", "))
            if old.scale ~= S.scale or old.material ~= S.material then
                for key in pairs(APPLIED) do take_off(key, "scale or material changed") end
            elseif old.avatar ~= S.avatar or old.enabled ~= S.enabled or old.hide_head ~= S.hide_head then
                rebuild_local(0, "settings changed")
            elseif old.first_person_body ~= S.first_person_body then
                local rec = local_rec()
                if rec and not rec.none and rec.shown then show(rec, true) end
            end
        end
    end
    local at = read_file(MODDIR .. "avatars.txt")
    if at and at ~= avatars_text then
        load_avatars()
        event("avatars.txt changed: every avatar is put on again")
        for key in pairs(APPLIED) do take_off(key, "avatars.txt changed") end
    end
end

---------------------------------------------------------------------------------------------
-- The loop: four times a second, on the game thread. Nothing here is per frame.
---------------------------------------------------------------------------------------------
local MM = {
    VERSION = VERSION, MODDIR = MODDIR, HARNESS = HARNESS, cfg = function() return cfg end, S = function() return S end,
    log = log, safe = safe, valid = valid, get_asset = get_asset, comp_named = comp_named,
    apply = apply, take_off = take_off, show = show, watch_pawns = watch_pawns, local_rec = local_rec,
    on_f2 = on_f2, on_f3 = on_f3, is_tpose = is_tpose, tpose_sample = tpose_sample,
    panel = panel, panel_lines = panel_lines, write_status = write_status, presets = function() return PRESET_NAMES end,
}
for k, v in pairs(MM) do M[k] = v end
M.rebuild_local = rebuild_local

-- Every 30 s while your avatar shows, one line in the session log on how you stand: how high
-- your eyes are above your feet, and how bent the game's knees and the avatar's are. For bent
-- knees (a player who needed to move his playspace up, 2026-12-16): the game's knees bent too
-- means the game thinks you crouch; only the avatar's means its legs are too long for the body.
local function posture_log()
    local rec = local_rec()
    if not rec or not rec.shown or not valid(rec.comp) or not valid(rec.body) then return end
    local cam = comp_named(rec.pawn, "VR Replicated Camera")
    if not valid(cam) then return end
    local function at(c, n) return c:GetSocketLocation(FName(n)) end
    local function knee(c, sd)
        local t, k, f = at(c, "thigh_" .. sd), at(c, "calf_" .. sd), at(c, "foot_" .. sd)
        local a, b = { t.X - k.X, t.Y - k.Y, t.Z - k.Z }, { f.X - k.X, f.Y - k.Y, f.Z - k.Z }
        local la, lb = math.sqrt(a[1] ^ 2 + a[2] ^ 2 + a[3] ^ 2), math.sqrt(b[1] ^ 2 + b[2] ^ 2 + b[3] ^ 2)
        return math.deg(math.acos(math.max(-1, math.min(1, (a[1] * b[1] + a[2] * b[2] + a[3] * b[3]) / (la * lb + 1e-9)))))
    end
    local feet = math.min(at(rec.body, "foot_l").Z, at(rec.body, "foot_r").Z)
    log("posture: eyes %.0f cm above the ankles; knees (180 = straight) game %.0f/%.0f, avatar %.0f/%.0f; pelvis %.0f cm (game) %.0f (avatar) above the ankles",
        cam:K2_GetComponentLocation().Z - feet, knee(rec.body, "l"), knee(rec.body, "r"), knee(rec.comp, "l"), knee(rec.comp, "r"),
        at(rec.body, "pelvis").Z - feet, at(rec.comp, "pelvis").Z - feet)
end
M.style_panel = style_panel

local tick = 0
-- On the game thread: LoopAsync runs its callback on UE4SS's own thread, and two threads in
-- one Lua state crashed the game in test runs.
-- What the mod costs, for status.md: every player's copy can show it.
local PERF = M.perf
local function timed(what, t0)
    local t, p = os.clock() - t0, PERF[what] or { n = 0, t = 0, max = 0 }
    PERF[what] = p
    p.n, p.t, p.max = p.n + 1, p.t + t, math.max(p.max, t)
end
LoopInGameThreadWithDelay(250, function()
    local t0 = os.clock()
    tick = tick + 1
    local now = tick * 0.25
    local ok, err = pcall(function()
        if tick % 8 == 0 then watch_pawns() end
        guard()
        if rebuild_at and os.clock() >= rebuild_at then rebuild_at = nil; watch_pawns() end
        if tick % 8 == 4 then poll_files() end
        watch_tpose(now, local_rec())
        if tick % 4 == 2 then local ok2, e2 = pcall(net_tick); if not ok2 then log("Net sync: tick error: %s", tostring(e2)) end end
        if tick % 4 == 0 then panel_update() end
        if tick % 20 == 0 then write_status() end
        if tick % 120 == 40 then local ok2, e2 = pcall(posture_log); if not ok2 then vlog("posture: %s", tostring(e2)) end end
        do local ok2, e2 = pcall(input_tick); if not ok2 and not inp.err then inp.err = true; log("input: tick error: %s", tostring(e2)) end end
        if tick % 8 == 5 then
            for _, rec in pairs(APPLIED) do
                if not rec.none then local ok2, e2 = pcall(gloves_recheck, rec); if not ok2 then vlog("gloves: %s", tostring(e2)) end end
            end
        end
    end)
    if not ok then
        M.errors = (M.errors or 0) + 1
        if M.errors <= 5 then log("loop error: %s", tostring(err)) end
    end
    timed("four times a second (players, files, sync, input log)", t0)
end)

LoopInGameThreadAfterFrames(1, function()
    local t0 = os.clock()
    local ok, err = pcall(arms)
    if HARNESS then M.arm_time = (M.arm_time or 0) + os.clock() - t0; M.arm_frames = (M.arm_frames or 0) + 1 end
    timed("every frame (arms, hands, legs, slots)", t0)
    if not ok then
        M.arm_errors = (M.arm_errors or 0) + 1
        if M.arm_errors <= 3 then log("arms: %s", tostring(err)) end
    end
end)

if HARNESS then
    local chunk, err = loadfile(MODDIR .. "Scripts\\harness.lua")
    if chunk then
        local ok, e = pcall(chunk, M)
        if not ok then log("harness failed to start: %s", tostring(e)) end
    else
        log("harness not loaded: %s", tostring(err))
    end
end
