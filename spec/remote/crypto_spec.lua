local Crypto = require "artist.remote.crypto"
local Serialise = require "artist.lib.serialise"

local function hex(value)
  return (value:gsub(".", function(byte) return ("%02x"):format(byte:byte()) end))
end
local function bytes(value)
  return (value:gsub("%x%x", function(pair) return string.char(tonumber(pair, 16)) end))
end
local function setup()
  stub(textutils, "unserialize", Serialise.deserialise)
  local token = ("secret-key-"):rep(4)
  return Crypto.create(token, 12), Crypto.create(token, 10), token
end

describe("encrypted remote packets", function()
  it("matches an independently generated Node encrypted-envelope vector", function()
    local pocket = setup()
    local packet = pocket:seal({}, "request", 10)
    expect(hex(packet.nonce)):eq("328e600924177f653f653eff")
    expect(hex(packet.data)):eq("2b62")
    expect(hex(packet.tag)):eq("0ccdd6e75ab4aa3708865bcf582098a66e347e15a22e0042b30db20939657395")
  end)
  it("matches SHA-256 and HMAC reference vectors across multiple blocks and long keys", function()
    expect(hex(Crypto.sha256(""))):eq("e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    expect(hex(Crypto.sha256("abc"))):eq("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    expect(hex(Crypto.sha256(("a"):rep(1000)))):eq("41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3")
    expect(hex(Crypto.hmac(("\11"):rep(20), "Hi There"))):eq("b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7")
    expect(hex(Crypto.hmac(("\170"):rep(131), "Test Using Larger Than Block-Size Key - Hash Key First")))
      :eq("60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54")
    expect(hex(Crypto.hmac("key", ("a"):rep(1000)))):eq("db636adca1d68c3ad2b38a24933870131c45f55262bf8f07b0c9bdc728ee5fb9")
  end)

  it("matches RFC 8439 and Node ChaCha20 vectors including the next block", function()
    local key = bytes("000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f")
    local nonce = bytes("000000090000004a00000000")
    local expected = "10f1e7e4d13b5915500fdd1fa32071c4c7d1f4c733c068030422aa9ac3d46c4e"
      .. "d2826446079faa0914c2d705d98b02a2b5129cd1de164eb9cbd083e8a2503c4e0a"
    local encrypted = Crypto.chacha20(("\0"):rep(65), key, nonce)
    expect(hex(encrypted)):eq(expected)
    expect(Crypto.chacha20(encrypted, key, nonce)):eq(("\0"):rep(65))
  end)

  it("round trips requests and replies without exposing the key or inventory contents", function()
    local pocket, server, token = setup()
    local packet = pocket:seal({ seq = 1, op = "extract", hash = "test:steel", count = 3 }, "request", 10)
    expect(Serialise.serialise(packet):find(token, 1, true)):eq(nil)
    expect(packet.data:find("test:steel", 1, true)):eq(nil)
    expect(packet.token):eq(nil)
    local request = assert(server:open(packet, "request", 12))
    expect(request.hash):eq("test:steel")
    expect(request.count):eq(3)
    local reply = server:seal({ seq = request.seq, ok = true, data = { moved = 3 } }, "response", 12)
    expect(assert(pocket:open(reply, "response", 10)).data.moved):eq(3)
  end)

  it("rejects tampering, wrong keys, reflections and altered routing before decoding", function()
    local pocket, server = setup()
    local decoded = 0
    stub(textutils, "unserialize", function(value) decoded = decoded + 1; return Serialise.deserialise(value) end)
    local packet = pocket:seal({ seq = 1, op = "hello" }, "request", 10)
    expect(server:open(packet, "request", 13)):eq(nil)
    expect(server:open(packet, "response", 12)):eq(nil)
    expect(Crypto.create(("wrong"):rep(8), 10):open(packet, "request", 12)):eq(nil)
    packet.to = 11
    expect(server:open(packet, "request", 12)):eq(nil)
    packet.to = 10
    local original = packet.data
    packet.data = string.char((original:byte(1) + 1) % 256) .. original:sub(2)
    expect(server:open(packet, "request", 12)):eq(nil)
    packet.data = original
    packet.nonce = ("\0"):rep(12)
    expect(server:open(packet, "request", 12)):eq(nil)
    expect(decoded):eq(0)
  end)

  it("derives different nonces for different messages even when sequence numbers repeat", function()
    local pocket, server = setup()
    local first = pocket:seal({ seq = 1, op = "extract", count = 3 }, "request", 10)
    local second = pocket:seal({ seq = 1, op = "extract", count = 4 }, "request", 10)
    expect(first.nonce == second.nonce):eq(false)
    expect(assert(server:open(first, "request", 12)).count):eq(3)
    expect(assert(server:open(second, "request", 12)).count):eq(4)
  end)

  it("bounds packets and refuses plaintext instead of downgrading", function()
    local pocket, server = setup()
    local ok = pcall(function() pocket:seal({ data = ("x"):rep(65536) }, "request", 10) end)
    expect(ok):eq(false)
    expect(server:open({ op = "hello", token = ("secret-key-"):rep(4) }, "request", 12)):eq(nil)
    expect(server:open({ from = 12, to = 10, data = ("x"):rep(65537), nonce = ("\0"):rep(12),
      tag = ("\0"):rep(32) }, "request", 12)):eq(nil)
  end)
end)
