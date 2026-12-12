-- navatar.lua: reader for the neutral avatar format, version 1.
--
-- The format is defined in the After the Fall mods repo (docs/FORMAT.md,
-- shared/NeutralAvatarFormat.cs). This is a plain Lua 5.4 port of the reading
-- half, for UE4SS Lua mods and for offline checks with a stock lua.exe. It
-- reads nodes, the humanoid map, meshes (without blend shapes unless asked),
-- materials' normalized descriptions, texture headers and renderers. Texture
-- pixel data is skipped unless opts.textures is true, since it is the bulk of
-- the file and Lua cannot hand BC blocks to the engine anyway.
--
-- Every count is checked against the bytes left in its chunk; a bad file gives
-- nil plus one message, never a Lua error past read().

local M = {}

local sunpack = string.unpack
local BATCH = 4096

local Cursor = {}
Cursor.__index = Cursor

local function cursor(data, pos, len, where)
    return setmetatable({ d = data, p = pos, e = pos + len, where = where }, Cursor)
end

function Cursor:fail(msg) error({ navatar = true, msg = self.where .. ": " .. msg }, 0) end
function Cursor:left() return self.e - self.p end
function Cursor:need(n) if n < 0 or n > self:left() then self:fail(string.format("needs %d bytes, %d left", n, self:left())) end end
function Cursor:i32() self:need(4); local v; v, self.p = sunpack("<i4", self.d, self.p); return v end
function Cursor:i64() self:need(8); local v; v, self.p = sunpack("<i8", self.d, self.p); return v end
function Cursor:f32() self:need(4); local v; v, self.p = sunpack("<f", self.d, self.p); return v end
function Cursor:bool() self:need(1); local v; v, self.p = sunpack("<B", self.d, self.p); return v ~= 0 end
function Cursor:str()
    local n = self:i32()
    self:need(n)
    local s = self.d:sub(self.p, self.p + n - 1)
    self.p = self.p + n
    return s
end
function Cursor:skip(n) self:need(n); self.p = self.p + n end

-- n values of one 4-byte type, read in batches into a flat table (1-based).
function Cursor:fixed(fmt, n)
    self:need(n * 4)
    local out = {}
    local i = 0
    while i < n do
        local k = math.min(BATCH, n - i)
        local vals = { sunpack("<" .. string.rep(fmt, k), self.d, self.p) }
        self.p = vals[k + 1]
        for j = 1, k do out[i + j] = vals[j] end
        i = i + k
    end
    return out
end
-- An array with an int32 count, -1 meaning none (nil).
function Cursor:arr(fmt)
    local n = self:i32()
    if n == -1 then return nil end
    if n < 0 then self:fail("negative count " .. n) end
    return self:fixed(fmt, n)
end
function Cursor:bytes(keep)
    local n = self:i32()
    if n == -1 then return nil end
    if n < 0 then self:fail("negative byte count " .. n) end
    self:need(n)
    local s = keep and self.d:sub(self.p, self.p + n - 1) or n
    self.p = self.p + n
    return s
end
function Cursor:count(min_each)
    local n = self:i32()
    if n < 0 or n * min_each > self:left() then self:fail(string.format("count %d cannot fit in %d bytes", n, self:left())) end
    return n
end

local function read_mesh(c, opts)
    local m = { name = c:str(), vertexCount = c:i32() }
    m.positions = c:arr("f"); m.normals = c:arr("f"); m.tangents = c:arr("f")
    m.uvs = {}
    for i = 1, 4 do
        local dim = c:i32()
        if dim ~= 0 then
            if dim < 2 or dim > 4 then c:fail("UV set " .. (i - 1) .. " has dimension " .. dim) end
            m.uvs[i] = { dim = dim, data = c:arr("f") }
        end
    end
    m.colors = c:bytes(false)
    m.boneIndices = c:arr("i4")
    m.boneWeights = c:arr("f")
    m.bindPoses = c:arr("f")
    m.submeshes = {}
    for _ = 1, c:count(8) do
        local topo = c:i32()
        table.insert(m.submeshes, { topology = topo, indices = c:arr("i4") or {} })
    end
    m.boundsCenter = c:fixed("f", 3); m.boundsExtents = c:fixed("f", 3)
    m.blendShapeCount = c:count(8)
    if opts.blendshapes then
        m.blendShapes = {}
        for _ = 1, m.blendShapeCount do
            local b = { name = c:str(), frames = {} }
            for _ = 1, c:count(20) do
                table.insert(b.frames, { weight = c:f32(), vertices = c:arr("i4"), dp = c:arr("f"), dn = c:arr("f"), dt = c:arr("f") })
            end
            table.insert(m.blendShapes, b)
        end
    end
    return m
end

local function read_texture(c, opts)
    return {
        name = c:str(), width = c:i32(), height = c:i32(), mips = c:i32(), format = c:str(), linear = c:bool(),
        normalPacking = c:str(), wrap = c:i32(), filter = c:i32(), aniso = c:i32(), note = c:str(),
        data = c:bytes(opts.textures),
    }
end

local function read_material(c)
    local m = { name = c:str(), shader = c:str(), queue = c:i32(), keywords = {}, props = {} }
    for _ = 1, c:count(4) do table.insert(m.keywords, c:str()) end
    for _ = 1, c:count(48) do
        local p = { name = c:str(), type = c:i32(), value = c:fixed("f", 4), texture = c:i32(), textureName = c:str(), st = c:fixed("f", 4) }
        table.insert(m.props, p)
    end
    local n = { rule = c:str() }
    n.baseTexture = c:i32(); n.baseST = c:fixed("f", 4); n.baseColor = c:fixed("f", 4); n.tintBaked = c:bool()
    n.normalTexture = c:i32(); n.normalScale = c:f32()
    n.emissionTexture = c:i32(); n.emissionColor = c:fixed("f", 4)
    n.alpha = c:i32(); n.cutoff = c:f32(); n.cull = c:i32(); n.notes = c:str()
    m.normalized = n
    return m
end

local function read_all(data, opts)
    if #data < 12 or data:sub(1, 8) ~= "NAVATAR\0" then error({ navatar = true, msg = "not a neutral avatar file" }, 0) end
    local version = sunpack("<i4", data, 9)
    if version ~= 1 then error({ navatar = true, msg = "format version " .. version .. ", this reader reads 1" }, 0) end
    local f = { nodes = {}, humanoid = {}, meshes = {}, textures = {}, materials = {}, renderers = {} }
    local r = cursor(data, 13, #data - 12, "header")
    local sawEnd, idx = false, 0
    while r:left() > 0 do
        local tag = data:sub(r.p, r.p + 3); r.p = r.p + 4
        local len = r:i64()
        if len < 0 or len > r:left() then r:fail(string.format("chunk %d `%s` says %d bytes, %d left", idx, tag, len, r:left())) end
        local c = cursor(data, r.p, len, string.format("chunk %d `%s`", idx, tag))
        r.p = r.p + len
        idx = idx + 1
        if tag == "INFO" then
            f.name = c:str(); f.exporter = c:str(); f.sourceUnity = c:str(); f.exportedAt = c:str()
        elseif tag == "HUMN" then
            for _ = 1, c:count(8) do local b = c:str(); f.humanoid[b] = c:i32() end
        elseif tag == "NODE" then
            for _ = 1, c:count(49) do
                table.insert(f.nodes, { name = c:str(), parent = c:i32(), pos = c:fixed("f", 3), rot = c:fixed("f", 4), scale = c:fixed("f", 3), active = c:bool() })
            end
        elseif tag == "MESH" then table.insert(f.meshes, read_mesh(c, opts))
        elseif tag == "TEXR" then table.insert(f.textures, read_texture(c, opts))
        elseif tag == "MATL" then table.insert(f.materials, read_material(c))
        elseif tag == "RNDR" then
            for _ = 1, c:count(16) do
                local rd = { name = c:str(), skinned = c:bool(), enabled = c:bool(), node = c:i32(), mesh = c:i32() }
                rd.bones = c:arr("i4") or {}; rd.rootBone = c:i32(); rd.materials = c:arr("i4") or {}; rd.blendWeights = c:arr("f") or {}
                rd.boundsCenter = c:fixed("f", 3); rd.boundsExtents = c:fixed("f", 3)
                table.insert(f.renderers, rd)
            end
        elseif tag == "END " then sawEnd = true; break
        end
    end
    if not sawEnd then error({ navatar = true, msg = "no END chunk (truncated)" }, 0) end
    return f
end

-- Cross-checks the parts this reader uses.
local function validate(f)
    if #f.nodes == 0 then return "no nodes" end
    for i, n in ipairs(f.nodes) do
        if i == 1 and n.parent ~= -1 then return "root has a parent" end
        if i > 1 and (n.parent < 0 or n.parent >= i - 1) then return "node " .. (i - 1) .. " has parent " .. n.parent end
    end
    for mi, m in ipairs(f.meshes) do
        local v = m.vertexCount
        if v <= 0 or not m.positions or #m.positions ~= v * 3 then return "mesh " .. (mi - 1) .. " positions do not match" end
        if m.normals and #m.normals ~= v * 3 then return "mesh " .. (mi - 1) .. " normals do not match" end
        if m.boneIndices and #m.boneIndices ~= v * 4 then return "mesh " .. (mi - 1) .. " bone indices do not match" end
        for si, s in ipairs(m.submeshes) do
            for _, ix in ipairs(s.indices) do
                if ix < 0 or ix >= v then return string.format("mesh %d submesh %d index %d out of range", mi - 1, si - 1, ix) end
            end
        end
    end
    for ri, r in ipairs(f.renderers) do
        if r.node < 0 or r.node >= #f.nodes then return "renderer " .. (ri - 1) .. " node out of range" end
        if r.mesh < 0 or r.mesh >= #f.meshes then return "renderer " .. (ri - 1) .. " mesh out of range" end
        for _, b in ipairs(r.bones) do if b < -1 or b >= #f.nodes then return "renderer " .. (ri - 1) .. " bone out of range" end end
    end
    return nil
end

-- read(path, opts) -> file or nil, message. opts: textures, blendshapes.
function M.read(path, opts)
    opts = opts or {}
    local h, err = io.open(path, "rb")
    if not h then return nil, "cannot open " .. path .. ": " .. tostring(err) end
    local data = h:read("a")
    h:close()
    local ok, res = pcall(read_all, data, opts)
    if not ok then
        if type(res) == "table" and res.navatar then return nil, res.msg end
        return nil, "unexpected: " .. tostring(res)
    end
    local verr = validate(res)
    if verr then return nil, verr end
    res.bytes = #data
    return res
end

-- 4x4 matrices as flat 16-element row-major tables, column-vector convention
-- (as Unity's Matrix4x4: translation in [4], [8], [12]).
local function mat_mul(a, b)
    local r = {}
    for i = 0, 3 do
        for j = 0, 3 do
            local s = 0
            for k = 0, 3 do s = s + a[i * 4 + k + 1] * b[k * 4 + j + 1] end
            r[i * 4 + j + 1] = s
        end
    end
    return r
end
M.mat_mul = mat_mul

local function trs(p, q, s)
    local x, y, z, w = q[1], q[2], q[3], q[4]
    local xx, yy, zz = x * x, y * y, z * z
    local xy, xz, yz, wx, wy, wz = x * y, x * z, y * z, w * x, w * y, w * z
    return {
        (1 - 2 * (yy + zz)) * s[1], (2 * (xy - wz)) * s[2], (2 * (xz + wy)) * s[3], p[1],
        (2 * (xy + wz)) * s[1], (1 - 2 * (xx + zz)) * s[2], (2 * (yz - wx)) * s[3], p[2],
        (2 * (xz - wy)) * s[1], (2 * (yz + wx)) * s[2], (1 - 2 * (xx + yy)) * s[3], p[3],
        0, 0, 0, 1,
    }
end
M.trs = trs

-- World (avatar-root-relative) matrix per node, 1-based by node index + 1.
function M.node_world(f)
    local w = {}
    for i, n in ipairs(f.nodes) do
        local l = trs(n.pos, n.rot, n.scale)
        w[i] = n.parent >= 0 and mat_mul(w[n.parent + 1], l) or l
    end
    return w
end

-- Rest-pose positions (avatar root space, Unity metres) of one renderer's
-- mesh: skinned as sum of weight * bone world * bind pose, static via the
-- renderer node. Returns flat {x,y,z,...} and normals likewise.
function M.rest_vertices(f, r, world)
    world = world or M.node_world(f)
    local m = f.meshes[r.mesh + 1]
    local P, N = m.positions, m.normals
    local outP, outN = {}, {}
    local skin = {}
    if r.skinned and m.bindPoses and m.boneIndices then
        for b = 0, #m.bindPoses / 16 - 1 do
            local node = r.bones[b + 1]
            local bp = {}
            for k = 1, 16 do bp[k] = m.bindPoses[b * 16 + k] end
            skin[b] = (node and node >= 0) and mat_mul(world[node + 1], bp) or nil
        end
    end
    local nodeM = world[r.node + 1]
    for v = 0, m.vertexCount - 1 do
        local px, py, pz = P[v * 3 + 1], P[v * 3 + 2], P[v * 3 + 3]
        local nx, ny, nz = 0, 0, 1
        if N then nx, ny, nz = N[v * 3 + 1], N[v * 3 + 2], N[v * 3 + 3] end
        local mm
        if next(skin) ~= nil then
            mm = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 }
            local tw = 0
            for k = 1, 4 do
                local bi, bw = m.boneIndices[v * 4 + k], m.boneWeights[v * 4 + k]
                local s = skin[bi]
                if bw > 0 and s then
                    for e = 1, 12 do mm[e] = mm[e] + s[e] * bw end
                    tw = tw + bw
                end
            end
            if tw == 0 then mm = nodeM end
        else
            mm = nodeM
        end
        outP[v * 3 + 1] = mm[1] * px + mm[2] * py + mm[3] * pz + mm[4]
        outP[v * 3 + 2] = mm[5] * px + mm[6] * py + mm[7] * pz + mm[8]
        outP[v * 3 + 3] = mm[9] * px + mm[10] * py + mm[11] * pz + mm[12]
        local ax = mm[1] * nx + mm[2] * ny + mm[3] * nz
        local ay = mm[5] * nx + mm[6] * ny + mm[7] * nz
        local az = mm[9] * nx + mm[10] * ny + mm[11] * nz
        local len = math.sqrt(ax * ax + ay * ay + az * az)
        if len > 0 then ax, ay, az = ax / len, ay / len, az / len end
        outN[v * 3 + 1], outN[v * 3 + 2], outN[v * 3 + 3] = ax, ay, az
    end
    return outP, outN
end

-- Unity (left-handed, Y up, metres) to Unreal (left-handed, Z up, cm):
-- X = z, Y = x, Z = y. A cyclic permutation, so handedness and triangle
-- winding are preserved.
function M.to_ue(x, y, z, scale)
    scale = scale or 100
    return z * scale, x * scale, y * scale
end

return M
