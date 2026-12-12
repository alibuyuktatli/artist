local create_client = require "artist.remote.client"
local path = ".artist-pocket.lua"
local config
if fs.exists(path) then
  local file, err = fs.open(path, "r")
  if not file then error("Cannot read pocket settings: " .. tostring(err), 0) end
  config = textutils.unserialize(file.readAll())
  file.close()
  if type(config) ~= "table" then error("Invalid pocket settings", 0) end
else
  print("Artist Pocket setup")
  print("Main computer ID:")
  local server = tonumber(read())
  print("Shared remote token:")
  config = { server = server, token = read("*") }
  create_client(config)
  local file, err = fs.open(path, "w")
  if not file then error("Cannot save pocket settings: " .. tostring(err), 0) end
  file.write(textutils.serialize(config))
  file.close()
end
local client = create_client(config)
local tab, query, page, page_count, index, scroll = "storage", "", 1, 1, 1, 0
local rows, status, buttons = {}, "Connecting...", {}
local connected, busy, job, pending_job, refresh_due = false, false, nil, nil, false
local width, height = term.getSize()
local search_focus, cursor = false, 0
local queries = { storage = "", player = "" }
local refresh_timer, search_timer
local search_keys, page_selection
local function arm_refresh()
  if refresh_timer then os.cancelTimer(refresh_timer) end
  refresh_timer = os.startTimer(5)
end

local function fit(text)
  text = tostring(text)
  return text:sub(1, width) .. (" "):rep(math.max(0, width - #text))
end
local function line(y, text, bg, fg)
  term.setCursorPos(1, y)
  term.setBackgroundColour(bg or colours.black)
  term.setTextColour(fg or colours.white)
  term.write(fit(text))
end
local function draw()
  width, height = term.getSize()
  term.setCursorBlink(false)
  line(1, "", colours.grey)
  term.setCursorPos(1, 1)
  term.setBackgroundColour(tab == "storage" and colours.cyan or colours.grey)
  term.write(" Storage ")
  term.setBackgroundColour(tab == "player" and colours.cyan or colours.grey)
  term.write(" Inventory ")
  local offset = math.max(0, cursor - width + 1)
  line(2, query == "" and "Search..." or query:sub(offset + 1), colours.white,
    query == "" and colours.lightGrey or colours.black)
  line(3, "Item" .. (" "):rep(math.max(0, width - 9)) .. "Count", colours.lightGrey)
  local capacity = math.max(1, height - 7)
  index = math.max(1, math.min(index, #rows))
  scroll = math.max(0, math.min(scroll, math.max(0, #rows - capacity)))
  if index <= scroll then scroll = index - 1 end
  if index > scroll + capacity then scroll = index - capacity end
  for y = 4, height - 4 do
    local i = scroll + y - 3
    local item = rows[i]
    local text = ""
    if item then
      local prefix = tab == "player" and (item.slot .. ": ") or (item.craft and "* " or "")
      local count = " " .. tostring(item.count)
      local name = (prefix .. item.name):sub(1, math.max(0, width - #count))
      text = name .. (" "):rep(math.max(0, width - #count - #name)) .. count
    elseif #rows == 0 and y == 4 then text = "No items." end
    line(y, text, i == index and item and colours.lightGrey or colours.grey)
  end
  line(height - 3, ("Page %d/%d"):format(page, page_count), colours.grey)
  line(height - 2, status, colours.grey)
  buttons = {}
  local function button(text, x, y, action, enabled)
    term.setCursorPos(x, y)
    term.setBackgroundColour(colours.grey)
    term.setTextColour(enabled and colours.white or colours.lightGrey)
    local visible = text:sub(1, math.max(0, width - x + 1))
    term.write(visible)
    buttons[#buttons + 1] = { x = x, y = y, width = #visible, action = action, enabled = enabled }
  end
  line(height - 1, "", colours.grey)
  line(height, "", colours.grey)
  button(tab == "storage" and "[Take]" or "[Store]", 1, height - 1, "transfer", connected and not busy and not client.pending and #rows > 0)
  button("[Craft]", 9, height - 1, "craft", connected and not busy and not client.pending and tab == "storage"
    and rows[index] ~= nil and rows[index].craft)
  button(client.pending and "[Retry]" or "[Refresh]", 1, height, "refresh", true)
  button("[Find]", 12, height, "find", true)
  button("[Info]", 20, height, "info", true)
  if search_focus then
    term.setCursorPos(cursor - offset + 1, 2)
    term.setTextColour(colours.black)
    term.setBackgroundColour(colours.white)
    term.setCursorBlink(true)
  end
end

local function accept(result, err, current)
  local action = current.action
  if err then
    if not client.session then connected = false end
    status = err
    return
  end
  if action == "hello" then
    connected = true
    status = result.message or "Connected to storage."
  elseif action == "list" or action == "player" then
    if current.tab ~= tab or current.args.query ~= query or current.args.page ~= page then return end
    if type(result.items) ~= "table" or type(result.page) ~= "number" or type(result.pages) ~= "number" then
      status = "Invalid inventory response."; return
    end
    for _, item in ipairs(result.items) do
      if type(item) ~= "table" or type(item.name) ~= "string" or type(item.count) ~= "number"
        or (action == "list" and type(item.hash) ~= "string")
        or (action == "player" and (type(item.slot) ~= "number" or type(item.identity) ~= "string")) then
        status = "Invalid item response."; return
      end
    end
    local selected = rows[index]
    local next_rows = {}
    for _, item in ipairs(result.items) do
      if action == "list" or (item.name .. " " .. (item.id or "")):lower():find(query:lower(), 1, true) then
        next_rows[#next_rows + 1] = item
      end
    end
    rows, page, page_count = next_rows, result.page, result.pages
    if selected then
      for i, item in ipairs(rows) do
        if action == "list" and item.hash == selected.hash or action == "player" and item.slot == selected.slot then
          index = i; break
        end
      end
    end
    index = math.max(1, math.min(index, #rows))
    if page_selection then
      index, scroll = page_selection == "last" and math.max(1, #rows) or 1, 0
      page_selection = nil
    end
    if not current.quiet then status = "" end
    return true
  else status = result.message or "Done." end
end
local function request(action, args, quiet)
  busy = true
  job = { action = action, args = args or {}, tab = tab, quiet = quiet }
  if not quiet then status = "Waiting for server..." end
  os.queueEvent("artist_pocket_request")
end
local function refresh(quiet)
  if busy then refresh_due = true; return end
  if client.pending then
    if quiet then return end
    status = "Retrying same request..."
    busy, job = true, pending_job
    job.retry = true
    os.queueEvent("artist_pocket_request")
  elseif not connected then request("hello")
  else request(tab == "storage" and "list" or "player", { query = query, page = page }, quiet) end
end
local function worker()
  while true do
    if job then
      local current = job
      job = nil
      local result, err
      if current.retry then result, err = client:retry()
      else result, err = client:request(current.action, current.args) end
      local list_ready = accept(result, err, current)
      if err then search_keys = nil end
      busy = false
      pending_job = client.pending and current or nil
      local changed = current.action == "extract" or current.action == "deposit" or current.action == "craft"
      local stale = (current.action == "list" or current.action == "player")
        and (current.tab ~= tab or current.args.query ~= query or current.args.page ~= page)
      local update = (refresh_due and not list_ready) or changed or stale or (current.action == "hello" and connected)
      refresh_due = false
      if update and connected and not client.pending then refresh(changed or current.quiet) end
      if search_keys and (current.action == "list" or current.action == "player") and not stale then
        if not list_ready then search_keys = nil
        elseif not busy and not client.pending then
          for _, key in ipairs(search_keys) do os.queueEvent("artist_pocket_key", key) end
          search_keys = nil
        end
      end
      os.queueEvent("artist_pocket_redraw")
    else os.pullEvent("artist_pocket_request") end
  end
end
local function search_changed()
  search_keys, page_selection = nil, nil
  page = 1
  if search_timer then os.cancelTimer(search_timer) end
  search_timer = os.startTimer(0.3)
end
local function change_page(next_page, last)
  if tab ~= "storage" or busy or client.pending or next_page < 1 or next_page > page_count or next_page == page then return end
  page = next_page
  page_selection = last and "last" or "first"
  search_keys = {}
  rows, index, scroll = {}, 1, 0
  refresh()
end
local function move_selection(delta)
  if #rows > 0 and tab == "storage" then
    if delta > 0 and index == #rows and page < page_count then change_page(page + 1, false); return end
    if delta < 0 and index == 1 and page > 1 then change_page(page - 1, true); return end
  end
  index = math.max(1, math.min(#rows, index + delta))
end
local function input(label, default)
  term.setCursorBlink(false)
  term.setBackgroundColour(colours.white)
  term.setTextColour(colours.black)
  term.clear()
  term.setCursorPos(1, 1)
  print(label)
  print("Empty input cancels.")
  local value = read(nil, nil, nil, default)
  arm_refresh()
  return value
end
local function act(action)
  if action == "info" then
    term.setBackgroundColour(colours.black)
    term.setTextColour(colours.white)
    term.clear()
    term.setCursorPos(1, 1)
    print(status)
    local item = rows[index]
    if item then print(""); print(item.name); print(item.hash or item.id); print("Count: " .. item.count) end
    print(""); print("Press Enter to return.")
    read()
    arm_refresh()
    return
  end
  if action == "refresh" then refresh(); return end
  if action == "find" then
    search_keys = nil
    search_focus, cursor = true, #query
    return
  end
  if busy then status = "Request in progress."; return end
  if client.pending or not connected then status = "Connect or retry first."; return end
  local item = rows[index]
  if not item then status = "Select an item first."; return end
  if action == "craft" and (tab ~= "storage" or not item.craft) then status = "No recipe for this item."; return end
  local quantity = input((action == "craft" and "Craft: " or tab == "storage" and "Take: " or "Store: ") .. item.name,
    tostring(math.min(item.count > 0 and item.count or 64, 64)))
  if quantity == "" then status = "Cancelled."; return end
  quantity = tonumber(quantity)
  if not quantity or quantity ~= math.floor(quantity) or quantity < 1 or quantity > 4096 then
    status = "Amount must be 1-4096."; return
  end
  if action == "craft" then request("craft", { hash = item.hash, count = quantity })
  elseif tab == "storage" then request("extract", { hash = item.hash, count = quantity })
  else request("deposit", { slot = item.slot, identity = item.identity, count = quantity }) end
end

request("hello")
arm_refresh()
local function events()
  while true do
    draw()
    local event, a, b, c = os.pullEvent()
    if event == "timer" and a == refresh_timer then
      arm_refresh()
      if connected and not busy and not client.pending then refresh(true) end
    elseif event == "timer" and a == search_timer then
      search_timer = nil
      if connected then refresh(true) end
    elseif search_focus and (event == "char" or event == "paste") then
      local value = a:sub(1, math.max(0, 128 - #query))
      query = query:sub(1, cursor) .. value .. query:sub(cursor + 1)
      cursor = cursor + #value
      search_changed()
    elseif event == "key" and search_focus then
      if a == keys.up or a == keys.down or a == keys.enter then
        search_focus = false
        if search_timer then os.cancelTimer(search_timer); search_timer = nil end
        if not connected or (client.pending and not busy) then status = "Connect or retry first."
        else search_keys = { a }; refresh(true) end
      elseif a == keys.escape or a == keys.tab then
        search_focus = false
        if search_timer then os.cancelTimer(search_timer); search_timer = nil; refresh(true) end
      elseif a == keys.left then cursor = math.max(0, cursor - 1)
      elseif a == keys.right then cursor = math.min(#query, cursor + 1)
      elseif a == keys.home then cursor = 0
      elseif a == keys["end"] then cursor = #query
      elseif a == keys.backspace and cursor > 0 then
        query = query:sub(1, cursor - 1) .. query:sub(cursor + 1)
        cursor = cursor - 1
        search_changed()
      elseif a == keys.delete and cursor < #query then
        query = query:sub(1, cursor) .. query:sub(cursor + 2)
        search_changed()
      end
    elseif event == "key" or event == "artist_pocket_key" then
      if a == keys.escape then search_keys = nil
      elseif search_keys and (a == keys.up or a == keys.down or a == keys.enter) then
        search_keys[#search_keys + 1] = a
      elseif a == keys.q then
        if busy then status = "Wait for the request to finish." else break end
      elseif a == keys.up then move_selection(-1)
      elseif a == keys.down then move_selection(1)
      elseif a == keys.r then act("refresh")
      elseif a == keys.f then act("find")
      elseif a == keys.c then act("craft")
      elseif a == keys.i then act("info")
      elseif a == keys.enter then act("transfer")
      elseif a == keys.tab and not busy and not client.pending then
        search_keys, page_selection = nil, nil
        queries[tab] = query
        tab, page = tab == "storage" and "player" or "storage", 1
        query, cursor = queries[tab], #queries[tab]
        rows, index, scroll = {}, 1, 0
        refresh()
      elseif (a == keys.pageDown or a == keys.pageUp) and tab == "storage" and not busy and not client.pending then
        change_page(page + (a == keys.pageDown and 1 or -1), a == keys.pageUp)
      end
    elseif event == "mouse_scroll" then move_selection(a)
    elseif event == "mouse_click" and a == 1 then
      if c == 2 then
        search_focus = true
        cursor = math.min(#query, math.max(0, b - 1 + math.max(0, cursor - width + 1)))
      elseif c == 1 and b <= 20 and not busy and not client.pending then
        search_focus = false
        search_keys, page_selection = nil, nil
        queries[tab] = query
        tab, page = b <= 9 and "storage" or "player", 1
        query, cursor = queries[tab], #queries[tab]
        rows, index, scroll = {}, 1, 0
        refresh()
      elseif c >= 4 and c <= height - 4 then
        search_focus = false
        search_keys = nil
        index = math.max(1, math.min(#rows, scroll + c - 3))
      else
        search_focus = false
        for _, button in ipairs(buttons) do
          if button.enabled and c == button.y and b >= button.x and b < button.x + button.width then
            act(button.action); break
          end
        end
      end
    end
  end
end
parallel.waitForAny(events, worker)
os.cancelTimer(refresh_timer)
if search_timer then os.cancelTimer(search_timer) end
term.setBackgroundColour(colours.black)
term.setTextColour(colours.white)
term.clear()
term.setCursorPos(1, 1)
