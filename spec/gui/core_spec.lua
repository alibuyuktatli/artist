local gui = require "artist.gui.core"

describe("UI redraws", function()
  it("schedules repeated redraws triggered outside input events", function()
    local events, draws, pulls = {}, 0, 0
    stub(os, "queueEvent", function(name) events[#events + 1] = name end)
    local target = {}
    function target.getPaletteColour() return 1, 1, 1 end
    function target.setPaletteColour() end
    function target.setBackgroundColour() end
    function target.setTextColour() end
    function target.clear() end
    function target.getCursorBlink() return false end
    function target.getTextColour() return 1 end
    function target.getCursorPos() return 1, 1 end
    function target.setCursorPos() end
    local widget = {
      attach = gui.basic_attach,
      draw = function() draws = draws + 1 end,
    }
    stub(os, "pullEvent", function()
      pulls = pulls + 1
      if pulls == 4 then error("test complete") end
      if pulls > 1 then widget:mark_dirty() end
      expect(#events):eq(1)
      return table.remove(events, 1)
    end)
    local ui = gui.UI(target)
    ui:push(widget)
    local ok, err = pcall(function() ui:run() end)
    expect(ok):eq(false)
    expect(tostring(err):find("test complete", 1, true) ~= nil):eq(true)
    expect(draws):eq(3)
  end)
end)
