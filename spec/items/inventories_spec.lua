local Inventories = require "artist.items.inventories"

describe("initial inventory discovery", function()
  it("reports completion only after all attached inventories are registered", function()
    local task, manager, events, loaded = nil, nil, 0, {}
    local group = {}
    function group:define() return self end
    function group:get()
      return { rescan = 10, ignored_names = {}, ignored_types = {} }
    end
    local items = { inventories = {} }
    function items:load_peripheral(name)
      expect(manager.initial_discovery):eq(true)
      loaded[#loaded + 1] = name
    end
    local context = {
      config = { group = function() return group end },
      mediator = { publish = function(_, event)
        if event == "items.inventories_change" then
          expect(#loaded):eq(2)
          expect(manager.initial_discovery):eq(false)
          events = events + 1
        end
      end },
    }
    function context:require() return items end
    function context:spawn(fn) task = fn end
    stub(_G, "peripheral", {
      getNames = function() return { "chest1", "chest2" } end,
      getType = function() return "inventory" end,
    })
    stub(os, "startTimer", function() return 1 end)
    stub(os, "pullEvent", function() error("done") end)
    manager = Inventories(context)
    expect(manager.initial_discovery):eq(true)
    local ok, err = pcall(task)
    expect(ok):eq(false)
    expect(tostring(err):find("done", 1, true) ~= nil):eq(true)
    expect(events):eq(1)
  end)
end)
