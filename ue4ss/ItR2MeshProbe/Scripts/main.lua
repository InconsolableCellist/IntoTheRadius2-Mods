-- ItR2MeshProbe: can a mesh from a file be put on screen at run time, with
-- no editor and no cooked asset? Stage-0 prototype.
--
-- Spawns an empty actor in front of the player's camera, gives it a
-- ProceduralMeshComponent (the ProceduralMeshComponent plugin is compiled
-- into the shipping exe), and fills it from Lua: first one triangle, then the
-- rest pose of an avatar read from a .navatar file with shared/navatar.lua.
-- Logs timings and what the engine reports back (section count, bounds),
-- takes an in-engine HighResShot and quits. Everything goes through UE
-- reflection (UFunctions via UE4SS), no native code.
--
-- Control file C:\dev\itr2-mod\control\mesh.txt (key=value):
--   navatar=<path>         avatar file to load (optional)
--   renderers=1,2          renderer indices to build (default: all)
--   distance=250           cm in front of the camera
--   update_test=1          time one full UpdateMeshSection of the biggest section
--   delay=20               seconds after the pawn appears before building
--   quit_after=150         seconds after load to quit
--   shot=1                 HighResShot after building
--   interchange=<file.glb>  also try a run-time Interchange import of it
--   winding=both|flip|keep triangle order (both = two-sided by duplication)

package.path = package.path .. ";" .. [[C:\dev\itr2-mod\game\IntoTheRadius2\Binaries\Win64\ue4ss\Mods\shared\?.lua]]
local nav = require("navatar")

local TAG = "[ItR2MeshProbe] "
local function log(fmt, ...) print(TAG .. string.format(fmt, ...) .. "\n") end
log("loaded")

local cfg = {}
do
    local f = io.open([[C:\dev\itr2-mod\control\mesh.txt]], "r")
    if f then
        for line in f:lines() do
            local k, v = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
            if k then cfg[k] = v end
        end
        f:close()
    end
end
for k, v in pairs(cfg) do log("control %s=%s", k, v) end
local QUIT_AFTER = tonumber(cfg.quit_after or "0") or 0
local DELAY = tonumber(cfg.delay or "20") or 20
local DIST = tonumber(cfg.distance or "250") or 250

local function safe(fn, ...)
    local ok, r = pcall(fn, ...)
    if ok then return r end
    log("error: %s", tostring(r))
    return nil
end

local function valid(o) return o ~= nil and safe(function() return o:IsValid() end) == true end

local function console(cmd)
    local ksl = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    local pc = FindFirstOf("PlayerController")
    if valid(ksl) and valid(pc) then
        log("console: %s", cmd)
        ksl:ExecuteConsoleCommand(pc, cmd, pc)
        return true
    end
    return false
end

-- Spawn a bare AActor at a transform via GameplayStatics deferred spawn.
local function spawn_actor(world_ctx, loc, rot)
    local gs = StaticFindObject("/Script/Engine.Default__GameplayStatics")
    local actor_class = StaticFindObject("/Script/Engine.Actor")
    local xf = {
        Rotation = rot, -- FQuat
        Translation = loc,
        Scale3D = { X = 1, Y = 1, Z = 1 },
    }
    local a = gs:BeginDeferredActorSpawnFromClass(world_ctx, actor_class, xf, 1, nil, 0)
    if not valid(a) then return nil end
    gs:FinishSpawningActor(a, xf, 0)
    return a
end

local function yaw_quat(yaw_deg)
    local h = math.rad(yaw_deg) / 2
    return { X = 0, Y = 0, Z = math.sin(h), W = math.cos(h) }
end

local stats = {}
local probe_actor = nil -- set by build(), read by capture()


-- Load any asset by object path, also from loose mod paks (not in the AssetRegistry).
local function get_asset(path)
    local o = safe(function() return StaticFindObject(path) end)
    if valid(o) then return o end
    local pkg, an = path:match("^(.-)%.([^./]+)$")
    local arh = StaticFindObject("/Script/AssetRegistry.Default__AssetRegistryHelpers")
    return safe(function() return arh:GetAsset({ PackageName = FName(pkg, EFindName.FNAME_Add), AssetName = FName(an, EFindName.FNAME_Add) }) end)
end

local function tex_params(mi)
    local out = {}
    safe(function()
        mi.TextureParameterValues:ForEach(function(_, e)
            local v = e:get()
            local n = v.ParameterInfo.Name:ToString()
            local t = v.ParameterValue
            out[#out + 1] = { name = n, tex = t }
        end)
    end)
    return out
end

local function scalar_names(mi)
    local out = {}
    safe(function()
        mi.ScalarParameterValues:ForEach(function(_, e)
            local v = e:get(); out[#out + 1] = v.ParameterInfo.Name:ToString() .. "=" .. string.format("%.3f", v.ParameterValue)
        end)
    end)
    return table.concat(out, " ")
end

-- Stock UE 5.5.4 cooks shaders the game (Meta's 5.5 fork) does not accept, so
-- our own materials draw as the default material. Instead, make dynamic
-- instances of a material the game already compiled for skinned meshes and
-- put our cooked textures into its base-colour parameter.
function apply_game_material(skc, path)
    local gm = get_asset(path)
    if not valid(gm) then log("gamemat %s not found", path); return end
    local m, depth = gm, 0
    local base_param, normal_param = nil, nil
    while valid(m) and depth < 6 do
        log("gamemat chain %d: %s", depth, m:GetFullName())
        for _, tp in ipairs(tex_params(m)) do
            local tn = valid(tp.tex) and tp.tex:GetFullName() or "nil"
            log("   texture param %s = %s", tp.name, tn)
            local l = tp.name:lower()
            if not base_param and (l:find("albedo") or l:find("base") or l:find("diffuse") or l:find("color")) then base_param = tp.name end
            if not normal_param and l:find("normal") then normal_param = tp.name end
        end
        local sc = scalar_names(m)
        if sc ~= "" then log("   scalars %s", sc) end
        m = safe(function() return m.Parent end); depth = depth + 1
    end
    base_param = cfg.gametex or base_param
    log("gamemat: base param %s, normal param %s", tostring(base_param), tostring(normal_param))
    if not base_param then return end
    local kml = StaticFindObject("/Script/Engine.Default__KismetMaterialLibrary")
    local flat = get_asset("/Engine/EngineMaterials/DefaultNormal.DefaultNormal")
    local n = safe(function() return skc:GetNumMaterials() end) or 0
    for i = 0, n - 1 do
        local ours = skc:GetMaterial(i)
        local tex = nil
        for _, tp in ipairs(tex_params(ours)) do if tp.name == "BaseColorTexture" then tex = tp.tex end end
        local mid = kml:CreateDynamicMaterialInstance(skc, gm, FName("ItR2Avatar_" .. i), 0)
        if valid(mid) then
            if valid(tex) then mid:SetTextureParameterValue(FName(base_param), tex) end
            if normal_param and valid(flat) then mid:SetTextureParameterValue(FName(normal_param), flat) end
            skc:SetMaterial(i, mid)
        end
        log("gamemat slot %d: texture %s -> %s", i, valid(tex) and tex:GetFullName() or "nil", valid(mid) and mid:GetFullName() or "no MID")
    end
end

local function build()
    local t0 = os.clock()
    local pc = FindFirstOf("PlayerController")
    if not valid(pc) then log("no player controller"); return false end
    local cam = pc.PlayerCameraManager
    local camLoc = valid(cam) and cam:GetCameraLocation() or nil
    local camRot = valid(cam) and cam:GetCameraRotation() or nil
    if camLoc == nil then log("no camera"); return false end
    log("camera at (%.1f, %.1f, %.1f) pitch %.1f yaw %.1f", camLoc.X, camLoc.Y, camLoc.Z, camRot.Pitch, camRot.Yaw)
    local yaw = math.rad(camRot.Yaw)
    local fx, fy = math.cos(yaw), math.sin(yaw)
    local spot = { X = camLoc.X + fx * DIST, Y = camLoc.Y + fy * DIST, Z = camLoc.Z - 150 }

    -- Actor faces the camera: avatar forward (+X after conversion) points back at it.
    local actor = spawn_actor(pc, spot, yaw_quat(camRot.Yaw + 180))
    if not valid(actor) then log("spawn failed"); return false end
    log("spawned %s", actor:GetFullName())
    probe_actor = actor
    -- The menu room is dark: a point light in front of the avatar.
    safe(function()
        local lc = StaticFindObject("/Script/Engine.PointLight")
        local lxf = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = camLoc.X + fx * (DIST - 100), Y = camLoc.Y + fy * (DIST - 100), Z = camLoc.Z }, Scale3D = { X = 1, Y = 1, Z = 1 } }
        local gs = StaticFindObject("/Script/Engine.Default__GameplayStatics")
        local la = gs:BeginDeferredActorSpawnFromClass(pc, lc, lxf, 1, nil, 0)
        gs:FinishSpawningActor(la, lxf, 0)
        la.PointLightComponent:SetIntensity(50000)
        la.PointLightComponent:SetAttenuationRadius(1000)
        log("light %s", la:GetFullName())
    end)

    local pmc_class = StaticFindObject("/Script/ProceduralMeshComponent.ProceduralMeshComponent")
    if not valid(pmc_class) then log("ProceduralMeshComponent class not found"); return false end
    local ident = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = 0, Y = 0, Z = 0 }, Scale3D = { X = 1, Y = 1, Z = 1 } }
    local pmc = actor:AddComponentByClass(pmc_class, false, ident, false)
    if not valid(pmc) then log("AddComponentByClass failed"); return false end
    log("component %s", pmc:GetFullName())
    -- A bare AActor has no root when spawned, so the spawn transform was
    -- dropped and the new component (now the root) sits at the world origin.
    -- Move the actor now that it has a root.
    safe(function()
        actor:K2_SetActorLocationAndRotation(spot, { Pitch = 0, Yaw = camRot.Yaw + 180, Roll = 0 }, false, {}, true)
    end)
    local al = safe(function() return actor:K2_GetActorLocation() end)
    if al then log("actor now at (%.1f, %.1f, %.1f)", al.X, al.Y, al.Z) end

    -- Section 0: one triangle, 1 m wide, 1.5 m up, both windings so it shows from either side.
    local tv = { { X = 0, Y = -50, Z = 150 }, { X = 0, Y = 50, Z = 150 }, { X = 0, Y = 0, Z = 250 } }
    local tn = { { X = 1, Y = 0, Z = 0 }, { X = 1, Y = 0, Z = 0 }, { X = 1, Y = 0, Z = 0 } }
    local tuv = { { X = 0, Y = 0 }, { X = 1, Y = 0 }, { X = 0.5, Y = 1 } }
    local tc = { { R = 1, G = 0, B = 0, A = 1 }, { R = 0, G = 1, B = 0, A = 1 }, { R = 0, G = 0, B = 1, A = 1 } }
    pmc:CreateMeshSection_LinearColor(0, tv, { 0, 1, 2, 0, 2, 1 }, tn, tuv, {}, {}, {}, tc, {}, false, false)
    log("triangle section created; sections now %d", pmc:GetNumSections())

    local section = 1
    if cfg.navatar and cfg.navatar ~= "" then
        local tr = os.clock()
        local f, err = nav.read(cfg.navatar)
        if not f then log("navatar read failed: %s", err); return true end
        log("navatar %s: %d nodes, %d meshes, %d renderers, read in %.2fs", f.name, #f.nodes, #f.meshes, #f.renderers, os.clock() - tr)
        local want = nil
        if cfg.renderers and cfg.renderers ~= "" then
            want = {}
            for n in cfg.renderers:gmatch("%d+") do want[tonumber(n)] = true end
        end
        local world = nav.node_world(f)
        local totalV, totalT = 0, 0
        local biggest = nil
        for ri, r in ipairs(f.renderers) do
            if want == nil or want[ri - 1] then
                local m = f.meshes[r.mesh + 1]
                local tp = os.clock()
                local P, N = nav.rest_vertices(f, r, world)
                local uv = m.uvs[1]
                for si, sub in ipairs(m.submeshes) do
                    if sub.topology == 0 and #sub.indices >= 3 then
                        -- Compact the vertices this submesh uses.
                        local remap, verts, norms, uvs, tris = {}, {}, {}, {}, {}
                        local nv = 0
                        for k, ix in ipairs(sub.indices) do
                            local j = remap[ix]
                            if j == nil then
                                j = nv; remap[ix] = j; nv = nv + 1
                                local x, y, z = nav.to_ue(P[ix * 3 + 1], P[ix * 3 + 2], P[ix * 3 + 3])
                                verts[nv] = { X = x, Y = y, Z = z }
                                local a, b, c = nav.to_ue(N[ix * 3 + 1], N[ix * 3 + 2], N[ix * 3 + 3], 1)
                                norms[nv] = { X = a, Y = b, Z = c }
                                if uv then uvs[nv] = { X = uv.data[ix * uv.dim + 1], Y = 1 - uv.data[ix * uv.dim + 2] } end
                            end
                            tris[k] = j
                        end
                        -- Unity's front faces are clockwise seen from the front; UE's
                        -- procedural mesh wants the opposite order once axes are
                        -- permuted, so reverse each triangle.
                        local winding = cfg.winding or "both"
                        if winding == "flip" then
                            for k = 1, #tris, 3 do tris[k + 1], tris[k + 2] = tris[k + 2], tris[k + 1] end
                        elseif winding == "both" then
                            local n0 = #tris
                            for k = 1, n0, 3 do
                                tris[n0 + k], tris[n0 + k + 1], tris[n0 + k + 2] = tris[k], tris[k + 2], tris[k + 1]
                            end
                        end
                        local tc0 = os.clock()
                        pmc:CreateMeshSection_LinearColor(section, verts, tris, norms, uvs, {}, {}, {}, {}, {}, false, false)
                        local dt = os.clock() - tc0
                        log("section %d: renderer %d `%s` submesh %d: %d verts, %d tris, CreateMeshSection %.3fs", section, ri - 1, r.name, si - 1, nv, #tris // 3, dt)
                        totalV, totalT = totalV + nv, totalT + #tris // 3
                        if biggest == nil or nv > biggest.nv then biggest = { section = section, nv = nv, verts = verts, norms = norms, uvs = uvs } end
                        section = section + 1
                    end
                end
                log("renderer %d done in %.2fs", ri - 1, os.clock() - tp)
            end
        end
        stats.verts, stats.tris = totalV, totalT
        if cfg.material and cfg.material ~= "" then
        local mat = safe(function() return StaticFindObject(cfg.material) end)
        if not valid(mat) then
            local pkg, an = cfg.material:match("^(.-)%.([^./]+)$")
            local arh = StaticFindObject("/Script/AssetRegistry.Default__AssetRegistryHelpers")
            mat = safe(function() return arh:GetAsset({ PackageName = FName(pkg, EFindName.FNAME_Add), AssetName = FName(an, EFindName.FNAME_Add) }) end)
        end
        log("material %s -> %s", cfg.material, valid(mat) and mat:GetFullName() or "nil")
        if valid(mat) then
            for i = 0, section - 1 do safe(function() pmc:SetMaterial(i, mat) end) end
        end
    end
    log("component visible=%s hiddenInGame=%s", tostring(safe(function() return pmc:IsVisible() end)), tostring(safe(function() return pmc.bHiddenInGame end)))
    log("avatar built: %d sections, %d verts, %d tris; engine reports %d sections", section - 1, totalV, totalT, pmc:GetNumSections())
        if cfg.update_test == "1" and biggest then
            -- One full position update of the biggest section: the per-frame cost a
            -- Lua-side CPU skinning loop would pay at minimum.
            local tu = os.clock()
            for i = 1, biggest.nv do local v = biggest.verts[i]; v.Z = v.Z + 0.5 end
            local tm = os.clock()
            pmc:UpdateMeshSection_LinearColor(biggest.section, biggest.verts, biggest.norms, biggest.uvs, {}, {}, {}, {}, {}, false)
            log("update test: section %d, %d verts: Lua loop %.4fs, UpdateMeshSection %.4fs", biggest.section, biggest.nv, tm - tu, os.clock() - tm)
        end
    end
    if cfg.pakmesh and cfg.pakmesh ~= "" then
        -- A skeletal mesh cooked by the headless editor pipeline, mounted from ~mods.
        local t1 = os.clock()
        -- UE4SS's LoadAsset only finds assets the game's AssetRegistry knows,
        -- and a mod pak's assets are not in it. FAssetData::GetAsset loads by
        -- path regardless (the trick BPModLoaderMod uses).
        local pkg, an = cfg.pakmesh:match("^(.-)%.([^./]+)$")
        local arh = StaticFindObject("/Script/AssetRegistry.Default__AssetRegistryHelpers")
        local skm = safe(function()
            return arh:GetAsset({ PackageName = FName(pkg, EFindName.FNAME_Add), AssetName = FName(an, EFindName.FNAME_Add) })
        end)
        log("pak mesh %s -> %s (%.3fs)", cfg.pakmesh, valid(skm) and skm:GetFullName() or "nil", os.clock() - t1)
        if valid(skm) then
            local skc_class = StaticFindObject("/Script/Engine.SkeletalMeshComponent")
            local off = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = 0, Y = 120, Z = 0 }, Scale3D = { X = 1, Y = 1, Z = 1 } }
            local skc = actor:AddComponentByClass(skc_class, false, off, false)
            if valid(skc) then
                safe(function() skc:SetSkeletalMeshAsset(skm) end)
                if cfg.pakmat and cfg.pakmat ~= "" then
                    -- Isolates a crash: override every slot with an engine
                    -- material the game ships, before the first frame draws.
                    local m = safe(function() return StaticFindObject(cfg.pakmat) end)
                    local n = safe(function() return skc:GetNumMaterials() end) or 0
                    for i = 0, n - 1 do safe(function() skc:SetMaterial(i, m) end) end
                    log("pak mesh: %d slots set to %s", n, valid(m) and m:GetFullName() or "nil")
                end
                if cfg.gamemat and cfg.gamemat ~= "" then
                    local ok, err = pcall(apply_game_material, skc, cfg.gamemat)
                    if not ok then log("gamemat failed: %s", tostring(err)) end
                end
                if cfg.pakoffset then
                    local ox, oy, oz = cfg.pakoffset:match("^(%-?[%d.]+),(%-?[%d.]+),(%-?[%d.]+)$")
                    if not ox then ox, oy, oz = 0, tonumber(cfg.pakoffset) or 0, 0 end
                    safe(function() skc:K2_SetRelativeLocation({ X = tonumber(ox), Y = tonumber(oy), Z = tonumber(oz) }, false, {}, true) end)
                end
                safe(function()
                    local nb = skc:GetNumBones()
                    local lo, hi = { 1e9, 1e9, 1e9 }, { -1e9, -1e9, -1e9 }
                    for bi = 0, nb - 1 do
                        local bn = skc:GetBoneName(bi)
                        local l = skc:GetSocketLocation(bn)
                        lo = { math.min(lo[1], l.X), math.min(lo[2], l.Y), math.min(lo[3], l.Z) }
                        hi = { math.max(hi[1], l.X), math.max(hi[2], l.Y), math.max(hi[3], l.Z) }
                    end
                    local c = skc:K2_GetComponentLocation()
                    log("pak mesh at (%.0f %.0f %.0f); bones span X %.0f..%.0f Y %.0f..%.0f Z %.0f..%.0f", c.X, c.Y, c.Z, lo[1], hi[1], lo[2], hi[2], lo[3], hi[3])
                end)
                log("pak mesh component %s, asset now %s, bones %s", skc:GetFullName(),
                    tostring(safe(function() return skc.SkeletalMeshAsset:GetFullName() end)),
                    tostring(safe(function() return skc:GetNumBones() end)))
                local b = safe(function() return skc:GetBoneName(1):ToString() end)
                log("pak mesh bone 1 = %s", tostring(b))
            end
        end
    end
    local origin, extent = {}, {}
    safe(function()
        local o, e = {}, {}
        actor:GetActorBounds(false, o, e, false)
        log("actor bounds origin (%.1f, %.1f, %.1f) extent (%.1f, %.1f, %.1f)", o.X or 0, o.Y or 0, o.Z or 0, e.X or 0, e.Y or 0, e.Z or 0)
    end)
    log("build done in %.2fs", os.clock() - t0)
    return true
end

-- Runtime Interchange import: the shipping exe contains the Interchange
-- framework, the glTF translator and cooked default pipelines
-- (DirectoriesToAlwaysCook /Interchange/* in the game's DefaultGame.ini).
-- Ask it to import a .glb at run time and report what objects appear.
local function interchange_import(path, dest)
    local cdo = StaticFindObject("/Script/InterchangeEngine.Default__InterchangeManager")
    if not valid(cdo) then log("interchange: no InterchangeManager class"); return end
    local mgr = cdo:GetInterchangeManagerScripted()
    log("interchange: manager %s", valid(mgr) and mgr:GetFullName() or "nil")
    if not valid(mgr) then return end
    local sd = cdo:CreateSourceData(path)
    log("interchange: source data %s", valid(sd) and sd:GetFullName() or "nil")
    if not valid(sd) then return end
    local ok2 = safe(function() return mgr:ImportScene(dest .. "Scene", sd, { bIsAutomated = true }) end)
    log("interchange: ImportScene returned %s", tostring(ok2))
end

local function interchange_report(dest)
    for _, cn in ipairs({ "SkeletalMesh", "StaticMesh", "Skeleton", "Texture2D", "MaterialInstanceConstant", "MaterialInstanceDynamic", "Material", "PhysicsAsset" }) do
        local n = 0
        for _, o in ipairs(FindAllOf(cn) or {}) do
            local nm = safe(function() return o:GetFullName() end) or ""
            if nm:find(dest, 1, true) then
                n = n + 1
                if n <= 12 then log("interchange result: %s", nm) end
            end
        end
        log("interchange: %d %s objects under %s", n, cn, dest)
    end
    local busy = safe(function()
        local cdo = StaticFindObject("/Script/InterchangeEngine.Default__InterchangeManager")
        return cdo:GetInterchangeManagerScripted():IsInterchangeActive()
    end)
    log("interchange: still active = %s", tostring(busy))
end

-- In-engine capture for verification without the desktop or a headset: a
-- SceneCapture2D at the player camera renders into a render target, which
-- KismetRenderingLibrary writes out as an image file.
local function capture(filename, only, source)
    local pc = FindFirstOf("PlayerController")
    local cam = pc.PlayerCameraManager
    local loc, rot = cam:GetCameraLocation(), cam:GetCameraRotation()
    local krl = StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary")
    local rt = krl:CreateRenderTarget2D(pc, 1280, 720, 2, { R = 0, G = 0, B = 0, A = 1 }, false, false)
    if not valid(rt) then log("capture: no render target"); return end
    local gs = StaticFindObject("/Script/Engine.Default__GameplayStatics")
    local cls = StaticFindObject("/Script/Engine.SceneCapture2D")
    local h = math.rad(rot.Yaw) / 2
    local xf = { Rotation = { X = 0, Y = 0, Z = math.sin(h), W = math.cos(h) }, Translation = loc, Scale3D = { X = 1, Y = 1, Z = 1 } }
    local a = gs:BeginDeferredActorSpawnFromClass(pc, cls, xf, 1, nil, 0)
    gs:FinishSpawningActor(a, xf, 0)
    local cc = a.CaptureComponent2D
    cc.bCaptureEveryFrame = false
    cc.bCaptureOnMovement = false
    cc.CaptureSource = source or 2 -- 2 SCS_FinalColorLDR, 7 SCS_BaseColor (no lighting)
    cc.FOVAngle = 90
    cc.TextureTarget = rt
    if only and valid(probe_actor) then
        -- Render only the probe actor, so menus and walls cannot hide it.
        safe(function() cc:ShowOnlyActorComponents(probe_actor, false) end)
        safe(function() cc.PrimitiveRenderMode = 2 end) -- PRM_UseShowOnlyList
        log("capture: render mode now %s", tostring(safe(function() return cc.PrimitiveRenderMode end)))
    end
    cc:CaptureScene()
    krl:ExportRenderTarget(pc, rt, [[C:\dev\itr2-mod\shots]], filename)
    log("capture: wrote %s (camera %.0f %.0f %.0f yaw %.1f)", filename, loc.X, loc.Y, loc.Z, rot.Yaw)
end

local wall0 = os.time()
local pawn_at, built, shot, quitting = nil, false, false, false
local late_shot, last_beat = false, 0
local LATE = tonumber(cfg.late_shot or "0") or 0 -- seconds after the first shot
local ic_started, ic_reported = false, false
LoopAsync(1000, function()
    local t = os.time() - wall0
    if pawn_at == nil then
        ExecuteInGameThread(function()
            local pc = FindFirstOf("PlayerController")
            if valid(pc) and valid(pc.Pawn) then pawn_at = os.time(); log("pawn %s at %ds", pc.Pawn:GetFullName(), t) end
        end)
    elseif not built and os.time() - pawn_at >= DELAY then
        built = true
        ExecuteInGameThread(function()
            local ok, err = pcall(build)
            if not ok then log("build failed: %s", tostring(err)) end
        end)
    elseif built and cfg.interchange and not ic_started then
        ic_started = true
        ExecuteInGameThread(function()
            local ok, err = pcall(interchange_import, cfg.interchange, "/Game/ItR2Runtime/")
            if not ok then log("interchange import failed: %s", tostring(err)) end
        end)
    elseif ic_started and not ic_reported and os.time() - pawn_at >= DELAY + 25 then
        ic_reported = true
        ExecuteInGameThread(function()
            local ok, err = pcall(interchange_report, "/Game/ItR2Runtime/")
            if not ok then log("interchange report failed: %s", tostring(err)) end
        end)
    elseif built and not shot and cfg.shot == "1" and os.time() - pawn_at >= DELAY + 10 then
        shot = true
        ExecuteInGameThread(function()
            local ok, err = pcall(capture, (cfg.shotname or "probe") .. ".png", false)
            if not ok then log("capture failed: %s", tostring(err)) end
            ok, err = pcall(capture, (cfg.shotname or "probe") .. "-only.png", true)
            if not ok then log("capture (only) failed: %s", tostring(err)) end
            ok, err = pcall(capture, (cfg.shotname or "probe") .. "-only-basecolor.png", true, 7)
            if not ok then log("capture (basecolor) failed: %s", tostring(err)) end
        end)
    end
    if shot and LATE > 0 and not late_shot and os.time() - pawn_at >= DELAY + 10 + LATE then
        late_shot = true
        ExecuteInGameThread(function()
            local ok, err = pcall(capture, (cfg.shotname or "probe") .. "-late.png", false)
            if not ok then log("late capture failed: %s", tostring(err)) end
            ok, err = pcall(capture, (cfg.shotname or "probe") .. "-late-only.png", true)
            if not ok then log("late capture (only) failed: %s", tostring(err)) end
        end)
    end
    if built and t - last_beat >= 30 then
        last_beat = t
        log("alive at %ds", t)
    end
    if QUIT_AFTER > 0 and t >= QUIT_AFTER and not quitting then
        quitting = true
        log("quit_after reached, quitting")
        ExecuteInGameThread(function() if not console("quit") then os.exit(0) end end)
        return true
    end
    return false
end)
