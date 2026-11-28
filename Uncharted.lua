-- Uncharted
-- Draws each undiscovered area of the zone on the world map as a dotted
-- outline, one colour for each area. The area under the cursor fills with its
-- map art and gets a solid outline. A right-click sets a TomTom waypoint at
-- the middle of the area.
--
-- The game reports only the areas you have discovered. Data.lua has all areas
-- of each zone, so an area that the game does not report is undiscovered.
-- All area coordinates are pixels of the map art (`data.w` x `data.h`).

local ADDON, ns = ...
local Data = ns.Data

local TILE = 256 -- map art tiles are 256 pixels
local DOT_SPACING = 9
local DOT_SIZE = 3.4
local DOT_TEXTURE = "Interface\\AddOns\\" .. ADDON .. "\\dot"
local TAG = "|cff66ccffUncharted|r: "

--------------------------------------------------------------------------------
-- Pure helpers
--------------------------------------------------------------------------------

-- `hue` is 0 to 1. Data.lua gives areas that touch hues that are far apart.
local function AreaColor(hue)
  local h = hue % 1 * 6
  local c, x = 1, 1 - math.abs(h % 2 - 1)
  local r, g, b
  if h < 1 then r, g, b = c, x, 0
  elseif h < 2 then r, g, b = x, c, 0
  elseif h < 3 then r, g, b = 0, c, x
  elseif h < 4 then r, g, b = 0, x, c
  elseif h < 5 then r, g, b = x, 0, c
  else r, g, b = c, 0, x end
  -- Mix with white so no colour is too dark on the map.
  return 0.3 + 0.7 * r, 0.3 + 0.7 * g, 0.3 + 0.7 * b
end

local function Key(x, y, w, h)
  return x .. ":" .. y .. ":" .. w .. ":" .. h
end

-- A ring is a flat list x1, y1, x2, y2, ... of a closed polygon.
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

local function InArea(px, py, area)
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

-- The point on the outline of `area` that is nearest to (px, py).
local function NearestOnOutline(px, py, area)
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

-- Calls fn(x, y) for points spaced `spacing` apart along the ring.
local function WalkRing(ring, spacing, fn)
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

local function FileSize(n)
  local size = 16
  while size < n do
    size = size * 2
  end
  return size
end

--------------------------------------------------------------------------------
-- Game state
--------------------------------------------------------------------------------

local function ExploredSet(mapID)
  local set = {}
  local ok, list = pcall(C_MapExplorationInfo.GetExploredMapTextures, mapID)
  if ok and list then
    for _, t in ipairs(list) do
      set[Key(t.offsetX, t.offsetY, t.textureWidth, t.textureHeight)] = true
    end
  end
  return set
end

local function AreaKey(area)
  return Key(area.x, area.y, area.w, area.h)
end

local function AreaName(area)
  if not area.localName then
    local names, seen = {}, {}
    for _, id in ipairs(area.areas) do
      local name = C_Map.GetAreaInfo and C_Map.GetAreaInfo(id)
      if name and not seen[name] then
        seen[name] = true
        names[#names + 1] = name
      end
    end
    area.localName = #names > 0 and table.concat(names, " / ") or area.name
  end
  return area.localName
end

local function Yards(mapID, data, x1, y1, x2, y2)
  if not C_Map.GetWorldPosFromMapPos then
    return nil
  end
  local _, a = C_Map.GetWorldPosFromMapPos(mapID, CreateVector2D(x1 / data.w, y1 / data.h))
  local _, b = C_Map.GetWorldPosFromMapPos(mapID, CreateVector2D(x2 / data.w, y2 / data.h))
  if not a or not b then
    return nil
  end
  local ax, ay = a:GetXY()
  local bx, by = b:GetXY()
  return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
end

--------------------------------------------------------------------------------
-- Waypoints and discovery messages
--------------------------------------------------------------------------------

local waypoints = {} -- area id -> TomTom waypoint

local function HasWaypoint(area)
  local wp = waypoints[area.id]
  if wp and TomTom and TomTom.IsValidWaypoint and not TomTom:IsValidWaypoint(wp) then
    waypoints[area.id] = nil
    return false
  end
  return wp ~= nil
end

local function RemoveWaypoint(area)
  local wp = waypoints[area.id]
  waypoints[area.id] = nil
  if wp and TomTom and TomTom.RemoveWaypoint then
    pcall(TomTom.RemoveWaypoint, TomTom, wp)
  end
end

local function ToggleWaypoint(mapID, data, area)
  if not (TomTom and TomTom.AddWaypoint) then
    print(TAG .. string.format("%s is at %.1f, %.1f. Install TomTom for waypoints.", AreaName(area), area.cx / data.w * 100, area.cy / data.h * 100))
    return
  end
  if HasWaypoint(area) then
    RemoveWaypoint(area)
    return
  end
  waypoints[area.id] = TomTom:AddWaypoint(mapID, area.cx / data.w, area.cy / data.h, {
    title = "Discover " .. AreaName(area),
    from = ADDON,
    persistent = false,
  })
end

local known = {} -- map id -> explored set at the last check

-- Prints a line for each area that became discovered since the last check.
local function CheckDiscoveries()
  local mapID = C_Map.GetBestMapForUnit("player")
  local data = mapID and Data[mapID]
  if not data then
    return
  end
  local now, before = ExploredSet(mapID), known[mapID]
  known[mapID] = now
  if not before then
    return
  end
  local left, found = 0, {}
  for _, area in ipairs(data) do
    local key = AreaKey(area)
    if not now[key] then
      left = left + 1
    elseif not before[key] then
      found[#found + 1] = area
    end
  end
  for _, area in ipairs(found) do
    RemoveWaypoint(area)
    if left > 0 then
      print(TAG .. AreaName(area) .. " discovered. " .. left .. " left in " .. data.name .. ".")
    else
      print(TAG .. AreaName(area) .. " discovered. |cff33ff33" .. data.name .. " is complete!|r")
    end
  end
end

--------------------------------------------------------------------------------
-- Drawing
--------------------------------------------------------------------------------

local root, dotFrame, hoverFrame, fadeIn, counter, catcher, tip
local state = {} -- mapID, data, scale, areas (undiscovered), hovered

local function NewPool(create)
  local pool = { used = 0 }
  function pool:Get()
    self.used = self.used + 1
    local item = self[self.used]
    if not item then
      item = create()
      self[self.used] = item
    end
    item:Show()
    return item
  end
  function pool:ReleaseAll()
    for i = 1, self.used do
      self[i]:Hide()
    end
    self.used = 0
  end
  return pool
end

local dots, fills, lines

local function DrawDots(area)
  local s = state.scale
  local r, g, b = area.r, area.g, area.b
  for _, ring in ipairs(area.rings) do
    WalkRing(ring, DOT_SPACING, function(x, y)
      local dot = dots:Get()
      dot:SetVertexColor(r, g, b, 0.9)
      dot:SetSize(DOT_SIZE * s, DOT_SIZE * s)
      dot:SetPoint("CENTER", dotFrame, "TOPLEFT", x * s, -y * s)
    end)
  end
end

-- Draws the map art of the area, in its colour, with a solid outline.
local function DrawHover(area)
  fills:ReleaseAll()
  lines:ReleaseAll()
  if not area then
    hoverFrame:Hide()
    dotFrame:SetAlpha(1)
    return
  end
  local s = state.scale
  local cols = math.ceil(area.w / TILE)
  local rows = math.ceil(area.h / TILE)
  for row = 0, rows - 1 do
    for col = 0, cols - 1 do
      local file = area.tiles[row * cols + col + 1]
      if file then
        local w = col == cols - 1 and area.w - col * TILE or TILE
        local h = row == rows - 1 and area.h - row * TILE or TILE
        local fill = fills:Get()
        fill:SetTexture(file)
        fill:SetTexCoord(0, w / FileSize(w), 0, h / FileSize(h))
        fill:SetVertexColor(area.r, area.g, area.b, 0.85)
        fill:SetSize(w * s, h * s)
        fill:SetPoint("TOPLEFT", hoverFrame, "TOPLEFT", (area.x + col * TILE) * s, -(area.y + row * TILE) * s)
      end
    end
  end
  for _, ring in ipairs(area.rings) do
    local n = #ring
    local ax, ay = ring[n - 1], ring[n]
    for i = 1, n, 2 do
      local bx, by = ring[i], ring[i + 1]
      local line = lines:Get()
      line:SetColorTexture(area.r, area.g, area.b, 1)
      line:SetThickness(2 * s)
      line:SetStartPoint("TOPLEFT", hoverFrame, ax * s, -ay * s)
      line:SetEndPoint("TOPLEFT", hoverFrame, bx * s, -by * s)
      ax, ay = bx, by
    end
  end
  dotFrame:SetAlpha(0.35) -- the other areas go faint
  hoverFrame:Show()
  fadeIn:Stop()
  fadeIn:Play()
end

local function ShowTip(area)
  if not area then
    tip:Hide()
    return
  end
  local data, mapID = state.data, state.mapID
  tip:SetOwner(WorldMapFrame, "ANCHOR_CURSOR")
  tip:AddLine(AreaName(area), area.r, area.g, area.b)
  tip:AddLine("Not discovered", 0.7, 0.7, 0.7)
  local pos = C_Map.GetPlayerMapPosition(mapID, "player")
  if pos then
    local px, py = pos:GetXY()
    px, py = px * data.w, py * data.h
    if InArea(px, py, area) then
      tip:AddLine("You are at the edge. Go farther in.", 1, 1, 1)
    else
      local ex, ey = NearestOnOutline(px, py, area)
      local yards = Yards(mapID, data, px, py, ex, ey)
      if yards then
        tip:AddLine(string.format("About %d yd from you", yards), 1, 1, 1)
      end
    end
  end
  if TomTom then
    tip:AddLine(HasWaypoint(area) and "Right-click: remove the waypoint" or "Right-click: set a waypoint", 0.4, 0.8, 1)
  end
  tip:Show()
end

local function SetHovered(area)
  state.hovered = area
  DrawHover(area)
  ShowTip(area)
  if area then
    local s = state.scale
    catcher:ClearAllPoints()
    catcher:SetPoint("TOPLEFT", root, "TOPLEFT", area.x * s, -area.y * s)
    catcher:SetSize(area.w * s, area.h * s)
    catcher:Show()
  else
    catcher:Hide()
  end
end

-- Redraws the outlines of the map shown. Called from OnUpdate, so many
-- requests in one frame make one redraw, and a closed map makes none.
local function Redraw()
  dots:ReleaseAll()
  state.areas = nil
  if state.hovered then
    SetHovered(nil)
  end
  local mapID = WorldMapFrame:GetMapID()
  local data = mapID and Data[mapID]
  local width = WorldMapFrame:GetCanvas():GetWidth()
  if not data or UnchartedDB.hidden or not width or width <= 0 then
    counter:SetText("")
    return
  end
  state.mapID, state.data, state.scale = mapID, data, width / data.w
  local explored = ExploredSet(mapID)
  local areas = {}
  for _, area in ipairs(data) do
    if not explored[AreaKey(area)] then
      area.r, area.g, area.b = AreaColor(area.hue)
      DrawDots(area)
      areas[#areas + 1] = area
    end
  end
  state.areas = areas
  local total = #data
  if #areas == 0 then
    counter:SetText("|cff33ff33All " .. total .. " areas discovered|r")
  else
    counter:SetText((total - #areas) .. " / " .. total .. " areas discovered")
  end
end

local function Refresh()
  state.dirty = true
end

local function OnUpdate()
  if state.dirty then
    state.dirty = false
    Redraw()
  end
  local areas = state.areas
  if not areas then
    return
  end
  local container = WorldMapFrame.ScrollContainer
  local hovered
  if container:IsMouseOver() then
    local nx, ny = container:GetNormalizedCursorPosition()
    local px, py = nx * state.data.w, ny * state.data.h
    for _, area in ipairs(areas) do
      -- Outlines can overlap. The smallest area under the cursor wins.
      if InArea(px, py, area) and (not hovered or area.w * area.h < hovered.w * hovered.h) then
        hovered = area
      end
    end
  end
  if hovered ~= state.hovered then
    SetHovered(hovered)
  end
end

local function Build()
  local canvas = WorldMapFrame:GetCanvas()
  root = CreateFrame("Frame", nil, canvas)
  root:SetAllPoints(canvas)
  -- Draw above the explored map art and below the map pins.
  local level = canvas:GetFrameLevel()
  local manager = WorldMapFrame.GetPinFrameLevelsManager and WorldMapFrame:GetPinFrameLevelsManager()
  if manager and manager.GetValidFrameLevel then
    local ok, value = pcall(manager.GetValidFrameLevel, manager, "PIN_FRAME_LEVEL_MAP_EXPLORATION")
    level = ok and value or level
  end
  root:SetFrameLevel(level + 1)

  dotFrame = CreateFrame("Frame", nil, root)
  dotFrame:SetAllPoints(root)
  hoverFrame = CreateFrame("Frame", nil, root)
  hoverFrame:SetAllPoints(root)
  hoverFrame:Hide()
  fadeIn = hoverFrame:CreateAnimationGroup()
  local alpha = fadeIn:CreateAnimation("Alpha")
  alpha:SetFromAlpha(0)
  alpha:SetToAlpha(1)
  alpha:SetDuration(0.12)

  dots = NewPool(function()
    local dot = dotFrame:CreateTexture(nil, "ARTWORK")
    dot:SetTexture(DOT_TEXTURE)
    return dot
  end)
  fills = NewPool(function()
    return hoverFrame:CreateTexture(nil, "ARTWORK")
  end)
  lines = NewPool(function()
    return hoverFrame:CreateLine(nil, "OVERLAY")
  end)

  -- Takes only the right-click. Other buttons go to the map below.
  catcher = CreateFrame("Button", nil, root)
  catcher:RegisterForClicks("RightButtonUp")
  if catcher.SetPassThroughButtons then
    pcall(catcher.SetPassThroughButtons, catcher, "LeftButton", "MiddleButton", "Button4", "Button5")
  end
  catcher:SetScript("OnClick", function(_, button)
    local area = state.hovered
    if button == "RightButton" and area then
      ToggleWaypoint(state.mapID, state.data, area)
      ShowTip(area)
    end
  end)
  catcher:Hide()

  tip = CreateFrame("GameTooltip", "UnchartedTooltip", UIParent, "GameTooltipTemplate")

  local container = WorldMapFrame.ScrollContainer
  local holder = CreateFrame("Frame", nil, container)
  holder:SetAllPoints(container)
  holder:SetFrameLevel(level + 600)
  counter = holder:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  counter:SetPoint("BOTTOMLEFT", holder, "BOTTOMLEFT", 12, 12)
  local font, size = counter:GetFont()
  counter:SetFont(font, size, "OUTLINE")

  root:SetScript("OnUpdate", OnUpdate)
  root:SetScript("OnHide", function()
    if state.hovered then
      SetHovered(nil)
    end
  end)
  WorldMapFrame:HookScript("OnShow", Refresh)
  -- The canvas has no size until the map is laid out.
  for _, method in ipairs({ "OnMapChanged", "OnCanvasSizeChanged" }) do
    if WorldMapFrame[method] then
      hooksecurefunc(WorldMapFrame, method, Refresh)
    end
  end
  Refresh()
end

--------------------------------------------------------------------------------
-- Events and slash command
--------------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("ZONE_CHANGED_NEW_AREA")
events:RegisterEvent("MAP_EXPLORATION_UPDATED")
events:SetScript("OnEvent", function(_, event)
  if event == "PLAYER_LOGIN" then
    UnchartedDB = UnchartedDB or {}
    if WorldMapFrame and WorldMapFrame.GetCanvas and WorldMapFrame.ScrollContainer then
      Build()
    else
      print(TAG .. "this client has no map canvas. The add-on cannot draw.")
    end
  elseif event == "MAP_EXPLORATION_UPDATED" then
    -- The explored list changes a moment after the event.
    C_Timer.After(0.5, function()
      CheckDiscoveries()
      Refresh()
    end)
  else
    local mapID = C_Map.GetBestMapForUnit("player")
    if mapID and Data[mapID] and not known[mapID] then
      known[mapID] = ExploredSet(mapID)
    end
  end
end)

SLASH_UNCHARTED1 = "/uncharted"
SlashCmdList.UNCHARTED = function()
  UnchartedDB.hidden = not UnchartedDB.hidden
  print(TAG .. (UnchartedDB.hidden and "hidden." or "shown."))
  Refresh()
end

-- For tests/geometry_test.lua.
ns.test = { InArea = InArea, NearestOnOutline = NearestOnOutline, WalkRing = WalkRing, AreaColor = AreaColor }
