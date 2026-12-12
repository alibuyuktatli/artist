local concurrent = require "artist.lib.concurrent"
local log = require "artist.lib.log".get_logger(...)
local schema = require "artist.lib.config".schema

local function machine_config(path, value)
  if type(value) ~= "table" then return false, path .. ": expected a table" end
  local used = {}
  for name, machine in pairs(value) do
    if type(name) ~= "string" or name == "" or type(machine) ~= "table" then
      return false, path .. ": expected named machines"
    end
    for _, key in ipairs({ "input", "output" }) do
      local chest = machine[key]
      if type(chest) ~= "string" or chest == "" then
        return false, path .. ": each machine needs input and output inventory names"
      end
      local ok, err = schema.peripheral(path .. "." .. name .. "." .. key, chest)
      if not ok then return false, err end
      if used[chest] then return false, path .. ": each machine inventory must be unique" end
      used[chest] = true
    end
  end
  return true
end

return function(context)
  local items = context:require "artist.core.items"
  local inventories = context:require "artist.items.inventories"
  local config = context.config
    :group("smelting", "Smelting machines connected through dedicated input and output inventories")
    :define("machines", "Named machines with input and output peripheral names", {}, machine_config)
    :define("delay", "Seconds between checks for machine output", 5, schema.positive)
    :get()

  local names = {}
  for name, machine in pairs(config.machines) do
    names[#names + 1] = name
    inventories:add_ignored_name(machine.input)
    inventories:add_ignored_name(machine.output)
  end
  table.sort(names)
  for _, tier in ipairs({ "basic", "advanced", "elite", "ultimate" }) do
    inventories:add_ignored_type(tier .. "SmeltingFactory")
  end

  local function report(message)
    log("%s", message)
    context.mediator:publish("smelt.error", { error = message })
  end

  if #names > 0 then
    context:spawn(function()
      local errors = {}
      while true do
        for _, name in ipairs(names) do
          local chest = config.machines[name].output
          local ok, contents = pcall(peripheral.call, chest, "list")
          local failure
          if not ok or type(contents) ~= "table" then
            failure = "Cannot read output " .. chest
          else
            for slot, item in pairs(contents) do
              local resolve, await = concurrent.create_future()
              items:insert(chest, slot, item, resolve)
              if await() < item.count then failure = "Cannot empty output " .. chest end
            end
          end
          if failure ~= errors[name] then
            errors[name] = failure
            if failure then report(failure) end
          end
        end
        sleep(config.delay)
      end
    end)
  end

  return {
    names = names,
    send = function(_, name, hash, count)
      local machine = config.machines[name]
      if not machine then
        report("Unknown machine: " .. tostring(name))
        return
      end
      items:extract(machine.input, hash, count, nil, function(sent)
        if sent < count then
          report(("Sent %d/%d to %s; check stock and input"):format(sent, count, name))
        end
      end)
    end,
  }
end
