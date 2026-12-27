-- Tests trigger/active_actions.lua over fake settings: saving, reading back, failures and retries.
local KEY = "focus.activeActions.v1"
local hsSettingsUsed = false
local env = setmetatable({ hs = { settings = {
  get = function() hsSettingsUsed = true end,
  set = function() hsSettingsUsed = true end,
  clear = function() hsSettingsUsed = true end,
} } }, { __index = _G })
local Store = assert(loadfile("trigger/active_actions.lua", "t", env))()

-- Fake settings. `failWrites` makes set/clear raise; `dropWrites` makes them silently do nothing.
local function fakeSettings(initial)
  local s = { data = {}, failWrites = false, dropWrites = false, writes = 0 }
  if initial ~= nil then s.data[KEY] = initial end
  s.get = function(key) return s.data[key] end
  s.set = function(key, value)
    if s.failWrites then error("write failed") end
    s.writes = s.writes + 1
    if not s.dropWrites then s.data[key] = value end
  end
  s.clear = function(key)
    if s.failWrites then error("write failed") end
    s.writes = s.writes + 1
    if not s.dropWrites then s.data[key] = nil end
  end
  return s
end

local function same(a, b) return table.concat(a, ",") == table.concat(b, ",") end

-- Round trip, sorted, and a new store over the same settings sees the same names.
local settings = fakeSettings()
local store = Store(settings)
assert(not store.any() and #store.names() == 0 and store.inSync())
assert(store.activate("require_progress_proof") == true)
assert(store.activate("lock_input_temporarily") == true)
assert(store.isActive("require_progress_proof") and store.isActive("lock_input_temporarily") and store.any())
assert(same(store.names(), { "lock_input_temporarily", "require_progress_proof" }), "names are sorted")
local saved = settings.data[KEY]
assert(saved.version == 1 and same(saved.names, { "lock_input_temporarily", "require_progress_proof" }), "stored shape")
local names = store.names(); names[1] = "changed"
assert(store.names()[1] == "lock_input_temporarily", "names() is a copy")
local reloaded = Store(settings)
assert(same(reloaded.names(), store.names()) and reloaded.inSync(), "a new store sees the same names")

-- Deactivate; deactivating something not active is true; an empty list clears the key.
assert(store.deactivate("lock_input_temporarily") == true)
assert(not store.isActive("lock_input_temporarily"))
assert(same(settings.data[KEY].names, { "require_progress_proof" }))
assert(store.deactivate("lock_input_temporarily") == true, "deactivating an inactive name is true")
assert(store.deactivate("never_active") == true)
assert(store.deactivate("require_progress_proof") == true)
assert(settings.data[KEY] == nil, "an empty list clears the key")
assert(not store.any() and store.inSync())

-- A failed write on activate stays active, is out of sync, and retry() later saves it.
settings = fakeSettings()
store = Store(settings)
settings.failWrites = true
assert(store.activate("require_progress_proof") == false, "a failed write is reported")
assert(store.isActive("require_progress_proof") and store.any(), "and the action is active in memory")
assert(not store.inSync())
assert(store.retry() == false, "retry while writes still fail")
settings.failWrites = false
assert(store.retry() == true, "retry once writes work")
assert(store.inSync() and same(settings.data[KEY].names, { "require_progress_proof" }))

-- A write that does not stick (the read-back differs) is not confirmed either.
settings.dropWrites = true
assert(store.activate("remove_distraction") == false, "an unconfirmed write is reported")
assert(store.isActive("remove_distraction") and not store.inSync())
settings.dropWrites = false
assert(store.retry() == true)

-- A failed write on deactivate returns false and stays active.
settings.failWrites = true
assert(store.deactivate("require_progress_proof") == false)
assert(store.isActive("require_progress_proof"), "still active after a failed deactivate")
assert(store.inSync(), "memory still matches the disk")
settings.failWrites = false
assert(store.deactivate("require_progress_proof") == true)
assert(not store.isActive("require_progress_proof"))
settings.dropWrites = true
assert(store.deactivate("remove_distraction") == false, "a clear that does not stick is not confirmed")
assert(store.isActive("remove_distraction"))
settings.dropWrites = false
assert(store.deactivate("remove_distraction") == true and settings.data[KEY] == nil)

-- A read that raises during a write is not confirmed.
settings = fakeSettings()
store = Store(settings)
local get = settings.get
settings.get = function() error("read failed") end
assert(store.activate("x") == false and store.isActive("x"))
settings.get = get
assert(store.retry() == true)

-- Retired proof requirements become the one-stage proof, without losing other blocks.
for _, oldNames in ipairs({
  { "require_five_question_plan" },
  { "require_five_question_plan", "require_progress_proof" },
  { "lock_input_temporarily", "require_five_question_plan", "require_progress_proof" },
}) do
  settings = fakeSettings({ version = 1, names = oldNames })
  store = Store(settings)
  assert(store.isActive("require_progress_proof") and not store.isActive("require_five_question_plan"))
  assert(store.inSync() and settings.writes == 1, "migration is confirmed on disk")
  local expected = #oldNames == 3 and { "lock_input_temporarily", "require_progress_proof" }
    or { "require_progress_proof" }
  assert(same(store.names(), expected), "migration deduplicates and preserves other blocks")
  assert(same(Store(settings).names(), expected) and settings.writes == 1, "restart needs no further migration")
end
for _, failure in ipairs({ "failWrites", "dropWrites" }) do
  settings = fakeSettings({ version = 1, names = { "require_five_question_plan" } })
  settings[failure] = true
  store = Store(settings)
  assert(store.isActive("require_progress_proof") and not store.inSync(), "failed migration keeps proof active")
  assert(settings.data[KEY].names[1] == "require_five_question_plan", "failed migration keeps original disk record")
  settings[failure] = false
  assert(store.retry() and store.inSync(), "upkeep can persist migration later")
  assert(same(settings.data[KEY].names, { "require_progress_proof" }))
end

-- Malformed stored values are ignored: nothing is active.
local malformed = {
  "require_progress_proof",
  42,
  true,
  {},
  { version = 2, names = { "x" } },
  { version = 1 },
  { version = 1, names = "x" },
  { version = 1, names = { "x", 5 } },
  { version = 1, names = { [1] = "x", [3] = "y" } },
  { version = 1, names = { "x" }, extra = true },
  { names = { "x" } },
}
for i, value in ipairs(malformed) do
  local s = fakeSettings(value)
  local st = Store(s)
  assert(not st.any() and #st.names() == 0, "malformed value " .. i .. " is ignored")
end

-- A read that raises on construction means nothing is active.
local broken = fakeSettings({ version = 1, names = { "x" } })
broken.get = function() error("read failed") end
assert(not Store(broken).any())

-- hs.settings is the default, but an injected settings table is used instead.
assert(not hsSettingsUsed, "the injected settings were used, not hs.settings")
Store()
assert(hsSettingsUsed, "hs.settings is the default")

-- The old key is never mentioned.
local source = assert(io.open("trigger/active_actions.lua")):read("a")
assert(not source:find("specific_block", 1, true), "the old specific_block key is not mentioned")
assert(not source:find("pendingProof", 1, true))

print("PASS trigger/tests/active_actions.lua")
