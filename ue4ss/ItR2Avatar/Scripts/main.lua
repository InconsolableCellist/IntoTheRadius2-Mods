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

local VERSION = "0.5.0"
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

# More detail in the session log (on or off).
log_verbose = off
]]
local S_DEFAULTS = { avatar = "auto", enabled = "on", overlay = "on", first_person_body = "full",
    hide_head = "on", tpose_rebind = "on", log_verbose = "off" }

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
local cfg, PRESETS, PRESET_NAMES = {}, {}, {}
local avatars_text = nil
local function load_avatars()
    avatars_text = read_file(MODDIR .. "avatars.txt") or ""
    cfg = parse_kv(avatars_text, {})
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

local function player_entry(name)
    if not name then return nil end
    local v = cfg["player." .. name]
    if v then return v end
    local want = ("player." .. name):lower()
    for k, x in pairs(cfg) do if k:lower() == want then return x end end
    return nil
end

-- What a pawn should wear: returns the preset name, or nil with a reason for the panel.
local function choice_for(player_name, is_local)
    if is_local then
        if S.enabled ~= "on" then return nil, "avatar off" end
        local a = S.avatar
        if a == "" or a:lower() == "auto" then
            a = player_entry(player_name)
            if not a or a == "none" then a = PRESET_NAMES[1] end
        end
        if not a then return nil, "no avatar" end
        if not PRESETS[a] then return nil, "file missing: " .. a end
        return a
    end
    local a = player_entry(player_name)
    if not a and not player_name then a = cfg.unowned end -- harness stand-in pawns
    if not a and (cfg.default or "none") == "none" then
        return nil, player_name and "not in avatars.txt" or "name not known yet"
    end
    a = a or cfg.default
    if a == "none" then return nil, "normal body (none in avatars.txt)" end
    if not PRESETS[a] then return nil, "file missing: " .. a end
    return a
end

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
        if c:GetFName():ToString() == name then return c end
    end
    for _, c in ipairs(components_of(actor, "/Script/Engine.ActorComponent")) do
        if c:GetFName():ToString() == name then return c end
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
    vlog("dress %s: %d slots, %d textures", skc:GetFName():ToString(), n, loaded)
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

local function set_body_drawn(rec, drawn)
    for _, e in ipairs(rec.stock or {}) do
        if valid(e.c) then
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
local function show(rec, on)
    rec.shown = on
    if valid(rec.comp) then rec.comp:SetVisibility(on, true) end
    if valid(rec.fp) then rec.fp:SetVisibility(on and S.first_person_body ~= "off", true) end
    set_body_drawn(rec, not on)
end

local function take_off(key, why)
    local rec = APPLIED[key]
    APPLIED[key] = nil
    if not rec or rec.none then return end
    show(rec, false)
    for _, c in ipairs({ rec.comp, rec.fp }) do
        if valid(c) then safe(function() c:K2_DestroyComponent(c) end) end
    end
    vlog("took off %s from %s (%s)", tostring(rec.preset), key, why or "")
end

local function apply(p, is_local, player_name)
    local key = p:GetFullName()
    if APPLIED[key] then return APPLIED[key] end
    local choice, reason = choice_for(player_name, is_local)
    local base = { pawn = p, is_local = is_local, player = player_name, why = reason }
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
    local function make()
        local c = p:AddComponentByClass(StaticFindObject("/Script/Engine.SkeletalMeshComponent"), true, ident, false)
        c:SetVisibility(false, true) -- shown once it follows the body (no bind pose flash)
        c:K2_AttachToComponent(b, FName("None"), 2, 2, 2, false) -- SnapToTarget
        c:SetSkeletalMeshAsset(av)
        dress(c, preset)
        c.VisibilityBasedAnimTickOption = 0 -- AlwaysTickPoseAndRefreshBones
        if valid(cls) then
            -- Retarget Pose From Mesh, source = attach parent: the avatar keeps its own bone lengths.
            c:SetAnimInstanceClass(cls)
        else
            c:SetLeaderPoseComponent(b, true, false)
        end
        return c
    end
    local rec = setmetatable({ body = b, comp = make(), preset = choice, shown = false, born = os.clock(), checks = 0 }, { __index = base })
    if is_local then
        rec.fp = make()
        rec.comp:SetOwnerNoSee(true)
        rec.fp:SetOnlyOwnerSee(true)
        rec.fp:SetCastShadow(false)
        if S.hide_head ~= "off" then safe(function() rec.fp:HideBoneByName(FName(cfg.head_bone or "Head"), 0) end) end
    end
    -- The game body keeps animating while it is not drawn (the avatar copies its pose).
    b.VisibilityBasedAnimTickOption = 0
    rec.stock = {}
    for _, c in ipairs({ b, comp_named(p, "HeadMesh"), comp_named(p, "Gloves") }) do
        if valid(c) then
            rec.stock[#rec.stock + 1] = { c = c, main = c.bRenderInMainPass ~= false, depth = c.bRenderInDepthPass ~= false, shadow = c.CastShadow ~= false }
        end
    end
    APPLIED[key] = rec
    event("%s (%s) wears %s", player_name or "unnamed pawn", is_local and "you" or "other player", choice)
    return rec
end

-- The avatar is shown once its anim instance runs and its pelvis follows the body's
-- (so it is never drawn in its bind pose), and checked again every tick.
local function follows(rec)
    local inst = safe(function() return rec.comp:GetAnimInstance() end)
    if not valid(inst) then return false end
    local a = safe(function() return rec.comp:GetSocketLocation(FName("pelvis")) end)
    local b = safe(function() return rec.body:GetSocketLocation(FName("pelvis")) end)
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
local function watch_pawns()
    for _, p in ipairs(FindAllOf("BP_RadiusPlayerCharacter_Gameplay_C") or {}) do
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
            end
        end
        ::continue::
    end
end

local function local_rec()
    for key, rec in pairs(APPLIED) do if rec.is_local and valid(rec.pawn) then return rec, key end end
    return nil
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

local function panel_lines()
    local lines = { NAME .. " " .. VERSION }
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
    for _, r in pairs(APPLIED) do
        if not r.is_local and valid(r.pawn) then
            lines[#lines + 1] = (r.player or "Player (name not known yet)") .. ": " .. (r.none and (r.why or "normal body") or r.preset)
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
        if b:GetClass():GetFName():ToString() == "Border" then break end
        b = safe(function() return b:GetParent() end)
    end
    if valid(b) and b:GetClass():GetFName():ToString() == "Border" then
        safe(function() b:SetBrushColor({ R = 0, G = 0, B = 0, A = 0.6 }) end)
        safe(function() b:SetPadding({ Left = 10, Top = 6, Right = 10, Bottom = 6 }) end)
        local slot = safe(function() return b.Slot end)
        if valid(slot) then
            safe(function() slot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 0, Y = 0 } }) end)
            safe(function() slot:SetAlignment({ X = 0, Y = 0 }) end)
            safe(function() slot:SetPosition({ X = 12, Y = 12 }) end)
            safe(function() slot:SetAutoSize(true) end)
        end
        vlog("panel: border slot %s", valid(slot) and slot:GetClass():GetFName():ToString() or "none")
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
        local pc = FindFirstOf("PlayerController")
        if not valid(pc) then return end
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
    for _, k in ipairs({ "avatar", "enabled", "overlay", "first_person_body", "hide_head", "tpose_rebind", "log_verbose" }) do
        out[#out + 1] = string.format("- %s = %s", k, tostring(S[k]))
    end
    out[#out + 1] = "- avatars in avatars.txt: " .. (#PRESET_NAMES > 0 and table.concat(PRESET_NAMES, ", ") or "none")
    out[#out + 1] = "- panel: " .. (panel.failed and "FAILED (see the session log)" or (valid(panel.widget) and "drawn" or (S.overlay == "on" and "not yet" or "off")))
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
            if old.avatar ~= S.avatar or old.enabled ~= S.enabled or old.hide_head ~= S.hide_head then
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
M.style_panel = style_panel

local tick = 0
LoopAsync(250, function()
    tick = tick + 1
    local now = tick * 0.25
    ExecuteInGameThread(function()
        local ok, err = pcall(function()
            if tick % 8 == 0 then watch_pawns() end
            guard()
            if rebuild_at and os.clock() >= rebuild_at then rebuild_at = nil; watch_pawns() end
            if tick % 8 == 4 then poll_files() end
            watch_tpose(now, local_rec())
            if tick % 4 == 0 then panel_update() end
            if tick % 20 == 0 then write_status() end
        end)
        if not ok then
            M.errors = (M.errors or 0) + 1
            if M.errors <= 5 then log("loop error: %s", tostring(err)) end
        end
    end)
    return false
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
