-- Which actions are active, saved in Hammerspoon's settings so a reload or restart resumes them.
-- Memory is the truth for blocking; a save that cannot be confirmed leaves an action active.
local KEY = "focus.activeActions.v1"

local function sortedNames(set)
  local names = {}
  for name in pairs(set) do names[#names + 1] = name end
  table.sort(names)
  return names
end

local function savedNames(value)   -- the names in a stored value, or nil unless it is exactly { version = 1, names = {...} }
  if type(value) ~= "table" or value.version ~= 1 or type(value.names) ~= "table" then return nil end
  for key in pairs(value) do if key ~= "version" and key ~= "names" then return nil end end
  local count, set = 0, {}
  for _ in pairs(value.names) do count = count + 1 end
  for i = 1, count do
    local name = value.names[i]
    if type(name) ~= "string" then return nil end
    set[name] = true
  end
  return set
end

return function(settings)
  settings = settings or hs.settings
  local store = {}
  local active = {}          -- name -> true
  local onDisk = ""          -- the sorted names last confirmed on disk, joined

  local function signature(names) return table.concat(names, "\n") end

  local readOK, stored = pcall(settings.get, KEY)
  local initial = readOK and savedNames(stored) or nil
  if initial then
    active = initial
    onDisk = signature(sortedNames(active))
  end

  -- Writes these names and reads them back; true only when the read matches.
  local function write(names)
    local wrote
    if #names == 0 then
      wrote = pcall(settings.clear, KEY)
    else
      wrote = pcall(settings.set, KEY, { version = 1, names = table.move(names, 1, #names, 1, {}) })
    end
    if not wrote then return false end
    local ok, value = pcall(settings.get, KEY)
    if not ok then return false end
    local confirmed
    if #names == 0 then
      confirmed = value == nil
    else
      local set = savedNames(value)
      confirmed = set ~= nil and signature(sortedNames(set)) == signature(names)
    end
    if confirmed then onDisk = signature(names) end
    return confirmed
  end

  -- Retire the two-stage UI without dropping an outstanding proof requirement.
  -- Keep onDisk as the original signature until the migrated write is confirmed.
  if active.require_five_question_plan then
    active.require_five_question_plan = nil
    active.require_progress_proof = true
    write(sortedNames(active))
  end

  function store.names() return sortedNames(active) end
  function store.isActive(name) return active[name] == true end
  function store.any() return next(active) ~= nil end
  function store.inSync() return signature(store.names()) == onDisk end

  function store.activate(name)
    active[name] = true
    return write(store.names())
  end

  function store.deactivate(name)
    if not active[name] then return true end
    local remaining = {}
    for other in pairs(active) do if other ~= name then remaining[other] = true end end
    if not write(sortedNames(remaining)) then return false end
    active[name] = nil
    return true
  end

  function store.retry()
    write(store.names())
    return store.inSync()
  end

  return store
end
