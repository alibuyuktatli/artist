local gui = require "artist.gui.core"

return function(context, stock, edit)
  local view = { index = 1, scroll = 0, selected_hash = nil }

  local function entries()
    local result = stock:snapshot()
    if view.selected_hash then
      for i, rule in ipairs(result) do
        if rule.hash == view.selected_hash then view.index = i break end
      end
    end
    view.index = math.max(1, math.min(view.index, #result))
    view.selected_hash = result[view.index] and result[view.index].hash or nil
    return result
  end

  local function refresh()
    if view.mark_dirty then view:mark_dirty() end
  end
  context.mediator:subscribe("stock.changed", refresh)
  context.mediator:subscribe("items.change", refresh)
  view.attach, view.detach = gui.basic_attach, gui.basic_detach

  function view:select(delta)
    local rules = entries()
    self.index = math.max(1, math.min(self.index + delta, #rules))
    self.selected_hash = rules[self.index] and rules[self.index].hash or nil
    refresh()
  end

  function view:edit()
    local rule = entries()[self.index]
    if rule then edit(rule) end
  end

  function view:toggle()
    local rule = entries()[self.index]
    if not rule then return end
    local ok, err = stock:set(rule.hash, rule.display_name, rule.target, not rule.enabled)
    if not ok then context.mediator:publish("stock.error", { error = err }) end
  end

  function view:remove()
    local rule = entries()[self.index]
    if not rule then return end
    local ok, err = stock:remove(rule.hash)
    if not ok then context.mediator:publish("stock.error", { error = err }) end
  end

  local buttons = {
    { text = "[ Edit ]", compact = "[Edit]", run = view.edit },
    { text = "[ On/Off ]", compact = "[On/Off]", run = view.toggle },
    { text = "[ Delete ]", compact = "[Del]", run = view.remove },
  }

  function view:draw(term, palette)
    local width, height = term.getSize()
    local rules = entries()
    local visible = math.max(1, height - 4)
    if self.index <= self.scroll then self.scroll = self.index - 1 end
    if self.index > self.scroll + visible then self.scroll = self.index - visible end
    self.scroll = math.max(0, math.min(self.scroll, math.max(0, #rules - visible)))
    local function line(y, text, bg)
      term.setCursorPos(1, y)
      term.setTextColour(palette.white)
      term.setBackgroundColour(palette[bg])
      term.write(text:sub(1, width) .. (" "):rep(math.max(0, width - #text)))
    end
    line(2, "Auto stock: " .. #rules, "lightGrey")
    for row = 1, height - 4 do
      local index = self.scroll + row
      local rule = rules[index]
      local text = ""
      if rule then
        local state = not rule.enabled and "OFF" or rule.error and "ERROR" or "ON"
        text = (index == self.index and "> " or "  ") .. "[" .. state .. "] "
          .. rule.count .. "/" .. rule.target .. " " .. rule.display_name
      elseif row == 1 and #rules == 0 then
        text = "  Right-click an item to add a rule"
      end
      line(row + 2, text, rule and index == self.index and "cyan" or "grey")
    end
    local selected = rules[self.index]
    line(height - 1, selected and selected.error or "", selected and selected.error and "red" or "grey")
    line(height, "", "grey")
    local x = 1
    for _, button in ipairs(buttons) do
      local text = width < 30 and button.compact or button.text
      button.x, button.width = x, math.max(0, math.min(#text, width - x + 1))
      if button.width > 0 then
        term.setCursorPos(x, height)
        term.setBackgroundColour(selected and palette.cyan or palette.lightGrey)
        term.write(text:sub(1, button.width))
      end
      x = x + #text + 1
    end
  end

  function view:handle_event(event)
    if event[1] == "mouse_scroll" then
      self:select(event[2])
    elseif event[1] == "mouse_click" and event[2] == 1 then
      local _, height = term.getSize()
      local x, y = event[3], event[4]
      if y >= 3 and y <= height - 2 then
        local rules = entries()
        local index = self.scroll + y - 2
        if rules[index] then
          self.index, self.selected_hash = index, rules[index].hash
          refresh()
        end
      elseif y == height then
        for _, button in ipairs(buttons) do
          if button.x and x >= button.x and x < button.x + button.width then
            button.run(self)
            return
          end
        end
      end
    end
  end

  return view
end
