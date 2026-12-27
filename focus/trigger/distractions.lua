-- What is a distraction right now: the rules from config.lua, reading Dia's and Safari's active tab,
-- and removing a listed tab (then switching Dia to its 2nd profile). No timing lives here.
local DIA_BUNDLE_ID = "company.thebrowser.dia"
local SAFARI_BUNDLE_ID = "com.apple.Safari"
local APPLE_EVENT_TIMEOUT = -1712

local GET_URL_SCRIPT = string.format([[
  tell application id %q
    with timeout of 1 second
      if (count of windows) is 0 then return {"", ""}
      set selectedTab to active tab of front window
      if selectedTab is missing value then return {"", ""}
      set u to URL of selectedTab
      if u is missing value then return {"", ""}
      return {u, id of selectedTab}
    end timeout
  end tell
  ]], DIA_BUNDLE_ID)

local SAFARI_READ = [[
tell application id "com.apple.Safari"
  with timeout of 1 second
    if (count of windows) is 0 then return ""
    set u to URL of current tab of front window
    if u is missing value then return ""
    return u
  end timeout
end tell
]]

local SAFARI_CLEAR = [[
tell application id "com.apple.Safari"
  with timeout of 1 second
    if (count of windows) is 0 then return
    set selectedTab to current tab of front window
    if URL of selectedTab is %s then set URL of selectedTab to "about:blank"
  end timeout
end tell
]]

local LIST_TABS_SCRIPT = string.format([[
  tell application id %q
    set foundTabs to {}
    repeat with browserWindow in (get windows)
      try
        set windowKey to id of browserWindow
        repeat with profileIndex from 0 to (count of profiles of browserWindow)
          try
            set container to contents of browserWindow
            if profileIndex > 0 then set container to profile profileIndex of browserWindow
            repeat with browserTab in (get tabs of container)
              try
                set tabURL to URL of browserTab
                if tabURL is not missing value then
                  copy {windowKey, profileIndex, id of browserTab, tabURL} to end of foundTabs
                end if
              end try
            end repeat
          end try
        end repeat
      end try
    end repeat
    return foundTabs
  end tell
  ]], DIA_BUNDLE_ID)

local CLOSE_TABS_SCRIPT = [[
  tell application id %q
    set closedCount to 0
    repeat with candidate in {%s}
      try
        set {windowKey, profileIndex, tabKey, tabURL} to contents of candidate
        if profileIndex is 0 then
          set selectedTab to tab id tabKey of window id windowKey
        else
          set selectedTab to tab id tabKey of profile profileIndex of window id windowKey
        end if
        considering case
          if id of selectedTab is tabKey and URL of selectedTab is tabURL then
            close selectedTab
            set closedCount to closedCount + 1
          end if
        end considering
      end try
    end repeat
    return closedCount
  end tell
  ]]

local FOCUS_SECOND_PROFILE_SCRIPT = string.format([[
  tell application id %q
    activate
    if (count of windows) is 0 then make new window
    if (count of windows) is 0 then return false
    set targetWindow to front window
    if (count of profiles of targetWindow) < 2 then return false
    if (index of active profile of targetWindow) is not 2 then focus profile 2 of targetWindow
    return true
  end tell
  ]], DIA_BUNDLE_ID)

return function(rules, log)
  log = log or function() end
  local M = {
    rules = rules,
    bundleID = DIA_BUNDLE_ID,
    safariBundleID = SAFARI_BUNDLE_ID,
    getURLScript = GET_URL_SCRIPT,
  }
  local lastTabID, lastURL, lastReadError

  -- Rules

  function M.hostOf(url)
    return url and url:match("^%a[%w+.-]*://([^/:?#]+)")
  end

  function M.matches(host, domain)
    return host == domain or host:sub(-(#domain + 1)) == "." .. domain
  end

  function M.findRule(host)
    for _, rule in ipairs(M.rules) do
      if M.matches(host, rule.domain) then return rule end
    end
  end

  local function ruleFor(url)
    local host = M.hostOf(url)
    if not host then return nil end
    host = host:lower():gsub("%.$", "")
    return M.findRule(host), host
  end

  -- Reading the browsers

  function M.readDia()
    local ok, tab, raw = hs.osascript.applescript(GET_URL_SCRIPT)
    if not ok or type(tab) ~= "table" then return false, nil, raw end
    return true, tab[1], raw, tab[2]
  end

  function M.readSafari()
    local ok, url = hs.osascript.applescript(SAFARI_READ)
    return ok == true, url
  end

  local function sighting(rule, url, host, tabID, browser, pid)
    return { rule = rule, url = url, host = host, tabID = tabID, browser = browser, pid = pid }
  end

  -- The engine's look: only while Dia is the frontmost app.
  function M.look()
    local app = hs.application.frontmostApplication()
    if not app or app:bundleID() ~= DIA_BUNDLE_ID then
      if lastURL then log("left Dia (front app: %s)", tostring(app and app:name())) end
      lastTabID, lastURL = nil, nil
      return nil, "clear"
    end

    local ok, url, raw, tabID = M.readDia()
    local front = hs.application.frontmostApplication()
    if not front or front:pid() ~= app:pid() then
      lastTabID, lastURL = nil, nil
      return nil, "clear"
    end
    if not ok then
      local err = hs.inspect(raw)
      if err ~= lastReadError then print("[focus] could not read Dia's active tab: " .. err) end
      lastReadError = err
      if type(raw) == "table" and raw.OSAScriptErrorNumberKey == APPLE_EVENT_TIMEOUT then
        return nil, "unconfirmed"
      end
      lastTabID, lastURL = nil, nil
      return nil, "clear"
    end
    lastReadError = nil

    local rule, host = ruleFor(url)
    if not host then
      lastTabID, lastURL = nil, nil
      return nil, "clear"
    end
    if tabID ~= lastTabID or url ~= lastURL then log("active tab: %s (%s)", host, url) end
    lastTabID, lastURL = tabID, url
    if not rule then return nil, "clear" end
    return sighting(rule, url, host, tabID, "dia", app:pid()), "distraction"
  end

  -- The launch look: Dia's active tab even while another app is in front. Never opens Dia.
  function M.lookBehind()
    local app = hs.application.get(DIA_BUNDLE_ID)
    if not app then return nil, "clear" end
    local ok, url, _, tabID = M.readDia()
    if not ok then return nil, "unconfirmed" end
    local rule, host = ruleFor(url)
    if not rule then return nil, "clear" end
    return sighting(rule, url, host, tabID, "dia", app:pid()), "distraction"
  end

  -- Lockdown's look: whichever of Dia or Safari is in front. Other apps are never looked at.
  function M.lookAt(app)
    if not app then return nil, "clear" end
    local bundleID = app:bundleID()
    local browser = bundleID == DIA_BUNDLE_ID and "dia" or bundleID == SAFARI_BUNDLE_ID and "safari" or nil
    if not browser then return nil, "clear" end

    local ok, url, tabID
    if browser == "dia" then
      local _
      ok, url, _, tabID = M.readDia()
    else
      ok, url = M.readSafari()
    end
    local front = hs.application.frontmostApplication()
    local pid = app:pid()
    if not front or front:pid() ~= pid then return nil, "clear" end
    if not ok then return nil, "unconfirmed" end

    local rule, host = ruleFor(url)
    if not rule then return nil, "clear" end
    return sighting(rule, url, host, tabID, browser, pid), "distraction"
  end

  -- Removing a listed tab

  -- Turns a Lua string into a quoted AppleScript string
  function M.asString(s)
    return '"' .. (tostring(s):gsub('\\', '\\\\'):gsub('"', '\\"')) .. '"'
  end

  -- Closes Dia's focused tab only if it still has this URL
  function M.closeTab(url, tabID)
    local checkID = tabID and ("\n    if id of selectedTab is not " .. M.asString(tabID) .. " then return false") or ""
    local script = string.format([[
  tell application id %q
    try
      set selectedTab to active tab of front window
      if URL of selectedTab is not %s then return false%s
      close selectedTab
      return true
    on error
      return false
    end try
  end tell
  ]], DIA_BUNDLE_ID, M.asString(url), checkID)
    local ok, closed = hs.osascript.applescript(script)
    return ok and closed == true
  end

  -- Closes every listed tab in every Dia window and profile. A rule with closeTab = false is skipped.
  function M.closeAllDiaTabs()
    local ok, tabs = hs.osascript.applescript(LIST_TABS_SCRIPT)
    if not ok or type(tabs) ~= "table" then return false end

    local targets = {}
    for _, tab in ipairs(tabs) do
      local windowID, profileIndex, tabID, url = table.unpack(tab)
      local rule = ruleFor(url)
      if rule and rule.closeTab ~= false then
        targets[#targets + 1] = string.format("{%s, %d, %s, %s}",
          M.asString(windowID), profileIndex, M.asString(tabID), M.asString(url))
      end
    end
    if #targets == 0 then return false end

    local script = string.format(CLOSE_TABS_SCRIPT, DIA_BUNDLE_ID, table.concat(targets, ","))
    local closed, count = hs.osascript.applescript(script)
    if not closed or type(count) ~= "number" then return false end
    log("closed %d matching Dia tabs", count)
    return count > 0
  end

  -- Brings Dia forward on the 2nd profile of its front window
  function M.focusSecondProfile()
    local ok, focused, err = hs.osascript.applescript(FOCUS_SECOND_PROFILE_SCRIPT)
    if not ok then
      print("[focus] could not focus Dia profile 2: " .. hs.inspect(err))
    elseif not focused then
      log("Dia has no second profile")
    end
    return ok and focused == true
  end

  function M.remove(s)
    if not s then return false end
    if s.browser == "dia" then
      local closed = M.closeAllDiaTabs()
      if closed then M.focusSecondProfile() end
      return closed
    end
    if s.browser == "safari" and s.url then
      local ok = hs.osascript.applescript(string.format(SAFARI_CLEAR, M.asString(s.url)))
      return ok == true
    end
    return false
  end

  return M
end
