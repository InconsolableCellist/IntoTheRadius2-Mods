-- ItR2 VisualCues, what can be heard: reads the game's own sound state and tells the logic
-- which enemy, anomaly or item made a sound. Nothing here changes the game.
--
-- Every signal was found in the class dumps. Seen in test runs in the Forest (2026-12-14):
-- voice, gunfire (event, clip and gun component), steps, idle, creep, attack, attached.
-- "Both" means it should work on the host and on a client, because each PC plays the sounds
-- itself; the AI controllers and their states exist only on the host and are not used.
--   footsteps  the enemy's place changes (both)
--   voice      BPC_AIActionRender: its AttachedSound plays, or the replicated
--              ActionRenderInfo changes (both)
--   gunfire    mimics: the events OnStartFire / OnStartBurstFire / OnStopFire, fed by the
--              replicated FireInfo; the clip's count going down; the gun's AudioComponent
--              (both)
--   attack     BPC_NPCMeleeAttack: Multicast_ClientStartAttack, Multicast_ChargeAttack (both)
--   reload     mimics: Multicast_Reload (both)
--   idle       fragments: Audio_Idle plays (both)
--   creep      AN_Creep_Notify, the anim notify that plays a creep's steps and scissors (both).
--              AudioCreep alone is not trusted: it looks like one MetaSound that always runs
--              and only sounds when the notify triggers it.
--   other      short sounds attached to the enemy, and sounds blueprints play near it (both
--              where the blueprint runs on both)
return function(M)
    local L, safe, valid, addr = M.L, M.safe, M.valid, M.addr
    local W = { enemies = {}, worlds = {}, players = {}, signals = {}, queue = {}, count = 0 }
    local CM = 100
    function W.forget() W.enemies, W.worlds, W.players, W.queue, W.alarm_since, W.turn, W.listed = {}, {}, {}, {}, nil, 0, nil end

    local function pos_of(o, comp)
        local p = comp and o:K2_GetComponentLocation() or o:K2_GetActorLocation()
        return { x = p.X / CM, y = p.Y / CM, z = p.Z / CM }
    end
    W.pos_of = pos_of
    -- Still the object it was: freed memory gets a new owner that passes IsValid() too.
    local function same(o) return valid(o.actor) and addr(o.actor:GetClass()) == o.cls end
    local function playing(c) return valid(c) and c:IsPlaying() == true end
    local function dist(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) end

    -- The first time each signal fires goes to the log: that is how a test run shows which
    -- of them are real.
    local function signal(name, detail)
        local n = (W.signals[name] or 0) + 1
        W.signals[name] = n
        if n == 1 then M.log("signal first seen: %s%s", name, detail and (" (" .. detail .. ")") or "") end
        if M.on_signal then M.on_signal(name, detail, n) end
    end
    W.signal = signal

    -- How far a component's sound carries, from its attenuation; nil when it does not say.
    local function carries(c)
        return safe(function()
            local a = c.AttenuationSettings
            if not valid(a) then a = c.Sound.AttenuationSettings end
            if not valid(a) then return nil end
            local s = a.Attenuation
            local m = (s.FalloffDistance + s.AttenuationShapeExtents.X) / CM
            return m > 0.5 and m < 2000 and m or nil
        end)
    end

    ---------------------------------------------------------------------------------------
    -- Who and what is around. Asked by class about once a second, never per frame.
    ---------------------------------------------------------------------------------------
    local ENEMY_CLASSES = { "/Script/IntoTheRadius2.RadiusAICharacterBase", "/Script/IntoTheRadius2.RadiusNonHumanAICharacter", "/Script/IntoTheRadius2.RadiusAIPawnBase" }
    local function kind_of(name)
        if name:find("Creep") then return "creep" elseif name:find("Fragment") then return "fragment"
        elseif name:find("Mimic") then return "mimic" elseif name:find("Cube") then return "boss" end
        return "enemy"
    end
    function W.refresh_enemies(turn)
        local seen = {}
        do
            for _, a in ipairs(M.actors(ENEMY_CLASSES[turn])) do
                local key = addr(a)
                seen[key] = true
                local e = W.enemies[key]
                if not e or not valid(e.actor) then
                    local name = a:GetClass():GetFName():ToString()
                    W.count = W.count + 1
                    W.enemies[key] = { actor = a, key = key, class = turn, seq = W.count, cls = addr(a:GetClass()), name = name, kind = kind_of(name), move = {}, voice = {}, gun = {}, idle = {}, extra = {}, born = M.clock() }
                    signal("enemy of class " .. name)
                end
            end
        end
        for key, e in pairs(W.enemies) do if e.class == turn and not seen[key] then W.enemies[key] = nil end end
    end
    function W.enemy_pos(key)
        local e = W.enemies[key]
        if not e or not valid(e.actor) then return nil end
        return e.pos
    end

    local ITEMS = "/Game/ITR2/BPs/Items/MissionItems/"
    local WORLD_CLASSES = {
        { class = "/Script/IntoTheRadius2.AnomalyBase", label = "ANOMALY", kind = "anomaly" },
    }
    for _, n in ipairs({ "BP_MissionCase", "BP_MissionItem3", "BP_MissionItem_Amplifier", "BP_MissionItem_OutdatedSensor", "BP_MissionItem_Compass",
        "BP_MissionItem_PortalProbe_Prototype", "BP_MissionItem_RatCase" }) do
        WORLD_CLASSES[#WORLD_CLASSES + 1] = { class = ITEMS .. n .. "." .. n .. "_C", label = "ITEM", kind = "item" }
    end
    -- One class at a time, once a second. A zone has about a thousand anomalies and listing
    -- them takes 5 to 10 ms, a frame in VR, so that is done twice a minute.
    function W.refresh_world()
        local cfg = M.S()
        local turn = (W.turn or 0) % #WORLD_CLASSES + 1
        W.turn = turn
        local c, seen = WORLD_CLASSES[turn], {}
        if c.kind == "anomaly" then
            if W.listed and M.clock() - W.listed < 30 then return end
            W.listed = M.clock()
        end
        if (c.kind == "anomaly" and cfg.anomalies) or (c.kind == "item" and cfg.mission_items) then
            for _, a in ipairs(M.actors(c.class)) do
                local key = addr(a)
                seen[key] = true
                if not W.worlds[key] then
                    W.count = W.count + 1
                    W.worlds[key] = { actor = a, key = key, seq = W.count, class = turn, cls = addr(a:GetClass()), label = c.label, kind = c.kind, name = a:GetClass():GetFName():ToString() }
                end
            end
        end
        for key, w in pairs(W.worlds) do if w.class == turn and not seen[key] then W.worlds[key] = nil end end
    end

    ---------------------------------------------------------------------------------------
    -- Enemies: called five times a second for each one in range.
    ---------------------------------------------------------------------------------------
    local LOOPS = { AudioCreep = true, Audio_Idle = true, AudioMovement = true } -- read by name below
    local function heard(e, kind, range, detail)
        signal(e.kind .. " " .. kind, detail)
        if e.kind == "boss" then return M.on_boss(e, kind) end
        M.on_enemy(e, kind, range)
    end

    local function voice(e, now)
        local r = e.actor.BPC_AIActionRender
        if not valid(r) then return end
        -- The tag and the number of the sound it last played; a change is a new sound.
        local info = safe(function()
            local i = r.ActionRenderInfo
            return i.ActionTag.TagName:ToString() .. "#" .. tostring(i.RandSoundsArrayIndex)
        end)
        local changed = info and e.voice.info and info ~= e.voice.info
        e.voice.info = info or e.voice.info
        if changed then e.voice.till = now + 1.0 end
        local on, constant = L.oneshot(e.voice, now, playing(r.AttachedSound), 12)
        if constant then M.log("%s: its voice component never stops; only changes of its action count now", e.name) end
        if on or now < (e.voice.till or 0) then heard(e, "voice", nil, info) end
    end

    local function gunfire(e, now, d)
        local cfg, gun = M.S(), e.actor.RadiusAIFirearm
        if not valid(gun) then return end
        local ammo = gun.CurrentAmmoInClip
        if type(ammo) == "number" then
            if e.gun.ammo and ammo < e.gun.ammo then e.gun.shot = now; signal("mimic clip counts down") end
            e.gun.ammo = ammo
        end
        local on, constant = L.oneshot(e.gun, now, playing(gun.AudioComponent), 10)
        if constant then M.log("%s: its gun's sound component never stops; the shots themselves count now", e.name) end
        if on then signal("mimic gun component plays") end
        -- A burst without a stop event still ends: nobody fires for 12 s in one go.
        if e.gun.firing and now - e.gun.firing > 12 then e.gun.firing = nil end
        if (on or e.gun.firing or now - (e.gun.shot or -10) < 0.6) and cfg.gunfire and d <= cfg.gunfire_range_meters then heard(e, "gunfire", cfg.gunfire_range_meters) end
    end

    -- What is far away is looked at again only when it could have come near: at `speed` m/s,
    -- and after `most` seconds at the latest. (Looking at everything every time took 2 ms.)
    local function later(now, d, range, speed, most) return now + math.max(0.15, math.min(most, (d - range) / speed)) end
    function W.poll_enemies(now, head)
        for _, e in pairs(W.enemies) do
            if now >= (e.next or 0) then
                e.next = now + 0.15 -- every other poll
                M.run("enemy", W.poll_enemy, e, now, head)
            end
        end
    end
    function W.poll_worlds(now, head)
        for _, w in pairs(W.worlds) do
            if now >= (w.next or 0) then
                w.next = now + 0.45
                M.run("world", W.poll_world, w, now, head)
            end
        end
    end

    function W.poll_enemy(e, now, head)
        local cfg, a = M.S(), e.actor
        if not same(e) then W.enemies[e.key] = nil; return end
        e.pos = pos_of(a)
        if M.trace and e.kind == "mimic" then -- dev: does its footstep sound play once per step?
            local t = e.tr or { at = now, steps = 0, p = e.pos, polls = 0 }
            e.tr = t
            local fc = safe(function() return a.FootstepsSoundComponent end)
            local on = valid(fc) and playing(fc)
            if on and not t.on then t.steps = t.steps + 1 end
            t.on, t.polls = on, t.polls + 1
            if now - t.at >= 2 then
                local mv = math.sqrt((e.pos.x - t.p.x) ^ 2 + (e.pos.y - t.p.y) ^ 2) / (now - t.at)
                local v = safe(function() return a:GetVelocity() end)
                M.log("trace2 %s #%d: %.1f m away, moved %.2f m/s, velocity %.2f m/s, footstep sound started %d times in %d polls, volume %.2f, footsteps to %.0f m",
                    e.name, e.seq, dist(e.pos, head), mv, v and math.sqrt(v.X * v.X + v.Y * v.Y) / CM or -1, t.steps, t.polls,
                    safe(function() return fc.VolumeMultiplier end) or -1,
                    L.footstep_range(v and math.sqrt(v.X * v.X + v.Y * v.Y) / CM or 0, cfg, safe(function() return fc.VolumeMultiplier end)))
                e.tr = { at = now, steps = 0, p = e.pos, polls = 0, on = on }
            end
            e.next = now + 0.05
        end
        local d = dist(e.pos, head)
        local far = math.max(cfg.noise_range_meters, cfg.gunfire and e.kind == "mimic" and cfg.gunfire_range_meters or 0, e.kind == "boss" and cfg.boss_range_meters or 0)
        if d > far then e.move.at, e.gun.ammo, e.next = nil, nil, later(now, d, far, 20, 2); return end
        if a.bHidden == true then return end
        if e.kind == "mimic" then gunfire(e, now, d) end
        if e.kind == "boss" then
            voice(e, now)
            if L.oneshot(e.idle, now, playing(a.AudioMovement), 20) then heard(e, "movement") end
            return
        end
        if d > cfg.noise_range_meters then e.move.at = nil; return end
        -- The game's own velocity, at once; sampling places took two polls and 0.35 s
        -- after an enemy came into range before its steps could count.
        local v = safe(function() return a:GetVelocity() end)
        local speed = v and math.sqrt(v.X * v.X + v.Y * v.Y) / CM or L.mover(e.move, now, e.pos)
        local fc = e.kind == "mimic" and safe(function() return a.FootstepsSoundComponent end) or nil
        local loud = valid(fc) and safe(function() return fc.VolumeMultiplier end) or nil
        if M.trace and now >= (e.trace_at or 0) then -- dev: why an enemy gives a cue or not
            e.trace_at = now + 1
            local b, flat = L.bearing(head, e.pos)
            M.log("trace %s #%d: %.1f m, speed %.2f m/s, volume %s (footsteps to %.0f m), %s, voice %s, playing [%s]", e.name, e.seq, d, speed,
                tostring(loud), L.footstep_range(speed, cfg, loud), L.in_view(b, flat, cfg.view_angle) and "in view" or "out of view", tostring(e.voice.info),
                table.concat((function()
                    local t = {}
                    for _, c in ipairs(M.components(a, "/Script/Engine.AudioComponent")) do
                        if playing(c) then t[#t + 1] = c:GetFName():ToString() .. "=" .. tostring(safe(function() return c.Sound:GetFName():ToString() end)) end
                    end
                    return t
                end)(), ", "))
        end
        if cfg.noise_footsteps and d <= L.footstep_range(speed, cfg, loud) then
            heard(e, speed >= L.RUN and "running" or (loud and loud < 0.75 or speed < L.WALK) and "quiet steps" or "footsteps")
        end
        if cfg.noise_voices then voice(e, now) end
        if cfg.noise_idle and e.kind == "fragment" and playing(a.Audio_Idle) then
            e.idle.range = e.idle.range or carries(a.Audio_Idle) or cfg.noise_walk_meters
            if d <= e.idle.range then heard(e, "idle sound", e.idle.range) end
        end
        -- Short sounds attached to it (native anim notifies and the like), every poll; the
        -- list of its sound components is asked for every 3 s. (Once a second missed short
        -- sounds or showed them up to a second late, 2026-12-17.)
        if cfg.noise_voices then
            if not e.comps or now >= (e.comps_at or 0) then
                e.comps, e.comps_at = {}, now + 3
                for _, c in ipairs(M.components(a, "/Script/Engine.AudioComponent")) do
                    if valid(c) then e.comps[#e.comps + 1] = { actor = c, cls = addr(c:GetClass()) } end
                end
            end
            for _, k in ipairs(e.comps) do
                -- A one-shot's component can be freed within the 3 s: same() as for actors.
                local c = k.actor
                local name = same(k) and c:GetFName():ToString() or nil
                if name and not LOOPS[name] then
                    local o = e.extra[name] or {}
                    e.extra[name] = o
                    -- The footstep player may run all the time; movement decides about steps.
                    if not name:find("[Ff]ootstep") and L.oneshot(o, now, playing(c), 5) and now - e.born > 3 then
                        heard(e, "attached sound", nil, name)
                        break
                    end
                end
            end
        end
    end

    -- Events from the hooks, a tenth of a second later at most. The hooks themselves only
    -- note who and what, because they run inside the game's own calls.
    function W.drain(now, head)
        local q = W.queue
        if #q == 0 then return end
        W.queue = {}
        local cfg = M.S()
        for _, ev in ipairs(q) do
            if ev.kind == "shot" then M.on_player_shot(ev.pos)
            elseif ev.kind == "sound" then M.on_sound(ev)
            elseif ev.kind == "discharge" then M.on_discharge(ev)
            else
                local e = W.enemies[ev.who]
                if e and valid(e.actor) then
                    if ev.kind == "fire" then e.gun.firing = now; signal("mimic fire event")
                    elseif ev.kind == "ceasefire" then e.gun.firing = nil
                    elseif cfg.noise_voices or ev.kind == "steps" then
                        e.pos = pos_of(e.actor)
                        if dist(e.pos, head) <= cfg.noise_range_meters then heard(e, ev.kind) end
                    end
                end
            end
        end
    end

    ---------------------------------------------------------------------------------------
    -- Anomalies and mission items in range, twice a second.
    ---------------------------------------------------------------------------------------
    function W.poll_world(w, now, head)
        local a, cfg = w.actor, M.S()
        -- Far off, an anomaly is not asked again: it stays about where it is, and a zone has a
        -- thousand of them. (The list itself is made anew twice a minute.)
        if w.kind == "anomaly" and w.pos then
            local d = dist(w.pos, head)
            if d > cfg.anomaly_range_meters + 60 then w.next = later(now, d, cfg.anomaly_range_meters + 60, 10, 4) + (w.seq % 10) * 0.05; return end
        end
        if not same(w) then W.worlds[w.key] = nil; return end
        w.pos = pos_of(a)
        local limit = w.kind == "anomaly" and cfg.anomaly_range_meters or cfg.mission_item_range_meters
        local d = dist(w.pos, head)
        if d > limit then w.next = later(now, d, limit, 10, 4) + (w.seq % 10) * 0.05; return end
        if w.kind == "item" then
            -- One somebody carries is not a thing to find.
            if valid(safe(function() return a:GetAttachParentActor() end)) then return end
            for _, p in ipairs(W.players) do if dist(p, w.pos) < 1.5 then return end end
        end
        if not w.comps then
            w.comps = M.components(a, "/Script/Engine.AudioComponent")
            w.range = {}
            for i, c in ipairs(w.comps) do w.range[i] = carries(c) or limit end
        end
        for i, c in ipairs(w.comps) do
            if playing(c) and d <= w.range[i] then
                signal(w.kind .. " sound", w.name)
                M.on_world(w)
                return
            end
        end
    end

    ---------------------------------------------------------------------------------------
    -- The tide: the alarm of the tablet you carry, and the game's tide sound.
    ---------------------------------------------------------------------------------------
    function W.tide(pawn, head)
        local alarm = false
        for _, t in ipairs(M.actors("/Game/ITR2/BPs/Items/Equipment/Tablet/BP_Tablet.BP_Tablet_C")) do
            if t.TideAlarm == true and t.TideBeeperOn ~= false and dist(pos_of(t), head) < 4 then alarm = true end
        end
        local pp = pawn.BPC_PlayerPostProcess
        local wave = valid(pp) and (pp.TideAudioStarted == true or playing(pp.TideAudio)) or false
        -- While a level loads the tablet says "alarm" for a moment (first test run): it has to last.
        W.alarm_since = alarm and (W.alarm_since or M.clock()) or nil
        alarm = alarm and M.clock() - W.alarm_since >= 2.5
        if alarm then signal("tablet tide alarm") end
        if wave then signal("tide sound") end
        return alarm, wave
    end

    ---------------------------------------------------------------------------------------
    -- The anti-distortion mask and its timer, whose beeping comes from the bracelet. Read from
    -- the class dump (2026-12-19), not yet seen running. The dump does not say whether
    -- CurrentDischargeTime is the time used or the time left: which way it moves tells.
    ---------------------------------------------------------------------------------------
    local ADH = "/Game/ITR2/BPs/Items/Equipment/Anti_Distortion_Helmets/BPA_ADH.BPA_ADH_C"
    local seen = nil
    function W.mask(pawn, head)
        local br = pawn.BPC_PlayerBracelet
        if not valid(br) or br.InsideDistortion ~= true then seen = nil; return { inside = false } end
        local best, best_d = nil, 1
        for _, a in ipairs(M.actors(ADH)) do
            if a.bOnTheHead == true then
                local d = dist(pos_of(a), head)
                if d < best_d then best, best_d = a, d end
            end
        end
        if not best then seen = nil; return { inside = true, worn = false } end
        local cur, whole, danger = best.CurrentDischargeTime, best.WorkingTime, br.DangerTimeThreshold
        if not seen or seen.key ~= addr(best) then
            seen = { key = addr(best), from = cur }
            signal("mask in a distortion zone", string.format("discharge %.1f, working %.1f, percent %.3f, danger at %.1f", cur, whole, best.ChargePercent, danger))
        end
        if math.abs(cur - seen.from) > 0.2 then
            local up = cur > seen.from
            if W.mask_up ~= up then W.mask_up = up; M.log("mask: the time %s", up and "used is counted" or "left is counted") end
            seen.from = cur
        end
        local left = nil
        if W.mask_up ~= nil then left = W.mask_up and whole - cur or cur end
        return { inside = true, worn = true, left = left, danger = danger > 0 and danger or 30 }
    end

    ---------------------------------------------------------------------------------------
    -- Hooks. A blueprint's functions exist only while it is loaded, so each is looked for
    -- again every few seconds, and hooked again if the blueprint was loaded anew.
    ---------------------------------------------------------------------------------------
    local function note(kind, who, more)
        if #W.queue >= 200 then return end
        local ev = more or {}
        ev.kind, ev.who = kind, who
        W.queue[#W.queue + 1] = ev
    end
    local function self_actor(kind) return function(ctx) note(kind, addr(ctx:get())) end end
    local function owner(kind) return function(ctx) note(kind, addr(ctx:get():GetOwner())) end end
    local function notify_owner(kind) return function(_, mesh) note(kind, addr(mesh:get():GetOwner())) end end
    local AI = "/Game/ITR2/BPs/AI/"
    local MIMIC = AI .. "Enemies/Mimic/BP_RadiusNPCCharacterMimicBase.BP_RadiusNPCCharacterMimicBase_C:"
    local FRAG = AI .. "Enemies/Fragment/BP_RadiusNPCCharacterFragmentBase.BP_RadiusNPCCharacterFragmentBase_C:"
    local MELEE = AI .. "Misc/BPC_NPCMeleeAttack.BPC_NPCMeleeAttack_C:"
    local ANOM = "/Game/ITR2/BPs/Anomalies/"
    local function discharge(ctx) note("discharge", addr(ctx:get())) end
    -- A player's gun (mimics have their own kind): the shot as it is sent to everybody, and the
    -- sound it plays here. Which of the two another player's gun runs on this PC is not known
    -- yet; one is enough. Only the place is noted.
    local function gun(actor) return function(ctx) note("shot", nil, { pos = pos_of(ctx:get(), not actor) }) end end
    local GUN = "/Game/ITR2/BPs/Items/Firearms/BPA_RadiusFirearmBase.BPA_RadiusFirearmBase_C:"
    W.HOOKS = {
        { GUN .. "PlayShootSound", gun(true) },
        { MIMIC .. "OnStartFire", self_actor("fire") },
        { MIMIC .. "OnStartBurstFire", self_actor("fire") },
        { MIMIC .. "OnStopFire", self_actor("ceasefire") },
        { MIMIC .. "Multicast_Reload", self_actor("reload") },
        { FRAG .. "Multicast_OnExploded", self_actor("explosion") },
        { MELEE .. "Multicast_ClientStartAttack", owner("attack") },
        { MELEE .. "Multicast_ChargeAttack", owner("attack") },
        { AI .. "Enemies/Spawn/AN_Creep_Notify.AN_Creep_Notify_C:Received_Notify", notify_owner("creep sound") },
        { AI .. "Enemies/Fragment/AN_FragmentFootmark.AN_FragmentFootmark_C:Received_Notify", notify_owner("steps") },
        { ANOM .. "BP_Anomaly_Statica.BP_Anomaly_Statica_C:Multicast_Discharge", discharge },
        { ANOM .. "BP_Anomaly_Portal.BP_Anomaly_Portal_C:Multicast_UnfoldEvent", discharge },
    }
    -- Sounds blueprints play at a place (native functions: one hook each, for good).
    local function at_place(_, _, sound, loc)
        local s, p = sound:get(), loc:get()
        if valid(s) then note("sound", nil, { name = s:GetFName():ToString(), pos = { x = p.X / CM, y = p.Y / CM, z = p.Z / CM } }) end
    end
    local function attached(_, sound, to)
        local s, c = sound:get(), to:get()
        if valid(s) and valid(c) then note("sound", nil, { name = s:GetFName():ToString(), pos = pos_of(c, true) }) end
    end
    local GS = "/Script/Engine.GameplayStatics:"
    W.NATIVE = { { "/Script/IntoTheRadius2.RadiusFirearmComponent:MulticastShootProjectile", gun(false) }, { GS .. "PlaySoundAtLocation", at_place }, { GS .. "SpawnSoundAtLocation", at_place }, { GS .. "SpawnSoundAttached", attached } }

    local function guarded(h)
        return function(...)
            if not M.wants_sounds() then return end
            local ok, err = pcall(h[2], ...)
            if not ok then
                h.errors = (h.errors or 0) + 1
                if h.errors <= 2 then M.log("hook %s: %s", h[1]:match("[^.]+$"), tostring(err)) end
            end
        end
    end
    function W.hook_up()
        for _, list in ipairs({ W.HOOKS, W.NATIVE }) do
            for _, h in ipairs(list) do
                if (h.fails or 0) < 3 then
                    local f = StaticFindObject(h[1])
                    local at = valid(f) and addr(f) or nil
                    if at and at ~= h.at then
                        local ok, err = pcall(RegisterHook, h[1], guarded(h))
                        if ok then h.at = at; M.vlog("hooked %s", h[1]:match("[^.]+$"))
                        else h.fails = (h.fails or 0) + 1; M.log("hook %s failed: %s", h[1]:match("[^.]+$"), tostring(err)) end
                    end
                end
            end
        end
    end
    function W.hook_line()
        local n, of = 0, 0
        for _, list in ipairs({ W.HOOKS, W.NATIVE }) do for _, h in ipairs(list) do of = of + 1; if h.at then n = n + 1 end end end
        return string.format("%d of %d hooks in place (the rest wait until the game loads that enemy or anomaly)", n, of)
    end
    return W
end
