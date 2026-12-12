local Furnaces = require "artist.items.furnaces"

describe("furnace transfer results", function()
  it("reports the combined amount after asynchronous transfers finish", function()
    local callbacks, result = {}, nil
    local furnace = {
      cold_furnaces = { first = {}, second = {} },
      hot_furnaces = {},
      _items = {
        get_item = function() return { count = 32 } end,
        extract = function(_, _, _, _, _, done) callbacks[#callbacks + 1] = done end,
      },
    }
    Furnaces.smelt(furnace, "mod:ore", 32, nil, function(sent) result = sent end)
    expect(#callbacks):eq(2)
    callbacks[2](8)
    expect(result):eq(nil)
    callbacks[1](16)
    expect(result):eq(24)
  end)

  it("reports zero when no furnace is available", function()
    local result
    Furnaces.smelt({ cold_furnaces = {} }, "mod:ore", 10, nil, function(sent) result = sent end)
    expect(result):eq(0)
  end)
end)
