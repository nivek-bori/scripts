local registry = dofile('action_registry.lua')()
local calls = 0
registry.register('sample', {
  parameters = { enabled = { type = 'boolean' }, at = { type = 'number' },
    note = { type = 'string', optional = true } },
  code = function(p) calls = calls + 1; return p.enabled, p.note end,
})
local enabled, note = registry.call('sample', { enabled = false, at = 0, note = 'hello' })
assert(enabled == false and note == 'hello' and calls == 1)
assert(registry.call('sample', { enabled = true, at = 1 }) == true)
local function refused(fn) assert(not pcall(fn), 'invalid call accepted') end
refused(function() registry.call('missing') end)
refused(function() registry.register('sample', { parameters = {}, code = function() end }) end)
refused(function() registry.register('broken', { parameters = {} }) end)
for _, p in ipairs({ {}, { enabled = 'true', at = 1 }, { enabled = true },
    { enabled = true, at = 1, extra = true }, { enabled = true, at = 0/0 },
    { enabled = true, at = math.huge }, { enabled = true, at = -math.huge } }) do
  refused(function() registry.call('sample', p) end)
end
assert(calls == 2, 'invalid parameters must never execute code')
registry.register('empty', { parameters = {}, code = function(p) return next(p) == nil end })
assert(registry.call('empty'))
print('PASS action registry: contracts, dispatch, invalid calls, finite numbers')
