local gui = require "artist.gui.core"

return function(context, cloud)
  local view = { busy = false, preview = nil, status = "Choose Upload or Download." }
  view.attach, view.detach = gui.basic_attach, gui.basic_detach

  local function refresh()
    if view.mark_dirty then view:mark_dirty() end
  end

  function view:prepare(direction)
    if self.busy then return end
    self.preview, self.busy = nil, true
    self.status = "Reading cloud..."
    refresh()
    cloud:prepare(direction, function(preview, err)
      self.busy, self.preview = false, preview
      self.status = err or "Review and confirm replacement."
      refresh()
    end)
  end

  function view:confirm()
    if self.busy or not self.preview then return end
    local preview = self.preview
    self.busy, self.preview = true, nil
    self.status = "Transferring..."
    refresh()
    cloud:apply(preview, function(result, err)
      self.busy = false
      if err then
        self.status = err
      elseif result.warning then
        self.status = "Uploaded, but local recipes changed."
      else
        self.status = preview.direction == "upload" and "Upload complete." or "Download complete."
      end
      refresh()
    end)
  end

  function view:cancel()
    if self.busy then return end
    self.preview = nil
    self.status = "Choose Upload or Download."
    refresh()
  end

  local buttons = {
    { text = "[ Upload ]", compact = "[Upload]", row = -1, action = function(self) self:prepare("upload") end },
    { text = "[ Download ]", compact = "[Download]", row = -1, action = function(self) self:prepare("download") end },
    { text = "[ Confirm ]", compact = "[Confirm]", row = 0, action = view.confirm },
    { text = "[ Cancel ]", compact = "[Cancel]", row = 0, action = view.cancel },
  }

  function view:draw(term, palette)
    local width, height = term.getSize()
    local function line(y, text, bg)
      if y < 2 or y > height then return end
      term.setCursorPos(1, y)
      term.setTextColour(palette.white)
      term.setBackgroundColour(palette[bg])
      term.write(text:sub(1, width) .. (" "):rep(math.max(0, width - #text)))
    end
    line(2, "Recipe cloud", "lightGrey")
    for y = 3, height do line(y, "", "grey") end
    line(3, self.status, "grey")
    if self.preview then
      local preview = self.preview
      line(5, ("Local: %d | Cloud: %d | Rev: %d"):format(preview.local_count, preview.remote_count, preview.revision), "grey")
      line(7, preview.direction == "upload" and "Upload adds or replaces recipes." or "Download replaces ALL local recipes.", "red")
      if preview.direction == "download" then line(8, "No backup will be kept.", "grey") end
    else
      line(5, "Configure URL and token", "grey")
      line(6, "in cloud settings before use.", "grey")
    end
    local positions = { [-1] = 1, [0] = 1 }
    for _, button in ipairs(buttons) do
      local text = width < 30 and button.compact or button.text
      button.x, button.y = positions[button.row], height + button.row
      button.width = math.max(0, math.min(#text, width - button.x + 1))
      local enabled = not self.busy and (button.action ~= view.confirm or self.preview ~= nil)
      if button.width > 0 then
        term.setCursorPos(button.x, button.y)
        term.setTextColour(palette.white)
        term.setBackgroundColour(enabled and palette.cyan or palette.lightGrey)
        term.write(text:sub(1, button.width))
      end
      positions[button.row] = button.x + #text + 1
    end
  end

  function view:handle_event(event)
    if event[1] ~= "mouse_click" or event[2] ~= 1 then return end
    for _, button in ipairs(buttons) do
      if button.x and event[3] >= button.x and event[3] < button.x + button.width and event[4] == button.y then
        button.action(self)
        return
      end
    end
  end

  return view
end
