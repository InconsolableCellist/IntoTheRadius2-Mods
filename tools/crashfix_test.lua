-- Offline check of ItR2CrashFix against a stand-in game. Run from the repo root.
local cv, rank, pc_ok, calls, loop, out = 0, 0, false, 0, nil, {}
print_ = print; print = function(s) out[#out + 1] = s end
local function obj(t) return debug.setmetatable(io.tmpfile(), { __index = t }) end
local function set(v, r) if r >= rank then cv, rank = v, r end end
local honour = true
local ksl = { IsValid = function() return true end,
    GetConsoleVariableIntValue = function(_, n) assert(n:match("%.Method$")); return cv end,
    ExecuteConsoleCommand = function(_, _, c) calls = calls + 1; if not honour then return end
        if c:match("SetMethodAndCleanCache 0$") then set(0, 1) elseif c:match("Method 0$") then set(0, 2) else error(c) end end }
local K = obj(ksl); local PC = obj({ IsValid = function() return pc_ok end })
function StaticFindObject() debug.setmetatable(K, { __index = ksl }); return K end
function FindFirstOf() debug.setmetatable(K, { __index = { IsValid = function() return pc_ok end, GetConsoleVariableIntValue = ksl.GetConsoleVariableIntValue, ExecuteConsoleCommand = ksl.ExecuteConsoleCommand } }); return K end
function LoopInGameThreadWithDelay(ms, f) assert(ms == 1000); loop = f end
dofile("ue4ss/ItR2CrashFix/Scripts/main.lua")
local n, bad = 0, 0
local function check(c, w) n = n + 1; if not c then bad = bad + 1; print_("FAIL " .. w) end end
local function said(p) for _, s in ipairs(out) do if s:find(p, 1, true) then return true end end end
loop(); check(calls == 0, "nothing without a player")
pc_ok = true; loop(); check(calls == 2, "both commands sent")
check(not said("working: "), "not confirmed before reading back")
loop(); check(calls == 2 and said("working: "), "confirmed")
set(1, 1); check(cv == 0, "the game's change at code priority is refused")
for _ = 1, 100 do loop() end; check(calls == 2, "quiet afterwards")
rank = 0; set(1, 1); loop(); check(cv == 0 and calls == 4 and said("again"), "raised anyway: set again")
honour = false; cv = 1; for _ = 1, 100 do loop() end
local again = 0; for _, s in ipairs(out) do if s:find("again", 1, true) then again = again + 1 end end
check(again == 20, "log does not flood")
ksl.GetConsoleVariableIntValue = function() error("gone") end; local c = calls; loop(); loop()
check(said("NOT working") and calls == c, "an error stops it and is logged")
print_(string.format("%d checks, %d failures", n, bad)); os.exit(bad == 0 and 0 or 1)
