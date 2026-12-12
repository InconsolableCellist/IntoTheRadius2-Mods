-- Offline check of the T-pose detector in ue4ss/ItR2Avatar/Scripts/main.lua (run with lua 5.4).
local src = io.open([[C:\git\ItR2-Mods\ue4ss\ItR2Avatar\Scripts\main.lua]]):read("a")
local body = src:match("(local function is_tpose.-\nend)")
local is_tpose = load(body .. "\nreturn is_tpose")()
local function V(x,y,z) return {X=x,Y=y,Z=z} end
local cases = {
  {"T-pose, 175 cm player", V(0,0,165), V(0,-80,140), V(0,80,140), 0, true},
  {"arms down", V(0,0,165), V(0,-25,90), V(0,25,90), 0, false},
  {"arms forward (gun)", V(0,0,165), V(50,-10,140), V(50,10,140), 0, false},
  {"one arm out", V(0,0,165), V(0,-80,140), V(30,20,100), 0, false},
  {"arms up (Y pose)", V(0,0,165), V(0,-60,200), V(0,60,200), 0, false},
  {"T-pose, short player 150 cm", V(0,0,140), V(0,-65,120), V(0,65,120), 0, true},
  {"seated/crouched head 70 cm", V(0,0,70), V(0,-60,55), V(0,60,55), 0, false},
}
local fails = 0
for _, c in ipairs(cases) do
  local r, h, sp = is_tpose(c[2], c[3], c[4], c[5])
  print(string.format("%-30s expect %-5s got %-5s (height %.0f span %.0f)", c[1], tostring(c[6]), tostring(r), h, sp))
  if r ~= c[6] then fails = fails + 1 end
end
print("failures: " .. fails)
