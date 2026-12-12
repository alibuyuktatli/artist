local CraftQueue = require "artist.gui.craft_queue"
local Mediator = require "artist.lib.mediator"

local function setup(width, height)
  local snapshot = {
    active = { id = 1, hash = "active", quantity = 1, display_name = "Active item" },
    pending = {
      { id = 2, hash = "first", quantity = 2, display_name = "First item" },
      { id = 3, hash = "second", quantity = 3 },
      { id = 4, hash = "third", quantity = 4 },
    },
    paused = false,
  }
  local calls = {}
  local context = { mediator = Mediator() }
  local items = { item_cache = { second = { details = { displayName = "Second item" } } } }
  function context:require() return items end
  local manager = {}
  function manager:snapshot() return snapshot end
  function manager:cancel(id)
    calls.cancel = id
    if snapshot.active and snapshot.active.id == id then
      snapshot.active.status = "cancelling"
      context.mediator:publish("craft.queue_changed")
      return true
    end
    for i, job in ipairs(snapshot.pending) do
      if job.id == id then table.remove(snapshot.pending, i) break end
    end
    context.mediator:publish("craft.queue_changed")
    return true
  end
  function manager:move(id, direction)
    calls.move = { id, direction }
    for i, job in ipairs(snapshot.pending) do
      if job.id == id and snapshot.pending[i + direction] then
        snapshot.pending[i], snapshot.pending[i + direction] = snapshot.pending[i + direction], job
        context.mediator:publish("craft.queue_changed")
        return true
      end
    end
    return false
  end
  function manager:set_paused(paused)
    snapshot.paused = paused
    context.mediator:publish("craft.queue_changed")
  end
  function manager:set_job_paused(id, paused)
    calls.pause = { id, paused }
    if snapshot.active and snapshot.active.id == id then snapshot.active.paused = paused end
    for _, job in ipairs(snapshot.pending) do if job.id == id then job.paused = paused end end
    context.mediator:publish("craft.queue_changed")
    return true
  end

  local rows, backgrounds, x, y, background = {}, {}, 1, 1, 1
  local target = {}
  function target.getSize() return width, height end
  function target.setCursorPos(nx, ny) x, y = nx, ny end
  function target.setBackgroundColour(value) background = value end
  function target.setTextColour() end
  function target.write(text)
    local old = rows[y] or (" "):rep(width)
    rows[y] = old:sub(1, x - 1) .. text .. old:sub(x + #text)
    backgrounds[y] = backgrounds[y] or {}
    for index = x, x + #text - 1 do backgrounds[y][index] = background end
    x = x + #text
  end
  stub(_G, "term", target)
  local view = CraftQueue(context, manager)
  view:attach(function() end)
  local function draw()
    view:draw(target, { white = 1, grey = 2, lightGrey = 3, cyan = 4 })
    return rows, backgrounds
  end
  return view, snapshot, calls, context, draw
end

describe("craft queue view", function()
  it("identifies automatic stock jobs", function()
    local _, snapshot, _, _, draw = setup(51, 19)
    snapshot.pending[1].auto_stock = true
    local rows = draw()
    expect(rows[5]:find("[AUTO]", 1, true) ~= nil):eq(true)
  end)

  it("shows meaningful job names and supports labelled mouse controls", function()
    local view, snapshot, calls, _, draw = setup(51, 19)
    local rows, backgrounds = draw()
    expect(rows[2]:find("RUNNING", 1, true) ~= nil):eq(true)
    expect(rows[2]:find("[ Pause queue ]", 1, true) ~= nil):eq(true)
    expect(rows[2]:find("Craft queue", 1, true)):eq(nil)
    expect(rows[4]:find("1 x Active item", 1, true) ~= nil):eq(true)
    expect(rows[6]:find("3 x Second item", 1, true) ~= nil):eq(true)
    expect(backgrounds[4][1]):eq(4)
    expect(backgrounds[5][1]):eq(2)
    expect(rows[19]:find("[ Cancel job ] [ Pause job ]", 1, true) ~= nil):eq(true)
    expect(rows[19]:find("[ \24 ]", 1, true)):eq(nil)
    expect(rows[19]:find("[ \25 ]", 1, true)):eq(nil)

    view:handle_event({ "mouse_click", 1, 1, 6 })
    rows, backgrounds = draw()
    expect(backgrounds[6][1]):eq(4)
    expect(backgrounds[4][1]):eq(2)
    view:move(-1)
    expect(calls.move[1]):eq(3)
    expect(calls.move[2]):eq(-1)
    expect(view.selected_id):eq(3)
    view:handle_event({ "mouse_click", 1, 1, 19 })
    expect(calls.cancel):eq(3)
    view:handle_event({ "mouse_click", 1, 1, 2 })
    expect(snapshot.paused):eq(true)
    rows = draw()
    expect(rows[2]:find("PAUSED", 1, true) ~= nil):eq(true)
    expect(rows[2]:find("[ Resume queue ]", 1, true) ~= nil):eq(true)
  end)

  it("keeps the selected job when earlier jobs start", function()
    local view, snapshot, calls, context, draw = setup(51, 19)
    draw()
    view:handle_event({ "mouse_click", 1, 1, 7 })
    table.remove(snapshot.pending, 1)
    context.mediator:publish("craft.queue_changed")
    view:move(-1)
    expect(calls.move[1]):eq(4)
    expect(snapshot.pending[1].id):eq(4)
  end)

  it("keeps buttons side by side on narrow terminals and shows an empty queue", function()
    local view, snapshot, calls, _, draw = setup(26, 19)
    local rows = draw()
    expect(rows[19]:find("[ Cancel ] [ Pause ]", 1, true) ~= nil):eq(true)
    view:handle_event({ "mouse_click", 1, 1, 5 })
    view:handle_event({ "mouse_click", 1, 1, 19 })
    expect(calls.cancel):eq(2)
    snapshot.active = nil
    snapshot.pending = {}
    rows = draw()
    expect(rows[2]:find("READY", 1, true) ~= nil):eq(true)
    expect(rows[4]:find("No craft jobs", 1, true) ~= nil):eq(true)
  end)

  it("allows selecting and cancelling the active job", function()
    local view, snapshot, calls, _, draw = setup(51, 19)
    draw()
    view:handle_event({ "mouse_click", 1, 1, 6 })
    view:handle_event({ "mouse_click", 1, 1, 4 })
    expect(view.selected_id):eq(1)
    view:move(1)
    expect(calls.move):eq(nil)
    view:handle_event({ "mouse_click", 1, 1, 19 })
    expect(calls.cancel):eq(1)
    expect(snapshot.active.status):eq("cancelling")
    local rows = draw()
    expect(rows[4]:find("CANCELLING", 1, true) ~= nil):eq(true)
  end)

  it("pauses and resumes the selected job independently of the queue", function()
    local view, snapshot, calls, _, draw = setup(51, 19)
    draw()
    view:handle_event({ "mouse_click", 1, 1, 5 })
    view:handle_event({ "mouse_click", 1, 16, 19 })
    expect(calls.pause[1]):eq(2)
    expect(calls.pause[2]):eq(true)
    expect(snapshot.paused):eq(false)
    local rows = draw()
    expect(rows[5]:find("[PAUSED]", 1, true) ~= nil):eq(true)
    expect(rows[19]:find("[ Resume job ]", 1, true) ~= nil):eq(true)
    view:handle_event({ "mouse_click", 1, 16, 19 })
    expect(calls.pause[2]):eq(false)
    view:handle_event({ "mouse_click", 1, 1, 4 })
    view:handle_event({ "mouse_click", 1, 16, 19 })
    expect(calls.pause[1]):eq(1)
    expect(calls.pause[2]):eq(true)
  end)

  it("shows the remaining amount of a partially completed paused job", function()
    local _, snapshot, _, _, draw = setup(51, 19)
    snapshot.pending[1].paused = true
    snapshot.pending[1].remaining = 1
    local rows = draw()
    expect(rows[5]:find("[PAUSED] 1/2 x First item", 1, true) ~= nil):eq(true)
  end)
end)
