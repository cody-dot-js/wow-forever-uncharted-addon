-- Validates Data.lua, the generated zone data. A bad build of the data must
-- fail here, not in the game.

local H = dofile("tests/helpers.lua")
local ns = H.Load({ "Core.lua", "Data.lua" })
local Core, Data = ns.Core, ns.Data

local function Fail(zone, area, message)
  error(string.format("%s / %s (id %s): %s", zone.name, tostring(area.name), tostring(area.id), message), 0)
end

local function IsInt(value)
  return type(value) == "number" and value == math.floor(value)
end

local zones, total = 0, 0
for mapID, zone in pairs(Data) do
  zones = zones + 1
  assert(IsInt(mapID), "a map id is an integer")
  assert(type(zone.name) == "string" and zone.name ~= "", "map " .. mapID .. " has a name")
  assert(IsInt(zone.w) and IsInt(zone.h) and zone.w > 0 and zone.h > 0, zone.name .. " has a map art size")
  assert(#zone > 0, zone.name .. " has areas")

  local ids, keys = {}, {}
  for _, area in ipairs(zone) do
    total = total + 1
    if not IsInt(area.id) or ids[area.id] then Fail(zone, area, "the id is not a unique integer") end
    ids[area.id] = true
    if type(area.name) ~= "string" or area.name == "" then Fail(zone, area, "no name") end
    for _, field in ipairs({ "x", "y", "w", "h", "cx", "cy" }) do
      if not IsInt(area[field]) then Fail(zone, area, field .. " is not an integer") end
    end
    if area.w <= 0 or area.h <= 0 then Fail(zone, area, "the map art has no size") end

    -- The game reports a discovered area by this key, so it must be unique.
    local key = Core.AreaKey(area)
    if keys[key] then Fail(zone, area, "the same map art rectangle as another area") end
    keys[key] = true

    if type(area.hue) ~= "number" or area.hue < 0 or area.hue >= 1 then Fail(zone, area, "hue is not in 0 to 1") end
    if #area.areas == 0 then Fail(zone, area, "no game area id") end
    for _, id in ipairs(area.areas) do
      if not IsInt(id) or id <= 0 then Fail(zone, area, "a game area id is not a positive integer") end
    end

    local expected = math.ceil(area.w / Core.TILE) * math.ceil(area.h / Core.TILE)
    if #area.tiles ~= expected then Fail(zone, area, "needs " .. expected .. " textures, has " .. #area.tiles) end
    for _, file in ipairs(area.tiles) do
      if not IsInt(file) or file <= 0 then Fail(zone, area, "a texture id is not a positive integer") end
    end

    if #area.rings == 0 then Fail(zone, area, "no outline") end
    for _, ring in ipairs(area.rings) do
      if #ring < 6 or #ring % 2 ~= 0 then Fail(zone, area, "a ring is not three or more x, y pairs") end
      for i = 1, #ring, 2 do
        local x, y = ring[i], ring[i + 1]
        if not IsInt(x) or not IsInt(y) then Fail(zone, area, "a ring point is not an integer") end
        if x < -1 or y < -1 or x > zone.w + 1 or y > zone.h + 1 then Fail(zone, area, "a ring point is off the map") end
      end
    end

    -- The waypoint and the hover both use the outline.
    if not Core.InArea(area.cx, area.cy, area) then Fail(zone, area, "the centre is outside the outline") end
  end

  -- Hover picks one area for each point. The centre of an area must pick it.
  for _, area in ipairs(zone) do
    if Core.AreaAt(zone, area.cx, area.cy) ~= area then Fail(zone, area, "the centre is inside a different area") end
  end
end

assert(zones >= 40, "expected 40 or more zones, got " .. zones)
assert(total >= 500, "expected 500 or more areas, got " .. total)
assert(Data[1425] and Data[1425].name == "The Hinterlands" and #Data[1425] == 14, "The Hinterlands has 14 areas")
