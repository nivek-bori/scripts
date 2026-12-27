-- Action parameters are named. Definitions declare the complete input shape.
return function()
  local registry = { definitions = {} }

  function registry.register(name, definition)
    assert(type(name) == "string" and name ~= "", "action name must be a nonempty string")
    assert(registry.definitions[name] == nil, "action already registered: " .. name)
    assert(type(definition) == "table" and type(definition.code) == "function"
      and type(definition.parameters) == "table", "invalid action definition: " .. name)
    registry.definitions[name] = definition
  end

  function registry.validate(name, parameters)
    local definition = registry.definitions[name]
    if not definition then error("unknown action: " .. tostring(name), 2) end
    if parameters == nil then parameters = {} end
    if type(parameters) ~= "table" then error(name .. " parameters must be a table", 2) end
    for key in pairs(parameters) do
      if not definition.parameters[key] then error(name .. " has no parameter " .. tostring(key), 2) end
    end
    for key, schema in pairs(definition.parameters) do
      local value = parameters[key]
      if value ~= nil or not schema.optional then
        if type(value) ~= schema.type or (schema.type == "number" and (value ~= value or math.abs(value) == math.huge)) then
          error(name .. "." .. key .. " must be a " .. schema.type, 2)
        end
      end
    end
    return definition, parameters
  end

  function registry.call(name, parameters)
    local definition, validated = registry.validate(name, parameters)
    return definition.code(validated)
  end

  return registry
end
