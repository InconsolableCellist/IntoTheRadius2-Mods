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
--   zone = Forest          first go to this zone with the game's own test panel (Forest,
--                          Peninsula, Town, Hub; others, such as Factory, by map name); the script and the rest run there
--   near = 12              then, every 20 s, stand this many metres from the nearest enemy
--   near_kind = mimic      only that kind; shoot = 1 makes the nearest mimic fire
--   panel_spawn = <row>    spawn this row of the test panel's enemy list instead
--   route = 1              the route marks: a real laser pointer before you, taken as held;
--                          the trigger is played, OnUsed called as the game's trigger would
--   report = 5             seconds between reports (0 = none)
--   cycles = 5             level changes: from the save to the main menu and back, this often
--   quit_after = 180       quit the game after this many seconds
-- Every line it writes starts with "harness:" and goes to UE4SS.log and the session log.
local M = ...
-- The game's 1.3 beta gave CreateRenderTarget2D one parameter more; UE4SS wants the exact number.
local function new_target(krl, pc)
    local black = { R = 0, G = 0, B = 0, A = 1 }
    local ok, rt = pcall(function() return krl:CreateRenderTarget2D(pc, 1280, 720, 2, black, false, false) end)
    if ok then return rt end
    return krl:CreateRenderTarget2D(pc, 1280, 720, 2, black, false, false, false)
end
local safe, valid, W, H = M.safe, M.valid, M.W, M.H
local function log(f, ...) M.log("harness: " .. f, ...) end
local cfg = {}
for line in io.lines(M.HARNESS_FILE) do
    local k, v = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
    if k then cfg[k] = v end
end
local t0 = os.clock()
local began = t0
M.trace = cfg.trace == "1"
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
local last = {}
local function cost_report()
    local out = {}
    for name, p in pairs(M.perf) do
        local l = last[name] or { n = 0, t = 0 }
        last[name] = l
        local n = p.n - l.n
        if n > 0 then out[#out + 1] = string.format("%s %.2f/%.0f ms x%d", name, 1000 * (p.t - l.t) / n, 1000 * p.max, n) end
        p.max = 0
        l.n, l.t = p.n, p.t
    end
    table.sort(out)
    log("cost (average/longest): %s; HUD %s, updates %d, redraws %d", table.concat(out, ", "), H.visible and "showing" or "hidden", H.draws, H.redraws)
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

-- The world as the eye sees it, with the route marks in it: a scene capture at the head, since
-- the engine's screenshot command writes nothing in this game. HDR values (the file is an EXR:
-- scripts/exr.py). The marks keep out of captures in play; here they are let in for one.
local world_cap, world_rt = nil, nil
local function world_picture(tag)
    local pc, h, krl = M.local_pc(), M.head(), StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary")
    if not pc or not h then log("world picture %s: no head", tag); return end
    if not valid(world_rt) then world_rt = new_target(krl, pc) end
    local loc = { X = h.x * 100, Y = h.y * 100, Z = h.z * 100 }
    local yaw = math.deg(math.atan(h.flat.y, h.flat.x))
    if not valid(world_cap) then
        local a = math.rad(yaw) / 2
        local xf = { Rotation = { X = 0, Y = 0, Z = math.sin(a), W = math.cos(a) }, Translation = loc, Scale3D = { X = 1, Y = 1, Z = 1 } }
        local gs = StaticFindObject("/Script/Engine.Default__GameplayStatics")
        world_cap = gs:BeginDeferredActorSpawnFromClass(pc, StaticFindObject("/Script/Engine.SceneCapture2D"), xf, 1, nil, 0)
        gs:FinishSpawningActor(world_cap, xf, 0)
        local c = world_cap.CaptureComponent2D
        c.bCaptureEveryFrame, c.bCaptureOnMovement, c.CaptureSource, c.FOVAngle, c.TextureTarget = false, false, 2, 80, world_rt
        safe(function()
            local pp = c.PostProcessSettings
            pp.bOverride_AutoExposureMinBrightness, pp.bOverride_AutoExposureMaxBrightness = 1, 1
            pp.AutoExposureMinBrightness, pp.AutoExposureMaxBrightness = 1, 1
            c.PostProcessBlendWeight = 1
        end)
    end
    for _, m in pairs(M.marks.pool) do if valid(m.comp) then m.comp:SetHiddenInSceneCapture(false); m.comp:SetOnlyOwnerSee(false) end end
    world_cap:K2_SetActorLocationAndRotation(loc, { Pitch = -8, Yaw = yaw, Roll = 0 }, false, {}, true)
    world_cap.CaptureComponent2D:CaptureScene()
    local name = "vc-" .. os.date("%H%M%S") .. "-" .. tag .. "-world.exr"
    krl:ExportRenderTarget(pc, world_rt, [[C:\dev\itr2-mod\shots]], name)
    log("world picture written: %s", name)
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

-- The game's own test panel: its zone buttons and its enemy list.
local function panel()
    local path = "/Game/ITR2/BPs/UI/IngameMenu/OldIngameMenu/WBP_CheatPanel.WBP_CheatPanel_C"
    local o = FindFirstOf("WBP_CheatPanel_C")
    if valid(o) then return o end
    local cls = StaticFindObject(cfg.panel_path or path)
    if not valid(cls) then M.get_asset(((cfg.panel_path or path):gsub("_C$", ""))); cls = StaticFindObject(cfg.panel_path or path) end
    local pc = M.local_pc()
    local w = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary"):Create(pc, cls, pc)
    w:AddToViewport(1); w:SetVisibility(1)
    for _, box in ipairs({ "ComboBoxString_SpawnEnemy", "ComboBoxString_Levels" }) do
        local names = {}
        safe(function() for i = 0, w[box]:GetOptionCount() - 1 do names[#names + 1] = w[box]:GetOptionAtIndex(i):ToString() end end)
        log("%s: %s", box, table.concat(names, ", "))
    end
    return w
end
local function travel()
    local w = panel()
    for _, n in ipairs({ "82", "83", "84", "36" }) do
        local f = "BndEvt__WBP_CheatPanel_Button_" .. cfg.zone .. "_K2Node_ComponentBoundEvent_" .. n .. "_OnButtonClickedEvent__DelegateSignature"
        if valid(StaticFindObject(w:GetClass():GetFullName():match(" (.+)$") .. ":" .. f)) then w[f](w); log("travel to %s", cfg.zone); return end
    end
    -- zones without a button (Factory, 1.3): the panel's own level list, then the plain map
    local map = "/Game/ITR2/Levels/_GameplayLevels/" .. cfg.zone .. "/L_" .. cfg.zone
    log("travel: no button for %s, opening %s", cfg.zone, map)
    console("open " .. map)
end
local function go_near()
    local head, pawn = M.head(), M.pawn()
    if not head or not valid(pawn) then return end
    local best, dist = nil, 1e9
    for _, e in pairs(W.enemies) do
        if valid(e.actor) and e.pos and (not cfg.near_kind or e.kind == cfg.near_kind) then local _, _, d = M.L.bearing(head, e.pos); if d < dist then best, dist = e, d end end
    end
    if not best then log("near: no enemy known"); return end
    local gap = tonumber(cfg.near)
    if dist < gap * 2 then log("near: %s already %.0f m away", best.name, dist); return end
    local q = best.pos
    log("near: to %s, %.0f m away: %s", best.name, dist, tostring(safe(function() return pawn:K2_TeleportTo({ X = (q.x + gap) * 100, Y = q.y * 100, Z = q.z * 100 + 100 }, { Pitch = 0, Yaw = 0, Roll = 0 }) end)))
end

-- hooks = off: none of the sound hooks (to compare the frame rate with and without them).
if cfg.hooks == "off" then W.hook_up = function() end end
-- count = 1: how many of these exist, with each report (a slow search).
local function count_report()
    local out = {}
    for _, c in ipairs({ "Actor", "AudioComponent", "UserWidget", "WidgetComponent", "MaterialInstanceDynamic", "NiagaraComponent", "SceneCaptureComponent2D", "StaticMeshComponent" }) do out[#out + 1] = c .. " " .. #(FindAllOf(c) or {}) end
    local cam_ = valid(M.pawn()) and M.pawn():K2_GetActorLocation()
    log("count: %s; pawn z %.0f, head z %.1f", table.concat(out, ", "), cam_ and cam_.Z or 0, M.head() and M.head().z or 0)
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
if cfg.mod == "off" then at(0, "mod off", function() M.S().enabled = false end) end
if cfg.near then for i = 0, 20 do at(10 + 20 * i, "near", go_near) end end
-- shoot = 1: the nearest mimic fires for two seconds, now and then, with a picture.
if cfg.shoot then
    for i = 0, 5 do
        local who
        at(16 + 20 * i, "shoot", function()
            local d = 1e9
            for _, e in pairs(W.enemies) do
                if e.kind == "mimic" and valid(e.actor) and e.pos then local _, _, k = M.L.bearing(M.head(), e.pos); if k < d then who, d = e.actor, k end end
            end
            if who then who:StartFire(false); log("the mimic %.0f m away shoots", d) end
        end)
        at(17 + 20 * i, "picture", function() picture("gunfire" .. i) end)
        at(18 + 20 * i, "stop", function() if valid(who) then who:StopFire() end end)
    end
end
if cfg.route == "1" then
    local K, ptr, pull = M.marks, nil, 0
    local yaw0
    local function aim(deg, pitch)
        ptr:K2_SetActorRotation({ Pitch = pitch or -8, Yaw = yaw0 + deg, Roll = 0 }, true)
        local _, _, hit = K.trace(M.pawn(), ptr)
        log("route: aimed %d deg, hits %s", deg, hit and M.L.where(M.head(), hit) or "nothing")
    end
    at(4, "route: the pointer", function()
        log("route: real hands: left %s, right %s; triggers %s %s", tostring(valid(M.pawn().LeftMotionController)), tostring(valid(M.pawn().RightMotionController)),
            tostring(M.pawn().TriggerAlphaLeft), tostring(M.pawn().TriggerAlphaRight))
        K.look(M.pawn()) -- the real look at the real (empty) hands, for its errors
        local P = "/Game/ITR2/BPs/Items/Firearms/Attachments/Illumination/BP_Att_Pointer_small_Red.BP_Att_Pointer_small_Red"
        M.get_asset(P)
        local cls = StaticFindObject(P .. "_C")
        if not valid(cls) then for _, d in ipairs({ "Pointers", "Pointer" }) do local q = P:gsub("Illumination", d); M.get_asset(q); if not valid(cls) then cls = StaticFindObject(q .. "_C") end end end
        local h, a = M.head(), M.pawn():K2_GetActorLocation()
        yaw0 = math.deg(math.atan(h.flat.y, h.flat.x))
        local xf = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = h.x * 100 + h.flat.x * 40, Y = h.y * 100 + h.flat.y * 40, Z = h.z * 100 - 25 }, Scale3D = { X = 1, Y = 1, Z = 1 } }
        local gs = StaticFindObject("/Script/Engine.Default__GameplayStatics")
        ptr = gs:BeginDeferredActorSpawnFromClass(M.pawn(), cls, xf, 1, nil, 0)
        gs:FinishSpawningActor(ptr, xf, 0)
        safe(function() ptr:K2_GetRootComponent():SetSimulatePhysics(false) end)
        ptr:DoChangeState(true)
        local on = ptr.bIsOn
        ptr:OnUsed(); local after = ptr.bIsOn
        ptr:OnUsed()
        log("route: laser %s, after OnUsed %s, after another %s", tostring(on), tostring(after), tostring(ptr.bIsOn))
        if ptr.bIsOn ~= true then ptr:DoChangeState(true) end
        K.look = function() if valid(ptr) then K.held.right = K.held.right or { actor = ptr, addr = M.addr(ptr), cls = M.addr(ptr:GetClass()) } end end
        M.trigger = function(_, side) return side == "right" and pull or 0 end
    end)
    local t = 6
    for i, d in ipairs({ -25, -8, 10, 25 }) do
        at(t, "route: aim " .. d, function() aim(d) end)
        at(t + 0.5, "route: pull", function() pull = 1; ptr:OnUsed() end)
        at(t + 1, "route: let go", function() pull = 0; log("route: laser after the mark: %s", tostring(ptr.bIsOn)) end)
        t = t + 2
    end
    at(t, "picture of four points", function() world_picture("route4") end)
    at(t + 3, "route: aim at the second", function() aim(-8) end)
    at(t + 3.5, "route: pull", function() pull = 1; ptr:OnUsed() end)
    at(t + 4, "route: let go", function() pull = 0 end)
    at(t + 5, "picture: three left", function() world_picture("route3") end)
    at(t + 8, "another player's", function() local p, me = M.head(), M.pc_pid(M.local_pc()); log("route: my player id %s, the other's %s", tostring(me), tostring(me + 1)); K.receive("add", me + 1, 1, { x = p.x + p.flat.x * 6, y = p.y + p.flat.y * 6, z = p.z - 0.5 }, "Friend") end)
    at(t + 9, "picture: two players", function() world_picture("route-two"); local l = K.line(); log("route: %s: %s", l, l == "3 of yours, 1 of others" and "AS EXPECTED" or "WRONG") end)
    at(t + 12, "route: hold", function() aim(40); pull = 1 end)
    at(t + 14, "route: let go", function() pull = 0 end)
    at(t + 15, "picture: only the other's", function() world_picture("route-cleared"); local l = K.line(); log("route: %s: %s", l, l == "0 of yours, 1 of others" and "AS EXPECTED" or "WRONG") end)
end
if cfg.panel_spawn then at(6, "panel spawn", function() panel():SpawnEnemiesByString(cfg.panel_spawn) end) end
if cfg.spawn then
    at(tonumber(cfg.spawn_at or "28"), "spawn", spawn)
    if cfg.spawn == "mimic" then
        at(45, "shoot", function() spawned:StartFire(false) end)
        at(47, "picture while it shoots", function() picture("gunfire") end)
        at(49, "stop", function() spawned:StopFire() end)
    end
end

table.sort(plan, function(a, b) return a.t < b.t end)
local pawn_at, cam = nil, nil
local cycle, WAIT = 0, tonumber(cfg.settle or "20") or 20
local arrived = cfg.zone == nil
local level_at, reported, continued, quitting = nil, 0, false, false
M.on_new_level(function() world_cap, world_rt = nil, nil; level_at, pawn_at, cam, spawned = nil, nil, nil, nil end)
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
            if now - pawn_at > WAIT then level_at = now; log("in a level: %s", p:GetFullName()) end
            if level_at and not arrived then arrived = true; level_at, pawn_at = nil, now + 1e6; travel() end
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
            if level_at and REPORT > 0 and now - reported >= REPORT then reported = now; cost_report(); if cfg.count then count_report() end; if cfg.enemies ~= "off" then enemy_report() end end
        end
        if level_at and cfg.cycles and now - level_at >= (tonumber(cfg.stay) or 4) then
            cycle = cycle + 1
            if cycle > tonumber(cfg.cycles) then
                if not quitting then quitting = true; log("cycles done"); M.write_status(); console("quit") end
            else
                log("cycle %d: leaving the level", cycle)
                level_at, pawn_at, cam, continued, t0 = nil, nil, nil, false, now - 6
                plan = {} -- what is left of the script speaks of things in the level now left
                log("cycle %d: marks before leaving: %s", cycle, M.marks.line())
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
