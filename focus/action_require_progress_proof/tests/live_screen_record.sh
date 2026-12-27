#!/bin/sh
# Live check of the screen recorder, beside Kevin's own Hammerspoon: starts a throwaway Hammerspoon whose only
# configuration is a private init.lua (through -MJConfigFile), which never loads main.lua. It shows a magenta square and
# the record timer, records the screen for about 4 s with the media helper, and checks that the movie samples at 2-5 s
# and that the square (a Hammerspoon window, so left out) is in none of the frames. It only ever stops the Hammerspoon
# it started (found by pid difference, and only if its arguments name this run's init.lua); it never uses pkill.
#   sh action_require_progress_proof/tests/live_screen_record.sh
# Leaves /tmp/focus-record-timer.png (the timer as drawn) and nothing else.
set -u

root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
helper="$root/action_require_progress_proof/.build/FocusProofMedia.app/Contents/MacOS/FocusProofMedia"
/bin/sh "$root/action_require_progress_proof/native/build.sh" || { echo "FAIL the media helper did not build" >&2; exit 1; }

dir=$(mktemp -d /tmp/focus-screen-record-XXXXXX)
log="$dir/log.txt"
: > "$log"
pid=

cat > "$dir/init.lua" <<EOF
-- Throwaway configuration for one live screen-recording check. Never loads main.lua.
FOCUS_LIVE_DIR = [==[$dir]==]
FOCUS_ROOT = [==[$root]==]
FOCUS_HELPER = [==[$helper]==]
local logPath = FOCUS_LIVE_DIR .. "/log.txt"
local function log(line)
  local file = io.open(logPath, "a")
  if file then file:write(line, "\n"); file:close() end
end
log("SENTINEL")

-- Nothing real is touched: in-memory settings, no AppleScript, no URLs, no input tap, no hotkeys, no menu bar, no reload.
local memory = {}
hs.settings.get = function(key) return memory[key] end
hs.settings.set = function(key, value) memory[key] = value end
hs.settings.clear = function(key) memory[key] = nil; return true end
hs.osascript.applescript = function() return true, false end
hs.urlevent.openURL = function() return true end
hs.eventtap.new = function() error("no input tap in the live screen-recording check") end
hs.hotkey.bind = function() return { delete = function() end, enable = function() end, disable = function() end } end
hs.menubar.new = function() return nil end
hs.reload = function() log("ERROR hs.reload was called") end

LIVE = { timers = {} }                        -- global, so nothing is collected mid-run
local exiting = false
local function quit()
  if exiting then return end
  exiting = true
  log("EXIT")
  LIVE.timers.exit = hs.timer.doAfter(0.3, function() os.exit(0) end)
end
local function expect(name, ok) log((ok and "PASS " or "FAIL ") .. name) end
local function guarded(fn)
  return function(...)
    local ok, err = xpcall(fn, debug.traceback, ...)
    if not ok then log("ERROR " .. tostring(err):gsub("\n", " | ")); quit() end
  end
end
local function after(seconds, fn) LIVE.timers[#LIVE.timers + 1] = hs.timer.doAfter(seconds, guarded(fn)) end
local function exists(path) return hs.fs.attributes(path) ~= nil end

local recDir = FOCUS_LIVE_DIR .. "/rec"
local movie = recDir .. "/recording.mov"
local function cleanUp()
  os.remove(movie)
  os.remove(recDir .. "/finish")
  for index = 1, 6 do os.remove(recDir .. "/frame-" .. index .. ".png") end
  if LIVE.timer then pcall(LIVE.timer.hide) end
  if LIVE.square then pcall(function() LIVE.square:delete() end) end
end
local function finish() cleanUp(); quit() end

guarded(function()
  LIVE.timers.watchdog = hs.timer.doAfter(45, function() log("ERROR watchdog"); cleanUp(); quit() end)
  assert(hs.fs.mkdir(recDir), "could not make the recording folder")
  local screen = hs.screen.mainScreen() or hs.screen.primaryScreen()
  local frame, full = screen:frame(), screen:fullFrame()

  -- A pure magenta square in the middle of the screen: a Hammerspoon window, so it must not be recorded.
  local square = { x = frame.x + frame.w / 2 - 100, y = frame.y + frame.h / 2 - 100, w = 200, h = 200 }
  LIVE.square = hs.canvas.new(square)
  LIVE.square:appendElements({ type = "rectangle", action = "fill", fillColor = { red = 1, green = 0, blue = 1, alpha = 1 } })
  LIVE.square:level(hs.canvas.windowLevels.status):show()

  -- The record timer, as the proof window shows it; its canvas is kept for the snapshot.
  local newCanvas = hs.canvas.new
  hs.canvas.new = function(...)
    local c = newCanvas(...)
    LIVE.timerCanvas = c
    return c
  end
  LIVE.timer = dofile(FOCUS_ROOT .. "/action_require_progress_proof/record_timer.lua")()
  expect("the record timer shows", LIVE.timer.show(function() log("INFO Stop pressed") end) == true)
  hs.canvas.new = newCanvas

  after(0.5, function()
    local started = hs.timer.absoluteTime()
    LIVE.recorder = hs.task.new(FOCUS_HELPER, guarded(function(code, _, stderr)
      local seconds = (hs.timer.absoluteTime() - started) / 1e9
      expect(string.format("record-screen exits 0 (exit %s after %.1f s%s)", tostring(code), seconds,
        stderr and stderr:find("%S") and ", stderr: " .. stderr:gsub("\n", " ") or ""), code == 0)
      expect("record-screen wrote recording.mov", exists(movie))
      if code ~= 0 or not exists(movie) then return finish() end

      LIVE.sampler = hs.task.new(FOCUS_HELPER, guarded(function(sampleCode, stdout)
        expect("sample exits 0 (exit " .. tostring(sampleCode) .. ")", sampleCode == 0)
        local ok, info = pcall(hs.json.decode, stdout or "")
        local duration = ok and type(info) == "table" and tonumber(info.duration) or nil
        local count = ok and type(info) == "table" and tonumber(info.count) or 0
        expect(string.format("the movie lasts 2-5 s (%s s, %d frames)", tostring(duration), count),
          duration ~= nil and duration >= 2 and duration <= 5 and count >= 3)

        -- No frame shows the magenta square where it was.
        local magentaFrames, checked = 0, 0
        for index = 1, count do
          local image = hs.image.imageFromPath(recDir .. "/frame-" .. index .. ".png")
          if image then
            checked = checked + 1
            local size = image:size()
            local found = false
            for _, offset in ipairs({ { 0, 0 }, { -60, -60 }, { 60, -60 }, { -60, 60 }, { 60, 60 } }) do
              local gx, gy = square.x + 100 + offset[1], square.y + 100 + offset[2]
              local point = { x = (gx - full.x) / full.w * size.w, y = (gy - full.y) / full.h * size.h }
              local color = image:colorAt(point)
              if color and (color.red or 0) > 0.85 and (color.green or 1) < 0.15 and (color.blue or 0) > 0.85 then
                found = true
              end
            end
            if found then magentaFrames = magentaFrames + 1 end
          end
        end
        expect(string.format("every sampled frame was read (%d of %d)", checked, count), checked == count and count > 0)
        expect(string.format("Hammerspoon's square is left out of the video (%d magenta frames)", magentaFrames),
          magentaFrames == 0)

        local snapshot = LIVE.timerCanvas and LIVE.timerCanvas:imageFromCanvas()
        local saved = snapshot and snapshot:saveToFile("/tmp/focus-record-timer.png")
        expect("timer snapshot saved to /tmp/focus-record-timer.png", saved == true)
        finish()
      end), { "sample", movie, recDir })
      if not LIVE.sampler:start() then expect("sample started", false); finish() end
    end), { "record-screen", recDir, tostring(screen:id()) })
    expect("record-screen started", LIVE.recorder:start() ~= nil)

    after(4, function()   -- the stream takes about 1 s to start, so 4 s gives a 2-5 s movie
      local marker = io.open(recDir .. "/finish", "wb")
      expect("finish marker written", marker ~= nil)
      if marker then marker:close() end
    end)
  end)
end)()
EOF

finish() {    # $1: exit status
  echo "--- log ---"
  cat "$log"
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
    case "$(ps -o args= -p "$pid" 2>/dev/null)" in
      *"$dir/init.lua"*) kill "$pid" ;;
      *) echo "Not stopping pid $pid: its arguments do not name this run's init.lua." >&2 ;;
    esac
  fi
  rm -rf "$dir"
  exit "$1"
}

pgrep -x Hammerspoon | sort > "$dir/before.txt"
open -g -n -a /Applications/Hammerspoon.app --args -MJConfigFile "$dir/init.lua"
tries=0
while [ -z "$pid" ] && [ "$tries" -lt 50 ]; do    # the Hammerspoon that was not running before
  pgrep -x Hammerspoon | sort > "$dir/after.txt"
  for candidate in $(comm -13 "$dir/before.txt" "$dir/after.txt"); do
    case "$(ps -o args= -p "$candidate" 2>/dev/null)" in
      *"$dir/init.lua"*) pid=$candidate ;;
    esac
  done
  [ -n "$pid" ] || sleep 0.2
  tries=$((tries + 1))
done
[ -n "$pid" ] || { echo "The throwaway Hammerspoon did not start." >&2; finish 1; }

tries=0
until grep -q SENTINEL "$log" 2>/dev/null; do
  tries=$((tries + 1))
  if [ "$tries" -gt 50 ]; then
    echo "No SENTINEL within 10 seconds: the configuration override did not take." >&2
    finish 1
  fi
  sleep 0.2
done

tries=0
until grep -q '^EXIT' "$log" 2>/dev/null; do
  tries=$((tries + 1))
  if [ "$tries" -gt 250 ]; then break; fi
  sleep 0.2
done
sleep 0.5    # let the 0.3 s exit timer run

status=0
grep -q '^EXIT' "$log" || { echo "No EXIT within 50 seconds." >&2; status=1; }
if grep -q '^FAIL\|^ERROR' "$log"; then status=1; fi
grep -q '^PASS' "$log" || status=1
finish "$status"
