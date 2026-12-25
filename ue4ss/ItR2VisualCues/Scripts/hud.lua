-- ItR2 VisualCues, the HUD: one flat panel fixed in front of the eyes, drawn by a widget
-- component on the VR camera.
--
-- Why this way. The avatar mod measured that materials cooked with the stock editor do not
-- load in this game (its engine is a fork), so a cooked arc mesh would need a game material
-- anyway, while a widget component showing a game widget was drawn correctly. It costs one
-- textured quad in the scene, so both eyes see it at its true distance, and only redraws its
-- texture when a cue changes. The game ships a widget material without a depth test
-- (M_Widget3DPassThrough_NoDepth, used by its own menus): with it neither a wall nor the gun
-- in your hand covers the cues. The arcs are plain rectangles laid along a ring; nothing has
-- to be cooked.
--
-- Fallbacks: without that material the panel still draws, but near things can cover it; if
-- the arcs cannot be built, the same panel shows a line of text ("< behind-left"); if no
-- panel can be made, the desktop panel and status.md say so.
return function(M)
    local L, safe, valid, log = M.L, M.safe, M.valid, M.log
    local H = { mode = "arcs", state = "not built yet", fails = 0, draws = 0, redraws = 0 }
    local PX = 1024             -- the panel's texture, square
    local HIT_INVISIBLE, COLLAPSED = 3, 1
    local NODEPTH = "/Game/ITR2/MaterialLibrary/UI/M_Widget3DPassThrough_NoDepth.M_Widget3DPassThrough_NoDepth"
    local NODEPTH_ONE = "/Game/ITR2/MaterialLibrary/UI/MI_Widget3DPassThrough_Translucent_OneSided_NoDepth.MI_Widget3DPassThrough_Translucent_OneSided_NoDepth"

    -- Half the panel's width, as a tangent: the ring, its tips, and the text below it.
    local function half_extent(cfg)
        return math.max(math.tan(math.rad(cfg.hud_ring_degrees)) * (1.06 + 0.06 * cfg.hud_size),
            math.tan(math.rad(cfg.hud_text_degrees)) + 0.06 * cfg.hud_size)
    end
    function H.geometry(cfg) -- in pixels of the panel's texture (the test looks at this too)
        local per = PX / 2 / half_extent(cfg)
        local ring = math.tan(math.rad(cfg.hud_ring_degrees)) * per
        return { per = per, ring = ring, centre = PX / 2,
            band = math.max(3, ring * 0.018 * cfg.hud_size), tip = ring * 0.04 * cfg.hud_size, tip_half = ring * 0.022 * cfg.hud_size,
            label = 0.024 * per * cfg.hud_size, notice = 0.030 * per * cfg.hud_size, circle = 0.03 * per * cfg.hud_size,
            text_y = PX / 2 + math.tan(math.rad(cfg.hud_text_degrees)) * per,
            scale = 2 * half_extent(cfg) * cfg.hud_distance * 100 / PX }
    end

    local function new(class, outer) return StaticConstructObject(StaticFindObject("/Script/UMG." .. class), outer) end
    local function need(o, what) if not valid(o) then error(what .. " could not be made", 0) end return o end

    local function place(canvas, child, x, y, w, h)
        local slot = need(canvas:AddChildToCanvas(child), "a canvas slot")
        slot:SetAlignment({ X = 0.5, Y = 0.5 })
        slot:SetPosition({ X = x, Y = y })
        if w then slot:SetSize({ X = w, Y = h }) else slot:SetAutoSize(true) end
        return slot
    end
    local function bar(canvas, x, y, w, h, angle)
        local img = need(new("Image", canvas), "an image") -- without a picture it is a plain white box
        place(canvas, img, x, y, w, h)
        if angle ~= 0 then img:SetRenderTransformAngle(angle) end
    end
    -- A see-through box whose colour tints everything in it, so one call recolours an arc.
    local function group(canvas, x, y, size)
        local box = need(new("Border", canvas), "a border")
        local inner = need(new("CanvasPanel", box), "a canvas")
        box:SetBrushColor({ R = 0, G = 0, B = 0, A = 0 })
        box:SetPadding({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
        box:SetContent(inner)
        return { box = box, inner = inner, slot = place(canvas, box, x, y, size, size) }
    end
    local function text_block(canvas, font_from, px)
        local t = need(new("TextBlock", canvas), "a text block")
        safe(function() t:SetFont(font_from.Font) end)
        safe(function() t.Font.Size = px * 0.75 end)
        safe(function() t:SetJustification(1) end)
        safe(function() t:SetShadowOffset({ X = 1.5, Y = 1.5 }) end)
        safe(function() t:SetShadowColorAndOpacity({ R = 0, G = 0, B = 0, A = 0.7 }) end)
        t:SetText(FText(""))
        local slot = place(canvas, t, PX / 2, PX / 2)
        t:SetVisibility(COLLAPSED)
        return { box = t, slot = slot, shown = false }
    end

    local function build_arcs(w, g)
        local child, canvas = M.canvas_child(w)
        need(canvas, "the game widget's canvas")
        child:SetVisibility(COLLAPSED) -- the game's own box and texts
        local c, set = g.centre, { arcs = {}, notices = {} }
        for i = 1, L.MAX_ARCS do
            local a = group(canvas, c, c, PX)
            -- Ten degrees each way from the top of the ring, and a small tip pointing out.
            local n, half = 7, 10
            local step = 2 * half / n
            local len = 2 * g.ring * math.tan(math.rad(step / 2))
            for k = 1, n do
                local deg = -half + (k - 0.5) * step
                local r = math.rad(deg)
                bar(a.inner, c + g.ring * math.sin(r), c - g.ring * math.cos(r), len, g.band, deg)
            end
            local rows = 5
            for k = 1, rows do
                local h = g.tip / rows
                bar(a.inner, c, c - g.ring - g.band / 2 - (k - 0.5) * h, 2 * g.tip_half * (1 - (k - 0.5) / rows), h, 0)
            end
            a.box:SetVisibility(COLLAPSED)
            a.label = text_block(canvas, w.PlayerName_txt, g.label)
            set.arcs[i] = a
        end
        local size = g.circle * 2.4
        set.circle = group(canvas, c, c, size)
        for k = 1, 20 do
            local deg = k * 18
            local r = math.rad(deg)
            bar(set.circle.inner, size / 2 + g.circle * math.sin(r), size / 2 - g.circle * math.cos(r),
                2 * g.circle * math.tan(math.rad(9)), math.max(2, g.circle * 0.06), deg)
        end
        set.circle.box:SetVisibility(COLLAPSED)
        for i = 1, 2 do set.notices[i] = text_block(canvas, w.PlayerName_txt, g.notice) end
        return set
    end
    -- The plain fallback: the game widget's own text block, low and centred.
    local function build_text(w, g)
        w.PlayerName_txt:SetText(FText(""))
        M.pin_text(w, { X = 0.5, Y = 0.5 }, { X = 0.5, Y = 0.5 }, { X = 0, Y = g.text_y - g.centre }, 0.3)
        return { text = w.PlayerName_txt }
    end

    -- What every one of our components gets: the material without a depth test before it is
    -- finished, and after it, that nothing can touch it.
    local function look(comp)
        local mat, mat1 = M.get_asset(NODEPTH), M.get_asset(NODEPTH_ONE)
        comp.Space, comp.BlendMode, comp.bIsTwoSided = 0, 2, true
        if valid(mat) then comp.TranslucentMaterial = mat end
        if valid(mat1) or valid(mat) then comp.TranslucentMaterial_OneSided = valid(mat1) and mat1 or mat end
        comp.TickWhenOffscreen, comp.bManuallyRedraw = true, true
        return valid(mat)
    end
    local function harmless(comp)
        comp:SetCollisionEnabled(0)
        safe(function() comp:SetGenerateOverlapEvents(false) end)
        safe(function() comp:SetCastShadow(false) end)
        safe(function() comp:SetOnlyOwnerSee(true) end)
        safe(function() comp:SetHiddenInSceneCapture(true) end) -- not in scopes or mirrors
        safe(function() comp:SetTranslucentSortPriority(1000) end)
        safe(function() comp.TickMode = 1 end)
    end

    -- The level is gone and the HUD with it: let go without touching it.
    function H.forget()
        H.comp, H.widget, H.set, H.visible, H.key, H.confirmed, H.draws_since_show, H.last_text = nil, nil, nil, false, nil, nil, nil, nil
    end
    local function destroy()
        if valid(H.comp) then safe(function() H.comp:K2_DestroyComponent(H.comp) end) end
        H.forget()
    end
    H.destroy = destroy

    local function build(pawn, cam, cfg)
        destroy()
        local cls = need(M.panel_class(), "the game's text widget")
        local wbl = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
        local pc = M.local_pc()
        local w = need(wbl:Create(pc, cls, pc), "the HUD widget")
        local g = H.geometry(cfg)
        local xf = { Rotation = { X = 0, Y = 0, Z = 1, W = 0 }, -- turned to face the camera
            Translation = { X = cfg.hud_distance * 100, Y = 0, Z = 0 }, Scale3D = { X = g.scale, Y = g.scale, Z = g.scale } }
        local comp = need(pawn:AddComponentByClass(StaticFindObject("/Script/UMG.WidgetComponent"), true, xf, true), "the HUD component")
        H.comp = comp
        H.on_top = look(comp)
        pawn:FinishAddComponent(comp, true, xf)
        comp:K2_AttachToComponent(cam, FName("None"), 0, 0, 0, false) -- keep the relative place
        -- Nothing may touch it: not bullets, not hands, not the game's menu pointer.
        harmless(comp)
        comp:SetDrawSize({ X = PX, Y = PX })
        H.set = H.mode == "arcs" and build_arcs(w, g) or build_text(w, g)
        H.geo, H.widget = g, w
        comp:SetWidget(w)
        comp:SetVisibility(false, true)
        H.visible = false
        H.state = string.format("%s, %s", H.mode == "arcs" and "arcs" or "text only (the arcs failed)", H.on_top and "drawn over everything" or "near things can cover it")
        log("HUD built: %s, panel %d px, %.2f m wide at %.2f m, on %s", H.state, PX, PX * g.scale / 100, cfg.hud_distance, cam:GetFName():ToString())
    end

    -- Make sure there is a HUD on this pawn's camera. Cheap when there is.
    function H.ensure(pawn, cam, cfg)
        if H.mode == "off" then return false end
        local key = table.concat({ M.addr(cam), cfg.hud_distance, cfg.hud_size, cfg.hud_ring_degrees, cfg.hud_text_degrees, H.mode }, "/")
        if valid(H.comp) and H.key == key then return true end
        if H.retry_at and M.clock() < H.retry_at then return false end
        local ok, err = pcall(build, pawn, cam, cfg)
        if ok then H.key, H.retry_at = key, nil; return true end
        destroy()
        H.fails = H.fails + 1
        H.retry_at = M.clock() + 2
        log("HUD: building the %s failed (%d): %s", H.mode, H.fails, tostring(err))
        if H.fails >= 3 then
            H.fails = 0
            H.mode = H.mode == "arcs" and "text" or "off"
            H.state = H.mode == "off" and "FAILED: nothing can be drawn in the headset (see the session log)" or "arcs failed, trying text"
            M.event("HUD: %s", H.state)
        end
        return false
    end

    local function set_text(t, text, x, y, rgb, alpha)
        local changed = false
        if t.text ~= text then t.text = text; t.box:SetText(FText(text)); changed = true end
        if not t.shown then t.shown = true; t.box:SetVisibility(HIT_INVISIBLE); changed = true end
        if t.x ~= x or t.y ~= y then t.x, t.y = x, y; t.slot:SetPosition({ X = x, Y = y }); changed = true end
        if t.rgb ~= rgb then t.rgb = rgb; t.box:SetColorAndOpacity({ SpecifiedColor = { R = rgb[1], G = rgb[2], B = rgb[3], A = 1 }, ColorUseRule = 0 }); changed = true end
        if t.alpha ~= alpha then t.alpha = alpha; t.box:SetRenderOpacity(alpha); changed = true end
        return changed
    end
    local function hide(t)
        if t.shown then t.shown = false; t.box:SetVisibility(COLLAPSED); return true end
        return false
    end
    local function tint(a, rgb, alpha)
        if a.rgb == rgb and a.alpha == alpha then return false end
        a.rgb, a.alpha = rgb, alpha
        a.box:SetContentColorAndOpacity({ R = rgb[1], G = rgb[2], B = rgb[3], A = alpha })
        return true
    end
    local function show(a)
        if a.shown then return false end
        a.shown = true
        a.box:SetVisibility(HIT_INVISIBLE)
        return true
    end
    local function round(v, to) return math.floor(v / to + 0.5) * to end

    -- For the route marks, which are drawn the same way.
    H.NODEPTH = NODEPTH
    H.kit = { need = need, bar = bar, group = group, text_block = text_block, look = look, harmless = harmless, set_text = set_text, tint = tint, show = show }

    -- shapes from L.layout, lines from L.flash_tick.
    function H.draw(shapes, lines, now, cfg)
        if not valid(H.comp) then return end
        local any = #shapes > 0 or #lines > 0
        if not any then
            if H.visible then H.comp:SetVisibility(false, true); H.visible = false end
            return
        end
        local g, dirty = H.geo, false
        if H.set.text then
            local out = {}
            for _, s in ipairs(shapes) do
                if s.shape == "arc" then out[#out + 1] = (s.angle < 0 and "< " or "") .. L.sector_word(L.sector(s.angle)) .. (s.label ~= "" and (" " .. s.label) or "") .. (s.angle >= 0 and " >" or "") end
            end
            for _, l in ipairs(lines) do out[#out + 1] = l.text end
            local text = table.concat(out, "\n")
            if text ~= H.last_text then H.last_text = text; H.set.text:SetText(FText(text)); dirty = true end
        else
            local n, circle = 0, nil
            for _, s in ipairs(shapes) do
                local rgb, alpha = L.COLORS[s.color] or L.COLORS.world, round(s.alpha, 0.02)
                if s.shape == "arc" then
                    n = n + 1
                    local a, angle = H.set.arcs[n], round(s.angle, 0.5)
                    if a.angle ~= angle then a.angle = angle; a.box:SetRenderTransformAngle(angle); dirty = true end
                    dirty = tint(a, rgb, alpha) or dirty
                    dirty = show(a) or dirty
                    if s.label ~= "" then
                        local r, inset = math.rad(angle), g.ring - g.label * 1.1
                        -- A word is wider than it is high: pull it in more at the sides.
                        local side = math.abs(math.sin(r)) * g.label * 0.28 * #s.label
                        dirty = set_text(a.label, s.label, g.centre + (inset - side) * math.sin(r), g.centre - (inset - side) * math.cos(r), rgb, alpha) or dirty
                    else dirty = hide(a.label) or dirty end
                else
                    circle = H.set.circle
                    local x, y = round(g.centre + s.x * g.per, 1), round(g.centre - s.y * g.per, 1)
                    if circle.x ~= x or circle.y ~= y then circle.x, circle.y = x, y; circle.slot:SetPosition({ X = x, Y = y }); dirty = true end
                    dirty = tint(circle, rgb, alpha) or dirty
                    dirty = show(circle) or dirty
                end
            end
            for i = n + 1, #H.set.arcs do dirty = hide(H.set.arcs[i]) or dirty; dirty = hide(H.set.arcs[i].label) or dirty end
            if not circle then dirty = hide(H.set.circle) or dirty end
            for i, t in ipairs(H.set.notices) do
                local l = lines[i]
                if l then
                    local alpha = round(math.min(1, cfg.hud_opacity + 0.15) * math.min(1, (l.till - now) / 0.3), 0.02)
                    dirty = set_text(t, l.text, g.centre, g.text_y - (#lines - i) * g.notice * 1.3, L.COLORS[l.color] or L.COLORS.text, alpha) or dirty
                else dirty = hide(t) or dirty end
            end
        end
        if not H.visible then H.comp:SetVisibility(true, true); H.visible = true; dirty = true end
        if dirty then H.comp:RequestRedraw(); H.redraws = H.redraws + 1 end
        H.draws = H.draws + 1
        -- Say once that it really drew: the component has its texture by now.
        if not H.confirmed and H.draws_since_show and H.draws_since_show > 15 then
            H.confirmed = true
            local rt = safe(function() return H.comp:GetRenderTarget() end)
            local mi = safe(function() return H.comp:GetMaterialInstance() end)
            log("HUD drawn: %d shape(s), %d line(s), texture %s, material %s, visible %s", #shapes, #lines, valid(rt) and "made" or "MISSING",
                valid(mi) and mi:GetFName():ToString() or "MISSING", tostring(safe(function() return H.comp:IsVisible() end)))
            if not valid(rt) then M.event("HUD: the panel has no texture; nothing is visible in the headset") end
        end
        H.draws_since_show = (H.draws_since_show or 0) + 1
    end
    return H
end
