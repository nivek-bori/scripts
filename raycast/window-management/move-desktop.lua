local direction = ...
if raycastDesktopMove then return "error:A desktop move is already in progress." end
if not hs.accessibilityState() then return "error:Hammerspoon needs Accessibility access." end

local spaces = hs.spaces
local mouseEvent = hs.eventtap.event
local types = mouseEvent.types
local job = {}
raycastDesktopMove = job

local originalPointer, heldAt, missionControlOpened, spacesBarExpanded

local function waitFor(seconds, condition)
    local deadline = hs.timer.absoluteTime() + seconds * 1e9
    repeat
        local result = condition()
        if result then return result end
        coroutine.yield(0.05)
    until hs.timer.absoluteTime() >= deadline
    return condition()
end

local function indexOf(list, value)
    for index, item in ipairs(list or {}) do
        if item == value then return index end
    end
end

local function mouse(kind, point)
    originalPointer = originalPointer or hs.mouse.absolutePosition()
    if kind == types.mouseMoved then hs.mouse.absolutePosition(point) end
    mouseEvent.newMouseEvent(kind, point):post()
    if kind == types.leftMouseUp then
        heldAt = nil
    elseif kind ~= types.mouseMoved then
        heldAt = point
    end
end

local function missionControlGroup()
    local dock = hs.axuielement.applicationElement("com.apple.dock")
    for _, element in ipairs(dock and dock.AXChildren or {}) do
        if element.AXIdentifier == "mc" then return element end
    end
end

local function axChild(parent, identifier)
    for _, element in ipairs(parent and parent.AXChildren or {}) do
        if element.AXIdentifier == identifier then return element end
    end
end

local function missionControlDisplay(screen)
    for _, display in ipairs((missionControlGroup() or {}).AXChildren or {}) do
        if display.AXIdentifier == "mc.display" and display.AXDisplayID == screen:id() then
            return display
        end
    end
end

local function expandSpacesBar(screen)
    local display = missionControlDisplay(screen)
    if display and spacesBarExpanded then return display end
    missionControlOpened = true
    if not display then
        spaces.openMissionControl()
        local function currentDisplay() return missionControlDisplay(screen) end
        if not waitFor(0.75, currentDisplay) then
            -- A command invoked during the previous transition can miss the first open.
            spaces.openMissionControl()
            assert(waitFor(1.25, currentDisplay), "Could not find the display in Mission Control.")
        end
    end
    -- The Dock publishes its accessibility elements before they can receive mouse events.
    coroutine.yield(0.25)
    local frame = screen:fullFrame()
    mouse(types.mouseMoved, { x = frame.x + frame.w / 4, y = frame.y + 6 })
    coroutine.yield(0.4)
    spacesBarExpanded = true
    return assert(missionControlDisplay(screen), "Mission Control closed before the move.")
end

local function desktopThumbnail(display, screen, desktop)
    return assert(waitFor(1, function()
        local list = assert(spaces.spacesForScreen(screen))
        local bar = axChild(axChild(display, "mc.spaces"), "mc.spaces.list")
        local buttons = bar and bar.AXChildren or {}
        local thumbnail = #buttons == #list and buttons[indexOf(list, desktop)]
        return thumbnail and thumbnail.AXFrame
    end), "Could not locate the desktop thumbnail in Mission Control.")
end

local function drag(start, finish, reorder)
    mouse(types.mouseMoved, start)
    if reorder then coroutine.yield(0.03) end
    mouse(types.leftMouseDown, start)
    if reorder then
        -- A desktop thumbnail needs a gradual drag before the Spaces bar will reorder it.
        coroutine.yield(0.06)
        for step = 1, 20 do
            local progress = step / 20
            mouse(types.leftMouseDragged, {
                x = start.x + (finish.x - start.x) * progress,
                y = start.y + (finish.y - start.y) * progress,
            })
            coroutine.yield(0.02)
        end
        coroutine.yield(0.1)
    else
        -- Keep window drag events together so the Spaces bar stays expanded.
        mouse(types.leftMouseDragged, finish)
    end
    mouse(types.leftMouseUp, finish)
end

local function reorderBefore(screen, desktop, source)
    -- Mission Control appends new desktops. Drag the new thumbnail to the left of the source.
    local display = expandSpacesBar(screen)
    local from = desktopThumbnail(display, screen, desktop)
    local to = desktopThumbnail(display, screen, source)
    drag(hs.geometry.rect(from).center, { x = to.x + 6, y = to.y + to.h / 2 }, true)
end

local function adjacentDesktop(screen, source, step)
    local list = assert(spaces.spacesForScreen(screen))
    local start = assert(indexOf(list, source), "Could not locate the window’s desktop on its display.")
    local limit = step > 0 and #list or 1
    for index = start + step, limit, step do
        if spaces.spaceType(list[index]) == "user" then return list[index] end
    end
end

local function createDesktop(screen, source, step)
    local before = assert(spaces.spacesForScreen(screen))
    missionControlOpened = true
    local added, message = spaces.addSpaceToScreen(screen, false)
    assert(added, message or "Could not create a desktop in Mission Control.")
    local created = assert(waitFor(2, function()
        for _, desktop in ipairs(spaces.spacesForScreen(screen) or {}) do
            if not indexOf(before, desktop) and spaces.spaceType(desktop) == "user" then return desktop end
        end
    end), "The new desktop did not appear in Mission Control.")

    if step < 0 then reorderBefore(screen, created, source) end
    assert(waitFor(2, function() return adjacentDesktop(screen, source, step) == created end),
        "Created a desktop, but Mission Control did not place it on the requested side.")
    return created
end

local function switchTo(screen, desktop)
    if spaces.activeSpaceOnScreen(screen) == desktop then return end
    missionControlOpened = true
    local switched, message = spaces.gotoSpace(desktop)
    assert(switched, message or "Could not switch desktops.")
    assert(waitFor(2, function() return spaces.activeSpaceOnScreen(screen) == desktop end),
        "The destination desktop did not become active.")
    missionControlOpened = false
end

local function isRaycast(app)
    return app and app:bundleID() == "com.raycast.macos"
end

local function focusedWindow()
    -- Raycast normally dismisses its window before running a silent command.
    local window = waitFor(0.5, function()
        local focused = hs.window.focusedWindow()
        if focused and not isRaycast(focused:application()) then return focused end
    end)
    if window then return window end
    if isRaycast(hs.application.frontmostApplication()) then
        for _, visible in ipairs(hs.window.orderedWindows()) do
            if visible:isStandard() and not isRaycast(visible:application()) then return visible end
        end
    end
end

local function windowPreview(display, window)
    local title = window:title()
    if title == "" then title = window:application():title() end
    local group = axChild(display, "mc.windows")
    local frame
    for _, preview in ipairs(group and group.AXChildren or {}) do
        if preview.AXTitle == title then
            assert(not frame, "More than one window has this title in Mission Control.")
            frame = preview.AXFrame
        end
    end
    return assert(frame, "Could not locate the selected window in Mission Control.")
end

local function moveWindow(window, screen, source, destination)
    local id = window:id()
    local function arrived()
        return indexOf(spaces.windowSpaces(id), destination)
    end

    -- Verify the direct move immediately. On Sequoia it can succeed without moving the window.
    spaces.moveWindowToSpace(id, destination)
    if not arrived() then
        assert(spaces.activeSpaceOnScreen(screen) == source, "The current desktop changed before the move.")
        local display = expandSpacesBar(screen)
        assert(spaces.activeSpaceOnScreen(screen) == source, "The current desktop changed before the move.")
        local from = windowPreview(display, window)
        local to = desktopThumbnail(display, screen, destination)
        drag(hs.geometry.rect(from).center, hs.geometry.rect(to).center)
        assert(waitFor(2, arrived), "macOS did not move the selected window to the destination desktop.")
    end

    switchTo(screen, destination)
    window:focus()
end

local function move()
    local window = assert(focusedWindow(), "Focus an app window before running this command.")
    assert(window:isStandard() and not window:isFullScreen(), "Choose a regular window outside full screen.")
    local screen = assert(window:screen(), "Could not identify the window’s display.")
    local membership = assert(spaces.windowSpaces(window:id()))
    assert(#membership == 1, "Choose a window assigned to one desktop.")
    local source = membership[1]
    assert(spaces.spaceType(source) == "user", "Choose a window on a regular desktop.")
    local step = direction == "next" and 1 or -1
    local destination = adjacentDesktop(screen, source, step)
    local created = not destination
    if created then destination = createDesktop(screen, source, step) end
    moveWindow(window, screen, source, destination)
    return created and "Moved window to a new desktop." or "Moved window to the " .. direction .. " desktop."
end

local thread = coroutine.create(move)
local function resumeMove()
    local ok, result = coroutine.resume(thread)
    if ok and coroutine.status(thread) ~= "dead" then
        job.timer = hs.timer.doAfter(result, resumeMove)
        return
    end

    job.timer = nil
    if heldAt then pcall(mouse, types.leftMouseUp, heldAt) end
    if missionControlOpened then pcall(spaces.closeMissionControl) end
    if originalPointer then pcall(hs.mouse.absolutePosition, originalPointer) end
    local message = tostring(result):gsub("^.-%.lua:%d+: ", "")
    job.result = (ok and "ok:" or "error:") .. message
    hs.timer.doAfter(20, function()
        if raycastDesktopMove == job then raycastDesktopMove = nil end
    end)
end

job.timer = hs.timer.doAfter(0, resumeMove)
return "pending"
