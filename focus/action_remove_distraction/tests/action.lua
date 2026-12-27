-- Tests for remove_distraction with a fake hs and a fake host; nothing real is touched.
local calls
local openURLResult, openWithBundleResult
local getCalls = 0

hs = {
  osascript = { applescript = function(script)
    calls.scripts[#calls.scripts + 1] = script
    return true, true
  end },
  urlevent = {
    openURL = function(url) calls.openURL[#calls.openURL + 1] = url; return openURLResult end,
    openURLWithBundle = function(url, bundle)
      calls.openWithBundle[#calls.openWithBundle + 1] = { url, bundle }
      return openWithBundleResult
    end,
  },
  inspect = function(v) return tostring(v) end,
  application = { get = function() getCalls = getCalls + 1 end },
}

local makeAction = dofile("action_remove_distraction/action.lua")
local passed, failed = 0, 0
local function check(name, condition)
  if condition then passed = passed + 1 else failed = failed + 1; io.stderr:write("FAIL " .. name .. "\n") end
end
local function equal(name, got, want) check(name .. " (got " .. tostring(got) .. ")", got == want) end

local function fixture(opts)
  opts = opts or {}
  calls = { scripts = {}, openURL = {}, openWithBundle = {}, closeAll = 0, focus = 0, order = {}, releases = 0, logs = {} }
  openURLResult = opts.openURL ~= false
  openWithBundleResult = opts.openWithBundle ~= false
  local host = {
    distractions = {
      bundleID = "company.thebrowser.dia",
      closeAllDiaTabs = function()
        calls.closeAll = calls.closeAll + 1
        calls.order[#calls.order + 1] = "close"
        if opts.raiseClose then error("close exploded") end
        return opts.closed ~= false
      end,
      focusSecondProfile = function()
        calls.focus = calls.focus + 1
        calls.order[#calls.order + 1] = "focus"
        if opts.raiseFocus then error("applescript exploded") end
        return opts.focused ~= false
      end,
    },
    inputGuard = {},
    log = function(fmt, ...) calls.logs[#calls.logs + 1] = string.format(fmt, ...) end,
  }
  local action = makeAction(host)
  local release = function() calls.releases = calls.releases + 1; return true end
  return action, release
end

-- Shape
do
  local action = fixture()
  equal("name", action.name, "remove_distraction")
  check("no resume", action.resume == nil)
  check("no stop", action.stop == nil)
  check("no preview", action.preview == nil)
  check("no setNotice", action.setNotice == nil)
end

-- activate: closes, then switches Dia to its 2nd profile through the host, releases once
do
  local action, release = fixture()
  action.activate({ url = "https://www.youtube.com/" }, release)
  equal("closeAllDiaTabs once", calls.closeAll, 1)
  equal("host focusSecondProfile once", calls.focus, 1)
  equal("closes first", calls.order[1], "close")
  equal("then focuses", calls.order[2], "focus")
  equal("no AppleScript of its own", #calls.scripts, 0)
  check("no focusSecondProfile of its own", action.focusSecondProfile == nil)
  equal("release once", calls.releases, 1)
  equal("notion open tried", #calls.openURL, 1)
  check("notion scheme", calls.openURL[1]:match("^notion://app%.notion%.com/") ~= nil)
  equal("no bundle fallback when notion opened", #calls.openWithBundle, 0)
end

-- notion: fails → falls back to openURLWithBundle in Dia
do
  local action, release = fixture({ openURL = false })
  action.activate(nil, release)
  equal("fallback used", #calls.openWithBundle, 1)
  check("fallback https", calls.openWithBundle[1][1]:match("^https://app%.notion%.com/") ~= nil)
  equal("fallback bundle", calls.openWithBundle[1][2], "company.thebrowser.dia")
  equal("no log when fallback works", #calls.logs, 0)
end

-- both opens fail → logged
do
  local action, release = fixture({ openURL = false, openWithBundle = false })
  action.activate(nil, release)
  equal("logged failure", calls.logs[1], "could not open the Notion work page")
  equal("release once", calls.releases, 1)
end

-- nothing closed → no page opened
do
  local action, release = fixture({ closed = false })
  action.activate(nil, release)
  equal("no openURL", #calls.openURL, 0)
  equal("no openURLWithBundle", #calls.openWithBundle, 0)
  equal("release once", calls.releases, 1)
end

-- release still called when closeAllDiaTabs raises
do
  local action, release = fixture({ raiseClose = true })
  local ok, result = pcall(action.activate, nil, release)
  check("activate did not raise", ok)
  equal("returns false", result, false)
  equal("release once after raise", calls.releases, 1)
end

-- release still called when switching the profile raises
do
  local action, release = fixture({ raiseFocus = true })
  local ok, result = pcall(action.activate, nil, release)
  check("activate did not raise (profile)", ok)
  equal("returns false (profile)", result, false)
  equal("release once after profile raise", calls.releases, 1)
end

-- nothing closed: the profile is still switched, as before
do
  local action, release = fixture({ closed = false })
  action.activate(nil, release)
  equal("profile switched with nothing closed", calls.focus, 1)
end

-- Return value is focused or closed
for _, case in ipairs({
  { focused = true, closed = true, want = true },
  { focused = true, closed = false, want = true },
  { focused = false, closed = true, want = true },
  { focused = false, closed = false, want = false },
}) do
  local action, release = fixture({ focused = case.focused, closed = case.closed })
  local got = action.activate(nil, release)
  equal(string.format("return focused=%s closed=%s", tostring(case.focused), tostring(case.closed)), got, case.want)
end

-- Source checks
do
  local file = assert(io.open("action_remove_distraction/action.lua"))
  local source = file:read("a")
  file:close()
  for _, word in ipairs({ "cloud.blob", "minimizeBlob", "closeMatchingTabs", "diaFolder", "hs.application.get",
      "focusSecondProfileScript", "osascript" }) do
    check("source has no " .. word, source:find(word, 1, true) == nil)
  end
  equal("hs.application.get never called", getCalls, 0)
end

print(string.format("remove_distraction: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
