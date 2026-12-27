-- Lifecycle tests for the one-screen proof action on the trigger/action contract (PLAN.md 4.4).
-- No Hammerspoon at all: the view, review and media are fakes, and `release` is a counting stub.
hs = nil -- the action must not touch Hammerspoon; any hs access fails the suite

local makeAction = dofile("action_require_progress_proof/action.lua")
local passed, failed = 0, 0
local function check(name, condition)
  if condition then passed = passed + 1 else failed = failed + 1; io.stderr:write("FAIL " .. name .. "\n") end
end
local function equal(name, got, want) check(name .. " (got " .. tostring(got) .. ")", got == want) end

local function fakeView(state)
  return {
    bind = function(dispatch) state.bound = state.bound + 1; state.dispatch = dispatch end,
    render = function(snapshot, ...)       -- records what came after the snapshot: how many and the first
      local n = #state.rendered + 1
      state.rendered[n] = snapshot
      state.extras[n], state.options[n] = select("#", ...), (...)
    end,
    focus = function() state.focused = state.focused + 1; state.showing = true end,
    hide = function() state.hidden = state.hidden + 1; state.showing = false end,
    close = function() state.closed = state.closed + 1; state.showing = false end,
    isShowing = function() return state.showing end,
    setLocked = function(on) state.locked = on end,
  }
end

local function fixture(showShortcut)
  local state = { rendered = {}, extras = {}, options = {}, closed = 0, focused = 0, hidden = 0, bound = 0, removed = {},
    reviewCalls = {}, mediaCalls = {}, notices = 0, noticeHides = 0, releases = 0, releaseResult = true, showing = false }
  local review = {
    normalize = function(answers)
      if type(answers) ~= "table" or type(answers.activity) ~= "string" then return nil, "activity required" end
      return { activity = answers.activity, task = answers.task }
    end,
    start = function(answers, evidence, done)
      local call = { answers = answers, evidence = evidence, done = done, stopped = false }
      call.stop = function() call.stopped = true end
      state.reviewCalls[#state.reviewCalls + 1] = call
      return call
    end,
  }
  local media = {
    start = function(kind, done)
      local call = { kind = kind, done = done, stopped = false }
      call.stop = function() call.stopped = true end
      call.finish = function()
        call.finishRequests = (call.finishRequests or 0) + 1
        if call.finishError then return nil, call.finishError end
        return true
      end
      state.mediaCalls[#state.mediaCalls + 1] = call
      return call
    end,
    remove = function(evidence) state.removed[#state.removed + 1] = evidence end,
  }
  local function release(result)
    state.releaseValue = result
    state.releases = state.releases + 1
    return state.releaseResult
  end
  local host = { view = fakeView(state), log = function() end, showShortcut = showShortcut }
  local successNotice = {
    show = function()
      state.notices = state.notices + 1
      if state.releases > 0 then
        check("notice follows close and evidence cleanup", state.closed > 0 and #state.removed > 0)
      end
      if state.noticeError then error("notice unavailable") end
      return true
    end,
    hide = function() state.noticeHides = state.noticeHides + 1 end,
  }
  return makeAction(host, { review = review, media = media, successNotice = successNotice }), state, release
end

local function snapshot(state) return state.rendered[#state.rendered] end
local function attach(a, s, kind, evidence)
  a.dispatch({ action = "capture", kind = kind })
  s.mediaCalls[#s.mediaCalls].done(evidence, nil)
end
local function ids(state)
  local list = {}
  for _, item in ipairs(snapshot(state).attachments) do list[#list + 1] = item.id end
  return table.concat(list, ",")
end
local function hasPath(value)
  if type(value) == "string" then return value:find("/private", 1, true) ~= nil end
  if type(value) ~= "table" then return false end
  for k, v in pairs(value) do if hasPath(k) or hasPath(v) then return true end end
  return false
end
local ART = { activity = "art" }
-- Did every render from `from` to `to` (default: the last) pass the snapshot alone, with no options?
local function plainFrom(state, from, to)
  for i = from, to or #state.rendered do
    if state.extras[i] ~= 0 then return false end
  end
  return true
end

-- Construction: name, view validation, one bind.
local a, s, rel = fixture()
equal("action is named", a.name, "require_progress_proof")
equal("bind is called once", s.bound, 1)
check("bind receives dispatch", s.dispatch == a.dispatch)
equal("nothing is shown at construction", #s.rendered, 0)
local noticeAction, noticeState = fixture()
equal("preview success notice succeeds", noticeAction.previewSuccessNotice(), true)
equal("preview success notice does not release", noticeState.releases, 0)
equal("preview success notice does not close the proof panel", noticeState.closed, 0)
equal("preview success notice is shown once", noticeState.notices, 1)
equal("preview success notice creates no active session", noticeAction.isActive(), false)
noticeState.noticeError = true
equal("preview notice failures are contained", noticeAction.previewSuccessNotice(), false)
equal("preview notice failure still does not release", noticeState.releases, 0)
local okNoTable, errNoTable = pcall(makeAction, { view = 42 }, { review = {}, media = {} })
check("a non-table view is rejected", not okNoTable and tostring(errNoTable):find("Activity view must be a table", 1, true) ~= nil)
for _, missing in ipairs({ "focus", "hide", "isShowing", "setLocked" }) do
  local partial = fakeView({})
  partial[missing] = nil
  local ok, err = pcall(makeAction, { view = partial }, { review = {}, media = {} })
  check("a view without " .. missing .. " is rejected",
    not ok and tostring(err):find("Activity view requires " .. missing, 1, true) ~= nil)
end

-- Notices and blocked distractions are ignored while nothing is live.
a.setNotice("ignored")
equal("setNotice without a session does not render", #s.rendered, 0)
a.onDistractionBlocked(nil)
equal("onDistractionBlocked without a session does not focus", s.focused, 0)

-- Preview, then the real activation.
equal("preview opens", a.preview(), true)
equal("preview is not a live proof", a.isActive(), false)
equal("preview is the test mode", a.isPreviewing(), true)
equal("preview marks snapshot", snapshot(s).preview, true)
equal("preview opens with its message", snapshot(s).feedback,
  "Preview · nothing is blocked or saved. Real blocks pause while this window is open.")
equal("the preview message is not a rejection", snapshot(s).rejected, nil)
local previewRendersBeforeHide = #s.rendered
equal("hide is refused for a preview", a.dispatch({ action = "hide" }), false)
equal("planned is refused for a preview", a.dispatch({ action = "planned" }), false)
equal("a preview never locks", s.locked, nil)
equal("a refused hide does not hide the view", s.hidden, 0)
equal("a refused hide renders nothing", #s.rendered, previewRendersBeforeHide)
equal("show is false without a live proof", a.show(), false)
local previewFocus = s.focused
a.onDistractionBlocked({ url = "https://www.youtube.com/" })
equal("onDistractionBlocked does not focus a preview", s.focused, previewFocus)
local previewRenders = #s.rendered
a.setNotice("ignored in preview")
equal("setNotice does not touch a preview", #s.rendered, previewRenders)
equal("activate is ignored during preview", a.activate({ url = "https://www.youtube.com/" }, rel), false)
equal("ignored activate keeps preview alive", a.isPreviewing(), true)
equal("ignored activate does not release", s.releases, 0)
equal("preview can be closed after ignored activate", a.dispatch({ action = "closePreview" }), true)
equal("closed preview ends test mode", a.isPreviewing(), false)
equal("activate works after preview closes", a.activate({ url = "https://www.youtube.com/" }, rel), true)
equal("activate makes the action active", a.isActive(), true)
equal("activate renders a live snapshot", snapshot(s).preview, false)
equal("activate renders no attachments", #snapshot(s).attachments, 0)
equal("activate shows no feedback", snapshot(s).feedback, nil)
equal("activate does not release", s.releases, 0)
equal("closePreview is ignored during live proof", a.dispatch({ action = "closePreview" }), false)
local liveRenders = #s.rendered
equal("duplicate activate keeps the open session", a.activate({ url = "https://www.youtube.com/" }, rel), true)
equal("duplicate activate keeps one session", #s.rendered, liveRenders)
local liveFocus = s.focused
a.onDistractionBlocked({ url = "https://www.youtube.com/" })
equal("onDistractionBlocked focuses a live session", s.focused, liveFocus + 1)
a.onDistractionBlocked(nil)
equal("onDistractionBlocked without a sighting does not focus", s.focused, liveFocus + 1)
a.onDistractionBlocked()
equal("onDistractionBlocked with no argument does not focus", s.focused, liveFocus + 1)
a.onDistractionBlocked("https://www.youtube.com/")
equal("onDistractionBlocked with a non-table does not focus", s.focused, liveFocus + 1)
check("preview and activate renders never carry options", plainFrom(s, 1))

-- The message set: review and back are gone, every message has exactly its keys.
equal("review is refused", a.dispatch({ action = "review", answers = ART }), false)
equal("back is refused", a.dispatch({ action = "back" }), false)
equal("an unknown field is refused", a.dispatch({ action = "remove", id = 1, path = "/tmp/private" }), false)
equal("capture with a path is refused", a.dispatch({ action = "capture", kind = "upload", path = "/x" }), false)
equal("refused messages start nothing", #s.reviewCalls + #s.mediaCalls, 0)

-- Verify without attachments refuses with "Add evidence first."
equal("verify without attachments is refused", a.dispatch({ action = "verify", answers = ART }), false)
equal("verify without attachments says so", snapshot(s).feedback, "Add evidence first.")
equal("that refusal is a rejection", snapshot(s).rejected, true)
equal("verify without attachments asks no review", #s.reviewCalls, 0)

-- Captures append, in order, with ids that count up.
local notes = { name = "notes.txt", text = "synthetic evidence" }
a.dispatch({ action = "capture", kind = "upload" })
equal("capture busy snapshot", snapshot(s).busy, "upload")
equal("a new capture clears the old feedback", snapshot(s).feedback, nil)
equal("a second capture is refused while busy", a.dispatch({ action = "capture", kind = "photo" }), false)
equal("verify is refused while busy", a.dispatch({ action = "verify", answers = ART }), false)
equal("remove is refused while busy", a.dispatch({ action = "remove", id = 1 }), false)
s.mediaCalls[1].done(notes, nil)
equal("capture appends one attachment", #snapshot(s).attachments, 1)
equal("a single text file label uses its type", snapshot(s).attachments[1].name, "txt")
equal("the original filename stays in the snapshot", snapshot(s).attachments[1].sourceName, "notes.txt")
equal("the attachment carries its capture kind", snapshot(s).attachments[1].kind, "upload")
equal("the attachment carries its file type", snapshot(s).attachments[1].fileType, "txt")
equal("the first id is 1", snapshot(s).attachments[1].id, 1)
local screen = { name = "screen.png", imagePaths = { "/private/screen.png" } }
attach(a, s, "screenshot", screen)
equal("a second capture appends, never replaces", ids(s), "1,2")
equal("nothing was removed by appending", #s.removed, 0)
a.dispatch({ action = "capture", kind = "photo" })
s.mediaCalls[3].done(nil, "Camera unavailable.")
equal("a failed capture keeps the attachments", ids(s), "1,2")
equal("a failed capture reports its error", snapshot(s).feedback, "Camera unavailable.")
equal("a failed capture is a rejection", snapshot(s).rejected, true)
a.dispatch({ action = "capture", kind = "photo" })
s.mediaCalls[4].done(nil, nil)
equal("a cancelled capture keeps the attachments", ids(s), "1,2")
equal("captures do not release", s.releases, 0)
local fields = {}
for key in pairs(snapshot(s).attachments[2]) do fields[#fields + 1] = key end
table.sort(fields)
equal("an attachment carries display and source metadata", table.concat(fields, ","), "fileType,id,kind,name,sourceName")
check("the snapshot holds no path", not hasPath(snapshot(s)))

-- Remove by id; ids are never reused.
equal("remove of an unknown id is refused", a.dispatch({ action = "remove", id = 9 }), false)
equal("remove with a string id is refused", a.dispatch({ action = "remove", id = "1" }), false)
equal("remove by id succeeds", a.dispatch({ action = "remove", id = 1 }), true)
equal("remove takes only that attachment", ids(s), "2")
equal("remove disposes of its evidence", s.removed[1], notes)
equal("remove clears feedback", snapshot(s).feedback, nil)
attach(a, s, "upload", { name = "more.txt", text = "x" })
equal("a removed id is never reused", ids(s), "2,3")
equal("remove does not release", s.releases, 0)

-- Recording: finish, a failed finish, cancel, and a late file after cancel.
a.dispatch({ action = "capture", kind = "record" })
local record = s.mediaCalls[#s.mediaCalls]
record.finishError = "Try finishing again."
equal("failed finish allows retry", a.dispatch({ action = "finishRecording" }), false)
equal("failed finish clears preparation state", snapshot(s).finishing, false)
equal("failed finish reports feedback", snapshot(s).feedback, record.finishError)
record.finishError = nil
equal("record can be finished", a.dispatch({ action = "finishRecording" }), true)
equal("recording preparation is visible", snapshot(s).finishing, true)
equal("duplicate finish rejected", a.dispatch({ action = "finishRecording" }), false)
equal("finish reaches media handle once per attempt", record.finishRequests, 2)
equal("cancel succeeds while preparing a recording", a.dispatch({ action = "cancelCapture" }), true)
equal("cancel stops recording", record.stopped, true)
equal("cancel returns to idle", snapshot(s).busy, nil)
equal("cancel clears finishing", snapshot(s).finishing, false)
equal("cancel keeps every attachment", ids(s), "2,3")
local cancelledEvidence = { name = "cancelled", text = "stale" }
record.done(cancelledEvidence)
equal("late cancelled evidence disposed", s.removed[#s.removed], cancelledEvidence)
equal("late cancelled evidence is not attached", ids(s), "2,3")
equal("cancelCapture without a capture is refused", a.dispatch({ action = "cancelCapture" }), false)

-- One review: the answers and every attachment's evidence, in order.
a.dispatch({ action = "verify", answers = { activity = "work", task = "Draft" } })
equal("verify asks one review", #s.reviewCalls, 1)
equal("verify busy snapshot", snapshot(s).busy, "verify")
local call = s.reviewCalls[1]
equal("the review gets the normalized answers", call.answers.activity, "work")
equal("the review gets every attachment", #call.evidence, 2)
equal("in order: first", call.evidence[1].name, "screen.png")
equal("in order: second", call.evidence[2].name, "more.txt")
check("the review gets copies", call.evidence[1] ~= screen and call.evidence[1].imagePaths[1] == "/private/screen.png")
equal("cancelCapture cannot cancel verification", a.dispatch({ action = "cancelCapture" }), false)
equal("a second verify while busy is refused", a.dispatch({ action = "verify", answers = ART }), false)
call.done({ verified = false, feedback = "Show the finished draft." })
equal("rejection keeps attachments", ids(s), "2,3")
equal("rejection exposes Codex's feedback", snapshot(s).feedback, "Show the finished draft.")
equal("rejection is marked rejected", snapshot(s).rejected, true)
equal("rejected verification does not release", s.releases, 0)
equal("rejected verification shows no success notice", s.notices, 0)

-- Notices from lockdown or saving sit ahead of the session's own feedback.
a.setNotice("Input lock is unavailable.")
equal("notice comes before session feedback", snapshot(s).feedback, "Input lock is unavailable. Show the finished draft.")
local noticeRenders = #s.rendered
a.setNotice("Input lock is unavailable.")
equal("an unchanged notice does not re-render", #s.rendered, noticeRenders)
a.setNotice(nil)
equal("clearing the notice keeps session feedback", snapshot(s).feedback, "Show the finished draft.")

-- A bad answer is refused before any review; a review error is shown as a rejection.
equal("answers that do not normalize are refused", a.dispatch({ action = "verify", answers = {} }), false)
equal("the reason is shown", snapshot(s).feedback, "activity required")
equal("no review was asked", #s.reviewCalls, 1)
a.dispatch({ action = "verify", answers = ART })
s.reviewCalls[2].done(nil, "Codex review timed out. Retry.")
equal("a failed review reports its error", snapshot(s).feedback, "Codex review timed out. Retry.")
equal("a failed review is a rejection", snapshot(s).rejected, true)
equal("a failed review keeps attachments", ids(s), "2,3")
equal("a failed review shows no success notice", s.notices, 0)

-- A live success releases once and removes every attachment.
local removedBefore = #s.removed
a.dispatch({ action = "verify", answers = ART })
s.reviewCalls[3].done({ verified = true, feedback = "Verified" })
equal("verified proof releases exactly once", s.releases, 1)
equal("live release reports verification explicitly", s.releaseValue.verified, true)
equal("release ends the active session", a.isActive(), false)
equal("success closes view", s.closed > 0, true)
equal("success removes every attachment", #s.removed, removedBefore + 2)
equal("success shows the notice once", s.notices, 1)
s.reviewCalls[3].done({ verified = true })
equal("a duplicate success callback shows no extra notice", s.notices, 1)
a.stop()
equal("stop clears the notice after completion", s.noticeHides, 1)
a.setNotice("after release")
equal("setNotice after release is ignored", snapshot(s).feedback, nil)
equal("dispatch after release is refused", a.dispatch({ action = "capture", kind = "upload" }), false)

-- Five attachments refuse a sixth; the image and text limits refuse and remove the new evidence.
do
  local g, w, relG = fixture()
  g.activate(nil, relG)
  for i = 1, 5 do attach(g, w, "upload", { name = "n" .. i .. ".txt", text = "t" }) end
  equal("five attachments", ids(w), "1,2,3,4,5")
  local calls = #w.mediaCalls
  equal("a sixth capture is refused", g.dispatch({ action = "capture", kind = "upload" }), false)
  equal("a refused sixth starts no capture", #w.mediaCalls, calls)
  g.stop()

  local h, x, relH = fixture()
  h.activate(nil, relH)
  local frames = {}
  for i = 1, 10 do frames[i] = "/private/frame-" .. i .. ".png" end
  attach(h, x, "record", { name = "video.mov", imagePaths = frames, duration = 30 })
  local tooMany = { name = "three.png", imagePaths = { "/private/a", "/private/b", "/private/c" } }
  attach(h, x, "upload", tooMany)
  equal("more than 12 images is refused", ids(x), "1")
  equal("the refused evidence is removed", x.removed[#x.removed], tooMany)
  equal("the limit says so", x.rendered[#x.rendered].feedback,
    "That would be more than Codex can check at once. Remove an attachment first.")
  equal("the limit is a rejection", x.rendered[#x.rendered].rejected, true)
  attach(h, x, "upload", { name = "two.png", imagePaths = { "/private/a", "/private/b" } })
  equal("exactly 12 images is accepted (a refused capture takes no id)", ids(x), "1,2")
  equal("an accepted capture clears the limit message", x.rendered[#x.rendered].feedback, nil)
  h.stop()

  local k, y, relK = fixture()
  k.activate(nil, relK)
  attach(k, y, "upload", { name = "big.txt", text = string.rep("a", 40 * 1024) })
  local overText = { name = "more.txt", text = string.rep("b", 30 * 1024) }
  attach(k, y, "upload", overText)
  equal("more than 64 KiB of text is refused", ids(y), "1")
  equal("the refused text is removed", y.removed[#y.removed], overText)
  attach(k, y, "upload", { name = "fits.txt", text = string.rep("c", 24 * 1024) })
  equal("exactly 64 KiB of text is accepted", ids(y), "1,2")
  k.stop()
end

-- A session left open by a release saved late answers the next activation: verification calls the newest release.
do
  local g, w = fixture()
  local calls = {}
  local function first() calls[#calls + 1] = "first"; return false end
  local function second() calls[#calls + 1] = "second"; return true end
  g.activate(nil, first)
  attach(g, w, "upload", { name = "proof.txt", text = "artifact" })
  g.dispatch({ action = "verify", answers = ART })
  w.reviewCalls[1].done({ verified = true })
  equal("an unsaved release shows no success notice", w.notices, 0)
  equal("an unsaved release keeps the session", g.isActive(), true)
  equal("an unsaved release shows the retry message", snapshot(w).feedback,
    "Proof accepted. The block is still active because settings could not be updated. Retry verification.")
  equal("an unsaved release keeps the attachments", ids(w), "1")
  equal("an unsaved release does not close the view", w.closed, 0)
  equal("an unsaved release removes nothing", #w.removed, 0)
  local renders = #w.rendered
  equal("a new activation is taken over by the open session", g.activate(nil, second), true)
  equal("taking over does not render a new session", #w.rendered, renders)
  g.dispatch({ action = "verify", answers = ART })
  w.reviewCalls[2].done({ verified = true })
  equal("verification calls the newest release", calls[#calls], "second")
  equal("two releases in total", #calls, 2)
  equal("the session ended", g.isActive(), false)
  equal("view closes only after a successful release", w.closed, 1)
end

-- A review started for the previous activation cannot release the newer one.
do
  local g, w = fixture()
  local releases = 0
  g.activate(nil, function() return false end)
  attach(g, w, "upload", { name = "proof.txt", text = "artifact" })
  g.dispatch({ action = "verify", answers = ART })
  w.reviewCalls[1].done({ verified = true })

  g.dispatch({ action = "verify", answers = ART })
  local stale = w.reviewCalls[2]
  g.activate(nil, function() releases = releases + 1; return true end)
  equal("a rebind cancels the old verification", stale.stopped, true)
  stale.done({ verified = true })
  equal("the old verification cannot release the newer activation", releases, 0)
  equal("the newer activation is still open", g.isActive(), true)

  g.dispatch({ action = "verify", answers = ART })
  w.reviewCalls[3].done({ verified = true })
  equal("a fresh review releases the current activation", releases, 1)
end

-- Stale callbacks: a review or capture outlived by a stop or a closed preview changes nothing.
do
  local b, t, relB = fixture()
  b.activate(nil, relB)
  attach(b, t, "upload", { name = "proof.txt", text = "artifact" })
  b.dispatch({ action = "verify", answers = ART })
  local late = t.reviewCalls[1]
  b.stop()
  equal("stop cancels the running review", late.stopped, true)
  late.done({ verified = true })
  equal("a stale verification cannot release", t.releases, 0)
  equal("a stale verification shows no success notice", t.notices, 0)
  equal("stop never releases", t.releases, 0)

  local c, u = fixture()
  c.preview()
  c.dispatch({ action = "capture", kind = "upload" })
  local picker = u.mediaCalls[1]
  c.dispatch({ action = "closePreview" })
  equal("closing a preview cancels its capture", picker.stopped, true)
  local lateFile = { name = "late.txt", text = "late" }
  picker.done(lateFile)
  equal("a late file is disposed", u.removed[#u.removed], lateFile)

  local d, v, relD = fixture()
  d.activate(nil, relD)
  d.dispatch({ action = "capture", kind = "record" })
  local rec = v.mediaCalls[1]
  rec.done({ name = "first.mov", imagePaths = { "/private/f" }, duration = 3 })
  rec.done({ name = "twice.mov", imagePaths = { "/private/g" }, duration = 3 })
  equal("a callback counts once", ids(v), "1")
  d.stop()
end

-- A start that fails or throws shows a rejection and leaves the session idle.
do
  local f, z, relF = fixture()
  f.activate(nil, relF)
  local media = { start = function() return nil, "Allow Screen Recording." end, remove = function() end }
  local g = makeAction({ view = fakeView(z) }, { review = {}, media = media })
  g.activate(nil, relF)
  equal("a failed start is refused", g.dispatch({ action = "capture", kind = "screenshot" }), false)
  equal("a failed start says why", snapshot(z).feedback, "Allow Screen Recording.")
  equal("a failed start leaves the session idle", snapshot(z).busy, nil)
  local throwing = makeAction({ view = fakeView(z) }, { review = {}, media = { start = function() error("boom") end } })
  throwing.activate(nil, relF)
  throwing.dispatch({ action = "capture", kind = "upload" })
  equal("a throwing start shows a retry", snapshot(z).feedback, "That step could not start. Try again.")
  f.stop(); g.stop(); throwing.stop()
end

do
  local f, z, relF = fixture()
  f.activate(nil, relF)
  f.dispatch({ action = "capture", kind = "paste" })
  equal("paste is busy while it reads", snapshot(z).busy, "paste")
  equal("a second paste is refused while busy", f.dispatch({ action = "capture", kind = "paste" }), false)
  z.mediaCalls[1].done({ name = "Screenshot.png", imagePaths = { "/private/p" } }, nil)
  equal("a pasted image is named screenshot", snapshot(z).attachments[1].name, "screenshot")
  f.dispatch({ action = "capture", kind = "paste" })
  z.mediaCalls[2].done(nil, "Copy a screenshot first, then press Cmd+V.")
  equal("an empty clipboard says so", snapshot(z).feedback, "Copy a screenshot first, then press Cmd+V.")
  equal("an empty clipboard keeps the attachments", ids(z), "1")
  f.stop()
end

-- Resume after a restart starts afresh with the resume message.
local d, v, relD = fixture()
equal("resume restores the proof", d.resume(relD), true)
equal("resume makes the action active", d.isActive(), true)
equal("resume shows no attachments", #snapshot(v).attachments, 0)
equal("resume shows the resume message", snapshot(v).feedback, "Please describe the activity again to resume verification.")
equal("the resume message is not a rejection", snapshot(v).rejected, nil)
equal("resume does not release", v.releases, 0)
equal("resume renders once", #v.rendered, 1)
equal("resume's first render passes no options", v.extras[1], 0)
equal("resume locks step 1", v.locked, true)
equal("resume does not focus", v.focused, 0)
local resumedRenders = #v.rendered
equal("resume while active is accepted", d.resume(relD), true)
equal("resume while active keeps the session", #v.rendered, resumedRenders)
d.setNotice("Saving is failing.")
equal("notice comes before the resume message", snapshot(v).feedback,
  "Saving is failing. Please describe the activity again to resume verification.")
equal("a notice takes the warning style", snapshot(v).rejected, true)
attach(d, v, "upload", { name = "r.txt", text = "x" })
check("later renders of a resumed session pass no options", #v.rendered > 2 and plainFrom(v, 2))
d.onDistractionBlocked({ url = "https://www.youtube.com/" })
equal("a blocked sighting focuses a resumed session", v.focused, 1)
d.stop()
equal("stop closes the view", v.closed, 1)
equal("stop never releases", v.releases, 0)
equal("stop ends the session", d.isActive(), false)

-- Resume ends a preview that was open.
local d2, v2, relD2 = fixture()
d2.preview()
attach(d2, v2, "upload", { name = "p.txt", text = "x" })
equal("resume during preview is accepted", d2.resume(relD2), true)
equal("resume ends the preview", d2.isPreviewing(), false)
equal("resume replaces the preview with a live session", snapshot(v2).preview, false)
equal("the resumed session is locked", v2.locked, true)
check("the preview's renders carried no options", plainFrom(v2, 1, #v2.rendered - 1))
equal("the preview's attachment was removed", #v2.removed, 1)
d2.stop()

-- A preview success saves nothing and releases nothing; its attachments are removed.
local e, w = fixture()
e.preview()
attach(e, w, "upload", { name = "preview.txt", text = "synthetic" })
attach(e, w, "screenshot", { name = "preview.png", imagePaths = { "/private/p" } })
e.dispatch({ action = "verify", answers = ART })
w.reviewCalls[1].done({ verified = true, feedback = "Looks like a real session." })
equal("preview never releases", w.releases, 0)
equal("preview completion is visible", snapshot(w).verified, true)
equal("preview completion shows Codex's feedback", snapshot(w).feedback, "Preview · Looks like a real session.")
equal("preview completion is not a rejection", snapshot(w).rejected, nil)
equal("preview completion removes the attachments", #snapshot(w).attachments, 0)
equal("preview completion disposed of both", #w.removed, 2)
equal("preview stays open after a success", e.isPreviewing(), true)
attach(e, w, "upload", { name = "again.txt", text = "x" })
equal("a new capture clears verified", snapshot(w).verified, nil)
equal("ids keep counting in a preview", snapshot(w).attachments[1].id, 3)
equal("preview closes on request", e.dispatch({ action = "closePreview" }), true)
equal("preview close ends test mode", e.isPreviewing(), false)
equal("preview dismissal tears down view", w.closed, 1)
equal("closing a preview removes its attachments", #w.removed, 3)
equal("closed preview cannot accept actions", e.dispatch({ action = "capture", kind = "upload" }), false)

-- A preview requested during a live proof focuses the proof instead.
local p, pp, relP = fixture()
p.activate(nil, relP)
local focusBefore = pp.focused
equal("preview during a live proof is refused", p.preview(), false)
equal("refused preview focuses the live proof", pp.focused, focusBefore + 1)
p.stop()

-- A shutdown removes owned evidence and leaves the action active for the trigger to resume.
local f, z, relF = fixture()
f.activate(nil, relF)
local owned = { name = "owned.txt", text = "temporary" }
attach(f, z, "upload", owned)
f.stop()
equal("shutdown removes owned evidence", z.removed[1], owned)
equal("shutdown never releases", z.releases, 0)

-- Hide only takes the window away: the session and any running review or recording carry on.
do
  local k, q, relK = fixture()
  equal("show is false before anything is live", k.show(), false)
  equal("hide is refused with no session", k.dispatch({ action = "hide" }), false)
  equal("planned is refused with no session", k.dispatch({ action = "planned" }), false)
  k.activate(nil, relK)
  equal("activation locks step 1", q.locked, true)
  equal("hide is refused before step 1 is complete", k.dispatch({ action = "hide" }), false)
  equal("a locked hide does not reach the view", q.hidden, 0)
  equal("planned with an extra key is rejected", k.dispatch({ action = "planned", now = true }), false)
  equal("a rejected planned keeps the lock", q.locked, true)
  local plannedRenders = #q.rendered
  equal("planned completes step 1", k.dispatch({ action = "planned" }), true)
  equal("planned releases the lock", q.locked, false)
  equal("planned renders nothing", #q.rendered, plannedRenders)
  equal("planned again is harmless", k.dispatch({ action = "planned" }), true)
  equal("a later activation of the open session is accepted", k.activate(nil, relK), true)
  equal("and does not lock again", q.locked, false)
  local renders = #q.rendered
  equal("hide on a live session returns true", k.dispatch({ action = "hide" }), true)
  equal("hide reaches the view once", q.hidden, 1)
  equal("hide renders nothing", #q.rendered, renders)
  equal("hide keeps the proof active", k.isActive(), true)
  equal("hide with an extra key is rejected", k.dispatch({ action = "hide", now = true }), false)
  equal("a rejected hide does not reach the view", q.hidden, 1)
  local focused = q.focused
  k.onDistractionBlocked({ url = "https://www.youtube.com/" })
  equal("a blocked distraction after a hide focuses the view", q.focused, focused + 1)
  equal("show focuses a live proof", k.show(), true)
  equal("show called view.focus", q.focused, focused + 2)

  attach(k, q, "upload", { name = "a.txt", text = "x" })
  k.dispatch({ action = "verify", answers = ART })
  equal("hide while Codex is checking returns true", k.dispatch({ action = "hide" }), true)
  equal("hide while checking does not stop the review", q.reviewCalls[1].stopped, false)
  q.reviewCalls[1].done({ verified = false, feedback = "No." })
  equal("the review finishes after a hide", snapshot(q).feedback, "No.")

  k.dispatch({ action = "capture", kind = "record" })
  local recording = q.mediaCalls[#q.mediaCalls]
  equal("hide while recording returns true", k.dispatch({ action = "hide" }), true)
  equal("hide while recording keeps it running", recording.stopped, false)
  equal("hide while recording keeps the busy state", snapshot(q).busy, "record")
  equal("the recording can still be finished", k.dispatch({ action = "finishRecording" }), true)
  equal("hide never releases", q.releases, 0)
  k.stop()
  equal("show is false once the session is stopped", k.show(), false)
end

-- toggleWindow in each of its cases.
do
  local k, q, relK = fixture()
  equal("toggle with nothing open opens a preview", k.toggleWindow(), "opened")
  equal("the toggle's preview is open", k.isPreviewing(), true)
  equal("toggle during a preview closes it", k.toggleWindow(), "closed")
  equal("the toggle closed the preview", k.isPreviewing(), false)
  equal("the closed preview tore down the view", q.closed, 1)

  k.activate(nil, relK)
  q.showing = true
  local hidden, lockedFocus = q.hidden, q.focused
  equal("toggle before step 1 is complete does nothing", k.toggleWindow(), false)
  check("a locked toggle leaves the view alone", q.hidden == hidden and q.focused == lockedFocus)
  k.dispatch({ action = "planned" })
  equal("toggle on a showing live window hides it", k.toggleWindow(), "hidden")
  equal("hiding reached the view", q.hidden, hidden + 1)
  equal("toggling a hide keeps the proof", k.isActive(), true)
  local focused = q.focused
  equal("toggle on a hidden live window shows it", k.toggleWindow(), "shown")
  equal("showing reached view.focus", q.focused, focused + 1)
  q.showing = false
  equal("toggle on a never-shown live window shows it", k.toggleWindow(), "shown")
  equal("never-shown reached view.focus", q.focused, focused + 2)

  for _, kind in ipairs({ "screenshot", "photo", "upload" }) do
    k.dispatch({ action = "capture", kind = kind })
    local before = { focused = q.focused, hidden = q.hidden }
    q.showing = true
    equal("toggle during a " .. kind .. " does nothing", k.toggleWindow(), false)
    check("toggle during a " .. kind .. " leaves the view alone", q.focused == before.focused and q.hidden == before.hidden)
    k.dispatch({ action = "cancelCapture" })
  end
  -- A screen recording: the shortcut is Stop, and the window comes back when the recording is ready.
  k.dispatch({ action = "capture", kind = "record" })
  local recording = q.mediaCalls[#q.mediaCalls]
  q.showing = false
  local before = { focused = q.focused, hidden = q.hidden }
  equal("toggle during a screen recording finishes it", k.toggleWindow(), "shown")
  equal("the toggle asked media to finish", recording.finishRequests, 1)
  equal("the recording is being prepared", snapshot(q).finishing, true)
  check("the toggle left the view to the snapshot", q.focused == before.focused and q.hidden == before.hidden)
  equal("toggle while the recording is prepared does nothing", k.toggleWindow(), false)
  equal("no second finish", recording.finishRequests, 1)
  recording.done(nil, "The screen recording stopped unexpectedly. Try again.")
  equal("after the recording toggling works again", k.toggleWindow(), "shown")
  k.dispatch({ action = "capture", kind = "record" })
  recording = q.mediaCalls[#q.mediaCalls]
  recording.finishError = "Couldn’t finish the recording. Try again."
  equal("a finish that fails returns false", k.toggleWindow(), false)
  equal("and says why", snapshot(q).feedback, recording.finishError)
  k.stop()

  local m = fixture()
  m.preview()
  m.dispatch({ action = "capture", kind = "upload" })
  equal("toggle during a preview's file picker does nothing", m.toggleWindow(), false)
  equal("the preview stays open", m.isPreviewing(), true)
  m.stop()

end

-- The Hide tooltip's shortcut: every snapshot carries host.showShortcut, live and preview, or nil without it.
do
  local k, q, krel = fixture("⌃⌥⌘P")
  k.preview()
  equal("a preview snapshot carries the shortcut", snapshot(q).shortcut, "⌃⌥⌘P")
  k.dispatch({ action = "closePreview" })
  k.activate({ url = "https://www.youtube.com/" }, krel)
  equal("a live snapshot carries the shortcut", snapshot(q).shortcut, "⌃⌥⌘P")
  k.setNotice("Saving failed.")
  equal("a re-render keeps the shortcut", snapshot(q).shortcut, "⌃⌥⌘P")
  attach(k, q, "upload", { name = "a.txt", text = "x" })
  equal("a snapshot with attachments carries the shortcut", snapshot(q).shortcut, "⌃⌥⌘P")
  k.stop()

  local n, nq, nrel = fixture()
  n.preview()
  equal("without host.showShortcut a preview snapshot has none", snapshot(nq).shortcut, nil)
  n.dispatch({ action = "closePreview" })
  n.activate(nil, nrel)
  equal("without host.showShortcut a live snapshot has none", snapshot(nq).shortcut, nil)
  n.stop()
end

do
  local g, gs, grel = fixture()
  g.activate({ url = "https://www.youtube.com/" }, grel)
  attach(g, gs, "upload", { name = "g.txt", text = "x" })
  check("activate's renders carry no options", plainFrom(gs, 1))
  g.stop()
  g.resume(grel)
  local first = #gs.rendered
  equal("a resume after stop locks again", gs.locked, true)
  g.stop()
  g.activate(nil, grel)
  check("resume and activate renders carry no options", plainFrom(gs, first))
  g.stop()
end

-- A preview uses inline feedback, and a notice failure cannot undo a completed release.
do
  local p, ps = fixture()
  p.preview()
  attach(p, ps, "upload", { name = "proof.txt", text = "work" })
  equal("an upload alone shows no success notice", ps.notices, 0)
  p.dispatch({ action = "verify", answers = ART })
  ps.reviewCalls[1].done({ verified = true })
  equal("a preview shows no desktop success notice", ps.notices, 0)
  equal("a preview retains inline success", snapshot(ps).verified, true)
  p.stop()

  local q, qs, release = fixture()
  q.activate(nil, release)
  attach(q, qs, "upload", { name = "proof.txt", text = "work" })
  qs.noticeError = true
  q.dispatch({ action = "verify", answers = ART })
  local ok = pcall(qs.reviewCalls[1].done, { verified = true })
  check("a notice failure never escapes completion", ok)
  equal("a notice failure leaves the block released", qs.releases, 1)
  equal("a notice failure leaves the action inactive", q.isActive(), false)
end

-- Display names count only attachments of the same file type and are recomputed after removal.
do
  local n, ns, release = fixture()
  n.activate(nil, release)
  attach(n, ns, "screenshot", { name = "Desktop capture.png", imagePaths = { "/private/a.png" } })
  attach(n, ns, "record", { name = "Session.mov", imagePaths = { "/private/v1.png" }, duration = 30 })
  local items = snapshot(ns).attachments
  equal("one screenshot keeps its plain type name", items[1].name, "screenshot")
  equal("one video keeps its plain type name", items[2].name, "video")
  equal("video type is explicit", items[2].fileType, "video")
  equal("source filename remains available", items[1].sourceName, "Desktop capture.png")

  attach(n, ns, "screenshot", { name = "Second.png", imagePaths = { "/private/b.png" } })
  items = snapshot(ns).attachments
  equal("first duplicate screenshot is numbered", items[1].name, "screenshot1")
  equal("mixed video stays unnumbered", items[2].name, "video")
  equal("second duplicate screenshot is numbered", items[3].name, "screenshot2")

  equal("remove first screenshot", n.dispatch({ action = "remove", id = 1 }), true)
  items = snapshot(ns).attachments
  equal("single remaining screenshot loses its suffix", items[2].name, "screenshot")
  equal("video remains unnumbered after removal", items[1].name, "video")

  attach(n, ns, "upload", { name = "proof.pdf", text = "one" })
  attach(n, ns, "upload", { name = "second.pdf", text = "two" })
  items = snapshot(ns).attachments
  equal("same extension uploads are grouped by file type", items[3].name .. "," .. items[4].name, "pdf1,pdf2")
  n.dispatch({ action = "verify", answers = ART })
  local evidence = ns.reviewCalls[1].evidence
  equal("review keeps the original video filename", evidence[1].name, "Session.mov")
  equal("review keeps the original screenshot filename", evidence[2].name, "Second.png")
  equal("review keeps uploaded filenames", evidence[3].name .. "," .. evidence[4].name, "proof.pdf,second.pdf")
  ns.reviewCalls[1].done({ verified = true })
end

-- Meditation: a recording and the local eye check, with fake picker, eye check and settings. `hs` stays nil.
local ASKED_DAY, USED_UNTIL = "focus.meditation.askedDay.v1", "focus.meditation.usedUntil.v1"
local UNREADABLE = "The eye check could not run. Try again."
local RETRY = "Proof accepted. The block is still active because settings could not be updated. Retry verification."
local TODAY = os.date("%Y-%m-%d")

local function meditating(stored)
  local state = { rendered = {}, extras = {}, options = {}, closed = 0, focused = 0, hidden = 0, bound = 0,
    removed = {}, discarded = {}, picks = {}, checks = {}, reviews = 0, releases = 0, releaseResult = true,
    notices = 0, showing = false, stored = stored or {}, writes = 0 }
  local function handle(call, list)
    call.stop = function() call.stopped = true end
    call.stopped = false
    list[#list + 1] = call
    return call
  end
  local deps = {
    review = {
      normalize = function(answers) return { activity = answers.activity } end,
      start = function(_, _, done)
        state.reviews, state.reviewDone = state.reviews + 1, done
        return { stop = function() end }
      end,
    },
    media = {
      start = function(_, done) state.mediaDone = done; return { stop = function() end } end,
      remove = function(evidence) state.removed[#state.removed + 1] = evidence end,
    },
    picker = {
      start = function(source, done) return handle({ source = source, done = done }, state.picks) end,
      remove = function(recording) state.discarded[#state.discarded + 1] = recording end,
    },
    eyeCheck = {
      start = function(path, options, onProgress, done)
        local call = handle({ path = path, options = options, progress = onProgress, done = done }, state.checks)
        if state.setup then onProgress("setup") else onProgress("verify", 0) end
        return call
      end,
    },
    successNotice = { show = function() state.notices = state.notices + 1 end, hide = function() end },
  }
  local settings = {
    get = function(key) return state.stored[key] end,
    set = function(key, value) state.writes = state.writes + 1; state.stored[key] = value end,
    clear = function(key) state.stored[key] = nil end,
  }
  local host = { view = fakeView(state), log = function() end, settings = settings }
  local function release(result)
    state.releases, state.releaseValue = state.releases + 1, result
    return state.releaseResult
  end
  return makeAction(host, deps), state, release
end

local function choose(action, state, source, recording)
  action.dispatch({ action = "chooseRecording", source = source })
  state.picks[#state.picks].done(recording)
end
local function clip(name, source) return { path = "/private/" .. name, name = name, source = source or "photos" } end
local function pass(epoch)
  return { verified = true, summary = "Eyes closed for 99% of it.", problems = {}, recorded_end_epoch = epoch }
end
local CHECK = { action = "verifyRecording" }

-- Choose, cancel at the picker, replace, remove.
do
  local a, s, rel = meditating()
  a.activate(nil, rel)
  equal("activate saves the asked day", s.stored[ASKED_DAY], TODAY)
  equal("no recording yet", snapshot(s).recording, nil)
  equal("verify without a recording is refused", a.dispatch(CHECK), false)
  equal("and says why", snapshot(s).feedback, "Add evidence first.")
  equal("an unknown source is refused", a.dispatch({ action = "chooseRecording", source = "web" }), false)
  equal("an extra key is refused", a.dispatch({ action = "chooseRecording", source = "file", path = "/x" }), false)
  equal("refused choices open no picker", #s.picks, 0)
  a.dispatch({ action = "chooseRecording", source = "photos" })
  equal("Photos is a busy state", snapshot(s).busy, "photos")
  equal("the toggle does nothing while Photos is up", a.toggleWindow(), false)
  equal("a second choice is refused while busy", a.dispatch({ action = "chooseRecording", source = "file" }), false)
  local first = clip("one.mov")
  s.picks[1].done(first)
  equal("the recording is shown", snapshot(s).recording.name, "one.mov")
  equal("with its source", snapshot(s).recording.source, "photos")
  check("the snapshot holds no path", not hasPath(snapshot(s)))
  a.dispatch({ action = "chooseRecording", source = "file" })
  equal("the file picker is a busy state", snapshot(s).busy, "file")
  s.picks[2].done(nil)
  equal("cancel at the picker keeps the recording", snapshot(s).recording.name, "one.mov")
  equal("and discards nothing", #s.discarded, 0)
  a.dispatch({ action = "chooseRecording", source = "file" })
  s.picks[3].done(nil, "Couldn’t open the file picker. Try again.")
  equal("a picker failure is shown", snapshot(s).feedback, "Couldn’t open the file picker. Try again.")
  local second = clip("two.mov", "file")
  choose(a, s, "file", second)
  equal("a new recording replaces the old", snapshot(s).recording.name, "two.mov")
  equal("and the old one is removed", s.discarded[1], first)
  equal("remove succeeds", a.dispatch({ action = "removeRecording" }), true)
  equal("nothing is attached", snapshot(s).recording, nil)
  equal("the removed recording is discarded", s.discarded[2], second)
  equal("remove with nothing attached is refused", a.dispatch({ action = "removeRecording" }), false)

  -- A picker cancelled from the page: stale files go to the picker, attachments stay.
  a.dispatch({ action = "capture", kind = "upload" })
  s.mediaDone({ name = "keep.txt", text = "x" })
  a.dispatch({ action = "chooseRecording", source = "photos" })
  local stale = s.picks[#s.picks]
  equal("cancelCheck cannot cancel a picker", a.dispatch({ action = "cancelCheck" }), false)
  equal("cancelCapture cancels a picker", a.dispatch({ action = "cancelCapture" }), true)
  equal("the picker is stopped", stale.stopped, true)
  equal("a meditation cancel leaves attachments", #snapshot(s).attachments, 1)
  local late = clip("late.mov")
  stale.done(late)
  equal("a late recording is discarded by the picker", s.discarded[#s.discarded], late)
  equal("never by media", #s.removed, 0)
  equal("Codex is refused for meditation", a.dispatch({ action = "verify", answers = { activity = "meditation" } }), false)
  equal("the refusal is shown", snapshot(s).feedback, "Choose a supported activity.")
  equal("no review was asked", s.reviews, 0)
  a.stop()
end

-- Setup, check, progress, cancel, failure, malformed, pass.
do
  local a, s, rel = meditating({ [USED_UNTIL] = 1234 })
  a.activate(nil, rel)
  local recording = clip("sit.mov")
  choose(a, s, "photos", recording)
  equal("cancelCheck with nothing checking is refused", a.dispatch({ action = "cancelCheck" }), false)
  s.setup = true
  equal("verify starts the check", a.dispatch(CHECK), true)
  equal("first-time setup is its own state", snapshot(s).busy, "setup")
  equal("setup has no progress", snapshot(s).progress, nil)
  equal("the check gets the path", s.checks[1].path, recording.path)
  equal("the asked day", s.checks[1].options.askedDay, TODAY)
  equal("and used-until", s.checks[1].options.usedUntil, 1234)
  equal("cancelCapture cannot cancel a check", a.dispatch({ action = "cancelCapture" }), false)
  equal("remove is refused while checking", a.dispatch({ action = "removeRecording" }), false)
  local progress = s.checks[1].progress
  progress("verify", 0)
  equal("the check follows setup", snapshot(s).busy, "check")
  equal("at zero", snapshot(s).progress, 0)
  local renders = #s.rendered
  progress("verify", 0.004)
  equal("a small move renders nothing", #s.rendered, renders)
  progress("verify", 0.01)
  equal("a hundredth renders", #s.rendered, renders + 1)
  progress("verify", 0.42)
  equal("progress is reported", snapshot(s).progress, 0.42)
  progress("verify", 7)
  equal("progress is capped", snapshot(s).progress, 1)
  equal("cancel stops the check", a.dispatch({ action = "cancelCheck" }), true)
  equal("the check is stopped", s.checks[1].stopped, true)
  equal("idle again", snapshot(s).busy, nil)
  equal("without progress", snapshot(s).progress, nil)
  equal("keeping the recording", snapshot(s).recording.name, "sit.mov")
  renders = #s.rendered
  progress("verify", 0.9)
  s.checks[1].done(pass(2000))
  equal("stale callbacks after cancel render nothing", #s.rendered, renders)
  equal("and release nothing", s.releases, 0)

  s.setup = false
  a.dispatch(CHECK)
  equal("a prepared check starts at check", snapshot(s).busy, "check")
  s.checks[2].done({ verified = false, summary = "Not yet.", problems = { { message = "Eyes were open." } } })
  equal("a failure lists its problems", snapshot(s).feedback, "Not yet.\n\nEyes were open.")
  equal("as a rejection", snapshot(s).rejected, true)
  a.dispatch(CHECK)
  s.checks[3].done({ verified = true })
  equal("a malformed result never passes", snapshot(s).feedback, UNREADABLE)
  a.dispatch(CHECK)
  s.checks[4].done(nil, "The eye check took too long. Try again.")
  equal("a check error is shown", snapshot(s).feedback, "The eye check took too long. Try again.")
  equal("nothing was released", s.releases, 0)
  equal("nothing was saved as used", s.stored[USED_UNTIL], 1234)

  a.dispatch(CHECK)
  s.checks[5].done(pass(2000))
  equal("a pass releases once", s.releases, 1)
  equal("as verified", s.releaseValue.verified, true)
  equal("the recording's end is saved", s.stored[USED_UNTIL], 2000)
  equal("the asked day is cleared", s.stored[ASKED_DAY], nil)
  equal("the session ends", a.isActive(), false)
  equal("the success notice shows", s.notices, 1)
  equal("the owned recording is removed", s.discarded[#s.discarded], recording)
end

-- A release that cannot be saved keeps the pass; Verify retries the release without checking again.
do
  local a, s, rel = meditating()
  a.activate(nil, rel)
  choose(a, s, "photos", clip("kept.mov"))
  s.releaseResult = false
  a.dispatch(CHECK)
  s.checks[1].done(pass(3000))
  equal("the retry message shows", snapshot(s).feedback, RETRY)
  equal("the session stays", a.isActive(), true)
  equal("the recording stays", snapshot(s).recording.name, "kept.mov")
  equal("the asked day stays", s.stored[ASKED_DAY], TODAY)
  s.releaseResult = true
  equal("verify retries", a.dispatch(CHECK), true)
  equal("without a second check", #s.checks, 1)
  equal("two release calls", s.releases, 2)
  equal("the session ends after the retry", a.isActive(), false)
end

-- Choosing again or removing clears an accepted result.
do
  local a, s, rel = meditating()
  a.activate(nil, rel)
  s.releaseResult = false
  choose(a, s, "photos", clip("a.mov"))
  a.dispatch(CHECK)
  s.checks[1].done(pass(1))
  choose(a, s, "file", clip("b.mov", "file"))
  a.dispatch(CHECK)
  equal("a new recording is checked", #s.checks, 2)
  s.checks[2].done(pass(2))
  a.dispatch({ action = "removeRecording" })
  choose(a, s, "file", clip("c.mov", "file"))
  a.dispatch(CHECK)
  equal("so is one chosen after a remove", #s.checks, 3)
  a.stop()
end

-- A newer activation inherits neither a running check nor a pass.
do
  local a, s = meditating()
  local releases = 0
  local function newer() releases = releases + 1; return true end
  a.activate(nil, function() return false end)
  choose(a, s, "photos", clip("old.mov"))
  a.dispatch(CHECK)
  a.activate(nil, newer)
  equal("a rebind cancels the running check", s.checks[1].stopped, true)
  s.checks[1].done(pass(1))
  equal("the old check cannot release the newer block", releases, 0)
  a.activate(nil, function() return false end)
  a.dispatch(CHECK)
  s.checks[2].done(pass(1))
  a.activate(nil, newer)
  a.dispatch(CHECK)
  equal("an old pass is checked again", #s.checks, 3)
  equal("and releases nothing by itself", releases, 0)
  a.stop()
end

-- Resume and preview: which day is asked, and what is saved.
do
  local a, s, rel = meditating({ [ASKED_DAY] = "2026-01-02" })
  a.resume(rel)
  choose(a, s, "photos", clip("r.mov"))
  a.dispatch(CHECK)
  equal("resume reads the asked day", s.checks[1].options.askedDay, "2026-01-02")
  a.stop()
  equal("stop cancels the check", s.checks[1].stopped, true)
  equal("stop removes the owned recording", #s.discarded, 1)
  equal("stop keeps the asked day", s.stored[ASKED_DAY], "2026-01-02")
  s.checks[1].done(pass(5))
  equal("a stale check after stop releases nothing", s.releases, 0)

  local b, t, relB = meditating({ [ASKED_DAY] = "yesterday" })
  b.resume(relB)
  choose(b, t, "file", clip("m.mov", "file"))
  b.dispatch(CHECK)
  equal("a malformed asked day means today", t.checks[1].options.askedDay, TODAY)
  b.stop()

  local c, u = meditating()
  c.preview()
  choose(c, u, "photos", clip("p.mov"))
  c.dispatch(CHECK)
  equal("a preview asks for today", u.checks[1].options.askedDay, TODAY)
  u.checks[1].done(pass(9))
  equal("a preview pass is visible", snapshot(u).verified, true)
  equal("and says so", snapshot(u).feedback, "Preview · Eyes closed for 99% of it. This recording would be accepted.")
  equal("releasing nothing", u.releases, 0)
  equal("saving nothing", u.writes, 0)
  equal("and dropping the recording", snapshot(u).recording, nil)
  equal("which is removed", #u.discarded, 1)
  choose(c, u, "photos", clip("q.mov"))
  c.dispatch({ action = "closePreview" })
  equal("closing a preview removes its recording", #u.discarded, 2)
  c.preview()
  c.dispatch({ action = "chooseRecording", source = "photos" })
  c.dispatch({ action = "closePreview" })
  equal("closing a preview stops its picker", u.picks[#u.picks].stopped, true)
end

-- A live release by Codex also clears the asked day and the recording.
do
  local a, s, rel = meditating()
  a.activate(nil, rel)
  choose(a, s, "photos", clip("unused.mov"))
  a.dispatch({ action = "capture", kind = "upload" })
  s.mediaDone({ name = "proof.txt", text = "x" })
  a.dispatch({ action = "verify", answers = ART })
  equal("the asked day is saved until the release", s.stored[ASKED_DAY], TODAY)
  s.reviewDone({ verified = true })
  equal("Codex releases", s.releases, 1)
  equal("a Codex release clears the asked day", s.stored[ASKED_DAY], nil)
  equal("and removes the recording", #s.discarded, 1)
end

-- A helper that cannot load breaks only the recording. The real picker needs `hs`, which is nil here.
do
  local state = { rendered = {}, extras = {}, options = {}, closed = 0, focused = 0, hidden = 0, bound = 0 }
  local a = makeAction({ view = fakeView(state) },
    { review = {}, media = { start = function() return { stop = function() end } end, remove = function() end },
      successNotice = { show = function() end, hide = function() end } })
  a.activate(nil, function() return true end)
  equal("a load failure refuses the choice", a.dispatch({ action = "chooseRecording", source = "file" }), false)
  equal("and says the eye check could not run", snapshot(state).feedback, UNREADABLE)
  equal("leaving the session idle", snapshot(state).busy, nil)
  equal("the rest of the proof still works", a.dispatch({ action = "capture", kind = "upload" }), true)
  a.stop()

  local picks = {}
  local b = makeAction({ view = fakeView(state) },
    { review = {}, media = {}, successNotice = { show = function() end, hide = function() end },
      picker = { start = function(_, done) picks[#picks + 1] = done; return { stop = function() end } end,
        remove = function() end } })
  b.activate(nil, function() return true end)
  b.dispatch({ action = "chooseRecording", source = "file" })
  picks[1]({ path = "/private/x.mov", name = "x.mov", source = "file" })
  equal("an eye check that cannot load refuses Verify", b.dispatch({ action = "verifyRecording" }), false)
  equal("with the same message", snapshot(state).feedback, UNREADABLE)
  equal("and stays idle", snapshot(state).busy, nil)
  b.stop()
end

print(string.format("action.lua: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
