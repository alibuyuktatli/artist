local ui = require "artist.gui.core"

return function(context)
  local items = context:require("artist.core.items")
  local view = { scroll = 0, horizontal = 0, lines = {}, needs_update = true }

  local function invalidate()
    view.needs_update = true
    if view.mark_dirty then view:mark_dirty() end
  end
  context.mediator:subscribe("items.change", invalidate)
  context.mediator:subscribe("items.inventories_change", invalidate)

  function view:attach(mark_dirty)
    ui.basic_attach(self, mark_dirty)
    self.needs_update = true
  end
  view.detach = ui.basic_detach

  local function rebuild()
    local names, types, details = {}, {}, {}
    local total_slots, used_slots, total_items, pending = 0, 0, 0, 0
    for name in pairs(items.inventories) do names[#names + 1] = name end
    table.sort(names)

    for _, name in ipairs(names) do
      local inventory = items.inventories[name]
      if not inventory.slots or inventory.initial_scan then
        pending = pending + 1
        details[#details + 1] = name
        details[#details + 1] = "  Waiting for inventory scan"
      else
        local used, count, contents, hashes, positions = 0, 0, {}, {}, {}
        for index, slot in ipairs(inventory.slots) do
          if slot.count > 0 then
            used = used + 1
            count = count + slot.count
            types[slot.hash] = true
            if not contents[slot.hash] then
              contents[slot.hash] = 0
              positions[slot.hash] = {}
              hashes[#hashes + 1] = slot.hash
            end
            contents[slot.hash] = contents[slot.hash] + slot.count
            local slots = positions[slot.hash]
            slots[#slots + 1] = index .. ":" .. slot.count
          end
        end
        total_slots = total_slots + #inventory.slots
        used_slots = used_slots + used
        total_items = total_items + count
        details[#details + 1] = name
        details[#details + 1] = ("  Slots: %d/%d | Items: %d | Types: %d")
          :format(used, #inventory.slots, count, #hashes)
        table.sort(hashes)
        for _, hash in ipairs(hashes) do
          local entry = items.item_cache[hash]
          local display = entry and entry.details and entry.details.displayName
          local label = display and display ~= hash and (display .. " (" .. hash .. ")") or hash
          details[#details + 1] = ("  %d x %s [slot:count %s]")
            :format(contents[hash], label, table.concat(positions[hash], ", "))
        end
      end
      details[#details + 1] = ""
    end

    local type_count = 0
    for _ in pairs(types) do type_count = type_count + 1 end
    local occupancy = total_slots > 0 and ("%.1f%%"):format(100 * used_slots / total_slots) or "N/A"
    local lines = {
      ("Inventories: %d | Waiting: %d"):format(#names, pending),
      ("Slots used: %d/%d (%s)"):format(used_slots, total_slots, occupancy),
      ("Free slots: %d"):format(total_slots - used_slots),
      ("Items: %d | Types: %d"):format(total_items, type_count),
    }
    if pending > 0 then lines[#lines + 1] = "Totals exclude inventories awaiting scan" end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "Inventory details:"
    if #names == 0 then lines[#lines + 1] = "  No storage inventories" end
    for _, line in ipairs(details) do lines[#lines + 1] = line end
    view.lines, view.needs_update = lines, false
  end

  function view:move_vertical(delta)
    self.scroll = math.max(0, self.scroll + delta)
    if self.mark_dirty then self:mark_dirty() end
  end

  function view:move_horizontal(delta)
    self.horizontal = math.max(0, self.horizontal + delta)
    if self.mark_dirty then self:mark_dirty() end
  end

  function view:draw(term, palette)
    if self.needs_update then rebuild() end
    local width, height = term.getSize()
    local visible = math.max(0, height - 2)
    self.scroll = math.min(self.scroll, math.max(0, #self.lines - visible))
    local longest = 0
    for _, line in ipairs(self.lines) do longest = math.max(longest, #line) end
    self.horizontal = math.min(self.horizontal, math.max(0, longest - width))

    term.setCursorPos(1, 2)
    term.setBackgroundColour(palette.lightGrey)
    term.setTextColour(palette.white)
    local header = "Storage info  Up/Down: scroll  Left/Right: pan"
    term.write(header:sub(1, width) .. (" "):rep(math.max(0, width - #header)))
    term.setBackgroundColour(palette.grey)
    for row = 1, visible do
      local line = (self.lines[self.scroll + row] or ""):sub(self.horizontal + 1, self.horizontal + width)
      term.setCursorPos(1, row + 2)
      term.write(line .. (" "):rep(width - #line))
    end
  end

  function view:handle_event(event)
    if event[1] == "mouse_scroll" then self:move_vertical(event[2]) end
  end

  return view
end
