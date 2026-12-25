-- ItR2 VisualCues, the route marks: hold one of the game's laser pointers in your hand (not on
-- a gun), switch it on, and pull the trigger: numbered points stay in the world for everybody
-- with the mod, so that a plan can be shown instead of spoken (the user, 2026-12-17/18).
--   trigger with the dot on something    the next number there, up to route_max
--   trigger with the dot on your number  takes it away; the later ones count down
--   trigger held for a second            takes all of yours away
--   trigger at the sky, or laser off     nothing of ours: the game switches the laser
-- They fade together some time after a player's last one (route_seconds), and go when the
-- level does. No line between them (the user's choice).
--
-- No hooks: the hands, the trigger and the laser are only read, at most once a frame. The
-- game's own trigger probably switches the laser too (OnUsed): after a mark it is switched
-- back on the same way, if it went off. The dot is our own line trace, so that it reaches as
-- far as you can see and not only as far as the game draws the beam.
--
-- Each mark is drawn by a widget component of its own, as the HUD is (hud.lua says why),
-- standing at its point, turned to you, smaller with the distance (not below what can be read),
-- through walls.
return function(M)
    local L, safe, valid, addr, log = M.L, M.safe, M.valid, M.addr, M.log
    local K = { store = L.new_marks(), pool = {}, held = {}, trig = { left = L.new_trigger(), right = L.new_trigger() }, made = 0 }
    local POINTER = "/Game/ITR2/BPs/Items/Firearms/Attachments/Illumination/BPA_Attachment_Pointer.BPA_Attachment_Pointer_C"
    local PX = 192
    local SIDES = { "left", "right" }

    -- The level is gone and everything in it: let go without touching it.
    function K.forget()
        K.store, K.pool, K.held, K.pool_pawn, K.restore, K.told = L.new_marks(), {}, {}, nil, nil, nil
        K.trig = { left = L.new_trigger(), right = L.new_trigger() }
    end
    function K.any() return next(K.store) ~= nil end

    -----------------------------------------------------------------------------------------
    -- The pointer in your hand
    -----------------------------------------------------------------------------------------
    local function same(h) return valid(h.actor) and addr(h.actor:GetClass()) == h.cls end
    -- Five times a second: which hand holds a pointer. On a gun the hand holds the gun.
    function K.look(pawn)
        local cls = StaticFindObject(POINTER) -- loaded once there is such an item
        if not M.S().route_marks or not valid(pawn) or not valid(cls) then K.held = {}; return end
        for _, side in ipairs(SIDES) do
            local found = nil
            local hand = safe(function() return pawn[side == "left" and "LeftMotionController" or "RightMotionController"] end)
            if valid(hand) then
                local out = {}
                safe(function() hand:GetGrippedActors(out) end)
                for _, a in ipairs(M.to_list(out)) do
                    if not found and safe(function() return a:IsA(cls) end) == true then found = a end
                end
            end
            local old = K.held[side]
            if not found then K.held[side] = nil
            elseif not old or addr(found) ~= old.addr then
                K.held[side] = { actor = found, addr = addr(found), cls = addr(found:GetClass()) }
                K.trig[side] = L.new_trigger() -- a trigger already pulled (to pick it up) is no press
                log("route: laser pointer in the %s hand", side)
            end
        end
    end

    local CLICKS = {}
    for _, side in ipairs(SIDES) do
        CLICKS[side] = {}
        local s = side == "left" and "Left" or "Right"
        for _, f in ipairs({ "OculusTouch_", "ValveIndex_", "MixedReality_", "Vive_" }) do
            CLICKS[side][#CLICKS[side] + 1] = { KeyName = FName(f .. s .. "_Trigger_Click") }
        end
    end
    -- 0 to 1: what the game itself keeps for the finger, else the controller's trigger click.
    function K.trigger(pawn, side)
        local v = safe(function() return pawn[side == "left" and "TriggerAlphaLeft" or "TriggerAlphaRight"] end)
        v = type(v) == "number" and v or 0
        if v < 0.5 and K.clicked(side) then return 1 end
        return v
    end
    function K.clicked(side)
        local pc = M.local_pc()
        for _, k in ipairs(CLICKS[side]) do if pc and pc:IsInputKeyDown(k) == true then return true end end
        return false
    end

    -- For the log only: a trigger the game takes for pulled over 15 seconds (the user's lighter
    -- stayed lit in the backpack and no laser could be switched, 2026-12-19). It tells whether
    -- the controller says so too.
    local pulled = {}
    function K.watch(now, pawn)
        for _, side in ipairs(SIDES) do
            local v = pawn[side == "left" and "TriggerAlphaLeft" or "TriggerAlphaRight"]
            if type(v) ~= "number" or v < 0.5 then
                if pulled[side] and pulled[side].told then M.event("Trigger %s: let go again", side) end
                pulled[side] = nil
            else
                local p = pulled[side] or { at = now }
                pulled[side] = p
                if not p.told and now - p.at > 15 then
                    p.told = true
                    M.event("Trigger %s: pulled for 15 s says the game (%.2f); the controller's click says %s", side, v, K.clicked(side) and "pulled" or "not pulled")
                end
            end
        end
    end

    -- Where the pointer points: from, direction, and the place it hits (nil: nothing in reach).
    function K.trace(pawn, actor)
        local p, f = actor:K2_GetActorLocation(), actor:GetActorForwardVector()
        local from = { x = p.X / 100, y = p.Y / 100, z = p.Z / 100 }
        local dir = { x = f.X, y = f.Y, z = f.Z }
        local far = M.S().route_range_meters * 100
        local none, hit = { R = 0, G = 0, B = 0, A = 0 }, {}
        local ksl = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
        -- From 20 cm ahead, past the pointer itself; the pawn is ignored as "self".
        local ok = ksl:LineTraceSingle(pawn, { X = p.X + f.X * 20, Y = p.Y + f.Y * 20, Z = p.Z + f.Z * 20 },
            { X = p.X + f.X * far, Y = p.Y + f.Y * far, Z = p.Z + f.Z * far }, 0, false, {}, 0, hit, true, none, none, 0.0)
        local i = ok and hit.ImpactPoint or nil
        return from, dir, i and { x = i.X / 100, y = i.Y / 100, z = i.Z / 100 } or nil
    end

    local function mine() local pc = M.local_pc(); return pc and M.pc_pid(pc) end
    local function tell(now, text, id) M.flash(now, text, "mark" .. L.mark_color(id), 2) end

    local function press(now, pawn, side, h)
        local id = mine()
        if not id then return end
        local from, dir, hit = K.trace(pawn, h.actor)
        local list = K.store[id] and K.store[id].list or {}
        local op, k = L.mark_press(list, from, dir, hit, M.S().route_max)
        if op == "none" then M.vlog("route: nothing within %g m to mark", M.S().route_range_meters); return end
        K.restore = { side = side, till = now + 0.5 }
        if op == "full" then tell(now, "All " .. M.S().route_max .. " points used", id); return end
        if op == "add" then
            k = L.mark_add(K.store, id, nil, hit)
            K.store[id].at = now
            M.event("Route: point %d marked%s", k, M.head() and (", " .. L.where(M.head(), hit)) or "")
            M.NET.mark("add", k, hit)
        else
            L.mark_erase(K.store, id, k)
            M.event("Route: point %d taken away", k)
            M.NET.mark("erase", k)
        end
        M.buzz_once(side)
        local why = not K.told and M.NET.marks_alone()
        if why then K.told = true; M.event("Route: %s", why); M.flash(now, "Only you see your points", "text", 3) end
    end

    -- Every frame, and nearly free while no hand holds a pointer.
    function K.input(now, pawn)
        if not M.S().route_marks or not valid(pawn) then return end
        for _, side in ipairs(SIDES) do
            local h = K.held[side]
            if h and not same(h) then K.held[side] = nil; h = nil end
            if h then
                local on = h.actor.bIsOn == true
                local what = L.trigger(K.trig[side], now, M.trigger(pawn, side), M.S().route_clear_seconds)
                -- The game may have switched the laser in this same frame: what counts is how
                -- it was in the frame before.
                if what == "press" then
                    M.vlog("route: trigger, laser was %s, is %s", h.on and "on" or "off", on and "on" or "off")
                    if h.on then press(now, pawn, side, h) end
                elseif what == "hold" and K.trig[side].ours then
                    local id = mine()
                    if id and K.store[id] then
                        K.store[id] = nil
                        M.event("Route: all points taken away")
                        M.NET.mark("clear")
                        M.buzz_once(side)
                        tell(now, "Points cleared", id)
                    end
                end
                if what == "press" then K.trig[side].ours = h.on end
                local r = K.restore
                if r and r.side == side then
                    if now >= r.till then K.restore = nil
                    elseif not on then
                        K.restore = nil
                        safe(function() h.actor:OnUsed() end)
                        if h.actor.bIsOn ~= true then safe(function() h.actor:DoChangeState(true) end) end
                        on = h.actor.bIsOn == true
                        log("route: the trigger switched the laser off; switched back %s", on and "on" or "FAILED")
                    end
                end
                h.on = on
            end
        end
    end

    -----------------------------------------------------------------------------------------
    -- Other players' points (from net.lua)
    -----------------------------------------------------------------------------------------
    function K.receive(op, id, k, pos, name, quiet)
        local now = M.clock()
        if op == "add" then
            if not L.mark_add(K.store, id, k, pos, name) then return false end
            K.store[id].at = now
            M.event("Route: %s marked point %d%s", name, k, M.head() and (", " .. L.where(M.head(), pos)) or "")
            if not quiet then tell(now, L.short_name(name) .. ": point " .. k, id) end
        elseif op == "erase" then
            return L.mark_erase(K.store, id, k)
        elseif op == "clear" then
            if not K.store[id] then return false end
            K.store[id] = nil
        end
        return true
    end

    -----------------------------------------------------------------------------------------
    -- Drawing
    -----------------------------------------------------------------------------------------
    local function build(pawn)
        local kit = M.H.kit
        local cls = kit.need(M.panel_class(), "the game's text widget")
        local pc = M.local_pc()
        local w = kit.need(StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary"):Create(pc, cls, pc), "a point's widget")
        local xf = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = 0, Y = 0, Z = 0 }, Scale3D = { X = 1, Y = 1, Z = 1 } }
        -- Not attached to anything: it stays where it is put.
        local comp = kit.need(pawn:AddComponentByClass(StaticFindObject("/Script/UMG.WidgetComponent"), true, xf, true), "a point's component")
        kit.look(comp)
        pawn:FinishAddComponent(comp, true, xf)
        kit.harmless(comp)
        comp:SetDrawSize({ X = PX, Y = PX })
        local child, canvas = M.canvas_child(w)
        kit.need(canvas, "the point's canvas")
        child:SetVisibility(1)
        local c, r = PX / 2, PX * 0.30
        local ring = kit.group(canvas, c, c, PX)
        for i = 1, 20 do
            local deg = i * 18
            local a = math.rad(deg)
            kit.bar(ring.inner, c + r * math.sin(a), c - r * math.cos(a), 2 * r * math.tan(math.rad(9)) + 1, PX * 0.045, deg)
        end
        local m = { comp = comp, cls = addr(comp:GetClass()), ring = ring, number = kit.text_block(canvas, w.PlayerName_txt, PX * 0.34), far = kit.text_block(canvas, w.PlayerName_txt, PX * 0.12) }
        comp:SetWidget(w)
        comp:SetVisibility(false, true)
        K.made = K.made + 1
        if K.made == 1 then log("route: first point drawn, %s", valid(M.get_asset(M.H.NODEPTH)) and "over everything" or "near things can cover it") end
        return m
    end

    -- Your points have faded: taken away for everybody. Each player's own game does this for
    -- theirs, so that the numbers stay the same everywhere; until it says so, another player's
    -- faded points are only not drawn.
    local function expire(now)
        local life, id = M.S().route_seconds, mine()
        local p = id and K.store[id]
        if life > 0 and p and now - (p.at or now) >= life then
            K.store[id] = nil
            M.event("Route: your points faded")
            M.NET.mark("clear")
        end
    end

    -- Thirty times a second while there are points.
    function K.draw(now, head, pawn)
        expire(now)
        if not head or not valid(pawn) or K.failed then return end
        if K.pool_pawn ~= addr(pawn) then K.pool, K.pool_pawn = {}, addr(pawn) end -- they went with the old body
        local kit, cfg = M.H.kit, M.S()
        local all = {}
        for _, mk in ipairs(cfg.enabled and cfg.route_marks and L.marks_list(K.store) or {}) do
            mk.alpha = L.mark_alpha(now - (K.store[mk.id].at or now), cfg.route_seconds)
            if mk.alpha > 0 then all[#all + 1] = mk end
        end
        for i, mk in ipairs(all) do
            local m = K.pool[i]
            if not m then
                local ok, r = pcall(build, pawn)
                if not ok then K.failed = true; M.event("Route: the points cannot be drawn: %s", tostring(r)); return end
                m = r; K.pool[i] = m
            end
            if not valid(m.comp) or addr(m.comp:GetClass()) ~= m.cls then K.pool = {}; return end
            local at = L.mark_view(head, mk.pos, cfg.route_size)
            m.comp:K2_SetWorldLocationAndRotation({ X = mk.pos.x * 100, Y = mk.pos.y * 100, Z = mk.pos.z * 100 }, { Pitch = at.pitch, Yaw = at.yaw, Roll = 0 }, false, {}, true)
            local s = at.width * 100 / PX
            if not m.scale or math.abs(s / m.scale - 1) > 0.01 then m.scale = s; m.comp:SetWorldScale3D({ X = s, Y = s, Z = s }) end
            local rgb, c = L.COLORS["mark" .. L.mark_color(mk.id)], PX / 2
            local dirty = kit.tint(m.ring, rgb, 0.95 * mk.alpha)
            dirty = kit.show(m.ring) or dirty
            dirty = kit.set_text(m.number, tostring(mk.k), c, c, rgb, mk.alpha) or dirty
            -- Whole metres near by, steps of five farther off: fewer redraws.
            local d = at.dist < 20 and math.floor(at.dist + 0.5) or 5 * math.floor(at.dist / 5 + 0.5)
            dirty = kit.set_text(m.far, d .. " m", c, PX * 0.91, rgb, mk.alpha) or dirty
            if not m.visible then m.visible = true; m.comp:SetVisibility(true, true); dirty = true end
            if dirty then m.comp:RequestRedraw() end
        end
        for i = #all + 1, #K.pool do
            local m = K.pool[i]
            if m.visible and valid(m.comp) and addr(m.comp:GetClass()) == m.cls then m.visible = false; m.comp:SetVisibility(false, true) end
        end
        K.shown = #all
    end
    function K.line()
        if not M.S().route_marks then return "off" end
        local mine_n, n = 0, 0
        local id = mine()
        for who, p in pairs(K.store) do n = n + #p.list; if who == id then mine_n = #p.list end end
        return n == 0 and "hold a laser pointer, pull the trigger" or string.format("%d of yours, %d of others", mine_n, n - mine_n)
    end
    return K
end
