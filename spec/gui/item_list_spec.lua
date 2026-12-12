local ItemList = require "artist.gui.item_list"
local crafting = require "artist.items.crafting"

describe("craftable item names", function()
  it("saves and shows a taught name with no stock, including after reload", function()
    local saved, frame, closed
    stub(fs, "exists", function() return saved ~= nil end)
    stub(fs, "open", function(_, mode)
      if mode == "r" then
        if not saved then return nil end
        return { readAll = function() return "{}" end, close = function() end }
      end
      return { write = function() end, close = function() end }
    end)

    stub(textutils, "serializeJSON", function(value) saved = value; return "{}" end)
    stub(textutils, "unserializeJSON", function() return saved end)
    local slots = { [1] = { name = "mod:ingredient", count = 1, displayName = "Ingredient" } }
    local selected = 1
    stub(_G, "turtle", {
      getItemDetail = function(slot) return slots[slot] end,
      getSelectedSlot = function() return selected end,
      select = function(slot) selected = slot end,
      craft = function()
        slots[1] = nil
        slots[16] = { name = "mod:result", nbt = "abc", count = 2, displayName = "Magic Result" }
        return true
      end,
    })
    local list = ItemList { y = 2, height = 10, selected = function() end }
    local context = {
      craft_turtle = { teaching = false, extracting = 0, inserting = 0 },
      mediator = { publish = function(_, event, change)
        if event == "item_list.update" then list:update_items(change) end
      end },
    }
    function context:require()
      return { get_item = function() return { count = 0 } end }
    end
    local ui = { push = function(_, value) frame = value end, pop = function() closed = true end }
    crafting.show(context, ui, 51, 19)
    frame.children[4].run()
    local hash = "mod:result@abc"
    expect(saved[hash].display_name):eq("Magic Result")
    expect(list:get_selected().displayName):eq("Magic Result")
    expect(list:get_selected().count):eq(0)
    expect(closed):eq(true)

    list:update_items({ [hash] = { name = hash, count = 0, annotations = {} } })
    list:set_filter("Magic Result")
    expect(list:get_selected().displayName):eq("Magic Result")
    local reloaded = ItemList { y = 2, height = 10, selected = function() end }
    expect(reloaded:get_selected().displayName):eq("Magic Result")
  end)

  it("refreshes recipe fallback names without replacing real item details", function()
    local recipes = { ["mod:result"] = { display_name = "Old name" } }
    stub(fs, "open", function()
      return { readAll = function() return "{}" end, close = function() end }
    end)
    stub(textutils, "unserializeJSON", function() return recipes end)
    local list = ItemList { y = 2, height = 10, selected = function() end }
    expect(list:get_selected().displayName):eq("Old name")
    recipes["mod:result"].display_name = "New name"
    list:update_items({ ["mod:result"] = 0 })
    expect(list:get_selected().displayName):eq("New name")
    list:update_items({ ["mod:result"] = { name = "Real name", count = 1, annotations = {} } })
    recipes["mod:result"].display_name = "Recipe name"
    list:update_items({ ["mod:result"] = { name = "mod:result", count = 0, annotations = {} } })
    expect(list:get_selected().displayName):eq("Real name")
  end)

  it("uses the item ID for older recipes without a saved name", function()
    stub(fs, "open", function()
      return { readAll = function() return "{}" end, close = function() end }
    end)
    stub(textutils, "unserializeJSON", function() return { ["mod:result"] = {} } end)
    local list = ItemList { y = 2, height = 10, selected = function() end }
    expect(list:get_selected().displayName):eq("mod:result")
    expect(list:get_selected().craft):eq(true)
  end)
end)

describe("item mouse actions", function()
  it("keeps left click and Enter, and opens actions for the right-clicked item", function()
    stub(fs, "open", function() return nil end)
    local selected, actions = {}, {}
    local list = ItemList {
      y = 3, height = 8,
      selected = function(item) selected[#selected + 1] = item.hash end,
      actions = function(item) actions[#actions + 1] = item.hash end,
    }
    list:attach(function() end)
    list:update_items({
      ["mod:first"] = { name = "First", count = 10, annotations = {} },
      ["mod:second"] = { name = "Second", count = 5, annotations = {} },
    })
    list:handle_event({ "mouse_click", 2, 1, 5 })
    expect(actions[1]):eq("mod:second")
    expect(list:get_selected().hash):eq("mod:second")
    list:handle_event({ "key", keys.enter })
    list:handle_event({ "mouse_click", 1, 1, 4 })
    list:handle_event({ "mouse_click", 3, 1, 4 })
    expect(selected[1]):eq("mod:second")
    expect(selected[2]):eq("mod:first")
    expect(#selected):eq(2)
    expect(#actions):eq(1)
  end)
end)
