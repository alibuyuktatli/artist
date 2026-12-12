local serialise = require "artist.lib.serialise".serialise
local band, bxor, bnot, rshift, rrotate = bit32.band, bit32.bxor, bit32.bnot, bit32.rshift, bit32.rrotate
local modulus = 4294967296
local limit = 65536

local function word(value, little)
  local bytes = {}
  for i = 1, 4 do
    bytes[little and i or 5 - i] = value % 256
    value = math.floor(value / 256)
  end
  return string.char(table.unpack(bytes))
end

local function read_word(value, offset, little)
  local a, b, c, d = value:byte(offset, offset + 3)
  if little then a, b, c, d = d, c, b, a end
  return ((a * 256 + b) * 256 + c) * 256 + d
end

local constants = {
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}

local function sha256(data)
  local length = #data
  data = data .. "\128" .. ("\0"):rep((55 - length) % 64)
    .. word(math.floor(length / 536870912)) .. word(length * 8 % modulus)
  local hash = { 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19 }
  for offset = 1, #data, 64 do
    local w = {}
    for i = 1, 16 do w[i] = read_word(data, offset + (i - 1) * 4) end
    for i = 17, 64 do
      local x, y = w[i - 15], w[i - 2]
      w[i] = (w[i - 16] + bxor(rrotate(x, 7), rrotate(x, 18), rshift(x, 3))
        + w[i - 7] + bxor(rrotate(y, 17), rrotate(y, 19), rshift(y, 10))) % modulus
    end
    local a, b, c, d, e, f, g, h = table.unpack(hash)
    for i = 1, 64 do
      local t1 = (h + bxor(rrotate(e, 6), rrotate(e, 11), rrotate(e, 25))
        + bxor(band(e, f), band(bnot(e), g)) + constants[i] + w[i]) % modulus
      local t2 = (bxor(rrotate(a, 2), rrotate(a, 13), rrotate(a, 22))
        + bxor(band(a, b), band(a, c), band(b, c))) % modulus
      a, b, c, d, e, f, g, h = (t1 + t2) % modulus, a, b, c, (d + t1) % modulus, e, f, g
    end
    local values = { a, b, c, d, e, f, g, h }
    for i = 1, 8 do hash[i] = (hash[i] + values[i]) % modulus end
  end
  for i = 1, 8 do hash[i] = word(hash[i]) end
  return table.concat(hash)
end

local function hmac(key, data)
  if #key > 64 then key = sha256(key) end
  key = key .. ("\0"):rep(64 - #key)
  local inner, outer = {}, {}
  for i = 1, 64 do
    inner[i], outer[i] = string.char(bxor(key:byte(i), 0x36)), string.char(bxor(key:byte(i), 0x5c))
  end
  return sha256(table.concat(outer) .. sha256(table.concat(inner) .. data))
end

local function chacha20(data, key, nonce)
  assert(#key == 32 and #nonce == 12, "Invalid ChaCha20 key or nonce")
  local state = { 0x61707865, 0x3320646e, 0x79622d32, 0x6b206574 }
  for i = 1, 8 do state[i + 4] = read_word(key, (i - 1) * 4 + 1, true) end
  state[13] = 1
  for i = 1, 3 do state[i + 13] = read_word(nonce, (i - 1) * 4 + 1, true) end
  local result = {}
  for offset = 1, #data, 64 do
    local x = { table.unpack(state) }
    local function quarter(a, b, c, d)
      x[a] = (x[a] + x[b]) % modulus; x[d] = rrotate(bxor(x[d], x[a]), 16)
      x[c] = (x[c] + x[d]) % modulus; x[b] = rrotate(bxor(x[b], x[c]), 20)
      x[a] = (x[a] + x[b]) % modulus; x[d] = rrotate(bxor(x[d], x[a]), 24)
      x[c] = (x[c] + x[d]) % modulus; x[b] = rrotate(bxor(x[b], x[c]), 25)
    end
    for _ = 1, 10 do
      quarter(1, 5, 9, 13); quarter(2, 6, 10, 14); quarter(3, 7, 11, 15); quarter(4, 8, 12, 16)
      quarter(1, 6, 11, 16); quarter(2, 7, 12, 13); quarter(3, 8, 9, 14); quarter(4, 5, 10, 15)
    end
    for i = 1, 16 do x[i] = word((x[i] + state[i]) % modulus, true) end
    local stream, block = table.concat(x), {}
    for i = 1, math.min(64, #data - offset + 1) do
      block[i] = string.char(bxor(data:byte(offset + i - 1), stream:byte(i)))
    end
    result[#result + 1] = table.concat(block)
    state[13] = state[13] + 1
  end
  return table.concat(result)
end

local function equal(a, b)
  if #a ~= #b then return false end
  local difference = 0
  for i = 1, #a do difference = bit32.bor(difference, bxor(a:byte(i), b:byte(i))) end
  return difference == 0
end

local function computer_id(value)
  return type(value) == "number" and value == math.floor(value) and value >= 0 and value <= 65535
end

local function create(token, id)
  assert(type(token) == "string" and #token >= 32 and computer_id(id), "Invalid remote encryption settings")
  local keys = {}
  for _, direction in ipairs({ "request", "response" }) do
    keys[direction] = {}
    for _, purpose in ipairs({ "encrypt", "authenticate", "nonce" }) do
      keys[direction][purpose] = hmac(token, "artist.remote.v2/" .. direction .. "/" .. purpose)
    end
  end
  local function header(direction, from, to)
    return "artist.remote.v2/" .. direction .. "/" .. from .. "/" .. to .. "/"
  end
  local codec = {}
  function codec:seal(message, direction, to)
    assert(keys[direction] and computer_id(to), "Invalid encrypted packet destination")
    local plaintext = serialise(message)
    if #plaintext > limit then error("Remote packet exceeds 64 KiB", 0) end
    local key, aad = keys[direction], header(direction, id, to)
    -- A keyed synthetic nonce avoids relying on ComputerCraft's non-cryptographic random generator.
    local nonce = hmac(key.nonce, aad .. plaintext):sub(1, 12)
    local data = chacha20(plaintext, key.encrypt, nonce)
    return { from = id, to = to, nonce = nonce, data = data,
      tag = hmac(key.authenticate, aad .. nonce .. data) }
  end
  function codec:open(packet, direction, from)
    if not keys[direction] or not computer_id(from) or type(packet) ~= "table"
      or packet.from ~= from or packet.to ~= id
      or type(packet.nonce) ~= "string" or #packet.nonce ~= 12
      or type(packet.tag) ~= "string" or #packet.tag ~= 32
      or type(packet.data) ~= "string" or #packet.data > limit then
      return nil, "Invalid encrypted packet"
    end
    local key, aad = keys[direction], header(direction, from, id)
    if not equal(packet.tag, hmac(key.authenticate, aad .. packet.nonce .. packet.data)) then
      return nil, "Unauthenticated encrypted packet"
    end
    local plaintext = chacha20(packet.data, key.encrypt, packet.nonce)
    if not equal(packet.nonce, hmac(key.nonce, aad .. plaintext):sub(1, 12)) then
      return nil, "Invalid encrypted nonce"
    end
    local message = textutils.unserialize(plaintext)
    if type(message) ~= "table" then return nil, "Invalid encrypted payload" end
    return message
  end
  return codec
end

return { create = create, sha256 = sha256, hmac = hmac, chacha20 = chacha20 }
