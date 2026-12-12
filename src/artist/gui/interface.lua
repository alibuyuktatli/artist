local gui = require "artist.gui.core"
local extra = require "artist.gui.extra"
local ItemList = require "artist.gui.item_list"
local CraftQueue = require "artist.gui.craft_queue"
local StorageInfo = require "artist.gui.storage_info"
local StockList = require "artist.gui.stock_list"
local CloudView = require "artist.gui.cloud_view"
local AutoStock = require "artist.items.auto_stock"
local keybinding = require "metis.input.keybinding"
local crafting = require "artist.items.crafting"

return function(context, extract_items)
  local width, height = term.getSize()

  local ui = gui.UI(term.current())
  local function pop_frame() ui:pop() end
  local queue = crafting.init(context)
  local queue_view = CraftQueue(context, queue)
  local info_view = StorageInfo(context)
  local stock = AutoStock(context, queue)
  local cloud_view = CloudView(context, context:require "artist.items.cloud")

  local function open_stock(item)
    local rule = stock:get(item.hash)
    local dwidth, dheight = math.min(width - 2, 30), 10
    local x, y = math.floor((width - dwidth) / 2) + 1, math.floor((height - dheight) / 2) + 1
    local name = item.displayName or item.display_name or item.hash
    local input = extra.NumberInput {
      x = x, y = y + 2, width = dwidth,
      placeholder = tostring(rule and rule.target or 64), default = rule and rule.target or 64,
    }
    local feedback = gui.Text { x = x + 1, y = y + 6, width = dwidth - 2, text = "", fg = "red" }
    local function save()
      local ok, err = stock:set(item.hash, name, input.value, true)
      if not ok then feedback:set_text(err) return end
      ui:pop()
    end
    local function disable()
      local existing = stock:get(item.hash)
      if not existing then feedback:set_text("No stock rule") return end
      local ok, err = stock:set(item.hash, existing.display_name, existing.target, false)
      if not ok then feedback:set_text(err) return end
      ui:pop()
    end
    ui:push(gui.Frame {
      x = x, y = y, width = dwidth, height = dheight,
      keymap = keybinding.create_keymap { ["enter"] = save, ["C-d"] = pop_frame },
      children = {
        gui.Text { x = x + 1, y = y + 1, width = dwidth - 2, text = "Stock: " .. name },
        input, feedback,
        gui.Button { x = x + 1, y = y + 7, text = "Save", bg = "green", run = save },
        gui.Button { x = x + 8, y = y + 7, text = "Disable", bg = "cyan", run = disable },
        gui.Button { x = x + dwidth - 8, y = y + 7, text = "Cancel", bg = "red", run = pop_frame },
      },
    })
  end
  local stock_view = StockList(context, stock, open_stock)

  local function item_actions(item)
    local machines = context:require "artist.items.smelting"
    local targets = { { label = "Furnaces" } }
    for _, name in ipairs(machines.names) do
      targets[#targets + 1] = { label = name, name = name }
    end
    local target = 1
    local dwidth, dheight = math.min(width - 2, 28), 11
    local x, y = math.floor((width - dwidth) / 2) + 1, math.floor((height - dheight) / 2) + 1
    local input = extra.NumberInput { x = x, y = y + 1, width = dwidth - 10, placeholder = "64", default = 64 }
    local target_label = gui.Text { x = x + 1, y = y + 5, width = dwidth - 12, text = "To: Furnaces" }
    local feedback = gui.Text { x = x + 1, y = y + 7, width = dwidth - 2, text = "", fg = "red" }

    local function valid_count()
      local count = input.value
      if type(count) ~= "number" or count ~= count or count == math.huge or count <= 0 or count ~= math.floor(count) then
        feedback:set_text("Enter a positive whole number")
        return nil
      end
      return count
    end
    local function extract()
      local count = valid_count()
      if not count then return end
      extract_items(item.hash, count)
      ui:pop()
    end
    local function smelt()
      local count = valid_count()
      if not count then return end
      local selected = targets[target]
      if selected.name then
        machines:send(selected.name, item.hash, count)
      else
        context:require("artist.items.furnaces"):smelt(item.hash, count, nil, function(sent)
          if sent < count then
            context.mediator:publish("smelt.error", { error = ("Sent %d/%d; check furnaces and stock"):format(sent, count) })
          end
        end)
      end
      ui:pop()
    end
    local function next_target()
      target = target % #targets + 1
      target_label:set_text("To: " .. targets[target].label)
    end
    ui:push(gui.Frame {
      x = x, y = y, width = dwidth, height = dheight,
      keymap = keybinding.create_keymap { ["enter"] = extract, ["C-d"] = pop_frame },
      children = {
        gui.Text { x = x + 1, y = y, width = dwidth - 2, text = item.displayName or item.hash },
        input, target_label, feedback,
        gui.Button { x = x + dwidth - 9, y = y + 4, text = "Change", run = next_target },
        gui.Button { x = x + 1, y = y + 8, text = "Extract", bg = "green", run = extract },
        gui.Button { x = x + 10, y = y + 8, text = "Send", bg = "cyan", run = smelt },
        gui.Button { x = x + dwidth - 8, y = y + 8, text = "Cancel", bg = "red", run = pop_frame },
        gui.Button { x = x + dwidth - 8, y = y + 1, text = "Stock", bg = "cyan", run = function() open_stock(item) end },
      },
    })
  end

  local item_list = ItemList {
    y = 3, height = height - 2,
    actions = item_actions,
    selected = function(item)
      -- If the item is craftable and not present in system, open craft UI
      if item.craft and (not item.count or item.count == 0) then
        crafting.open_dialog(context, ui, width, height, item)
        return
      end
      local dwidth, dheight = math.min(width - 2, 30), 10
      local x, y = math.floor((width - dwidth) / 2) + 1, math.floor((height - dheight) / 2) + 1

      local input = extra.NumberInput {
        x = x, y = y + 2, width = dwidth, placeholder = "64", default = 64,
      }

      local function extract()
        if input.value then extract_items(item.hash, input.value) end
        ui:pop()
      end

      ui:push(gui.Frame {
        x = x, y = y, width = dwidth, height = dheight,
        keymap = keybinding.create_keymap { ["enter"] = extract, ["C-d"] = pop_frame },
        children = {
          gui.Text { x = x + 1, y = y + 1, width = dwidth - 2, text = "Extract: " .. item.displayName },
          input,
          gui.Button { x = x + 1, y = y + 6, text = "Extract", bg = "green", run = extract },
          gui.Button { x = x + dwidth - 9, y = y + 6, text = "Cancel", bg = "red", run = pop_frame },
        },
      })
    end,
  }

  local function push_furnace()
    local item = item_list:get_selected()
    if not item then return end

    local dwidth, dheight = math.min(width - 2, 30), 10
    local x, y = math.floor((width - dwidth) / 2) + 1, math.floor((height - dheight) / 2) + 1

    local count_input = extra.NumberInput {
      x = x, y = y + 2, width = dwidth - 14, placeholder = "Count", default = 64,
    }

    local furnace_input = extra.NumberInput {
      x = x + dwidth - 14, y = y + 2, width = 14, placeholder = "Furnaces", default = false,
    }

    local function smelt()
      if count_input.value and furnace_input.value ~= nil then
        context:require("artist.items.furnaces"):smelt(item.hash, count_input.value, furnace_input.value or nil)
      end
      ui:pop()
    end

    ui:push(gui.Frame {
      x = x, y = y, width = dwidth, height = dheight,
      keymap = keybinding.create_keymap { ["enter"] = smelt, ["C-d"] = pop_frame },
      children = {
        gui.Text { x = x + 1, y = y + 1, width = dwidth - 2, text = "Smelt: " .. item.displayName },
        count_input,
        furnace_input,
        gui.Button { x = x + 1, y = y + 6, text = "Smelt", bg = "green", run = smelt },
        gui.Button { x = x + dwidth - 9, y = y + 6, text = "Cancel", bg = "red", run = pop_frame },
      },
    })
  end

  local function push_teach()
    crafting.show(context, ui, width, height)
  end

  local function push_delete_recipe()
    local item = item_list:get_selected()
    if not item or not item.craft then return end

    local dwidth, dheight = math.min(width - 2, 50), 8
    local x, y = math.floor((width - dwidth) / 2) + 1, math.floor((height - dheight) / 2) + 1

    local function remove_recipe()
      local ok = crafting.delete_recipe(item.hash)
      if ok then
        context.mediator:publish("item_list.update", { [item.hash] = item.count or 0 })
      end
      ui:pop()
    end

    ui:push(gui.Frame {
      x = x, y = y, width = dwidth, height = dheight,
      keymap = keybinding.create_keymap { ["enter"] = remove_recipe, ["C-d"] = pop_frame },
      children = {
        gui.Text { x = x + 1, y = y + 1, width = dwidth - 2, text = "Delete recipe?" },
        gui.Text { x = x + 1, y = y + 2, width = dwidth - 2, text = (item.displayName or item.hash) },
        gui.Button { x = x + 1, y = y + dheight - 2, text = "OK", bg = "green", run = remove_recipe },
        gui.Button { x = x + dwidth - 9, y = y + dheight - 2, text = "Cancel", bg = "red", run = pop_frame },
      },
    })
  end

  -- When we receive an item difference we update the item list. This schedules
  -- a redraw if required.
  context.mediator:subscribe("item_list.update", function(items) item_list:update_items(items) end)

  -- Notification manager: listens for craft errors and displays transient messages
  local notifier = {
    _notes = {},
  }

  notifier.attach, notifier.detach = gui.basic_attach, gui.basic_detach
  context.mediator:subscribe("craft.error", function(info)
    local text = "Craft error"
    if info and info.error then text = text .. ": " .. tostring(info.error) end
    table.insert(notifier._notes, { text = text, ts = os.clock() })
    if notifier.mark_dirty then notifier:mark_dirty() end
  end)
  context.mediator:subscribe("smelt.error", function(info)
    local text = "Smelt error"
    if info and info.error then text = text .. ": " .. tostring(info.error) end
    table.insert(notifier._notes, { text = text, ts = os.clock() })
    if notifier.mark_dirty then notifier:mark_dirty() end
  end)
  context.mediator:subscribe("stock.error", function(info)
    local text = "Stock error"
    if info and info.error then text = text .. ": " .. tostring(info.error) end
    table.insert(notifier._notes, { text = text, ts = os.clock() })
    if notifier.mark_dirty then notifier:mark_dirty() end
  end)
  context.mediator:subscribe("remote.error", function(info)
    local text = "Remote error"
    if info and info.error then text = text .. ": " .. tostring(info.error) end
    table.insert(notifier._notes, { text = text, ts = os.clock() })
    if notifier.mark_dirty then notifier:mark_dirty() end
  end)

  context:spawn(function()
    while true do
      local now = os.clock()
      local changed = false
      for i = #notifier._notes, 1, -1 do
        if now - notifier._notes[i].ts > 5 then table.remove(notifier._notes, i); changed = true end
      end
      if changed then
        if item_list.mark_dirty then item_list:mark_dirty() end
        if queue_view.mark_dirty then queue_view:mark_dirty() end
        if info_view.mark_dirty then info_view:mark_dirty() end
        if stock_view.mark_dirty then stock_view:mark_dirty() end
        if cloud_view.mark_dirty then cloud_view:mark_dirty() end
        if notifier.mark_dirty then notifier:mark_dirty() end
      end
      sleep(0.5)
    end
  end)

  function notifier:draw(term, palette, masked)
    if #self._notes == 0 then return end
    local width, height = term.getSize()
    local y = height
    for i = #self._notes, 1, -1 do
      local note = self._notes[i]
      local msg = note.text
      term.setBackgroundColour(palette.red)
      term.setTextColour(palette.white)
      term.setCursorPos(1, y)
      local txt = (" " .. msg .. " ")
      if #txt > width then txt = txt:sub(1, width) end
      term.write(txt .. (" "):rep(math.max(0, width - #txt)))
      y = y - 1
      if y <= 2 then break end
    end
  end

  function notifier:handle_event()
    if #self._notes > 0 then self.__dirty = true end
  end

  -- Show detailed missing-material dialog when a craft error reports missing items
  context.mediator:subscribe("craft.error", function(info)
    if not info or not info.missing then return end
    context:spawn(function()
      local missing = info.missing
      local lines = {}
      for name, cnt in pairs(missing) do
        table.insert(lines, ("%d x %s"):format(cnt, name))
      end

      local dwidth = math.min(width - 4, 50)
      local dheight = math.min(#lines + 4, height - 4)
      local x = math.floor((width - dwidth) / 2) + 1
      local y = math.floor((height - dheight) / 2) + 1

      local children = {
        gui.Text { x = x + 1, y = y + 1, width = dwidth - 2, text = "Missing materials for crafting:" },
      }
      for i = 1, #lines do
        children[#children + 1] = gui.Text { x = x + 1, y = y + 1 + i, width = dwidth - 2, text = lines[i] }
      end

      children[#children + 1] = gui.Button { x = x + 1, y = y + dheight - 2, text = "OK", bg = "green", run = function() ui:pop() end }

      ui:push(gui.Frame { x = x, y = y, width = dwidth, height = dheight, children = children })
    end)
  end)

  context:spawn(function()
    local storage_layer, craft_layer, info_layer, stock_layer, cloud_layer
    local current = "storage"
    local storage_label, craft_label, info_label, stock_label, cloud_label
    if width < 36 then
      storage_label, craft_label, info_label, stock_label, cloud_label = "Sto ", "Craft ", "Info ", "Stock ", "Cloud"
    else
      storage_label, craft_label, info_label, stock_label, cloud_label = " Storage ", " Craft ", " Info ", " Stock ", " Cloud "
    end
    local function switch_tab(tab)
      if current == tab then return end
      current = tab
      ui:pop()
      ui:push(tab == "storage" and storage_layer or tab == "craft" and craft_layer
        or tab == "info" and info_layer or tab == "stock" and stock_layer or cloud_layer)
    end
    local function tabs()
      return {
        attach = gui.basic_attach, detach = gui.basic_detach,
        draw = function(_, target, palette)
          target.setCursorPos(1, 1)
          target.setBackgroundColour(palette.grey)
          target.setTextColour(palette.white)
          target.write((" "):rep(width))
          target.setCursorPos(1, 1)
          target.setBackgroundColour(current == "storage" and palette.cyan or palette.grey)
          target.write(storage_label)
          target.setBackgroundColour(current == "craft" and palette.cyan or palette.grey)
          target.write(craft_label)
          target.setBackgroundColour(current == "info" and palette.cyan or palette.grey)
          target.write(info_label)
          target.setBackgroundColour(current == "stock" and palette.cyan or palette.grey)
          target.write(stock_label)
          target.setBackgroundColour(current == "cloud" and palette.cyan or palette.grey)
          target.write(cloud_label)
        end,
        handle_event = function(_, event)
          if event[1] == "mouse_click" and event[2] == 1 and event[4] == 1 then
            if event[3] <= #storage_label then switch_tab("storage")
            elseif event[3] <= #storage_label + #craft_label then switch_tab("craft")
            elseif event[3] <= #storage_label + #craft_label + #info_label then switch_tab("info")
            elseif event[3] <= #storage_label + #craft_label + #info_label + #stock_label then switch_tab("stock")
            elseif event[3] <= #storage_label + #craft_label + #info_label + #stock_label + #cloud_label then switch_tab("cloud") end
          end
        end,
      }
    end
    storage_layer = {
      keymap = keybinding.create_keymap {
        ["C-d"] = function() ui:pop() end,
        ["C-one"] = function() switch_tab("storage") end,
        ["C-two"] = function() switch_tab("craft") end,
        ["C-three"] = function() switch_tab("info") end,
        ["C-four"] = function() switch_tab("stock") end,
        ["C-five"] = function() switch_tab("cloud") end,
        ["C-S-f"] = push_furnace,
        ["C-n"] = push_delete_recipe,
        ["C-x"] = push_teach,
        ["C-z"] = function()
          local sel = item_list:get_selected()
          if sel then crafting.open_dialog(context, ui, width, height, sel) end
        end,
      },
      children = {
        tabs(),
        gui.Input {
          x = 1, y = 2, width = width, fg = "black", bg = "white", placeholder = "Search...",
          changed = function(value) item_list:set_filter(value) end,
        },
        item_list,
        notifier,
      },
    }
    craft_layer = {
      keymap = keybinding.create_keymap {
        ["C-d"] = function() ui:pop() end,
        ["C-one"] = function() switch_tab("storage") end,
        ["C-two"] = function() switch_tab("craft") end,
        ["C-three"] = function() switch_tab("info") end,
        ["C-four"] = function() switch_tab("stock") end,
        ["C-five"] = function() switch_tab("cloud") end,
        ["up"] = function() queue_view:select(-1) end,
        ["down"] = function() queue_view:select(1) end,
        ["C-p"] = function() queue_view:toggle_pause() end,
        ["C-o"] = function() queue_view:toggle_selected_pause() end,
        ["C-k"] = function() queue_view:cancel() end,
        ["C-up"] = function() queue_view:move(-1) end,
        ["C-down"] = function() queue_view:move(1) end,
      },
      children = { tabs(), queue_view, notifier },
    }
    info_layer = {
      keymap = keybinding.create_keymap {
        ["C-d"] = function() ui:pop() end,
        ["C-one"] = function() switch_tab("storage") end,
        ["C-two"] = function() switch_tab("craft") end,
        ["C-three"] = function() switch_tab("info") end,
        ["C-four"] = function() switch_tab("stock") end,
        ["C-five"] = function() switch_tab("cloud") end,
        ["up"] = function() info_view:move_vertical(-1) end,
        ["down"] = function() info_view:move_vertical(1) end,
        ["pageUp"] = function() info_view:move_vertical(-math.max(1, height - 2)) end,
        ["pageDown"] = function() info_view:move_vertical(math.max(1, height - 2)) end,
        ["left"] = function() info_view:move_horizontal(-1) end,
        ["right"] = function() info_view:move_horizontal(1) end,
      },
      children = { tabs(), info_view, notifier },
    }
    stock_layer = {
      keymap = keybinding.create_keymap {
        ["C-d"] = function() ui:pop() end,
        ["C-one"] = function() switch_tab("storage") end,
        ["C-two"] = function() switch_tab("craft") end,
        ["C-three"] = function() switch_tab("info") end,
        ["C-four"] = function() switch_tab("stock") end,
        ["C-five"] = function() switch_tab("cloud") end,
        ["up"] = function() stock_view:select(-1) end,
        ["down"] = function() stock_view:select(1) end,
        ["enter"] = function() stock_view:edit() end,
      },
      children = { tabs(), stock_view, notifier },
    }
    cloud_layer = {
      keymap = keybinding.create_keymap {
        ["C-d"] = function() ui:pop() end,
        ["C-one"] = function() switch_tab("storage") end,
        ["C-two"] = function() switch_tab("craft") end,
        ["C-three"] = function() switch_tab("info") end,
        ["C-four"] = function() switch_tab("stock") end,
        ["C-five"] = function() switch_tab("cloud") end,
      },
      children = { tabs(), cloud_view, notifier },
    }
    ui:push(storage_layer)

    ui:run()

    -- Terrible hack to stop the event loop without showing a stack trace
    error(setmetatable({}, { __tostring = function() return "Interface exited" end }), 0)
  end)
end
