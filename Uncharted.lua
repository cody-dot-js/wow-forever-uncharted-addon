-- Uncharted: the edges.
--
-- Draws each undiscovered area of the zone on the world map as a dotted
-- outline, one colour for each area. The area under the cursor fills with its
-- map art and gets a solid outline. Shift + right-click sets a TomTom
-- waypoint at the middle of the area.
--
-- The add-on must not compete with the map: a pin under the cursor wins the
-- hover, and each click without Shift goes to the map.
--
-- The game reports only the areas you have discovered. Data.lua has all areas
-- of each zone, so an area that the game does not report is undiscovered.
-- Core.lua has the logic. This file reads the game API and owns the frames.

local ADDON, ns = ...
local Core, Data = ns.Core, ns.Data

local DOT_SIZE = 7 -- map art pixels, with the black ring
local DOT_TEXTURE = "Interface\\AddOns\\" .. ADDON .. "\\dot"
local TAG = "|cff66ccffUncharted|r: "

--------------------------------------------------------------------------------
-- Game state
--------------------------------------------------------------------------------

local function Explored(mapID)
  local ok, textures = pcall(C_MapExplorationInfo.GetExploredMapTextures, mapID)
  return Core.ExploredKeys(ok and textures or nil)
end

-- The name of the area in the language of the client. Data.lua has the
-- English name as the fallback.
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

-- Discovered and total areas of a map. For a zone, its own areas. For a
-- continent or the world, the sum of the zones in it.
local ZONE = 3 -- Enum.UIMapType.Zone
local function Progress(mapID)
  local zone = Data[mapID]
  if zone then
    return #zone - #Core.Undiscovered(zone, Explored(mapID)), #zone
  end
  local found, total = 0, 0
  local ok, children = pcall(C_Map.GetMapChildrenInfo, mapID, ZONE, true)
  if ok and type(children) == "table" then
    for _, child in ipairs(children) do
      zone = type(child) == "table" and Data[child.mapID]
      if zone then
        found = found + #zone - #Core.Undiscovered(zone, Explored(child.mapID))
        total = total + #zone
      end
    end
  end
  return found, total
end

local function Yards(mapID, zone, x1, y1, x2, y2)
  if not C_Map.GetWorldPosFromMapPos then
    return nil
  end
  local _, a = C_Map.GetWorldPosFromMapPos(mapID, CreateVector2D(x1 / zone.w, y1 / zone.h))
  local _, b = C_Map.GetWorldPosFromMapPos(mapID, CreateVector2D(x2 / zone.w, y2 / zone.h))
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
  local waypoint = waypoints[area.id]
  if waypoint and TomTom and TomTom.IsValidWaypoint and not TomTom:IsValidWaypoint(waypoint) then
    waypoints[area.id] = nil
    return false
  end
  return waypoint ~= nil
end

local function RemoveWaypoint(area)
  local waypoint = waypoints[area.id]
  waypoints[area.id] = nil
  if waypoint and TomTom and TomTom.RemoveWaypoint then
    pcall(TomTom.RemoveWaypoint, TomTom, waypoint)
  end
end

local function ToggleWaypoint(mapID, zone, area)
  local x, y = area.cx / zone.w, area.cy / zone.h
  if not (TomTom and TomTom.AddWaypoint) then
    print(TAG .. string.format("%s is at %.1f, %.1f. Install TomTom for waypoints.", AreaName(area), x * 100, y * 100))
  elseif HasWaypoint(area) then
    RemoveWaypoint(area)
  else
    waypoints[area.id] = TomTom:AddWaypoint(mapID, x, y, {
      title = "Discover " .. AreaName(area),
      from = ADDON,
      persistent = false,
    })
  end
end

local known = {} -- map id -> explored keys at the last check

-- Prints a line for each area of the player's zone that became discovered
-- since the last check.
local function AnnounceDiscoveries()
  local mapID = C_Map.GetBestMapForUnit("player")
  local zone = mapID and Data[mapID]
  if not zone then
    return
  end
  local now, before = Explored(mapID), known[mapID]
  known[mapID] = now
  if not before then
    return
  end
  local found, left = Core.Discoveries(zone, before, now)
  for _, area in ipairs(found) do
    RemoveWaypoint(area)
    print(TAG .. Core.DiscoveryText(AreaName(area), left, zone.name))
  end
end

--------------------------------------------------------------------------------
-- Drawing
--------------------------------------------------------------------------------

local root, dotFrame, hoverFrame, fadeIn, counter, zoneLine, catcher, tip
local dots, fills, lines
-- shown: the zone on the map and its undiscovered areas, or nil when there
-- is nothing to draw. hovered: the area under the cursor, or nil. parent:
-- the continent or world map shown and the lines of its zones, or nil.
local view = { dirty = true }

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

local function DrawDots(area, scale)
  local r, g, b = Core.AreaColor(area.hue)
  for _, ring in ipairs(area.rings) do
    Core.WalkRing(ring, Core.DOT_SPACING, function(x, y)
      local dot = dots:Get()
      dot:SetVertexColor(r, g, b, 1)
      dot:SetSize(DOT_SIZE * scale, DOT_SIZE * scale)
      dot:SetPoint("CENTER", dotFrame, "TOPLEFT", x * scale, -y * scale)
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
  local scale = view.shown.scale
  local r, g, b = Core.AreaColor(area.hue)
  for _, tile in ipairs(Core.Tiles(area)) do
    local fill = fills:Get()
    fill:SetTexture(tile.file)
    fill:SetTexCoord(0, tile.u, 0, tile.v)
    fill:SetVertexColor(r, g, b, 0.85)
    fill:SetSize(tile.w * scale, tile.h * scale)
    fill:SetPoint("TOPLEFT", hoverFrame, "TOPLEFT", tile.x * scale, -tile.y * scale)
  end
  for _, ring in ipairs(area.rings) do
    local n = #ring
    local ax, ay = ring[n - 1], ring[n]
    for i = 1, n, 2 do
      local bx, by = ring[i], ring[i + 1]
      local line = lines:Get()
      line:SetColorTexture(r, g, b, 1)
      line:SetThickness(2 * scale)
      line:SetStartPoint("TOPLEFT", hoverFrame, ax * scale, -ay * scale)
      line:SetEndPoint("TOPLEFT", hoverFrame, bx * scale, -by * scale)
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
  local zone, mapID = view.shown.zone, view.shown.mapID
  local r, g, b = Core.AreaColor(area.hue)
  tip:SetOwner(WorldMapFrame, "ANCHOR_CURSOR_RIGHT", 28, 0)
  tip:AddLine(AreaName(area), r, g, b)
  tip:AddLine("Not discovered", 0.7, 0.7, 0.7)
  -- The Bracket add-on is optional. It has the level of each sub-area.
  local level = Bracket and Bracket.AreaText and Bracket.AreaText(area.areas)
  if level then
    tip:AddLine("Level " .. level, 1, 1, 1)
  end
  local position = C_Map.GetPlayerMapPosition(mapID, "player")
  if position then
    local px, py = position:GetXY()
    px, py = px * zone.w, py * zone.h
    if Core.InArea(px, py, area) then
      tip:AddLine("You are at the edge. Go farther in.", 1, 1, 1)
    else
      local ex, ey = Core.NearestOnOutline(px, py, area)
      local yards = Yards(mapID, zone, px, py, ex, ey)
      if yards then
        tip:AddLine(string.format("About %d yd from you", yards), 1, 1, 1)
      end
    end
  end
  if TomTom then
    tip:AddLine(HasWaypoint(area) and "Shift + right-click: remove the waypoint" or "Shift + right-click: set a waypoint", 0.4, 0.8, 1)
  end
  tip:Show()
end

local function SetHovered(area)
  view.hovered = area
  DrawHover(area)
  ShowTip(area)
  if area then
    local scale = view.shown.scale
    catcher:ClearAllPoints()
    catcher:SetPoint("TOPLEFT", root, "TOPLEFT", area.x * scale, -area.y * scale)
    catcher:SetSize(area.w * scale, area.h * scale)
  else
    catcher:Hide()
  end
end

-- Redraws the outlines of the map shown. OnUpdate calls it, so many requests
-- in one frame make one redraw, and a closed map makes none.
local function Redraw()
  dots:ReleaseAll()
  if view.hovered then
    SetHovered(nil)
  end
  view.shown, view.parent = nil, nil
  counter:SetText("")
  zoneLine:SetText("")
  local mapID = WorldMapFrame:GetMapID()
  local zone = mapID and Data[mapID]
  local width = WorldMapFrame:GetCanvas():GetWidth()
  if not mapID or UnchartedDB.hidden or not width or width <= 0 then
    return
  end
  if not zone then
    -- A continent or the world: the total of its zones. A city has none.
    local found, total = Progress(mapID)
    if total > 0 then
      view.parent = { mapID = mapID, lines = {} }
      counter:SetText(Core.CounterText(total - found, total))
    end
    return
  end
  local areas, stale = Core.Undiscovered(zone, Explored(mapID))
  if stale then
    counter:SetText("|cffff5555Uncharted: the map data does not match this game version|r")
    return
  end
  local scale = width / zone.w
  for _, area in ipairs(areas) do
    DrawDots(area, scale)
  end
  view.shown = { mapID = mapID, zone = zone, scale = scale, areas = areas }
  counter:SetText(Core.CounterText(#areas, #zone))
end

local function Refresh()
  view.dirty = true
end

-- Puts the zone line below the game's name of the place at the cursor. The
-- Bracket add-on has its level line there: then the zone line goes below
-- that one. This runs at the first hover, when each add-on has its frames.
local function AnchorZoneLine()
  local above = Bracket and Bracket.HoverLine and Bracket.HoverLine()
  if not above then
    for provider in pairs(type(WorldMapFrame.dataProviders) == "table" and WorldMapFrame.dataProviders or {}) do
      local label = type(provider) == "table" and provider.Label
      if type(label) == "table" and type(label.Name) == "table" and label.Name.GetText then
        above = label.Name
      end
    end
  end
  if above then
    zoneLine:SetPoint("TOP", above, "BOTTOM", 0, -4)
  else
    zoneLine:SetPoint("TOP", zoneLine:GetParent(), "TOP", 0, -80)
  end
end

-- On a continent or the world map, the zone under the cursor gets a line
-- with its numbers, below its name. The numbers of a zone are read one time
-- for each redraw.
local function UpdateParentHover(parent)
  local container = WorldMapFrame.ScrollContainer
  local x, y
  if container:IsMouseOver() then
    x, y = container:GetNormalizedCursorPosition()
  end
  -- A cursor that did not move is on the same zone: no work.
  if x == parent.x and y == parent.y then
    return
  end
  parent.x, parent.y = x, y
  local id
  if x then
    local ok, info = pcall(C_Map.GetMapInfoAtPosition, parent.mapID, x, y)
    if ok and type(info) == "table" and info.mapID ~= parent.mapID then
      id = info.mapID
    end
  end
  if id == parent.hovered then
    return
  end
  parent.hovered = id
  local line = id and parent.lines[id]
  if id and line == nil then
    local found, total = Progress(id)
    line = total > 0 and Core.CounterText(total - found, total) or false
    parent.lines[id] = line
  end
  if line and not view.anchored then
    view.anchored = true
    AnchorZoneLine()
  end
  zoneLine:SetText(line or "")
end

local function OnUpdate()
  if view.dirty then
    view.dirty = false
    Redraw()
  end
  if view.parent then
    UpdateParentHover(view.parent)
  end
  local shown = view.shown
  if not shown then
    return
  end
  local container = WorldMapFrame.ScrollContainer
  local hovered
  -- A pin under the cursor shows the game tooltip. Then the pin wins.
  if container:IsMouseOver() and not GameTooltip:IsShown() then
    local x, y = container:GetNormalizedCursorPosition()
    hovered = Core.AreaAt(shown.areas, x * shown.zone.w, y * shown.zone.h)
  end
  if hovered ~= view.hovered then
    SetHovered(hovered)
  end
  -- The click target is there only while Shift is down. Without Shift, a
  -- right-click goes to the map and zooms out, as usual.
  local catch = view.hovered ~= nil and IsShiftKeyDown()
  if catch ~= catcher:IsShown() then
    if catch then
      catcher:Show()
    else
      catcher:Hide()
    end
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

  -- Takes only the right-click, and only while Shift is down (see OnUpdate).
  -- Other buttons go to the map below.
  catcher = CreateFrame("Button", nil, root)
  catcher:RegisterForClicks("RightButtonUp")
  if catcher.SetPassThroughButtons then
    pcall(catcher.SetPassThroughButtons, catcher, "LeftButton", "MiddleButton", "Button4", "Button5")
  end
  catcher:SetScript("OnClick", function(_, button)
    local area = view.hovered
    if button == "RightButton" and area then
      ToggleWaypoint(view.shown.mapID, view.shown.zone, area)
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
  -- To the right of the map's own button in the top left corner.
  counter:SetPoint("TOPLEFT", holder, "TOPLEFT", 84, -16)
  local font, size = counter:GetFont()
  counter:SetFont(font, size, "OUTLINE")
  counter:SetJustifyH("LEFT")
  -- The game's name of the place at the cursor is at the top centre. A
  -- narrow counter wraps, and stays clear of it on a small map.
  counter:SetWidth(170)
  zoneLine = holder:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  zoneLine:SetFont(font, size, "OUTLINE")

  root:SetScript("OnUpdate", OnUpdate)
  root:SetScript("OnHide", function()
    if view.hovered then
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
    -- Saved variables come from disk: accept only the shape this code uses.
    UnchartedDB = type(UnchartedDB) == "table" and UnchartedDB or {}
    UnchartedDB.hidden = UnchartedDB.hidden == true
    if WorldMapFrame and WorldMapFrame.GetCanvas and WorldMapFrame.ScrollContainer then
      Build()
    else
      print(TAG .. "this client has no map canvas. The add-on cannot draw.")
    end
  elseif event == "MAP_EXPLORATION_UPDATED" then
    -- The explored list changes a moment after the event.
    C_Timer.After(0.5, function()
      AnnounceDiscoveries()
      Refresh()
    end)
  else
    local mapID = C_Map.GetBestMapForUnit("player")
    if mapID and Data[mapID] and not known[mapID] then
      known[mapID] = Explored(mapID)
    end
  end
end)

SLASH_UNCHARTED1 = "/uncharted"
SlashCmdList.UNCHARTED = function()
  UnchartedDB.hidden = not UnchartedDB.hidden
  print(TAG .. (UnchartedDB.hidden and "hidden." or "shown."))
  Refresh()
end
