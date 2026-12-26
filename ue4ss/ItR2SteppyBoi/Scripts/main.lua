-- ItR2 SteppyBoi 0.2.1: the Stomper ("steppy boi") gets a giant, mostly invisible paw.
--
-- The Stomper has no body. Its Blueprint (BP_Stomper_C) teleports about 5 m every 1.5-2 s while
-- patrolling (every 0.5 s while following, 0.4-0.8 s attacking) and stomps where it lands, all in
-- one frame: ChooseTarget, the jump, Multicast_PlayStompEffects, PerformStomp (probe, 2026-12-26).
-- So the game never knows the next spot early. Its path is regular, though (straight lines, the
-- odd 90 degree turn), so each paw walks a digitigrade gait toward the predicted spot: it lands
-- (solid) where the Stomper really stomps, rolls forward over its planted toes while fading out,
-- lifts off as the other paw lands, and swings forward unseen, fading in just before it lands
-- again. Left and right alternate, as a walking giant's would.
--
-- The paw is the Rex avatar's lower left leg (knee down, cut by tools/crop_leg.py, cooked in
-- pakchunk104), mirrored for the right foot. It wears the game's own M_BaseDitheredTransparency,
-- whose Opacity dithers a skinned mesh from 0 (gone) to 1 (solid); our own materials do not load
-- in ItR2's engine build. Multicast_PlayStompEffects runs on every machine, so in co-op each
-- player draws their own paws and nothing is sent. Nothing of the game is changed.
local VERSION = "0.2.1"
local NAME = "[ItR2SteppyBoi] "
local function log(fmt, ...) print(NAME .. string.format(fmt, ...) .. "\n") end
local function safe(fn, ...) local ok, r = pcall(fn, ...); if ok then return r end; return nil end
local function valid(o) return o ~= nil and safe(function() return o:IsValid() end) == true end

local DIR = debug.getinfo(1, "S").source:match("^@(.*)[/\\]Scripts[/\\]")
local cfg = { fade = "1,0.8,0.55,0.35,0.15,0", enabled = "on", scale = "10", height = "200", side = "70", peak_before = "0.45", tilt = "55", reach = "-8", tilt_sign = "-1", yaw_offset = "0", debug = "off" }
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
-- A paw: a PoseableMeshComponent on a bare actor, in the reference pose, moved and tilted as a
-- whole about its toe ball, with the toe joint (ball_l) turned back by the same angle so the toes
-- stay flat on the ground while the leg rolls over them. If a poseable mesh cannot be made, a
-- plain SkeletalMeshActor is used and the toes tilt with the leg.
local function new_paw(ctx, mirror)
    local mesh, mat = get_asset(MESH), get_asset(MAT)
    if not valid(mesh) or not valid(mat) then log("paw mesh or material missing (%s, %s)", tostring(valid(mesh)), tostring(valid(mat))); return nil end
    local s = num("scale")
    local xf = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = V(0, 0, -100000), Scale3D = V(1, 1, 1) }
    local a, skc, poseable
    local pcls = StaticFindObject("/Script/Engine.PoseableMeshComponent")
    if cfg.poseable ~= "off" and valid(pcls) then
        a = safe(function() local x = gs():BeginDeferredActorSpawnFromClass(ctx, StaticFindObject("/Script/Engine.Actor"), xf, 1, nil, 0); gs():FinishSpawningActor(x, xf, 0); return x end)
        skc = valid(a) and safe(function() return a:AddComponentByClass(pcls, false, xf, false) end)
        if valid(skc) then
            safe(function() skc:SetSkinnedAssetAndUpdate(mesh, true) end)
            if not valid(safe(function() return skc:GetSkinnedAsset() end)) then safe(function() skc:SetSkeletalMesh(mesh, true) end) end
            poseable = valid(safe(function() return skc:GetSkinnedAsset() end)) or valid(safe(function() return skc.SkeletalMesh end))
        end
        if not poseable then
            if DEBUG then log("no poseable paw (%s, %s); plain mesh instead", tostring(valid(a)), tostring(valid(skc))) end
            if valid(a) then safe(function() a:K2_DestroyActor() end) end
            a, skc = nil, nil
        end
    end
    if not poseable then
        a = gs():BeginDeferredActorSpawnFromClass(ctx, StaticFindObject("/Script/Engine.SkeletalMeshActor"), xf, 1, nil, 0); gs():FinishSpawningActor(a, xf, 0)
        if not valid(a) then return nil end
        skc = a.SkeletalMeshComponent
        safe(function() skc:SetSkeletalMeshAsset(mesh) end)
    end
    safe(function() a:SetActorScale3D(V(s, s, s)) end)
    safe(function() a:SetActorEnableCollision(false) end)
    safe(function() skc:SetCollisionEnabled(0) end)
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
    local paw = { actor = a, skc = skc, mids = mids, mirror = mirror, poseable = poseable, opacity = -1, hidden = false, state = "idle" }
    safe(function() a:SetActorHiddenInGame(true) end); paw.hidden = true
    if DEBUG then log("paw%s made: %s, %d materials", mirror and " R" or " L", poseable and "poseable" or "plain", #mids) end
    return paw
end

local BALL, TOE = FName("ball_l"), FName("ToeMid2_L")
-- Offsets from the paw's own bones once it has drawn a frame; then, for a poseable paw, which
-- way the toe joint has to turn to undo the leg's tilt (tried both ways, the flatter one kept).
local function measure(paw)
    local a, skc = paw.actor, paw.skc
    local o = a:K2_GetActorLocation()
    local function bone(n) return safe(function() return skc:GetSocketLocation(FName(n)) end) end
    if not paw.ball then
        local foot, ball, tl, tr = bone("foot_l"), bone("ball_l"), bone("thigh_l"), bone("thigh_r")
        if not (foot and ball and tl and tr) then return false end
        if math.abs(foot.X - o.X) + math.abs(foot.Y - o.Y) + math.abs(foot.Z - o.Z) < 0.01 then return false end -- not posed yet
        if paw.mirror and not paw.mirrored then
            -- the right foot: the left one mirrored across the avatar's side-to-side axis
            local l, s = sub(tl, tr), num("scale")
            paw.lat_c = math.abs(l.X) >= math.abs(l.Y) and V(1, 0, 0) or V(0, 1, 0)
            safe(function() a:SetActorScale3D(paw.lat_c.X == 1 and V(-s, s, s) or V(s, -s, s)) end); paw.mirrored = true
            return false
        end
        paw.ball = sub(ball, o)
        paw.centre = V((foot.X + ball.X) / 2 - o.X, (foot.Y + ball.Y) / 2 - o.Y, 0)
        local f = sub(ball, foot); paw.fwd_yaw0 = math.deg(math.atan(f.Y, f.X))
        paw.lat = sub(tl, tr) -- toward the avatar's left
        if not paw.lat_c then paw.lat_c = math.abs(paw.lat.X) >= math.abs(paw.lat.Y) and V(1, 0, 0) or V(0, 1, 0) end
        local toe = bone("ToeMid2_L")
        paw.toe_dz0 = toe and (toe.Z - ball.Z) or 0
        paw.ball_r0 = paw.poseable and safe(function() return skc:GetBoneRotationByName(BALL, 1) end) or nil
        if DEBUG then log("paw%s measured: centre (%.0f %.0f) ball (%.0f %.0f %.0f) forward yaw %.0f lateral (%.0f %.0f %.0f)", paw.mirror and " R" or " L",
            paw.centre.X, paw.centre.Y, paw.ball.X, paw.ball.Y, paw.ball.Z, paw.fwd_yaw0, paw.lat.X, paw.lat.Y, paw.lat.Z) end
        if not paw.ball_r0 then paw.toe_sign = 0; paw.fwd_yaw = paw.fwd_yaw0; return true end
        paw.cal = 1
    end
    -- calibration: pose with a 40 degree tilt and each toe sign, a frame apart
    local function toe_err()
        local b, t = bone("ball_l"), bone("ToeMid2_L")
        return (b and t) and math.abs((t.Z - b.Z) - paw.toe_dz0) or 1e9
    end
    paw.fwd_yaw = paw.fwd_yaw0
    if paw.cal == 1 then paw.toe_sign = 1; paw.place(paw, V(0, 0, -100000), 0, 0, 40, 1); paw.cal = 2; return false end
    if paw.cal == 2 then paw.err1 = toe_err(); paw.toe_sign = -1; paw.place(paw, V(0, 0, -100000), 0, 0, 40, 1); paw.cal = 3; return false end
    local err2 = toe_err()
    paw.toe_sign = (paw.err1 <= err2) and 1 or -1
    if DEBUG then log("paw%s toes: error %.1f with +, %.1f with -, using %s", paw.mirror and " R" or " L", paw.err1, err2, paw.toe_sign > 0 and "+" or "-") end
    paw.cal = nil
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

-- Puts the paw so its toe ball sits where it would with the paw centre on spot (a ground
-- point), facing yaw, raised by lift cm and rolled heel-up by tilt degrees about the toe ball.
-- toes = 1 keeps the toes flat on the ground; 0 lets them follow the leg.
local function place(paw, spot, yaw, lift, tilt, toes)
    local base = { Pitch = 0, Yaw = yaw - paw.fwd_yaw + num("yaw_offset"), Roll = 0 }
    local rot = base
    local sgn = num("tilt_sign") * (paw.mirror and -1 or 1)
    if math.abs(tilt) > 0.1 then
        local lat = rotate(paw.lat, base)
        local l = math.sqrt(lat.X * lat.X + lat.Y * lat.Y + lat.Z * lat.Z); if l > 0 then lat = mul(lat, 1 / l) end
        rot = kml():ComposeRotators(base, kml():RotatorFromAxisAndAngle(lat, tilt * sgn))
    end
    local rest = sub(spot, rotate(paw.centre, base))
    local ball_rest = add(rest, rotate(paw.ball, base))
    local loc = sub(add(ball_rest, V(0, 0, lift)), rotate(paw.ball, rot))
    safe(function() paw.actor:K2_SetActorLocationAndRotation(loc, rot, false, {}, true) end)
    if paw.ball_r0 and paw.toe_sign and paw.toe_sign ~= 0 then
        local undo = kml():RotatorFromAxisAndAngle(paw.lat_c, -tilt * (toes or 0) * paw.toe_sign)
        local r = kml():ComposeRotators(paw.ball_r0, undo)
        safe(function() paw.skc:SetBoneRotationByName(BALL, r, 1) end)
    end
    paw.at = { spot = copy(spot), lift = lift }
end

-- ---- Steppers -----------------------------------------------------------------------------------
-- One per Stomper: its last stomps, its two paws, and which foot is next.
local steppers = {}
local function now() return os.clock() end

local function interval(st)
    local s, k = st.state or 1, st.slow or 1
    if s == 2 then return 0.5 * k, 0.6 * k end
    if s == 3 then return 0.4 * k, 0.8 * k end
    return 1.5 * k, 2.0 * k
end

local function stepper_for(actor, ctx)
    ctx = ctx or actor
    local key = safe(function() return actor:GetFullName() end)
    if not key then return nil end
    local st = steppers[key]
    if st and valid(st.actor) then return st end
    st = { actor = actor, ctx = ctx, key = key, foot = 1, paws = {}, slow = actor.slow }
    for i = 1, 2 do st.paws[i] = new_paw(ctx, i == 2); if st.paws[i] then st.paws[i].place = place end end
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

-- debug: where the ankle is against the toe ball, along the way the paw faces (+ = ahead) and up
local function ankle(paw)
    local f = safe(function() return paw.skc:GetSocketLocation(FName("foot_l")) end)
    local b = safe(function() return paw.skc:GetSocketLocation(BALL) end)
    if not (f and b) then return 0, 0 end
    local r = math.rad(paw.yaw or 0)
    return (f.X - b.X) * math.cos(r) + (f.Y - b.Y) * math.sin(r), f.Z - b.Z
end


-- The gait of one paw, as a digitigrade walk: contact (reaching a little forward, solid), stance
-- (toes planted, the leg rolls forward over them, heel rising, fading out), lift-off when the
-- other paw lands, swing (a low arc forward to the predicted next spot, unseen at first, fading
-- in just before it lands), and contact again where the Stomper really stomps.
local function on_stomp(actor, ctx)
    if cfg.enabled ~= "on" then return end
    local st = stepper_for(actor, ctx)
    if not st then return end
    local t = now()
    local p = actor:K2_GetActorLocation()
    st.state = safe(function() return actor.CurrentState end) or 1
    local yaw = facing(st, p)
    local lo, hi = interval(st)
    -- this paw lands: from wherever it is now, onto the real spot
    local paw = st.paws[st.foot]
    local spot = add(ground(st.ctx, p), side_offset(yaw, st.foot))
    paw.from = paw.at and paw.state ~= "idle" and paw.opacity > 0.01 and copy(paw.at.spot) or nil
    paw.state, paw.t0, paw.spot, paw.yaw, paw.lo, paw.hi, paw.logged = "stance", t, spot, yaw, lo, hi, false
    paw.follow = { base = copy(p), side = side_offset(yaw, st.foot) }
    if DEBUG then log("stomp %s at (%.0f %.0f %.0f), ground %.0f, state %d, foot %d", st.key:match("[^%.]+$"), p.X, p.Y, p.Z, spot.Z, st.state, st.foot) end
    -- predict the next stomp: the same step again
    local step = st.last and sub(p, st.last) or nil
    if not step or len2(step) < 100 or len2(step) > 1500 then
        local f = actor:GetActorForwardVector(); step = V(f.X * 500, f.Y * 500, 0)
    end
    st.prev, st.last, st.t_last = st.last, copy(p), t
    st.foot = 3 - st.foot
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
    -- the other paw lifts off now (the moment this one lands) and swings to the predicted spot
    local nxt = st.paws[st.foot]
    local to = add(ground(st.ctx, q), side_offset(nyaw, st.foot))
    if DEBUG and nxt.state == "stance" and nxt.a0 then
        local a1, h1 = ankle(nxt)
        log("stance %s: ankle %.0f ahead / %.0f up at landing, %.0f ahead / %.0f up at lift-off (tilt %.0f)", nxt.mirror and "R" or "L", nxt.a0, nxt.h0, a1, h1, nxt.tilt or 0)
    end
    if nxt.state == "stance" and nxt.spot then
        nxt.swing_from, nxt.swing_tilt0, nxt.yaw0 = copy(nxt.spot), nxt.tilt or num("tilt"), nxt.yaw
    else -- no stance to lift from (the first step, or a lost one): come from a step behind, unseen
        nxt.swing_from, nxt.swing_tilt0, nxt.yaw0 = sub(to, mul(V(step.X, step.Y, 0), 2)), num("tilt"), nyaw
    end
    nxt.state, nxt.spot, nxt.yaw = "swing", to, nyaw
    nxt.t_lift, nxt.t_due, nxt.t_late = t, t + lo, t + hi + 0.4
end


local function lerp(a, b, k) return a + (b - a) * k end
local function lerp_yaw(a, b, k) local d = ((b - a + 540) % 360) - 180; return a + d * k end
local function vlerp(a, b, k) return V(lerp(a.X, b.X, k), lerp(a.Y, b.Y, k), lerp(a.Z, b.Z, k)) end

-- Per frame: every paw's place, roll and opacity from its state and the clock.
local function animate(paw, st, t)
    if not paw.fwd_yaw or paw.cal then if not measure(paw) then return end end
    local peak, roll, reach, H = num("peak_before"), num("tilt"), num("reach"), num("height")
    if paw.state == "stance" then
        -- clients may see the Stomper's move a little after its stomp: follow it at first
        local cur = safe(function() return st.actor:K2_GetActorLocation() end)
        if cur and len2(sub(cur, paw.follow.base)) > 150 and t - paw.t0 < 0.4 then
            paw.spot = add(ground(st.ctx, cur), paw.follow.side); paw.follow.base = copy(cur)
        end
        local dt = t - paw.t0
        -- slide the last few cm onto the real spot if the prediction was off
        local spot = paw.spot
        local sl = st.slow or 1
        if paw.from and dt < 0.12 * sl then spot = vlerp(paw.from, paw.spot, smooth(dt / (0.12 * sl))) end
        -- roll over the toes for one expected step, then hold until lift-off
        local k = clamp(dt / paw.lo, 0, 1)
        paw.tilt = lerp(reach, roll, k * k * (3 - 2 * k) * 0.85 + k * 0.15)
        place(paw, spot, paw.yaw, 0, paw.tilt, 1)
        set_opacity(paw, 1 - smooth((dt - 0.15 * sl) / math.max(0.2, paw.lo * 0.8)))
        if dt > paw.hi + 1.0 then paw.state = "idle" end -- the other paw never landed
        if DEBUG and not paw.logged then
            paw.logged = true
            paw.a0, paw.h0 = ankle(paw)
            local l = safe(function() return paw.actor:K2_GetActorLocation() end) or V(0, 0, 0)
            log("planted paw at (%.0f %.0f %.0f) for spot (%.0f %.0f %.0f), hidden %s", l.X, l.Y, l.Z, paw.spot.X, paw.spot.Y, paw.spot.Z, tostring(safe(function() return paw.actor.bHidden end)))
        end
    elseif paw.state == "swing" then
        if t > paw.t_late then paw.state = "fading"; paw.t0 = t; return end
        local k = clamp((t - paw.t_lift) / math.max(0.05, paw.t_due - paw.t_lift), 0, 1)
        local over = math.max(0, t - paw.t_due) / math.max(0.05, paw.t_late - paw.t_due)
        local e = smooth(k)
        local pos = vlerp(paw.swing_from, paw.spot, e)
        pos.Z = lerp(paw.swing_from.Z, paw.spot.Z, e)
        local lift = H * math.sin(math.pi * math.min(1, k * 1.05)) + 25 * (1 - over) * k + 5
        -- the paw trails while it leaves (more heel-up), then reaches forward to land
        local fold = roll + 15
        local tilt = k < 0.35 and lerp(paw.swing_tilt0, fold, smooth(k / 0.35)) or lerp(fold, reach, smooth((k - 0.35) / 0.65))
        place(paw, pos, lerp_yaw(paw.yaw0 or paw.yaw, paw.yaw, e), lift, tilt, 1 - 0.7 * math.sin(math.pi * k))
        set_opacity(paw, peak * smooth((k - 0.55) / 0.45) + 0.2 * over)
    elseif paw.state == "fading" then
        local k = (t - paw.t0) / 0.35
        if k >= 1 then paw.state = "idle"; set_opacity(paw, 0); return end
        place(paw, paw.spot, paw.yaw, 30 + H * 0.5 * k, lerp(reach, roll, k), 1 - k)
        set_opacity(paw, (peak + 0.2) * (1 - k))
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
    -- demo_slow (a test knob, not in settings.default.txt) runs the demo in slow motion
    local slow = math.max(1, tonumber(cfg.demo_slow) or 1)
    local fake = { CurrentState = 1, n = 0, slow = slow }
    function fake:IsValid() return true end
    function fake:GetFullName() return "demo" end
    function fake:K2_GetActorLocation() return copy(self.pos) end
    function fake:GetActorForwardVector() return self.fwd end
    local pawn_ref
    LoopInGameThreadWithDelay(math.floor(1700 * slow), function()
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
        if DEBUG then log("demo step %d", fake.n) end
        if not ok then log("demo stomp failed: %s", tostring(err)) end
        return false
    end)
    log("demo on: a pretend Stomper walks in front of the player")
end
log("%s loaded (scale %s, enabled %s)", VERSION, cfg.scale, cfg.enabled)
