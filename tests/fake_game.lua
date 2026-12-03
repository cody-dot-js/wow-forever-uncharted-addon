-- A small fake of the WoW API, enough to run the add-on outside the game.
-- It is the edge of the test: it records what a player would see (text,
-- shown textures, tooltip lines, chat lines, waypoints) and lets a test set
-- what the game would report (map, discovered areas, cursor, player position).
--
-- Strict globals are on while the add-on runs: a read or a write of a global
-- that the fake does not define is an error. This catches a leaked local and
-- a wrong API name on each path the tests run.

local Fake = {}

local function NewWidget(kind, name, parent)
  local widget = { kind = kind, name = name, parent = parent, shown = true, scripts = {}, lines = {} }
  local methods = {}
  function methods:Show() self.shown = true end
  function methods:Hide()
    self.shown = false
    if self.kind == "GameTooltip" then self.lines = {} end
  end
  function methods:IsShown() return self.shown end
  function methods:SetScript(event, fn) self.scripts[event] = fn end
  function methods:HookScript(event, fn) self.scripts[event] = fn end
  function methods:SetText(text) self.text = text end
  function methods:GetText() return self.text end
  function methods:SetTexture(texture) self.texture = texture end
  function methods:SetAlpha(alpha) self.alpha = alpha end
  function methods:GetFont() return "font", 12 end
  function methods:GetWidth() return self.width or 0 end
  function methods:GetParent() return self.parent end
  function methods:GetFrameLevel() return 1 end
  function methods:SetOwner() self.lines = {} end
  function methods:AddLine(text) self.lines[#self.lines + 1] = text end
  local function Child(childKind)
    return function(self)
      local child = NewWidget(childKind, nil, self)
      Fake.widgets[#Fake.widgets + 1] = child
      return child
    end
  end
  methods.CreateTexture = Child("Texture")
  methods.CreateLine = Child("Line")
  methods.CreateFontString = Child("FontString")
  methods.CreateAnimationGroup = Child("AnimationGroup")
  methods.CreateAnimation = Child("Animation")
  -- Layout and style calls have no result that a test reads.
  return setmetatable(widget, { __index = function(_, key)
    return methods[key] or function() end
  end })
end

--- Installs the fake API as globals. `zoneWidth` is the canvas width.
function Fake.Install(options)
  Fake.widgets, Fake.chat, Fake.waypoints = {}, {}, {}
  Fake.mapID, Fake.playerMapID = options.mapID, options.mapID
  Fake.explored = {}       -- map id -> list, as the game reports it
  Fake.cursor = nil        -- { x, y } normalized, or nil when off the map
  Fake.player = nil        -- { x, y } normalized
  Fake.shift = false       -- the Shift key is down
  Fake.pinTooltip = false  -- the cursor is on a map pin, which shows the game tooltip
  Fake.events = nil
  Fake.children = {}       -- map id -> list of { mapID, name }: the zones in a continent
  Fake.zoneAtCursor = nil  -- { mapID, name }: the zone under the cursor on a continent map
  Fake.hitTests = 0        -- calls of C_Map.GetMapInfoAtPosition

  local canvas = NewWidget("Frame")
  canvas.width = options.canvasWidth
  local container = NewWidget("Frame")
  function container:IsMouseOver() return Fake.cursor ~= nil end
  function container:GetNormalizedCursorPosition() return Fake.cursor[1], Fake.cursor[2] end

  local map = NewWidget("Frame")
  map.ScrollContainer = container
  function map:GetCanvas() return canvas end
  function map:GetMapID() return Fake.mapID end
  function map:OnMapChanged() end
  function map:OnCanvasSizeChanged() end

  local globals = {
    WorldMapFrame = map,
    UIParent = NewWidget("Frame"),
    GameTooltip = { IsShown = function() return Fake.pinTooltip end },
    IsShiftKeyDown = function() return Fake.shift end,
    SlashCmdList = {},
    CreateFrame = function(kind, name, parent)
      local frame = NewWidget(kind, name, parent)
      Fake.widgets[#Fake.widgets + 1] = frame
      return frame
    end,
    hooksecurefunc = function(object, method, hook)
      local original = object[method]
      object[method] = function(...)
        original(...)
        hook(...)
      end
    end,
    CreateVector2D = function(x, y)
      return { GetXY = function() return x, y end }
    end,
    C_Timer = { After = function(_, fn) fn() end },
    C_MapExplorationInfo = {
      GetExploredMapTextures = function(mapID) return Fake.explored[mapID] end,
    },
    C_Map = {
      GetBestMapForUnit = function() return Fake.playerMapID end,
      GetMapChildrenInfo = function(mapID) return Fake.children[mapID] end,
      GetMapInfoAtPosition = function()
        Fake.hitTests = Fake.hitTests + 1
        return Fake.zoneAtCursor
      end,
      GetAreaInfo = function() return nil end, -- the data name is the fallback
      GetPlayerMapPosition = function()
        local p = Fake.player
        return p and { GetXY = function() return p[1], p[2] end } or nil
      end,
      -- One normalized unit is 1000 yards on each axis.
      GetWorldPosFromMapPos = function(_, v)
        local x, y = v:GetXY()
        return 0, { GetXY = function() return x * 1000, y * 1000 end }
      end,
    },
    print = function(text) Fake.chat[#Fake.chat + 1] = text end,
  }
  if options.tomtom then
    globals.TomTom = {
      AddWaypoint = function(_, mapID, x, y, opts)
        local waypoint = { mapID = mapID, x = x, y = y, title = opts.title }
        Fake.waypoints[#Fake.waypoints + 1] = waypoint
        return waypoint
      end,
      RemoveWaypoint = function(_, waypoint)
        for i, w in ipairs(Fake.waypoints) do
          if w == waypoint then table.remove(Fake.waypoints, i) end
        end
      end,
    }
  end
  if options.bracket then
    -- The Bracket add-on: the text is the area IDs it got.
    globals.Bracket = { AreaText = function(ids) return ids[1] and table.concat(ids, "+") or nil end }
  end
  for key, value in pairs(globals) do
    rawset(_G, key, value)
  end

  -- Globals the add-on can read as nil, and globals it can create.
  local optional = { TomTom = true, Bracket = true, UnchartedDB = true }
  local writable = { UnchartedDB = true, SLASH_UNCHARTED1 = true }
  setmetatable(_G, {
    __index = function(_, key)
      if optional[key] then return nil end
      error("read of an undefined global: " .. tostring(key), 2)
    end,
    __newindex = function(t, key, value)
      if not writable[key] then
        error("write of an unexpected global: " .. tostring(key), 2)
      end
      rawset(t, key, value)
    end,
  })
end

--- Removes the strict mode and the add-on globals, for the next test file.
function Fake.Uninstall()
  setmetatable(_G, nil)
  for _, key in ipairs({ "UnchartedDB", "SLASH_UNCHARTED1", "TomTom", "Bracket" }) do
    rawset(_G, key, nil)
  end
  print = Fake.realPrint
end
Fake.realPrint = print

--- Sends a game event to each frame that has an OnEvent script.
function Fake.Event(event)
  for _, widget in ipairs(Fake.widgets) do
    if widget.scripts.OnEvent then widget.scripts.OnEvent(widget, event) end
  end
end

--- Runs one frame: each OnUpdate script.
function Fake.Frame()
  for _, widget in ipairs(Fake.widgets) do
    if widget.scripts.OnUpdate then widget.scripts.OnUpdate(widget, 0.016) end
  end
end

function Fake.Find(kind)
  local found = {}
  for _, widget in ipairs(Fake.widgets) do
    if widget.kind == kind then found[#found + 1] = widget end
  end
  return found
end

--- The number of shown textures with the given texture path suffix.
function Fake.ShownTextures(suffix)
  local count = 0
  for _, widget in ipairs(Fake.Find("Texture")) do
    if widget.shown and type(widget.texture) == "string" and widget.texture:sub(-#suffix) == suffix then
      count = count + 1
    end
  end
  return count
end

return Fake
