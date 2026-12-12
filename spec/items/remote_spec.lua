local Remote = require "artist.items.remote"
local Crypto = require "artist.remote.crypto"
local Serialise = require "artist.lib.serialise"

local function setup(modern, options)
  options = options or {}
  local buffer_slot = options.buffer_slot or 1
  local token = ("x"):rep(32)
  local buffer, player, replies, tasks = {}, {}, {}, {}
  local extracted, deposited, crafts, delivered = 0, 0, 0, 64
  local hold_extract, release_extract
  local stock = { ["test:gear"] = { count = 10, details = { displayName = "Gear" } } }
  local config = { enabled = true, modem = "left", manager = "manager", buffer = "buffer",
    direction = options.direction or "up", token = token }
  local group = {}
  function group:define(name, _, default, validate)
    if config[name] == nil then config[name] = default end
    local ok, err = validate(name, config[name])
    if not ok then error(err) end
    return self
  end
  function group:get() return config end
  local ignored = {}
  local items = { item_cache = stock, inventories = {} }
  function items:extract(chest, hash, count, _, done)
    expect(chest):eq("buffer")
    extracted = extracted + 1
    local amount = math.min(count, stock[hash] and stock[hash].count or 0)
    if amount > 0 then buffer[buffer_slot] = { name = hash, count = amount } end
    if hold_extract then release_extract = function() done(amount) end else done(amount) end
  end
  function items:insert(chest, slot, item, done)
    expect(chest):eq("buffer")
    buffer[slot] = nil
    done(item.count)
  end
  stub(textutils, "serializeJSON", function(item) return item.name .. ":" .. tostring(item.nbt or "") end)
  stub(fs, "exists", function() return false end)
  stub(os, "epoch", function() return 1000 end)
  stub(os, "getComputerID", function() return 10 end)
  stub(textutils, "unserialize", Serialise.deserialise)
  local codecs = {}
  local function codec(id, key)
    if key then return Crypto.create(key, id) end
    if not codecs[id] then codecs[id] = Crypto.create(token, id) end
    return codecs[id]
  end
  stub(_G, "rednet", {
    open = function() end,
    send = function(sender, response)
      replies[#replies + 1] = { sender = sender, response = assert(codec(sender):open(response, "response", 10)), wire = response }
    end,
  })
  stub(_G, "peripheral", {
    getMethods = function()
      return modern and { "list", "importItem", "exportItem" }
        or { "getItems", "addItemToPlayer", "removeItemFromPlayer" }
    end,
    hasType = function(name, kind)
      return (name == "left" and kind == "modem") or (name == "manager" and kind == "inventory_manager")
        or (name == "buffer" and kind == "inventory")
    end,
    call = function(name, method, direction, filter)
      if method == "isWireless" then return true end
      if method == "getOwner" then error("Owner checks must not be performed") end
      if method == "getItems" then return player end
      if method == "list" then return name == "manager" and player or buffer end
      expect(name):eq("manager")
      expect(direction):eq(modern and (options.direction == "" and "buffer" or "@up") or "up")
      if method == "addItemToPlayer" or method == "importItem" then
        expect(method):eq(modern and "importItem" or "addItemToPlayer")
        expect(filter.fromSlot):eq(modern and buffer_slot or buffer_slot - 1)
        if modern and direction == "buffer" and buffer_slot > 27 then return 0 end
        local amount = math.min(filter.count, delivered)
        buffer[buffer_slot].count = buffer[buffer_slot].count - amount
        if buffer[buffer_slot].count == 0 then buffer[buffer_slot] = nil end
        return amount
      end
      if method == "removeItemFromPlayer" or method == "exportItem" then
        expect(method):eq(modern and "exportItem" or "removeItemFromPlayer")
        expect(filter.fromSlot):eq(modern and 7 or 0)
        if modern then expect(filter.nbtHash):eq("original") end
        deposited = deposited + 1
        buffer[buffer_slot] = { name = filter.name, count = filter.count }
        return filter.count
      end
      error("Unexpected method: " .. method)
    end,
  })
  local context = {
    config = { data = {}, group = function() return group end },
    mediator = { publish = function(_, event) if event == "craft.request" then crafts = crafts + 1 end end },
    craft_turtle = {},
  }
  function context:require(module)
    if module == "artist.core.items" then return items end
    return { initial_discovery = false, add_ignored_name = function(_, name) ignored[name] = true end }
  end
  function context:spawn(fn) tasks[#tasks + 1] = fn end
  local service = Remote(context)
  service:receive(12, codec(12):seal({ op = "hello", seq = 1 }, "request", 10), "artist.remote.v2")
  local session = replies[1].response.session
  local function packet(seq, op, extra)
    local request = { seq = seq, op = op, session = session }
    for key, value in pairs(extra or {}) do request[key] = value end
    return request
  end
  local function encode(request, sender)
    local payload = {}
    for k, v in pairs(request) do if k ~= "token" then payload[k] = v end end
    return codec(sender or 12, request.token):seal(payload, "request", 10)
  end
  local function send(request, sender)
    service:receive(sender or 12, encode(request, sender), "artist.remote.v2")
  end
  return { service = service, packet = packet, send = send, replies = replies, player = player,
    buffer = buffer, stock = stock, ignored = ignored, encode = encode,
    extracted = function() return extracted end, deposited = function() return deposited end,
    crafts = function() return crafts end,
    delivered = function(value) delivered = value end,
    hold = function() hold_extract = true end, release = function() release_extract() end }
end

describe("remote inventory bridge", function()
  it("reports a failed player transfer and returns every staged item to storage", function()
    local t = setup(true)
    t.delivered(0)
    local request = t.packet(2, "extract", { hash = "test:gear", count = 3 })
    t.send(request)
    t.service:process()
    local response = t.replies[#t.replies].response
    expect(response.ok):eq(false)
    expect(response.error:find("storage sent 3", 1, true) ~= nil):eq(true)
    expect(response.error:find("player inventory space", 1, true) ~= nil):eq(true)
    expect(next(t.buffer)):eq(nil)
    t.send(request)
    expect(t.service:process()):eq(false)
    expect(t.extracted()):eq(1)
  end)

  it("distinguishes missing storage stock from a player transfer failure", function()
    local t = setup(true)
    t.send(t.packet(2, "extract", { hash = "test:missing", count = 3 }))
    t.service:process()
    local response = t.replies[#t.replies].response
    expect(response.ok):eq(false)
    expect(response.error:find("Storage sent 0", 1, true) ~= nil):eq(true)
    expect(next(t.buffer)):eq(nil)
  end)

  it("uses the 0.8 API, directional buffers and one-based transfer slots", function()
    local t = setup(true)
    t.send(t.packet(2, "extract", { hash = "test:gear", count = 3 }))
    t.service:process()
    expect(t.replies[#t.replies].response.data.moved):eq(3)
    expect(next(t.buffer)):eq(nil)
    t.player[7] = { name = "test:ore", displayName = "Ore", count = 5, nbt = "original" }
    t.player[37] = { name = "test:helmet", count = 1 }
    t.send(t.packet(3, "player"))
    t.service:process()
    local list = t.replies[#t.replies].response.data.items
    expect(#list):eq(1)
    expect(list[1].slot):eq(6)
    t.send(t.packet(4, "deposit", { slot = list[1].slot, identity = list[1].identity, count = 2 }))
    t.service:process()
    expect(t.deposited()):eq(1)
    expect(t.replies[#t.replies].response.data.moved):eq(2)
    expect(next(t.buffer)):eq(nil)
    t.player[7].nbt = "changed"
    t.send(t.packet(5, "deposit", { slot = list[1].slot, identity = list[1].identity, count = 2 }))
    t.service:process()
    expect(t.replies[#t.replies].response.ok):eq(false)
    expect(t.deposited()):eq(1)
  end)

  it("transfers from the second half of a double chest using directional access", function()
    local t = setup(true, { buffer_slot = 28 })
    t.send(t.packet(2, "extract", { hash = "test:gear", count = 3 }))
    t.service:process()
    expect(t.replies[#t.replies].response.ok):eq(true)
    expect(t.replies[#t.replies].response.data.moved):eq(3)
    expect(next(t.buffer)):eq(nil)
  end)

  it("preserves named access when no direction is configured on 0.8", function()
    local t = setup(true, { direction = "" })
    t.send(t.packet(2, "extract", { hash = "test:gear", count = 3 }))
    t.service:process()
    expect(t.replies[#t.replies].response.data.moved):eq(3)
    expect(next(t.buffer)):eq(nil)
  end)

  it("preserves the legacy upward direction when it is left empty", function()
    local t = setup(false, { direction = "" })
    t.send(t.packet(2, "extract", { hash = "test:gear", count = 3 }))
    t.service:process()
    expect(t.replies[#t.replies].response.data.moved):eq(3)
    expect(next(t.buffer)):eq(nil)
  end)

  it("ignores unauthorized requests and excludes dedicated inventories", function()
    local t = setup()
    expect(t.ignored.buffer):eq(true)
    expect(t.ignored.manager):eq(true)
    t.send(t.packet(2, "extract", { hash = "test:gear", count = 2, token = ("y"):rep(32) }))
    expect(t.service:process()):eq(false)
    expect(t.extracted()):eq(0)
  end)

  it("accepts any pocket ID with the shared token without checking the owner", function()
    local t = setup()
    t.send(t.packet(2, "extract", { hash = "test:gear", count = 2 }), 99)
    expect(t.service:process()):eq(true)
    expect(t.extracted()):eq(1)
    expect(t.replies[#t.replies].sender):eq(99)
    expect(t.replies[#t.replies].response.data.moved):eq(2)
    t.send(t.packet(2, "player"), 100)
    expect(t.service:process()):eq(true)
    expect(t.replies[#t.replies].response.ok):eq(true)
  end)

  it("rejects tampered, plaintext and sender-relabelled requests before moving items", function()
    local t = setup(true)
    local request = t.packet(2, "extract", { hash = "test:gear", count = 3 })
    local packet = t.encode(request)
    t.service:receive(13, packet, "artist.remote.v2")
    t.service:receive(12, request, "artist.remote.v2")
    local original = packet.data
    packet.data = string.char((packet.data:byte(1) + 1) % 256) .. packet.data:sub(2)
    t.service:receive(12, packet, "artist.remote.v2")
    expect(t.service:process()):eq(false)
    expect(t.extracted()):eq(0)
    packet.data = original
    t.service:receive(12, packet, "artist.remote.v2")
    expect(t.service:process()):eq(true)
    expect(t.extracted()):eq(1)
    expect(t.replies[#t.replies].wire.token):eq(nil)
    expect(t.replies[#t.replies].wire.data:find("test:gear", 1, true)):eq(nil)
  end)

  it("reports oversized replies as encrypted errors without stopping the service", function()
    local t = setup(true)
    t.stock["test:gear"].details.displayName = ("n"):rep(65536)
    t.send(t.packet(2, "list", { query = "", page = 1 }))
    expect(t.service:process()):eq(true)
    expect(t.replies[#t.replies].response.ok):eq(false)
    expect(t.replies[#t.replies].response.error:find("cannot be encoded", 1, true) ~= nil):eq(true)
    t.send(t.packet(3, "player"))
    expect(t.service:process()):eq(true)
    expect(t.replies[#t.replies].response.ok):eq(true)
  end)

  it("replies to duplicate requests without repeating transfers and returns leftovers", function()
    local t = setup()
    t.delivered(2)
    local request = t.packet(2, "extract", { hash = "test:gear", count = 5 })
    t.send(request)
    t.send(request)
    t.service:process()
    expect(t.extracted()):eq(1)
    expect(t.replies[#t.replies].response.data.moved):eq(2)
    expect(next(t.buffer)):eq(nil)
    t.send(request)
    expect(t.service:process()):eq(false)
    expect(t.replies[#t.replies].response.data.moved):eq(2)
    expect(t.extracted()):eq(1)
  end)

  it("rejects stale sessions and invalid amounts before transfers", function()
    local t = setup()
    t.send(t.packet(2, "extract", { hash = "test:gear", count = 2, session = "old" }))
    expect(t.service:process()):eq(false)
    expect(t.replies[#t.replies].response.ok):eq(false)
    t.send(t.packet(3, "extract", { hash = "test:gear", count = -1 }))
    t.service:process()
    expect(t.extracted()):eq(0)
  end)

  it("does not start a second transfer when a retry arrives during asynchronous extraction", function()
    local t = setup()
    stub(os, "pullEvent", function(filter) return coroutine.yield(filter) end)
    t.hold()
    local request = t.packet(2, "extract", { hash = "test:gear", count = 5 })
    t.send(request)
    local worker = coroutine.create(function() t.service:process() end)
    expect(coroutine.resume(worker)):eq(true)
    expect(coroutine.status(worker)):eq("suspended")
    t.send(request)
    expect(t.service:process()):eq(false)
    expect(t.extracted()):eq(1)
    t.release()
    expect(coroutine.resume(worker, "artist_future")):eq(true)
    expect(coroutine.status(worker)):eq("dead")
    expect(t.replies[#t.replies].response.data.moved):eq(5)
    expect(t.extracted()):eq(1)
  end)

  it("rejects replay after the response cache is evicted", function()
    local t = setup()
    local request = t.packet(2, "extract", { hash = "test:gear", count = 1 })
    t.send(request)
    t.service:process()
    for seq = 3, 35 do
      t.send(t.packet(seq, "player"))
      t.service:process()
    end
    t.send(request)
    expect(t.service:process()):eq(false)
    expect(t.extracted()):eq(1)
    expect(t.replies[#t.replies].response.error:find("expired", 1, true) ~= nil):eq(true)
  end)

  it("deposits only the selected player slot and rejects a changed item", function()
    local t = setup()
    t.player[1] = { slot = 0, name = "test:ore", displayName = "Ore", count = 7, nbt = "original" }
    t.send(t.packet(2, "player"))
    t.service:process()
    local identity = t.replies[#t.replies].response.data.items[1].identity
    t.send(t.packet(3, "deposit", { slot = 0, identity = identity, count = 4 }))
    t.service:process()
    expect(t.deposited()):eq(1)
    expect(t.replies[#t.replies].response.data.moved):eq(4)
    expect(next(t.buffer)):eq(nil)
    t.player[1].nbt = "changed"
    t.send(t.packet(4, "deposit", { slot = 0, identity = identity, count = 4 }))
    t.service:process()
    expect(t.deposited()):eq(1)
    expect(t.replies[#t.replies].response.ok):eq(false)
  end)

  it("paginates output-only searches and queues crafting exactly once", function()
    local t = setup()
    for i = 1, 45 do t.stock["test:item" .. i] = { count = 1, details = { displayName = "Matching " .. i } } end
    t.send(t.packet(2, "list", { query = "Matching", page = 2 }))
    t.service:process()
    local result = t.replies[#t.replies].response.data
    expect(result.total):eq(45)
    expect(#result.items):eq(5)
    expect(result.pages):eq(2)
    stub(textutils, "unserializeJSON", function() return {
      ["test:gear"] = { count = 1, pattern = { { slot = 1, name = "test:ore" } } },
    } end)
    stub(fs, "exists", function() return true end)
    stub(fs, "open", function() return { readAll = function() return "" end, close = function() end } end)
    local request = t.packet(3, "craft", { hash = "test:gear", count = 2 })
    t.send(request)
    t.service:process()
    t.send(request)
    expect(t.crafts()):eq(1)
  end)
end)
