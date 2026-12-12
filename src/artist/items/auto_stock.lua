local crafting = require "artist.items.crafting"
local log = require "artist.lib.log".get_logger(...)

local path = ".artist.d/src/auto-stock.json"

local function valid_target(value)
  return type(value) == "number" and value > 0 and value < math.huge and value == math.floor(value)
end

local function read_rules()
  if not fs.exists(path) then return {} end
  local file, err = fs.open(path, "r")
  if not file then error("Cannot read auto stock rules: " .. tostring(err), 0) end
  local content = file.readAll()
  file.close()
  local ok, rules = pcall(textutils.unserializeJSON, content)
  if not ok or type(rules) ~= "table" then error("Invalid auto stock rules: " .. path, 0) end
  for hash, rule in pairs(rules) do
    if type(hash) ~= "string" or hash == "" or type(rule) ~= "table" or not valid_target(rule.target)
      or type(rule.enabled) ~= "boolean" or type(rule.display_name) ~= "string" then
      error("Invalid auto stock rule: " .. tostring(hash), 0)
    end
  end
  return rules
end

local function write_rules(rules)
  local content = textutils.serializeJSON(rules)
  local file, err = fs.open(path, "w")
  if not file then error("Cannot save auto stock rules: " .. tostring(err), 0) end
  file.write(content)
  file.close()
end

return function(context, queue)
  local items = context:require "artist.core.items"
  local inventories = context:require "artist.items.inventories"
  local rules, blocked = read_rules(), {}
  local manager = {}

  local function changed()
    context.mediator:publish("stock.changed")
  end

  local function stop_jobs(hash)
    local snapshot = queue:snapshot()
    if snapshot.active and snapshot.active.hash == hash and snapshot.active.auto_stock then
      queue:cancel(snapshot.active.id)
    end
    for _, job in ipairs(snapshot.pending) do
      if job.hash == hash and job.auto_stock then queue:cancel(job.id) end
    end
  end

  function manager:snapshot()
    local result = {}
    for hash, rule in pairs(rules) do
      result[#result + 1] = {
        hash = hash, display_name = rule.display_name, target = rule.target,
        enabled = rule.enabled, error = blocked[hash] and blocked[hash].error,
        count = items:get_item(hash).count,
      }
    end
    table.sort(result, function(a, b) return a.display_name:lower() < b.display_name:lower() end)
    return result
  end

  function manager:get(hash)
    return rules[hash]
  end

  function manager:set(hash, name, target, enabled)
    if type(hash) ~= "string" or hash == "" or type(name) ~= "string" or name == ""
      or not valid_target(target) or type(enabled) ~= "boolean" then
      return false, "Invalid stock rule"
    end
    if enabled and not crafting.has_recipe(hash) then return false, "Teach a recipe first" end
    local previous = rules[hash]
    rules[hash] = { target = target, display_name = name, enabled = enabled }
    local ok, err = pcall(write_rules, rules)
    if not ok then
      rules[hash] = previous
      return false, tostring(err)
    end
    blocked[hash] = nil
    changed()
    if not enabled then stop_jobs(hash) end
    return true
  end

  function manager:remove(hash)
    local previous = rules[hash]
    if not previous then return false, "Stock rule not found" end
    rules[hash] = nil
    local ok, err = pcall(write_rules, rules)
    if not ok then
      rules[hash] = previous
      return false, tostring(err)
    end
    blocked[hash] = nil
    changed()
    stop_jobs(hash)
    return true
  end

  context.mediator:subscribe("craft.cancel_requested", function(request)
    if type(request) ~= "table" or not request.auto_stock then return end
    local rule = rules[request.hash]
    if not rule or not rule.enabled then return end
    rule.enabled = false
    blocked[request.hash] = nil
    local ok, err = pcall(write_rules, rules)
    if not ok then
      log("Cannot save disabled stock rule: %s", tostring(err))
      context.mediator:publish("stock.error", { error = "Rule disabled in memory, but could not be saved: " .. tostring(err) })
    end
    changed()
  end)

  context.mediator:subscribe("craft.error", function(info)
    local request = info and info.request
    if type(request) ~= "table" or not request.auto_stock then return end
    local missing = {}
    for hash in pairs(info.missing or {}) do missing[hash] = items:get_item(hash).count end
    blocked[request.hash] = { error = info.error or "Craft failed", missing = missing }
    changed()
  end)

  function manager:check()
    if inventories.initial_discovery then return end
    local any = false
    for _, inventory in pairs(items.inventories) do
      any = true
      if inventory.initial_scan or not inventory.slots then return end
    end
    if not any then return end

    local snapshot, queued = queue:snapshot(), {}
    if snapshot.active and snapshot.active.hash then queued[snapshot.active.hash] = true end
    for _, job in ipairs(snapshot.pending) do if job.hash then queued[job.hash] = true end end
    local names = {}
    for hash in pairs(rules) do names[#names + 1] = hash end
    table.sort(names)
    for _, hash in ipairs(names) do
      local rule, failure = rules[hash], blocked[hash]
      if failure then
        for missing, old_count in pairs(failure.missing) do
          if items:get_item(missing).count > old_count then
            blocked[hash], failure = nil, nil
            changed()
            break
          end
        end
      end
      if rule.enabled and not failure and not queued[hash] then
        local deficit = rule.target - items:get_item(hash).count
        if deficit > 0 then
          queued[hash] = true
          context.mediator:publish("craft.request", {
            hash = hash, quantity = deficit, display_name = rule.display_name, auto_stock = true,
          })
        end
      end
    end
  end

  context:spawn(function()
    while true do
      sleep(2)
      manager:check()
    end
  end)

  return manager
end
