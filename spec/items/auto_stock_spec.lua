local AutoStock = require "artist.items.auto_stock"
local crafting = require "artist.items.crafting"

local function setup()
  local saved, write_error, tasks = nil, false, {}
  local stock = { product = 3, raw = 0, other = 0 }
  local inventory = { initial_scan = true, slots = false }
  local discovery = { initial_discovery = false }
  local items = { inventories = { chest = inventory } }
  function items:get_item(hash) return { count = stock[hash] or 0 } end
  local context = { mediator = require("artist.lib.mediator")() }
  function context:require(module)
    if module == "artist.items.inventories" then return discovery end
    return items
  end
  function context:spawn(fn) tasks[#tasks + 1] = fn end
  local pending, active, next_id = {}, nil, 0
  local queue = {}
  function queue:snapshot()
    local copy = {}
    for i, job in ipairs(pending) do copy[i] = job end
    return { pending = copy, active = active }
  end
  function queue:cancel(id)
    if active and active.id == id then
      context.mediator:publish("craft.cancel_requested", active.request)
      active = nil
      return true
    end
    for i, job in ipairs(pending) do
      if job.id == id then
        table.remove(pending, i)
        context.mediator:publish("craft.cancel_requested", job.request)
        return true
      end
    end
    return false
  end
  context.mediator:subscribe("craft.request", function(request)
    next_id = next_id + 1
    pending[#pending + 1] = {
      id = next_id, hash = request.hash, quantity = request.quantity,
      auto_stock = request.auto_stock, request = request,
    }
  end)
  stub(crafting, "has_recipe", function(hash) return hash == "product" end)
  stub(fs, "exists", function() return saved ~= nil end)
  stub(fs, "open", function(_, mode)
    if mode == "w" then
      if write_error then return nil, "disk full" end
      return { write = function() end, close = function() end }
    end
    return { readAll = function() return "saved" end, close = function() end }
  end)
  stub(textutils, "serializeJSON", function(rules)
    saved = {}
    for hash, rule in pairs(rules) do
      saved[hash] = { target = rule.target, display_name = rule.display_name, enabled = rule.enabled }
    end
    return "saved"
  end)
  stub(textutils, "unserializeJSON", function() return saved end)
  local manager = AutoStock(context, queue)
  return {
    manager = manager, queue = queue, context = context, stock = stock, inventory = inventory, discovery = discovery,
    fail_writes = function(value) write_error = value end,
    clear_queue = function() pending, active = {}, nil end,
  }
end

describe("automatic stock", function()
  it("waits for scans, queues one deficit, and persists cancellation", function()
    local t = setup()
    expect(t.manager:set("product", "Product", 10, true)):eq(true)
    t.manager:check()
    expect(#t.queue:snapshot().pending):eq(0)
    t.inventory.initial_scan, t.inventory.slots = false, {}
    t.discovery.initial_discovery = true
    t.manager:check()
    expect(#t.queue:snapshot().pending):eq(0)
    t.discovery.initial_discovery = false
    t.manager:check()
    local job = t.queue:snapshot().pending[1]
    expect(job.quantity):eq(7)
    expect(job.auto_stock):eq(true)
    t.manager:check()
    expect(#t.queue:snapshot().pending):eq(1)
    t.queue:cancel(job.id)
    expect(t.manager:get("product").enabled):eq(false)
    t.manager:check()
    expect(#t.queue:snapshot().pending):eq(0)
    local reloaded = AutoStock(t.context, t.queue)
    expect(reloaded:get("product").target):eq(10)
    expect(reloaded:get("product").enabled):eq(false)
  end)

  it("does not duplicate a manual or paused job for the same item", function()
    local t = setup()
    t.inventory.initial_scan, t.inventory.slots = false, {}
    t.context.mediator:publish("craft.request", { hash = "product", quantity = 2 })
    t.manager:set("product", "Product", 10, true)
    t.manager:check()
    expect(#t.queue:snapshot().pending):eq(1)
    t.clear_queue()
    t.manager:check()
    expect(t.queue:snapshot().pending[1].quantity):eq(7)
  end)

  it("retries missing materials only after a missing ingredient increases", function()
    local t = setup()
    t.inventory.initial_scan, t.inventory.slots = false, {}
    t.manager:set("product", "Product", 10, true)
    t.manager:check()
    local request = t.queue:snapshot().pending[1].request
    t.context.mediator:publish("craft.error", { request = request, error = "Missing", missing = { raw = 2 } })
    t.clear_queue()
    t.stock.other = 10
    t.manager:check()
    expect(#t.queue:snapshot().pending):eq(0)
    expect(t.manager:snapshot()[1].error):eq("Missing")
    t.stock.raw = 1
    t.manager:check()
    expect(#t.queue:snapshot().pending):eq(1)
  end)

  it("waits for a rule to be re-enabled after a non-material error", function()
    local t = setup()
    t.inventory.initial_scan, t.inventory.slots = false, {}
    t.manager:set("product", "Product", 10, true)
    t.manager:check()
    local request = t.queue:snapshot().pending[1].request
    t.context.mediator:publish("craft.error", { request = request, error = "Turtle busy" })
    t.clear_queue()
    t.stock.raw = 10
    t.manager:check()
    expect(#t.queue:snapshot().pending):eq(0)
    t.manager:set("product", "Product", 10, true)
    t.manager:check()
    expect(#t.queue:snapshot().pending):eq(1)
  end)

  it("disables and removes rules without cancelling manual jobs", function()
    local t = setup()
    t.inventory.initial_scan, t.inventory.slots = false, {}
    t.manager:set("product", "Product", 10, true)
    t.manager:check()
    t.context.mediator:publish("craft.request", { hash = "product", quantity = 1 })
    expect(t.manager:set("product", "Product", 10, false)):eq(true)
    expect(#t.queue:snapshot().pending):eq(1)
    expect(t.queue:snapshot().pending[1].auto_stock):eq(nil)
    expect(t.manager:remove("product")):eq(true)
    expect(t.manager:get("product")):eq(nil)
  end)

  it("rejects untaught recipes and leaves the previous rule intact on write failure", function()
    local t = setup()
    local ok, err = t.manager:set("other", "Other", 2, true)
    expect(ok):eq(false)
    expect(err):eq("Teach a recipe first")
    expect(t.manager:set("product", "Product", 10, true)):eq(true)
    t.fail_writes(true)
    ok, err = t.manager:set("product", "Product", 20, true)
    expect(ok):eq(false)
    expect(err:find("disk full", 1, true) ~= nil):eq(true)
    expect(t.manager:get("product").target):eq(10)
  end)

  it("uses the real craft queue and disables a rule when its pending job is cancelled", function()
    local t = setup()
    t.inventory.initial_scan, t.inventory.slots = false, {}
    local context = { mediator = require("artist.lib.mediator")() }
    function context:require(module) return t.context:require(module) end
    function context:spawn() end
    local queue = crafting.init(context)
    queue:set_paused(true)
    local manager = AutoStock(context, queue)
    expect(manager:set("product", "Product", 10, true)):eq(true)
    manager:check()
    local job = queue:snapshot().pending[1]
    expect(job.quantity):eq(7)
    expect(job.auto_stock):eq(true)
    expect(queue:cancel(job.id)):eq(true)
    expect(manager:get("product").enabled):eq(false)
    manager:check()
    expect(#queue:snapshot().pending):eq(0)
  end)
end)
