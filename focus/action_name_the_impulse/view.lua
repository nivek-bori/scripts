local sourceDir = assert(debug.getinfo(1, "S").source:match("^@(.+)/[^/]+$"))
local channel = "focusImpulse"

local function readFile(path)
  local file = io.open(sourceDir .. "/" .. path, "rb")
  if not file then return nil end
  local contents = file:read("*a")
  file:close()
  return contents
end

local function urlText(value)
  if type(value) == "table" then return value.url end
  return value
end

return function()
  local view = {}
  local current, controller

  function view.close()
    local instance = current
    current = nil
    if not instance then return end
    controller:setCallback(nil)
    instance.window:windowCallback(nil):navigationCallback(nil):policyCallback(nil)
    instance.window:deleteOnClose(false):hide():delete()
  end

  function view.status()
    return current and current.status or "closed"
  end

  function view.isFocused()
    if not current or current.status ~= "ready" or not current.focused then return false end
    local front = hs.application.frontmostApplication()
    return front ~= nil and front:pid() == hs.processInfo.processID
  end

  function view.contains(point)
    local frame = current and current.window:frame()
    return frame ~= nil and point.x >= frame.x and point.x < frame.x + frame.w
      and point.y >= frame.y and point.y < frame.y + frame.h
  end

  function view.show()
    if not current or current.status ~= "ready" then return end
    current.window:level(hs.drawing.windowLevels.floating):show()
    hs.focus()
  end

  function view.render(state)
    local instance = current
    if not instance then return end
    instance.state = state
    if instance.status ~= "ready" then return end
    local json = hs.json.encode(state)
    if not json then return end
    json = json:gsub("\226\128\168", "\\u2028"):gsub("\226\128\169", "\\u2029")
    instance.window:evaluateJavaScript("window.renderImpulse(" .. json .. ")")
  end

  function view.open(submit, edit, state)
    view.close()
    local screen = hs.screen.mainScreen() or hs.screen.primaryScreen()
    local html = screen and readFile("prompt.html")
    if not html then return false end
    local font = readFile("../action_require_progress_proof/assets/dm-sans.woff2")
    html = html:gsub("__DM_SANS_BASE64__", font and hs.base64.encode(font) or "")
    local desktop = screen:frame()
    local w, h = math.min(456, desktop.w - 24), math.min(324, desktop.h - 24)
    if w <= 0 or h <= 0 then return false end
    local frame = { x = desktop.x + (desktop.w - w) // 2, y = desktop.y + (desktop.h - h) // 2, w = w, h = h }
    -- Hammerspoon retains native content controllers for its Lua state's lifetime.
    controller = controller or hs.webview.usercontent.new(channel)
    if not controller then return false end
    local window = hs.webview.new(frame, {
      privateBrowsing = true,
      javaScriptCanOpenWindowsAutomatically = false,
      developerExtrasEnabled = false,
    }, controller)
    if not window then return false end

    local instance = { window = window, status = "opening", loadingHTML = true, state = state or {} }
    current = instance
    controller:setCallback(function(message)
      if current ~= instance or type(message) ~= "table" or message.name ~= channel or message.webView ~= window
          or type(message.frameInfo) ~= "table" or message.frameInfo.mainFrame ~= true then return end
      local body = message.body
      if body == "ready" and instance.status == "opening" then
        instance.status, instance.loadingHTML = "ready", false
        view.render(instance.state)
        view.show()
      elseif instance.status == "ready" and type(body) == "table" then
        if body.action == "submit" and type(body.answer) == "string" then submit(body.answer) end
        if body.action == "edit" and type(body.answer) == "string" and edit then edit(body.answer) end
      end
    end)
    window:windowStyle({ "borderless" }):transparent(true):shadow(false)
      :allowTextEntry(true):closeOnEscape(false):deleteOnClose(false)
      :allowNewWindows(false):allowNavigationGestures(false)
      :behaviorAsLabels({ "moveToActiveSpace", "fullScreenAuxiliary", "ignoresCycle" })
      :level(hs.drawing.windowLevels.floating):windowTitle("name the impulse")
      :policyCallback(function(event, source, info)
        if current ~= instance or source ~= window or type(info) ~= "table" then return false end
        if event == "navigationAction" and instance.loadingHTML and info.navigationType == "other"
            and info.request and urlText(info.request.URL) == "about:blank"
            and (not info.targetFrame or info.targetFrame.mainFrame) then
          instance.loadingHTML = false
          return true
        end
        return event == "navigationResponse" and instance.status == "opening"
          and info.forMainFrame == true and info.response and urlText(info.response.URL) == "about:blank" or false
      end)
      :navigationCallback(function(event, source)
        if current ~= instance or source ~= window then return end
        if event == "didFailNavigation" or event == "didFailProvisionalNavigation" then
          instance.status = "failed"
        end
      end)
      :windowCallback(function(event, source, state)
        if current ~= instance or source ~= window then return end
        if event == "focusChange" then instance.focused = state end
        if event == "closing" then instance.status = "failed" end
      end)
    window:html(html)
    return true
  end

  return view
end
