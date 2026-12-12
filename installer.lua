local files = {
  "artist/core/context.lua",
  "artist/core/items.lua",
  "artist/gui/core.lua",
  "artist/gui/cloud_view.lua",
  "artist/gui/craft_queue.lua",
  "artist/gui/extra.lua",
  "artist/gui/interface.lua",
  "artist/gui/interface/pickup_chest.lua",
  "artist/gui/interface/turtle.lua",
  "artist/gui/item_list.lua",
  "artist/gui/stock_list.lua",
  "artist/gui/storage_info.lua",
  "artist/init.lua",
  "artist/items/annotate.lua",
  "artist/items/annotations.lua",
  "artist/items/auto_stock.lua",
  "artist/items/cache.lua",
  "artist/items/cloud.lua",
  "artist/items/remote.lua",
  "artist/remote/crypto.lua",
  "artist/items/dropoff.lua",
  "artist/items/output.lua",
  "artist/items/furnaces.lua",
  "artist/items/inventories.lua",
  "artist/items/smelting.lua",
  "artist/items/display.lua",
  "artist/items/crafting.lua",
  "artist/items/trashcan.lua",
  "artist/lib/class.lua",
  "artist/lib/concurrent.lua",
  "artist/lib/config.lua",
  "artist/lib/log.lua",
  "artist/lib/mediator.lua",
  "artist/lib/serialise.lua",
  "artist/lib/tbl.lua",
  "artist/lib/turtle.lua",
  "artist/lib/widget.lua",
  "launch.lua",
  "metis/input/keybinding.lua",
  "metis/string/fuzzy.lua",
}
local tasks = {}
for i, path in ipairs(files) do
  tasks[i] = function()
    local req, err = http.get("https://raw.githubusercontent.com/alibuyuktatli/artist/HEAD/src/" .. path)
    if not req then error("Failed to download " .. path .. ": " .. err, 0) end

    local file = fs.open(".artist.d/src/" .. path, "w")
    file.write(req.readAll())
    file.close()

    req.close()
  end
end

local nextTask = 1
local workers = {}
for i = 1, math.min(4, #tasks) do
  workers[i] = function()
    while nextTask <= #tasks do
      local task = tasks[nextTask]
      nextTask = nextTask + 1
      task()
    end
  end
end

parallel.waitForAll(table.unpack(workers))

io.open("artist.lua", "w"):write('shell.run(".artist.d/src/launch.lua")'):close()

print("Artist successfully installed! Run /artist.lua to start.")
