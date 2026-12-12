local StockList = require "artist.gui.stock_list"

describe("stock rule list", function()
  it("shows rules and supports selection and controls on a narrow screen", function()
    local rows, x, y = {}, 1, 1
    local target = { getSize = function() return 26, 10 end }
    function target.setCursorPos(nx, ny) x, y = nx, ny end
    function target.setTextColour() end
    function target.setBackgroundColour() end
    function target.write(text)
      local old = rows[y] or (" "):rep(26)
      rows[y] = old:sub(1, x - 1) .. text .. old:sub(x + #text)
      x = x + #text
    end
    stub(_G, "term", target)
    local rules = {
      { hash = "a", display_name = "Apple", target = 20, count = 4, enabled = true },
      { hash = "b", display_name = "Bread", target = 10, count = 0, enabled = false },
    }
    local toggled, edited, removed
    local stock = {
      snapshot = function() return rules end,
      set = function(_, hash, _, _, enabled) toggled = { hash, enabled }; return true end,
      remove = function(_, hash) removed = hash; return true end,
    }
    local context = { mediator = require("artist.lib.mediator")() }
    local view = StockList(context, stock, function(rule) edited = rule.hash end)
    view:attach(function() end)
    local palette = { white = 1, grey = 1, lightGrey = 1, cyan = 1, red = 1 }
    view:draw(target, palette)
    expect(rows[3]:find("4/20 Apple", 1, true) ~= nil):eq(true)
    expect(rows[10]:find("[Del]", 1, true) ~= nil):eq(true)
    view:handle_event({ "mouse_click", 1, 1, 4 })
    view:handle_event({ "mouse_click", 1, 8, 10 })
    expect(toggled[1]):eq("b")
    expect(toggled[2]):eq(true)
    view:edit()
    expect(edited):eq("b")
    view:handle_event({ "mouse_click", 1, 17, 10 })
    expect(removed):eq("b")
  end)
end)
