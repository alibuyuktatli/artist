local turtle_helpers = require "artist.lib.turtle"

local function setup(modems)
  stub(redstone, "getSides", function() return { "left", "right", "back" } end)
  stub(_G, "peripheral", {
    getType = function(side) return modems[side] and "modem" or nil end,
    wrap = function(side)
      local modem = modems[side]
      return {
        isWireless = function() return modem.wireless or false end,
        getNameLocal = function()
          if modem.wireless then error("Wireless modems have no local network name") end
          return modem.name
        end,
      }
    end,
  })
end

describe("turtle network name", function()
  it("ignores wireless modems before and after the connected wired modem", function()
    for _, modems in ipairs({
      { left = { name = "turtle_0" }, right = { wireless = true } },
      { left = { wireless = true }, right = { name = "turtle_0" } },
    }) do
      setup(modems)
      expect(turtle_helpers.get_name()):eq("turtle_0")
    end
  end)

  it("ignores unconnected wired modems without hiding multiple connected modems", function()
    setup({ left = {}, right = { name = "turtle_0" }, back = {} })
    expect(turtle_helpers.get_name()):eq("turtle_0")
    setup({ left = { name = "turtle_0" }, right = { name = "turtle_1" } })
    local ok, err = pcall(turtle_helpers.get_name)
    expect(ok):eq(false)
    expect(tostring(err):find("multiple modems", 1, true) ~= nil):eq(true)
  end)

  it("reports no wired network when only wireless or unconnected modems exist", function()
    setup({ left = { wireless = true }, right = {} })
    local ok, err = pcall(turtle_helpers.get_name)
    expect(ok):eq(false)
    expect(tostring(err):find("none on the network", 1, true) ~= nil):eq(true)
  end)
end)
