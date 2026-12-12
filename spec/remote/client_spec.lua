local Client = require "artist.remote.client"
local Crypto = require "artist.remote.crypto"
local Serialise = require "artist.lib.serialise"

local function setup()
  local sends, wire, events, timer, mode, server_session = {}, {}, {}, 0, "timeout", "session"
  local token = ("x"):rep(32)
  stub(os, "epoch", function() return 1000 end)
  stub(os, "getComputerID", function() return 12 end)
  stub(textutils, "unserialize", Serialise.deserialise)
  local crypto = Crypto.create(token, 10)
  stub(os, "startTimer", function()
    timer = timer + 1
    events[#events + 1] = { "timer", timer }
    return timer
  end)
  stub(os, "cancelTimer", function() end)
  stub(os, "pullEvent", function() return table.unpack(table.remove(events, 1)) end)
  stub(_G, "peripheral", { getNames = function() return { "back" } end,
    hasType = function() return true end, call = function() return true end })
  stub(_G, "rednet", { open = function() end, send = function(sender, request, protocol)
    wire[#wire + 1] = request
    request = assert(crypto:open(request, "request", 12))
    sends[#sends + 1] = request
    if mode == "success" or mode == "tampered" then
      local response = crypto:seal({ seq = request.seq, session = server_session,
        ok = true, data = { moved = 2, message = "Connected to storage." } }, "response", 12)
      if mode == "tampered" then
        local invalid = {}
        for k, v in pairs(response) do invalid[k] = v end
        invalid.tag = ("\0"):rep(32)
        events[#events + 1] = { "rednet_message", sender, invalid, protocol }
        events[#events + 1] = { "rednet_message", sender, { seq = request.seq, token = token,
          session = server_session, ok = true, data = { moved = 999 } }, protocol }
      end
      events[#events + 1] = { "rednet_message", 99, response, protocol }
      events[#events + 1] = { "rednet_message", sender, response, protocol }
    end
  end })
  return { client = Client({ server = 10, token = token }), sends = sends, wire = wire,
    succeed = function() mode = "success"; events = {} end,
    tamper = function() mode = "tampered"; events = {} end,
    restart = function() server_session = "new-session" end }
end

describe("pocket remote client", function()
  it("encrypts requests and ignores unauthenticated and plaintext replies", function()
    local t = setup()
    t.tamper()
    local result = t.client:request("hello")
    expect(result.moved):eq(2)
    expect(t.wire[1].token):eq(nil)
    expect(t.wire[1].op):eq(nil)
    expect(t.sends[1].token):eq(nil)
    expect(t.client.pending):eq(nil)
  end)
  it("retries the same request and blocks new transfers while the result is unknown", function()
    local t = setup()
    t.client.session = "session"
    local _, err = t.client:request("extract", { hash = "test:gear", count = 2 })
    expect(err:find("Result unknown", 1, true) ~= nil):eq(true)
    expect(#t.sends):eq(3)
    expect(t.sends[1].seq):eq(t.sends[3].seq)
    _, err = t.client:request("extract", { hash = "test:gear", count = 2 })
    expect(#t.sends):eq(3)
    expect(err:find("Retry", 1, true) ~= nil):eq(true)
    t.succeed()
    local result = t.client:retry()
    expect(result.moved):eq(2)
    expect(t.sends[4].seq):eq(t.sends[1].seq)
    expect(t.client.pending):eq(nil)
  end)

  it("connects using the server session and ignores other senders", function()
    local t = setup()
    t.succeed()
    local result = t.client:request("hello")
    expect(result.message):eq("Connected to storage.")
    expect(t.client.session):eq("session")
    t.succeed()
    result = t.client:request("extract", { hash = "test:gear", count = 2 })
    expect(result.moved):eq(2)
    expect(t.sends[2].session):eq("session")
    expect(t.sends[2].seq > t.sends[1].seq):eq(true)
  end)

  it("clears stale sessions without reissuing a transfer after a server restart", function()
    local t = setup()
    t.succeed()
    t.client:request("hello")
    t.restart()
    local result, err = t.client:request("extract", { hash = "test:gear", count = 2 })
    expect(result):eq(nil)
    expect(err:find("Check inventory", 1, true) ~= nil):eq(true)
    expect(t.client.session):eq(nil)
    expect(t.client.pending):eq(nil)
    expect(#t.sends):eq(2)
    result, err = t.client:request("extract", { hash = "test:gear", count = 2 })
    expect(result):eq(nil)
    expect(#t.sends):eq(2)
  end)
end)
