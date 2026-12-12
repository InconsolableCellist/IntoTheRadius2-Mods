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

local cfg = {}
do
    local f = io.open([[C:\dev\itr2-mod\control\avatar.txt]], "r")
    if f then
        for line in f:lines() do
            local k, v = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
            if k then cfg[k] = v; log("control %s=%s", k, v) end
        end
        f:close()
    end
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
        local i, tex = line:match("^(%d+)%s+%S+%s+(%S+)")
        if i then out[tonumber(i)] = tex end
    end
    f:close()
    return out
end

-- Our cooked materials do not load in the game (stock-engine shaders), so the
-- avatar wears dynamic instances of a game material that is compiled for
-- skinned meshes, with our cooked textures in it.
local function dress(skc)
    local gm = get_asset(cfg.gamemat or "")
    if not valid(gm) then log("dress: game material %s not found", tostring(cfg.gamemat)); return end
    local m, depth = gm, 0
    while valid(m) and depth < 5 do
        local tp, sp, vp = {}, {}, {}
        safe(function() m.TextureParameterValues:ForEach(function(_, e) tp[#tp + 1] = e:get().ParameterInfo.Name:ToString() end) end)
        safe(function() m.ScalarParameterValues:ForEach(function(_, e) local v = e:get(); sp[#sp + 1] = v.ParameterInfo.Name:ToString() .. "=" .. string.format("%.2f", v.ParameterValue) end) end)
        safe(function() m.VectorParameterValues:ForEach(function(_, e) vp[#vp + 1] = e:get().ParameterInfo.Name:ToString() end) end)
        log("dress: material chain %d %s; textures [%s] scalars [%s] vectors [%s]", depth, m:GetFullName(), table.concat(tp, " "), table.concat(sp, " "), table.concat(vp, " "))
        m = safe(function() return m.Parent end); depth = depth + 1
    end
    local slots = read_slots(cfg.slots)
    local kml = StaticFindObject("/Script/Engine.Default__KismetMaterialLibrary")
    local flat = get_asset("/Engine/EngineMaterials/DefaultNormal.DefaultNormal")
    local n = safe(function() return skc:GetNumMaterials() end) or 0
    for i = 0, n - 1 do
        local tex = slots[i] and get_asset(slots[i]) or nil
        local mid = kml:CreateDynamicMaterialInstance(skc, gm, FName("ItR2Avatar_" .. i), 0)
        if valid(mid) then
            if valid(tex) then mid:SetTextureParameterValue(FName(cfg.gametex or "Color"), tex) end
            if valid(flat) then mid:SetTextureParameterValue(FName("Normal"), flat) end
            skc:SetMaterial(i, mid)
        end
        log("dress slot %d: %s -> %s", i, tostring(slots[i]), valid(tex) and "texture loaded" or "NO TEXTURE")
    end
end

local state = { phase = "menu", t0 = os.time() }
local body, pawn, avatar_comp = nil, nil, nil
local shots_done, next_shot = 0, 0
local move_step = 0

local function find_pawn()
    local pc = FindFirstOf("PlayerController")
    if not valid(pc) or not valid(pc.Pawn) then return nil end
    return pc.Pawn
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
    safe(function()
        local fwd = pawn:GetActorForwardVector()
        local la = spawn(pawn, "/Script/Engine.PointLight", { X = pl.X + fwd.X * 150, Y = pl.Y + fwd.Y * 150, Z = pl.Z + 80 }, 0)
        la.PointLightComponent:SetIntensity(30000)
        la.PointLightComponent:SetAttenuationRadius(800)
        local lb = spawn(pawn, "/Script/Engine.PointLight", { X = pl.X - fwd.Y * 150, Y = pl.Y + fwd.X * 150, Z = pl.Z + 80 }, 0)
        lb.PointLightComponent:SetIntensity(20000)
        lb.PointLightComponent:SetAttenuationRadius(800)
    end)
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

    if cfg.attach == "1" and valid(body) then
        local av = get_asset(cfg.avatar or "")
        if not valid(av) then log("avatar %s not found", tostring(cfg.avatar)); return end
        local ident = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = 0, Y = 0, Z = 0 }, Scale3D = { X = 1, Y = 1, Z = 1 } }
        avatar_comp = pawn:AddComponentByClass(StaticFindObject("/Script/Engine.SkeletalMeshComponent"), true, ident, false)
        avatar_comp:K2_AttachToComponent(body, FName("None"), 2, 2, 2, false) -- EAttachmentRule::SnapToTarget
        avatar_comp:SetSkeletalMeshAsset(av)
        dress(avatar_comp)
        avatar_comp:SetLeaderPoseComponent(body, true, false)
        log("avatar attached: %s leader %s", avatar_comp:GetFullName(), body:GetFullName())
    end

    if cfg.hide == "1" and valid(body) then
        -- Keep the body (and its sockets, holsters and IK) fully updating while unseen.
        body.VisibilityBasedAnimTickOption = 0 -- AlwaysTickPoseAndRefreshBones
        body:SetRenderInMainPass(false)
        body:SetRenderInDepthPass(false)
        body:SetCastShadow(false)
        for _, n in ipairs({ "HeadMesh", "Gloves" }) do
            local c = comp_named(pawn, n)
            if valid(c) then c:SetRenderInMainPass(false); c:SetRenderInDepthPass(false); c:SetCastShadow(false) end
        end
        log("game body hidden from the main and depth passes; anim tick option %s", tostring(body.VisibilityBasedAnimTickOption))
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
            line = line .. string.format(" avatar off %.2f", d(a, b))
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
    log("frame %d body visible-in-main-pass %s, anim %s", idx, tostring(safe(function() return body.bRenderInMainPass end)),
        tostring(safe(function() return body:GetAnimInstance():GetFName():ToString() end)))
end

local function third_person_shot(idx)
    pcall(report, idx)
    local loc = body and body:K2_GetComponentLocation() or pawn:K2_GetActorLocation()
    local fwd = pawn:GetActorForwardVector()
    local yaw = math.deg(math.atan(fwd.Y, fwd.X))
    local d = tonumber(cfg.shot_distance or "260") or 260
    local cl = { X = loc.X + fwd.X * d, Y = loc.Y + fwd.Y * d, Z = loc.Z + 110 }
    local name = cfg.shotname or "avatar"
    capture(string.format("%s-%02d.png", name, idx), cl, yaw + 180, -12, pawn)
    -- And from the side, to judge depth.
    local sl = { X = loc.X - fwd.Y * d, Y = loc.Y + fwd.X * d, Z = loc.Z + 110 }
    capture(string.format("%s-%02d-side.png", name, idx), sl, yaw - 90, -12, pawn)
    if idx == 0 then capture(string.format("%s-%02d-scene.png", name, idx), cl, yaw + 180, -12, nil) end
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
        elseif state.phase == "wait" then
            if not valid(pawn) then pawn = p end -- keeps a spawned pawn
            if valid(pawn) and os.time() - state.pawn_at >= DELAY then
                state.phase = "run"; state.run_at = os.time()
                local ok, err = pcall(setup)
                if not ok then log("setup failed: %s", tostring(err)) end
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
    if QUIT_AFTER > 0 and t >= QUIT_AFTER and not state.quitting then
        state.quitting = true
        log("quit_after reached")
        ExecuteInGameThread(function() console("quit") end)
        return true
    end
    return false
end)
