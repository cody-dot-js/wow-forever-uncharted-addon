-- Tests for Core.lua. The core is pure, so the tests need no game API.

local H = dofile("tests/helpers.lua")
local Core = H.Load({ "Core.lua" }).Core
local eq, near = H.eq, H.near

local function Area(id, x, y, w, h)
  return { id = id, name = "Area " .. id, x = x, y = y, w = w, h = h,
    rings = { { x, y, x + w, y, x + w, y + h, x, y + h } } }
end
local a, b, c = Area(1, 0, 0, 10, 10), Area(2, 20, 0, 10, 10), Area(3, 0, 20, 30, 30)
local zone = { name = "Test Zone", w = 100, h = 100, a, b, c }
local function Reported(...)
  local list = {}
  for _, area in ipairs({ ... }) do
    list[#list + 1] = { offsetX = area.x, offsetY = area.y, textureWidth = area.w, textureHeight = area.h }
  end
  return list
end

-- ExploredKeys: the boundary to the game API.
eq(next(Core.ExploredKeys(nil)), nil, "nil from the game gives an empty set")
eq(next(Core.ExploredKeys("error")), nil, "a wrong type gives an empty set")
local keys = Core.ExploredKeys({ Reported(a)[1], "junk", { offsetX = 1 }, Reported(b)[1] })
eq(keys[Core.AreaKey(a)], true, "a correct entry is kept")
eq(keys[Core.AreaKey(c)], nil, "an area the game did not report is not in the set")

-- Undiscovered.
local areas, stale = Core.Undiscovered(zone, Core.ExploredKeys(Reported(a)))
eq(#areas, 2, "one discovered area leaves two")
eq(areas[1], b, "the undiscovered areas keep the zone order")
eq(stale, false, "a matched area means the data is current")
areas, stale = Core.Undiscovered(zone, Core.ExploredKeys({}))
eq(#areas, 3, "a new character has discovered nothing")
eq(stale, false, "nothing reported is not stale")
areas, stale = Core.Undiscovered(zone, Core.ExploredKeys({ { offsetX = 7, offsetY = 7, textureWidth = 7, textureHeight = 7 } }))
eq(stale, true, "reported areas that are all unknown mean the data is stale")

-- Discoveries.
local before = Core.ExploredKeys(Reported(a))
local found, left = Core.Discoveries(zone, before, Core.ExploredKeys(Reported(a, b)))
eq(#found, 1, "one new area is found")
eq(found[1], b, "the found area is the new one")
eq(left, 1, "one area is left")
found, left = Core.Discoveries(zone, before, before)
eq(#found, 0, "no change finds nothing")
eq(left, 2, "no change leaves two")

-- InArea and AreaAt.
eq(Core.InArea(5, 5, a), true, "a point inside the ring is in the area")
eq(Core.InArea(15, 5, a), false, "a point outside the ring is not in the area")
local notch = { x = 0, y = 0, w = 10, h = 10, rings = { { 0, 0, 10, 0, 10, 10, 5, 5, 0, 10 } } }
eq(Core.InArea(5, 8, notch), false, "a point in a notch of a concave ring is outside")
eq(Core.InArea(2, 5, notch), true, "a point in the body of a concave ring is inside")
eq(Core.AreaAt(zone, 25, 5), b, "the area at a point")
eq(Core.AreaAt(zone, 90, 90), nil, "no area at an empty point")
local small = Area(4, 5, 25, 4, 4)
eq(Core.AreaAt({ c, small }, 6, 26), small, "the smallest area wins when two hold the point")

-- NearestOnOutline.
local x, y = Core.NearestOnOutline(20, 5, a)
eq(x, 10, "nearest x is on the nearest side")
eq(y, 5, "nearest y is level with the point")
x, y = Core.NearestOnOutline(-3, -4, a)
eq(x, 0, "nearest x at a corner")
eq(y, 0, "nearest y at a corner")

-- WalkRing.
local count, firstX, firstY = 0, nil, nil
Core.WalkRing(a.rings[1], 2, function(px, py)
  count = count + 1
  firstX, firstY = firstX or px, firstY or py
end)
eq(count, 20, "a 40 pixel ring has 20 dots at 2 pixel spacing")
eq(firstX, 0, "the walk starts at the last ring point (x)")
eq(firstY, 10, "the walk starts at the last ring point (y)")
count = 0
Core.WalkRing(a.rings[1], 3, function() count = count + 1 end)
eq(count, 14, "spacing that does not divide the sides carries across corners")

-- Tiles.
local wide = { x = 100, y = 50, w = 288, h = 256, tiles = { 11, 12 } }
local tiles = Core.Tiles(wide)
eq(#tiles, 2, "a 288 pixel area has two tiles")
eq(tiles[1].file, 11, "tiles are in row order")
eq(tiles[1].w, 256, "the first tile is full")
eq(tiles[1].u, 1, "a full tile uses the full file")
eq(tiles[2].x, 356, "the second tile is one tile to the right")
eq(tiles[2].w, 32, "the last tile has the rest of the width")
near(tiles[2].u, 1, "a 32 pixel tile fills a 32 pixel file")
local odd = Core.Tiles({ x = 0, y = 0, w = 300, h = 200, tiles = { 1, 2 } })
near(odd[2].u, 44 / 64, "a 44 pixel tile uses part of a 64 pixel file")
near(odd[1].v, 200 / 256, "a 200 pixel tile uses part of a 256 pixel file")

-- AreaColor.
for hue = 0, 1, 0.05 do
  local r, g, bl = Core.AreaColor(hue)
  assert(math.min(r, g, bl) >= 0.15 and math.max(r, g, bl) <= 1, "each colour is bright enough for the map")
end
local r1, g1, b1 = Core.AreaColor(0)
local r2, g2, b2 = Core.AreaColor(0.5)
assert(math.abs(r1 - r2) + math.abs(g1 - g2) + math.abs(b1 - b2) > 1, "opposite hues are far apart")

-- Text.
eq(Core.CounterText(5, 14), "9 / 14 areas discovered (64%)", "the counter shows discovered of total, and the percent")
eq(Core.CounterText(1, 300), "299 / 300 areas discovered (99%)", "the percent rounds down: no 100% before the last area")
eq(Core.CounterText(14, 14), "0 / 14 areas discovered (0%)", "the counter with nothing discovered")
assert(Core.CounterText(0, 14):find("All 14 areas discovered", 1, true), "the counter shows a complete zone")
eq(Core.DiscoveryText("Seradane", 4, "The Hinterlands"), "Seradane discovered. 4 left in The Hinterlands.", "the discovery line")
assert(Core.DiscoveryText("Seradane", 0, "The Hinterlands"):find("The Hinterlands is complete!", 1, true), "the last discovery line")
