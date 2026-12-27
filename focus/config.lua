-- Focus configuration. Saved changes apply by themselves: Hammerspoon reloads.
return {
  -- When listed distractions start actions: immediately, or after 10 minutes of total use.
  distraction_trigger = {
    trigger = "grace_trigger",
    -- Ask on entry once grace is used up, never during it; answer to regain access to other apps.
    immediate_actions = { name_the_impulse = true },
    actions = {
      remove_distraction = true,           -- close the distracting tab and switch Dia to its 2nd profile
      require_progress_proof = true,       -- keep distractions blocked until Codex verifies proof of progress
      lock_input_temporarily = false,      -- lock keyboard and mouse for 90 seconds and suggest other things to do
    },
  },

  -- Also on a clock: at this time on these days, start every selected action.
  -- If the Mac is asleep or Hammerspoon is off then, it starts as soon after as both are back that day.
  time_trigger = {
    on = false,
    at = "14:45",                         -- 24-hour clock
    days = "weekdays",                    -- "weekdays" or "every day"
    actions = {
      remove_distraction = false,
      require_progress_proof = false,
      lock_input_temporarily = false,
    },
  },

  -- Shortcuts. Nothing is blocked by them. Modifiers first, the key last.
  -- proof_window opens and closes the progress-proof window (a preview when none is pending).
  -- Karabiner rewrites some keys before Focus sees them (T with Control+Option; A S D F Q E with right Command),
  -- so press ⌃⌥⌘F with the left Command key.
  shortcuts = {
    proof_window = { "ctrl", "alt", "cmd", "f" },
  },

  -- The only things treated as distractions.
  rules = {
    { domain = "yahoo.com" },
    { domain = "youtube.com" },
    { domain = "instagram.com" },
    { domain = "webtoons.com" },
  },
}
