local ui = require "artist.gui.core"

local function layout(width, height, selected)
  local full = width >= 29
  local buttons = {
    { action = "cancel", text = full and "[ Cancel job ]" or "[ Cancel ]" },
    { action = "pause", text = selected and selected.job.paused
      and (full and "[ Resume job ]" or "[ Resume ]") or (full and "[ Pause job ]" or "[ Pause ]") },
  }
  local x, row = 1, 0
  for _, button in ipairs(buttons) do
    local size = math.min(#button.text, width)
    if x > 1 and x + size - 1 > width then x, row = 1, row + 1 end
    button.x, button.row, button.width = x, row, size
    x = x + size + 1
  end
  local first_button_row = height - row
  for _, button in ipairs(buttons) do button.y = first_button_row + button.row end
  return buttons, first_button_row - 1
end

local function jobs(snapshot)
  local result = {}
  if snapshot.active then result[#result + 1] = { job = snapshot.active, active = true } end
  for _, job in ipairs(snapshot.pending) do
    result[#result + 1] = { job = job }
  end
  return result
end

return function(context, manager)
  local items = context:require("artist.core.items")
  local view = { index = 1, scroll = 0, selected_id = nil }

  local function sync_selection(entries)
    if view.selected_id then
      for i, entry in ipairs(entries) do
        if entry.job.id == view.selected_id then view.index = i return end
      end
    end
    view.index = math.max(1, math.min(view.index, #entries))
    view.selected_id = entries[view.index] and entries[view.index].job.id or nil
  end

  local function refresh()
    sync_selection(jobs(manager:snapshot()))
    if view.mark_dirty then view:mark_dirty() end
  end
  context.mediator:subscribe("craft.queue_changed", refresh)
  context.mediator:subscribe("items.change", function()
    if view.mark_dirty then view:mark_dirty() end
  end)

  function view:attach(mark_dirty)
    ui.basic_attach(self, mark_dirty)
    sync_selection(jobs(manager:snapshot()))
  end
  view.detach = ui.basic_detach

  function view:select(delta)
    local entries = jobs(manager:snapshot())
    sync_selection(entries)
    self.index = math.max(1, math.min(self.index + delta, #entries))
    self.selected_id = entries[self.index] and entries[self.index].job.id or nil
    if self.mark_dirty then self:mark_dirty() end
  end

  function view:cancel()
    if self.selected_id then
      manager:cancel(self.selected_id)
      refresh()
    end
  end

  function view:move(direction)
    local entries = jobs(manager:snapshot())
    sync_selection(entries)
    local selected = entries[self.index]
    if selected and not selected.active and manager:move(selected.job.id, direction) then refresh() end
  end

  function view:toggle_pause()
    manager:set_paused(not manager:snapshot().paused)
  end

  function view:toggle_selected_pause()
    local entries = jobs(manager:snapshot())
    sync_selection(entries)
    local selected = entries[self.index]
    if selected and selected.job.status ~= "cancelling" then
      manager:set_job_paused(selected.job.id, not selected.job.paused)
    end
  end

  local function name(job)
    if type(job.display_name) == "string" and job.display_name ~= "" then return job.display_name end
    local entry = items.item_cache and items.item_cache[job.hash]
    if entry and entry.details and entry.details.displayName then return entry.details.displayName end
    return tostring(job.hash or "?")
  end

  local function enabled(selected)
    return selected and selected.job.status ~= "cancelling"
  end

  function view:draw(term, palette)
    local width, height = term.getSize()
    local snapshot = manager:snapshot()
    local entries = jobs(snapshot)
    sync_selection(entries)
    local selected = entries[self.index]
    local buttons, list_end = layout(width, height, selected)
    local visible = math.max(0, list_end - 3)
    if self.index <= self.scroll then self.scroll = self.index - 1 end
    if visible > 0 and self.index > self.scroll + visible then self.scroll = self.index - visible end
    self.scroll = math.max(0, math.min(self.scroll, math.max(0, #entries - visible)))

    local function line(y, text, bg)
      if y < 2 or y > height then return end
      term.setCursorPos(1, y)
      term.setTextColour(palette.white)
      term.setBackgroundColour(palette[bg])
      term.write(text:sub(1, width) .. (" "):rep(math.max(0, width - #text)))
    end

    local status = snapshot.paused and "PAUSED" or (snapshot.active and (snapshot.active.status or "running"):upper()
      or (#snapshot.pending > 0 and "WAITING" or "READY"))
    line(2, "", "lightGrey")
    term.setCursorPos(1, 2)
    term.setBackgroundColour(palette.cyan)
    local pause_text = snapshot.paused and "[ Resume queue ]" or "[ Pause queue ]"
    term.write(pause_text:sub(1, width))
    if #pause_text + 2 <= width then
      term.setCursorPos(#pause_text + 2, 2)
      term.setBackgroundColour(palette.lightGrey)
      term.write(status:sub(1, width - #pause_text - 1))
    end
    line(3, "Craft jobs: " .. #entries, "lightGrey")
    for row = 1, visible do
      local index = self.scroll + row
      local entry = entries[index]
      local text = ""
      if entry then
        local job = entry.job
        local state = entry.active and (job.status or "running") or (job.paused and "paused" or "waiting")
        local amount = tostring(job.quantity or "?")
        if job.remaining and job.remaining ~= job.quantity then amount = job.remaining .. "/" .. amount end
        text = (index == self.index and "> " or "  ") .. "[" .. state:upper() .. "] "
          .. (job.auto_stock and "[AUTO] " or "")
          .. amount .. " x " .. name(job)
      elseif row == 1 and #entries == 0 then
        text = "  No craft jobs"
      end
      line(row + 3, text, entry and index == self.index and "cyan" or "grey")
    end

    for row = list_end + 1, height do line(row, "", "grey") end
    for _, button in ipairs(buttons) do
      if button.y >= 2 and button.y <= height then
        term.setCursorPos(button.x, button.y)
        term.setBackgroundColour(enabled(selected) and palette.cyan or palette.lightGrey)
        term.setTextColour(palette.white)
        term.write(button.text:sub(1, button.width))
      end
    end
  end

  function view:handle_event(event)
    if event[1] == "mouse_click" and event[2] == 1 then
      local x, y = event[3], event[4]
      local width, height = term.getSize()
      local snapshot = manager:snapshot()
      local entries = jobs(snapshot)
      sync_selection(entries)
      local selected = entries[self.index]
      local buttons, list_end = layout(width, height, selected)
      local pause_width = #(snapshot.paused and "[ Resume queue ]" or "[ Pause queue ]")
      if y == 2 and x >= 1 and x <= math.min(width, pause_width) then
        self:toggle_pause()
      elseif y >= 4 and y <= list_end then
        local index = self.scroll + y - 3
        local entry = entries[index]
        if entry then
          self.index, self.selected_id = index, entry.job.id
          if self.mark_dirty then self:mark_dirty() end
        end
      else
        for _, button in ipairs(buttons) do
          if y == button.y and x >= button.x and x < button.x + button.width
            and enabled(selected) then
            if button.action == "pause" then self:toggle_selected_pause()
            else self:cancel() end
            return
          end
        end
      end
    elseif event[1] == "mouse_scroll" then
      self:select(event[2])
    end
  end

  return view
end
