local create_smelting = require "artist.items.smelting"

local function setup(machines, transfer)
  local tasks, ignored_names, ignored_types, notices, inserts = {}, {}, {}, {}, {}
  local group = {}
  function group:define(name, _, default, validate)
    self[name] = name == "machines" and machines or default
    local ok, err = validate(name, self[name])
    if not ok then error(err) end
    return self
  end
  function group:get() return self end
  local items = {
    extract = function(_, chest, hash, count, slot, done)
      transfer(chest, hash, count, slot, done)
    end,
    insert = function(_, chest, slot, item, done)
      inserts[#inserts + 1] = { chest = chest, slot = slot, item = item }
      done(item.count)
    end,
  }
  local inventories = {
    add_ignored_name = function(_, name) ignored_names[name] = true end,
    add_ignored_type = function(_, name) ignored_types[name] = true end,
  }
  local context = {
    config = { group = function() return group end },
    mediator = { publish = function(_, event, value)
      notices[#notices + 1] = { event = event, message = value.error }
    end },
    spawn = function(_, fn) tasks[#tasks + 1] = fn end,
    require = function(_, module)
      if module == "artist.core.items" then return items end
      return inventories
    end,
  }
  return create_smelting(context), tasks, ignored_names, ignored_types, notices, inserts
end

describe("buffered smelting", function()
  it("excludes machine inventories and reports partial transfers", function()
    local machine, _, ignored, types, notices = setup({
      Factory = { input = "chest_in", output = "chest_out" },
    }, function(chest, hash, count, slot, done)
      expect(chest):eq("chest_in")
      expect(hash):eq("mod:ore")
      expect(count):eq(20)
      expect(slot):eq(nil)
      done(7)
    end)
    expect(ignored.chest_in):eq(true)
    expect(ignored.chest_out):eq(true)
    expect(types.basicSmeltingFactory):eq(true)
    expect(machine.names[1]):eq("Factory")
    machine:send("Factory", "mod:ore", 20)
    expect(notices[1].event):eq("smelt.error")
    expect(notices[1].message:find("7/20", 1, true) ~= nil):eq(true)
  end)

  it("returns output and reports an unreachable output only once", function()
    local calls = 0
    stub(_G, "peripheral", { call = function(chest, method)
      expect(chest):eq("chest_out")
      expect(method):eq("list")
      calls = calls + 1
      if calls < 3 then error("offline") end
      return { [2] = { name = "mod:ingot", count = 4 } }
    end })
    stub(_G, "sleep", function()
      if calls == 3 then error("done") end
    end)
    local _, tasks, _, _, notices, inserts = setup({
      Factory = { input = "chest_in", output = "chest_out" },
    }, function() end)
    local ok, err = pcall(tasks[1])
    expect(ok):eq(false)
    expect(tostring(err):find("done", 1, true) ~= nil):eq(true)
    expect(#notices):eq(1)
    expect(inserts[1].chest):eq("chest_out")
    expect(inserts[1].slot):eq(2)
    expect(inserts[1].item.count):eq(4)
  end)

  it("rejects shared input or output inventories", function()
    local ok, err = pcall(setup, {
      Factory = { input = "same", output = "same" },
    }, function() end)
    expect(ok):eq(false)
    expect(tostring(err):find("unique", 1, true) ~= nil):eq(true)
  end)
end)
