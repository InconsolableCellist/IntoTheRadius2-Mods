-- ItR2 BedFix 0.1.1: sleeping in co-op with everybody merely around the bed.
--
-- The game lets you sleep only when every player is near. RadiusBed:ArePlayersNear() passes
-- when alone; in co-op it wants the actor location of every pawn within CollisionRadius (2 m)
-- of the bed's own. With three players that fails while all stand at the bed (the user,
-- 2026-12-19). A likely reason, not proven: a VR pawn's location need not be where the head is.
-- So the radius is raised right before the game's check reads it. Nothing else is changed, no
-- object is kept, and nothing runs at any other time.
local VERSION = "0.1.1"
local RADIUS_CM = 1000

local NAME = "[ItR2BedFix] "
local function log(s, ...) print(NAME .. string.format(s, ...) .. "\n") end
local function valid(o) return o ~= nil and type(o) == "userdata" and o:IsValid() end

-- "2.4 m, 3.1 m": how far the game thinks each player is, for the log.
local function distances(bed)
    local out, at = {}, bed:K2_GetActorLocation()
    local pawns = FindAllOf("RadiusPlayerCharacterGameplay") or {}
    for _, p in ipairs(pawns) do
        if valid(p) then
            local l = p:K2_GetActorLocation()
            out[#out + 1] = string.format("%.1f m", math.sqrt((l.X - at.X) ^ 2 + (l.Y - at.Y) ^ 2 + (l.Z - at.Z) ^ 2) / 100)
        end
    end
    return table.concat(out, ", ")
end

local last = -math.huge
local ok, err = pcall(RegisterHook, "/Script/IntoTheRadius2.RadiusBed:ArePlayersNear", function(self)
    local done, why = pcall(function()
        local bed = self:get()
        if not valid(bed) then return end
        local was = bed.CollisionRadius
        if was < RADIUS_CM then bed.CollisionRadius = RADIUS_CM end
        local now = os.clock()
        if now - last > 5 then
            last = now
            log("bed check: radius %d cm, now %d cm; players at %s", was, bed.CollisionRadius, distances(bed))
        end
    end)
    if not done then log("failed: %s", tostring(why)) end
end)
if ok then log("0.1.1 loaded: everybody within %d m of the bed can sleep", RADIUS_CM // 100)
else log("0.1.1 is NOT working: %s", tostring(err)) end
