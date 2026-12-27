local maximizeApps = {
  Blob = true,
  Notion = true,
  Dia = true,
  Whiteboard = true,
  ["Grok Build"] = true
}

local configPath = os.getenv("HOME") .. "/Library/Application Support/Auto Manage Applications/config.json"
local maxMinutes = 1.7976931348623157e308 / 60

local function validMinutes(minutes)
  return type(minutes) == "number" and minutes > 0 and minutes <= maxMinutes
end

local function validTimedRule(rule)
  return type(rule) == "table" and type(rule.enabled) == "boolean" and validMinutes(rule.minutes)
end

local function validSettings(settings)
  if type(settings) ~= "table" then return false end

  local maximize = settings.maximize
  if maximize ~= nil and (type(maximize) ~= "table" or type(maximize.enabled) ~= "boolean") then
    return false
  end

  if settings.quit ~= nil or settings.minimize ~= nil or settings.open ~= nil then
    return settings.mode == nil and settings.minutes == nil
      and validTimedRule(settings.quit) and validTimedRule(settings.minimize)
      and validTimedRule(settings.open) and not (settings.quit.enabled and settings.open.enabled)
  end

  local mode = settings.mode
  return (mode == "none" or mode == "quit" or mode == "minimize" or mode == "open")
    and validMinutes(settings.minutes)
end

local function readApps()
  local file, _, code = io.open(configPath, "rb")
  if not file then
    if code == 2 then return {} end
    return nil
  end

  local contents = file:read("*a")
  file:close()
  if not contents then return nil end

  local unquoted = contents:gsub("\\.", ""):gsub('"[^"]*"', '""')
  if unquoted:find("[", 1, true) or unquoted:find("%f[%a]null%f[%A]") then return nil end

  local ok, config = pcall(hs.json.decode, contents)
  if not ok or type(config) ~= "table" or type(config.apps) ~= "table" then return nil end

  for bundleID, settings in pairs(config.apps) do
    if type(bundleID) ~= "string" or bundleID == "" or not validSettings(settings) then return nil end
  end
  return config.apps
end

local function shouldMaximize(win)
  local app = win:application()
  if not app then return false end

  local apps = readApps()
  if not apps then return false end

  local settings = apps[app:bundleID()]
  if settings and settings.maximize then return settings.maximize.enabled end
  return maximizeApps[app:name()] == true
end

local windowFilter = hs.window.filter.new(true)

windowFilter:subscribe(hs.window.filter.windowCreated, function(win)
  if not win or not win:isStandard() or win:isFullScreen() then
    return
  end

  local id = win:id()
  if not id or not shouldMaximize(win) then return end

  -- Resolve it again after layout settles in case the window was closed.
  hs.timer.doAfter(0.3, function()
    local current = hs.window.get(id)
    if current and current:isStandard() and current:isVisible()
        and not current:isFullScreen() and current:screen() and shouldMaximize(current) then
      current:maximize()
    end
  end)
end, true) -- Also process matching windows already open when the module loads.

return windowFilter
