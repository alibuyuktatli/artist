local gui = require "artist.gui.core"
local extra = require "artist.gui.extra"
local keybinding = require "metis.input.keybinding"
local concurrent = require "artist.lib.concurrent"
local Items = require "artist.core.items"
local log = require("artist.lib.log").get_logger("artist.items.crafting")

local M = {}
local path = ".artist.d/src/craft.json"

local function read_craft()
  if not fs.exists(path) then return {} end
  local h, err = fs.open(path, "r")
  if not h then error("Cannot read recipes: " .. tostring(err), 0) end
  local content = h.readAll()
  h.close()
  local ok, recipes = pcall(textutils.unserializeJSON, content)
  if not ok or type(recipes) ~= "table" then error("Invalid recipe file: " .. path, 0) end
  return recipes
end

local function write_craft(recipes)
  local h, err = fs.open(path, "w")
  if not h then error("Cannot write recipes: " .. tostring(err), 0) end
  h.write(textutils.serializeJSON(recipes))
  h.close()
end

local function positive_integer(n)
  return type(n) == "number" and n > 0 and n < math.huge and n == math.floor(n)
end

local function grid_slot(slot)
  return positive_integer(slot) and slot <= 11 and (slot - 1) % 4 < 3
end

local function validate_recipe(hash, recipe)
  if type(recipe) ~= "table" or not positive_integer(recipe.count)
    or type(recipe.pattern) ~= "table" or #recipe.pattern == 0 then
    error("Invalid recipe for " .. hash, 0)
  end
  local slots = {}
  for _, ingredient in ipairs(recipe.pattern) do
    if type(ingredient) ~= "table" or type(ingredient.name) ~= "string" or ingredient.name == ""
      or not grid_slot(ingredient.slot) or slots[ingredient.slot] then
      error("Invalid ingredient in recipe for " .. hash, 0)
    end
    slots[ingredient.slot] = true
  end
end

function M.validate_recipes(recipes)
  if type(recipes) ~= "table" then error("Recipes must be a table", 0) end
  for hash, recipe in pairs(recipes) do
    if type(hash) ~= "string" or hash == "" or #hash > 512 then error("Invalid recipe ID", 0) end
    validate_recipe(hash, recipe)
    if recipe.count > 9007199254740991 or #recipe.pattern > 9
      or (recipe.display_name ~= nil and (type(recipe.display_name) ~= "string" or #recipe.display_name > 512)) then
      error("Invalid recipe for " .. hash, 0)
    end
    for _, ingredient in ipairs(recipe.pattern) do
      if #ingredient.name > 512 or (ingredient.display_name ~= nil
        and (type(ingredient.display_name) ~= "string" or #ingredient.display_name > 512)) then
        error("Invalid ingredient in recipe for " .. hash, 0)
      end
    end
  end
end

function M.read_recipes()
  local recipes = read_craft()
  M.validate_recipes(recipes)
  return recipes
end

local function unused_path(prefix)
  local index = 1
  while fs.exists(prefix .. index) do index = index + 1 end
  return prefix .. index
end

function M.replace_recipes(recipes)
  M.validate_recipes(recipes)
  local content = textutils.serializeJSON(recipes)
  local temporary = unused_path(path .. ".cloud-tmp-")
  local file, err = fs.open(temporary, "w")
  if not file then error("Cannot prepare recipe download: " .. tostring(err), 0) end
  local rollback, removed, closed_file
  local ok, failure = pcall(function()
    file.write(content)
    file.close()
    closed_file = true
    if fs.exists(path) then
      rollback = unused_path(path .. ".cloud-rollback-")
      fs.move(path, rollback)
      removed = true
    end
    fs.move(temporary, path)
  end)
  if not ok then
    local restore_error
    if not closed_file then
      local closed, close_error = pcall(file.close)
      if not closed then restore_error = "Close failed: " .. tostring(close_error) end
    end
    if removed and not fs.exists(path) then
      local restored, reason = pcall(fs.move, rollback, path)
      if not restored then restore_error = (restore_error or "") .. " Restore failed: " .. tostring(reason) end
    end
    if fs.exists(temporary) then
      local cleaned, reason = pcall(fs.delete, temporary)
      if not cleaned then restore_error = (restore_error or "") .. " Cleanup failed: " .. tostring(reason) end
    end
    error("Cannot apply recipe download: " .. tostring(failure)
      .. (restore_error and ("; restore/cleanup failed: " .. restore_error) or ""), 0)
  end
  if rollback then fs.delete(rollback) end
end

function M.delete_recipe(hash)
  if type(hash) ~= "string" or hash == "" then return false end
  local recipes = read_craft()
  if not recipes[hash] then return false end
  recipes[hash] = nil
  write_craft(recipes)
  return true
end

function M.has_recipe(hash)
  return read_craft()[hash] ~= nil
end

function M.show(context, ui, width, height)
  local dwidth, dheight = math.min(width - 2, 60), 10
  local x, y = math.floor((width - dwidth) / 2) + 1, math.floor((height - dheight) / 2) + 1
  local state = context.craft_turtle
  if not turtle or not turtle.craft or not state then
    context.mediator:publish("craft.error", { error = "Teaching requires a crafting turtle" })
    return
  end
  if state.crafting or state.teaching or state.extracting > 0 or state.inserting > 0 then
    context.mediator:publish("craft.error", { error = "Turtle is busy" })
    return
  end

  state.teaching = true
  context.mediator:publish("craft_teach.start")
  local function close()
    state.teaching = false
    context.mediator:publish("craft_teach.end")
    os.queueEvent("artist_craft_turtle_ready")
    ui:pop()
  end

  local function save()
    local ok, err = pcall(function()
      local pattern = {}
      for i = 1, 16 do
        local item = turtle.getItemDetail(i, true)
        if item then
          if not grid_slot(i) then error("Only crafting grid slots may contain items", 0) end
          pattern[#pattern + 1] = { name = Items.hash_item(item), slot = i, display_name = item.displayName or item.name }
        end
      end
      if #pattern == 0 then error("Crafting grid is empty", 0) end
      local selected = turtle.getSelectedSlot()
      turtle.select(16)
      local crafted, reason = turtle.craft(1)
      turtle.select(selected)
      if not crafted then error("Teaching craft failed: " .. tostring(reason), 0) end
      local produced = turtle.getItemDetail(16, true)
      if not produced then error("Teaching craft produced no output in slot 16", 0) end
      local recipes = read_craft()
      local hash = Items.hash_item(produced)
      recipes[hash] = { pattern = pattern, count = produced.count, display_name = produced.displayName or produced.name }
      write_craft(recipes)
      context.mediator:publish("item_list.update", { [hash] = context:require("artist.core.items"):get_item(hash).count })
    end)
    if not ok then
      log("Teaching failed: %s", tostring(err))
      context.mediator:publish("craft.error", { error = tostring(err) })
    end
    close()
  end

  ui:push(gui.Frame {
    x = x, y = y, width = dwidth, height = dheight,
    keymap = keybinding.create_keymap { ["enter"] = save, ["C-d"] = close },
    children = {
      gui.Text { x = x + 1, y = y + 1, width = dwidth - 2, text = "Teach crafting recipe" },
      gui.Text { x = x + 1, y = y + 3, width = dwidth - 2, text = "Place ingredients in the 3x3 turtle grid." },
      gui.Text { x = x + 1, y = y + 4, width = dwidth - 2, text = "OK crafts once and saves the recipe." },
      gui.Button { x = x + 1, y = y + 7, text = "OK", bg = "green", run = save },
      gui.Button { x = x + dwidth - 9, y = y + 7, text = "Cancel", bg = "red", run = close },
    },
  })
end

function M.open_dialog(context, ui, width, height, item)
  if not item then return end
  local dwidth, dheight = math.min(width - 2, 30), 8
  local x, y = math.floor((width - dwidth) / 2) + 1, math.floor((height - dheight) / 2) + 1
  local input = extra.NumberInput { x = x + 1, y = y + 2, width = dwidth - 2, placeholder = "Count", default = 1 }
  local function submit()
    if input.value then
      context.mediator:publish("craft.request", {
        hash = item.hash, quantity = input.value, display_name = item.displayName,
      })
    end
    ui:pop()
  end
  ui:push(gui.Frame {
    x = x, y = y, width = dwidth, height = dheight,
    keymap = keybinding.create_keymap { ["enter"] = submit, ["C-d"] = function() ui:pop() end },
    children = {
      gui.Text { x = x + 1, y = y + 1, width = dwidth - 2, text = "Craft: " .. (item.displayName or item.hash) },
      input,
      gui.Button { x = x + 1, y = y + dheight - 2, text = "Craft", bg = "green", run = submit },
      gui.Button { x = x + dwidth - 9, y = y + dheight - 2, text = "Cancel", bg = "red", run = function() ui:pop() end },
    },
  })
end

-- Reserve stock virtually, preserving surplus and emitting dependency steps in order.
local function plan(items, recipes, request)
  local stock, visiting, steps, missing = {}, {}, {}, {}
  local function available(hash)
    if stock[hash] == nil then stock[hash] = items:get_item(hash).count end
    return stock[hash]
  end
  local function produce(hash, amount)
    if visiting[hash] then error("Crafting cycle involving " .. hash, 0) end
    local recipe = recipes[hash]
    if not recipe then
      missing[hash] = (missing[hash] or 0) + amount
      return
    end
    validate_recipe(hash, recipe)
    visiting[hash] = true
    local operations = math.ceil(amount / recipe.count)
    local needed = {}
    for _, ingredient in ipairs(recipe.pattern) do
      needed[ingredient.name] = (needed[ingredient.name] or 0) + operations
    end
    local names = {}
    for name in pairs(needed) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do
      local count = needed[name]
      local used = math.min(available(name), count)
      stock[name] = stock[name] - used
      local deficit = count - used
      if deficit > 0 then
        produce(name, deficit)
        if recipes[name] then stock[name] = stock[name] - deficit end
      end
    end
    visiting[hash] = nil
    stock[hash] = available(hash) + operations * recipe.count
    steps[#steps + 1] = { hash = hash, recipe = recipe, operations = operations }
  end
  produce(request.hash, request.quantity)
  return steps, missing
end

function M.init(context)
  local items = context:require("artist.core.items")
  local state = context.craft_turtle
  local queue, active, running, paused, next_id = {}, nil, false, false, 0
  local manager = {}
  local start_worker

  local function changed()
    context.mediator:publish("craft.queue_changed")
  end

  function manager:snapshot()
    local pending = {}
    for i, job in ipairs(queue) do
      pending[i] = {
        id = job.id, hash = job.hash, quantity = job.quantity, display_name = job.display_name,
        paused = job.paused or false, remaining = job.remaining,
        auto_stock = type(job.request) == "table" and job.request.auto_stock or false,
      }
    end
    local status
    if active then
      if active.cancel_requested then status = "cancelling"
      elseif active.suspended and (paused or active.paused) then status = "paused"
      elseif active.suspended then status = "resuming"
      elseif paused or active.paused then status = "pausing"
      else status = "running" end
    end
    return {
      active = active and {
        id = active.id, hash = active.hash, quantity = active.quantity, display_name = active.display_name,
        status = status, paused = active.paused or false, remaining = active.remaining,
        auto_stock = type(active.request) == "table" and active.request.auto_stock or false,
      } or nil,
      pending = pending,
      paused = paused,
    }
  end

  local function find_job(id)
    for i, job in ipairs(queue) do if job.id == id then return i end end
  end

  local function next_ready()
    for i, job in ipairs(queue) do if not job.paused then return i end end
  end

  function manager:cancel(id)
    if active and active.id == id then
      if active.cancel_requested then return false end
      active.cancel_requested = true
      context.mediator:publish("craft.cancel_requested", active.request)
      changed()
      os.queueEvent("artist_craft_turtle_ready")
      return true
    end
    local index = find_job(id)
    if not index then return false end
    local job = table.remove(queue, index)
    context.mediator:publish("craft.cancel_requested", job.request)
    changed()
    start_worker()
    return true
  end

  function manager:move(id, direction)
    if direction ~= -1 and direction ~= 1 then return false end
    local index = find_job(id)
    if not index or index + direction < 1 or index + direction > #queue then return false end
    queue[index], queue[index + direction] = queue[index + direction], queue[index]
    changed()
    start_worker()
    return true
  end

  function manager:set_job_paused(id, value)
    if type(value) ~= "boolean" then error("Expected a boolean", 2) end
    local index = find_job(id)
    local job = active and active.id == id and active or (index and queue[index])
    if not job or job.cancel_requested then return false end
    if (job.paused or false) == value then return true end
    job.paused = value
    changed()
    os.queueEvent("artist_craft_turtle_ready")
    if not value then start_worker() end
    return true
  end

  local function report(request, message, missing)
    log("Craft failed: %s", tostring(message))
    context.mediator:publish("craft.error", { request = request, error = tostring(message), missing = missing })
  end

  local function checkpoint()
    while paused and not active.paused and not active.cancel_requested do
      if not active.suspended then
        active.suspended = true
        changed()
      end
      os.pullEvent("artist_craft_turtle_ready")
    end
    if active.suspended then
      active.suspended = false
      changed()
    end
    if active.cancel_requested then return "cancelled" end
    if active.paused then return "deferred" end
  end

  local function run(request)
    if type(request) ~= "table" or type(request.hash) ~= "string" or request.hash == ""
      or not positive_integer(request.quantity) then error("Invalid craft request", 0) end
    if not state or not turtle or not turtle.craft then error("Crafting requires a crafting turtle", 0) end
    if not active.remaining then active.remaining = request.quantity end
    local stopped = checkpoint()
    if stopped then return true, stopped end
    local recipes = read_craft()
    if not recipes[request.hash] then error("No recipe for " .. request.hash, 0) end
    local steps, missing = plan(items, recipes, { hash = request.hash, quantity = active.remaining })
    stopped = checkpoint()
    if stopped then return true, stopped end
    if next(missing) then return false, "Missing raw materials", missing end

    while state.teaching or state.extracting > 0 or state.inserting > 0 do
      os.pullEvent("artist_craft_turtle_ready")
      stopped = checkpoint()
      if stopped then return true, stopped end
    end
    local turtle_name = require("artist.lib.turtle").get_name()
    for slot = 1, 16 do
      if turtle.getItemDetail(slot) then error("Turtle inventory must be empty before crafting", 0) end
    end
    local function flush()
      for slot = 1, 16 do
        local item = turtle.getItemDetail(slot, true)
        if item then
          local resolve, await = concurrent.create_future()
          items:insert(turtle_name, slot, item, resolve)
          if await() ~= item.count then error("Cannot return all turtle items to storage", 0) end
        end
      end
    end

    local selected = turtle.getSelectedSlot()
    local ok, err = pcall(function()
      for _, step in ipairs(steps) do
        local remaining = step.operations
        while remaining > 0 do
          stopped = checkpoint()
          if stopped then return end
          local output = items:get_item(step.hash)
          local output_limit = output.details and output.details.maxCount
          if type(output_limit) ~= "number" or output_limit < step.recipe.count then
            output_limit = step.recipe.count
          end
          local batch = math.min(remaining, math.max(1, math.floor(output_limit / step.recipe.count)))
          for _, ingredient in ipairs(step.recipe.pattern) do
            local entry = items:get_item(ingredient.name)
            local limit = entry.details and entry.details.maxCount
            if type(limit) == "number" and limit > 0 then batch = math.min(batch, limit) else batch = 1 end
          end
          for _, ingredient in ipairs(step.recipe.pattern) do
            local resolve, await = concurrent.create_future()
            items:extract(turtle_name, ingredient.name, batch, ingredient.slot, resolve)
            if await() ~= batch then error("Could not extract ingredient " .. ingredient.name, 0) end
          end
          turtle.select(16)
          local crafted, reason = turtle.craft(batch)
          if not crafted then error("Craft failed for " .. step.hash .. ": " .. tostring(reason), 0) end
          local result = turtle.getItemDetail(16, true)
          if not result or Items.hash_item(result) ~= step.hash or result.count ~= batch * step.recipe.count then
            error("Unexpected crafting output for " .. step.hash, 0)
          end
          flush()
          if step.hash == request.hash then
            active.remaining = math.max(0, active.remaining - result.count)
          end
          remaining = remaining - batch
        end
      end
    end)
    turtle.select(selected)
    local flushed, flush_err = pcall(flush)
    if not flushed then error(tostring(err or "") .. " " .. tostring(flush_err), 0) end
    if not ok then error(err, 0) end
    if active.cancel_requested then return true, "cancelled" end
    if stopped == "deferred" then return true, "deferred" end
    return true
  end

  start_worker = function()
    if running or paused or not next_ready() then return end
    running = true
    context:spawn(function()
      while not paused do
        local index = next_ready()
        if not index then break end
        active = table.remove(queue, index)
        local request = active.request
        if state then state.crafting = true end
        changed()
        context.mediator:publish("craft.started", request)
        local ok, success, message, missing = pcall(run, request)
        if not ok then report(request, success) elseif not success then report(request, message, missing) end
        if ok and success and message == "cancelled" then context.mediator:publish("craft.cancelled", request) end
        local deferred = ok and success and message == "deferred"
        local job = active
        active = nil
        if state then state.crafting = false end
        if deferred then
          table.insert(queue, 1, job)
          context.mediator:publish("craft.suspended", request)
        else
          context.mediator:publish("craft.finished", request)
        end
        os.queueEvent("artist_craft_turtle_ready")
        changed()
      end
      running = false
    end)
  end

  function manager:set_paused(value)
    if type(value) ~= "boolean" then error("Expected a boolean", 2) end
    if paused == value then return end
    paused = value
    changed()
    os.queueEvent("artist_craft_turtle_ready")
    if not paused then start_worker() end
  end

  context.mediator:subscribe("craft.request", function(request)
    next_id = next_id + 1
    queue[#queue + 1] = {
      id = next_id, request = request,
      hash = type(request) == "table" and request.hash or nil,
      quantity = type(request) == "table" and request.quantity or nil,
      display_name = type(request) == "table" and request.display_name or nil,
    }
    changed()
    start_worker()
  end)
  return manager
end

return M
