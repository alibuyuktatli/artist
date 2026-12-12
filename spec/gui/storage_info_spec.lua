local StorageInfo = require "artist.gui.storage_info"
local Mediator = require "artist.lib.mediator"

local function setup(items, width, height)
  local context = { mediator = Mediator() }
  function context:require() return items end
  local view = StorageInfo(context)
  local dirty = 0
  view:attach(function() dirty = dirty + 1 end)
  local rows, x, y = {}, 1, 1
  local term = {}
  function term.getSize() return width, height end
  function term.setCursorPos(nx, ny) x, y = nx, ny end
  function term.setBackgroundColour() end
  function term.setTextColour() end
  function term.write(text)
    rows[y] = (rows[y] or (" "):rep(width)):sub(1, x - 1) .. text
    x = x + #text
  end
  local palette = { lightGrey = 1, grey = 2, white = 3 }
  local function draw()
    view:draw(term, palette)
    local lines = {}
    for row = 2, height do lines[#lines + 1] = rows[row] or "" end
    return table.concat(lines, "\n")
  end
  return view, context, draw, function() return dirty end
end

describe("storage info", function()
  it("shows scanned inventory totals and distinct per-inventory contents", function()
    local items = {
      inventories = {
        chest_b = { slots = {
          { count = 2, hash = "dirt" }, { count = 0 }, { count = 3, hash = "dirt" },
        } },
        chest_a = { slots = {
          { count = 1, hash = "dirt@nbt" }, { count = 4, hash = "stone" },
        } },
        pending = { slots = { { count = 50, hash = "unknown" } }, initial_scan = true },
      },
      item_cache = { stone = { details = { displayName = "Stone" } } },
    }
    local view, context, draw, dirty = setup(items, 60, 25)
    local screen = draw()
    expect(screen:find("Inventories: 3 | Waiting: 1", 1, true) ~= nil):eq(true)
    expect(screen:find("Slots used: 4/5 (80.0%)", 1, true) ~= nil):eq(true)
    expect(screen:find("Free slots: 1", 1, true) ~= nil):eq(true)
    expect(screen:find("Items: 10 | Types: 3", 1, true) ~= nil):eq(true)
    expect(screen:find("5 x dirt", 1, true) ~= nil):eq(true)
    expect(screen:find("slot:count 1:2, 3:3", 1, true) ~= nil):eq(true)
    expect(screen:find("4 x Stone (stone)", 1, true) ~= nil):eq(true)
    expect(screen:find("Waiting for inventory scan", 1, true) ~= nil):eq(true)
    expect(screen:find("50 x unknown", 1, true)):eq(nil)
    expect(screen:find("chest_a", 1, true) < screen:find("chest_b", 1, true)):eq(true)

    items.inventories.chest_b.slots[1] = { count = 0 }
    context.mediator:publish("items.change", {})
    expect(dirty() > 0):eq(true)
    screen = draw()
    expect(screen:find("Items: 8 | Types: 3", 1, true) ~= nil):eq(true)
    view:detach()
    local before = dirty()
    context.mediator:publish("items.inventories_change")
    expect(dirty()):eq(before)
  end)

  it("handles empty storage and scrolls both vertically and horizontally", function()
    local items = { inventories = {}, item_cache = {} }
    local view, context, draw = setup(items, 20, 6)
    local screen = draw()
    expect(screen:find("Slots used: 0/0 (N/A", 1, true) ~= nil):eq(true)
    view:move_vertical(100)
    screen = draw()
    expect(screen:find("No storage", 1, true) ~= nil):eq(true)
    items.inventories["very_long_inventory_name_to_find"] = { slots = {} }
    context.mediator:publish("items.inventories_change")
    view:move_vertical(100)
    view:move_horizontal(100)
    screen = draw()
    expect(screen:find("name_to_find", 1, true) ~= nil):eq(true)
  end)
end)
