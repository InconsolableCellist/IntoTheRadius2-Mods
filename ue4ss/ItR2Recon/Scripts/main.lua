-- ItR2Recon: stage-0 probe for Into the Radius 2 under UE4SS.
--
-- Prints a hello line, then, driven by a small control file, finds the local
-- player's pawn, writes its component tree (classes, attach parents, sockets,
-- meshes, anim classes), optionally runs UE4SS's object/SDK/type dumps, takes
-- an in-engine screenshot and quits the game. Nothing here touches input or
-- the desktop: the game quits itself so the launcher never has to send keys.
--
-- Control file: C:\dev\itr2-mod\control\recon.txt, lines of key=value:
--   dumps=1          run DumpAllObjects, GenerateSDK, GenerateLuaTypes,
--                    GenerateUHTCompatibleHeaders once the pawn is found
--   quit_after=180   seconds after load to quit the game regardless
--   shot=1           take a HighResShot before quitting
--   out=C:\dev\itr2-mod\dumps   where reports go

local TAG = "[ItR2Recon] "
local function log(fmt, ...) print(TAG .. string.format(fmt, ...) .. "\n") end

log("hello from Lua, UE4SS mod loaded")

local function read_control(path)
    local cfg = {}
    local f = io.open(path, "r")
    if not f then return cfg end
    for line in f:lines() do
        local k, v = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
        if k then cfg[k] = v end
    end
    f:close()
    return cfg
end

local cfg = read_control([[C:\dev\itr2-mod\control\recon.txt]])
local OUT = cfg.out or [[C:\dev\itr2-mod\dumps]]
local QUIT_AFTER = tonumber(cfg.quit_after or "0") or 0
for k, v in pairs(cfg) do log("control %s=%s", k, v) end

local function safe(fn, ...)
    local ok, r = pcall(fn, ...)
    if ok then return r end
    return nil
end

local function name_of(o)
    if o == nil then return "nil" end
    local ok, valid = pcall(function() return o:IsValid() end)
    if not ok or not valid then return "invalid" end
    return safe(function() return o:GetFullName() end) or "?"
end

local function class_of(o)
    return safe(function() return o:GetClass():GetFullName() end) or "?"
end

local function fname(n)
    return safe(function() return n:ToString() end) or "?"
end

-- Superclass chain for one class, to see where game classes sit.
local function chain(o)
    local parts = {}
    local c = safe(function() return o:GetClass() end)
    local guard = 0
    while c ~= nil and guard < 20 do
        local ok, valid = pcall(function() return c:IsValid() end)
        if not ok or not valid then break end
        table.insert(parts, safe(function() return c:GetFName():ToString() end) or "?")
        c = safe(function() return c:GetSuperStruct() end)
        guard = guard + 1
    end
    return table.concat(parts, " < ")
end

local valstr
local CLS = {}
local function cls(path)
    if CLS[path] == nil then CLS[path] = StaticFindObject(path) or false end
    return CLS[path] or nil
end
local function isa(o, path)
    local c = cls(path)
    if c == nil then return false end
    return safe(function() return o:IsA(c) end) == true
end

-- Only calls functions the component's class has: an unguarded call on the
-- wrong class crashed UE4SS (null read in UE4SS.dll, run 2).
local function describe_component(w, comp)
    local nm = name_of(comp)
    print(TAG .. "component " .. nm .. "\n")
    w:write(string.format("  %s\n    class chain: %s\n", nm, chain(comp)))
    if isa(comp, "/Script/Engine.SceneComponent") then
        local parent = safe(function() return comp:GetAttachParent() end)
        if parent ~= nil then
            local sock = safe(function() return comp:GetAttachSocketName() end)
            w:write(string.format("    attach: %s  socket=%s\n", name_of(parent), sock and fname(sock) or "?"))
        end
        local vis = safe(function() return comp:IsVisible() end)
        if vis ~= nil then w:write("    visible: " .. tostring(vis) .. "\n") end
    end
    -- Property reads only: calling GetSkinnedAsset/GetAnimInstance on
    -- CharacterMesh0 crashed inside UE4SS.dll+0x2c055a (runs 2 and 3).
    if isa(comp, "/Script/Engine.SkeletalMeshComponent") then
        w:write("    skeletal mesh asset: " .. valstr(safe(function() return comp.SkeletalMeshAsset end)) .. "\n")
        w:write("    anim class: " .. valstr(safe(function() return comp.AnimClass end)) .. "\n")
        w:flush()
    end
    if isa(comp, "/Script/Engine.StaticMeshComponent") then
        local sm = safe(function() return comp.StaticMesh end)
        if sm ~= nil then w:write("    static mesh: " .. name_of(sm) .. "\n") end
    end
    w:flush()
end

local function dump_actor(w, actor, title)
    w:write(string.format("== %s: %s\n   chain: %s\n", title, name_of(actor), chain(actor)))
    local comps = FindAllOf("ActorComponent") or {}
    local n = 0
    for _, comp in ipairs(comps) do
        local owner = safe(function() return comp:GetOwner() end)
        if owner ~= nil and safe(function() return owner:GetAddress() end) == safe(function() return actor:GetAddress() end) then
            describe_component(w, comp)
            n = n + 1
        end
    end
    w:write(string.format("   %d components\n\n", n))
    return n
end

local function recon()
    os.execute([[mkdir "]] .. OUT .. [[" 2>nul]])
    local path = OUT .. [[\recon-pawn.txt]]
    local w = io.open(path, "w")
    if not w then log("cannot write %s", path); return false end
    local hmdlib = StaticFindObject("/Script/HeadMountedDisplay.Default__HeadMountedDisplayFunctionLibrary")
    if hmdlib and hmdlib:IsValid() then
        w:write("HMD enabled: " .. tostring(safe(function() return hmdlib:IsHeadMountedDisplayEnabled() end)) .. "\n")
        w:write("HMD connected: " .. tostring(safe(function() return hmdlib:IsHeadMountedDisplayConnected() end)) .. "\n")
        w:write("HMD device: " .. tostring(safe(function() return hmdlib:GetHMDDeviceName():ToString() end)) .. "\n")
        w:write("XR system: " .. tostring(safe(function() return hmdlib:GetXRSystemFlags() end)) .. "\n")
    end
    local pcs = FindAllOf("PlayerController") or {}
    w:write(string.format("player controllers: %d\n", #pcs))
    local found = false
    for _, pc in ipairs(pcs) do
        w:write("controller: " .. name_of(pc) .. "  chain: " .. chain(pc) .. "\n")
        local pawn = safe(function() return pc.Pawn end)
        if pawn ~= nil and safe(function() return pawn:IsValid() end) then
            dump_actor(w, pawn, "PAWN")
            found = true
        end
    end
    -- Things worth knowing about even without a pawn.
    for _, cls in ipairs({ "GameModeBase", "GameStateBase", "PlayerState", "GameInstance", "WorldSettings" }) do
        for _, o in ipairs(FindAllOf(cls) or {}) do
            w:write(string.format("%s: %s  chain: %s\n", cls, name_of(o), chain(o)))
        end
    end
    local world = safe(function() return FindFirstOf("World") end)
    w:write("world: " .. name_of(world) .. "\n")
    for _, cls in ipairs({ "SkeletalMeshComponent", "ControlRigComponent", "ProceduralMeshComponent", "DynamicMeshComponent" }) do
        local all = FindAllOf(cls) or {}
        w:write(string.format("\nall %s: %d\n", cls, #all))
        for i, o in ipairs(all) do
            if i > 60 then break end
            local owner = safe(function() return o:GetOwner() end)
            w:write(string.format("  %s  owner=%s\n", name_of(o), name_of(owner)))
        end
    end
    w:close()
    log("recon written to %s (pawn found: %s)", path, tostring(found))
    return found
end

-- Best-effort text for a property value read through UE4SS.
valstr = function(v)
    local t = type(v)
    if t == "number" or t == "boolean" or t == "string" or t == "nil" then return tostring(v) end
    local s = safe(function() return v:GetFullName() end)
    if s then return s end
    s = safe(function() return v:ToString() end)
    if s then return s end
    s = safe(function() return v:get():GetFullName() end)
    if s then return s end
    s = safe(function() return string.format("(%g, %g, %g)", v.X, v.Y, v.Z) end)
    if s then return s end
    return "<" .. t .. ">"
end

local SKIP_PROPS = { UberGraphFrame = true }
local function dump_props(w, obj, indent)
    local c = safe(function() return obj:GetClass() end)
    local guard = 0
    while c ~= nil and guard < 12 do
        local cname = safe(function() return c:GetFName():ToString() end) or "?"
        if cname == "ActorComponent" or cname == "Object" then break end
        safe(function()
            c:ForEachProperty(function(prop)
                local pn = prop:GetFName():ToString()
                if not SKIP_PROPS[pn] then
                    local pc = safe(function() return prop:GetClass():GetFName():ToString() end) or "?"
                    local v = safe(function() return obj[pn] end)
                    local vs = valstr(v)
                    if pc == "ArrayProperty" then
                        local n = safe(function() return v:GetArrayNum() end)
                        vs = "array[" .. tostring(n) .. "]"
                        if n and n > 0 and n <= 16 then
                            local items = {}
                            safe(function() v:ForEach(function(_, e) table.insert(items, valstr(e:get())) end) end)
                            vs = vs .. " {" .. table.concat(items, ", ") .. "}"
                        end
                    end
                    w:write(string.format("%s%s.%s (%s) = %s\n", indent, cname, pn, pc, vs))
                end
            end)
        end)
        c = safe(function() return c:GetSuperStruct() end)
        guard = guard + 1
    end
end

-- Blueprint classes to load and describe: their construction scripts say
-- which component attaches to which parent and socket.
local BP_CLASSES = {
    "/Game/ITR2/BPs/Player/BP_RadiusPlayerCharacter_Gameplay.BP_RadiusPlayerCharacter_Gameplay_C",
    "/Game/ITR2/BPs/Player/BP_RadiusPlayerCharacter_Menu.BP_RadiusPlayerCharacter_Menu_C",
}

local function bpscan()
    local path = OUT .. [[\recon-bp.txt]]
    local w = io.open(path, "w")
    if not w then return end
    for _, cpath in ipairs(BP_CLASSES) do
        local cls = safe(function() return StaticFindObject(cpath) end)
        if not (cls and safe(function() return cls:IsValid() end)) then
            log("loading %s", cpath)
            cls = safe(function() return LoadAsset(cpath) end)
        end
        w:write("\n######## " .. cpath .. "  -> " .. name_of(cls) .. "\n")
        if cls and safe(function() return cls:IsValid() end) then
            -- Walk this class and its blueprint parents.
            local k = cls
            local guard = 0
            while k ~= nil and guard < 8 do
                local scs = safe(function() return k.SimpleConstructionScript end)
                local kname = name_of(k)
                w:write("== class " .. kname .. "\n")
                if scs and safe(function() return scs:IsValid() end) then
                    local nodes = safe(function() return scs.AllNodes end)
                    local n = nodes and safe(function() return nodes:GetArrayNum() end) or 0
                    w:write("   SCS nodes: " .. tostring(n) .. "\n")
                    safe(function()
                        nodes:ForEach(function(_, e)
                            local node = e:get()
                            local tmpl = safe(function() return node.ComponentTemplate end)
                            w:write(string.format("   - %s  class=%s\n       parent=%s native=%s attachTo=%s\n",
                                valstr(safe(function() return node.InternalVariableName end)),
                                valstr(safe(function() return node.ComponentClass end)),
                                valstr(safe(function() return node.ParentComponentOrVariableName end)),
                                valstr(safe(function() return node.bIsParentComponentNative end)),
                                valstr(safe(function() return node.AttachToName end))))
                            if tmpl and safe(function() return tmpl:IsValid() end) then
                                w:write("       template " .. name_of(tmpl) .. "\n")
                                dump_props(w, tmpl, "         ")
                            end
                            w:flush()
                        end)
                    end)
                end
                local nxt = safe(function() return k:GetSuperStruct() end)
                if nxt == nil or not safe(function() return nxt.SimpleConstructionScript ~= nil end) then
                    -- Native parent: list the CDO's default subobjects instead.
                    w:write("== native parent " .. name_of(nxt) .. "\n")
                    break
                end
                k = nxt
                guard = guard + 1
            end
            -- Default subobjects of the CDO (native components) with their properties.
            local cdo = safe(function() return cls:GetCDO() end)
            w:write("== CDO " .. name_of(cdo) .. "\n")
            local cdoname = name_of(cdo)
            for _, comp in ipairs(FindAllOf("ActorComponent") or {}) do
                local outer = safe(function() return comp:GetOuter() end)
                if outer and name_of(outer) == cdoname then
                    w:write("   * " .. name_of(comp) .. "  chain: " .. chain(comp) .. "\n")
                    dump_props(w, comp, "       ")
                    w:flush()
                end
            end
        end
    end
    w:close()
    log("bp scan written to %s", path)
end

local function console(cmd)
    local ksl = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    local pc = FindFirstOf("PlayerController")
    local world = pc and safe(function() return pc:GetWorld() end) or nil
    if ksl and ksl:IsValid() and pc and pc:IsValid() then
        log("console: %s", cmd)
        ksl:ExecuteConsoleCommand(world or pc, cmd, pc)
        return true
    end
    log("console unavailable for: %s", cmd)
    return false
end

local wall0 = os.time()
local pawn_seen, did_dumps, did_recon, did_shot, quitting = false, false, false, false, false

local function pawn_ready()
    local pc = FindFirstOf("PlayerController")
    return pc ~= nil and safe(function() return pc:IsValid() and pc.Pawn:IsValid() end) == true
end

-- Order: wait for a pawn, then the BP scan and the dumps (the valuable,
-- low-risk part), then the per-component recon, which has crashed UE4SS
-- before, then a screenshot and quit.
LoopAsync(5000, function()
    local t = os.time() - wall0
    if QUIT_AFTER > 0 and t >= QUIT_AFTER and not quitting then
        quitting = true
        log("quit_after reached (%ds), quitting", t)
        ExecuteInGameThread(function()
            if not console("quit") then os.exit(0) end
        end)
        return true
    end
    if not pawn_seen then
        ExecuteInGameThread(function() if pawn_ready() then pawn_seen = true; log("pawn ready at %ds", t) end end)
        return false
    end
    if not did_dumps then
        did_dumps = true
        ExecuteInGameThread(function()
            local ok, e = pcall(bpscan); if not ok then log("bpscan failed: %s", tostring(e)) end
            if cfg.dumps == "1" then
                log("DumpAllObjects begin"); safe(DumpAllObjects); log("DumpAllObjects end")
                log("GenerateSDK begin"); safe(GenerateSDK); log("GenerateSDK end")
                log("GenerateLuaTypes begin"); safe(GenerateLuaTypes); log("GenerateLuaTypes end")
                log("GenerateUHTCompatibleHeaders begin"); safe(GenerateUHTCompatibleHeaders); log("GenerateUHTCompatibleHeaders end")
            end
        end)
        return false
    end
    if not did_recon then
        did_recon = true
        ExecuteInGameThread(function()
            local ok, e = pcall(recon)
            if not ok then log("recon failed: %s", tostring(e)) end
        end)
        return false
    end
    if cfg.shot == "1" and not did_shot then
        did_shot = true
        ExecuteInGameThread(function() console("HighResShot 1") end)
        return false
    end
    return false
end)
