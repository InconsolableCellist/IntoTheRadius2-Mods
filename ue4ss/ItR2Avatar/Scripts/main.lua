-- ItR2Avatar: wear a cooked avatar on the player body (stage 1 test harness).
--
-- Reads C:\dev\itr2-mod\control\avatar.txt (key=value lines):
--   open_level=L_QATestLevel   console "open" this map from the main menu
--   delay=10                   seconds after the gameplay pawn appears
--   dump=1                     write the body and avatar skeletons to dumps\skel-*.txt
--   avatar=/Game/Mods/ItR2Avatars/Rex/Rex.Rex   cooked SkeletalMesh to wear
--   slots=C:\dev\itr2-mod\avatars\Rex.slots.txt  slot -> texture list from the importer
--   gamemat=<material path>    game material the avatar's MIDs are made from
--   attach=1                   attach the avatar to CharacterMesh0 with leader pose
--   hide=1                     hide the game body (it keeps animating)
--   shots=8                    third-person captures, one every `interval` seconds
--   interval=2
--   move=1                     drive the pawn/camera between captures so the body moves
--   quit_after=120             seconds after load
--   shotname=avatar
local TAG = "[ItR2Avatar] "
local function log(fmt, ...) print(TAG .. string.format(fmt, ...) .. "\n") end
log("loaded")

-- Configuration: <mod>\avatars.txt (shipped with the mod), then the dev harness
-- file C:\dev\itr2-mod\control\avatar.txt if present (it overrides).
local MODDIR = (debug.getinfo(1, "S").source:match("^@(.*[\\/])") or ""):gsub("[Ss]cripts[\\/]$", "")
local cfg = {}
local function read_cfg(path)
    local f = io.open(path, "r")
    if not f then return false end
    for line in f:lines() do
        -- The key is everything before the first "=", so Steam names with spaces work.
        local k, v = line:match("^%s*([^=]-)%s*=%s*(.-)%s*$")
        if k and not line:match("^%s*#") then cfg[k] = v; log("config %s=%s", k, v) end
    end
    f:close()
    return true
end
log("mod folder %s; avatars.txt %s", MODDIR, tostring(read_cfg(MODDIR .. "avatars.txt")))
-- The harness file is only for the dev game copy; a real install must never read it
-- (on the dev PC it once made a real VR session run a test and quit).
if MODDIR:lower():find("itr2-mod", 1, true) then
    read_cfg([[C:\dev\itr2-mod\control\avatar.txt]])
else
    log("real install: dev harness file ignored")
end
local DELAY = tonumber(cfg.delay or "10") or 10
local QUIT_AFTER = tonumber(cfg.quit_after or "0") or 0
local SHOTS = tonumber(cfg.shots or "0") or 0
local INTERVAL = tonumber(cfg.interval or "2") or 2
local SHOTDIR = [[C:\dev\itr2-mod\shots]]

local function safe(fn, ...)
    local ok, r = pcall(fn, ...)
    if ok then return r end
    log("error: %s", tostring(r))
    return nil
end
local function valid(o) return o ~= nil and safe(function() return o:IsValid() end) == true end

local function console(cmd)
    local pc = FindFirstOf("PlayerController")
    local ksl = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    if valid(pc) and valid(ksl) then ksl:ExecuteConsoleCommand(pc, cmd, pc); log("console: %s", cmd); return true end
    return false
end

local function get_asset(path)
    local o = safe(function() return StaticFindObject(path) end)
    if valid(o) then return o end
    local pkg, an = path:match("^(.-)%.([^./]+)$")
    local arh = StaticFindObject("/Script/AssetRegistry.Default__AssetRegistryHelpers")
    return safe(function() return arh:GetAsset({ PackageName = FName(pkg, EFindName.FNAME_Add), AssetName = FName(an, EFindName.FNAME_Add) }) end)
end

local function gs() return StaticFindObject("/Script/Engine.Default__GameplayStatics") end

local function spawn(ctx, classpath, loc, yaw)
    local cls = StaticFindObject(classpath)
    local h = math.rad(yaw or 0) / 2
    local xf = { Rotation = { X = 0, Y = 0, Z = math.sin(h), W = math.cos(h) }, Translation = loc, Scale3D = { X = 1, Y = 1, Z = 1 } }
    local a = gs():BeginDeferredActorSpawnFromClass(ctx, cls, xf, 1, nil, 0)
    gs():FinishSpawningActor(a, xf, 0)
    return a
end

-- Fixed exposure for captures: a scene capture has no eye-adaptation history and
-- no Lumen, so a dim interior exports black. Clamp auto exposure to one EV100.
local function set_exposure(cc, ev)
    safe(function()
        local pp = cc.PostProcessSettings
        pp.bOverride_AutoExposureMinBrightness = 1
        pp.bOverride_AutoExposureMaxBrightness = 1
        pp.AutoExposureMinBrightness = ev
        pp.AutoExposureMaxBrightness = ev
        cc.PostProcessBlendWeight = 1
        if cfg.capsrc then cc.CaptureSource = tonumber(cfg.capsrc) end
    end)
    if cfg.ev_log == "1" then
        safe(function()
            local pp = cc.PostProcessSettings
            log("exposure readback: min %s max %s override %s source %s", tostring(pp.AutoExposureMinBrightness), tostring(pp.AutoExposureMaxBrightness), tostring(pp.bOverride_AutoExposureMinBrightness), tostring(cc.CaptureSource))
        end)
    end
end

-- Third-person capture: a SceneCapture2D at `loc` looking along yaw/pitch.
local capture_actor, capture_rt = nil, nil
local function capture(filename, loc, yaw, pitch, only_actor)
    local pc = FindFirstOf("PlayerController")
    local krl = StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary")
    if not valid(capture_rt) then
        capture_rt = krl:CreateRenderTarget2D(pc, 1280, 720, 2, { R = 0, G = 0, B = 0, A = 1 }, false, false)
    end
    if not valid(capture_actor) then
        capture_actor = spawn(pc, "/Script/Engine.SceneCapture2D", loc, yaw)
        local cc = capture_actor.CaptureComponent2D
        cc.bCaptureEveryFrame = false
        cc.bCaptureOnMovement = false
        cc.CaptureSource = 2
        cc.FOVAngle = 70
        cc.TextureTarget = capture_rt
    end
    capture_actor:K2_SetActorLocationAndRotation(loc, { Pitch = pitch or 0, Yaw = yaw, Roll = 0 }, false, {}, true)
    local cc = capture_actor.CaptureComponent2D
    if only_actor then
        safe(function() cc:ClearShowOnlyComponents() end)
        safe(function() cc:ShowOnlyActorComponents(only_actor, true) end)
        cc.PrimitiveRenderMode = 2 -- PRM_UseShowOnlyList
    else
        cc.PrimitiveRenderMode = 0 -- PRM_LegacySceneCapture
    end
    set_exposure(cc, tonumber(cfg.ev or "1") or 1)
    cc:CaptureScene()
    krl:ExportRenderTarget(pc, capture_rt, SHOTDIR, filename)
    log("capture: %s at (%.0f %.0f %.0f) yaw %.0f pitch %.0f", filename, loc.X, loc.Y, loc.Z, yaw, pitch or 0)
end

-- Skeleton dump: index name parent | component-space T(xyz) R(xyzw) | local ref T R
local function dump_skeleton(comp, path, label)
    local f = io.open(path, "w")
    if not f then log("cannot write %s", path); return end
    local nb = comp:GetNumBones()
    f:write(string.format("# %s bones=%d\n", label, nb))
    for i = 0, nb - 1 do
        local bn = comp:GetBoneName(i)
        local name = bn:ToString()
        local parent = safe(function() return comp:GetParentBone(bn):ToString() end) or "?"
        local t = comp:GetSocketTransform(bn, 2) -- RTS_Component
        local r = nil
        local line = string.format("%d %s %s | %.4f %.4f %.4f | %.6f %.6f %.6f %.6f", i, name, parent,
            t.Translation.X, t.Translation.Y, t.Translation.Z, t.Rotation.X, t.Rotation.Y, t.Rotation.Z, t.Rotation.W)
        if r then
            line = line .. string.format(" | %.4f %.4f %.4f | %.6f %.6f %.6f %.6f", r.Translation.X, r.Translation.Y, r.Translation.Z,
                r.Rotation.X, r.Rotation.Y, r.Rotation.Z, r.Rotation.W)
        end
        f:write(line .. "\n")
    end
    f:close()
    log("skeleton %s: %d bones -> %s", label, nb, path)
end

local function comp_named(actor, name)
    if name == "CharacterMesh0" then
        local m = safe(function() return actor.Mesh end)
        if valid(m) then return m end
    end
    local found = nil
    for _, cls in ipairs({ "SceneComponent", "ActorComponent" }) do
        local all = FindAllOf(cls) or {}
        for _, c in ipairs(all) do
            if c:GetFName():ToString() == name and safe(function() return c:GetOwner() == actor end) then found = c; break end
        end
        if found then break end
    end
    return found
end

local function describe_mesh(c, label)
    if not valid(c) then log("%s: none", label); return end
    local asset = safe(function() return c.SkinnedAsset end)
    local anim = safe(function() return c:GetAnimInstance() end)
    log("%s: asset %s, anim %s, visible %s, bones %s, materials %s", label,
        valid(asset) and asset:GetFullName() or "nil",
        valid(anim) and anim:GetClass():GetFullName() or "nil",
        tostring(safe(function() return c:IsVisible() end)),
        tostring(safe(function() return c:GetNumBones() end)),
        tostring(safe(function() return c:GetNumMaterials() end)))
    local n = safe(function() return c:GetNumMaterials() end) or 0
    for i = 0, n - 1 do
        local m = safe(function() return c:GetMaterial(i) end)
        log("   %s material %d: %s", label, i, valid(m) and m:GetFullName() or "nil")
    end
end

local function read_slots(path)
    local out = {}
    local f = path and io.open(path, "r")
    if not f then return out end
    for line in f:lines() do
        local i, tex, mode = line:match("^(%d+)%s+%S+%s+(%S+)%s*(%S*)")
        if i then
            out[tonumber(i)] = tex ~= "-" and tex or nil
            out.mode = out.mode or {}
            out.mode[tonumber(i)] = mode ~= "" and mode or "OPAQUE"
        end
    end
    f:close()
    return out
end

-- Our cooked materials do not load in the game (stock-engine shaders), so the
-- avatar wears dynamic instances of a game material that is compiled for
-- skinned meshes, with our cooked textures in it.
local function dress(skc, preset)
    -- BaseMaterial (the game's clothing master) keeps the texture colours; Face tints skin orange.
    local gm = get_asset(cfg.gamemat or "/Game/ITR2/Art/Characters/Player/Body/Body_01/Material/BaseMaterial.BaseMaterial")
    if not valid(gm) then log("dress: game material %s not found", tostring(cfg.gamemat)); return end
    local slots = read_slots(preset.slots)
    local kml = StaticFindObject("/Script/Engine.Default__KismetMaterialLibrary")
    local flat = get_asset("/Engine/EngineMaterials/DefaultNormal.DefaultNormal")
    local white = get_asset("/Engine/EngineResources/WhiteSquareTexture.WhiteSquareTexture")
    local n = safe(function() return skc:GetNumMaterials() end) or 0
    local loaded = 0
    -- Slot modes (4th column of the slots file, from tools/slots_alpha.py):
    -- MASK slots have cut-out texels (hair cards, lace); they get the game's hair
    -- master, which is masked and two-sided, with our texture as its strand
    -- texture. Off unless mask=1: the hair master takes its colour from its own
    -- parameters, not the texture, so cut-out cloth lost its colour (s7mask).
    -- BLEND slots (glass, eye lenses) would cover what is under them
    -- if drawn opaque, so they are hidden. cfg.mask_mat / cfg.mask_tex /
    -- cfg.blend=show override.
    local modes = slots.mode or {}
    local hair = get_asset(cfg.mask_mat or "/Game/ITR2/Art/Characters/Player/Body/Body_01/Material/HairMaterial2.HairMaterial2")
    local invis = get_asset("/Game/ITR2/Art/Characters/Pyotr/Materials/InvisMaterial.InvisMaterial")
    local masked, hidden = 0, 0
    for i = 0, n - 1 do
        local tex = slots[i] and get_asset(slots[i]) or nil
        local mode = modes[i] or "OPAQUE"
        if mode == "BLEND" and cfg.blend ~= "show" and valid(invis) then
            skc:SetMaterial(i, invis); hidden = hidden + 1
        elseif mode == "MASK" and valid(tex) and valid(hair) and cfg.mask == "1" then
            local mid = kml:CreateDynamicMaterialInstance(skc, hair, FName("ItR2AvatarMask_" .. i), 0)
            if valid(mid) then
                mid:SetTextureParameterValue(FName(cfg.mask_tex or "HairTextures"), tex)
                skc:SetMaterial(i, mid); masked = masked + 1; loaded = loaded + 1
            end
        else
            local mid = kml:CreateDynamicMaterialInstance(skc, gm, FName("ItR2Avatar_" .. i), 0)
            if valid(mid) then
                if valid(tex) then mid:SetTextureParameterValue(FName(cfg.gametex or "Color"), tex); loaded = loaded + 1
                elseif valid(white) then mid:SetTextureParameterValue(FName(cfg.gametex or "Color"), white) end -- untextured slot: plain white, not the game's shirt
                if valid(flat) then mid:SetTextureParameterValue(FName("Normal"), flat) end
                skc:SetMaterial(i, mid)
            end
        end
    end
    log("dress %s: %d slots, %d textures, %d masked, %d hidden", skc:GetFName():ToString(), n, loaded, masked, hidden)
end

-- Avatar presets: avatar.<Name> = <mesh path> | <anim class path> | <slots file>
-- (a slots file without a drive or folder is looked up in <mod>\avatars\).
-- The old single-avatar keys (avatar=, abp=, slots=) make a preset "config".
local PRESETS = {}
for k, v in pairs(cfg) do
    local name = k:match("^avatar%.(.+)$")
    if name then
        local mesh, abp, slots = v:match("^%s*(.-)%s*|%s*(.-)%s*|%s*(.-)%s*$")
        if mesh then
            if slots ~= "" and not slots:match("[\\/]") then slots = MODDIR .. "avatars\\" .. slots end
            PRESETS[name] = { name = name, mesh = mesh, abp = abp, slots = slots }
        end
    end
end
if cfg.avatar and cfg.avatar ~= "" then
    PRESETS.config = { name = "config", mesh = cfg.avatar, abp = cfg.abp or "", slots = cfg.slots }
end

-- Which avatar a player wears: player.<Steam name> = <preset> or none,
-- default = <preset> or none (default none: unlisted players keep the game body).
-- unowned = <preset> is for pawns with no PlayerState (the solo stand-in test).
local function preset_for(player_name, is_local)
    local choice
    if player_name then
        choice = cfg["player." .. player_name]
        if not choice then -- then without regard to case
            local want = ("player." .. player_name):lower()
            for k, v in pairs(cfg) do if k:lower() == want then choice = v end end
        end
    end
    if not choice and is_local and PRESETS.config then choice = "config" end
    if not choice and not player_name then choice = cfg.unowned end
    choice = choice or cfg.default or "none"
    if choice == "none" then return nil, choice end
    return PRESETS[choice], choice
end

local state = { phase = "menu", t0 = os.time() }
local body, pawn, avatar_comp, avatar_fp, standin = nil, nil, nil, nil, nil
local shots_done, next_shot = 0, 0
local move_step = 0

local function find_pawn()
    local pc = FindFirstOf("PlayerController")
    if not valid(pc) or not valid(pc.Pawn) then return nil end
    return pc.Pawn
end

-- Wear an avatar on any player pawn: hide the game body (it keeps animating and
-- keeps its sockets, holsters and IK), attach the avatar to it and drive it with
-- the avatar's retarget anim blueprint. Only for the locally controlled pawn is
-- there an owner-only copy without the head, so the player never sees inside
-- their own muzzle while everyone else sees the whole avatar.
APPLIED = {}
function apply(p, is_local, player_name)
    local key = p:GetFullName()
    if APPLIED[key] then return APPLIED[key] end
    local preset, choice = preset_for(player_name, is_local)
    log("pawn %s (%s, player %s): avatar %s", p:GetFName():ToString(), is_local and "local" or "remote", tostring(player_name), tostring(choice))
    if not preset then APPLIED[key] = { none = true }; return nil end
    local b = comp_named(p, "CharacterMesh0")
    local av = get_asset(preset.mesh)
    if not valid(b) or not valid(av) then log("apply: body %s, avatar mesh %s", tostring(valid(b)), tostring(valid(av))); return nil end
    local ident = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = 0, Y = 0, Z = 0 }, Scale3D = { X = 1, Y = 1, Z = 1 } }
    local function make()
        local c = p:AddComponentByClass(StaticFindObject("/Script/Engine.SkeletalMeshComponent"), true, ident, false)
        c:K2_AttachToComponent(b, FName("None"), 2, 2, 2, false) -- SnapToTarget
        c:SetSkeletalMeshAsset(av)
        dress(c, preset)
        local cls = preset.abp ~= "" and StaticFindObject(preset.abp) or nil
        if preset.abp ~= "" and not valid(cls) then
            get_asset((preset.abp:gsub("_C$", "")))
            cls = StaticFindObject(preset.abp)
        end
        if valid(cls) then
            -- Retarget Pose From Mesh, source = attach parent: the avatar keeps its own bone lengths.
            c.VisibilityBasedAnimTickOption = 0
            c:SetAnimInstanceClass(cls)
        else
            log("apply: anim class %s not found, falling back to leader pose", tostring(preset.abp))
            c:SetLeaderPoseComponent(b, true, false)
        end
        return c
    end
    local rec = { body = b, comp = make(), preset = preset.name, is_local = is_local }
    if is_local and cfg.fp_copy ~= "0" then
        rec.fp = make()
        rec.comp:SetOwnerNoSee(true)
        rec.fp:SetOnlyOwnerSee(true)
        rec.fp:SetCastShadow(false)
        local hb = cfg.head_bone or "Head"
        safe(function() rec.fp:HideBoneByName(FName(hb), 0) end)
        log("apply: owner copy, head bone %s hidden %s", hb, tostring(safe(function() return rec.fp:IsBoneHiddenByName(FName(hb)) end)))
    end
    if cfg.hide ~= "0" then
        b.VisibilityBasedAnimTickOption = 0 -- AlwaysTickPoseAndRefreshBones
        for _, c in ipairs({ b, comp_named(p, "HeadMesh"), comp_named(p, "Gloves") }) do
            if valid(c) then c:SetRenderInMainPass(false); c:SetRenderInDepthPass(false); c:SetCastShadow(false) end
        end
    end
    log("apply: %s wears %s (%s)%s", p:GetFName():ToString(), preset.name, rec.comp:GetFName():ToString(), rec.fp and " + owner copy" or "")
    APPLIED[key] = rec
    return rec
end

-- Every player pawn in the level, local or remote, gets its avatar once its
-- PlayerState (and so the player's name) is known. A pawn with no PlayerState
-- after a grace period counts as unowned.
local first_seen = {}
local function watch_pawns()
    for _, p in ipairs(FindAllOf("BP_RadiusPlayerCharacter_Gameplay_C") or {}) do
        if valid(p) then
            local key = p:GetFullName()
            if not APPLIED[key] then
                first_seen[key] = first_seen[key] or os.time()
                local is_local = safe(function() return p:IsLocallyControlled() end) == true
                local ps = safe(function() return p.PlayerState end)
                local pname = valid(ps) and safe(function() return ps:GetPlayerName():ToString() end) or nil
                if pname or os.time() - first_seen[key] >= 5 then
                    local ok, err = pcall(apply, p, is_local, pname)
                    if not ok then log("apply failed for %s: %s", key, tostring(err)); APPLIED[key] = { failed = true } end
                end
            end
        end
    end
end

-- Which game masters could draw hair cards? Logs blend mode, two-sidedness and
-- which common texture parameter names exist (a MID returns the default texture).
local function probe_materials()
    local kml = StaticFindObject("/Script/Engine.Default__KismetMaterialLibrary")
    for path in (cfg.probe_mats or ""):gmatch("[^,]+") do
        local m = get_asset(path)
        if valid(m) then
            local mid = kml:CreateDynamicMaterialInstance(body, m, FName("probe"), 0)
            local found = {}
            for _, n in ipairs({ "Color", "BaseColor", "Base Color", "Albedo", "Diffuse", "Texture", "Tex", "Mask", "Opacity", "OpacityMask", "Alpha", "Normal", "ORM", "TintMask", "HairTexture", "Hair" }) do
                local t = valid(mid) and safe(function() return mid:K2_GetTextureParameterValue(FName(n)) end)
                if valid(t) then found[#found + 1] = n .. "=" .. t:GetFName():ToString() end
            end
            local sc = {}
            for _, n in ipairs({ "Opacity", "OpacityMaskClip", "Cutoff", "Roughness", "Metallic", "Specular" }) do
                local v = valid(mid) and safe(function() return mid:K2_GetScalarParameterValue(FName(n)) end)
                if v and v ~= 0 then sc[#sc + 1] = n .. "=" .. string.format("%.2f", v) end
            end
            local tp, sp = {}, {}
            safe(function() m.TextureParameterValues:ForEach(function(_, e) local v = e:get(); tp[#tp + 1] = v.ParameterInfo.Name:ToString() .. "=" .. (valid(v.ParameterValue) and v.ParameterValue:GetFName():ToString() or "nil") end) end)
            safe(function() m.ScalarParameterValues:ForEach(function(_, e) local v = e:get(); sp[#sp + 1] = v.ParameterInfo.Name:ToString() .. "=" .. string.format("%.2f", v.ParameterValue) end) end)
            if #tp + #sp > 0 then log("probe %s: parent %s; instance textures [%s] scalars [%s]", path, tostring(safe(function() return m.Parent:GetFullName() end)), table.concat(tp, " "), table.concat(sp, " ")) end
            log("probe %s: blend %s two-sided %s skel %s; textures [%s] scalars [%s]", path, tostring(safe(function() return m.BlendMode end)),
                tostring(safe(function() return m.TwoSided end)), tostring(safe(function() return m.bUsedWithSkeletalMesh end)),
                table.concat(found, " "), table.concat(sc, " "))
        else
            log("probe %s: not found", path)
        end
    end
end

local function setup()
    body = comp_named(pawn, "CharacterMesh0")
    describe_mesh(body, "CharacterMesh0")
    describe_mesh(comp_named(pawn, "HeadMesh"), "HeadMesh")
    describe_mesh(comp_named(pawn, "Gloves"), "Gloves")
    local rel = safe(function() return body:GetRelativeTransform() end)
    if rel then
        log("CharacterMesh0 relative T(%.1f %.1f %.1f) R(%.3f %.3f %.3f %.3f) S(%.2f %.2f %.2f)", rel.Translation.X, rel.Translation.Y, rel.Translation.Z,
            rel.Rotation.X, rel.Rotation.Y, rel.Rotation.Z, rel.Rotation.W, rel.Scale3D.X, rel.Scale3D.Y, rel.Scale3D.Z)
    end
    local pl = pawn:K2_GetActorLocation()
    local pr = pawn:K2_GetActorRotation()
    if cfg.lights ~= "0" then safe(function()
        local fwd = pawn:GetActorForwardVector()
        local la = spawn(pawn, "/Script/Engine.PointLight", { X = pl.X + fwd.X * 150, Y = pl.Y + fwd.Y * 150, Z = pl.Z + 80 }, 0)
        la.PointLightComponent:SetIntensity(30000)
        la.PointLightComponent:SetAttenuationRadius(800)
        local lb = spawn(pawn, "/Script/Engine.PointLight", { X = pl.X - fwd.Y * 150, Y = pl.Y + fwd.X * 150, Z = pl.Z + 80 }, 0)
        lb.PointLightComponent:SetIntensity(20000)
        lb.PointLightComponent:SetAttenuationRadius(800)
    end) end
    log("pawn %s at (%.0f %.0f %.0f) yaw %.1f", pawn:GetFullName(), pl.X, pl.Y, pl.Z, pr.Yaw)

    if cfg.dump == "1" and valid(body) then
        -- Reference pose: the body's mesh on a fresh component with no animation.
        local asset = safe(function() return body.SkinnedAsset end)
        if not valid(asset) then log("dump: body mesh unknown, skipped"); goto nodump end
        local holder = spawn(pawn, "/Script/Engine.Actor", { X = pl.X, Y = pl.Y, Z = pl.Z - 5000 }, 0)
        local ident = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = 0, Y = 0, Z = 0 }, Scale3D = { X = 1, Y = 1, Z = 1 } }
        local ref = holder:AddComponentByClass(StaticFindObject("/Script/Engine.SkeletalMeshComponent"), false, ident, false)
        ref:SetSkeletalMeshAsset(asset)
        dump_skeleton(ref, [[C:\dev\itr2-mod\dumps\skel-body-ref.txt]], "body ref " .. asset:GetFullName())
        dump_skeleton(body, [[C:\dev\itr2-mod\dumps\skel-body-live.txt]], "body live")
        if cfg.avatar then
            local av = get_asset(cfg.avatar)
            if valid(av) then
                local ref2 = holder:AddComponentByClass(StaticFindObject("/Script/Engine.SkeletalMeshComponent"), false, ident, false)
                ref2:SetSkeletalMeshAsset(av)
                dump_skeleton(ref2, [[C:\dev\itr2-mod\dumps\skel-avatar-ref.txt]], "avatar ref " .. av:GetFullName())
            end
        end
    end
    ::nodump::

    if cfg.probe_mats then pcall(probe_materials) end
    if cfg.attach == "1" and valid(body) then
        local ps = safe(function() return pawn.PlayerState end)
        local pname = valid(ps) and safe(function() return ps:GetPlayerName():ToString() end) or nil
        local rec = apply(pawn, true, pname)
        if rec then avatar_comp, avatar_fp = rec.comp, rec.fp end
    end
    if cfg.spawn_standin == "1" then
        -- Solo stand-in for a remote player: a second gameplay pawn, unpossessed,
        -- 300 cm to the local player's right, facing the same way.
        local f = pawn:GetActorForwardVector()
        local pl2 = pawn:K2_GetActorLocation()
        local yaw = math.deg(math.atan(f.Y, f.X))
        local cls = "/Game/ITR2/BPs/Player/BP_RadiusPlayerCharacter_Gameplay.BP_RadiusPlayerCharacter_Gameplay_C"
        standin = safe(function() return spawn(pawn, cls, { X = pl2.X - f.Y * 300, Y = pl2.Y + f.X * 300, Z = pl2.Z + 5 }, yaw) end)
        log("stand-in pawn %s", valid(standin) and standin:GetFullName() or "FAILED")
    end
    if cfg.cam_z and valid(pawn) then
        -- Flat mode has no HMD, so the camera sits at floor height and the body crouches.
        local cam = comp_named(pawn, "VR Replicated Camera")
        if valid(cam) then
            local rl = cam.RelativeLocation
            local wz = cam:K2_GetComponentLocation().Z
            local z = rl.Z + (pawn:K2_GetActorLocation().Z + tonumber(cfg.cam_z) - wz)
            safe(function() cam:K2_SetRelativeLocation({ X = rl.X, Y = rl.Y, Z = z }, false, {}, true) end)
            log("camera relative Z set to %.0f (eye %s above the pawn root)", z, cfg.cam_z)
        end
    end


end

-- Motion between captures, so the body has something to follow.
local function move()
    move_step = move_step + 1
    local cam = comp_named(pawn, "VR Replicated Camera")
    local phase = move_step % 4
    if valid(cam) then
        -- Flat mode has no HMD: offset the camera component the IK follows.
        local z = ({ 0, -40, -70, -20 })[phase + 1]
        local y = ({ 0, 20, -20, 0 })[phase + 1]
        safe(function() cam:K2_SetRelativeLocation({ X = 0, Y = y, Z = 160 + z }, false, {}, true) end)
    end
    for side, sy in pairs({ ["Left Grip Motion Controller"] = -1, ["Right Grip Motion Controller"] = 1 }) do
        local mc = comp_named(pawn, side)
        if valid(mc) then
            local hx = ({ 30, 50, 20, 40 })[phase + 1]
            local hz = ({ 100, 140, 80, 160 })[phase + 1]
            safe(function() mc:K2_SetRelativeLocation({ X = hx, Y = sy * 30, Z = hz }, false, {}, true) end)
        end
    end
    safe(function()
        local r = pawn:K2_GetActorRotation()
        pawn:K2_SetActorRotation({ Pitch = 0, Yaw = r.Yaw + 25, Roll = 0 }, true)
    end)
    for k = 1, 10 do safe(function() pawn:AddMovementInput(pawn:GetActorForwardVector(), 1.0, true) end) end
    log("move step %d (camera offset phase %d)", move_step, phase)
end

-- Numbers behind each frame: does the avatar sit on the body's bones, and do
-- the holsters still ride their sockets?
local HOLSTERS = { { "BPC_Vest_Slot", "VestSocket" }, { "BPC_BackpackHolster", "spine_05" },
    { "Head_Slot_Parent", "Head" }, { "Mouth_Slot_Parent", "headSocket" } }
local function report(idx)
    local function d(a, b) return math.sqrt((a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2 + (a.Z - b.Z) ^ 2) end
    local parts = {}
    for _, bn in ipairs({ "pelvis", "Head", "hand_l", "hand_r", "foot_l", "foot_r" }) do
        local b = body:GetSocketLocation(FName(bn))
        local line = string.format("%s body(%.0f %.0f %.0f)", bn, b.X, b.Y, b.Z)
        if valid(avatar_comp) then
            local a = avatar_comp:GetSocketLocation(FName(bn))
            line = line .. string.format(" avatar(%.0f %.0f %.0f) off %.1f", a.X, a.Y, a.Z, d(a, b))
        end
        parts[#parts + 1] = line
    end
    log("frame %d bones: %s", idx, table.concat(parts, "; "))
    local hp = {}
    for _, h in ipairs(HOLSTERS) do
        local c = comp_named(pawn, h[1])
        if valid(c) then
            local cl = c:K2_GetComponentLocation()
            local sl = body:GetSocketLocation(FName(h[2]))
            local par = safe(function() return c:GetAttachParent():GetFName():ToString() end) or "?"
            hp[#hp + 1] = string.format("%s on %s: %.1f cm from %s (at %.0f %.0f %.0f)", h[1], par, d(cl, sl), h[2], cl.X, cl.Y, cl.Z)
        end
    end
    log("frame %d holsters: %s", idx, table.concat(hp, "; "))
    log("frame %d body visible-in-main-pass %s, anim %s, avatar anim %s", idx, tostring(safe(function() return body.bRenderInMainPass end)),
        tostring(safe(function() return body:GetAnimInstance():GetFName():ToString() end)),
        tostring(safe(function() return avatar_comp:GetAnimInstance():GetFullName() end)))
end

-- First person: a capture component owned by the pawn and attached to its VR
-- camera, so owner-no-see / owner-only-see apply as in the player's own view.
local fp_cap = nil
local function fp_shot(idx)
    local cam = comp_named(pawn, "VR Replicated Camera")
    if not valid(cam) then log("fp: no camera"); return end
    local pc = FindFirstOf("PlayerController")
    local krl = StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary")
    if not valid(capture_rt) then capture_rt = krl:CreateRenderTarget2D(pc, 1280, 720, 2, { R = 0, G = 0, B = 0, A = 1 }, false, false) end
    if not valid(fp_cap) then
        local ident = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = 0, Y = 0, Z = 0 }, Scale3D = { X = 1, Y = 1, Z = 1 } }
        fp_cap = pawn:AddComponentByClass(StaticFindObject("/Script/Engine.SceneCaptureComponent2D"), true, ident, false)
        fp_cap:K2_AttachToComponent(cam, FName("None"), 2, 2, 2, false)
        fp_cap.bCaptureEveryFrame = false
        fp_cap.bCaptureOnMovement = false
        fp_cap.CaptureSource = 2
        fp_cap.FOVAngle = 100
        fp_cap.TextureTarget = capture_rt
    end
    local pitch = tonumber(cfg.fp_pitch or "-50") or -50
    fp_cap:K2_SetRelativeRotation({ Pitch = pitch, Yaw = 0, Roll = 0 }, false, {}, true)
    set_exposure(fp_cap, tonumber(cfg.ev or "1") or 1)
    -- A scene capture applies neither owner-no-see nor only-owner-see as the
    -- player's own view does (verified: the full avatar shows, the owner copy
    -- does not), so emulate the owner's view: hide the full avatar and let the
    -- owner copy render for this capture only.
    safe(function() fp_cap:ClearHiddenComponents() end)
    if valid(avatar_fp) and valid(avatar_comp) then
        safe(function() fp_cap:HideComponent(avatar_comp) end)
        safe(function() avatar_fp:SetOnlyOwnerSee(false) end)
    end
    if cfg.fp_diag == "1" and idx == 0 then
        -- Which component shows near the camera? Hide each in turn.
        local pc0 = FindFirstOf("PlayerController")
        local krl0 = StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary")
        for _, pair in ipairs({ { "nofull", avatar_comp }, { "nocopy", avatar_fp } }) do
            if valid(pair[2]) then
                safe(function() fp_cap:ClearHiddenComponents() end)
                safe(function() fp_cap:HideComponent(pair[2]) end)
                fp_cap:CaptureScene()
                krl0:ExportRenderTarget(pc0, capture_rt, SHOTDIR, string.format("%s-fp-%s.png", cfg.shotname or "avatar", pair[1]))
            end
        end
        safe(function() fp_cap:ClearHiddenComponents() end)
        if valid(avatar_fp) and valid(avatar_comp) then safe(function() fp_cap:HideComponent(avatar_comp) end) end
    end
    fp_cap:CaptureScene()
    if valid(avatar_fp) then safe(function() avatar_fp:SetOnlyOwnerSee(true) end) end
    local name = string.format("%s-fp-%02d.png", cfg.shotname or "avatar", idx)
    krl:ExportRenderTarget(pc, capture_rt, SHOTDIR, name)
    local cl = cam:K2_GetComponentLocation()
    log("capture: %s first person from camera (%.0f %.0f %.0f) pitch %d", name, cl.X, cl.Y, cl.Z, pitch)
end

local function holster_report(tag)
    local list = {}
    for _, cls in ipairs({ "RadiusHolsterComponent", "AttachmentSlotComponent" }) do
        for _, c in ipairs(FindAllOf(cls) or {}) do
            if safe(function() return c:GetOwner() == pawn end) then
                local held = {}
                safe(function()
                    local h = c:GetHolstered()
                    for _, a in ipairs(h) do if valid(a) then held[#held + 1] = a:GetFName():ToString() end end
                end)
                safe(function()
                    local a = c.HolsteredActor
                    if valid(a) then held[#held + 1] = "HolsteredActor=" .. a:GetFName():ToString() end
                end)
                if #held > 0 or cfg.holster_verbose == "1" then
                    list[#list + 1] = c:GetFName():ToString() .. "[" .. table.concat(held, ",") .. "]"
                end
            end
        end
    end
    log("holsters %s: %s", tag, #list > 0 and table.concat(list, " ") or "all empty")
end

-- Put the nearest loose item into a holster through the game's own container code.
local function holster_test()
    local pl = pawn:K2_GetActorLocation()
    local best, bd = nil, 1e18
    for _, a in ipairs(FindAllOf("RadiusItemBase") or {}) do
        local ok, l = pcall(function() return a:K2_GetActorLocation() end)
        if ok and l then
            local d = (l.X - pl.X) ^ 2 + (l.Y - pl.Y) ^ 2 + (l.Z - pl.Z) ^ 2
            local att = safe(function() return a:GetAttachParentActor() end)
            if d < bd and not valid(att) then best, bd = a, d end
        end
    end
    -- Prefer something that belongs in a holster: a gun, then a magazine.
    for _, cls in ipairs({ "RadiusFirearmBase" }) do
        local fb, fd = nil, 1e18
        for _, a in ipairs(FindAllOf(cls) or {}) do
            local ok, l = pcall(function() return a:K2_GetActorLocation() end)
            local att = safe(function() return a:GetAttachParentActor() end)
            if ok and l and not valid(att) then
                local d = (l.X - pl.X) ^ 2 + (l.Y - pl.Y) ^ 2 + (l.Z - pl.Z) ^ 2
                if d < fd then fb, fd = a, d end
            end
        end
        if valid(fb) then best, bd = fb, fd; break end
    end
    if not valid(best) then log("holster test: no loose item found"); return end
    log("holster test: nearest loose item %s at %.0f cm", best:GetFullName(), math.sqrt(bd))
    local cs = FindFirstOf("RadiusContainerSubsystem")
    local cands = {}
    for _, cls in ipairs({ "RadiusHolsterComponent", "AttachmentSlotComponent" }) do
        for _, c in ipairs(FindAllOf(cls) or {}) do
            local o = safe(function() return c:GetOwner() end)
            local mine = valid(o) and (o == pawn or safe(function() return o:GetAttachParentActor() == pawn end) == true
                or safe(function() return o:GetAttachParentActor():GetAttachParentActor() == pawn end) == true)
            local busy = safe(function() return valid(c.HolsteredActor) end) == true
            local cn = safe(function() return c:GetFName():ToString() end) or ""
            local onpawn = (o == pawn)
            if mine and not busy and not cn:find("Head") and not cn:find("Mouth") then
                if onpawn then cands[#cands + 1] = c else table.insert(cands, 1, c) end
            end
        end
    end
    log("holster test: %d empty containers on the player", #cands)
    for _, h in ipairs(cands) do
        local hn = safe(function() return h:GetOwner():GetFName():ToString() .. "." .. h:GetFName():ToString() end) or "?"
        if valid(h) then
            local ok = safe(function() return cs:PutItemToContainer(h, best) end)
            log("holster test: PutItemToContainer(%s, %s) -> %s", hn, best:GetFName():ToString(), tostring(ok))
            if ok == true then
                state.holster_item = best; state.holster_name = hn
                break
            end
        end
    end
end

-- Why are captures black in a real level? Try a plain engine cube, base colour,
-- and with every post-process volume switched off.
local function captest(cl, yaw)
    local name = cfg.shotname or "avatar"
    local fwd = { X = math.cos(math.rad(yaw)), Y = math.sin(math.rad(yaw)) }
    local cube = spawn(pawn, "/Script/Engine.StaticMeshActor", { X = cl.X + fwd.X * 150, Y = cl.Y + fwd.Y * 150, Z = cl.Z - 20 }, 0)
    safe(function()
        cube.StaticMeshComponent:SetMobility(2)
        cube.StaticMeshComponent:SetStaticMesh(StaticFindObject("/Engine/BasicShapes/Cube.Cube") or LoadAsset("/Engine/BasicShapes/Cube.Cube"))
    end)
    log("captest cube %s mesh %s", tostring(valid(cube)), tostring(safe(function() return cube.StaticMeshComponent.StaticMesh:GetFullName() end)))
    capture(name .. "-ct-cube.png", cl, yaw, 0, cube)
    cfg.capsrc = "7"; capture(name .. "-ct-cube-base.png", cl, yaw, 0, cube); cfg.capsrc = "2"
    local off = {}
    for _, v in ipairs(FindAllOf("PostProcessVolume") or {}) do
        if safe(function() return v.bEnabled end) then
            local blends = safe(function() return v.Settings.WeightedBlendables.Array:GetArrayNum() end)
            log("pp volume %s unbound %s blendables %s", v:GetFullName(), tostring(safe(function() return v.bUnbound end)), tostring(blends))
            v.bEnabled = false; off[#off + 1] = v
        end
    end
    capture(name .. "-ct-cube-nopp.png", cl, yaw, 0, cube)
    capture(name .. "-ct-scene-nopp.png", cl, yaw, 0, nil)
    for _, v in ipairs(off) do v.bEnabled = true end
    local ksl = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    for _, cv in ipairs({ "r.SceneCapture.CullByDetailMode", "r.DefaultFeature.AutoExposure", "r.Lumen.DiffuseIndirect.Allow", "r.EyeAdaptation.ExponentialTransitionDistance", "r.SceneRendering" }) do
        log("cvar %s = %s", cv, tostring(safe(function() return ksl:GetConsoleVariableIntValue(cv) end)))
    end
end

-- Gear fit check: does the avatar cover the vest and pouches? Per view angle:
--   A  the scene as others see it (for the eye)
--   C  the gear actors alone, on black
--   E  the gear plus the avatar painted black, nothing else
--   F  the gear plus the stock game body painted black (the reference: gear
--      behind the torso is hidden by any body)
-- Painting the occluder black makes the test independent of its colours (the
-- stock jacket is the same beige as the straps). tools/gear_visibility.py
-- counts the gear pixels of C that E (or F) leaves unchanged.
local function gear_actors(owner)
    local out = {}
    for _, a in ipairs(FindAllOf("Actor") or {}) do
        local top, p, n = nil, a, 0
        while n < 8 do
            local up = safe(function() return p:GetAttachParentActor() end)
            if not valid(up) then break end
            top, p, n = up, up, n + 1
        end
        if top == owner and a ~= owner then out[#out + 1] = a end
    end
    return out
end

local function gear_shots(idx, who, tag)
    local rec = APPLIED[who:GetFullName()]
    if not rec or rec.none then log("gear %s: no avatar", tag); return end
    local gear = gear_actors(who)
    local names = {}
    for _, a in ipairs(gear) do names[#names + 1] = a:GetFName():ToString() end
    log("gear %s: %d attached actors: %s", tag, #gear, table.concat(names, " "))
    local bm = comp_named(who, "CharacterMesh0")
    local chest = valid(bm) and bm:GetSocketLocation(FName("spine_04")) or who:K2_GetActorLocation()
    local f = who:GetActorForwardVector()
    local yaw0 = math.deg(math.atan(f.Y, f.X))
    local d = tonumber(cfg.gear_distance or "130") or 130
    local name = cfg.shotname or "avatar"
    local kml = StaticFindObject("/Script/Engine.Default__KismetMaterialLibrary")
    local black = kml:CreateDynamicMaterialInstance(who, get_asset("/Game/ITR2/Art/Characters/Player/Body/Body_01/Material/BaseMaterial.BaseMaterial"), FName("ItR2GearBlack"), 0)
    local btex = get_asset("/Engine/EngineResources/Black.Black")
    if valid(black) and valid(btex) then black:SetTextureParameterValue(FName("Color"), btex) end
    -- Paint components black (and shadowless) for one capture, then restore them.
    local function painted(comps, fn)
        local saved = {}
        for _, c in ipairs(comps) do
            if valid(c) then
                local mats = {}
                for i = 0, (c:GetNumMaterials() or 0) - 1 do mats[i] = c:GetMaterial(i); c:SetMaterial(i, black) end
                saved[#saved + 1] = { c = c, mats = mats, main = c.bRenderInMainPass, depth = c.bRenderInDepthPass, shadow = c.CastShadow }
                c:SetRenderInMainPass(true); c:SetRenderInDepthPass(true); c:SetCastShadow(false)
            end
        end
        fn()
        for _, s_ in ipairs(saved) do
            for i, m in pairs(s_.mats) do s_.c:SetMaterial(i, m) end
            s_.c:SetRenderInMainPass(s_.main); s_.c:SetRenderInDepthPass(s_.depth); s_.c:SetCastShadow(s_.shadow)
        end
    end
    local function only(file, comps, cpos, yaw)
        capture(file, cpos, yaw, 0, nil) -- positions the capture actor
        local cc = capture_actor.CaptureComponent2D
        safe(function() cc:ClearShowOnlyComponents() end)
        for _, a in ipairs(gear) do safe(function() cc:ShowOnlyActorComponents(a, true) end) end
        for _, c in ipairs(comps) do if valid(c) then safe(function() cc:ShowOnlyComponent(c) end) end end
        cc.PrimitiveRenderMode = 2
        set_exposure(cc, tonumber(cfg.ev or "1") or 1)
        cc:CaptureScene()
        StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary"):ExportRenderTarget(FindFirstOf("PlayerController"), capture_rt, SHOTDIR, file)
        cc.PrimitiveRenderMode = 0
        safe(function() cc:ClearShowOnlyComponents() end)
    end
    local av = { rec.comp }
    local stock = { bm, comp_named(who, "HeadMesh"), comp_named(who, "Gloves") }
    for _, off in ipairs({ 0, 45, 90, -45, -90 }) do
        local yy = math.rad(yaw0 + off)
        local cpos = { X = chest.X + math.cos(yy) * d, Y = chest.Y + math.sin(yy) * d, Z = chest.Z - 5 }
        local yaw = yaw0 + off + 180
        local base = string.format("%s-%02d-gear-%s-%s", name, idx, tag, off < 0 and ("m" .. -off) or tostring(off))
        if valid(rec.fp) then rec.fp:SetVisibility(false, true) end -- the owner copy is the same body without the head
        capture(base .. "-A.png", cpos, yaw, 0, nil)
        only(base .. "-C.png", {}, cpos, yaw)
        painted(av, function() only(base .. "-E.png", av, cpos, yaw) end)
        painted(stock, function() only(base .. "-F.png", stock, cpos, yaw) end)
        if valid(rec.fp) then rec.fp:SetVisibility(true, true) end
    end
    log("gear %s: captures done", tag)
end

local function third_person_shot(idx)
    -- The watcher, not setup, dresses the pawn when attach is not set (as in real play).
    local rec = valid(pawn) and APPLIED[pawn:GetFullName()]
    if rec and not rec.none then avatar_comp, avatar_fp = rec.comp, rec.fp end
    pcall(report, idx)
    if cfg.engine_shot == "1" then
        -- The engine's own screenshot of the game viewport (written by the game, not a desktop capture).
        console("HighResShot 1280x720")
        safe(function()
            log("worlds: pawn %s, capture %s, pc %s", pawn:GetWorld():GetFullName(),
                valid(capture_actor) and capture_actor:GetWorld():GetFullName() or "none", FindFirstOf("PlayerController"):GetFullName())
        end)
        log("engine screenshot requested for frame %d", idx)
    end
    if cfg.gearfit == "1" and idx == tonumber(cfg.gear_frame or "1") then
        local ok, err = pcall(gear_shots, idx, pawn, "local"); if not ok then log("gear capture failed: %s", tostring(err)) end
        if valid(standin) then ok, err = pcall(gear_shots, idx, standin, "standin"); if not ok then log("gear capture failed: %s", tostring(err)) end end
    end
    if cfg.fp == "1" then local ok, err = pcall(fp_shot, idx); if not ok then log("fp capture failed: %s", tostring(err)) end end
    if valid(state.holster_item) then
        local a = state.holster_item
        local l = a:K2_GetActorLocation()
        local par = safe(function() return a:GetAttachParentActor():GetFName():ToString() end) or "none"
        local pc_ = safe(function() return a:GetRootComponent():GetAttachParent():GetFName():ToString() end) or "none"
        log("frame %d holstered item %s at (%.0f %.0f %.0f), attached to actor %s component %s", idx, a:GetFName():ToString(), l.X, l.Y, l.Z, par, pc_)
    end
    if valid(state.holster_item) then
        local a = state.holster_item
        local l = a:K2_GetActorLocation()
        local f = pawn:GetActorForwardVector()
        local yaw0 = math.deg(math.atan(f.Y, f.X))
        for k, off in ipairs({ 0, 70, -70 }) do
            local yy = math.rad(yaw0 + off)
            local cpos = { X = l.X + math.cos(yy) * 90, Y = l.Y + math.sin(yy) * 90, Z = l.Z + 20 }
            capture(string.format("%s-%02d-holster%d.png", cfg.shotname or "avatar", idx, k), cpos, yaw0 + off + 180, -12, nil)
        end
    end
    local loc = body and body:K2_GetComponentLocation() or pawn:K2_GetActorLocation()
    local fwd = pawn:GetActorForwardVector()
    local yaw = math.deg(math.atan(fwd.Y, fwd.X))
    local d = tonumber(cfg.shot_distance or "260") or 260
    local mid = body and body:GetSocketLocation(FName("spine_03")) or loc
    local cl = { X = loc.X + fwd.X * d, Y = loc.Y + fwd.Y * d, Z = mid.Z + 30 }
    local name = cfg.shotname or "avatar"
    local only = (cfg.showonly ~= "0") and pawn or nil
    capture(string.format("%s-%02d.png", name, idx), cl, yaw + 180, -12, only)
    -- And from the side, to judge depth.
    local sl = { X = loc.X - fwd.Y * d, Y = loc.Y + fwd.X * d, Z = mid.Z + 30 }
    capture(string.format("%s-%02d-side.png", name, idx), sl, yaw - 90, -12, only)
    if idx == 0 then capture(string.format("%s-%02d-scene.png", name, idx), cl, yaw + 180, -12, nil) end
    if valid(standin) then
        local sl2 = standin:K2_GetActorLocation()
        local sf = standin:GetActorForwardVector()
        local syaw = math.deg(math.atan(sf.Y, sf.X))
        local sm = comp_named(standin, "CharacterMesh0")
        local sz = valid(sm) and sm:GetSocketLocation(FName("spine_03")).Z or sl2.Z + 100
        capture(string.format("%s-%02d-standin.png", name, idx), { X = sl2.X + sf.X * d, Y = sl2.Y + sf.Y * d, Z = sz + 30 }, syaw + 180, -12, nil)
        local rec = APPLIED[standin:GetFullName()]
        log("frame %d stand-in: avatar %s, owner copy %s, head hidden %s", idx, rec and tostring(rec.preset) or "not yet",
            tostring(rec and rec.fp ~= nil), tostring(rec and rec.comp and safe(function() return rec.comp:IsBoneHiddenByName(FName("Head")) end)))
    end
    if idx == 0 and cfg.captest == "1" then local ok, err = pcall(captest, cl, yaw + 180); if not ok then log("captest failed: %s", tostring(err)) end end
    if idx == 0 and cfg.ev_sweep then
        local keep = cfg.ev
        for ev in cfg.ev_sweep:gmatch("[^,]+") do
            cfg.ev = ev
            if cfg.src_sweep then
                for src in cfg.src_sweep:gmatch("[^,]+") do
                    cfg.capsrc = src
                    capture(string.format("%s-src%s-scene.png", name, src), cl, yaw + 180, -12, nil)
                    capture(string.format("%s-src%s-front.png", name, src), cl, yaw + 180, -12, pawn)
                end
                cfg.capsrc = "2"
            end
            capture(string.format("%s-ev%s-scene.png", name, ev), cl, yaw + 180, -12, nil)
            capture(string.format("%s-ev%s-front.png", name, ev), cl, yaw + 180, -12, pawn)
        end
        cfg.ev = keep
    end
end

LoopAsync(1000, function()
    local t = os.time() - state.t0
    ExecuteInGameThread(function()
        local p = find_pawn()
        if state.phase == "menu" then
            if t % 10 == 0 then
                local w = safe(function() return FindFirstOf("World") end)
                log("t=%d world %s pawn %s", t, valid(w) and w:GetFullName() or "nil", valid(p) and p:GetClass():GetFullName() or "nil")
            end
            if valid(p) then
                local cn = p:GetClass():GetFName():ToString()
                if cn:find("Gameplay") then
                    state.phase = "wait"; state.pawn_at = os.time(); pawn = p
                    log("gameplay pawn %s at %ds", p:GetFullName(), t)
                elseif cfg.continue_profile and not state.opened and t >= 12 then
                    -- Load the profile's latest single-player save, as the menu's Continue does.
                    state.opened = true
                    local gds = FindFirstOf("RadiusGameDataSubsystem")
                    local prof = tonumber(cfg.continue_profile) or 0
                    local ok = safe(function() return gds:Continue(prof, true) end)
                    log("Continue(profile %d, single) -> %s", prof, tostring(ok))
                    if ok ~= true then
                        ok = safe(function() return gds:Continue(prof + 1, true) end)
                        log("Continue(profile %d, single) -> %s", prof + 1, tostring(ok))
                    end
                elseif cfg.spawn_pawn == "1" and not state.opened and t >= 12 then
                    -- No save-free way into a gameplay level: spawn the gameplay
                    -- character in the menu, in front of the menu camera.
                    state.opened = true
                    local cls = get_asset("/Game/ITR2/BPs/Player/BP_RadiusPlayerCharacter_Gameplay.BP_RadiusPlayerCharacter_Gameplay_C")
                    local ml, mr = p:K2_GetActorLocation(), p:K2_GetActorRotation()
                    local yaw = math.rad(mr.Yaw)
                    local d = tonumber(cfg.spawn_distance or "250") or 250
                    local loc = { X = ml.X + math.cos(yaw) * d, Y = ml.Y + math.sin(yaw) * d, Z = ml.Z }
                    local h = math.rad(mr.Yaw + 180) / 2
                    local xf = { Rotation = { X = 0, Y = 0, Z = math.sin(h), W = math.cos(h) }, Translation = loc, Scale3D = { X = 1, Y = 1, Z = 1 } }
                    local a = safe(function()
                        local x = gs():BeginDeferredActorSpawnFromClass(p, cls, xf, 1, nil, 0)
                        gs():FinishSpawningActor(x, xf, 0)
                        return x
                    end)
                    log("spawned gameplay pawn %s at (%.0f %.0f %.0f), menu pawn at (%.0f %.0f %.0f) yaw %.0f", valid(a) and a:GetFullName() or "nil",
                        loc.X, loc.Y, loc.Z, ml.X, ml.Y, ml.Z, mr.Yaw)
                    if valid(a) then
                        if cfg.possess == "1" then
                            local pc = FindFirstOf("PlayerController")
                            safe(function() pc:Possess(a) end)
                            log("possessed by %s", pc:GetFullName())
                        end
                        state.phase = "wait"; state.pawn_at = os.time(); pawn = a
                    end
                elseif cfg.open_level and cfg.open_level ~= "" and not state.opened and t >= 12 then
                    state.opened = true
                    console("open " .. cfg.open_level)
                end
            end
        end
        if (state.phase == "wait" or state.phase == "run") and cfg.close_menu == "1" then
            -- Test runs only (close_menu=1): the game opens its in-game menu when the
            -- flat window loses focus (or no headset is worn); the menu darkens the
            -- world and hides the player. In real play the menu must stay usable.
            local ims = FindFirstOf("RadiusIngameMenuSubsystem")
            local open = valid(ims) and safe(function() return ims:IsInIngameMenu() end)
            if open == true then
                safe(function() ims:SwitchIngameMenu(false) end)
                state.menu_closes = (state.menu_closes or 0) + 1
                log("in-game menu was open; closed it (%d)", state.menu_closes)
            end
        end
        if (state.phase == "run" or (state.phase == "wait" and state.ready_at)) and cfg.cam_z and valid(pawn) and cfg.cam_hold ~= "0" then
            local cam = comp_named(pawn, "VR Replicated Camera")
            if valid(cam) then
                local rl = cam.RelativeLocation
                -- cam_z is the eye height above the pawn's root (its feet in the hub);
                -- the camera's parent sits at a varying offset, so correct in world space.
                local wz = cam:K2_GetComponentLocation().Z
                local target = pawn:K2_GetActorLocation().Z + tonumber(cfg.cam_z)
                local z = rl.Z + (target - wz)
                if math.abs(target - wz) > 1 then
                    state.cam_resets = (state.cam_resets or 0) + 1
                    if state.cam_resets <= 5 then log("camera world Z %.0f, target %.0f: relative Z %.0f -> %.0f", wz, target, rl.Z, z) end
                    safe(function() cam:K2_SetRelativeLocation({ X = rl.X, Y = rl.Y, Z = z }, false, {}, true) end)
                end
            end
        end
        if state.phase == "run" and cfg.watch ~= "0" and (os.time() % 2 == 0) then
            local ok, err = pcall(watch_pawns)
            if not ok then log("watch failed: %s", tostring(err)) end
        end
        if state.phase == "menu" then
        elseif state.phase == "wait" then
            if not valid(pawn) then pawn = p end -- keeps a spawned pawn
            -- The game's own "level loaded" steps (WorldReady, PlayerReady, SpawnersReady, ShadersReady).
            local ready = true
            if cfg.wait_ready == "1" then
                local trg = FindFirstOf("LevelLoadedEventTrigger")
                ready = valid(trg) and safe(function() return trg:IsAllStepsReady() end) == true
                if (os.time() - state.pawn_at) % 5 == 0 and state.last_step_log ~= os.time() then
                    state.last_step_log = os.time()
                    local st = {}
                    for i, n in ipairs({ "WorldReady", "PlayerReady", "SpawnersReady", "ShadersReady" }) do
                        local v = valid(trg) and safe(function() return trg:IsStepReady(i - 1) end)
                        st[#st + 1] = n .. "=" .. tostring(v)
                    end
                    log("level steps +%ds: %s", os.time() - state.pawn_at, table.concat(st, " "))
                end
                if ready and not state.ready_at then
                    state.ready_at = os.time()
                    log("LEVEL READY %ds after pawn", os.time() - state.pawn_at)
                end
            end
            if valid(pawn) and ready and os.time() - (state.ready_at or state.pawn_at) >= DELAY then
                state.phase = "run"; state.run_at = os.time()
                local ok, err = pcall(setup)
                if not ok then log("setup failed: %s", tostring(err)) end
                pcall(holster_report, "after setup")
                if cfg.holster_test == "1" then
                    local ok2, err2 = pcall(holster_test)
                    if not ok2 then log("holster test failed: %s", tostring(err2)) end
                    pcall(holster_report, "after holster test")
                end
                next_shot = os.time()
            end
        elseif state.phase == "run" and cfg.late and not state.late_done and os.time() - state.run_at >= tonumber(cfg.late) then
            state.late_done = true
            local ok, err = pcall(third_person_shot, 99)
            if not ok then log("late capture failed: %s", tostring(err)) end
        elseif state.phase == "run" then
            if shots_done < SHOTS and os.time() >= next_shot and valid(pawn) then
                local ok, err = pcall(third_person_shot, shots_done)
                if not ok then log("capture failed: %s", tostring(err)) end
                shots_done = shots_done + 1
                next_shot = os.time() + INTERVAL
                if cfg.move == "1" then pcall(move) end
            end
        end
    end)
    if state.phase == "run" and shots_done >= SHOTS and SHOTS > 0 and not state.quitting
        and os.time() >= next_shot - INTERVAL + 3 and cfg.quit_when_done ~= "0" then
        state.quitting = true
        log("all captures done, quitting")
        ExecuteInGameThread(function() console("quit") end)
        return true
    end
    if QUIT_AFTER > 0 and t >= QUIT_AFTER and not state.quitting then
        state.quitting = true
        log("quit_after reached")
        ExecuteInGameThread(function() console("quit") end)
        return true
    end
    return false
end)
