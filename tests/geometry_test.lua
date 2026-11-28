-- Tests for the pure geometry functions and for the generated data.
-- Run from the repository root: luajit tests/geometry_test.lua

local ns = {}
-- The add-on creates frames when it loads. A stub that accepts each call is enough.
local stub = setmetatable({}, { __index = function() return function() end end })
CreateFrame = function() return stub end
SlashCmdList = {}
assert(loadfile("Data.lua"))("Uncharted", ns)
assert(loadfile("Uncharted.lua"))("Uncharted", ns)
local T = ns.test

local square = { x = 0, y = 0, w = 10, h = 10, rings = { { 0, 0, 10, 0, 10, 10, 0, 10 } } }
assert(T.InArea(5, 5, square), "a point inside the ring is in the area")
assert(not T.InArea(15, 5, square), "a point outside the ring is not in the area")

local x, y = T.NearestOnOutline(20, 5, square)
assert(x == 10 and y == 5, "the nearest outline point is on the nearest side")

local count = 0
T.WalkRing(square.rings[1], 2, function() count = count + 1 end)
assert(count == 20, "a 40 pixel ring has 20 dots at 2 pixel spacing, got " .. count)

for hue = 0, 1, 0.05 do
  local r, g, b = T.AreaColor(hue)
  assert(math.min(r, g, b) >= 0.3 and math.max(r, g, b) <= 1, "each colour is bright enough for the map")
end

local zones, areas = 0, 0
for mapID, zone in pairs(ns.Data) do
  zones = zones + 1
  local ids = {}
  for _, area in ipairs(zone) do
    areas = areas + 1
    assert(not ids[area.id], "area ids are unique in a zone")
    ids[area.id] = true
    assert(T.InArea(area.cx, area.cy, area), zone.name .. " / " .. area.name .. ": the waypoint is inside the outline")
    assert(#area.tiles == math.ceil(area.w / 256) * math.ceil(area.h / 256), area.name .. ": one texture for each tile")
    for _, ring in ipairs(area.rings) do
      assert(#ring >= 6 and #ring % 2 == 0, area.name .. ": a ring is three or more x, y pairs")
    end
  end
end
assert(zones > 0 and areas > 0, "the data is not empty")
print(string.format("ok: %d zones, %d areas", zones, areas))
