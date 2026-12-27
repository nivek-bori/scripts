-- Tests the new trigger-scoped config shape, independent action maps and validation failures.
local check = dofile("trigger/config_check.lua")
local known = {
  triggers = { "immediate_trigger", "grace_trigger" },
  actions = { "remove_distraction", "lock_input_temporarily", "require_progress_proof", "name_the_impulse" },
  shortcuts = { "proof_window", "test_grace_countdown" },
}
local ACTIONS = table.concat(known.actions, ", ")
local function valid()
  return {
    distraction_trigger = { trigger = "grace_trigger", actions = { remove_distraction = true } },
    rules = { { domain = "youtube.com" } },
  }
end
local function raises(config, want, label)
  local ok, got = pcall(check, config, known)
  assert(not ok, label .. ": expected an error")
  assert(got == "Focus config: " .. want, label .. ": got " .. tostring(got))
end

local real = dofile("config.lua")
assert(check(real, known) == real, "real config passes")
local config = valid()
assert(check(config, known) == config, "valid distraction configuration passes")
config.time_trigger = { on = false, at = "14:45", days = "weekdays", actions = { lock_input_temporarily = true } }
assert(check(config, known) == config, "valid time action map passes while schedule is off")

raises("nope", "config.lua must return a table.", "not a table")
config = valid(); config.trigger = "old"
raises(config, 'unknown setting "trigger".', "legacy top-level trigger rejected")
config = valid(); config.actions = {}
raises(config, 'unknown setting "actions".', "legacy top-level actions rejected")
config = valid(); config.extra = true
raises(config, 'unknown setting "extra".', "unknown top-level key")
config = valid(); config.distraction_trigger = nil
raises(config, 'distraction_trigger must look like { trigger = "grace_trigger", actions = { ... } }.', "missing distraction trigger")
config = valid(); config.distraction_trigger.trigger = "slow"
raises(config, "distraction_trigger.trigger must be one of: immediate_trigger or grace_trigger.", "unknown distraction trigger")
config = valid(); config.distraction_trigger.when = true
raises(config, 'unknown distraction_trigger setting "when".', "unknown distraction trigger field")
config = valid(); config.distraction_trigger.actions = nil
raises(config, "distraction_trigger.actions must be a table of action booleans.", "missing distraction actions")
config = valid(); config.distraction_trigger.actions.nap = true
raises(config, 'unknown action "nap" in distraction_trigger.actions.', "unknown distraction action")
config = valid(); config.distraction_trigger.actions.remove_distraction = "yes"
raises(config, "distraction_trigger.actions.remove_distraction must be true or false.", "nonboolean distraction action")
config = valid(); config.distraction_trigger.actions = { remove_distraction = false }
raises(config, "turn on at least one action across distraction_trigger.actions and time_trigger.actions: " .. ACTIONS .. ".", "all action maps off")

local function clock()
  return { on = true, at = "14:45", days = "weekdays", actions = { lock_input_temporarily = true } }
end
config = valid(); config.time_trigger = "bad"
raises(config, 'time_trigger must look like { on = true, at = "14:45", days = "weekdays", actions = { ... } }.', "time trigger not table")
config = valid(); config.time_trigger = clock(); config.time_trigger.when = "later"
raises(config, 'unknown time_trigger setting "when".', "unknown time trigger field")
config = valid(); config.time_trigger = clock(); config.time_trigger.on = nil
raises(config, "time_trigger.on must be true or false.", "time trigger on required")
config = valid(); config.time_trigger = clock(); config.time_trigger.on = 0
raises(config, "time_trigger.on must be true or false.", "time trigger on boolean")
for _, bad in ipairs({ "9:05", "24:00", "14:60", "tomorrow", false }) do
  config = valid(); config.time_trigger = clock(); config.time_trigger.at = bad
  raises(config, 'time_trigger.at must be a 24-hour time like "14:45".', "bad time " .. tostring(bad))
end
config = valid(); config.time_trigger = clock(); config.time_trigger.days = "weekend"
raises(config, 'time_trigger.days must be "weekdays" or "every day".', "bad days")
config = valid(); config.distraction_trigger.actions = { remove_distraction = false }; config.time_trigger = clock(); config.time_trigger.actions = {}
raises(config, "turn on at least one action across distraction_trigger.actions and time_trigger.actions: " .. ACTIONS .. ".", "no selected actions")
config = valid(); config.time_trigger = clock(); config.time_trigger.actions.nap = true
raises(config, 'unknown action "nap" in time_trigger.actions.', "unknown clock action")
config = valid(); config.time_trigger = clock(); config.time_trigger.actions.lock_input_temporarily = 1
raises(config, "time_trigger.actions.lock_input_temporarily must be true or false.", "nonboolean clock action")
config = valid(); config.time_trigger = clock(); config.time_trigger.actions.require_progress_proof = true
assert(check(config, known) == config, "time trigger can select a second action")
config = valid(); config.time_trigger = clock(); config.time_trigger.actions.remove_distraction = true
assert(check(config, known) == config, "same action can be selected by both triggers")
config = valid(); config.shortcuts = { test_grace_countdown = { "ctrl", "alt", "cmd", "g" } }
assert(check(config, known) == config, "countdown shortcut passes")
config = valid(); config.rules = "youtube.com"
raises(config, 'rules must be a list of { domain = "example.com" }.', "bad rules")
config = valid(); config.distraction_trigger.immediate_actions = { name_the_impulse = true }
assert(check(config, known) == config, "immediate action map passes")
config.distraction_trigger.immediate_actions.name_the_impulse = "yes"
raises(config, "distraction_trigger.immediate.actions.name_the_impulse must be true or false.", "immediate booleans required")
print("PASS trigger/tests/config_check.lua")
