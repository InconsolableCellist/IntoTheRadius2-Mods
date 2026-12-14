-- ItR2 VisualCues dev test harness. Loaded by main.lua only in the dev game copy
-- (C:\dev\itr2-mod\game) and only while C:\dev\itr2-mod\control\visualcues.txt exists.
-- Not for shipping: leave it out of any package.
--
-- Reads that file (key = value). All keys are optional:
--   continue_profile = 0   load the profile's latest single-player save from the menu after
--                          12 s (leave out when the avatar harness does it, or by hand)
--   close_menu = 1         close the in-game menu the flat window opens by itself
--   script = 1             once in a level: test arc, fake call, a call, a picture of the HUD
--   spawn = mimic          or fragment, creep: one enemy 10 m behind you, walked toward you,
--                          then made to shoot (mimic). Host or single player only.
--   report = 5             seconds between reports (0 = none)
--   cycles = 5             level changes: from the save to the main menu and back, this often
--   quit_after = 180       quit the game after this many seconds
-- Every line it writes starts with "harness:" and goes to UE4SS.log and the session log.
local M = ...
local safe, valid, W, H = M.safe, M.valid, M.W, M.H
local function log(f, ...) M.log("harness: " .. f, ...) end
local cfg = {}
for line in io.lines(M.HARNESS_FILE) do
    local k, v = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
    if k then cfg[k] = v end
end
local t0 = os.clock()
local began = t0
local REPORT, QUIT = tonumber(cfg.report or "5") or 5, tonumber(cfg.quit_after or "0") or 0

-- Every cue, with distance and direction; every signal the first five times.
M.on_cue = function(msg) log("%s", msg) end
M.on_signal = function(name, detail, n) if n <= 5 then log("signal %s%s (%d)", name, detail and (" " .. detail) or "", n) end end

local function console(cmd)
    local pc = M.local_pc()
    local ksl = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    if pc and valid(ksl) then ksl:ExecuteConsoleCommand(pc, cmd, pc); log("console %s", cmd) end
end

-- What each near enemy's sound parts say right now: shows which of them can be trusted.
local function enemy_report()
    local head = M.head()
    if not head then return end
    local near = {}
    for _, e in pairs(W.enemies) do
        if valid(e.actor) and e.pos then local _, _, d = M.L.bearing(head, e.pos); near[#near + 1] = { e = e, d = d } end
    end
    table.sort(near, function(a, b) return a.d < b.d end)
    for i = 1, math.min(#near, 4) do
        local e = near[i].e
        local a, parts = e.actor, {}
        for _, c in ipairs(M.components(a, "/Script/Engine.AudioComponent")) do
            parts[#parts + 1] = string.format("%s=%s vol %.2f (%s)", c:GetFName():ToString(), tostring(safe(function() return c:IsPlaying() end)),
                safe(function() return c.VolumeMultiplier end) or -1, safe(function() return c.Sound:GetFName():ToString() end) or "no sound")
        end
        log("enemy %s %s speed %.1f voice [%s] firing %s ammo %s: %s", e.name, M.L.where(head, e.pos), e.move.speed or 0, tostring(e.voice.info), tostring(e.gun.firing ~= nil),
            tostring(e.gun.ammo), #parts > 0 and table.concat(parts, "; ") or "no audio components")
    end
end
local last = { frame = { n = 0, t = 0 }, poll = { n = 0, t = 0 } }
local function cost_report()
    local out = {}
    for name, p in pairs(M.perf) do
        local l = last[name]
        local n = p.n - l.n
        if n > 0 then out[#out + 1] = string.format("%s %.3f ms average over %d", name, 1000 * (p.t - l.t) / n, n) end
        l.n, l.t = p.n, p.t
    end
    log("cost: %s; HUD %s, updates %d, redraws %d", table.concat(out, ", "), H.visible and "showing" or "hidden", H.draws, H.redraws)
end

-- The game's own view, with the HUD in it, as the engine's screenshot command saves it.
local function picture(tag)
    console("HighResShot 1280x720")
    local rt = valid(H.comp) and safe(function() return H.comp:GetRenderTarget() end)
    if not valid(rt) then log("picture %s: the HUD has no texture", tag); return end
    local name = "vc-" .. os.date("%H%M%S") .. "-" .. tag .. ".png"
    StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary"):ExportRenderTarget(M.local_pc(), rt, [[C:\dev\itr2-mod\shots]], name)
    log("picture written: %s", name)
end

local spawned = nil
local ENEMY = {
    mimic = "/Game/ITR2/BPs/AI/Enemies/Mimic/BP_RadiusNPCCharacterMimicAssault.BP_RadiusNPCCharacterMimicAssault_C",
    fragment = "/Game/ITR2/BPs/AI/Enemies/Fragment/BP_RadiusNPCCharacterFragmentBase.BP_RadiusNPCCharacterFragmentBase_C",
    creep = "/Game/ITR2/BPs/AI/Enemies/Spawn/BP_RadiusNPCCharacterCreep.BP_RadiusNPCCharacterCreep_C",
}
local function spawn()
    local head, pawn, path = M.head(), M.pawn(), ENEMY[cfg.spawn]
    if not path or not head or not valid(pawn) then log("spawn: no such enemy or no level"); return end
    M.get_asset((path:gsub("_C$", "")))
    local cls = StaticFindObject(path)
    if not valid(cls) then log("spawn: %s is not loaded", path); return end
    local cdo = StaticFindObject((path:gsub("%.([^.]+)$", ".Default__%1")))
    log("spawn: %s, config tag %s, controller %s", path:match("[^.]+$"), tostring(safe(function() return cdo.ConfigTag.TagName:ToString() end)), tostring(safe(function() return cdo.AIControllerClass:GetFullName() end)))
    local at = pawn:K2_GetActorLocation()
    local yaw = math.atan(head.flat.y, head.flat.x) / 2
    local xf = { Rotation = { X = 0, Y = 0, Z = math.sin(yaw), W = math.cos(yaw) },
        Translation = { X = at.X - head.flat.x * 1000, Y = at.Y - head.flat.y * 1000, Z = at.Z + 100 }, Scale3D = { X = 1, Y = 1, Z = 1 } }
    local gs = StaticFindObject("/Script/Engine.Default__GameplayStatics")
    local a = gs:BeginDeferredActorSpawnFromClass(pawn, cls, xf, 1, nil, 0)
    gs:FinishSpawningActor(a, xf, 0)
    spawned = a
    log("spawned %s 10 m behind you", cfg.spawn)
end
local function walk()
    if not valid(spawned) then return end
    local head = M.head()
    if head then safe(function() spawned:AddMovementInput({ X = head.flat.x, Y = head.flat.y, Z = 0 }, 1.0, true) end) end
end

local plan = {}
local function at(t, what, fn) plan[#plan + 1] = { t = t, what = what, fn = fn } end
if cfg.script == "1" then
    at(5, "test arc", M.keys[1])
    at(8, "picture of the test arc", function() picture("arc") end)
    at(12, "fake call", M.keys[3])
    at(14, "picture of the call", function() picture("call") end)
    at(22, "send a call", M.keys[2])
    at(23, "picture of the line", function() picture("line") end)
end
if cfg.spawn then
    if cfg.mod == "off" then at(4, "mod off", function() M.S().enabled = false end) end
    at(tonumber(cfg.spawn_at or "28"), "spawn", spawn)
    if cfg.spawn == "mimic" then
        at(45, "shoot", function() spawned:StartFire(false) end)
        at(47, "picture while it shoots", function() picture("gunfire") end)
        at(49, "stop", function() spawned:StopFire() end)
    end
end

local pawn_at, cam = nil, nil
local cycle, WAIT = 0, tonumber(cfg.settle or "20") or 20
local level_at, reported, continued, quitting = nil, 0, false, false
LoopInGameThreadWithDelay(500, function()
    local ok, err = pcall(function()
        local now = os.clock()
        local p = M.pawn()
        local in_level = valid(p) and p:GetClass():GetFName():ToString():find("Gameplay") ~= nil
        if not in_level and cfg.continue_profile and not continued and now - t0 > 12 and valid(p) then
            continued = true
            local gds, n = FindFirstOf("RadiusGameDataSubsystem"), tonumber(cfg.continue_profile) or 0
            local r = safe(function() return gds:Continue(n, true) end)
            if r ~= true then r = safe(function() return gds:Continue(n + 1, true) end) end
            log("continue the save: %s", tostring(r))
        end
        if in_level and not level_at then
            -- (The level's own "all steps ready" never came true in the first run.)
            pawn_at = pawn_at or now
            if now - pawn_at > WAIT then level_at = now; log("in a level") end
        end
        if in_level and cfg.close_menu == "1" then
            local ims = FindFirstOf("RadiusIngameMenuSubsystem")
            if valid(ims) and safe(function() return ims:IsInIngameMenu() end) == true then safe(function() ims:SwitchIngameMenu(false) end) end
        end
        if level_at and cfg.cam_z and valid(p) then
            -- Without a headset the camera lies on the floor: hold it at eye height.
            if not valid(cam) then
                for _, c in ipairs(M.components(p, "/Script/Engine.CameraComponent")) do if c:GetFName():ToString() == "VR Replicated Camera" then cam = c end end
            end
            if valid(cam) then
                safe(function()
                    local rl, up = cam.RelativeLocation, p:K2_GetActorLocation().Z + tonumber(cfg.cam_z) - cam:K2_GetComponentLocation().Z
                    if math.abs(up) > 1 then cam:K2_SetRelativeLocation({ X = rl.X, Y = rl.Y, Z = rl.Z + up }, false, {}, true) end
                end)
            end
        end
        if level_at then
            while plan[1] and now - level_at >= plan[1].t do
                local step = table.remove(plan, 1)
                log("step %s", step.what)
                local ok2, e2 = pcall(step.fn)
                if not ok2 then log("step %s FAILED: %s", step.what, tostring(e2)) end
            end
            if level_at and REPORT > 0 and now - reported >= REPORT then reported = now; cost_report(); enemy_report() end
        end
        if level_at and cfg.cycles and now - level_at >= (tonumber(cfg.stay) or 4) then
            cycle = cycle + 1
            if cycle > tonumber(cfg.cycles) then
                if not quitting then quitting = true; log("cycles done"); M.write_status(); console("quit") end
            else
                log("cycle %d: leaving the level", cycle)
                level_at, pawn_at, cam, continued, t0 = nil, nil, nil, false, now - 6
                console("open /Game/ITR2/Levels/MainMenu/L_MainMenu")
            end
        end
        if QUIT > 0 and now - began >= QUIT and not quitting then quitting = true; M.write_status(); console("quit") end
    end)
    if not ok then log("error: %s", tostring(err)) end
end)
LoopInGameThreadAfterFrames(1, function()
    if level_at and spawned and os.clock() - level_at < 44 then pcall(walk) end
end)
log("running: %s", (function() local o = {}; for k, v in pairs(cfg) do o[#o + 1] = k .. "=" .. v end; table.sort(o); return table.concat(o, " ") end)())
