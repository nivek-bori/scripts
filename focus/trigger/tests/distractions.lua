-- Run from the repository root: lua trigger/tests/distractions.lua
-- Loads trigger/distractions.lua for real, with fake frontmost app, AppleScript, inspect and print.
-- Nothing here touches a browser.

local function check(condition, message)
  if not condition then error(message, 2) end
end

-- Deterministic serializer standing in for hs.inspect (sorted keys).
local function inspect(value)
  if type(value) == "string" then return string.format("%q", value) end
  if type(value) ~= "table" then return tostring(value) end
  local keys = {}
  for key in pairs(value) do keys[#keys + 1] = key end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  local parts = {}
  for _, key in ipairs(keys) do
    parts[#parts + 1] = tostring(key) .. " = " .. inspect(value[key])
  end
  return "{" .. table.concat(parts, ", ") .. "}"
end

local function app(bundleID, pid, name)
  return {
    bundleID = function() return bundleID end,
    pid = function() return pid end,
    name = function() return name end,
  }
end

local DIA = app("company.thebrowser.dia", 12, "Dia")
local SAFARI = app("com.apple.Safari", 13, "Safari")
local OTHER = app("com.example.notes", 55, "Notes")

local YOUTUBE = { domain = "youtube.com" }
local GITHUB = { domain = "github.com" }
local KEEP = { domain = "example.com", closeTab = false }
local rules = { YOUTUBE, GITHUB, KEEP }

-- Per-case state, reset before every case.
local frontApp, state, printed, scripts, logs, appGets, D

local function resetState()
  frontApp = DIA
  state = {
    diaURL = "https://www.youtube.com/watch?v=1",
    diaTabID = "t1",
    diaError = nil,
    safariURL = "https://www.youtube.com/",
    safariError = nil,
    tabs = {},
    closeCount = 1,
    profileOk = true,       -- the profile-2 script ran
    profileFocused = true,  -- Dia has a 2nd profile
    during = nil, -- run inside a read, to change the frontmost app mid-read
  }
  printed, scripts, logs, appGets = {}, {}, {}, 0
end

-- Recognises each script the module sends by a fragment of its text.
local function applescript(script)
  scripts[#scripts + 1] = script
  if script:find("focus profile 2", 1, true) then
    if not state.profileOk then return false, nil, { OSAScriptErrorNumberKey = -1743 } end
    return true, state.profileFocused
  elseif script:find("return {u, id of selectedTab}", 1, true) then
    if state.during then state.during() end
    if state.diaError then return false, nil, state.diaError end
    return true, { state.diaURL, state.diaTabID }
  elseif script:find("set u to URL of current tab", 1, true) then
    if state.during then state.during() end
    if state.safariError then return false, nil, state.safariError end
    return true, state.safariURL
  elseif script:find("set foundTabs", 1, true) then
    return true, state.tabs
  elseif script:find("set closedCount", 1, true) then
    return true, state.closeCount
  elseif script:find("about:blank", 1, true) then
    return true
  end
  error("unexpected AppleScript: " .. script:sub(1, 80))
end

local hs = {
  inspect = inspect,
  application = {
    frontmostApplication = function() return frontApp end,
    get = function() appGets = appGets + 1; return nil end, -- Blob is never looked for
  },
  osascript = { applescript = applescript },
}

local env = setmetatable({
  hs = hs,
  print = function(...) printed[#printed + 1] = table.concat({ ... }, " ") end,
}, { __index = _G })

local factory = assert(loadfile("trigger/distractions.lua", "t", env))()

local function log(fmt, ...) logs[#logs + 1] = string.format(fmt, ...) end

local function case(name, fn)
  resetState()
  D = factory(rules, log) -- a fresh module each case: it keeps read state between looks
  local ok, err = pcall(fn)
  if not ok then error(name .. ": " .. tostring(err), 0) end
  check(appGets == 0, name .. ": hs.application.get must never be called")
end

local function closeScript()
  for _, script in ipairs(scripts) do
    if script:find("set closedCount", 1, true) then return script end
  end
end

local function scriptWith(text)
  for _, script in ipairs(scripts) do
    if script:find(text, 1, true) then return script end
  end
end

local function indexOf(text)
  for index, script in ipairs(scripts) do
    if script:find(text, 1, true) then return index end
  end
end

-- Rules and hosts

case("hostOf: plain domain, subdomain, port and query stripped", function()
  check(D.hostOf("https://youtube.com/") == "youtube.com", "plain domain")
  check(D.hostOf("https://www.youtube.com/watch?v=1") == "www.youtube.com", "subdomain")
  check(D.hostOf("https://youtube.com:8443/x") == "youtube.com", "port stripped")
  check(D.hostOf("https://youtube.com?v=1") == "youtube.com", "query stripped")
  check(D.hostOf("about:blank") == nil, "about:blank has no host")
  check(D.hostOf("") == nil, "empty url has no host")
  check(D.hostOf(nil) == nil, "nil url has no host")
end)

case("asString quotes backslashes and double quotes", function()
  local got = D.asString('a"b\\c')
  check(got == '"a\\"b\\\\c"', "asString gave " .. got)
end)

case("matches: exact and subdomain match; lookalike and suffix trick do not", function()
  check(D.matches("github.com", "github.com"), "exact")
  check(D.matches("gist.github.com", "github.com"), "subdomain")
  check(not D.matches("notgithub.com", "github.com"), "lookalike")
  check(not D.matches("github.com.evil.com", "github.com"), "suffix trick")
end)

case("findRule returns the rule table for each rule's domain", function()
  check(D.findRule("youtube.com") == YOUTUBE, "youtube.com")
  check(D.findRule("m.youtube.com") == YOUTUBE, "subdomain of youtube.com")
  check(D.findRule("github.com") == GITHUB, "github.com")
  check(D.findRule("example.com") == KEEP, "example.com")
  check(D.findRule("notgithub.com") == nil, "lookalike has no rule")
  check(D.findRule("news.example.org") == nil, "unlisted host has no rule")
end)

case("look: an upper-case host with a trailing dot still matches", function()
  state.diaURL = "https://WWW.YouTube.com./watch?v=1"
  local sighting, status = D.look()
  check(status == "distraction", "status " .. tostring(status))
  check(sighting.rule == YOUTUBE, "rule found")
  check(sighting.host == "www.youtube.com", "host lower-cased, dot removed: " .. tostring(sighting.host))
end)

-- look()

case("look: another app in front is clear and reads nothing", function()
  frontApp = SAFARI
  local sighting, status = D.look()
  check(sighting == nil and status == "clear", "status " .. tostring(status))
  check(#scripts == 0, "no AppleScript while Safari is in front")
end)

case("look: a listed tab is a distraction sighting", function()
  local sighting, status = D.look()
  check(status == "distraction", "status " .. tostring(status))
  check(sighting.rule == YOUTUBE, "rule")
  check(sighting.url == "https://www.youtube.com/watch?v=1", "url")
  check(sighting.host == "www.youtube.com", "host")
  check(sighting.tabID == "t1", "tabID")
  check(sighting.browser == "dia", "browser")
  check(sighting.pid == 12, "pid is Dia's")
  check(logs[1] == "active tab: www.youtube.com (https://www.youtube.com/watch?v=1)", "tab logged: " .. tostring(logs[1]))
end)

case("look: an unlisted tab is clear", function()
  state.diaURL = "https://news.example.org/story"
  local sighting, status = D.look()
  check(sighting == nil and status == "clear", "status " .. tostring(status))
end)

case("look: a non-web URL such as about:blank is clear", function()
  state.diaURL = "about:blank"
  local sighting, status = D.look()
  check(sighting == nil and status == "clear", "status " .. tostring(status))
end)

case("look: an AppleEvent timeout (-1712) is unconfirmed", function()
  state.diaError = { OSAScriptErrorNumberKey = -1712 }
  local sighting, status = D.look()
  check(sighting == nil and status == "unconfirmed", "status " .. tostring(status))
end)

case("look: another read error is clear and is printed once per distinct error", function()
  state.diaError = { OSAScriptErrorNumberKey = -600 }
  local _, first = D.look()
  local _, second = D.look()
  check(first == "clear" and second == "clear", "statuses " .. tostring(first) .. ", " .. tostring(second))
  check(#printed == 1, "printed once for two identical errors, got " .. #printed)
  check(printed[1] == "[focus] could not read Dia's active tab: {OSAScriptErrorNumberKey = -600}",
    "print text: " .. tostring(printed[1]))
  state.diaError = { OSAScriptErrorNumberKey = -10000 }
  D.look()
  check(#printed == 2, "a different error is printed again")
end)

case("look: the frontmost app changing mid-read is clear", function()
  state.during = function() frontApp = OTHER end
  local sighting, status = D.look()
  check(sighting == nil and status == "clear", "status " .. tostring(status))
end)

-- lookAt()

case("lookAt: a listed Dia tab is a dia sighting", function()
  local sighting, status = D.lookAt(DIA)
  check(status == "distraction", "status " .. tostring(status))
  check(sighting.browser == "dia" and sighting.pid == 12, "browser and pid")
  check(sighting.tabID == "t1" and sighting.host == "www.youtube.com", "tab and host")
end)

case("lookAt: a listed Safari tab is a safari sighting", function()
  frontApp = SAFARI
  local sighting, status = D.lookAt(SAFARI)
  check(status == "distraction", "status " .. tostring(status))
  check(sighting.browser == "safari", "browser is safari")
  check(sighting.pid == 13, "pid is Safari's")
  check(sighting.url == "https://www.youtube.com/" and sighting.rule == YOUTUBE, "url and rule")
end)

case("lookAt: an unlisted Safari tab is clear", function()
  frontApp = SAFARI
  state.safariURL = "https://news.example.org/"
  local sighting, status = D.lookAt(SAFARI)
  check(sighting == nil and status == "clear", "status " .. tostring(status))
end)

case("lookAt: another app is clear and never runs AppleScript", function()
  frontApp = OTHER
  local sighting, status = D.lookAt(OTHER)
  check(sighting == nil and status == "clear", "status " .. tostring(status))
  check(#scripts == 0, "no AppleScript for another app")
  local nothing, status2 = D.lookAt(nil)
  check(nothing == nil and status2 == "clear", "nil app is clear")
end)

case("lookAt: a failed Dia read is unconfirmed", function()
  state.diaError = { OSAScriptErrorNumberKey = -1712 }
  local sighting, status = D.lookAt(DIA)
  check(sighting == nil and status == "unconfirmed", "status " .. tostring(status))
end)

case("lookAt: a failed Safari read is unconfirmed", function()
  frontApp = SAFARI
  state.safariError = { OSAScriptErrorNumberKey = -1712 }
  local sighting, status = D.lookAt(SAFARI)
  check(sighting == nil and status == "unconfirmed", "status " .. tostring(status))
end)

case("lookAt: the app changing mid-read is clear, for Dia and for Safari", function()
  state.during = function() frontApp = OTHER end
  local _, dia = D.lookAt(DIA)
  check(dia == "clear", "Dia status " .. tostring(dia))
  frontApp = SAFARI
  state.during = function() frontApp = OTHER end
  local _, safari = D.lookAt(SAFARI)
  check(safari == "clear", "Safari status " .. tostring(safari))
end)

-- Removing tabs

case("closeAllDiaTabs closes only listed tabs and honours closeTab = false", function()
  state.tabs = {
    { "w1", 0, "t1", "https://www.youtube.com/a" },   -- listed
    { "w1", 1, "t2", "https://example.com/" },         -- closeTab = false
    { "w2", 0, "t3", "https://news.example.org/" },    -- not listed
    { "w2", 2, "t4", "https://github.com/x" },         -- listed, another profile
  }
  state.closeCount = 2
  check(D.closeAllDiaTabs() == true, "true when tabs closed")
  local close = closeScript()
  check(close, "a close script was sent")
  check(close:find('{"w1", 0, "t1", "https://www.youtube.com/a"}', 1, true), "youtube tab targeted")
  check(close:find('{"w2", 2, "t4", "https://github.com/x"}', 1, true), "github tab targeted in profile 2")
  check(not close:find('"t2"', 1, true), "closeTab = false tab not targeted")
  check(not close:find('"t3"', 1, true), "unlisted tab not targeted")
  check(not close:find("news.example", 1, true), "unlisted URL not in close script")
  check(not close:find("example.com", 1, true), "closeTab = false URL not in close script")
end)

case("closeAllDiaTabs returns false and sends no close when nothing is listed", function()
  state.tabs = { { "w1", 0, "t3", "https://news.example.org/" } }
  check(D.closeAllDiaTabs() == false, "false with no listed tab")
  check(closeScript() == nil, "no close script sent")
end)

case("closeAllDiaTabs returns false when only closeTab = false matches", function()
  state.tabs = { { "w1", 1, "t2", "https://example.com/" } }
  check(D.closeAllDiaTabs() == false, "false when the only match is skipped")
  check(closeScript() == nil, "no close script sent")
end)

case("remove: nil is false", function()
  check(D.remove(nil) == false, "remove(nil)")
end)

case("remove routes a dia sighting to the Dia list and close scripts", function()
  state.tabs = { { "w1", 0, "t1", "https://www.youtube.com/a" } }
  state.closeCount = 1
  local ok = D.remove({ browser = "dia", url = "https://www.youtube.com/a", host = "www.youtube.com", tabID = "t1", pid = 12 })
  check(ok == true, "true when a tab closed")
  check(scriptWith("set foundTabs"), "Dia tab list was read")
  check(closeScript(), "Dia close script was sent")
end)

case("remove on Dia closes the listed tabs, then focuses profile 2 with Dia's bundle id", function()
  state.tabs = { { "w1", 0, "t1", "https://www.youtube.com/a" } }
  state.closeCount = 1
  local ok = D.remove({ browser = "dia", url = "https://www.youtube.com/a", host = "www.youtube.com", tabID = "t1", pid = 12 })
  check(ok == true, "true when a tab closed")
  local profile = scriptWith("focus profile 2")
  check(profile, "the profile-2 script was sent")
  check(profile:find('tell application id "company.thebrowser.dia"', 1, true), "profile script names Dia")
  check(indexOf("set closedCount") < indexOf("focus profile 2"), "closes first, then focuses the profile")
end)

case("remove on Dia with nothing closed never focuses a profile", function()
  state.tabs = { { "w1", 0, "t3", "https://news.example.org/" } }
  check(D.remove({ browser = "dia", url = "https://www.youtube.com/a", host = "www.youtube.com", pid = 12 }) == false,
    "false when nothing closed")
  check(not scriptWith("focus profile 2"), "no profile script when nothing closed")
  state.tabs = { { "w1", 0, "t1", "https://www.youtube.com/a" } }
  state.closeCount = 0
  check(D.remove({ browser = "dia", url = "https://www.youtube.com/a", host = "www.youtube.com", pid = 12 }) == false,
    "false when the close script closed none")
  check(not scriptWith("focus profile 2"), "no profile script when the close closed none")
end)

case("remove on Dia still reports the close when the profile switch fails", function()
  state.tabs = { { "w1", 0, "t1", "https://www.youtube.com/a" } }
  state.profileOk = false
  check(D.remove({ browser = "dia", url = "https://www.youtube.com/a", host = "www.youtube.com", pid = 12 }) == true,
    "true: the tab closed")
  check(printed[#printed]:find("[focus] could not focus Dia profile 2", 1, true), "the failure is printed")
end)

case("focusSecondProfile: true when focused, false and logged with no 2nd profile", function()
  check(D.focusSecondProfile() == true, "true when Dia has a 2nd profile")
  state.profileFocused = false
  check(D.focusSecondProfile() == false, "false with no 2nd profile")
  check(logs[#logs] == "Dia has no second profile", "logged: " .. tostring(logs[#logs]))
  state.profileOk = false
  check(D.focusSecondProfile() == false, "false when the script fails")
end)

case("remove routes a safari sighting to the blanking script with the quoted URL", function()
  local url = "https://www.youtube.com/watch?v=abc"
  local ok = D.remove({ browser = "safari", url = url, host = "www.youtube.com", pid = 13 })
  check(ok == true, "true when the script ran")
  local blank = scriptWith("about:blank")
  check(blank, "the about:blank script was sent")
  check(blank:find('URL of selectedTab is "https://www.youtube.com/watch?v=abc"', 1, true), "quoted URL in the script")
  check(not scriptWith("set foundTabs"), "Safari removal never lists Dia tabs")
  check(not closeScript(), "Safari removal never sends the Dia close script")
  check(not scriptWith("focus profile 2"), "Safari removal never focuses a Dia profile")
end)

print("PASS trigger/tests/distractions.lua")
