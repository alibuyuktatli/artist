local crafting = require "artist.items.crafting"
local turtle_helpers = require "artist.lib.turtle"

local function setup(recipes, initial, options)
  options = options or {}
  local stock, slots, tasks, events = {}, {}, {}, {}
  for name, count in pairs(initial) do stock[name] = count end
  local selected = 1
  local fake_turtle = {}
  function fake_turtle.getSelectedSlot() return selected end
  function fake_turtle.select(slot) selected = slot return true end
  function fake_turtle.getItemDetail(slot)
    local item = slots[slot]
    return item and { name = item.name, count = item.count } or nil
  end
  function fake_turtle.craft(count)
    if options.on_craft then options.on_craft() end
    if options.max_batch and count > options.max_batch then return false, "Output stack too small" end
    for name, recipe in pairs(recipes) do
      local matching = true
      local used = {}
      for _, ingredient in ipairs(recipe.pattern) do
        local item = slots[ingredient.slot]
        if not item or item.name ~= ingredient.name or item.count < count then matching = false end
        used[ingredient.slot] = true
      end
      for slot in pairs(slots) do
        if not used[slot] then matching = false end
      end
      if matching then
        for _, ingredient in ipairs(recipe.pattern) do
          local item = slots[ingredient.slot]
          item.count = item.count - count
          if item.count == 0 then slots[ingredient.slot] = nil end
        end
        slots[selected] = { name = name, count = count * recipe.count }
        return true
      end
    end
    return false, "No matching recipe"
  end
  stub(_G, "turtle", fake_turtle)
  stub(turtle_helpers, "get_name", function() return "turtle" end)
  stub(fs, "exists", function() return true end)
  stub(fs, "open", function()
    return { readAll = function() return "{}" end, close = function() end }
  end)
  stub(textutils, "unserializeJSON", function() return recipes end)

  local items = {}
  items.inventories = { chest = { slots = {} } }
  function items:get_item(name)
    return { count = stock[name] or 0, details = { maxCount = (options.limits or {})[name] or 64 } }
  end
  function items:extract(_, name, count, slot, done)
    if options.on_extract then options.on_extract(name) end
    local moved = math.min(count, stock[name] or 0)
    if options.fail_extract == name then moved = 0 end
    stock[name] = (stock[name] or 0) - moved
    if moved > 0 then slots[slot] = { name = name, count = moved } end
    done(moved)
  end
  function items:insert(_, slot, item, done)
    local existing = slots[slot]
    stock[existing.name] = (stock[existing.name] or 0) + existing.count
    slots[slot] = nil
    done(item.count)
  end
  local listeners = {}
  local context = {
    craft_turtle = { teaching = false, extracting = 0, inserting = 0 },
    mediator = {},
  }
  function context:require() return items end
  function context:spawn(fn) tasks[#tasks + 1] = fn end
  function context.mediator:subscribe(event, fn) listeners[event] = fn end
  function context.mediator:publish(event, info)
    events[#events + 1] = { event = event, info = info }
    if listeners[event] then listeners[event](info) end
  end
  local manager = crafting.init(context)
  local function drain()
    while #tasks > 0 do table.remove(tasks, 1)() end
  end
  return context, stock, slots, events, drain, manager
end

local function recipe(count, ...)
  local pattern = {}
  for i, name in ipairs({ ... }) do pattern[i] = { name = name, slot = i } end
  return { count = count, pattern = pattern }
end

describe("autonomous crafting", function()
  it("replenishes a target through the queue after stock is consumed", function()
    local context, stock, _, _, drain, queue = setup(
      { result = recipe(1, "raw") }, { raw = 5 }
    )
    local original_spawn = context.spawn
    context.spawn = function() end
    stub(fs, "exists", function(path) return path:find("craft.json", 1, true) ~= nil end)
    stub(fs, "open", function(_, mode)
      if mode == "w" then return { write = function() end, close = function() end } end
      return { readAll = function() return "{}" end, close = function() end }
    end)
    stub(textutils, "serializeJSON", function() return "{}" end)
    stub(crafting, "has_recipe", function() return true end)
    local auto = require("artist.items.auto_stock")(context, queue)
    context.spawn = original_spawn
    expect(auto:set("result", "Result", 3, true)):eq(true)
    auto:check()
    auto:check()
    expect(#queue:snapshot().pending):eq(1)
    drain()
    expect(stock.result):eq(3)
    stock.result = 1
    auto:check()
    drain()
    expect(stock.result):eq(3)
    expect(stock.raw):eq(0)
  end)

  it("disables auto stock when an active automatic job is cancelled", function()
    local queue, auto
    local context, stock, _, _, drain, manager = setup(
      { result = recipe(1, "raw") }, { raw = 5 },
      { limits = { result = 1 }, on_craft = function()
        queue:cancel(queue:snapshot().active.id)
      end }
    )
    queue = manager
    local original_spawn = context.spawn
    context.spawn = function() end
    stub(fs, "exists", function(path) return path:find("craft.json", 1, true) ~= nil end)
    stub(fs, "open", function(_, mode)
      if mode == "w" then return { write = function() end, close = function() end } end
      return { readAll = function() return "{}" end, close = function() end }
    end)
    stub(textutils, "serializeJSON", function() return "{}" end)
    stub(crafting, "has_recipe", function() return true end)
    auto = require("artist.items.auto_stock")(context, queue)
    context.spawn = original_spawn
    expect(auto:set("result", "Result", 5, true)):eq(true)
    auto:check()
    drain()
    expect(stock.result):eq(1)
    expect(auto:get("result").enabled):eq(false)
    auto:check()
    expect(#queue:snapshot().pending):eq(0)
  end)

  it("plans shared dependencies and preserves surplus across queued jobs", function()
    local recipes = {
      plank = recipe(4, "log"),
      stick = recipe(4, "plank", "plank"),
      tool = recipe(1, "stick", "plank"),
    }
    local context, stock, _, events, drain = setup(recipes, { log = 3 })
    context.mediator:publish("craft.request", { hash = "tool", quantity = 2 })
    context.mediator:publish("craft.request", { hash = "stick", quantity = 4 })
    drain()
    expect(stock.tool):eq(2)
    expect(stock.stick):eq(6)
    expect(stock.plank):eq(2)
    for _, event in ipairs(events) do expect(event.event == "craft.error"):eq(false) end
  end)

  it("reports missing materials before moving anything", function()
    local context, stock, slots, events, drain = setup({ plank = recipe(4, "log") }, {})
    context.mediator:publish("craft.request", { hash = "plank", quantity = 8 })
    drain()
    expect(stock.plank):eq(nil)
    expect(next(slots)):eq(nil)
    local error_info
    for _, event in ipairs(events) do if event.event == "craft.error" then error_info = event.info end end
    expect(error_info.missing.log):eq(2)
  end)

  it("rejects cycles and continues processing the queue", function()
    local context, stock, _, events, drain = setup({
      a = recipe(1, "b"), b = recipe(1, "a"), plank = recipe(4, "log"),
    }, { log = 1 })
    context.mediator:publish("craft.request", { hash = "a", quantity = 1 })
    context.mediator:publish("craft.request", { hash = "plank", quantity = 4 })
    drain()
    expect(stock.plank):eq(4)
    local errors = 0
    for _, event in ipairs(events) do if event.event == "craft.error" then errors = errors + 1 end end
    expect(errors):eq(1)
  end)

  it("uses the output stack limit for batches", function()
    local context, stock, _, events, drain = setup(
      { result = recipe(1, "raw") }, { raw = 40 }, { limits = { result = 16 }, max_batch = 16 }
    )
    context.mediator:publish("craft.request", { hash = "result", quantity = 40 })
    drain()
    expect(stock.result):eq(40)
    for _, event in ipairs(events) do expect(event.event == "craft.error"):eq(false) end
  end)

  it("returns partially extracted ingredients when an extraction fails", function()
    local context, stock, slots, events, drain = setup(
      { result = recipe(1, "a", "b") }, { a = 1, b = 1 }, { fail_extract = "b" }
    )
    context.mediator:publish("craft.request", { hash = "result", quantity = 1 })
    drain()
    expect(stock.a):eq(1)
    expect(next(slots)):eq(nil)
    local errors = 0
    for _, event in ipairs(events) do if event.event == "craft.error" then errors = errors + 1 end end
    expect(errors):eq(1)
  end)

  it("pauses, reorders and cancels pending requests before resuming", function()
    local recipes = {
      first = recipe(1, "raw1"), second = recipe(1, "raw2"), third = recipe(1, "raw3"),
    }
    local context, stock, _, _, drain, manager = setup(recipes, { raw1 = 1, raw2 = 1, raw3 = 1 })
    manager:set_paused(true)
    for _, name in ipairs({ "first", "second", "third" }) do
      context.mediator:publish("craft.request", { hash = name, quantity = 1 })
    end
    drain()
    expect(stock.first):eq(nil)
    local pending = manager:snapshot().pending
    expect(manager:move(pending[3].id, -1)):eq(true)
    expect(manager:cancel(pending[1].id)):eq(true)
    expect(manager:cancel(pending[1].id)):eq(false)
    pending = manager:snapshot().pending
    expect(pending[1].hash):eq("third")
    expect(pending[2].hash):eq("second")
    manager:set_paused(false)
    drain()
    expect(stock.third):eq(1)
    expect(stock.second):eq(1)
    expect(stock.first):eq(nil)
    expect(#manager:snapshot().pending):eq(0)
  end)

  it("skips an individually paused job and resumes it later", function()
    local context, stock, _, _, drain, manager = setup({
      first = recipe(1, "raw1"), second = recipe(1, "raw2"),
    }, { raw1 = 1, raw2 = 1 })
    context.mediator:publish("craft.request", { hash = "first", quantity = 1 })
    context.mediator:publish("craft.request", { hash = "second", quantity = 1 })
    local id = manager:snapshot().pending[1].id
    expect(manager:set_job_paused(id, true)):eq(true)
    drain()
    expect(stock.first):eq(nil)
    expect(stock.second):eq(1)
    expect(manager:snapshot().pending[1].paused):eq(true)
    expect(manager:snapshot().paused):eq(false)
    expect(manager:set_job_paused(id, false)):eq(true)
    drain()
    expect(stock.first):eq(1)
    expect(stock.second):eq(1)
  end)

  it("starts newly queued jobs even when all earlier jobs are paused", function()
    local context, stock, _, _, drain, manager = setup({
      first = recipe(1, "raw1"), second = recipe(1, "raw2"), third = recipe(1, "raw3"),
    }, { raw1 = 1, raw2 = 1, raw3 = 1 })
    context.mediator:publish("craft.request", { hash = "first", quantity = 1 })
    context.mediator:publish("craft.request", { hash = "second", quantity = 1 })
    local id = manager:snapshot().pending[1].id
    manager:set_job_paused(id, true)
    local second_id = manager:snapshot().pending[2].id
    manager:set_job_paused(second_id, true)
    drain()
    expect(stock.second):eq(nil)
    expect(stock.first):eq(nil)
    context.mediator:publish("craft.request", { hash = "third", quantity = 1 })
    drain()
    expect(stock.third):eq(1)
    expect(manager:cancel(id)):eq(true)
    expect(manager:set_job_paused(second_id, false)):eq(true)
    drain()
    expect(stock.second):eq(1)
    expect(stock.first):eq(nil)
  end)

  it("finishes earlier jobs and skips a paused waiting job", function()
    local manager, paused_id
    local options = { on_craft = function()
      if not paused_id then
        paused_id = manager:snapshot().pending[1].id
        manager:set_job_paused(paused_id, true)
      end
    end }
    local context, stock, _, _, drain, queue = setup({
      first = recipe(1, "raw1"), second = recipe(1, "raw2"), third = recipe(1, "raw3"),
    }, { raw1 = 1, raw2 = 1, raw3 = 1 }, options)
    manager = queue
    for _, name in ipairs({ "first", "second", "third" }) do
      context.mediator:publish("craft.request", { hash = name, quantity = 1 })
    end
    drain()
    expect(stock.first):eq(1)
    expect(stock.second):eq(nil)
    expect(stock.third):eq(1)
    expect(manager:snapshot().pending[1].id):eq(paused_id)
    manager:set_job_paused(paused_id, false)
    drain()
    expect(stock.second):eq(1)
    expect(stock.third):eq(1)
  end)

  it("releases a paused active job, runs another job, and resumes only its remainder", function()
    local manager, paused_once
    local options = { limits = { result = 1 }, on_craft = function()
      if not paused_once then
        paused_once = true
        expect(manager:set_job_paused(manager:snapshot().active.id, true)):eq(true)
      end
    end }
    local context, stock, slots, events, drain, queue = setup(
      { result = recipe(1, "raw") }, { raw = 3 }, options
    )
    manager = queue
    context.mediator:publish("craft.request", { hash = "result", quantity = 2 })
    context.mediator:publish("craft.request", { hash = "result", quantity = 1 })
    drain()
    local job = manager:snapshot().pending[1]
    expect(job.paused):eq(true)
    expect(job.remaining):eq(1)
    expect(stock.result):eq(2)
    expect(next(slots)):eq(nil)
    expect(context.craft_turtle.crafting):eq(false)
    local suspended, finished = 0, 0
    for _, event in ipairs(events) do
      if event.event == "craft.suspended" then suspended = suspended + 1 end
      if event.event == "craft.finished" and event.info.quantity == 2 then finished = finished + 1 end
    end
    expect(suspended):eq(1)
    expect(finished):eq(0)
    manager:set_paused(true)
    manager:set_paused(false)
    drain()
    expect(manager:snapshot().pending[1].paused):eq(true)
    manager:set_paused(true)
    expect(manager:set_job_paused(job.id, false)):eq(true)
    drain()
    expect(stock.result):eq(2)
    manager:set_paused(false)
    drain()
    expect(stock.result):eq(3)
    for _, event in ipairs(events) do
      if event.event == "craft.finished" and event.info.quantity == 2 then finished = finished + 1 end
    end
    expect(finished):eq(1)
  end)

  it("can defer an active job while the entire queue is paused", function()
    stub(os, "pullEvent", function(filter) return coroutine.yield(filter) end)
    local manager, paused_once
    local options = { limits = { result = 1 }, on_craft = function()
      if not paused_once then paused_once = true; manager:set_paused(true) end
    end }
    local context, stock, _, _, drain, queue = setup(
      { result = recipe(1, "raw") }, { raw = 3 }, options
    )
    manager = queue
    context.mediator:publish("craft.request", { hash = "result", quantity = 2 })
    context.mediator:publish("craft.request", { hash = "result", quantity = 1 })
    local worker = coroutine.create(drain)
    expect(coroutine.resume(worker)):eq(true)
    local id = manager:snapshot().active.id
    manager:set_job_paused(id, true)
    expect(coroutine.resume(worker, "artist_craft_turtle_ready")):eq(true)
    expect(coroutine.status(worker)):eq("dead")
    expect(context.craft_turtle.crafting):eq(false)
    expect(manager:snapshot().pending[1].paused):eq(true)
    manager:set_paused(false)
    drain()
    expect(stock.result):eq(2)
    manager:set_job_paused(id, false)
    drain()
    expect(stock.result):eq(3)
  end)

  it("can cancel a deferred job after other jobs finish", function()
    local manager, paused_once
    local options = { limits = { result = 1 }, on_craft = function()
      if not paused_once then
        paused_once = true
        manager:set_job_paused(manager:snapshot().active.id, true)
      end
    end }
    local context, stock, slots, _, drain, queue = setup(
      { result = recipe(1, "raw") }, { raw = 3 }, options
    )
    manager = queue
    context.mediator:publish("craft.request", { hash = "result", quantity = 2 })
    context.mediator:publish("craft.request", { hash = "result", quantity = 1 })
    drain()
    expect(manager:cancel(manager:snapshot().pending[1].id)):eq(true)
    expect(stock.result):eq(2)
    expect(next(slots)):eq(nil)
    expect(manager:snapshot().paused):eq(false)
  end)

  it("replans remaining dependencies after other jobs consume stored intermediates", function()
    local manager, paused_once
    local options = { on_craft = function()
      if not paused_once then
        paused_once = true
        manager:set_job_paused(manager:snapshot().active.id, true)
      end
    end }
    local context, stock, slots, events, drain, queue = setup({
      plank = recipe(4, "log"),
      stick = recipe(4, "plank", "plank"),
      other = recipe(1, "plank"),
    }, { log = 2 }, options)
    manager = queue
    context.mediator:publish("craft.request", { hash = "stick", quantity = 8 })
    context.mediator:publish("craft.request", { hash = "other", quantity = 1 })
    drain()
    expect(stock.other):eq(1)
    expect(stock.plank):eq(3)
    local job = manager:snapshot().pending[1]
    expect(job.remaining):eq(8)
    manager:set_job_paused(job.id, false)
    drain()
    expect(stock.stick):eq(8)
    expect(stock.plank):eq(3)
    expect(stock.log):eq(0)
    expect(next(slots)):eq(nil)
    for _, event in ipairs(events) do expect(event.event == "craft.error"):eq(false) end
  end)

  it("reports missing materials if other jobs consume stock before resumption", function()
    local manager, paused_once
    local options = { limits = { result = 1 }, on_craft = function()
      if not paused_once then
        paused_once = true
        manager:set_job_paused(manager:snapshot().active.id, true)
      end
    end }
    local context, stock, slots, events, drain, queue = setup({
      result = recipe(1, "raw"), other = recipe(1, "raw", "raw"),
    }, { raw = 3 }, options)
    manager = queue
    context.mediator:publish("craft.request", { hash = "result", quantity = 2 })
    context.mediator:publish("craft.request", { hash = "other", quantity = 1 })
    drain()
    expect(stock.result):eq(1)
    expect(stock.other):eq(1)
    manager:set_job_paused(manager:snapshot().pending[1].id, false)
    drain()
    local error_info
    for _, event in ipairs(events) do if event.event == "craft.error" then error_info = event.info end end
    expect(error_info.missing.raw):eq(1)
    expect(stock.result):eq(1)
    expect(next(slots)):eq(nil)
  end)

  it("preserves remaining quantities across repeated pauses with multi-item recipes", function()
    local manager, pauses = nil, 0
    local options = { limits = { result = 4 }, on_craft = function()
      if pauses < 2 then
        pauses = pauses + 1
        manager:set_job_paused(manager:snapshot().active.id, true)
      end
    end }
    local context, stock, _, _, drain, queue = setup(
      { result = recipe(4, "raw") }, { raw = 3 }, options
    )
    manager = queue
    context.mediator:publish("craft.request", { hash = "result", quantity = 10 })
    drain()
    expect(stock.result):eq(4)
    local job = manager:snapshot().pending[1]
    expect(job.remaining):eq(6)
    manager:set_job_paused(job.id, false)
    drain()
    expect(stock.result):eq(8)
    expect(manager:snapshot().pending[1].remaining):eq(2)
    manager:set_job_paused(job.id, false)
    drain()
    expect(stock.result):eq(12)
    expect(stock.raw):eq(0)
  end)

  it("pauses between batches and resumes the same active request", function()
    stub(os, "pullEvent", function(filter) return coroutine.yield(filter) end)
    local signals = 0
    stub(os, "queueEvent", function(name)
      if name == "artist_craft_turtle_ready" then signals = signals + 1 end
    end)
    local manager, paused_once
    local options = { on_craft = function()
      if not paused_once then
        paused_once = true
        manager:set_paused(true)
      end
    end, limits = { result = 1 } }
    local context, stock, slots, _, drain, queue = setup(
      { result = recipe(1, "raw") }, { raw = 3 }, options
    )
    manager = queue
    context.mediator:publish("craft.request", { hash = "result", quantity = 3 })
    local worker = coroutine.create(drain)
    local ok, filter = coroutine.resume(worker)
    expect(ok):eq(true)
    expect(filter):eq("artist_craft_turtle_ready")
    expect(stock.result):eq(1)
    expect(stock.raw):eq(2)
    expect(next(slots)):eq(nil)
    expect(manager:snapshot().active.status):eq("paused")
    expect(context.craft_turtle.crafting):eq(true)
    expect(signals):eq(1)
    manager:set_paused(false)
    expect(signals):eq(2)
    expect(manager:snapshot().active.status):eq("resuming")
    expect(coroutine.resume(worker, "artist_craft_turtle_ready")):eq(true)
    expect(coroutine.status(worker)):eq("dead")
    expect(stock.result):eq(3)
    expect(context.craft_turtle.crafting):eq(false)
  end)

  it("cancels the active job after its current batch and continues the queue", function()
    local manager, cancelled
    local options = { limits = { result = 1 }, on_craft = function()
      if not cancelled then
        cancelled = true
        local id = manager:snapshot().active.id
        expect(manager:cancel(id)):eq(true)
        expect(manager:cancel(id)):eq(false)
      end
    end }
    local context, stock, slots, events, drain, queue = setup(
      { result = recipe(1, "raw") }, { raw = 4 }, options
    )
    manager = queue
    context.mediator:publish("craft.request", { hash = "result", quantity = 3 })
    context.mediator:publish("craft.request", { hash = "result", quantity = 1 })
    drain()
    expect(stock.result):eq(2)
    expect(stock.raw):eq(2)
    expect(next(slots)):eq(nil)
    local cancelled_events = 0
    for _, event in ipairs(events) do
      if event.event == "craft.cancelled" then cancelled_events = cancelled_events + 1 end
      expect(event.event == "craft.error"):eq(false)
    end
    expect(cancelled_events):eq(1)
  end)

  it("can cancel a paused active job without resuming the queue", function()
    stub(os, "pullEvent", function(filter) return coroutine.yield(filter) end)
    local manager, paused_once
    local options = { limits = { result = 1 }, on_craft = function()
      if not paused_once then paused_once = true; manager:set_paused(true) end
    end }
    local context, stock, slots, _, drain, queue = setup(
      { result = recipe(1, "raw") }, { raw = 3 }, options
    )
    manager = queue
    context.mediator:publish("craft.request", { hash = "result", quantity = 2 })
    context.mediator:publish("craft.request", { hash = "result", quantity = 1 })
    local worker = coroutine.create(drain)
    expect(coroutine.resume(worker)):eq(true)
    expect(manager:snapshot().active.status):eq("paused")
    expect(manager:cancel(manager:snapshot().active.id)):eq(true)
    expect(manager:snapshot().active.status):eq("cancelling")
    expect(coroutine.resume(worker, "artist_craft_turtle_ready")):eq(true)
    expect(coroutine.status(worker)):eq("dead")
    expect(stock.result):eq(1)
    expect(next(slots)):eq(nil)
    expect(manager:snapshot().active):eq(nil)
    expect(manager:snapshot().paused):eq(true)
    expect(#manager:snapshot().pending):eq(1)
    manager:set_paused(false)
    drain()
    expect(stock.result):eq(2)
  end)

  it("does not hide extraction failures when cancellation is requested", function()
    local manager
    local options = { fail_extract = "b", on_extract = function(name)
      if name == "b" then manager:cancel(manager:snapshot().active.id) end
    end }
    local context, stock, slots, events, drain, queue = setup(
      { result = recipe(1, "a", "b") }, { a = 1, b = 1 }, options
    )
    manager = queue
    context.mediator:publish("craft.request", { hash = "result", quantity = 1 })
    drain()
    expect(stock.a):eq(1)
    expect(stock.b):eq(1)
    expect(next(slots)):eq(nil)
    local errors, cancellations = 0, 0
    for _, event in ipairs(events) do
      if event.event == "craft.error" then errors = errors + 1 end
      if event.event == "craft.cancelled" then cancellations = cancellations + 1 end
    end
    expect(errors):eq(1)
    expect(cancellations):eq(0)
  end)

  it("can cancel while waiting for the turtle to become available", function()
    stub(os, "pullEvent", function(filter) return coroutine.yield(filter) end)
    local signals = 0
    stub(os, "queueEvent", function(name)
      if name == "artist_craft_turtle_ready" then signals = signals + 1 end
    end)
    local context, stock, _, _, drain, manager = setup({ result = recipe(1, "raw") }, { raw = 1 })
    context.craft_turtle.teaching = true
    context.mediator:publish("craft.request", { hash = "result", quantity = 1 })
    local worker = coroutine.create(drain)
    local ok, filter = coroutine.resume(worker)
    expect(ok):eq(true)
    expect(filter):eq("artist_craft_turtle_ready")
    expect(manager:cancel(manager:snapshot().active.id)):eq(true)
    expect(signals):eq(1)
    expect(coroutine.resume(worker, "artist_craft_turtle_ready")):eq(true)
    expect(coroutine.status(worker)):eq("dead")
    expect(stock.raw):eq(1)
    expect(context.craft_turtle.crafting):eq(false)
  end)

  it("can pause after a worker is scheduled but before it starts", function()
    local context, stock, _, _, drain, manager = setup({ result = recipe(1, "raw") }, { raw = 1 })
    context.mediator:publish("craft.request", { hash = "result", quantity = 1 })
    manager:set_paused(true)
    drain()
    expect(stock.result):eq(nil)
    expect(#manager:snapshot().pending):eq(1)
    manager:set_paused(false)
    drain()
    expect(stock.result):eq(1)
  end)

  it("keeps the requested display name in queue snapshots", function()
    local context, _, _, _, _, manager = setup({ result = recipe(1, "raw") }, { raw = 1 })
    manager:set_paused(true)
    context.mediator:publish("craft.request", { hash = "result", quantity = 1, display_name = "Result item" })
    expect(manager:snapshot().pending[1].display_name):eq("Result item")
  end)

  it("includes the item display name when submitting a craft dialog", function()
    local request, frame, closed
    local context = { mediator = { publish = function(_, _, value) request = value end } }
    local ui = {
      push = function(_, value) frame = value end,
      pop = function() closed = true end,
    }
    crafting.open_dialog(context, ui, 51, 19, { hash = "result", displayName = "Result item" })
    frame.children[3].run()
    expect(request.hash):eq("result")
    expect(request.quantity):eq(1)
    expect(request.display_name):eq("Result item")
    expect(closed):eq(true)
  end)
end)
