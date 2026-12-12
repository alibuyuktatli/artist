local output = require "artist.items.output"

describe("output inventories", function()
  it("balances exact excess, unrelated items and deficits using the configured delay", function()
    local contents = {
      [1] = { name = "a", count = 5 },
      [2] = { name = "a", count = 7 },
      [3] = { name = "other", count = 4 },
    }
    local inserted, extracted, ignored, delay = {}, {}, {}, nil
    local items = {}
    function items.hash_item(item) return item.name end
    function items:insert(chest, slot, count, done)
      inserted[slot] = count
      done(count)
    end
    function items:extract(chest, hash, count, slot, done)
      extracted[hash] = count
      done(count)
    end
    local inventories = { add_ignored_name = function(_, name) ignored[name] = true end }
    local config = { chests = { chest = { a = 7, b = 3 } }, delay = 11 }
    local group = {}
    function group:define() return self end
    function group:get() return config end
    local context = { config = { group = function() return group end } }
    function context:require(name) return name == "artist.core.items" and items or inventories end
    function context:spawn(fn) self.task = fn end
    stub(peripheral, "call", function() return contents end)
    stub(_G, "sleep", function(n) delay = n error("stop") end)
    output(context)
    pcall(context.task)
    expect(ignored.chest):eq(true)
    expect(inserted[1]):eq(5)
    expect(inserted[2]):eq(nil)
    expect(inserted[3]):eq(4)
    expect(extracted.b):eq(3)
    expect(extracted.a):eq(nil)
    expect(delay):eq(11)
  end)
end)
