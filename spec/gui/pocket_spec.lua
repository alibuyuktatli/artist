local function run(events, respond)
  local state = { rows = {}, backgrounds = {}, calls = {}, timers = {}, reads = 0 }
  local x, y, bg, fg, queued = 1, 1, nil, nil, {}
  stub(_G, "colours", { black = 1, white = 2, grey = 4, lightGrey = 8, cyan = 16, green = 32 })
  local target = {}
  function target.getSize() return 26, 20 end
  function target.setCursorPos(nx, ny) x, y = nx, ny end
  function target.write(text)
    if x + #text - 1 > 26 then error("Pocket text overflow") end
    local old = state.rows[y] or (" "):rep(26)
    state.rows[y] = old:sub(1, x - 1) .. text .. old:sub(x + #text)
    state.backgrounds[y] = { bg = bg, fg = fg }
    x = x + #text
  end
  function target.setBackgroundColour(value) bg = value end
  function target.setTextColour(value) fg = value end
  function target.setCursorBlink(value) state.blink = value end
  function target.clear() state.rows = {} end
  stub(_G, "term", target)
  stub(fs, "exists", function() return true end)
  stub(fs, "open", function() return { readAll = function() return "" end, close = function() end } end)
  stub(textutils, "unserialize", function() return { server = 10, token = ("x"):rep(32) } end)
  stub(_G, "read", function() state.reads = state.reads + 1; return "3" end)
  local client = { session = "session" }
  state.client = client
  function client:request(op, args)
    state.calls[#state.calls + 1] = { op = op, args = args }
    if respond then
      local result, err = respond(op, args, state)
      if result or err then return result, err end
    end
    if op == "hello" then return { message = "Connected to storage." }
    elseif op == "list" then
      return { items = { { hash = "test:gear", name = "Gear", count = 10, craft = true } }, page = 1, pages = 1, total = 1 }
    elseif op == "player" then
      return { items = { { slot = 0, name = "Ore", id = "test:ore", identity = "ore", count = 7 } },
        page = 1, pages = 1, total = 1 }
    else return { message = "Transferred 3 items." } end
  end
  function client:retry()
    state.calls[#state.calls + 1] = { op = "retry" }
    self.pending = nil
    return { message = "Transferred 3 items." }
  end
  stub(package.loaded, "artist.remote.client", function() return client end)
  local timer_id = 0
  stub(os, "startTimer", function(delay)
    timer_id = timer_id + 1
    state.timers[delay] = timer_id
    return timer_id
  end)
  stub(os, "cancelTimer", function() end)
  stub(os, "queueEvent", function(...) queued[#queued + 1] = { ... } end)
  stub(os, "pullEvent", function(filter) return coroutine.yield(filter) end)
  stub(_G, "parallel", { waitForAny = function(...)
    local threads, filters = {}, {}
    local function resume(i, ...)
      local ok, filter = coroutine.resume(threads[i], ...)
      if not ok then error(filter, 0) end
      filters[i] = filter
      return coroutine.status(threads[i]) == "dead"
    end
    for i, fn in ipairs({ ... }) do
      threads[i] = coroutine.create(fn)
      if resume(i) then return end
    end
    local next_event = 1
    for _ = 1, 1000 do
      local event
      if #queued > 0 then event = table.remove(queued, 1)
      else
        if not events[next_event] then error("Pocket test ran out of events") end
        event = { events[next_event](state) }
        next_event = next_event + 1
      end
      for i in ipairs(threads) do
        if not filters[i] or filters[i] == event[1] then
          if resume(i, table.unpack(event)) then return end
        end
      end
    end
    error("Pocket event loop did not finish")
  end })
  dofile("src/pocket.lua")
  return state
end

local function key(value) return function() return "key", value end end
local function timer(delay) return function(s) return "timer", s.timers[delay] end end

describe("pocket terminal", function()
  it("refreshes after take and store while retaining the transfer result", function()
    local gear_count, ore_count = 10, 7
    local s = run({
      function(s)
        expect(s.rows[19]:find("[Take]", 1, true) ~= nil):eq(true)
        expect(s.backgrounds[19].bg):eq(colours.grey)
        expect(s.backgrounds[20].bg):eq(colours.grey)
        expect(s.rows[17]:match("^Page 1/1%s*$") ~= nil):eq(true)
        expect(s.rows[18]:match("^%s*$") ~= nil):eq(true)
        return "key", keys.enter
      end,
      function(s)
        expect(s.calls[3].op):eq("extract")
        expect(s.calls[4].op):eq("list")
        expect(s.rows[18]:find("Transferred 3 items.", 1, true) ~= nil):eq(true)
        expect(s.rows[4]:sub(-1)):eq("7")
        return "key", keys.tab
      end,
      function(s)
        expect(s.rows[19]:find("[Store]", 1, true) ~= nil):eq(true)
        return "key", keys.enter
      end,
      function(s)
        expect(s.rows[4]:sub(-1)):eq("4")
        return "key", keys.q
      end,
    }, function(op)
      if op == "extract" then gear_count = gear_count - 3
      elseif op == "deposit" then ore_count = ore_count - 3
      elseif op == "list" then
        return { items = { { hash = "test:gear", name = "Gear", count = gear_count, craft = true } },
          page = 1, pages = 1, total = 1 }
      elseif op == "player" then
        return { items = { { slot = 0, name = "Ore", id = "test:ore", identity = "ore", count = ore_count } },
          page = 1, pages = 1, total = 1 }
      end
    end)
    expect(s.calls[3].args.hash):eq("test:gear")
    expect(s.calls[3].args.count):eq(3)
    expect(s.calls[6].op):eq("deposit")
    expect(s.calls[6].args.slot):eq(0)
    expect(s.calls[6].args.identity):eq("ore")
    expect(s.calls[7].op):eq("player")
  end)

  it("edits search inline, debounces requests and keeps hotkey letters in the input", function()
    local s = run({
      function(s)
        expect(s.backgrounds[2].bg):eq(colours.white)
        return "mouse_click", 1, 1, 2
      end,
      function() return "char", "q" end,
      key(keys.q),
      key(keys.backspace),
      function() return "paste", "ge" end,
      function() return "char", "r" end,
      key(keys.left),
      function() return "char", "a" end,
      function(s)
        expect(s.rows[2]:sub(1, 4)):eq("gear")
        expect(s.blink):eq(true)
        expect(#s.calls):eq(2)
        return "timer", s.timers[0.3]
      end,
      key(keys.escape),
      key(keys.q),
    })
    expect(s.reads):eq(0)
    expect(s.calls[3].op):eq("list")
    expect(s.calls[3].args.query):eq("gear")
  end)

  it("polls every five seconds and preserves selection when inventory rows reorder", function()
    local lists = 0
    local s = run({
      key(keys.down),
      timer(5),
      function(s)
        expect(s.rows[4]:find("Ore", 1, true) ~= nil):eq(true)
        expect(s.rows[4]:find("4", 1, true) ~= nil):eq(true)
        return "key", keys.enter
      end,
      key(keys.q),
    }, function(op)
      if op ~= "list" then return end
      lists = lists + 1
      local gear = { hash = "test:gear", name = "Gear", count = 10 }
      local ore = { hash = "test:ore", name = "Ore", count = lists == 1 and 7 or 4 }
      return { items = lists == 1 and { gear, ore } or { ore, gear }, page = 1, pages = 1, total = 2 }
    end)
    expect(s.calls[3].op):eq("list")
    expect(s.calls[4].op):eq("extract")
    expect(s.calls[4].args.hash):eq("test:ore")
    expect(s.timers[5] > 1):eq(true)
  end)

  it("keeps search responsive while the network is waiting and discards stale results", function()
    local lists = 0
    local s = run({
      timer(5),
      key(keys.f),
      function() return "paste", "ore" end,
      timer(0.3),
      function(s)
        expect(s.rows[2]:sub(1, 3)):eq("ore")
        return "rednet_message", 10
      end,
      key(keys.escape),
      key(keys.q),
    }, function(op, args)
      if op ~= "list" then return end
      lists = lists + 1
      if lists == 2 then os.pullEvent("rednet_message") end
      return { items = { { hash = args.query == "ore" and "test:ore" or "test:gear",
        name = args.query == "ore" and "Ore" or "Gear", count = 7 } }, page = 1, pages = 1, total = 1 }
    end)
    expect(s.calls[4].args.query):eq("ore")
    expect(#s.calls):eq(4)
  end)

  it("does not poll or repeat a transfer with an unknown result, and refreshes after explicit retry", function()
    local s = run({
      key(keys.enter),
      timer(5),
      function(s)
        expect(#s.calls):eq(3)
        expect(s.rows[20]:find("[Retry]", 1, true) ~= nil):eq(true)
        return "key", keys.r
      end,
      key(keys.q),
    }, function(op, _, s)
      if op == "extract" then
        s.client.pending = { op = op }
        return nil, "No response. Result unknown; use Retry."
      end
    end)
    expect(s.calls[4].op):eq("retry")
    expect(s.calls[5].op):eq("list")
    expect(s.client.pending):eq(nil)
  end)

  it("filters player items inline and restores each tab's search", function()
    local s = run({
      key(keys.f),
      function() return "paste", "gear" end,
      key(keys.escape),
      key(keys.tab),
      key(keys.f),
      function() return "paste", "missing" end,
      timer(0.3),
      function(s)
        expect(s.rows[4]:find("No items.", 1, true) ~= nil):eq(true)
        return "key", keys.escape
      end,
      key(keys.tab),
      function(s)
        expect(s.rows[2]:sub(1, 4)):eq("gear")
        expect(s.rows[4]:find("Gear", 1, true) ~= nil):eq(true)
        return "key", keys.q
      end,
    })
    expect(s.calls[#s.calls].args.query):eq("gear")
    expect(s.reads):eq(0)
  end)

  it("refreshes after craft and known transfer failures without hiding their feedback", function()
    local s = run({
      key(keys.c),
      function(s)
        expect(s.rows[18]:find("Craft queued.", 1, true) ~= nil):eq(true)
        return "key", keys.enter
      end,
      function(s)
        expect(s.rows[18]:find("Storage unavailable.", 1, true) ~= nil):eq(true)
        return "key", keys.q
      end,
    }, function(op)
      if op == "craft" then return { message = "Craft queued." }
      elseif op == "extract" then return nil, "Storage unavailable." end
    end)
    expect(s.calls[3].op):eq("craft")
    expect(s.calls[4].op):eq("list")
    expect(s.calls[5].op):eq("extract")
    expect(s.calls[6].op):eq("list")
  end)

  it("changes pages automatically at list boundaries and selects the correct edge item", function()
    local events = { key(keys.up) }
    for _ = 1, 39 do events[#events + 1] = key(keys.down) end
    events[#events + 1] = key(keys.down)
    events[#events + 1] = function(s)
      expect(s.rows[17]:match("^Page 2/2%s*$") ~= nil):eq(true)
      expect(s.rows[4]:find("Item 41", 1, true) ~= nil):eq(true)
      expect(s.backgrounds[4].bg):eq(colours.lightGrey)
      return "key", keys.down
    end
    events[#events + 1] = key(keys.down)
    events[#events + 1] = key(keys.up)
    events[#events + 1] = function(s)
      expect(#s.calls):eq(3)
      return "mouse_scroll", -1
    end
    events[#events + 1] = function(s)
      expect(s.rows[17]:match("^Page 1/2%s*$") ~= nil):eq(true)
      expect(s.rows[16]:find("Item 40", 1, true) ~= nil):eq(true)
      expect(s.backgrounds[16].bg):eq(colours.lightGrey)
      return "key", keys.enter
    end
    events[#events + 1] = key(keys.q)
    local s = run(events, function(op, args)
      if op ~= "list" then return end
      local items = {}
      local first, last = args.page == 1 and 1 or 41, args.page == 1 and 40 or 42
      for n = first, last do items[#items + 1] = { hash = "test:item_" .. n, name = "Item " .. n, count = n } end
      return { items = items, page = args.page, pages = 2, total = 42 }
    end)
    expect(s.calls[3].args.page):eq(2)
    expect(s.calls[4].args.page):eq(1)
    expect(s.calls[5].args.hash):eq("test:item_40")
  end)

  it("hands search focus to down and up navigation before transferring the selected result", function()
    local s = run({
      key(keys.f),
      function() return "paste", "ore" end,
      key(keys.down),
      key(keys.enter),
      key(keys.f),
      key(keys.up),
      key(keys.enter),
      key(keys.q),
    }, function(op, args)
      if op ~= "list" or args.query ~= "ore" then return end
      return { items = {
        { hash = "test:ore_1", name = "Ore 1", count = 5 },
        { hash = "test:ore_2", name = "Ore 2", count = 5 },
      }, page = 1, pages = 1, total = 2 }
    end)
    local extracted = {}
    for _, call in ipairs(s.calls) do
      if call.op == "extract" then extracted[#extracted + 1] = call.args.hash end
    end
    expect(extracted[1]):eq("test:ore_2")
    expect(extracted[2]):eq("test:ore_1")
    expect(s.reads):eq(2)
  end)

  it("waits for current search results before Enter opens the transfer prompt", function()
    local delayed = false
    local s = run({
      key(keys.f),
      function() return "paste", "ore" end,
      key(keys.enter),
      function(s)
        expect(s.reads):eq(0)
        return "rednet_message", 10
      end,
      key(keys.q),
    }, function(op, args, s)
      if op ~= "list" or args.query ~= "ore" then return end
      if not delayed then
        delayed = true
        s.client.pending = { op = op }
        os.pullEvent("rednet_message")
        s.client.pending = nil
      end
      return { items = { { hash = "test:ore", name = "Ore", count = 7 } }, page = 1, pages = 1, total = 1 }
    end)
    expect(s.calls[4].op):eq("extract")
    expect(s.calls[4].args.hash):eq("test:ore")
    expect(s.reads):eq(1)
  end)

  it("cancels search Enter on a failed refresh instead of transferring stale items later", function()
    local failed = false
    local s = run({
      key(keys.f),
      function() return "paste", "ore" end,
      key(keys.enter),
      timer(5),
      key(keys.q),
    }, function(op, args)
      if op == "list" and args.query == "ore" and not failed then
        failed = true
        return nil, "Cannot refresh search."
      end
    end)
    expect(s.reads):eq(0)
    for _, call in ipairs(s.calls) do expect(call.op == "extract"):eq(false) end
  end)

  it("keeps down and Enter in order when a search request is already in flight", function()
    local delayed = false
    local s = run({
      key(keys.f),
      function() return "paste", "ore" end,
      timer(0.3),
      key(keys.down),
      key(keys.enter),
      function(s)
        expect(s.reads):eq(0)
        return "rednet_message", 10
      end,
      key(keys.q),
    }, function(op, args, s)
      if op ~= "list" or args.query ~= "ore" then return end
      if not delayed then
        delayed = true
        s.client.pending = { op = op }
        os.pullEvent("rednet_message")
        s.client.pending = nil
      end
      return { items = {
        { hash = "test:ore_1", name = "Ore 1", count = 5 },
        { hash = "test:ore_2", name = "Ore 2", count = 5 },
      }, page = 1, pages = 1, total = 2 }
    end)
    expect(s.calls[4].op):eq("extract")
    expect(s.calls[4].args.hash):eq("test:ore_2")
    expect(s.reads):eq(1)
  end)
end)
