-- Offline check of the per-frame arm code in ue4ss/ItR2Avatar/Scripts/main.lua (lua 5.4, from
-- the repo root: lua tools/arms_test.lua [main.lua]). Stand-in players with moving hands: the
-- code must run without errors, write the poles and offsets, and treat far players less often.
local src = assert(io.open(arg[1] or "ue4ss/ItR2Avatar/Scripts/main.lua")):read("a"):gsub("\r\n", "\n")
local a = src:find("local function slots_keep", 1, true)
local b = src:find("\n-- After a level loads the game sets up", a, true)
local c = src:find("-- Elbows. The game's arm solver", 1, true)
local d = src:find("-- The avatar is shown once its anim instance", c, true)
local clock, calls, addr = 0, 0, 0
local function V(x, y, z) return { X = x, Y = y, Z = z } end
local function obj(t) addr = addr + 1; local id = addr; t.GetAddress = function() return id end; return t end
local bones = { upperarm_l = V(15, 0, 140), upperarm_r = V(-15, 0, 140), hand_l = V(20, 35, 115), hand_r = V(-20, 35, 115),
    middle_01_l = V(20, 44, 115), middle_01_r = V(-20, 44, 115), foot_l = V(10, 0, 8), foot_r = V(-10, 0, 8) }
local function mesh(x, inst, shift)
    return obj({ K2_GetComponentLocation = function() calls = calls + 1; return V(x, 0, 0) end, GetForwardVector = function() return V(1, 0, 0) end,
        GetRightVector = function() return V(0, 1, 0) end, GetUpVector = function() return V(0, 0, 1) end,
        GetSocketLocation = function(_, n) calls = calls + 1; local p = assert(bones[n], n); return V(p.X + x + (n:find("hand") and shift or 0) + math.sin(clock), p.Y, p.Z) end,
        GetAnimInstance = function() calls = calls + 1; return inst end, DoesSocketExist = function() return true end })
end
local APPLIED = {}
local function player(key, x, is_local)
    local i, f, pp = obj({}), obj({}), obj({})
    local body = mesh(x, obj({ LegsScale = V(0.8, 1, 1) }), 0); body.PostProcessAnimInstance = pp
    APPLIED[key] = { shown = true, is_local = is_local, comp = mesh(x, i, 0), body = body, fp = is_local and mesh(x, f, 0) or nil, arms_class = {}, scale = 1,
        pawn = obj({ PhysicsHandLeft = mesh(x, nil, 1.5), PhysicsHandRight = mesh(x, nil, 1.5) }), inst = i, inst_fp = f, pp = pp }
    return APPLIED[key]
end
local env = setmetatable({ os = { clock = function() return clock end }, FName = function(n) return n end }, { __index = _G })
local S = { elbows = "natural", hand_anchor = "on", legs = "on", face = "off", dynamics = "on" }
local code = "local S, APPLIED, M, SLOTS, safe, valid, fname, FN, log, vlog, cfg, comp_named, my_pc = ...\n" .. src:sub(a, b) .. "\n" .. src:sub(c, d - 1) .. "\nreturn arms"
local M, logs = {}, {}
local arms = assert(load(code, "arms", "t", env))(S, APPLIED, M, {}, function(f) local ok, r = pcall(f); return ok and r or nil end, function(o) return o ~= nil end,
    tostring, function(n) return n end, function(...) logs[#logs + 1] = string.format(...) end, function() end, {}, function() end, function() end)
local n, fails = 0, 0
local function check(what, ok) n = n + 1; if not ok then fails = fails + 1 end; print((ok and "ok   " or "FAIL ") .. what) end
local me, near, mid, far = player("me", 0, true), player("near", 300), player("mid", 1500), player("far", 4000)
local count = {}
for _, r in pairs(APPLIED) do
    count[r] = 0
    setmetatable(r.inst, { __newindex = function(t, k, v) if k == "HandOffsetL" then count[r] = count[r] + 1 end; rawset(t, "_" .. k, v) end })
end
for _ = 1, 120 do clock = clock + 1 / 90; arms() end
check("yours every frame", count[me] == 120); check("near every frame", count[near] == 120)
if M.arm_stride then check("10 to 25 m: every second", count[mid] == 60); check("beyond: every fourth", count[far] == 30) end
for k, r in pairs({ me = me, near = near, mid = mid, far = far }) do
    check(k .. ": hand put 1.5 cm over, not further", r.inst._HandOffsetL and r.inst._HandOffsetL.X > 1.4)
    check(k .. ": elbows on the hidden body", r.pp.ElbowPoleL and r.pp.ElbowPoleR and r.pp.ElbowAlphaL == 1 and r.inst._ElbowAlphaL == 0)
    check(k .. ": legs scaled", r.inst._LegAlpha == 1)
    check(k .. ": no errors", not r.leg_err and not r.helm_err and not r.face_err)
end
check("your first-person copy too", me.inst_fp.HandOffsetL ~= nil)
for _, l in ipairs(logs) do if not l:find("^legs: the game's") then print("log: " .. l) end end
local pole = me.pp.ElbowPoleL
print(string.format("%d checks, %d failures; %.0f engine calls a frame for four players; your left elbow's pole %.3f %.3f %.3f", n, fails, calls / 120, pole.X, pole.Y, pole.Z))
