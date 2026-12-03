-- Runs the full add-on on a fake game API and checks what a player sees:
-- the counter, the dots, the tooltip, the waypoint, and the chat line.

local H = dofile("tests/helpers.lua")
local Fake = dofile("tests/fake_game.lua")
local eq = H.eq

local HINTERLANDS = 1425

local ok, message = xpcall(function()
  Fake.Install({ mapID = HINTERLANDS, canvasWidth = 1002, tomtom = true })
  local ns = H.Load(H.TocFiles())
  local Core, zone = ns.Core, ns.Data[HINTERLANDS]

  local function Report(count)
    local list = {}
    for i = 1, count do
      local area = zone[i]
      list[i] = { offsetX = area.x, offsetY = area.y, textureWidth = area.w, textureHeight = area.h }
    end
    Fake.explored[HINTERLANDS] = list
  end
  local function Counter() return Fake.Find("FontString")[1].text end
  local function Tooltip() return Fake.Find("GameTooltip")[1] end
  local function Catcher() return Fake.Find("Button")[1] end
  local function ExpectedDots(from)
    local count = 0
    for i = from, #zone do
      for _, ring in ipairs(zone[i].rings) do
        Core.WalkRing(ring, Core.DOT_SPACING, function() count = count + 1 end)
      end
    end
    return count
  end
  local function HoverCentre(area)
    Fake.cursor = { area.cx / zone.w, area.cy / zone.h }
    Fake.Frame()
  end

  -- Login with 5 of 14 areas discovered.
  Report(5)
  Fake.Event("PLAYER_LOGIN")
  Fake.Event("PLAYER_ENTERING_WORLD")
  Fake.Frame()
  eq(Counter(), "5 / 14 areas discovered (35%)", "the counter after login")
  eq(Fake.ShownTextures("\\dot"), ExpectedDots(6), "dots for the 9 undiscovered areas only")
  eq(Tooltip().shown and #Tooltip().lines or 0, 0, "no tooltip while the cursor is off the map")

  -- Hover an undiscovered area.
  local target = zone[6]
  Fake.player = { 0, 0 }
  HoverCentre(target)
  eq(Tooltip().lines[1], target.name, "the tooltip names the hovered area")
  eq(Tooltip().lines[2], "Not discovered", "the tooltip gives the state")
  assert(Tooltip().lines[3]:match("^About %d+ yd from you$"), "the tooltip gives the distance, got: " .. tostring(Tooltip().lines[3]))
  eq(Tooltip().lines[4], "Shift + right-click: set a waypoint", "the tooltip gives the waypoint hint")

  -- The add-on does not compete with the map. Without Shift there is no
  -- click target, so a right-click goes to the map.
  eq(Catcher().shown, false, "no click target without Shift")
  Fake.shift = true
  Fake.Frame()
  eq(Catcher().shown, true, "the click target shows while Shift is down")
  Fake.shift = false
  Fake.Frame()
  eq(Catcher().shown, false, "the click target goes away when Shift is up")

  -- A pin under the cursor wins the hover.
  Fake.pinTooltip = true
  Fake.Frame()
  eq(#Tooltip().lines, 0, "no area tooltip while a pin shows its tooltip")
  Fake.shift = true
  Fake.Frame()
  eq(Catcher().shown, false, "no click target while a pin shows its tooltip")
  Fake.pinTooltip = false
  Fake.Frame()
  eq(Tooltip().lines[1], target.name, "the area tooltip comes back when the pin tooltip goes")

  -- A discovered area does not hover.
  HoverCentre(zone[1])
  eq(Catcher().shown, false, "a discovered area has no click target")
  eq(#Tooltip().lines, 0, "a discovered area has no tooltip")

  -- Shift + right-click sets a waypoint at the centre. A second one removes it.
  HoverCentre(target)
  Catcher().scripts.OnClick(Catcher(), "RightButton")
  eq(#Fake.waypoints, 1, "a right-click sets one waypoint")
  eq(Fake.waypoints[1].mapID, HINTERLANDS, "the waypoint is on the zone map")
  H.near(Fake.waypoints[1].x, target.cx / zone.w, "the waypoint x is the area centre, normalized")
  H.near(Fake.waypoints[1].y, target.cy / zone.h, "the waypoint y is the area centre, normalized")
  eq(Fake.waypoints[1].title, "Discover " .. target.name, "the waypoint title")
  eq(Tooltip().lines[4], "Shift + right-click: remove the waypoint", "the hint changes after the waypoint is set")
  Catcher().scripts.OnClick(Catcher(), "LeftButton")
  eq(#Fake.waypoints, 1, "a left-click does nothing")
  Catcher().scripts.OnClick(Catcher(), "RightButton")
  eq(#Fake.waypoints, 0, "a second right-click removes the waypoint")

  -- Discover the area: chat line, waypoint removed, counter and dots updated.
  Catcher().scripts.OnClick(Catcher(), "RightButton")
  Report(6)
  Fake.Event("MAP_EXPLORATION_UPDATED")
  assert(Fake.chat[#Fake.chat]:find(target.name .. " discovered. 8 left in The Hinterlands.", 1, true),
    "the chat line for a discovery, got: " .. tostring(Fake.chat[#Fake.chat]))
  eq(#Fake.waypoints, 0, "a discovery removes the waypoint of the area")
  Fake.cursor = nil
  Fake.Frame()
  eq(Counter(), "6 / 14 areas discovered (42%)", "the counter after a discovery")
  eq(Fake.ShownTextures("\\dot"), ExpectedDots(7), "the dots of the discovered area are gone")

  -- /uncharted hides and shows.
  SlashCmdList.UNCHARTED()
  Fake.Frame()
  eq(Fake.ShownTextures("\\dot"), 0, "/uncharted hides the dots")
  eq(Counter(), "", "/uncharted hides the counter")
  SlashCmdList.UNCHARTED()
  Fake.Frame()
  eq(Fake.ShownTextures("\\dot"), ExpectedDots(7), "/uncharted shows the dots again")

  -- The zone is complete.
  Report(14)
  Fake.Event("MAP_EXPLORATION_UPDATED")
  Fake.Frame()
  assert(Counter():find("All 14 areas discovered (100%)", 1, true), "the counter for a complete zone")
  eq(Fake.ShownTextures("\\dot"), 0, "a complete zone has no dots")
  assert(Fake.chat[#Fake.chat]:find("The Hinterlands is complete!", 1, true), "the chat line for the last discovery")

  -- The game reports areas that the data does not have: say so, draw nothing.
  Fake.explored[HINTERLANDS] = { { offsetX = 1, offsetY = 2, textureWidth = 3, textureHeight = 4 } }
  WorldMapFrame:OnMapChanged()
  Fake.Frame()
  assert(Counter():find("does not match this game version", 1, true), "stale data gives a warning")
  eq(Fake.ShownTextures("\\dot"), 0, "stale data draws no outlines")

  -- A map with no areas (a city).
  Fake.mapID = 1453
  WorldMapFrame:OnMapChanged()
  Fake.Frame()
  eq(Counter(), "", "a city has no counter")
  eq(Fake.ShownTextures("\\dot"), 0, "a city has no dots")

  -- A continent: the counter is the total of its zones. Hover a zone to
  -- see its numbers on a second line.
  local EASTERN_KINGDOMS, HILLSBRAD, STORMWIND = 1415, 1424, 1453
  local hillsbrad = ns.Data[HILLSBRAD]
  Report(7)
  Fake.explored[HILLSBRAD] = { { offsetX = hillsbrad[1].x, offsetY = hillsbrad[1].y, textureWidth = hillsbrad[1].w, textureHeight = hillsbrad[1].h } }
  Fake.children[EASTERN_KINGDOMS] = {
    { mapID = HINTERLANDS, name = "The Hinterlands" },
    { mapID = HILLSBRAD, name = "Hillsbrad Foothills" },
    { mapID = STORMWIND, name = "Stormwind City" },
  }
  Fake.mapID = EASTERN_KINGDOMS
  WorldMapFrame:OnMapChanged()
  Fake.Frame()
  local total = 14 + #hillsbrad
  local continent = string.format("8 / %d areas discovered (%d%%)", total, math.floor(8 / total * 100))
  eq(Counter(), continent, "a continent shows the total of its zones")
  eq(Fake.ShownTextures("\\dot"), 0, "a continent has no dots")
  Fake.cursor = { 0.5, 0.5 }
  Fake.zoneAtCursor = { mapID = HINTERLANDS, name = "The Hinterlands" }
  Fake.Frame()
  local function ZoneLine() return Fake.Find("FontString")[2].text end
  eq(ZoneLine(), "7 / 14 areas discovered (50%)", "a hovered zone shows its numbers")
  eq(Counter(), continent, "the continent counter stays")
  local tests = Fake.hitTests
  Fake.Frame()
  eq(Fake.hitTests, tests, "a cursor that did not move makes no zone lookup")
  Fake.cursor, Fake.zoneAtCursor = { 0.6, 0.5 }, { mapID = STORMWIND, name = "Stormwind City" }
  Fake.Frame()
  eq(ZoneLine(), "", "a hovered city has no line")
  Fake.cursor, Fake.zoneAtCursor = { 0.7, 0.5 }, { mapID = HILLSBRAD, name = "Hillsbrad Foothills" }
  Fake.Frame()
  assert(ZoneLine():find("^1 / " .. #hillsbrad .. " areas discovered"), "the line follows the cursor to the next zone")
  Fake.cursor, Fake.zoneAtCursor = nil, nil
  Fake.Frame()
  eq(ZoneLine(), "", "the line goes away when the cursor leaves the map")
  Fake.cursor, Fake.zoneAtCursor = { 0.5, 0.5 }, { mapID = HILLSBRAD, name = "Hillsbrad Foothills" }
  Fake.Frame()
  SlashCmdList.UNCHARTED()
  Fake.Frame()
  eq(Counter(), "", "/uncharted hides the continent counter")
  eq(ZoneLine(), "", "/uncharted hides the zone line")
  Fake.cursor, Fake.zoneAtCursor = nil, nil
  SlashCmdList.UNCHARTED()

  -- A new character: nothing discovered, and the game API fails.
  Fake.mapID = HINTERLANDS
  Fake.explored[HINTERLANDS] = nil
  WorldMapFrame:OnMapChanged()
  Fake.Frame()
  eq(Counter(), "0 / 14 areas discovered (0%)", "nothing reported shows each area")
  C_MapExplorationInfo.GetExploredMapTextures = function() error("game error") end
  WorldMapFrame:OnMapChanged()
  Fake.Frame()
  eq(Counter(), "0 / 14 areas discovered (0%)", "an error from the game API does not stop the add-on")
end, debug.traceback)

Fake.Uninstall()
if not ok then
  error(message, 0)
end

-- With the Bracket add-on, the tooltip gives the level of the area.
ok, message = xpcall(function()
  Fake.Install({ mapID = HINTERLANDS, canvasWidth = 1002, tomtom = false, bracket = true })
  local ns = H.Load(H.TocFiles())
  local zone = ns.Data[HINTERLANDS]
  Fake.Event("PLAYER_LOGIN")
  Fake.Frame()
  Fake.cursor = { zone[1].cx / zone.w, zone[1].cy / zone.h }
  Fake.Frame()
  local tooltip = Fake.Find("GameTooltip")[1]
  eq(tooltip.lines[2], "Not discovered", "the tooltip gives the state")
  eq(tooltip.lines[3], "Level " .. table.concat(zone[1].areas, "+"), "the tooltip gives the level from Bracket, for the IDs of the area")
  eq(#tooltip.lines, 3, "lines of the tooltip")
end, debug.traceback)

Fake.Uninstall()
if not ok then
  error(message, 0)
end

-- Without TomTom, a right-click prints the coordinates.
ok, message = xpcall(function()
  Fake.Install({ mapID = HINTERLANDS, canvasWidth = 1002, tomtom = false })
  local ns = H.Load(H.TocFiles())
  local zone = ns.Data[HINTERLANDS]
  Fake.Event("PLAYER_LOGIN")
  Fake.Frame()
  Fake.cursor = { zone[1].cx / zone.w, zone[1].cy / zone.h }
  Fake.shift = true
  Fake.Frame()
  local tooltip, catcher = Fake.Find("GameTooltip")[1], Fake.Find("Button")[1]
  eq(#tooltip.lines, 2, "no waypoint hint without TomTom")
  catcher.scripts.OnClick(catcher, "RightButton")
  assert(Fake.chat[#Fake.chat]:find("Install TomTom for waypoints", 1, true), "the chat line without TomTom")

  -- Saved variables with a wrong shape do not break the login.
  Fake.Uninstall()
  Fake.Install({ mapID = HINTERLANDS, canvasWidth = 1002, tomtom = false })
  rawset(_G, "UnchartedDB", "corrupt")
  H.Load(H.TocFiles())
  Fake.Event("PLAYER_LOGIN")
  Fake.Frame()
  eq(type(UnchartedDB), "table", "corrupt saved variables are replaced")
  eq(UnchartedDB.hidden, false, "the default is shown")
end, debug.traceback)

Fake.Uninstall()
if not ok then
  error(message, 0)
end
