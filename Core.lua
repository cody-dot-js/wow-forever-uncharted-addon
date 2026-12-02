-- Uncharted: the pure core.
--
-- Each function here gives the same result for the same arguments. No function
-- reads the game API, a frame, or saved state, so tests/core_test.lua can call
-- them without the game. Uncharted.lua holds all effects.
--
-- Coordinates are pixels of the map art of a zone (`zone.w` x `zone.h`).
-- A ring is a flat list x1, y1, x2, y2, ... of a closed polygon.

local _, ns = ...

local Core = {}
ns.Core = Core

Core.TILE = 256 -- map art tiles are 256 pixels
Core.DOT_SPACING = 11 -- map art pixels between the dots of an outline

--- The colour of an area. `hue` is 0 to 1. Data.lua gives areas that touch
--- hues that are far apart. The colour is mixed with a little white, so no
--- colour is too dark on the map.
function Core.AreaColor(hue)
  local h = hue % 1 * 6
  local x = 1 - math.abs(h % 2 - 1)
  local r, g, b
  if h < 1 then r, g, b = 1, x, 0
  elseif h < 2 then r, g, b = x, 1, 0
  elseif h < 3 then r, g, b = 0, 1, x
  elseif h < 4 then r, g, b = 0, x, 1
  elseif h < 5 then r, g, b = x, 0, 1
  else r, g, b = 1, 0, x end
  return 0.15 + 0.85 * r, 0.15 + 0.85 * g, 0.15 + 0.85 * b
end

local function Key(x, y, w, h)
  return x .. ":" .. y .. ":" .. w .. ":" .. h
end

--- The identity of an area: the rectangle of its map art. The game reports a
--- discovered area with the same rectangle.
function Core.AreaKey(area)
  return Key(area.x, area.y, area.w, area.h)
end

--- Parses the result of C_MapExplorationInfo.GetExploredMapTextures into a
--- set of area keys. This is the boundary to the game API: an entry that is
--- not a table of four numbers is ignored.
function Core.ExploredKeys(textures)
  local keys = {}
  if type(textures) ~= "table" then
    return keys
  end
  for _, t in ipairs(textures) do
    if type(t) == "table" and type(t.offsetX) == "number" and type(t.offsetY) == "number"
      and type(t.textureWidth) == "number" and type(t.textureHeight) == "number" then
      keys[Key(t.offsetX, t.offsetY, t.textureWidth, t.textureHeight)] = true
    end
  end
  return keys
end

--- Splits a zone into its undiscovered areas. Returns the list and `stale`.
--- `stale` is true when the game reports discovered areas and none of them is
--- in the zone data. Then the data does not match the client, and each area
--- would wrongly show as undiscovered.
function Core.Undiscovered(zone, explored)
  local areas, matched = {}, 0
  for _, area in ipairs(zone) do
    if explored[Core.AreaKey(area)] then
      matched = matched + 1
    else
      areas[#areas + 1] = area
    end
  end
  return areas, matched == 0 and next(explored) ~= nil
end

--- The areas that became discovered between two explored sets, and the number
--- of areas that are still undiscovered.
function Core.Discoveries(zone, before, now)
  local found, left = {}, 0
  for _, area in ipairs(zone) do
    local key = Core.AreaKey(area)
    if not now[key] then
      left = left + 1
    elseif not before[key] then
      found[#found + 1] = area
    end
  end
  return found, left
end

local function InRing(px, py, ring)
  local inside = false
  local n = #ring
  local jx, jy = ring[n - 1], ring[n]
  for i = 1, n, 2 do
    local ix, iy = ring[i], ring[i + 1]
    if (iy > py) ~= (jy > py) and px < (jx - ix) * (py - iy) / (jy - iy) + ix then
      inside = not inside
    end
    jx, jy = ix, iy
  end
  return inside
end

--- True when the point is inside the outline of the area.
function Core.InArea(px, py, area)
  if px < area.x or py < area.y or px > area.x + area.w or py > area.y + area.h then
    return false
  end
  for _, ring in ipairs(area.rings) do
    if InRing(px, py, ring) then
      return true
    end
  end
  return false
end

--- The area at the point, or nil. The areas of a zone do not overlap, but if
--- two outlines hold the point, the smallest area wins.
function Core.AreaAt(areas, px, py)
  local hit
  for _, area in ipairs(areas) do
    if Core.InArea(px, py, area) and (not hit or area.w * area.h < hit.w * hit.h) then
      hit = area
    end
  end
  return hit
end

--- The point on the outline of the area that is nearest to the given point.
function Core.NearestOnOutline(px, py, area)
  local best, bx, by = math.huge, px, py
  for _, ring in ipairs(area.rings) do
    local n = #ring
    local ax, ay = ring[n - 1], ring[n]
    for i = 1, n, 2 do
      local cx, cy = ring[i], ring[i + 1]
      local dx, dy = cx - ax, cy - ay
      local len = dx * dx + dy * dy
      local t = len > 0 and math.max(0, math.min(1, ((px - ax) * dx + (py - ay) * dy) / len)) or 0
      local qx, qy = ax + dx * t, ay + dy * t
      local d = (px - qx) ^ 2 + (py - qy) ^ 2
      if d < best then
        best, bx, by = d, qx, qy
      end
      ax, ay = cx, cy
    end
  end
  return bx, by
end

--- Calls fn(x, y) for points that are `spacing` apart along the closed ring.
function Core.WalkRing(ring, spacing, fn)
  local n = #ring
  local ax, ay = ring[n - 1], ring[n]
  local carry = 0
  for i = 1, n, 2 do
    local bx, by = ring[i], ring[i + 1]
    local len = math.sqrt((bx - ax) ^ 2 + (by - ay) ^ 2)
    local t = carry
    while t < len do
      fn(ax + (bx - ax) * t / len, ay + (by - ay) * t / len)
      t = t + spacing
    end
    carry = t - len
    ax, ay = bx, by
  end
end

-- A texture file is a power of two, 16 or more, in each direction.
local function FileSize(n)
  local size = 16
  while size < n do
    size = size * 2
  end
  return size
end

--- The map art of an area as a list of tiles: file, position, size, and the
--- part of the file that is in use (u, v). The game lays out the art of a
--- discovered area the same way.
function Core.Tiles(area)
  local tiles = {}
  local cols = math.ceil(area.w / Core.TILE)
  local rows = math.ceil(area.h / Core.TILE)
  for row = 0, rows - 1 do
    for col = 0, cols - 1 do
      local w = math.min(Core.TILE, area.w - col * Core.TILE)
      local h = math.min(Core.TILE, area.h - row * Core.TILE)
      tiles[#tiles + 1] = {
        file = area.tiles[row * cols + col + 1],
        x = area.x + col * Core.TILE,
        y = area.y + row * Core.TILE,
        w = w,
        h = h,
        u = w / FileSize(w),
        v = h / FileSize(h),
      }
    end
  end
  return tiles
end

--- The text of the counter on the map: discovered of total, and the percent
--- (rounded down, so 100% shows only when all areas are discovered).
function Core.CounterText(left, total)
  if left == 0 then
    return "|cff33ff33All " .. total .. " areas discovered (100%)|r"
  end
  local found = total - left
  return string.format("%d / %d areas discovered (%d%%)", found, total, math.floor(found / total * 100))
end

--- The chat line for one discovery.
function Core.DiscoveryText(areaName, left, zoneName)
  if left == 0 then
    return areaName .. " discovered. |cff33ff33" .. zoneName .. " is complete!|r"
  end
  return areaName .. " discovered. " .. left .. " left in " .. zoneName .. "."
end
