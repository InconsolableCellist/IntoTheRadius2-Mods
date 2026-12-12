-- Offline check of shared/navatar.lua: lua navatar_info.lua <shared dir> <file.navatar>
package.path = arg[1] .. "/?.lua;" .. package.path
local nav = require("navatar")
local t0 = os.clock()
local f, err = nav.read(arg[2])
if not f then print("ERROR: " .. err); os.exit(1) end
print(string.format("%s  %d bytes  read in %.2fs", f.name, f.bytes, os.clock() - t0))
print(string.format("nodes %d  meshes %d  textures %d  materials %d  renderers %d", #f.nodes, #f.meshes, #f.textures, #f.materials, #f.renderers))
local hum = 0; for _ in pairs(f.humanoid) do hum = hum + 1 end
print("humanoid bones " .. hum .. "  hips node " .. tostring(f.humanoid.Hips))
local world = nav.node_world(f)
for i, r in ipairs(f.renderers) do
  local m = f.meshes[r.mesh + 1]
  local tris = 0; for _, s in ipairs(m.submeshes) do tris = tris + #s.indices // 3 end
  local t1 = os.clock()
  local P = nav.rest_vertices(f, r, world)
  local minz, maxz = 1e9, -1e9
  for v = 0, m.vertexCount - 1 do local y = P[v*3+2]; if y < minz then minz = y end; if y > maxz then maxz = y end end
  print(string.format("  r%d %-28s skinned=%s verts=%d tris=%d subs=%d bones=%d shapes=%d  height %.3f..%.3f m  (%.2fs)",
    i-1, r.name, tostring(r.skinned), m.vertexCount, tris, #m.submeshes, #r.bones, m.blendShapeCount, minz, maxz, os.clock()-t1))
end
for i, t in ipairs(f.textures) do print(string.format("  tex%d %s %dx%d %s", i-1, t.name, t.width, t.height, t.format)) end
for i, m in ipairs(f.materials) do print(string.format("  mat%d %s rule=%s base=%d alpha=%d", i-1, m.name, m.normalized.rule, m.normalized.baseTexture, m.normalized.alpha)) end
