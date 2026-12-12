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

    local pmc_class = StaticFindObject("/Script/ProceduralMeshComponent.ProceduralMeshComponent")
    if not valid(pmc_class) then log("ProceduralMeshComponent class not found"); return false end
    local ident = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = 0, Y = 0, Z = 0 }, Scale3D = { X = 1, Y = 1, Z = 1 } }
    local pmc = actor:AddComponentByClass(pmc_class, false, ident, false)
    if not valid(pmc) then log("AddComponentByClass failed"); return false end
    log("component %s", pmc:GetFullName())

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
    local origin, extent = {}, {}
    safe(function()
        local o, e = {}, {}
        actor:GetActorBounds(false, o, e, false)
        log("actor bounds origin (%.1f, %.1f, %.1f) extent (%.1f, %.1f, %.1f)", o.X or 0, o.Y or 0, o.Z or 0, e.X or 0, e.Y or 0, e.Z or 0)
    end)
    log("build done in %.2fs", os.clock() - t0)
    return true
end

local wall0 = os.time()
local pawn_at, built, shot, quitting = nil, false, false, false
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
    elseif built and not shot and cfg.shot == "1" and os.time() - pawn_at >= DELAY + 10 then
        shot = true
        ExecuteInGameThread(function() console("HighResShot 1") end)
    end
    if QUIT_AFTER > 0 and t >= QUIT_AFTER and not quitting then
        quitting = true
        log("quit_after reached, quitting")
        ExecuteInGameThread(function() if not console("quit") then os.exit(0) end end)
        return true
    end
    return false
end)
