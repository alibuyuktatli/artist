local schema = require "artist.lib.config".schema
local concurrent = require "artist.lib.concurrent"
local crafting = require "artist.items.crafting"
local Items = require "artist.core.items"
local Crypto = require "artist.remote.crypto"
local log = require("artist.lib.log").get_logger("artist.items.remote")

local protocol = "artist.remote.v2"
local function integer(value, minimum, maximum)
  return type(value) == "number" and value == math.floor(value) and value >= minimum and value <= maximum
end

return function(context)
  local config = context.config
    :group("remote", "Pocket terminal access through an Advanced Peripherals Inventory Manager")
    :define("enabled", "Enable remote inventory access", false, schema.boolean)
    :define("modem", "Wireless modem name or side", "", schema.string)
    :define("manager", "Inventory Manager wired peripheral name", "", schema.string)
    :define("buffer", "Dedicated inventory beside the Inventory Manager", "", schema.string)
    :define("direction", "Buffer direction relative to manager; empty uses wired name on 0.8, up on legacy", "", schema.string)
    :define("token", "Private shared encryption key of at least 32 characters", "", schema.string)
    :get()
  if not config.enabled then return {} end
  if #config.token < 32 or config.manager == "" or config.buffer == "" then
    error("Remote requires a token, manager and dedicated buffer", 0)
  end
  local directions = { up = true, down = true, north = true, south = true, east = true, west = true,
    top = true, bottom = true, left = true, right = true, front = true, back = true }
  if not peripheral.hasType(config.modem, "modem") or not peripheral.call(config.modem, "isWireless") then
    error("Remote requires a wireless modem", 0)
  end
  if not peripheral.hasType(config.manager, "inventory_manager") and not peripheral.hasType(config.manager, "inventoryManager") then
    error("Remote manager must be an Inventory Manager", 0)
  end
  local methods = {}
  for _, method in ipairs(peripheral.getMethods(config.manager) or {}) do methods[method] = true end
  local modern = methods.importItem and methods.exportItem and methods.list
  if not modern and not (methods.addItemToPlayer and methods.removeItemFromPlayer and methods.getItems) then
    error("Unsupported Inventory Manager API: expected importItem/exportItem/list or legacy player methods", 0)
  end
  local direction = config.direction
  if not modern and direction == "" then direction = "up" end
  if direction ~= "" and not directions[direction] then error("Invalid remote buffer direction", 0) end
  -- Directional access uses the combined chest capability, unlike 0.8's named Container wrapper.
  local manager_buffer = modern and (direction ~= "" and "@" .. direction or config.buffer) or direction
  if not peripheral.hasType(config.buffer, "inventory") then error("Remote buffer must be an inventory", 0) end
  if config.buffer == config.manager or peripheral.hasType(config.buffer, "turtle") then
    error("Remote requires a dedicated chest, not a manager or turtle inventory", 0)
  end
  local data = context.config.data or {}
  if (data.pickup or {}).chest == config.buffer or ((data.output or {}).chests or {})[config.buffer] then
    error("Remote buffer must not be a pickup or output inventory", 0)
  end
  for _, chest in pairs((data.dropoff or {}).chests or {}) do
    if chest == config.buffer then error("Remote buffer must not be a dropoff inventory", 0) end
  end
  for _, machine in pairs((data.smelting or {}).machines or {}) do
    if machine.input == config.buffer or machine.output == config.buffer then
      error("Remote buffer must not be a smelting inventory", 0)
    end
  end
  local items = context:require "artist.core.items"
  local inventories = context:require "artist.items.inventories"
  inventories:add_ignored_name(config.buffer)
  inventories:add_ignored_name(config.manager)
  rednet.open(config.modem)
  local crypto = Crypto.create(config.token, os.getComputerID())

  local session = tostring(os.epoch("utc")) .. ":" .. tostring(math.random(1, 2147483647))
  local queue, records = {}, {}
  local service = {}
  local function reply(sender, seq, result)
    local ok, packet = pcall(crypto.seal, crypto, { seq = seq, session = session,
      ok = result.ok, data = result.data, error = result.error }, "response", sender)
    if not ok then
      log("Cannot encode remote response to %d: %s", sender, tostring(packet))
      packet = crypto:seal({ seq = seq, session = session, ok = false,
        error = "Remote response cannot be encoded; check inventory before another transfer." }, "response", sender)
    end
    rednet.send(sender, packet, protocol)
  end
  local function contents()
    local result = peripheral.call(config.buffer, "list")
    if type(result) ~= "table" then error("Cannot read remote buffer", 0) end
    return result
  end
  local function drain()
    for slot, item in pairs(contents()) do
      local resolve, await = concurrent.create_future()
      items:insert(config.buffer, slot, item, resolve)
      if await() < item.count then error("Remote buffer cannot return all items to storage", 0) end
    end
  end
  local function storage_list(request)
    if not inventories.initial_discovery then
      for _, inventory in pairs(items.inventories) do
        if inventory.initial_scan then error("Storage is still scanning; refresh shortly", 0) end
      end
    else error("Storage is still discovering inventories; refresh shortly", 0) end
    local recipes, hashes, seen = crafting.read_recipes(), {}, {}
    for hash, entry in pairs(items.item_cache) do
      if entry.count > 0 then hashes[#hashes + 1], seen[hash] = hash, true end
    end
    for hash in pairs(recipes) do if not seen[hash] then hashes[#hashes + 1] = hash end end
    table.sort(hashes)
    local matches = {}
    for _, hash in ipairs(hashes) do
      local entry, recipe = items.item_cache[hash], recipes[hash]
      local name = entry and entry.details and entry.details.displayName or recipe and recipe.display_name or hash
      if (hash .. " " .. name):lower():find(request.query:lower(), 1, true) then
        matches[#matches + 1] = { hash = hash, name = name, count = entry and entry.count or 0, craft = recipe ~= nil }
      end
    end
    local page = math.min(request.page, math.max(1, math.ceil(#matches / 40)))
    local result = {}
    for i = (page - 1) * 40 + 1, math.min(page * 40, #matches) do result[#result + 1] = matches[i] end
    return { items = result, total = #matches, page = page, pages = math.max(1, math.ceil(#matches / 40)) }
  end
  local function player_list()
    local result = peripheral.call(config.manager, modern and "list" or "getItems")
    if type(result) ~= "table" then error("Cannot read player inventory", 0) end
    local list = {}
    for key, item in pairs(result) do
      local slot = item.slot
      if modern then slot = type(key) == "number" and key - 1 or nil end
      if integer(slot, 0, 35) and type(item.name) == "string" then
        list[#list + 1] = { slot = slot, name = item.displayName or item.name, id = item.name,
          count = item.count, nbtHash = modern and item.nbt or nil,
          identity = textutils.serializeJSON({ name = item.name, nbt = item.nbt }) }
      end
    end
    table.sort(list, function(a, b) return a.slot < b.slot end)
    return { items = list, total = #list, page = 1, pages = 1 }
  end
  local function execute(request)
    if request.op == "list" then return storage_list(request) end
    if request.op == "player" then return player_list() end
    if request.op == "craft" then
      if not context.craft_turtle then error("Crafting requires a crafting turtle", 0) end
      local recipe = crafting.read_recipes()[request.hash]
      if not recipe then error("No recipe for this item", 0) end
      context.mediator:publish("craft.request", { hash = request.hash, quantity = request.count,
        display_name = recipe.display_name or request.hash })
      return { message = "Craft request added to queue." }
    end
    drain()
    local moved, staged, matched = 0, 0, 0
    if request.op == "extract" then
      local resolve, await = concurrent.create_future()
      items:extract(config.buffer, request.hash, request.count, nil, resolve)
      staged = await()
      for slot, item in pairs(contents()) do
        if Items.hash_item(item) == request.hash and moved < request.count then
          matched = matched + item.count
          local amount, err = peripheral.call(config.manager, modern and "importItem" or "addItemToPlayer",
            manager_buffer, {
              fromSlot = modern and slot or slot - 1, name = item.name,
              count = math.min(item.count, request.count - moved),
            })
          if not integer(amount, 0, request.count - moved) then error("Invalid Inventory Manager transfer result", 0) end
          moved = moved + amount
          if err then error("Inventory Manager: " .. tostring(err), 0) end
        end
      end
    else
      local source
      for _, item in ipairs(player_list().items) do if item.slot == request.slot then source = item end end
      if not source or source.identity ~= request.identity then error("Player slot changed; refresh inventory", 0) end
      local err
      moved, err = peripheral.call(config.manager, modern and "exportItem" or "removeItemFromPlayer",
        manager_buffer, {
          fromSlot = modern and request.slot + 1 or request.slot, name = source.id,
          nbtHash = source.nbtHash, count = math.min(request.count, source.count),
        })
      if not integer(moved, 0, request.count) then error("Invalid Inventory Manager transfer result", 0) end
      if err then error("Inventory Manager: " .. tostring(err), 0) end
    end
    drain()
    log("Remote %s: requested %d, staged %d, moved %d", request.op, request.count, staged, moved)
    if moved == 0 then
      if request.op == "extract" then
        if staged == 0 then
          error("Storage sent 0 items to the buffer. Check stock, wired connection and buffer space.", 0)
        elseif matched == 0 then
          error("Requested items disappeared from the buffer. Remove external automation.", 0)
        end
        error(("Inventory Manager moved 0/%d items after storage sent %d to the buffer. "
          .. "Check player inventory space, Memory Card binding and buffer access. Leftovers returned to storage.")
          :format(request.count, staged), 0)
      end
      error("Inventory Manager removed 0 items. Check the player slot and buffer space.", 0)
    end
    return { moved = moved, requested = request.count,
      message = ("%s %d/%d items."):format(request.op == "extract" and "Received" or "Stored", moved, request.count) }
  end
  local function valid(request)
    if request.op == "list" then
      return type(request.query) == "string" and #request.query <= 128 and integer(request.page, 1, 1000000)
    elseif request.op == "player" then return true
    elseif request.op == "extract" or request.op == "craft" then
      return type(request.hash) == "string" and #request.hash > 0 and #request.hash <= 512
        and integer(request.count, 1, 4096)
    elseif request.op == "deposit" then
      return integer(request.slot, 0, 35) and integer(request.count, 1, 4096)
        and type(request.identity) == "string" and #request.identity <= 16384
    end
    return false
  end
  function service:receive(sender, request, received_protocol)
    if received_protocol ~= protocol or not integer(sender, 0, 65535) then return end
    request = crypto:open(request, "request", sender)
    if not request then return end
    if not integer(request.seq, 1, 9007199254740991) then return end
    if request.op == "hello" then
      reply(sender, request.seq, { ok = true, data = { message = "Connected to storage." } })
      return
    end
    if request.session ~= session then
      reply(sender, request.seq, { ok = false, error = "Server restarted; reconnect before another request." })
      return
    end
    local record = records[sender]
    if not record then record = { high = 0, results = {}, order = {} }; records[sender] = record end
    if record.results[request.seq] then reply(sender, request.seq, record.results[request.seq]); return end
    if request.seq <= record.high then
      if record.pending == request.seq then return end
      reply(sender, request.seq, { ok = false, error = "Request expired; refresh before another request." })
      return
    end
    if record.pending then
      reply(sender, request.seq, { ok = false, error = "Previous request is still running." })
      return
    end
    if #queue >= 64 then reply(sender, request.seq, { ok = false, error = "Remote queue is full; try again." }); return end
    record.high, record.pending = request.seq, request.seq
    queue[#queue + 1] = { sender = sender, request = {
      seq = request.seq, op = request.op, query = request.query, page = request.page, hash = request.hash,
      count = request.count, slot = request.slot, identity = request.identity,
    } }
    os.queueEvent("artist_remote_work")
  end
  function service:process()
    local job = table.remove(queue, 1)
    if not job then return false end
    local ok, result = pcall(function()
      if not valid(job.request) then error("Invalid remote request", 0) end
      return execute(job.request)
    end)
    local response = ok and { ok = true, data = result } or { ok = false,
      error = "Request failed; check inventory before retrying: " .. tostring(result) }
    if not ok then
      log("Remote request from %d failed: %s", job.sender, tostring(result))
      context.mediator:publish("remote.error", { error = tostring(result) })
    end
    local record = records[job.sender]
    record.pending = nil
    record.results[job.request.seq] = response
    record.order[#record.order + 1] = job.request.seq
    if #record.order > 32 then record.results[table.remove(record.order, 1)] = nil end
    reply(job.sender, job.request.seq, response)
    return true
  end
  context:spawn(function()
    while true do
      local _, sender, request, received_protocol = os.pullEvent("rednet_message")
      service:receive(sender, request, received_protocol)
    end
  end)
  context:spawn(function()
    while true do
      while service:process() do end
      os.pullEvent("artist_remote_work")
    end
  end)
  return service
end
