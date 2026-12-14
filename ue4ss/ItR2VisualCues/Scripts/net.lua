-- ItR2 VisualCues, the call over the network. The same road as the avatar mod's sync, with
-- its own prefix ("ItR2Vc1|"), so both mods work side by side and ignore each other:
--   client -> host   PlayerController:ServerCamera(FName). On a host without the mod the
--                    engine only notes an unknown camera style name; the view does not move.
--   host -> client   PlayerController:ClientMessage(FString), only to clients that said hello.
-- Both are the engine's own reliable calls. The host passes calls on, so without the mod on
-- the host nobody's call arrives. The host takes the caller's name and place from its own
-- game state, not from the message. Five errors stop it for the session.
--
-- M gives: L (logic), S() (settings), VERSION, log, vlog, event, safe, valid, local_pc(),
-- pc_pid(pc), pc_name(pc), pc_pos(pc), on_call(id, name, pos), on_sent(count), clock().
return function(M)
    local L, safe, valid = M.L, M.safe, M.valid
    local NET = { errors = 0, rx = 0, tx = 0, hooks = {} }

    local function reset()
        NET.role, NET.welcome, NET.others = nil, nil, 0
        NET.hellos, NET.hello_at = 0, -100
        NET.pending = nil       -- a call waiting for the host's answer
        NET.peers = {}          -- host: PlayerController full name -> { pc, version, calls, rx }
        NET.incoming = {}       -- client: token bucket for calls passed on to us
    end
    reset()
    NET.seq = 0

    local function fail(where, err)
        NET.errors = NET.errors + 1
        M.log("net: %s failed: %s", where, tostring(err))
        if NET.errors >= 5 and not NET.stopped then
            NET.stopped = "stopped after 5 errors"
            M.event("Calls STOPPED for this session (5 errors; last in %s)", where)
        end
    end
    local function active() return M.S().enabled and M.S().call and not NET.stopped end

    local function to_host(pc, text)
        local ok, err = pcall(function() pc:ServerCamera(FName(text)) end)
        if ok then NET.tx = NET.tx + 1 else fail("sending to the host", err) end
        return ok
    end
    local function to_client(pc, text)
        local ok, err = pcall(function() pc:ClientMessage(text, FName("ItR2Vc"), 0.0) end)
        if ok then NET.tx = NET.tx + 1 else fail("sending to a player", err) end
        return ok
    end
    local function peer_count()
        local n = 0
        for _ in pairs(NET.peers) do n = n + 1 end
        return n
    end

    -- Host: pass a call on to every player with the mod except the caller.
    local function pass_on(from_key, id, n, pos, name)
        local count, text = 0, L.msg_relay(id, n, pos, name)
        for key, p in pairs(NET.peers) do
            if key ~= from_key and valid(p.pc) and to_client(p.pc, text) then count = count + 1 end
        end
        return count
    end

    -- Host: a client with the mod sent something.
    local function on_server_camera(pc, mode)
        if NET.role ~= "host" or not active() or not L.is_ours(mode) then return end
        local key = pc:GetFullName()
        local p = NET.peers[key]
        if p and p.rx > 3000 then return end -- far more than a session needs
        local m = L.parse_to_host(mode)
        if not m then M.vlog("net: dropped a bad message"); return end
        NET.rx = NET.rx + 1
        if not p then
            if peer_count() >= 16 then return end
            p = { pc = pc, rx = 0, calls = {}, hellos = {} }
            NET.peers[key] = p
        end
        p.rx = p.rx + 1
        local now = M.clock()
        if m.kind == "hello" then
            if not p.version then M.event("%s has VisualCues %s", M.pc_name(pc) or "A player", m.version) end
            p.version = m.version
            if L.allow(p.hellos, now, 0.5, 3) then
                to_client(pc, L.msg_welcome(M.VERSION, peer_count())) -- the host and the others
            end
        elseif m.kind == "call" then
            if not L.allow(p.calls, now, 1, 3) then M.vlog("net: too many calls from %s", key); return end
            local id, pos, name = M.pc_pid(pc), M.pc_pos(pc), M.pc_name(pc)
            local count = 0
            if id and pos then
                count = pass_on(key, id, m.n, pos, name) + 1
                M.on_call(id, L.clean_name(name), pos)
            end
            to_client(pc, L.msg_ack(m.n, count))
        end
    end

    -- Client: the host sent something.
    local function on_client_message(text)
        if NET.role ~= "client" or not active() then return end
        local m = L.parse_to_client(text)
        if not m then return end
        NET.rx = NET.rx + 1
        if m.kind == "welcome" then
            if not NET.welcome then M.event("The host has VisualCues %s: calls work", m.version) end
            NET.welcome, NET.others = m.version, m.others
        elseif m.kind == "ack" then
            if NET.pending and NET.pending.n == m.n then NET.pending = nil; M.on_sent(m.count) end
        elseif m.kind == "call" then
            if L.allow(NET.incoming, M.clock(), 2, 6) then M.on_call(m.id, m.name, m.pos) end
        end
    end

    M.on_new_level(reset)
    function NET.install()
        local function hook(path, tag, fn)
            local ok, err = pcall(RegisterHook, path, function(ctx, arg)
                local ok2, e2 = pcall(function()
                    local text = arg:get():ToString()
                    if L.is_ours(text) then NET.hooks[tag] = (NET.hooks[tag] or 0) + 1; fn(ctx:get(), text) end
                end)
                if not ok2 then fail("receiving (" .. tag .. ")", e2) end
            end)
            if not ok then
                NET.stopped = "the game's network calls could not be hooked"
                M.log("net: hook %s failed: %s", path, tostring(err))
            end
        end
        hook("/Script/Engine.PlayerController:ServerCamera", "from clients", on_server_camera)
        hook("/Script/Engine.PlayerController:ClientMessage", "from the host", function(_, text) on_client_message(text) end)
    end

    -- Once a second.
    function NET.tick()
        local pc = M.local_pc()
        if not pc then if NET.role then reset() end; return end
        local name = pc:GetFullName()
        local role = safe(function() return pc:HasAuthority() end) and "host" or "client"
        if role ~= NET.role or name ~= NET.pc_name then
            reset()
            NET.role, NET.pc_name = role, name
            M.vlog("net: this PC is the %s", role)
        end
        if not active() then return end
        local now = M.clock()
        if role == "host" then
            for key, p in pairs(NET.peers) do if not valid(p.pc) then NET.peers[key] = nil; M.vlog("net: a player with the mod left") end end
            return
        end
        if NET.pending and now - NET.pending.at > 3 then NET.pending = nil; M.on_sent(nil) end
        -- Say hello: six times in the first 18 s, then now and then, in case the host is late.
        local gap = NET.hellos < 6 and 3 or 60
        if NET.welcome then gap = 60 end
        if now - NET.hello_at >= gap and NET.hellos < 400 then
            NET.hellos, NET.hello_at = NET.hellos + 1, now
            if to_host(pc, L.msg_hello(M.VERSION)) then M.vlog("net: hello to the host (%d)", NET.hellos) end
        end
    end

    -- Send a call. Returns true when it is on its way (on_sent follows), or false and why.
    function NET.call()
        if NET.stopped then return false, NET.stopped end
        local pc = M.local_pc()
        if not pc or not NET.role then return false, "no level yet" end
        NET.seq = (NET.seq + 1) % 100
        if NET.role == "host" then
            if peer_count() == 0 then return false, "nobody else here has VisualCues" end
            local id, pos = M.pc_pid(pc), M.pc_pos(pc)
            if not id or not pos then return false, "your place in the level is not known" end
            M.on_sent(pass_on(nil, id, NET.seq, pos, M.pc_name(pc)))
            return true
        end
        if not NET.welcome then return false, "no answer from the host: it needs VisualCues too" end
        NET.pending = { n = NET.seq, at = M.clock() }
        if not to_host(pc, L.msg_call(NET.seq)) then NET.pending = nil; return false, "sending failed" end
        return true
    end

    function NET.line()
        if not M.S().enabled or not M.S().call then return "calls off (settings.txt)" end
        if NET.stopped then return "calls OFF: " .. NET.stopped end
        if not NET.role then return "waiting for a level" end
        if NET.role == "host" then
            local n = peer_count()
            if n == 0 then return "you host; nobody else with VisualCues yet" end
            return string.format("you host; %d other player%s with VisualCues", n, n == 1 and "" or "s")
        end
        if NET.welcome then return string.format("host has VisualCues %s; %d player%s to call", NET.welcome, NET.others, NET.others == 1 and "" or "s") end
        if NET.hellos >= 6 then return "CALLS DO NOT WORK HERE: the host does not have VisualCues" end
        return "asking the host"
    end
    return NET
end
