local Cloud = require "artist.items.cloud"

local function copy(value)
  if type(value) ~= "table" then return value end
  local result = {}
  for key, entry in pairs(value) do result[key] = copy(entry) end
  return result
end

local function setup(url)
  local encoded, next_id, files, updates = {}, 0, {}, 0
  local local_path = ".artist.d/src/craft.json"
  local state = { revision = 0, recipes = {} }
  local options_seen, post_count, fail_move
  post_count = 0
  local function encode(value)
    next_id = next_id + 1
    local key = tostring(next_id)
    encoded[key] = copy(value)
    return key
  end
  stub(textutils, "serializeJSON", encode)
  stub(textutils, "unserializeJSON", function(value) return copy(encoded[value]) end)
  local function response(value, code)
    return { readAll = function() return encode(value) end, close = function() end,
      getResponseCode = function() return code end }
  end
  stub(fs, "exists", function(path) return files[path] ~= nil end)
  stub(fs, "open", function(path, mode)
    if mode == "r" then
      if not files[path] then return nil, "missing" end
      return { readAll = function() return files[path] end, close = function() end }
    end
    local content
    return { write = function(value) content = value end, close = function() files[path] = content end }
  end)
  stub(fs, "copy", function(from, to) files[to] = files[from] end)
  stub(fs, "delete", function(path) files[path] = nil end)
  stub(fs, "move", function(from, to)
    if fail_move and from:find(".cloud-tmp-", 1, true) then error("disk error") end
    files[to], files[from] = files[from], nil
  end)
  stub(_G, "http", {
    get = function(options) options_seen = options; return response(state, 200) end,
    post = function(options)
      options_seen, post_count = options, post_count + 1
      local body = copy(encoded[options.body])
      if body.revision ~= state.revision then return nil, "conflict", response({}, 409) end
      local recipes = body.recipes
      if body.mode == "merge" then
        recipes = copy(state.recipes)
        for hash, recipe in pairs(body.recipes) do recipes[hash] = recipe end
      end
      state = { revision = state.revision + 1, recipes = recipes }
      return response(state, 200)
    end,
  })
  local config = {}
  function config:define() return self end
  function config:get() return { url = url or "https://cloud.example", token = ("x"):rep(32) } end
  local context = {
    config = { group = function() return config end },
    mediator = { publish = function(_, event) if event == "item_list.update" then updates = updates + 1 end end },
  }
  function context:spawn(fn) fn() end
  local manager = Cloud(context)
  local function call(method, arg)
    local result, err
    manager[method](manager, arg, function(value, failure) result, err = value, failure end)
    return result, err
  end
  local local_recipe = { ["mod:product"] = { count = 1, display_name = "Product",
    pattern = { { slot = 1, name = "mod:ore" } } } }
  files[local_path] = encode(local_recipe)
  return {
    call = call, files = files, encode = encode, local_path = local_path,
    get_state = function() return state end,
    set_state = function(value) state = copy(value) end,
    posts = function() return post_count end,
    options = function() return options_seen end,
    updates = function() return updates end,
    set_fail_move = function(value) fail_move = value end,
  }
end

describe("recipe cloud synchronization", function()
  it("supports HTTP and HTTPS origins but rejects URLs with paths or credentials", function()
    for _, url in ipairs({ "http://127.0.0.1:8080", "https://cloud.example/" }) do
      local t = setup(url)
      local preview, err = t.call("prepare", "upload")
      expect(err):eq(nil)
      expect(preview ~= nil):eq(true)
      expect(t.options().url):eq(url:gsub("/$", "") .. "/api/recipes")
      expect(t.options().redirect):eq(false)
    end
    for _, url in ipairs({ "ftp://cloud.example", "http://cloud.example/path", "http://user@cloud.example" }) do
      local t = setup(url)
      local preview, err = t.call("prepare", "upload")
      expect(preview):eq(nil)
      expect(err:find("HTTP or HTTPS origin", 1, true) ~= nil):eq(true)
    end
  end)

  it("previews before uploading and sends a revision-checked authenticated request", function()
    local t = setup()
    local preview, err = t.call("prepare", "upload")
    expect(err):eq(nil)
    expect(t.posts()):eq(0)
    expect(preview.local_count):eq(1)
    expect(preview.remote_count):eq(0)
    local result = t.call("apply", preview)
    expect(result.revision):eq(1)
    expect(t.get_state().recipes["mod:product"].display_name):eq("Product")
    expect(t.options().method):eq("PUT")
    expect(t.options().headers.Authorization):eq("Bearer " .. ("x"):rep(32))
    expect(t.options().redirect):eq(false)
  end)

  it("refuses to upload when local or cloud data changed after preview", function()
    local t = setup()
    local preview = t.call("prepare", "upload")
    t.files[t.local_path] = t.encode({})
    local _, err = t.call("apply", preview)
    expect(err:find("Local recipes changed", 1, true) ~= nil):eq(true)
    expect(t.posts()):eq(0)
    preview = t.call("prepare", "upload")
    t.set_state({ revision = 1, recipes = {} })
    _, err = t.call("apply", preview)
    expect(err:find("Cloud changed", 1, true) ~= nil):eq(true)
    expect(t.get_state().revision):eq(1)
  end)

  it("replaces local data without retaining a backup and refreshes the item list", function()
    local t = setup()
    local original = t.files[t.local_path]
    local remote = { ["mod:new"] = { count = 2, pattern = { { slot = 5, name = "mod:ore" } } } }
    t.set_state({ revision = 4, recipes = remote })
    local preview = t.call("prepare", "download")
    expect(t.files[t.local_path]):eq(original)
    local result = t.call("apply", preview)
    expect(result.backup):eq(nil)
    expect(t.files[t.local_path .. ".cloud-backup-1"]):eq(nil)
    expect(t.files[t.local_path .. ".cloud-rollback-1"]):eq(nil)
    expect(textutils.unserializeJSON(t.files[t.local_path])["mod:new"].count):eq(2)
    expect(t.updates()):eq(1)
  end)

  it("uploads additions and replacements without deleting cloud-only recipes", function()
    local t = setup()
    t.set_state({ revision = 2, recipes = {
      ["mod:product"] = { count = 5, pattern = { { slot = 1, name = "old" } } },
      ["mod:cloud-only"] = { count = 1, pattern = { { slot = 1, name = "other" } } },
    } })
    local preview = t.call("prepare", "upload")
    local result, err = t.call("apply", preview)
    expect(err):eq(nil)
    expect(result.revision):eq(3)
    expect(t.get_state().recipes["mod:product"].count):eq(1)
    expect(t.get_state().recipes["mod:cloud-only"].count):eq(1)
    expect(t.options().method):eq("PUT")
  end)

  it("rejects a changed or invalid cloud before overwriting local recipes", function()
    local t = setup()
    local original = t.files[t.local_path]
    local preview = t.call("prepare", "download")
    t.set_state({ revision = 1, recipes = {} })
    local _, err = t.call("apply", preview)
    expect(err:find("Cloud changed", 1, true) ~= nil):eq(true)
    expect(t.files[t.local_path]):eq(original)
    t.set_state({ revision = 2, recipes = { broken = { count = 1, pattern = { { slot = 4, name = "x" } } } } })
    _, err = t.call("prepare", "download")
    expect(err:find("Invalid ingredient", 1, true) ~= nil):eq(true)
    expect(t.files[t.local_path]):eq(original)
  end)

  it("restores the original file if applying the download fails", function()
    local t = setup()
    local original = t.files[t.local_path]
    local preview = t.call("prepare", "download")
    t.set_fail_move(true)
    local _, err = t.call("apply", preview)
    expect(err:find("disk error", 1, true) ~= nil):eq(true)
    expect(t.files[t.local_path]):eq(original)
    expect(t.files[t.local_path .. ".cloud-tmp-1"]):eq(nil)
    expect(t.files[t.local_path .. ".cloud-rollback-1"]):eq(nil)
    expect(t.updates()):eq(0)
  end)

  it("reports HTTP errors and closes responses that cannot be read", function()
    local t = setup()
    local closed = false
    http.get = function()
      return nil, "unauthorized", { getResponseCode = function() return 401 end, close = function() closed = true end }
    end
    local _, err = t.call("prepare", "download")
    expect(err:find("HTTP 401", 1, true) ~= nil):eq(true)
    expect(closed):eq(true)
    closed = false
    http.get = function()
      return { readAll = function() error("read failed") end, close = function() closed = true end }
    end
    _, err = t.call("prepare", "download")
    expect(err:find("read failed", 1, true) ~= nil):eq(true)
    expect(closed):eq(true)
  end)
end)
