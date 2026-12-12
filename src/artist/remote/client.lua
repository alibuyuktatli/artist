local Crypto = require "artist.remote.crypto"
local protocol = "artist.remote.v2"

return function(options)
  if type(options.server) ~= "number" or options.server ~= math.floor(options.server)
    or options.server < 0 or options.server > 65535 or type(options.token) ~= "string" or #options.token < 32 then
    error("Configure a server computer ID and a token of at least 32 characters", 0)
  end
  local modem = options.modem
  if not modem or modem == "" then
    for _, name in ipairs(peripheral.getNames()) do
      if peripheral.hasType(name, "modem") and peripheral.call(name, "isWireless") then modem = name; break end
    end
  end
  if not modem or not peripheral.hasType(modem, "modem") or not peripheral.call(modem, "isWireless") then
    error("A wireless modem is required (use a wireless pocket upgrade)", 0)
  end
  rednet.open(modem)
  local crypto = Crypto.create(options.token, os.getComputerID())
  local client = { pending = nil, session = nil }
  local sequence = os.epoch("utc")
  local function exchange(request)
    local packet = crypto:seal(request, "request", options.server)
    for _ = 1, 3 do
      rednet.send(options.server, packet, protocol)
      local timer = os.startTimer(5)
      while true do
        local event, sender, response, received_protocol = os.pullEvent()
        if event == "timer" and sender == timer then break end
        if event == "rednet_message" and sender == options.server and received_protocol == protocol then
          response = crypto:open(response, "response", sender)
        else response = nil end
        if event == "rednet_message" and sender == options.server and received_protocol == protocol
          and type(response) == "table" and response.seq == request.seq
          and type(response.ok) == "boolean" and type(response.session) == "string" then
          os.cancelTimer(timer)
          if response.ok and type(response.data) ~= "table" then
            return nil, "Invalid response; result unknown. Use Retry."
          end
          client.pending = nil
          if request.op == "hello" and response.ok then client.session = response.session end
          if request.op ~= "hello" and response.session ~= request.session then
            client.session = nil
            return nil, "Server restarted. Check inventory, then reconnect."
          end
          if not response.ok then return nil, tostring(response.error or "Remote request failed") end
          return response.data
        end
      end
    end
    return nil, "No response. Result unknown; use Retry, not a new transfer."
  end
  function client:request(op, args)
    if self.pending then return nil, "Previous result unknown; use Retry first." end
    if op ~= "hello" and not self.session then return nil, "Connect to the server first." end
    sequence = math.max(sequence + 1, os.epoch("utc"))
    local request = { seq = sequence, op = op, session = self.session }
    for key, value in pairs(args or {}) do
      if key ~= "seq" and key ~= "op" and key ~= "token" and key ~= "session" then request[key] = value end
    end
    self.pending = request
    return exchange(request)
  end
  function client:retry()
    if not self.pending then return nil, "No pending request." end
    return exchange(self.pending)
  end
  return client
end
