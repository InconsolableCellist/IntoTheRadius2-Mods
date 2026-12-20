-- ItR2 CrashFix 0.1.1: keeps the game off its cached HLOD visibility code, which crashes.
--
-- A player's crash report (2026-12-19, 23:28:56) ends on the render thread in the engine's
-- FLODSceneTree::UpdateVisibilityStates, reading address 8: an entry the code had just listed
-- was not found in the studio's cache. That cache is used only when the console variable
-- CM.r.Visibility.HLODUpdateVisibilityStates.Method is 1 ("Default UE with cache"). The game's
-- own DefaultEngine.ini says 0 ("Default UE"), yet it reads 1 from the startup level on
-- (measured 2026-12-19, through the menu and six hub loads); what raises it is not known.
--
-- The game's SetMethodAndCleanCache command changes it on the render thread, between frames.
-- The same command with 1 still gets through after "Method 0" from the console (measured), so
-- the value is read back every second and set again.
local VERSION = "0.1.1"
local BASE = "CM.r.Visibility.HLODUpdateVisibilityStates."

local function log(s, ...) print("[ItR2CrashFix] " .. string.format(s, ...) .. "\n") end
local function valid(o) return o ~= nil and type(o) == "userdata" and o:IsValid() end

local set, confirmed, raised, broken = false, false, 0, false

local function tick()
    local ksl = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    if not valid(ksl) then return end
    local now = ksl:GetConsoleVariableIntValue(BASE .. "Method")
    if set and now == 0 then
        if not confirmed then confirmed = true; log("working: the cached method is off") end
        return
    end
    local pc = FindFirstOf("PlayerController") -- looked up only when there is something to set
    if not valid(pc) then return end
    if set then
        raised = raised + 1
        if raised <= 20 then log("method is %s again, setting 0 (%d times so far)", tostring(now), raised) end
    else
        log("method was %s, setting 0", tostring(now))
    end
    ksl:ExecuteConsoleCommand(pc, BASE .. "SetMethodAndCleanCache 0", pc)
    ksl:ExecuteConsoleCommand(pc, BASE .. "Method 0", pc)
    set, confirmed = true, false
end

LoopInGameThreadWithDelay(1000, function()
    if broken then return end
    local ok, err = pcall(tick)
    if not ok then broken = true; log("NOT working: %s", tostring(err)) end
end)
log("%s loaded", VERSION)
