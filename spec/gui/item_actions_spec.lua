local gui = require "artist.gui.core"
local crafting = require "artist.items.crafting"

for _, screen_width in ipairs({ 51, 26 }) do
describe("item action dialog on a " .. screen_width .. "-column screen", function()
  it("uses the selected item and amount", function()
    local saved
    stub(fs, "open", function(_, mode)
      if mode == "w" then return { write = function() end, close = function() end } end
      return nil
    end)
    stub(fs, "exists", function() return false end)
    stub(textutils, "serializeJSON", function(value) saved = value; return "{}" end)
    stub(crafting, "has_recipe", function() return true end)
    stub(_G, "term", { getSize = function() return screen_width, 19 end, current = function() return {} end })
    local layers, tasks, sent, extracted = {}, {}, {}, {}
    local machines = {
      names = { "Factory" },
      send = function(_, name, hash, count) sent = { name, hash, count } end,
    }
    local context = { mediator = require("artist.lib.mediator")() }
    local items = { inventories = {}, item_cache = {}, get_item = function() return { count = 10 } end }
    function context:require(module)
      if module == "artist.items.smelting" then return machines end
      return items
    end
    function context:spawn(fn) tasks[#tasks + 1] = fn end
    local ui = {}
    function ui:push(layer) layers[#layers + 1] = layer end
    function ui:pop() table.remove(layers) end
    function ui:run()
      context.mediator:publish("item_list.update", {
        ["mod:ore"] = { name = "Ore", count = 10, annotations = {} },
      })
      local list = layers[1].children[3]
      list:handle_event({ "mouse_click", 2, 1, 4 })
      local frame = layers[2]
      expect(frame._width):eq(math.min(screen_width - 2, 28))
      expect(frame._height):eq(11)
      expect(frame.children[7].text):eq("Send")
      for i = 5, 8 do
        local button = frame.children[i]
        expect(button.x >= frame._x and button.x + #button.text + 1 < frame._x + frame._width):eq(true)
        expect(button.y >= frame._y and button.y + 2 < frame._y + frame._height):eq(true)
      end
      expect(frame.children[6].x + #frame.children[6].text + 2 <= frame.children[7].x):eq(true)
      expect(frame.children[7].x + #frame.children[7].text + 2 <= frame.children[8].x):eq(true)
      frame.children[2].children[2].changed("20")
      frame.children[5].run()
      frame.children[7].run()
      expect(sent[1]):eq("Factory")
      expect(sent[2]):eq("mod:ore")
      expect(sent[3]):eq(20)
      expect(#layers):eq(1)

      list:handle_event({ "mouse_click", 2, 1, 4 })
      frame = layers[2]
      frame.children[2].children[2].changed("-1")
      frame.children[6].run()
      expect(#layers):eq(2)
      expect(#extracted):eq(0)
      frame.children[2].children[2].changed("12")
      frame.children[6].run()
      expect(extracted[1]):eq("mod:ore")
      expect(extracted[2]):eq(12)
      expect(#layers):eq(1)

      list:handle_event({ "mouse_click", 2, 1, 4 })
      frame = layers[2]
      expect(frame.children[9].text):eq("Stock")
      frame.children[9].run()
      local stock_frame = layers[3]
      stock_frame.children[2].children[2].changed("50")
      stock_frame.children[4].run()
      expect(saved["mod:ore"].target):eq(50)
      expect(saved["mod:ore"].enabled):eq(true)
      ui:pop()
      local stock_x = screen_width < 36 and 16 or 23
      layers[1].children[1].handle_event(nil, { "mouse_click", 1, stock_x, 1 })
      local stock_view = layers[1].children[2]
      stock_view:toggle()
      expect(saved["mod:ore"].enabled):eq(false)
      error("done")
    end
    stub(gui, "UI", function() return ui end)
    require("artist.gui.interface")(context, function(hash, count) extracted = { hash, count } end)
    local ok, err = pcall(tasks[#tasks])
    expect(ok):eq(false)
    expect(tostring(err):find("done", 1, true) ~= nil):eq(true)
  end)
end)
end
