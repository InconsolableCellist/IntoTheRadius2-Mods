-- ItR2Avatar dev test harness. Loaded by main.lua only in the dev game copy
-- (C:\dev\itr2-mod\game), never from a real install, and never packaged.
-- It drives test runs: loads the save, waits for the level, captures shots,
-- scripts key presses, fakes controller transforms, and quits.
--
-- Reads C:\dev\itr2-mod\control\avatar.txt (key=value lines), e.g.
--   continue_profile=0  wait_ready=1  delay=5  shots=3  interval=5  quit_after=170
--   shotname=s10  spawn_standin=1  cam_z=165  close_menu=1  fp=1  gearfit=1
--   script=1   scripted F2/F3, avatars.txt edit, faked late-join name and T-pose
local M = ...
-- The game's 1.3 beta gave CreateRenderTarget2D one parameter more; UE4SS wants the exact number.
local function new_target(krl, pc)
    local black = { R = 0, G = 0, B = 0, A = 1 }
    local ok, rt = pcall(function() return krl:CreateRenderTarget2D(pc, 1280, 720, 2, black, false, false) end)
    if ok then return rt end
    return krl:CreateRenderTarget2D(pc, 1280, 720, 2, black, false, false, false)
end
local log, safe, valid, get_asset, comp_named = M.log, M.safe, M.valid, M.get_asset, M.comp_named
local cfg = {}
-- The second game copy (C:\dev\itr2-mod\game2, the network test client) has its own file.
local CLIENT = M.MODDIR:lower():find("\\game2\\", 1, true) ~= nil
do
    local f = io.open(CLIENT and [[C:\dev\itr2-mod\control\avatar-client.txt]] or [[C:\dev\itr2-mod\control\avatar.txt]], "r")
    if f then
        for line in f:lines() do
            local k, v = line:match("^%s*([^=]-)%s*=%s*(.-)%s*$")
            if k and k ~= "" and not line:match("^%s*#") then cfg[k] = v end
        end
        f:close()
    end
end
log("harness: started%s", CLIENT and " (network test client copy)" or "")
-- elbow_out / elbow_back / elbow_hand / elbow_rate: try other elbow pole weights (main.lua ELBOW).
for _, k in ipairs({ "out", "back", "hand", "rate" }) do
    local v = tonumber(cfg["elbow_" .. k] or "")
    if v and M.ELBOW then M.ELBOW[k] = v end
end
if M.ELBOW then log("elbow pole: out %.2f, back %.2f, hand %.2f, rate %.0f", M.ELBOW.out, M.ELBOW.back, M.ELBOW.hand, M.ELBOW.rate) end
local function apply(p, is_local, name) return M.apply(p, is_local, name) end

local DELAY = tonumber(cfg.delay or "10") or 10
local QUIT_AFTER = tonumber(cfg.quit_after or "0") or 0
local SHOTS = tonumber(cfg.shots or "0") or 0
local INTERVAL = tonumber(cfg.interval or "2") or 2
local SHOTDIR = [[C:\dev\itr2-mod\shots]]
local function console(cmd)
    local pc = FindFirstOf("PlayerController")
    local ksl = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    if valid(pc) and valid(ksl) then ksl:ExecuteConsoleCommand(pc, cmd, pc); log("console: %s", cmd); return true end
    return false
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
        capture_rt = new_target(krl, pc)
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
        for _, a in ipairs(SHOW_ALSO or {}) do if valid(a) then safe(function() cc:ShowOnlyActorComponents(a, true) end) end end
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
local state = { phase = "menu", t0 = os.time() }
local body, pawn, avatar_comp, avatar_fp, standin = nil, nil, nil, nil, nil
local shots_done, next_shot = 0, 0
local move_step = 0

local function find_pawn()
    local pc = nil
    for _, c in ipairs(FindAllOf("PlayerController") or {}) do
        if valid(c) and safe(function() return c:IsLocalController() end) == true then pc = c; break end
    end
    if not valid(pc) or not valid(pc.Pawn) then return nil end
    return pc.Pawn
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
    if not valid(capture_rt) then capture_rt = new_target(krl, pc) end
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
    if cfg.headtest == "1" and valid(avatar_fp) then
        -- The owner-only copy alone, from its front and side: as built (frame 0), then as a leader-pose follower (frame 1).
        if idx == 1 then
            avatar_fp:UnHideBoneByName(FName("Head")); avatar_fp:SetLeaderPoseComponent(avatar_comp, true, false); avatar_fp:HideBoneByName(FName("Head"), 0)
        end
        log("headtest %d: hidden on owner copy %s, on full avatar %s", idx, tostring(avatar_fp:IsBoneHiddenByName(FName("Head"))), tostring(avatar_comp:IsBoneHiddenByName(FName("Head"))))
        local h = avatar_comp:GetSocketLocation(FName("Head"))
        local f = pawn:GetActorForwardVector()
        local y = math.deg(math.atan(f.Y, f.X))
        avatar_comp:SetVisibility(false, false); avatar_fp:SetOnlyOwnerSee(false)
        pcall(capture, string.format("%s-%02d-head-front.png", cfg.shotname, idx), { X = h.X + f.X * 110, Y = h.Y + f.Y * 110, Z = h.Z + 10 }, y + 180, -8, pawn)
        pcall(capture, string.format("%s-%02d-head-side.png", cfg.shotname, idx), { X = h.X - f.Y * 110, Y = h.Y + f.X * 110, Z = h.Z + 10 }, y - 90, -8, pawn)
        avatar_comp:SetVisibility(true, false); avatar_fp:SetOnlyOwnerSee(true)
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

-- armtest=1: a gun in the right hand, both hands held in front and moved; logs how far each
-- copy of the hand slips against the gun, the elbow, and captures the grip and the arms.
local arm = { n = 0 }
local function vsub(a, b) return { X = a.X - b.X, Y = a.Y - b.Y, Z = a.Z - b.Z } end
local function vdot(a, b) return a.X * b.X + a.Y * b.Y + a.Z * b.Z end
local function vlen(a) return math.sqrt(vdot(a, a)) end
local function bone(c, n) return c:GetSocketLocation(FName(n)) end
local function in_actor(a, p)
    local d = vsub(p, a:K2_GetActorLocation())
    return { X = vdot(d, a:GetActorForwardVector()), Y = vdot(d, a:GetActorRightVector()), Z = vdot(d, a:GetActorUpVector()) }
end
-- Static poses after the moving part: forward, out (per side), up from the pawn root, pitch, yaw in, roll.
local ARM_POSES = {
    { "aim", 48, 6, 142, 80, 5, 0 }, { "sides", 6, 27, 82, 0, 0, 0 }, { "ready", 30, 12, 120, 60, 25, 0 },
    { "up", 25, 25, 195, 150, 0, 0 }, { "shoulder", -2, 16, 152, 150, 0, 0 }, { "crossed", 26, -14, 118, 45, 50, 0 },
}
local function arm_static(q)
    local o, f, r = pawn:K2_GetActorLocation(), pawn:GetActorForwardVector(), pawn:GetActorRightVector()
    local yaw = math.deg(math.atan(f.Y, f.X))
    for side, sy in pairs({ ["Left Grip Motion Controller"] = -1, ["Right Grip Motion Controller"] = 1 }) do
        local mc = comp_named(pawn, side)
        local rt = q[3] * sy
        safe(function() mc:K2_SetWorldLocationAndRotation({ X = o.X + f.X * q[2] + r.X * rt, Y = o.Y + f.Y * q[2] + r.Y * rt, Z = o.Z + q[4] },
            { Pitch = q[5], Yaw = yaw - q[6] * sy, Roll = q[7] * sy }, false, {}, true) end)
    end
end
local function arm_pose(phase, roll)
    for side, sy in pairs({ ["Left Grip Motion Controller"] = -1, ["Right Grip Motion Controller"] = 1 }) do
        local mc = comp_named(pawn, side)
        if valid(mc) then
            local o, f, r = pawn:K2_GetActorLocation(), pawn:GetActorForwardVector(), pawn:GetActorRightVector()
            local fw, rt, up = 30 + 6 * math.sin(phase), 14 * sy + 5 * math.sin(phase * 0.7), 118 + 5 * math.sin(phase * 1.3)
            local yaw = math.deg(math.atan(f.Y, f.X))
            safe(function() mc:K2_SetWorldLocationAndRotation({ X = o.X + f.X * fw + r.X * rt, Y = o.Y + f.Y * fw + r.Y * rt, Z = o.Z + up },
                { Pitch = 0, Yaw = yaw - 15 * sy, Roll = roll * sy }, false, {}, true) end)
        end
    end
end
local function angle(a, b) return math.deg(math.acos(math.max(-1, math.min(1, vdot(a, b) / (vlen(a) * vlen(b) + 1e-9))))) end
local function arm_report(tag)
    local rec = APPLIED[pawn:GetFullName()]
    for _, sd in ipairs({ "l", "r" }) do
        for _, e in ipairs({ { "game", body }, { "avatar", rec.comp } }) do
            local s, b, h, m = bone(e[2], "upperarm_" .. sd), bone(e[2], "lowerarm_" .. sd), bone(e[2], "hand_" .. sd), bone(e[2], "middle_01_" .. sd)
            local r = pawn:GetActorRightVector()
            local sign = sd == "l" and -1 or 1
            log("arm %s %s %s: elbow %.0f deg, elbow out %.1f cm, down %.1f cm from the shoulder, wrist bend %.0f deg, hand (%.0f %.0f %.0f)", tag, sd, e[1],
                angle(vsub(s, b), vsub(h, b)), sign * vdot(vsub(b, s), r), s.Z - b.Z, angle(vsub(h, b), vsub(m, h)), h.X, h.Y, h.Z)
        end
    end
end
local function curl(c, f, sd)
    local a, b, d, h = bone(c, f .. "_01_" .. sd), bone(c, f .. "_02_" .. sd), bone(c, f .. "_03_" .. sd), bone(c, "hand_" .. sd)
    return string.format("%s %.0f/%.0f", f, angle(vsub(a, h), vsub(b, a)), angle(vsub(b, a), vsub(d, b)))
end
local function arm_shots(tag, focus, dist)
    local f = pawn:GetActorForwardVector()
    local y0 = math.deg(math.atan(f.Y, f.X))
    local rec = APPLIED[pawn:GetFullName()]
    if valid(rec.fp) then rec.fp:SetVisibility(false, false) end
    for _, off in ipairs({ 0, 90, -90, 160 }) do
        local yy = math.rad(y0 + off)
        pcall(capture, string.format("%s-%s-%d.png", cfg.shotname, tag, off), { X = focus.X + math.cos(yy) * dist, Y = focus.Y + math.sin(yy) * dist, Z = focus.Z + dist * 0.15 }, y0 + off + 180, -8, pawn)
    end
    if valid(rec.fp) then rec.fp:SetVisibility(true, false) end
end
-- How far what hangs on the hidden arms sits from the avatar's arm bones (distance to the bone's line).
local function arm_hung(tag)
    local rec = APPLIED[pawn:GetFullName()]
    local function off(c, m, a, b)
        local p, q, r = c:K2_GetComponentLocation(), bone(m, a), bone(m, b)
        local u, v = vsub(r, q), vsub(p, q); local k = vdot(v, u) / vdot(u, u)
        return vlen({ X = v.X - k * u.X, Y = v.Y - k * u.Y, Z = v.Z - k * u.Z })
    end
    for so, c in pairs(arm.hung or {}) do
        local sd = so:sub(-1)
        log("hung %s %s: %.1f cm off the game's forearm, %.1f cm off the avatar's; elbows %.1f cm apart", tag, so, off(c, body, "lowerarm_" .. sd, "hand_" .. sd),
            off(c, rec.comp, "lowerarm_" .. sd, "hand_" .. sd), vlen(vsub(bone(body, "lowerarm_" .. sd), bone(rec.comp, "lowerarm_" .. sd))))
    end
    local st = comp_named(pawn, "Stripe_R")
    if valid(st) then log("hung %s patch: %.1f cm off the avatar's upper arm, on %s", tag, off(st, rec.comp, "upperarm_r", "lowerarm_r"), st:GetAttachSocketName():ToString()) end
end
local function arm_start()
    local ph = pawn.PhysicsHandRight
    log("armtest: physics hand %s parent %s", ph:GetFullName(), tostring(safe(function() return ph:GetAttachParent():GetFullName() end)))
    local pl, gun, gd = pawn:K2_GetActorLocation(), nil, 1e18
    for _, a in ipairs(FindAllOf("RadiusFirearmBase") or {}) do
        local l = safe(function() return a:K2_GetActorLocation() end)
        local n = safe(function() return a:GetFullName() end) or ""
        if l then local d = vlen(vsub(l, pl)); if d < gd then gun, gd = a, d end end
    end
    arm.gun = gun; SHOW_ALSO = { gun }; arm.hung = {}
    if valid(gun) then
        log("armtest: ForceGrab %s", tostring(safe(function() pawn.PlayerGrip:ForceGrab(1, gun); return true end)))
    end
    for i = 0, body:GetNumChildrenComponents() - 1 do
        local c = body:GetChildComponent(i)
        if valid(c) then
            local rl, so = c.RelativeLocation, c:GetAttachSocketName():ToString()
            log("armtest child: %s (%s) of %s on %s, parent bone %s, rel (%.1f %.1f %.1f)", c:GetFName():ToString(), c:GetClass():GetFName():ToString(), safe(function() return c:GetOwner():GetFName():ToString() end) or "?",
                so, safe(function() return body:GetSocketBoneName(FName(so)):ToString() end) or "?", rl.X, rl.Y, rl.Z)
            if so:find("^lowerarm") then SHOW_ALSO[#SHOW_ALSO + 1] = c:GetOwner(); arm.hung[so:sub(1, 10)] = c end
        end
    end
    arm.t0 = os.clock(); arm.on = true; arm.stats = {}
end
local function arm_tick()
    if not arm.on or not valid(pawn) then return end
    local t = os.clock() - arm.t0
    local rec = APPLIED[pawn:GetFullName()]
    if not rec or not valid(rec.comp) then return end
    -- Read last frame's result first, then move on.
    if t > 6 and t < 14 and valid(arm.gun) then
        local ph = pawn.PhysicsHandRight
        for k, c in pairs({ phys = ph, game = body, avatar = rec.comp, fp = rec.fp }) do
            local p = in_actor(arm.gun, bone(c, "hand_r"))
            local s = arm.stats[k] or { n = 0, X = 0, Y = 0, Z = 0, X2 = 0, Y2 = 0, Z2 = 0 }
            s.n = s.n + 1
            for _, ax in ipairs({ "X", "Y", "Z" }) do s[ax] = s[ax] + p[ax]; s[ax .. "2"] = s[ax .. "2"] + p[ax] ^ 2 end
            arm.stats[k] = s
        end
        if t > 8 and t < 9 then
            local mc = comp_named(pawn, "Right Grip Motion Controller")
            local c_, p_, g_, a_, b_, o_ = mc:K2_GetComponentLocation(), bone(ph, "hand_r"), bone(body, "hand_r"), bone(rec.comp, "hand_r"), body:K2_GetComponentLocation(), pawn:K2_GetActorLocation()
            arm.trace = arm.trace or {}
            arm.trace[#arm.trace + 1] = string.format("%.4f %.2f %.2f %.2f %.2f %.2f %.2f | %.2f %.2f %.2f %.2f %.2f %.2f", t, c_.Z, p_.Z, g_.Z, a_.Z, b_.Z, o_.Z, c_.X, p_.X, g_.X, a_.X, b_.X, o_.X)
        end
        for _ = 1, 1 do safe(function() pawn:AddMovementInput(pawn:GetActorForwardVector(), math.sin(t * 2) > 0 and 1.0 or -1.0, true) end) end
    end
    local moving = t > 6 and t < 14
    arm_pose(moving and t * 5 or 0, t >= 17 and 90 or 0)
    if t >= 5 and not arm.s1 then
        arm.s1 = true; arm_report("gun, palms in")
        local ph = pawn.PhysicsHandRight
        log("armtest: grip alpha %.2f, state %s, gun parent %s", ph.GripAlpha, tostring(safe(function() return ph.HandAnimState end)), tostring(safe(function() return arm.gun:K2_GetRootComponent():GetAttachParent():GetFullName() end)))
        for k, c in pairs({ phys = ph, game = body, avatar = rec.comp }) do
            log("curl %s: %s %s %s %s %s", k, curl(c, "thumb", "r"), curl(c, "index", "r"), curl(c, "middle", "r"), curl(c, "ring", "r"), curl(c, "pinky", "r"))
        end
        for _, f in ipairs({ "thumb", "index", "middle", "ring", "pinky" }) do
            local g, a = {}, {}
            for k = 1, 3 do g[k], a[k] = bone(body, f .. "_0" .. k .. "_r"), bone(rec.comp, f .. "_0" .. k .. "_r") end
            log("curl direction %s: avatar off the game's by %.0f and %.0f deg", f, angle(vsub(g[2], g[1]), vsub(a[2], a[1])), angle(vsub(g[3], g[2]), vsub(a[3], a[2])))
        end
        arm_shots("grip", bone(rec.comp, "middle_01_r"), 48)
    end
    if t >= 14.5 and not arm.s2 then
        arm.s2 = true
        local f = io.open([[C:\dev\itr2-mod\logs\armtrace.txt]], "w")
        f:write("t ctrl phys game avatar body pawn (Z | X)\n" .. table.concat(arm.trace or {}, "\n")); f:close()
        for k, s in pairs(arm.stats) do
            local function sd(a) return math.sqrt(math.max(0, s[a .. "2"] / s.n - (s[a] / s.n) ^ 2)) end
            log("slip %s hand against the gun over %d samples: mean (%.2f %.2f %.2f), spread (%.2f %.2f %.2f) cm", k, s.n, s.X / s.n, s.Y / s.n, s.Z / s.n, sd("X"), sd("Y"), sd("Z"))
        end
    end
    if t >= 19 and not arm.s3 then
        arm.s3 = true; arm_report("palms up"); arm_hung("palms up"); arm_shots("palms", bone(rec.comp, "spine_04"), 110)
        arm.pose_i = 1; arm.pose_t = t
    end
    if arm.pose_i and t > 19.1 then
        local q = ARM_POSES[arm.pose_i]
        if q then
            arm_static(q)
            if t - arm.pose_t > 2 then
                arm_report(q[1]); arm_hung(q[1]); arm_shots(q[1], bone(rec.comp, "spine_04"), 120)
                arm.pose_i = arm.pose_i + 1; arm.pose_t = t
            end
            return
        end
        log("armtest cost: %.3f ms per frame over %d frames", 1000 * (M.arm_time or 0) / math.max(1, M.arm_frames or 1), M.arm_frames or 0)
        log("armtest done"); arm.on = false; arm.done = true
        console("quit")
    end
end
-- necktest=1: the VR camera is turned (yaw, pitch, roll) and held; each pose logs how the game
-- body's and the avatar's neck and head bones turn, the knees, and where the watch is.
local neck = {}
local NECK_POSES = { { "ahead", 0, 0, 0 }, { "left 60", 0, -60, 0 }, { "right 60", 0, 60, 0 }, { "down 50", -50, 0, 0 },
    { "up 30", 30, 0, 0 }, { "tilt 25", 0, 0, 25 }, { "down-left", -40, -45, 0 }, { "low 140", 0, 0, 0, 140 }, { "low 120", 0, 0, 0, 120 } }
if cfg.turn_test == "1" then -- turning around: the head yaws 180 degrees in 1.5 s, the game's body follows
    table.insert(NECK_POSES, 2, { "turn", 0, 0, 0, nil, 180 })
end
local function quat_fwd(c, n) -- a bone's axes in world space
    local t = c:GetSocketTransform(FName(n), 0)
    local kml = StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
    local r = kml:Quat_Rotator(t.Rotation)
    return kml:GetForwardVector(r), kml:GetUpVector(r), kml:GetRightVector(r), t.Translation
end
local function chain(c, from)
    local out, n = {}, FName(from)
    for _ = 1, 8 do
        local nm = n:ToString()
        if nm == "None" or nm == "" then break end
        out[#out + 1] = nm
        if nm:find("spine_0[1-3]") then break end
        n = c:GetParentBone(n)
    end
    return out
end
local function neck_report(tag)
    local rec = APPLIED[pawn:GetFullName()]
    local cam = comp_named(pawn, "VR Replicated Camera")
    local cf = cam:GetForwardVector()
    for _, e in ipairs({ { "game", body, "head" }, { "avatar", rec.comp, "Head" } }) do
        local c = e[2]
        local hn = c:GetBoneIndex(FName(e[3])) >= 0 and e[3] or (e[3] == "head" and "Head" or "head")
        local names = chain(c, hn)
        local parts = {}
        for i = 1, #names - 1 do
            local f1, u1 = quat_fwd(c, names[i]); local f2, u2 = quat_fwd(c, names[i + 1])
            parts[#parts + 1] = string.format("%s %.0f", names[i], math.max(angle(f1, f2) - (neck.rest[e[1] .. names[i]] or 0), angle(u1, u2) - (neck.rest[e[1] .. names[i] .. "u"] or 0)))
            if tag == "ahead" then neck.rest[e[1] .. names[i]] = angle(f1, f2); neck.rest[e[1] .. names[i] .. "u"] = angle(u1, u2) end
        end
        -- Which bone axis looks the camera's way: the one that matches best.
        local hf, hu, hr, hp = quat_fwd(c, hn)
        local best = 999
        for _, v in ipairs({ hf, hu, hr, { X = -hf.X, Y = -hf.Y, Z = -hf.Z }, { X = -hu.X, Y = -hu.Y, Z = -hu.Z }, { X = -hr.X, Y = -hr.Y, Z = -hr.Z } }) do best = math.min(best, angle(v, cf)) end
        neck.axis = neck.axis or {}
        local cp = cam:K2_GetComponentLocation()
        log("neck %s %s: turn by bone (from rest) %s; head %.1f cm from the camera", tag, e[1], table.concat(parts, ", "), vlen(vsub(hp, cp)))
    end
    -- Facing: the avatar's head against the game's, as each looked in the rest pose.
    do -- the helmet slot against the avatar's head: constant when it is fixed to it
        local hs = safe(function() return pawn.HeadSlotSocket end)
        if valid(hs) then
            local kml = StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
            local r = kml:MakeRelativeTransform(hs:K2_GetComponentToWorld(), rec.comp:GetSocketTransform(FName("Head"), 0))
            local q = kml:Quat_Rotator(r.Rotation)
            log("helmet %s: slot on %s, from the avatar's head (%.1f %.1f %.1f) turned (%.0f %.0f %.0f)", tag,
                tostring(safe(function() return hs:GetAttachParent():GetFName():ToString() end)), r.Translation.X, r.Translation.Y, r.Translation.Z, q.Pitch, q.Yaw, q.Roll)
        end
    end
    local gf = { quat_fwd(body, "head") }; local af = { quat_fwd(rec.comp, "Head") }
    if tag == "ahead" then neck.g0, neck.a0 = gf, af end
    local function turned(now, rest) return angle(now[1], rest[1]), angle(now[2], rest[2]) end
    local gy, gu = turned(gf, neck.g0); local ay, au = turned(af, neck.a0)
    log("neck %s: head turned %.0f/%.0f deg (game), %.0f/%.0f (avatar) from ahead; pelvis z game %.1f avatar %.1f", tag, gy, gu, ay, au, bone(body, "pelvis").Z, bone(rec.comp, "pelvis").Z)
    if tag == "ahead" then
        local ps = safe(function() return pawn.PlayerState end)
        local cfgo = FindFirstOf("PlayerConfig")
        local ai = safe(function() return body:GetAnimInstance() end)
        local ls = valid(ai) and safe(function() local v = ai.LegsScale; return string.format("%.3f %.3f %.3f", v.X, v.Y, v.Z) end)
        log("body height: player %s, default %s (min %s, max %s); game LegsScale %s, leg height %s",
            tostring(valid(ps) and safe(function() return ps.CharacterBodyHeight end)), tostring(valid(cfgo) and cfgo.DefaultCharacterBodyHeight),
            tostring(valid(cfgo) and cfgo.MinCharacterBodyHeight), tostring(valid(cfgo) and cfgo.MaxCharacterBodyHeight), tostring(ls),
            tostring(valid(ai) and safe(function() return ai.LegHeight end)))
        do -- the torso: avatar against game, in the pawn's frame (forward, up), cm
            local f, u = pawn:GetActorForwardVector(), pawn:GetActorUpVector()
            local parts = {}
            for _, bn in ipairs({ "pelvis", "spine_03", "spine_04", "neck_01", "upperarm_l", "Head" }) do
                local okg, g = pcall(bone, body, bn); local oka, a = pcall(bone, rec.comp, bn)
                if okg and oka then
                    local d = vsub(a, g)
                    parts[#parts + 1] = string.format("%s %+.1f fwd %+.1f up", bn, vdot(d, f), vdot(d, u))
                end
            end
            log("torso offset (avatar - game): %s", table.concat(parts, ", "))
            for _, cn in ipairs({ "Head_Slot_Parent", "HeadSlotSocket" }) do -- where a helmet hangs
                local hc = safe(function() return pawn[cn] end)
                if valid(hc) then
                    local par = safe(function() return hc:GetAttachParent():GetFName():ToString() end)
                    local sock = safe(function() return hc:GetAttachSocketName():ToString() end)
                    local w = hc:K2_GetComponentLocation()
                    local dg, da = vsub(w, bone(body, "head")), vsub(w, bone(rec.comp, "Head"))
                    log("helmet %s: on %s socket %s; from the game's head %+.1f fwd %+.1f up, from the avatar's %+.1f fwd %+.1f up", cn, tostring(par), tostring(sock),
                        vdot(dg, f), vdot(dg, u), vdot(da, f), vdot(da, u))
                end
            end
            for _, e in ipairs({ { "game", body }, { "avatar", rec.comp } }) do
                local out = {}
                for _, bn in ipairs({ "root", "Root", "pelvis", "spine_01", "thigh_l", "calf_l", "foot_l" }) do
                    local ok, t = pcall(function() return e[2]:GetSocketTransform(FName(bn), 2) end)
                    if ok and t and e[2]:GetBoneIndex(FName(bn)) >= 0 then
                        out[#out + 1] = string.format("%s at (%.1f %.1f %.1f) scale %.3f", bn, t.Translation.X, t.Translation.Y, t.Translation.Z, t.Scale3D.X)
                    end
                end
                local rl = e[2].RelativeLocation
                log("component space %s (relative %.1f %.1f %.1f): %s", e[1], rl.X, rl.Y, rl.Z, table.concat(out, ", "))
            end
        end
        for _, e in ipairs({ { "game", body }, { "avatar", rec.comp } }) do
            local c = e[2]
            log("legs %s: thigh %.1f, calf %.1f, pelvis-thigh %.1f, ankle-floor %.1f cm, pelvis %.1f above the left ankle", e[1],
                vlen(vsub(bone(c, "thigh_l"), bone(c, "calf_l"))), vlen(vsub(bone(c, "calf_l"), bone(c, "foot_l"))),
                vlen(vsub(bone(c, "pelvis"), bone(c, "thigh_l"))), bone(c, "foot_l").Z - pawn:K2_GetActorLocation().Z, bone(c, "pelvis").Z - bone(c, "foot_l").Z)
        end
    end
    for _, sd in ipairs({ "l", "r" }) do
        local g = angle(vsub(bone(body, "thigh_" .. sd), bone(body, "calf_" .. sd)), vsub(bone(body, "foot_" .. sd), bone(body, "calf_" .. sd)))
        local a = angle(vsub(bone(rec.comp, "thigh_" .. sd), bone(rec.comp, "calf_" .. sd)), vsub(bone(rec.comp, "foot_" .. sd), bone(rec.comp, "calf_" .. sd)))
        log("knee %s %s: game %.0f deg, avatar %.0f deg (180 = straight)", tag, sd, g, a)
    end
    local br = safe(function() return pawn.BPC_PlayerBracelet.BraceletMesh end)
    if valid(br) then local ok, e = pcall(function()
        local w = br:K2_GetComponentLocation()
        local nb = br:GetNumBones()
        local b0 = nb > 0 and br:GetBoneName(0):ToString() or "?"
        -- Where it is drawn: its first bone (Bounds is not readable from Lua).
        local wb = nb > 0 and br:GetSocketLocation(br:GetBoneName(0)) or w
        log("watch %s: visible %s, hidden in game %s, owner no see %s, only owner %s, leader %s, %d bones (first %s), first bone %.0f cm from the avatar's left hand, %.0f from the game's; mesh %s",
            tag, tostring(br:IsVisible()), tostring(br.bHiddenInGame), tostring(br.bOwnerNoSee), tostring(br.bOnlyOwnerSee),
            tostring(safe(function() return br.LeaderPoseComponent:get():GetFName():ToString() end) or safe(function() return br.LeaderPoseComponent:GetFName():ToString() end)), nb, b0,
            vlen(vsub(wb, bone(rec.comp, "hand_l"))), vlen(vsub(wb, bone(body, "hand_l"))), tostring(safe(function() return br.SkeletalMeshAsset:GetFullName() end)))
        for _, bn in ipairs({ "hand_l", "lowerarm_l" }) do
            if br:GetBoneIndex(FName(bn)) >= 0 then log("watch %s: its %s %.1f cm from the avatar's, %.1f from the game's", tag, bn, vlen(vsub(bone(br, bn), bone(rec.comp, bn))), vlen(vsub(bone(br, bn), bone(body, bn)))) end
        end
        log("watch %s: component %.0f cm from the avatar's left hand, %.0f from the game's", tag, vlen(vsub(w, bone(rec.comp, "hand_l"))), vlen(vsub(w, bone(body, "hand_l"))))
    end); if not ok then log("watch %s: report failed: %s", tag, tostring(e)) end end
end
local function neck_tick()
    if not neck.on or not valid(pawn) then return end
    local t = os.clock() - neck.t0
    local q = NECK_POSES[neck.i]
    if not q then log("necktest done"); neck.on = false; neck.done = true; console("quit"); return end
    local cam = comp_named(pawn, "VR Replicated Camera")
    local rl = cam.RelativeLocation
    local yaw = q[3]
    if q[6] then yaw = q[6] * math.min(1, (t - neck.t) / 1.5) end
    safe(function() cam:K2_SetRelativeRotation({ Pitch = q[2], Yaw = yaw, Roll = q[4] }, false, {}, true) end)
    if q[6] and cfg.helmet_test == "1" then -- the helmet against the avatar's head, every frame of the turn
        local rec = APPLIED[pawn:GetFullName()]
        local item = safe(function() return pawn.BPC_Head_Slot.HolsteredActor end)
        if rec and valid(item) and valid(rec.comp) then
            local kml = StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
            local r = kml:MakeRelativeTransform(item:GetTransform(), rec.comp:GetSocketTransform(FName("Head"), 0))
            local rq = kml:Quat_Rotator(r.Rotation)
            neck.hmin = neck.hmin or {}
            local v = { r.Translation.X, r.Translation.Y, r.Translation.Z, rq.Pitch, rq.Yaw, rq.Roll }
            for i = 1, 6 do
                local m = neck.hmin[i] or { v[i], v[i] }
                neck.hmin[i] = { math.min(m[1], v[i]), math.max(m[2], v[i]) }
            end
        end
    end
    if cfg.mat_probe == "1" and not neck.mat_probed then -- which loaded game materials are built for morph targets
        neck.mat_probed = true
        local n, hits = 0, {}
        for _, m in ipairs(FindAllOf("Material") or {}) do
            n = n + 1
            local morph = safe(function() return m.bUsedWithMorphTargets end)
            local skel = safe(function() return m.bUsedWithSkeletalMesh end)
            if morph then hits[#hits + 1] = string.format("%s (skeletal %s, domain %s, blend %s)", m:GetFullName(), tostring(skel), tostring(safe(function() return m.MaterialDomain end)), tostring(safe(function() return m.BlendMode end))) end
        end
        log("material probe: %d materials loaded, %d built for morph targets", n, #hits)
        local ksl = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
        for _, cv in ipairs({ "r.SkinCache.CompileShaders", "r.SkinCache.Mode", "r.MorphTarget.Mode", "r.SkinCache.DefaultBehavior", "r.RayTracing", "r.Lumen.HardwareRayTracing" }) do
            log("material probe: %s = %s", cv, tostring(safe(function() return ksl:GetConsoleVariableIntValue(cv) end)))
        end
        local nm = 0
        for _, sk in ipairs(FindAllOf("SkeletalMesh") or {}) do
            local cnt = safe(function() local a = sk.MorphTargets; return a and a:GetArrayNum() end) or 0
            if cnt > 0 then
                nm = nm + 1
                local mats = {}
                safe(function()
                    local arr = sk.Materials
                    for i = 1, arr:GetArrayNum() do
                        local mi = arr[i].MaterialInterface
                        if valid(mi) then
                            local base = safe(function() return mi:GetBaseMaterial() end)
                            mats[#mats + 1] = string.format("%s morph %s", valid(base) and base:GetFName():ToString() or "?", tostring(valid(base) and safe(function() return base.bUsedWithMorphTargets end)))
                        end
                    end
                end)
                log("material probe: mesh %s has %d morph targets; materials %s", sk:GetFullName(), cnt, table.concat(mats, ", "))
            end
        end
        log("material probe: %d loaded skeletal meshes with morph targets", nm)
        local bm = get_asset("/Game/ITR2/Art/Characters/Player/Body/Body_01/Material/BaseMaterial.BaseMaterial")
        if valid(bm) then log("material probe: BaseMaterial skeletal %s morph %s", tostring(safe(function() return bm.bUsedWithSkeletalMesh end)), tostring(safe(function() return bm.bUsedWithMorphTargets end))) end
        for _, h in ipairs(hits) do log("material probe: %s", h) end
    end
    if cfg.face_test == "1" then -- face morph targets: jaw open, left eye shut, smile, every frame
        local rec = APPLIED[pawn:GetFullName()]
        if rec and valid(rec.comp) then
            for _, m in ipairs({ { "JawOpen", 0.8 }, { "EyeClosedLeft", 1.0 }, { "MouthSmileLeft", 1.0 }, { "MouthSmileRight", 1.0 } }) do
                safe(function() rec.comp:SetMorphTarget(FName(m[1]), m[2], false) end)
            end
            if not neck.face_logged then
                neck.face_logged = true
                log("face test: JawOpen reads back %s", tostring(safe(function() return rec.comp:GetMorphTarget(FName("JawOpen")) end)))
            end
        end
    end
    if cfg.dyn_test == "1" then -- dynamic bones: tail and ear tips against their parents, every frame
        local rec = APPLIED[pawn:GetFullName()]
        if rec and valid(rec.comp) then
            local inst = safe(function() return rec.comp:GetAnimInstance() end)
            if valid(inst) and cfg.dyn_off == "1" then safe(function() inst.DynAlpha = 0.0 end) end
            local kml = StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
            neck.dyn = neck.dyn or { rest = {}, max = {} }
            for _, tip in ipairs({ "Tail6", "Ear3_L", "Ear3_R" }) do
                if rec.comp:DoesSocketExist(FName(tip)) then
                    local root = tip == "Tail6" and "Tail_Rt" or (tip == "Ear3_L" and "EarRT_L" or "EarRT_R")
                    -- The root-to-tip direction in the parent bone's frame, so scale cannot inflate it: degrees from rest.
                    local par = rec.comp:GetParentBone(FName(root)):ToString()
                    local pt = rec.comp:GetSocketTransform(FName(par), 0)
                    local d0 = vsub(bone(rec.comp, tip), bone(rec.comp, root))
                    local r = kml:Quat_UnrotateVector(pt.Rotation, d0)
                    local len = vlen(r)
                    if len > 0 then r = { X = r.X / len, Y = r.Y / len, Z = r.Z / len } end
                    if q[1] == "ahead" and t - neck.t > 2.0 then neck.dyn.rest[tip] = r; neck.dyn.len = neck.dyn.len or {}; neck.dyn.len[tip] = len end
                    local o = neck.dyn.rest[tip]
                    if o then neck.dyn.max[tip] = math.max(neck.dyn.max[tip] or 0, angle(o, r)); neck.dyn.now = neck.dyn.now or {}; neck.dyn.now[tip] = angle(o, r) end
                end
            end
            if q[6] and not neck.dyn.shot and t - neck.t > 0.6 then
                neck.dyn.shot = true
                local h = bone(rec.comp, "pelvis")
                local f = pawn:GetActorForwardVector()
                local at = { X = h.X - f.X * 160 - f.Y * 90, Y = h.Y - f.Y * 160 + f.X * 90, Z = h.Z + 30 }
                pcall(capture, string.format("%s-dyn-midturn.png", cfg.shotname), at, math.deg(math.atan(h.Y - at.Y, h.X - at.X)), -10, pawn)
            end
            if t - neck.t > 2.5 and not neck.dyn.logged then
                neck.dyn.logged = true
                local parts = {}
                for _, tip in ipairs({ "Tail6", "Ear3_L", "Ear3_R" }) do parts[#parts + 1] = string.format("%s %.0f, now %.0f (len %.0f cm)", tip, neck.dyn.max[tip] or -1, neck.dyn.now and neck.dyn.now[tip] or -1, neck.dyn.len and neck.dyn.len[tip] or -1) end
                log("dynamics %s: tips swung from rest by up to (deg) %s; DynAlpha %s", q[1], table.concat(parts, ", "), tostring(valid(inst) and safe(function() return inst.DynAlpha end)))
            end
        end
    end
    if q[5] then
        local up = pawn:K2_GetActorLocation().Z + q[5] - cam:K2_GetComponentLocation().Z
        safe(function() cam:K2_SetRelativeLocation({ X = rl.X, Y = rl.Y, Z = rl.Z + up }, false, {}, true) end)
        cfg.cam_z = tostring(q[5])
    end
    arm_static(ARM_POSES[3])
    if t - neck.t > 2.5 then
        if neck.hmin then
            local w = {}
            for i = 1, 6 do w[i] = neck.hmin[i][2] - neck.hmin[i][1] end
            log("helmet during the turn: moved on the avatar's head by %.1f %.1f %.1f cm, %.0f %.0f %.0f deg (range)", w[1], w[2], w[3], w[4], w[5], w[6])
            neck.hmin = nil
        end
        neck_report(q[1])
        local rec = APPLIED[pawn:GetFullName()]
        if cfg.neck_shots == "1" then
            local h = bone(rec.comp, "Head")
            local f = pawn:GetActorForwardVector()
            local y = math.deg(math.atan(f.Y, f.X))
            if valid(rec.fp) then rec.fp:SetVisibility(false, false) end
            pcall(capture, string.format("%s-neck-%s-front.png", cfg.shotname, q[1]:gsub(" ", "")), { X = h.X + f.X * 90, Y = h.Y + f.Y * 90, Z = h.Z + 5 }, y + 180, -3, pawn)
            pcall(capture, string.format("%s-neck-%s-side.png", cfg.shotname, q[1]:gsub(" ", "")), { X = h.X - f.Y * 90, Y = h.Y + f.X * 90, Z = h.Z + 5 }, y - 90, -3, pawn)
            if cfg.finger_probe == "1" and (q[1] == "ahead" or q[1] == "left 60") then -- does a hand pose reach the avatar?
                local kml = StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
                local function curl(c, b) -- the finger's middle joint bend against its base, degrees
                    if not valid(c) or not c:DoesSocketExist(FName(b)) then return -1 end
                    local r = kml:MakeRelativeTransform(c:GetSocketTransform(FName(b), 0), c:GetSocketTransform(FName(c:GetParentBone(FName(b)):ToString()), 0))
                    local q2 = kml:Quat_Rotator(r.Rotation)
                    return math.sqrt(q2.Pitch ^ 2 + q2.Yaw ^ 2 + q2.Roll ^ 2)
                end
                local hands = {}
                for _, c in ipairs(FindAllOf("SkeletalMeshComponent") or {}) do
                    if valid(c) and c:GetOwner() == pawn or (valid(c) and safe(function() return c:GetOwner():GetOwner() == pawn end)) then
                        local ai = safe(function() return c:GetAnimInstance() end)
                        local an = valid(ai) and ai:GetClass():GetFName():ToString() or "none"
                        if q[1] == "ahead" then log("finger probe: mesh %s owner %s anim %s", c:GetFName():ToString(), c:GetOwner():GetFName():ToString(), an) end
                        if an:find("PhysHands") then hands[#hands + 1] = { c = c, ai = ai } end
                    end
                end
                for _, h in ipairs(hands) do
                    if q[1] == "ahead" then
                        log("finger probe: %s UseFingerTracking %s HandAnimState %s IsFistPressed %s", h.c:GetFName():ToString(), tostring(h.ai.UseFingerTracking), tostring(h.ai.HandAnimState), tostring(h.ai.IsFistPressed))
                    end
                end
                local bn = { "index_02_l", "index_02_r", "middle_02_l", "middle_02_r" }
                local parts = {}
                for _, b in ipairs(bn) do
                    local hb = -1
                    for _, h in ipairs(hands) do local v = curl(h.c, b); if v >= 0 then hb = v end end
                    parts[#parts + 1] = string.format("%s hand %.0f body %.0f avatar %.0f", b, hb, curl(body, b), curl(rec.comp, b))
                end
                log("finger probe %s: %s", q[1] == "ahead" and "before the fist" or "with the fist", table.concat(parts, "; "))
                if q[1] == "ahead" then
                    for _, h in ipairs(hands) do pcall(function() h.ai.IsFistPressed = true; h.ai.HandAnimState = 1 end) end
                    log("finger probe: fist pressed on %d hand anims", #hands)
                end
            end
            if cfg.cig_sweep and q[1] == "ahead" then -- mouth placements, each photographed: "fwd,up,side,pitch;..."
                local i = 0
                for v in cfg.cig_sweep:gmatch("[^;]+") do
                    i = i + 1
                    local o = {}
                    for x in v:gmatch("[^,]+") do o[#o + 1] = x end
                    for j, k in ipairs({ "mouth_forward", "mouth_up", "mouth_side", "mouth_pitch" }) do M.set_cfg(k, o[j]) end
                    M.slot_follow(rec, false); M.slot_follow(rec, true)
                    log("cig sweep %d: %s", i, v)
                    pcall(capture, string.format("%s-sweep%d-cig.png", cfg.shotname, i), { X = h.X - f.Y * 45, Y = h.Y + f.X * 45, Z = h.Z + 2 }, y - 90, -3, nil)
                    pcall(capture, string.format("%s-sweep%d-cigf.png", cfg.shotname, i), { X = h.X + f.X * 40 - f.Y * 25, Y = h.Y + f.Y * 40 + f.X * 25, Z = h.Z + 2 }, y + 180 + 32, -3, nil)
                    pcall(capture, string.format("%s-sweep%d-cigb.png", cfg.shotname, i), { X = h.X + f.X * 30 - f.Y * 30, Y = h.Y + f.Y * 30 + f.X * 30, Z = h.Z - 12 }, y + 180 + 45, 20, nil)
                end
            end
            if cfg.cig_test == "1" then -- the muzzle from the side and from the front-left, everything drawn
                pcall(capture, string.format("%s-neck-%s-cig.png", cfg.shotname, q[1]:gsub(" ", "")), { X = h.X - f.Y * 45, Y = h.Y + f.X * 45, Z = h.Z + 2 }, y - 90, -3, nil)
                pcall(capture, string.format("%s-neck-%s-cigf.png", cfg.shotname, q[1]:gsub(" ", "")), { X = h.X + f.X * 40 - f.Y * 25, Y = h.Y + f.Y * 40 + f.X * 25, Z = h.Z + 2 }, y + 180 + 32, -3, nil)
                local cg = safe(function() return pawn.BPC_AS_Mouth.AttachedActor end)
                if q[1] == "ahead" then
                    local function chain(c)
                        local out = {}
                        for _ = 1, 5 do
                            if not valid(c) then break end
                            out[#out + 1] = c:GetFName():ToString() .. "@" .. tostring(safe(function() return c:GetAttachSocketName():ToString() end))
                            c = c:GetAttachParent()
                        end
                        return table.concat(out, " < ")
                    end
                    log("cigarette chain: %s", valid(cg) and chain(cg:K2_GetRootComponent()) or "none")
                    log("mouth slot chain: %s", chain(safe(function() return pawn.MouthSlotSocket end)))
                    log("avatar has Tongue3 %s Jaw %s", tostring(rec.comp:DoesSocketExist(FName("Tongue3"))), tostring(rec.comp:DoesSocketExist(FName("Jaw"))))
                end
                if valid(cg) then
                    local cl = cg:K2_GetActorLocation()
                    local t3 = valid(rec.comp) and rec.comp:DoesSocketExist(FName("Tongue3")) and bone(rec.comp, "Tongue3") or h
                    local d = vsub(cl, t3)
                    log("cigarette %s: %.1f cm from the tongue tip (fwd %+.1f up %+.1f)", q[1], math.sqrt(vdot(d, d)), vdot(d, f), d.Z)
                else
                    log("cigarette %s: none in the mouth slot", q[1])
                end
            end
            if cfg.helmet_test == "1" then -- the head from the side, everything drawn (the helmet is its own actor)
                pcall(capture, string.format("%s-neck-%s-helmet.png", cfg.shotname, q[1]:gsub(" ", "")), { X = h.X - f.Y * 70, Y = h.Y + f.X * 70, Z = h.Z + 8 }, y - 90, -5, nil)
            end
            if q[1] == "ahead" or q[1] == "down 50" then -- the whole body from the side, at hip height
                local pl = pawn:K2_GetActorLocation()
                local rt = pawn:GetActorRightVector()
                pcall(capture, string.format("%s-neck-%s-body.png", cfg.shotname, q[1]:gsub(" ", "")), { X = pl.X + rt.X * 230, Y = pl.Y + rt.Y * 230, Z = pl.Z + 95 },
                    math.deg(math.atan(-rt.Y, -rt.X)), 0, nil)
            end
            if q[1] == "ahead" then -- the watch: the left wrist from in front and above
                local w = bone(rec.comp, "hand_l")
                pcall(capture, string.format("%s-neck-wrist.png", cfg.shotname), { X = w.X + f.X * 35, Y = w.Y + f.Y * 35, Z = w.Z + 25 }, y + 180, -35, pawn)
                pcall(capture, string.format("%s-neck-wrist-scene.png", cfg.shotname), { X = w.X + f.X * 35, Y = w.Y + f.Y * 35, Z = w.Z + 25 }, y + 180, -35, nil)
                -- as the player sees it: from the eyes, looking at the wrist (scene, the first-person copy shown)
                local cp = comp_named(pawn, "VR Replicated Camera"):K2_GetComponentLocation()
                local d = vsub(w, cp)
                if valid(rec.fp) then rec.fp:SetVisibility(true, false) end
                pcall(capture, string.format("%s-neck-wrist-eyes.png", cfg.shotname), { X = cp.X + d.X * 0.5, Y = cp.Y + d.Y * 0.5, Z = cp.Z + d.Z * 0.5 },
                    math.deg(math.atan(d.Y, d.X)), math.deg(math.atan(d.Z, math.sqrt(d.X * d.X + d.Y * d.Y))), nil)
                if valid(rec.fp) then rec.fp:SetVisibility(false, false) end
            end
            if valid(rec.fp) then rec.fp:SetVisibility(true, false) end
        end
        if neck.dyn then neck.dyn.max, neck.dyn.logged = {}, nil end
        neck.i, neck.t = neck.i + 1, t
    end
end
if cfg.necktest == "1" then
    LoopInGameThreadAfterFrames(1, function()
        local ok, e = pcall(neck_tick)
        if not ok and not neck.err then neck.err = true; log("necktest failed: %s", tostring(e)) end
        return neck.done == true
    end)
end
if cfg.armtest == "1" then
    -- Once per frame on the game thread; an 8 ms LoopAsync crashed the game (2026-12-13).
    LoopInGameThreadAfterFrames(1, function()
        local ok, e = pcall(arm_tick)
        if not ok and not arm.err then arm.err = true; log("armtest failed: %s", tostring(e)) end
        return arm.done == true
    end)
end

LoopInGameThreadWithDelay(1000, function()
    local t = os.time() - state.t0
    ExecuteInGameThread(function()
        local p = find_pawn()
        if state.phase == "menu" then
            if t % 10 == 0 then
                local w = safe(function() return FindFirstOf("World") end)
                log("t=%d world %s pawn %s", t, valid(w) and w:GetFullName() or "nil", valid(p) and p:GetClass():GetFullName() or "nil")
            end
            if valid(p) and (not state.relisten_at or os.time() - state.relisten_at > 8) then
                local cn = p:GetClass():GetFName():ToString()
                if cn:find("Gameplay") then
                    state.phase = "wait"; state.pawn_at = os.time(); pawn = p
                    log("gameplay pawn %s at %ds", p:GetFullName(), t)
                elseif cfg.continue_profile and not state.opened and t >= 12 then
                    -- Load the profile's latest single-player save, as the menu's Continue does.
                    state.opened = true
                    local gds = FindFirstOf("RadiusGameDataSubsystem")
                    local prof = tonumber(cfg.continue_profile) or 0
                    local single = cfg.coop ~= "1"
                    local ok = safe(function() return gds:Continue(prof, single) end)
                    log("Continue(profile %d, %s) -> %s", prof, single and "single" or "coop", tostring(ok))
                    if ok ~= true then
                        ok = safe(function() return gds:Continue(prof + 1, single) end)
                        log("Continue(profile %d, %s) -> %s", prof + 1, single and "single" or "coop", tostring(ok))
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
            if valid(pawn) and ready and os.time() - (state.ready_at or state.pawn_at) >= DELAY and cfg.relisten == "1" and not state.relistened then
                -- Network test host: the save is loaded (single player); open the same
                -- level again as a listen server so the client copy can join.
                state.relistened = true; state.relisten_at = os.time()
                local w = FindFirstOf("World")
                local lvl = w:GetOuter():GetFName():ToString()
                log("relisten: open %s?listen", lvl)
                console("open " .. lvl .. "?listen")
                state.phase = "menu"; state.ready_at = nil; pawn = nil
                return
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
                if cfg.armtest == "1" then local ok3, err3 = pcall(arm_start); if not ok3 then log("armtest start failed: %s", tostring(err3)) end end
                if cfg.necktest == "1" then neck.on, neck.t0, neck.t, neck.i, neck.rest = true, os.clock(), 0, 1, {} end
                if cfg.helmet_test == "1" then -- a helmet on the head slot
                    local ok, e = pcall(function()
                        local pl = pawn:K2_GetActorLocation()
                        get_asset("/Game/ITR2/BPs/Items/Equipment/Helmets/BP_Helmet_SSH_94.BP_Helmet_SSH_94")
                        local h = spawn(pawn, "/Game/ITR2/BPs/Items/Equipment/Helmets/BP_Helmet_SSH_94.BP_Helmet_SSH_94_C", { X = pl.X, Y = pl.Y, Z = pl.Z + 180 }, 0)
                        pawn.BPC_Head_Slot:InstantHolsterActor(h, {})
                        return h
                    end)
                    log("helmet test: %s", ok and ("on, " .. tostring(e and e:GetFName():ToString())) or tostring(e))
                end
                if cfg.input_probe == "1" then -- every key mapping of the game's input contexts
                    for _, ctx in ipairs({ "RadiusInputContext_Common", "RadiusInputContext_RightHanded", "RadiusInputContext_LeftHanded" }) do
                        local ok, e = pcall(function()
                            local imc = get_asset("/Game/ITR2/Configurations/Input/" .. ctx .. "." .. ctx)
                            local maps = safe(function() return imc:GetMappings() end)
                            if not maps or not maps.GetArrayNum then maps = imc.Mappings end
                            local n = 0
                            for i = 1, maps:GetArrayNum() do
                                local m = maps[i]
                                local act = safe(function() return m.Action:GetFName():ToString() end) or "?"
                                local key = safe(function() return m.Key.KeyName:ToString() end) or "?"
                                local extra = {}
                                for _, f in ipairs({ "Triggers", "Modifiers" }) do
                                    safe(function()
                                        local arr = m[f]
                                        for j = 1, arr:GetArrayNum() do extra[#extra + 1] = f:sub(1, 1) .. ":" .. arr[j]:GetClass():GetFName():ToString() end
                                    end)
                                end
                                n = n + 1
                                log("input %s: %s <- %s %s", ctx, act, key, table.concat(extra, " "))
                            end
                            return n
                        end)
                        log("input %s: %s", ctx, ok and (tostring(e) .. " mappings") or tostring(e))
                    end
                end
                if cfg.pointer_test == "1" then -- a laser pointer on its own: does it switch on and report its dot?
                    local ok, e = pcall(function()
                        local P = "/Game/ITR2/BPs/Items/Firearms/Attachments/Pointers/BP_Att_Pointer_small_Red"
                        local path = nil
                        for _, cand in ipairs({ P, "/Game/ITR2/BPs/Items/Firearms/Attachments/Pointer/BP_Att_Pointer_small_Red", "/Game/ITR2/BPs/Items/Firearms/Attachments/Illumination/BP_Att_Pointer_small_Red" }) do
                            get_asset(cand .. ".BP_Att_Pointer_small_Red")
                            if valid(StaticFindObject(cand .. ".BP_Att_Pointer_small_Red_C")) then path = cand; break end
                        end
                        if not path then return "class not found" end
                        local seen = 0
                        RegisterHook("/Game/ITR2/BPs/Items/Firearms/Attachments/Illumination/BPA_Attachment_Pointer.BPA_Attachment_Pointer_C:UpdateLaser", function(_, loc, _, d)
                            seen = seen + 1
                            if seen <= 3 or seen % 300 == 0 then
                                local l = loc:get()
                                log("pointer: UpdateLaser #%d at (%.0f %.0f %.0f), %.0f cm", seen, l.X, l.Y, l.Z, d:get())
                            end
                        end)
                        local pl = comp_named(pawn, "VR Replicated Camera"):K2_GetComponentLocation()
                        local f = pawn:GetActorForwardVector()
                        local a = spawn(pawn, path .. ".BP_Att_Pointer_small_Red_C", { X = pl.X + f.X * 40, Y = pl.Y + f.Y * 40, Z = pl.Z - 20 }, math.deg(math.atan(f.Y, f.X)))
                        safe(function() a:K2_GetRootComponent():SetSimulatePhysics(false) end)
                        local r1 = pcall(function() a:DoChangeState(true) end)
                        log("pointer: spawned %s at %s, DoChangeState(true) %s, bIsOn %s", a:GetFName():ToString(), path, tostring(r1), tostring(a.bIsOn))
                        return "ok"
                    end)
                    log("pointer test: %s", ok and tostring(e) or tostring(e))
                end
                if cfg.cig_test == "1" then -- a cigarette in the mouth slot
                    local ok, e = pcall(function()
                        local pl = pawn:K2_GetActorLocation()
                        get_asset("/Game/ITR2/BPs/Items/Consumable/BP_Cig.BP_Cig")
                        local c = spawn(pawn, "/Game/ITR2/BPs/Items/Consumable/BP_Cig.BP_Cig_C", { X = pl.X, Y = pl.Y, Z = pl.Z + 160 }, 0)
                        local sl = pawn.BPC_AS_Mouth
                        sl:SetAttachedActor(c)
                        pcall(function() sl:UpdateSocketAttachment() end)
                        local root = c:K2_GetRootComponent()
                        if not valid(root:GetAttachParent()) then -- as the game does: on the slot's parent component
                            pcall(function() root:SetSimulatePhysics(false) end)
                            c:K2_AttachToComponent(pawn.Mouth_Slot_Parent, FName("None"), 2, 2, 2, false)
                            log("cigarette test: attached by hand to Mouth_Slot_Parent")
                        end
                        return c
                    end)
                    log("cigarette test: %s", ok and ("in the mouth slot, " .. tostring(e and e:GetFName():ToString())) or tostring(e))
                end
                if tonumber(cfg.body_height or "") then -- a shorter or taller body, as the game's setting makes it
                    local ps = pawn.PlayerState
                    local ok, e = pcall(function() ps:SetCharacterBodyHeight(tonumber(cfg.body_height)) end)
                    log("body height set to %s: %s", cfg.body_height, ok and "ok" or tostring(e))
                end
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
    -- detach_at=<s>: takes the local helmet and mouth slots off whatever they are on (needs
    -- helmet_local=1). A slot without a parent made the avatar mod read the name of nothing.
    if cfg.detach_at and not state.detached and t >= (tonumber(cfg.detach_at) or 1e9) then
        state.detached = true
        ExecuteInGameThread(function()
            local pc = FindFirstOf("PlayerController")
            local p = valid(pc) and safe(function() return pc:K2_GetPawn() end)
            for _, f in ipairs({ "HeadSlotSocket", "MouthSlotSocket" }) do
                local hs = valid(p) and safe(function() return p[f] end)
                if valid(hs) then
                    log("detach test: %s, parent valid before: %s", f, tostring(valid(hs:GetAttachParent())))
                    hs:K2_DetachFromComponent(1, 1, 1, true)
                    log("detach test: %s, parent valid after: %s", f, tostring(valid(hs:GetAttachParent())))
                else log("detach test: no %s", f) end
            end
        end)
    end
    -- travel_at=<s> travel_map=<map>: a level change while the avatars run (the game crashed
    -- going through the fog to a new level, 2026-12-17).
    if cfg.travel_at and not state.travelled and t >= (tonumber(cfg.travel_at) or 1e9) then
        state.travelled = true
        log("travelling to %s", cfg.travel_map or "?")
        ExecuteInGameThread(function() console("open " .. (cfg.travel_map or "")) end)
    end
    if QUIT_AFTER > 0 and t >= QUIT_AFTER and not state.quitting then
        state.quitting = true
        log("quit_after reached")
        ExecuteInGameThread(function() console("quit") end)
        return true
    end
    return false
end)


-- Scripted player test (script=1), after setup: a late-joining stand-in whose name
-- arrives later, an avatars.txt edit picked up live, F2/F3 through their handlers
-- (no keystrokes are sent to the desktop), and the T-pose rebuild with faked
-- controller transforms. Engine screenshots with the UI ("shot showui") show the panel.
if cfg.script == "1" then
    local AV = M.MODDIR .. "avatars.txt"
    local av_orig = nil
    local real_name, real_sample = M.pawn_name, M.tpose_sample
    local done = {}
    local function at(t, key, fn)
        if done[key] or not state.run_at or os.time() - state.run_at < t then return end
        done[key] = true
        local ok, err = pcall(fn)
        log("script +%ds %s%s", t, key, ok and "" or (": FAILED " .. tostring(err)))
    end
    -- The panel as an image: scene captures leave out viewport widgets and "shot showui"
    -- writes nothing in this build, so a second copy of the panel widget is drawn by a
    -- WidgetComponent into its render target, which is exported. Same widget class,
    -- same text, so it shows what the desktop panel shows (but not where it sits).
    local wc, w2, pending = nil, nil, nil
    local function eshot(tag)
        log("script: panel %s; text: %s", tag, (M.panel.text or "nil"):gsub("\n", " | "))
        local pc = FindFirstOf("PlayerController")
        if not valid(wc) then
            local cls = StaticFindObject("/Game/ITR2/BPs/Player/WBP_PlayerDebug.WBP_PlayerDebug_C")
            local wbl = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
            w2 = wbl:Create(pc, cls, pc)
            local l = pawn:K2_GetActorLocation()
            local holder = spawn(pawn, "/Script/Engine.Actor", { X = l.X, Y = l.Y, Z = l.Z - 3000 }, 0)
            local ident = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = 0, Y = 0, Z = 0 }, Scale3D = { X = 1, Y = 1, Z = 1 } }
            wc = holder:AddComponentByClass(StaticFindObject("/Script/UMG.WidgetComponent"), false, ident, false)
            safe(function() wc.TickMode = 1 end) -- Enabled: draw although nobody looks at it
            wc:SetDrawSize({ X = 760, Y = 200 })
            wc:SetWidget(w2)
            M.style_panel(w2)
        end
        safe(function() w2.PlayerName_txt:SetText(FText(M.panel.text or "")) end)
        safe(function() wc:RequestRenderUpdate() end)
        safe(function() wc:RequestRedraw() end)
        pending = { tag = tag, due = os.clock() + 1.0 }
    end
    LoopInGameThreadWithDelay(250, function()
        if pending and os.clock() >= pending.due then
            local p = pending; pending = nil
            ExecuteInGameThread(function()
                local rt = safe(function() return wc:GetRenderTarget() end)
                if valid(rt) then
                    StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary"):ExportRenderTarget(FindFirstOf("PlayerController"), rt, SHOTDIR, (cfg.shotname or "s") .. "-panel-" .. p.tag .. ".png")
                    log("script: panel image %s written", p.tag)
                else
                    log("script: panel image %s: no render target", p.tag)
                end
            end)
        end
        return false
    end)
    M.pawn_name = function(p)
        if standin and p == standin then
            return (state.run_at and os.time() - state.run_at >= 8) and "FriendA" or nil
        end
        return real_name(p)
    end
    local function fake(kind)
        M.tpose_sample = function(rec)
            local h = rec.pawn:K2_GetActorLocation()
            local f = rec.pawn:GetActorForwardVector()
            local side = { X = -f.Y, Y = f.X }
            local head = { X = h.X, Y = h.Y, Z = h.Z + 165 }
            local out = kind == "tpose" and 80 or 25
            local z = kind == "tpose" and h.Z + 140 or h.Z + 90
            return head, { X = h.X - side.X * out, Y = h.Y - side.Y * out, Z = z }, { X = h.X + side.X * out, Y = h.Y + side.Y * out, Z = z }, h.Z
        end
    end
    LoopInGameThreadWithDelay(500, function()
        ExecuteInGameThread(function()
            if state.phase ~= "run" then return end
            at(3, "panel shot (you, stand-in without a name)", function() eshot("a") end)
            at(11, "panel shot (stand-in named FriendA, not listed)", function() eshot("b") end)
            at(12, "avatars.txt: add player.FriendA = VoltexRex", function()
                av_orig = io.open(AV, "r"):read("a")
                local f = io.open(AV, "w"); f:write(av_orig .. "\nplayer.FriendA = VoltexRex\n"); f:close()
            end)
            at(17, "panel shot (FriendA wears VoltexRex)", function() eshot("c") end)
            at(18, "capture stand-in", function() pcall(third_person_shot, 10) end)
            at(21, "F2", function() M.on_f2() end)
            at(25, "panel shot after F2", function() eshot("d"); pcall(third_person_shot, 11) end)
            at(27, "F2 again", function() M.on_f2() end)
            at(31, "panel shot after second F2", function() eshot("e"); pcall(third_person_shot, 12) end)
            at(33, "F3 (off)", function() M.on_f3() end)
            at(36, "panel shot avatar off", function() eshot("f"); pcall(third_person_shot, 13) end)
            at(38, "F3 (on)", function() M.on_f3() end)
            at(39, "real controller read", function()
                local h, l, r, fz = real_sample(M.local_rec())
                if h then
                    local yes, height, span = M.is_tpose(h, l, r, fz)
                    log("script: real head (%.0f %.0f %.0f), left (%.0f %.0f %.0f), right (%.0f %.0f %.0f), floor %.0f: T-pose %s, height %.0f, span %.0f",
                        h.X, h.Y, h.Z, l.X, l.Y, l.Z, r.X, r.Y, r.Z, fz, tostring(yes), height, span)
                else
                    log("script: real controller read: components not found")
                end
            end)
            at(40, "fake controllers: arms down", function() fake("down") end)
            at(44, "fake controllers: T-pose", function() fake("tpose") end)
            at(46, "panel shot during T-pose rebuild", function() eshot("g") end)
            at(48, "fake controllers: off", function() M.tpose_sample = real_sample end)
            at(51, "panel shot after rebuild", function() eshot("h"); pcall(third_person_shot, 14) end)
            at(53, "restore avatars.txt", function() if av_orig then local f = io.open(AV, "w"); f:write(av_orig); f:close() end end)
            at(56, "quit", function() console("quit") end)
        end)
        return false
    end)
end


-- Single-PC check of the network sync carriers (nettest=1): the hooks fire, and what
-- ServerCamera does to the camera style and to the view.
if cfg.nettest == "1" then
    local done = {}
    local function at(t, key, fn)
        if done[key] or not state.run_at or os.time() - state.run_at < t then return end
        done[key] = true
        local ok, err = pcall(fn)
        log("nettest +%ds %s%s", t, key, ok and "" or (": FAILED " .. tostring(err)))
    end
    local function cam(tag)
        local pc = FindFirstOf("PlayerController")
        local cm = pc.PlayerCameraManager
        local l = cm:GetCameraLocation()
        local r = cm:GetCameraRotation()
        local c = comp_named(pawn, "VR Replicated Camera")
        local cl = valid(c) and c:K2_GetComponentLocation() or { X = 0, Y = 0, Z = 0 }
        log("nettest %s: role %s, echoes %s, view (%.1f %.1f %.1f) rot (%.1f %.1f), camera comp (%.1f %.1f %.1f), hooks sc %s cm %s",
            tag, tostring(M.net.role), tostring(M.net.echoes), l.X, l.Y, l.Z, r.Pitch, r.Yaw, cl.X, cl.Y, cl.Z,
            tostring(M.net.hook_sc), tostring(M.net.hook_cm))
    end
    LoopInGameThreadWithDelay(500, function()
        ExecuteInGameThread(function()
            if state.phase ~= "run" then return end
            at(3, "before", function() cam("before") end)
            at(4, "ServerCamera", function() FindFirstOf("PlayerController"):ServerCamera(FName("ItR2Av1|VoltexRex")) end)
            at(5, "after ServerCamera", function() cam("after ServerCamera") end)
            at(6, "ClientMessage", function() FindFirstOf("PlayerController"):ClientMessage("ItR2Av1|T|1:Rex", FName("ItR2Av"), 0.0) end)
            at(7, "after ClientMessage", function() cam("after ClientMessage") end)
            at(8, "style ThirdPerson (control: a known style does move the view)", function() FindFirstOf("PlayerController"):ClientSetCameraMode(FName("ThirdPerson")) end)
            at(9, "after ThirdPerson", function() cam("after ThirdPerson") end)
            at(10, "style Default", function() FindFirstOf("PlayerController"):ClientSetCameraMode(FName("Default")); cam("after Default") end)
            at(11, "quit", function() console("quit") end)
        end)
        return false
    end)
end


-- Two-instance network test (netscript=1). The host (game copy) loads the save as co-op;
-- the client (game2 copy) opens the host's address (open_level=127.0.0.1). Each logs
-- its panel every 4 s; the client changes its avatar with F2/F3, the host with F2.
if cfg.netscript == "1" then
    local done = {}
    local last_panel = nil
    local function at(t, key, fn)
        if done[key] or not state.run_at or os.time() - state.run_at < t then return end
        done[key] = true
        local ok, err = pcall(fn)
        log("netscript +%ds %s%s", t, key, ok and "" or (": FAILED " .. tostring(err)))
    end
    local steps = CLIENT and {
        { 20, "F2", function() M.on_f2() end },
        { 32, "F3 (off)", function() M.on_f3() end },
        { 44, "F3 (on)", function() M.on_f3() end },
        { tonumber(cfg.net_quit or "75"), "quit", function() console("quit") end },
    } or {
        { tonumber(cfg.net_f2 or "56"), "F2 (host)", function() M.on_f2() end },
        { tonumber(cfg.net_quit or "95"), "quit", function() console("quit") end },
    }
    if cfg.net_helmet and not CLIENT then -- the host puts a helmet on, then turns around and around
        table.insert(steps, { tonumber(cfg.net_helmet), "helmet on (host)", function()
            local pl = pawn:K2_GetActorLocation()
            get_asset("/Game/ITR2/BPs/Items/Equipment/Helmets/BP_Helmet_SSH_94.BP_Helmet_SSH_94")
            local h = spawn(pawn, "/Game/ITR2/BPs/Items/Equipment/Helmets/BP_Helmet_SSH_94.BP_Helmet_SSH_94_C", { X = pl.X, Y = pl.Y, Z = pl.Z + 180 }, 0)
            pawn.BPC_Head_Slot:InstantHolsterActor(h, {})
        end })
    end
    local helm = {} -- client: the host's helmet against the host's avatar head, range over the turns
    local function helmet_watch(t)
        local t0 = tonumber(cfg.net_turn or "")
        if not t0 or t < t0 then return end
        if not CLIENT then
            if t < t0 + tonumber(cfg.net_turn_for or "24") then -- yaw steps of 45 degrees every second
                local cam = comp_named(pawn, "VR Replicated Camera")
                cam:K2_SetRelativeRotation({ Pitch = 0, Yaw = ((t - t0) * 45) % 360, Roll = 0 }, false, {}, true)
            end
            return
        end
        if t > tonumber(cfg.net_quit or "75") - 3 then
            if not helm.logged and helm.n then
                helm.logged = true
                local w = {}
                for i = 1, 6 do w[i] = helm[i][2] - helm[i][1] end
                log("netscript helmet of the host over %d s of turning: moved on the avatar's head by %.1f %.1f %.1f cm, %.0f %.0f %.0f deg (range); slot put back %d times",
                    helm.n, w[1], w[2], w[3], w[4], w[5], w[6], helm.fixes or 0)
            end
            return
        end
        for _, rec in pairs(APPLIED) do
            if not rec.is_local and not rec.none and valid(rec.comp) then
                local item = safe(function() return rec.pawn.BPC_Head_Slot.HolsteredActor end)
                if valid(item) then
                    local kml = StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
                    local r = kml:MakeRelativeTransform(item:GetTransform(), rec.comp:GetSocketTransform(FName("Head"), 0))
                    local q = kml:Quat_Rotator(r.Rotation)
                    local v = { r.Translation.X, r.Translation.Y, r.Translation.Z, q.Pitch, q.Yaw, q.Roll }
                    for i = 1, 6 do local m = helm[i] or { v[i], v[i] }; helm[i] = { math.min(m[1], v[i]), math.max(m[2], v[i]) } end
                    helm.n = (helm.n or 0) + 1
                    helm.fixes = rec.slots and rec.slots.helmet and rec.slots.helmet.fixes or -1
                end
            end
        end
    end
    LoopInGameThreadWithDelay(1000, function()
        ExecuteInGameThread(function()
            if state.phase ~= "run" then return end
            local t = os.time() - state.run_at
            if t % 4 == 0 then
                local txt = table.concat(M.panel_lines(), " | ")
                if txt ~= last_panel then
                    last_panel = txt
                    log("netscript panel +%ds: %s", t, txt)
                end
                local n = M.net
                if t % 12 == 0 then
                    log("netscript net +%ds: role %s, tx %d, rx %d, hooks sc %s cm %s, errors %d", t, tostring(n.role), n.tx, n.rx,
                        tostring(n.hook_sc), tostring(n.hook_cm), n.errors)
                end
            end
            for _, st in ipairs(steps) do at(st[1], st[2], st[3]) end
            local ok, e = pcall(helmet_watch, t)
            if not ok and not helm.err then helm.err = true; log("netscript helmet: %s", tostring(e)) end
        end)
        return false
    end)
end

-- 0.7.0 probes (probe7=1): where the game puts forearm pronation (controller rolled
-- in steps, twist about each bone's X axis logged for game body and avatar, arm
-- captured), the bracelet and gloves attachment, foot heights, a retargeter root
-- offset set at run time, and the game material against the avatar's own.
if cfg.probe7 == "1" then
    local done = {}
    local function at(t, key, fn)
        if done[key] or not state.run_at or os.time() - state.run_at < t then return end
        done[key] = true
        local ok, err = pcall(fn)
        log("probe7 +%ds %s%s", t, key, ok and "" or (": FAILED " .. tostring(err)))
    end
    local function twist(q) -- swing-twist about local X, degrees
        local a = math.deg(2 * math.atan(q.X, q.W))
        if a > 180 then a = a - 360 elseif a < -180 then a = a + 360 end
        return a
    end
    local function bone_twists(m, names)
        local out = {}
        for _, b in ipairs(names) do
            local tr = safe(function() return m:GetSocketTransform(FName(b), 3) end) -- parent bone space
            out[#out + 1] = tr and string.format("%s %.1f", b, twist(tr.Rotation)) or (b .. " ?")
        end
        return table.concat(out, ", ")
    end
    local function wpos(m, b)
        local v = safe(function() return m:GetSocketLocation(FName(b)) end)
        return v and string.format("(%.1f %.1f %.1f)", v.X, v.Y, v.Z) or "?"
    end
    local GAME = { "upperarm_l", "upperarm_twist_01_l", "lowerarm_l", "lowerarm_twist_01_l", "lowerarm_twist_02_l", "hand_l" }
    local AV = { "upperarm_l", "lowerarm_l", "lowerarm_twist_02_l", "lowerarm_twist_01_l", "hand_l" }
    local function rec() return M.local_rec() end
    local function arm_shot(tag)
        local body = comp_named(pawn, "CharacterMesh0")
        local h = body:GetSocketLocation(FName("lowerarm_l"))
        local f = pawn:GetActorForwardVector()
        local yaw = math.deg(math.atan(f.Y, f.X))
        -- from the front-left, 70 cm away, looking back at the forearm
        local s = { X = -f.Y, Y = f.X }
        local loc = { X = h.X + f.X * 55 - s.X * 35, Y = h.Y + f.Y * 55 - s.Y * 35, Z = h.Z + 10 }
        local look = math.deg(math.atan(h.Y - loc.Y, h.X - loc.X))
        capture(string.format("%s-arm-%s.png", cfg.shotname or "p7", tag), loc, look, -8, pawn)
    end
    local function log_arm(tag)
        local r = rec()
        local body = comp_named(pawn, "CharacterMesh0")
        log("probe7 arm %s: game [%s] | avatar [%s] | hand game %s avatar %s", tag, bone_twists(body, GAME),
            r and not r.none and bone_twists(r.comp, AV) or "none", wpos(body, "hand_l"), r and not r.none and wpos(r.comp, "hand_l") or "?")
    end
    local mc
    local function roll(deg)
        mc = mc or comp_named(pawn, "Left Grip Motion Controller")
        local cam = comp_named(pawn, "VR Replicated Camera")
        local cl = cam.RelativeLocation
        -- arm held out in front, a little left, at chest height; rolled about its forward axis
        mc:K2_SetRelativeLocationAndRotation({ X = cl.X + 45, Y = cl.Y - 20, Z = cl.Z - 35 }, { Pitch = 0, Yaw = 0, Roll = deg }, false, {}, true)
        local got = mc.RelativeRotation
        log("probe7 controller roll %d set; reads back pitch %.1f yaw %.1f roll %.1f", deg, got.Pitch, got.Yaw, got.Roll)
    end
    local steps = { 0, 45, 90, 135, 180, -45, -90 }
    local plan = {}
    for i, d in ipairs(steps) do
        plan[#plan + 1] = { 2 + i * 3, "roll " .. d, function() roll(d) end }
        plan[#plan + 1] = { 4 + i * 3, "measure " .. d, function() log_arm(tostring(d)); arm_shot(string.format("%+04d", d)) end }
    end
    local t0 = 4 + #steps * 3 + 2
    plan[#plan + 1] = { t0, "bracelet and gloves", function()
        local bc = pawn.BPC_PlayerBracelet
        local br = valid(bc) and bc.BraceletMesh
        if valid(br) then
            local par = br:GetAttachParent()
            log("probe7 bracelet: mesh %s, parent %s, socket %s, leader %s, rel loc (%.1f %.1f %.1f) scale (%.2f %.2f %.2f), visible %s, bones %d",
                tostring(safe(function() return br:GetSkeletalMeshAsset():GetFullName() end)),
                valid(par) and par:GetFName():ToString() or "none", br:GetAttachSocketName():ToString(),
                tostring(safe(function() local l = br.LeaderPoseComponent; return l and l:GetFName():ToString() end)),
                br.RelativeLocation.X, br.RelativeLocation.Y, br.RelativeLocation.Z, br.RelativeScale3D.X, br.RelativeScale3D.Y, br.RelativeScale3D.Z,
                tostring(br:IsVisible()), tonumber(safe(function() return br:GetNumBones() end)) or -1)
            log("probe7 bracelet world %s, near body lowerarm_l %s hand_l %s", wpos(br, "None"), wpos(comp_named(pawn, "CharacterMesh0"), "lowerarm_l"), wpos(comp_named(pawn, "CharacterMesh0"), "hand_l"))
            local r = rec()
            log("probe7 bracelet bones: lowerarm_l %s hand_l %s | avatar lowerarm_l %s hand_l %s | body hand_l %s",
                wpos(br, "lowerarm_l"), wpos(br, "hand_l"), r and wpos(r.comp, "lowerarm_l") or "?", r and wpos(r.comp, "hand_l") or "?",
                wpos(comp_named(pawn, "CharacterMesh0"), "hand_l"))
        else
            log("probe7 bracelet: not found")
        end
        local gl = comp_named(pawn, "Gloves")
        if valid(gl) then
            local par = gl:GetAttachParent()
            log("probe7 gloves: parent %s, leader %s, anim %s", valid(par) and par:GetFName():ToString() or "none",
                tostring(safe(function() local l = gl.LeaderPoseComponent; return l and l:GetFName():ToString() end)),
                tostring(safe(function() return gl:GetAnimInstance():GetFullName() end)))
        end
    end }
    plan[#plan + 1] = { t0 + 1, "feet", function()
        local body, r = comp_named(pawn, "CharacterMesh0"), rec()
        log("probe7 feet: actor Z %.1f; body foot_l %s ball_l %s foot_r %s; avatar foot_l %s foot_r %s; pelvis body %s avatar %s",
            pawn:K2_GetActorLocation().Z, wpos(body, "foot_l"), wpos(body, "ball_l"), wpos(body, "foot_r"),
            r and wpos(r.comp, "foot_l") or "?", r and wpos(r.comp, "foot_r") or "?", wpos(body, "pelvis"), r and wpos(r.comp, "pelvis") or "?")
    end }
    plan[#plan + 1] = { t0 + 8, "material: game", function()
        local f = pawn:GetActorForwardVector()
        local p = pawn:K2_GetActorLocation()
        local yaw = math.deg(math.atan(f.Y, f.X)) + 180
        capture(string.format("%s-mat-game.png", cfg.shotname or "p7"), { X = p.X + f.X * 90, Y = p.Y + f.Y * 90, Z = p.Z + 120 }, yaw, -10, pawn)
    end }
    plan[#plan + 1] = { t0 + 9, "material: switch to own", function()
        M.S().material = "own"
        for key in pairs(APPLIED) do M.take_off(key, "probe7 material") end
    end }
    plan[#plan + 1] = { t0 + 14, "material: own", function()
        local f = pawn:GetActorForwardVector()
        local p = pawn:K2_GetActorLocation()
        local yaw = math.deg(math.atan(f.Y, f.X)) + 180
        capture(string.format("%s-mat-own.png", cfg.shotname or "p7"), { X = p.X + f.X * 90, Y = p.Y + f.Y * 90, Z = p.Z + 120 }, yaw, -10, pawn)
    end }
    -- Leg IK static offset sweep (in memory, game copy only): is it world Z, and how far do the soles move?
    local function legs(z)
        local r = rec()
        local name = r.preset == "Rex_Quest_12_No_Feathers_Modified_FurCheeks" and "Rex" or r.preset
        local rtg = StaticFindObject(string.format("/Game/Mods/ItR2Avatars/%s/RTG_%s.RTG_%s", name, name, name))
        local n = 0
        rtg.ChainSettings:ForEach(function(_, cs)
            local cs_ = cs:get()
            local tc = cs_.TargetChain:ToString()
            if tc == "LeftLeg" or tc == "RightLeg" then
                local o = cs_.Settings.IK.StaticOffset
                log("probe7 leg %s static offset was (%.1f %.1f %.1f), now z %s", tc, o.X, o.Y, o.Z, tostring(z))
                cs_.Settings.IK.StaticOffset = { X = 0, Y = 0, Z = z }
                n = n + 1
            end
        end)
        log("probe7 legs: %d chains set; material slot 0 %s", n, tostring(safe(function() return r.comp:GetMaterial(0):GetFullName() end)))
        M.rebuild_local(0.5, "probe7 legs")
    end
    local function feet(tag)
        local r = rec(); local body = comp_named(pawn, "CharacterMesh0")
        log("probe7 feet %s: actor Z %.1f body foot_l %s avatar foot_l %s foot_r %s pelvis %s", tag, pawn:K2_GetActorLocation().Z,
            wpos(body, "foot_l"), r and wpos(r.comp, "foot_l") or "?", r and wpos(r.comp, "foot_r") or "?", r and wpos(r.comp, "pelvis") or "?")
    end
    plan[#plan + 1] = { t0 + 16, "legs 0", function() feet("built"); legs(0) end }
    plan[#plan + 1] = { t0 + 21, "legs +5", function() feet("offset 0"); legs(5) end }
    plan[#plan + 1] = { t0 + 26, "legs result", function() feet("offset 5") end }
    plan[#plan + 1] = { t0 + 28, "quit", function() console("quit") end }
    LoopInGameThreadWithDelay(500, function()
        ExecuteInGameThread(function()
            if state.phase ~= "run" then return end
            for _, st in ipairs(plan) do at(st[1], st[2], st[3]) end
        end)
        return false
    end)
end
