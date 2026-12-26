-- ItR2 SteppyBoi 0.1.0: the Stomper ("steppy boi") gets a giant, mostly invisible paw.
--
-- The Stomper has no body. Its Blueprint (BP_Stomper_C) teleports about 5 m every 1.5-2 s while
-- patrolling (every 0.5 s while following, 0.4-0.8 s attacking) and stomps where it lands, all in
-- one frame: ChooseTarget, the jump, Multicast_PlayStompEffects, PerformStomp (probe, 2026-12-26).
-- So the game never knows the next spot early. Its path is regular, though (straight lines, the
-- odd 90 degree turn), so a paw comes down on the predicted spot, faint, and is moved to the real
-- spot at the stomp, where it is fully there; then it lifts heel first and fades out. Left and
-- right alternate, as a walking giant's would.
--
-- The paw is the Rex avatar's lower left leg (knee down, cut by tools/crop_leg.py, cooked in
-- pakchunk104), mirrored for the right foot. It wears the game's own M_BaseDitheredTransparency,
-- whose Opacity dithers a skinned mesh from 0 (gone) to 1 (solid); our own materials do not load
-- in ItR2's engine build. Multicast_PlayStompEffects runs on every machine, so in co-op each
-- player draws their own paws and nothing is sent. Nothing of the game is changed.
local VERSION = "0.1.0"
local NAME = "[ItR2SteppyBoi] "
local function log(fmt, ...) print(NAME .. string.format(fmt, ...) .. "\n") end
local function safe(fn, ...) local ok, r = pcall(fn, ...); if ok then return r end; return nil end
local function valid(o) return o ~= nil and safe(function() return o:IsValid() end) == true end

local DIR = debug.getinfo(1, "S").source:match("^@(.*)[/\\]Scripts[/\\]")
local cfg = { fade = "1,0.8,0.55,0.35,0.15,0", enabled = "on", scale = "10", height = "900", side = "70", peak_before = "0.45", tilt = "40", tilt_sign = "1", yaw_offset = "0", debug = "off" }
local function load_settings()
    if not DIR then return end
    local f = io.open(DIR .. "\\settings.txt", "r")
    if not f then -- first run: the player's own copy of the defaults
        local d = io.open(DIR .. "\\settings.default.txt", "r")
        if d then
            local text = d:read("a"); d:close()
            local o = io.open(DIR .. "\\settings.txt", "w"); if o then o:write(text); o:close() end
        end
        f = io.open(DIR .. "\\settings.txt", "r")
        if not f then return end
    end
    for l in f:lines() do local k, v = l:match("^%s*([%w_]+)%s*=%s*(.-)%s*$"); if k then cfg[k] = v end end
    f:close()
end
load_settings()
local function num(k) return tonumber(cfg[k]) or 0 end
local DEBUG = cfg.debug == "on"

local MESH = "/Game/Mods/ItR2Avatars/RexPaw/RexPaw.RexPaw"
local MAT = "/Game/ITR2/MaterialLibrary/MasterMaterials/M_BaseDitheredTransparency.M_BaseDitheredTransparency"
-- Material slots of the paw: "index name_bN texture"; band N = 0 at the paw, higher toward the knee.
local SLOTS = {}
do local f = DIR and io.open(DIR .. "\\paw-slots.txt", "r")
   if f then for l in f:lines() do
       local i, n, t = l:match("^(%d+)%s+(%S+)%s+(%S+)")
       if i then SLOTS[tonumber(i)] = { tex = t, band = tonumber(n:match("_b(%d+)$")) or 0 } end
   end; f:close() end end
-- How much of the paw's opacity each band gets: solid at the paw, gone at the knee.
local FADE = {}
for x in (cfg.fade or "1,0.8,0.55,0.35,0.15,0"):gmatch("[^,]+") do FADE[#FADE + 1] = tonumber(x) or 0 end
local STOMPER = "/Game/ITR2/BPs/Anomalies/Stomper/BP_Stomper.BP_Stomper_C"

local function get_asset(path)
    local o = safe(function() return StaticFindObject(path) end)
    if valid(o) then return o end
    o = safe(function() return LoadAsset(path) end)
    if valid(o) then return o end
    local arh = StaticFindObject("/Script/AssetRegistry.Default__AssetRegistryHelpers")
    local pkg, an = path:match("^(.-)%.(.+)$")
    return safe(function() return arh:GetAsset({ PackageName = FName(pkg, EFindName.FNAME_Add), AssetName = FName(an, EFindName.FNAME_Add) }) end)
end
local function gs() return StaticFindObject("/Script/Engine.Default__GameplayStatics") end
local function kml() return StaticFindObject("/Script/Engine.Default__KismetMathLibrary") end
local function V(x, y, z) return { X = x, Y = y, Z = z } end
local function add(a, b) return V(a.X + b.X, a.Y + b.Y, a.Z + b.Z) end
local function sub(a, b) return V(a.X - b.X, a.Y - b.Y, a.Z - b.Z) end
local function mul(a, s) return V(a.X * s, a.Y * s, a.Z * s) end
local function len2(a) return math.sqrt(a.X * a.X + a.Y * a.Y) end
local function copy(a) return V(a.X, a.Y, a.Z) end
local function rotate(v, rot) return kml():GreaterGreater_VectorRotator(v, rot) end
local function clamp(x, a, b) return x < a and a or (x > b and b or x) end
local function smooth(t) t = clamp(t, 0, 1); return t * t * (3 - 2 * t) end

-- Ground under a point: a line trace straight down, else the point itself.
local function ground(ctx, p)
    local ksl = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    local hit = {}
    local ok = safe(function()
        return ksl:LineTraceSingle(ctx, V(p.X, p.Y, p.Z + 300), V(p.X, p.Y, p.Z - 3000), 0, false, {}, 0, hit, true,
            { R = 0, G = 0, B = 0, A = 0 }, { R = 0, G = 0, B = 0, A = 0 }, 0)
    end)
    local z = ok and safe(function() return hit.ImpactPoint.Z end) or safe(function() return hit.Location.Z end)
    if ok and z then return V(p.X, p.Y, z) end
    return copy(p)
end

-- ---- Paws ---------------------------------------------------------------------------------------
-- A paw: one SkeletalMeshActor in the reference pose, moved and tilted as a whole. Its offsets
-- (paw centre, toe ball) are measured from its own bones once it has drawn a frame.
local function new_paw(ctx, mirror)
    local mesh, mat = get_asset(MESH), get_asset(MAT)
    if not valid(mesh) or not valid(mat) then log("paw mesh or material missing (%s, %s)", tostring(valid(mesh)), tostring(valid(mat))); return nil end
    local s = num("scale")
    local xf = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = V(0, 0, -100000), Scale3D = V(s, s, s) }
    local cls = StaticFindObject("/Script/Engine.SkeletalMeshActor")
    local a = gs():BeginDeferredActorSpawnFromClass(ctx, cls, xf, 1, nil, 0); gs():FinishSpawningActor(a, xf, 0)
    if not valid(a) then return nil end
    safe(function() a:SetActorEnableCollision(false) end)
    local skc = a.SkeletalMeshComponent
    safe(function() skc:SetSkeletalMeshAsset(mesh) end)
    safe(function() skc:SetCollisionEnabled(0) end)
    safe(function() skc.bAlwaysCreatePhysicsState = false end)
    local mids = {}
    local n = safe(function() return skc:GetNumMaterials() end) or 0
    for k = 0, n - 1 do
        local mid = safe(function() return StaticFindObject("/Script/Engine.Default__KismetMaterialLibrary"):CreateDynamicMaterialInstance(skc, mat, FName("SteppyPaw" .. k), 0) end)
        if valid(mid) then
            local slot = SLOTS[k] or { band = 0 }
            local t = slot.tex and get_asset(slot.tex)
            if valid(t) then safe(function() mid:SetTextureParameterValue(FName("Albedo"), t) end) end
            safe(function() mid:SetScalarParameterValue(FName("Opacity"), 0) end)
            safe(function() skc:SetMaterial(k, mid) end)
            mids[#mids + 1] = { mid = mid, k = FADE[slot.band + 1] or 0 }
        end
    end
    local paw = { actor = a, skc = skc, mids = mids, mirror = mirror, opacity = -1, hidden = false, state = "idle" }
    safe(function() a:SetActorHiddenInGame(true) end); paw.hidden = true
    return paw
end

local function measure(paw)
    local a, skc = paw.actor, paw.skc
    local o = a:K2_GetActorLocation()
    local function bone(n) return safe(function() return skc:GetSocketLocation(FName(n)) end) end
    local foot, ball, tl, tr = bone("foot_l"), bone("ball_l"), bone("thigh_l"), bone("thigh_r")
    if not (foot and ball and tl and tr) then return false end
    if math.abs(foot.X - o.X) + math.abs(foot.Y - o.Y) + math.abs(foot.Z - o.Z) < 0.01 then return false end -- not posed yet
    if paw.mirror and not paw.mirrored then
        -- the right foot: the left one mirrored across the avatar's side-to-side axis
        local l, s = sub(tl, tr), num("scale")
        local sc = math.abs(l.X) >= math.abs(l.Y) and V(-s, s, s) or V(s, -s, s)
        safe(function() a:SetActorScale3D(sc) end); paw.mirrored = true
        return false
    end
    paw.ball = sub(ball, o)
    paw.centre = V((foot.X + ball.X) / 2 - o.X, (foot.Y + ball.Y) / 2 - o.Y, 0)
    local f = sub(ball, foot); paw.fwd_yaw = math.deg(math.atan(f.Y, f.X))
    paw.lat = sub(tl, tr) -- toward the avatar's left
    if DEBUG then log("paw%s measured: centre (%.0f %.0f) ball (%.0f %.0f %.0f) forward yaw %.0f lateral (%.0f %.0f %.0f)", paw.mirror and " R" or " L",
        paw.centre.X, paw.centre.Y, paw.ball.X, paw.ball.Y, paw.ball.Z, paw.fwd_yaw, paw.lat.X, paw.lat.Y, paw.lat.Z) end
    return true
end

local function set_opacity(paw, o)
    o = clamp(o, 0, 1)
    if math.abs(o - paw.opacity) < 0.004 then return end
    paw.opacity = o
    local hide = o < 0.01
    if hide ~= paw.hidden then safe(function() paw.actor:SetActorHiddenInGame(hide) end); paw.hidden = hide end
    if not hide then for _, m in ipairs(paw.mids) do safe(function() m.mid:SetScalarParameterValue(FName("Opacity"), o * m.k) end) end end
end

-- Puts the paw so its centre rests on spot (ground point) facing yaw, raised by lift cm,
-- tilted heel-up by tilt degrees about its toe ball.
local function place(paw, spot, yaw, lift, tilt)
    local base = { Pitch = 0, Yaw = yaw - paw.fwd_yaw + num("yaw_offset"), Roll = 0 }
    local rot = base
    if tilt and tilt > 0.1 then
        local lat = rotate(paw.lat, base)
        local l = math.sqrt(lat.X * lat.X + lat.Y * lat.Y + lat.Z * lat.Z); if l > 0 then lat = mul(lat, 1 / l) end
        local t = kml():RotatorFromAxisAndAngle(lat, tilt * num("tilt_sign") * (paw.mirror and -1 or 1))
        rot = kml():ComposeRotators(base, t)
    end
    -- the rest position puts the paw centre on the spot; the tilt keeps the toe ball where it was
    local rest = sub(spot, rotate(paw.centre, base))
    local ball_rest = add(rest, rotate(paw.ball, base))
    local loc = sub(add(ball_rest, V(0, 0, lift)), rotate(paw.ball, rot))
    safe(function() paw.actor:K2_SetActorLocationAndRotation(loc, rot, false, {}, true) end)
end

-- ---- Steppers -----------------------------------------------------------------------------------
-- One per Stomper: its last stomps, its two paws, and which foot is next.
local steppers = {}
local function now() return os.clock() end

local function interval(st)
    local s = st.state or 1
    if s == 2 then return 0.5, 0.6 end
    if s == 3 then return 0.4, 0.8 end
    return 1.5, 2.0
end

local function stepper_for(actor, ctx)
    ctx = ctx or actor
    local key = safe(function() return actor:GetFullName() end)
    if not key then return nil end
    local st = steppers[key]
    if st and valid(st.actor) then return st end
    st = { actor = actor, ctx = ctx, key = key, foot = 1, paws = {} }
    for i = 1, 2 do st.paws[i] = new_paw(ctx, i == 2) end
    if not st.paws[1] or not st.paws[2] then return nil end
    steppers[key] = st
    log("Stomper %s: paws ready", key:match("[^%.]+$") or key)
    return st
end

local function facing(st, p)
    if st.last then
        local d = sub(p, st.last)
        if len2(d) > 50 then return math.deg(math.atan(d.Y, d.X)) end
    end
    local f = safe(function() return st.actor:GetActorForwardVector() end)
    return f and math.deg(math.atan(f.Y, f.X)) or 0
end

local function side_offset(yaw, foot)
    local r = math.rad(yaw + 90) -- to the right of travel
    local s = num("side") * (foot == 1 and -1 or 1)
    return V(math.cos(r) * s, math.sin(r) * s, 0)
end

local function on_stomp(actor, ctx)
    if cfg.enabled ~= "on" then return end
    local st = stepper_for(actor, ctx)
    if not st then return end
    local t = now()
    local p = actor:K2_GetActorLocation()
    st.state = safe(function() return actor.CurrentState end) or 1
    local yaw = facing(st, p)
    local paw = st.paws[st.foot]
    local spot = add(ground(st.ctx, p), side_offset(yaw, st.foot))
    paw.state, paw.t0, paw.spot, paw.yaw, paw.logged = "planted", t, spot, yaw, false
    paw.swing = st.last and sub(p, st.last) or V(0, 0, 0)
    if len2(paw.swing) > 1500 then paw.swing = V(0, 0, 0) end
    paw.swing.Z = 0
    paw.follow = { base = copy(p), side = side_offset(yaw, st.foot) }
    if DEBUG then log("stomp %s at (%.0f %.0f %.0f), ground %.0f, state %d, foot %d", st.key:match("[^%.]+$"), p.X, p.Y, p.Z, spot.Z, st.state, st.foot) end
    -- predict the next one: same step again, the other foot
    local lo, hi = interval(st)
    local step = st.last and sub(p, st.last) or nil
    if not step or len2(step) < 100 or len2(step) > 1500 then
        local f = actor:GetActorForwardVector(); step = V(f.X * 500, f.Y * 500, 0)
    end
    st.prev, st.last, st.t_last = st.last, copy(p), t
    st.foot = 3 - st.foot
    local nxt = st.paws[st.foot]
    local q = add(p, step)
    local nyaw = math.deg(math.atan(step.Y, step.X))
    if st.state == 3 then -- attacking: at the nearest player instead
        local best
        for _, pawn in ipairs(FindAllOf("RadiusPlayerCharacterGameplay") or {}) do
            local l = valid(pawn) and safe(function() return pawn:K2_GetActorLocation() end)
            if l and (not best or len2(sub(l, p)) < len2(sub(best, p))) then best = l end
        end
        if best then q = best; nyaw = math.deg(math.atan(best.Y - p.Y, best.X - p.X)) end
    end
    nxt.state, nxt.spot, nxt.yaw = "waiting", add(ground(st.ctx, q), side_offset(nyaw, st.foot)), nyaw
    nxt.swing = V(step.X, step.Y, 0)
    nxt.t_due, nxt.t_late = t + lo, t + hi + 0.4
    nxt.t_start = t + lo * 0.4
end

-- Per frame: every paw's height, tilt and opacity from its state and the clock.
local function animate(paw, st, t)
    if not paw.fwd_yaw then if not measure(paw) then return end end
    local H, peak = num("height"), num("peak_before")
    local lo = interval(st)
    if paw.state == "planted" then
        -- clients may see the Stomper's move a little after its stomp: follow it while planted
        local cur = safe(function() return st.actor:K2_GetActorLocation() end)
        if cur and len2(sub(cur, paw.follow.base)) > 150 and t - paw.t0 < 0.4 then
            paw.spot = add(ground(st.ctx, cur), paw.follow.side); paw.follow.base = copy(cur)
        end
        local hold = math.min(0.35, lo * 0.2)
        local up = math.min(0.8, lo * 0.45)
        local k = (t - paw.t0 - hold) / up
        if k <= 0 then
            place(paw, paw.spot, paw.yaw, 0, 0); set_opacity(paw, 1)
            if DEBUG and not paw.logged then
                paw.logged = true
                local l = safe(function() return paw.actor:K2_GetActorLocation() end) or V(0, 0, 0)
                local sc = safe(function() return paw.actor:GetActorScale3D() end) or V(0, 0, 0)
                log("planted paw at (%.0f %.0f %.0f) for spot (%.0f %.0f %.0f), hidden %s, scale (%.1f %.1f %.1f), mids %d", l.X, l.Y, l.Z, paw.spot.X, paw.spot.Y, paw.spot.Z,
                    tostring(safe(function() return paw.actor.bHidden end)), sc.X, sc.Y, sc.Z, #paw.mids)
            end
        elseif k < 1 then
            local e = smooth(k)
            place(paw, add(paw.spot, mul(paw.swing, 0.6 * e)), paw.yaw, H * e * e, num("tilt") * math.min(1, k * 2.5))
            set_opacity(paw, 1 - smooth(k * 1.25))
        else
            paw.state = "idle"; set_opacity(paw, 0)
        end
    elseif paw.state == "waiting" then
        if t < paw.t_start then set_opacity(paw, 0); return end
        if t > paw.t_late then paw.state = "fading"; paw.t0 = t; return end
        -- descend to just above the predicted spot by when it is due, then creep lower
        local k = clamp((t - paw.t_start) / math.max(0.05, paw.t_due - paw.t_start), 0, 1)
        local e = 1 - (1 - k) * (1 - k)
        local over = math.max(0, t - paw.t_due) / math.max(0.05, paw.t_late - paw.t_due)
        local lift = H * (1 - e) + 40 * (1 - over) + 8
        local tilt = num("tilt") * 0.6 * (1 - e)
        place(paw, sub(paw.spot, mul(paw.swing or V(0, 0, 0), 0.6 * (1 - e))), paw.yaw, lift, tilt)
        set_opacity(paw, peak * smooth(k) + 0.25 * over)
    elseif paw.state == "fading" then
        local k = (t - paw.t0) / 0.35
        if k >= 1 then paw.state = "idle"; set_opacity(paw, 0); return end
        place(paw, paw.spot, paw.yaw, 50 + H * 0.3 * k, num("tilt") * 0.5 * k)
        set_opacity(paw, (peak + 0.25) * (1 - k))
    else
        set_opacity(paw, 0)
    end
end

LoopInGameThreadWithDelay(10, function()
    local t = now()
    for key, st in pairs(steppers) do
        if not valid(st.actor) then
            for _, p in ipairs(st.paws) do if valid(p.actor) then safe(function() p.actor:K2_DestroyActor() end) end end
            steppers[key] = nil
        else
            for _, p in ipairs(st.paws) do if valid(p.actor) then local ok, err = pcall(animate, p, st, t); if not ok and DEBUG then log("animate: %s", tostring(err)) end end end
        end
    end
    return false
end)

-- The hook needs the Blueprint class loaded; it is, once a level with a Stomper is.
local hooked = false
local function try_hook()
    if hooked then return true end
    if not valid(safe(function() return StaticFindObject(STOMPER) end)) then return false end
    local ok, err = pcall(RegisterHook, STOMPER .. ":Multicast_PlayStompEffects", function(self)
        local a = safe(function() return self:get() end)
        if valid(a) then local ok2, e2 = pcall(on_stomp, a); if not ok2 then log("stomp failed: %s", tostring(e2)) end end
    end)
    hooked = ok
    log(ok and "hooked the Stomper" or ("hook failed: " .. tostring(err)))
    return ok
end
LoopInGameThreadWithDelay(2000, function() try_hook(); return false end)

-- demo = on: a pretend Stomper walks back and forth 10 m in front of the player, so the paws
-- can be seen (and the settings tried) anywhere, without finding a real one.
if cfg.demo == "on" then
    local fake = { CurrentState = 1, n = 0 }
    function fake:IsValid() return true end
    function fake:GetFullName() return "demo" end
    function fake:K2_GetActorLocation() return copy(self.pos) end
    function fake:GetActorForwardVector() return self.fwd end
    local pawn_ref
    LoopInGameThreadWithDelay(1700, function()
        local pc = FindFirstOf("PlayerController")
        local pawn = valid(pc) and pc.Pawn or nil
        if not valid(pawn) or not (safe(function() return pawn:GetClass():GetFName():ToString() end) or ""):find("Gameplay") then return false end
        if pawn ~= pawn_ref or not fake.pos then
            -- start to the player's left, 10 m ahead, walking right
            pawn_ref = pawn
            local l, f = pawn:K2_GetActorLocation(), pawn:GetActorForwardVector()
            local d = tonumber(cfg.demo_distance) or 1000
            fake.fwd = V(-f.Y, f.X, 0)
            fake.pos = V(l.X + f.X * d - fake.fwd.X * 2500, l.Y + f.Y * d - fake.fwd.Y * 2500, l.Z)
            fake.n = 0
        else
            fake.n = fake.n + 1
            if fake.n % 10 == 0 then fake.fwd = V(-fake.fwd.X, -fake.fwd.Y, 0) end
            fake.pos = add(fake.pos, mul(fake.fwd, 500))
        end
        local ok, err = pcall(on_stomp, fake, pawn)
        if not ok then log("demo stomp failed: %s", tostring(err)) end
        return false
    end)
    log("demo on: a pretend Stomper walks in front of the player")
end
log("%s loaded (scale %s, enabled %s)", VERSION, cfg.scale, cfg.enabled)
