local concurrent = require "artist.lib.concurrent"
local log = require "artist.lib.log".get_logger(...)
local schema = require "artist.lib.config".schema

local function chest_config(path, value)
  if type(value) ~= "table" then return false, path .. ": expected table" end
  for chest, items in pairs(value) do
    if type(chest) ~= "string" or chest == "" or type(items) ~= "table" then
      return false, path .. ": expected a mapping of chest names to item amounts"
    end
    for hash, count in pairs(items) do
      if type(hash) ~= "string" or hash == "" or type(count) ~= "number"
        or count < 0 or count == math.huge or count ~= math.floor(count) then
        return false, path .. ": item amounts must be non-negative integers"
      end
    end
  end
  return true
end

return function(context)
  local items = context:require("artist.core.items")
  local inventories = context:require("artist.items.inventories")
  local config = context.config
    :group("output", "Keep configured amounts of items in output inventories.")
    :define("chests", "A mapping of peripheral names to item hashes and desired amounts.", {}, chest_config)
    :define("delay", "The time between output checks.", 5, schema.positive)
    :get()

  for chest in pairs(config.chests) do inventories:add_ignored_name(chest) end

  context:spawn(function()
    while true do
      for chest, wanted in pairs(config.chests) do
        local ok, contents = pcall(peripheral.call, chest, "list")
        if not ok or type(contents) ~= "table" then
          log("Cannot read output inventory %s: %s", chest, tostring(contents))
        else
          local totals, slots = {}, {}
          for slot, item in pairs(contents) do
            local hash = items.hash_item(item)
            totals[hash] = (totals[hash] or 0) + item.count
            slots[#slots + 1] = { slot = slot, item = item, hash = hash }
          end
          table.sort(slots, function(a, b) return a.slot < b.slot end)

          for _, entry in ipairs(slots) do
            local excess = totals[entry.hash] - (wanted[entry.hash] or 0)
            if excess > 0 then
              local count = math.min(excess, entry.item.count)
              local resolve, await = concurrent.create_future()
              items:insert(chest, entry.slot, count, resolve)
              local inserted = await()
              totals[entry.hash] = totals[entry.hash] - inserted
              if inserted < count then log("Could not return all %s from %s to storage", entry.hash, chest) end
            end
          end

          for hash, count in pairs(wanted) do
            local deficit = count - (totals[hash] or 0)
            if deficit > 0 then
              local resolve, await = concurrent.create_future()
              items:extract(chest, hash, deficit, nil, resolve)
              if await() < deficit then log("Could not fill %s in %s to its target", hash, chest) end
            end
          end
        end
      end
      sleep(config.delay)
    end
  end)
end
