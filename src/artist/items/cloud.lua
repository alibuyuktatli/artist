local schema = require "artist.lib.config".schema
local crafting = require "artist.items.crafting"

local function equal(a, b, depth)
  if type(a) ~= type(b) then return false end
  if type(a) ~= "table" then return a == b end
  if depth > 32 then error("Recipe data is nested too deeply", 0) end
  for key, value in pairs(a) do
    if not equal(value, b[key], depth + 1) then return false end
  end
  for key in pairs(b) do if a[key] == nil then return false end end
  return true
end

local function count(recipes)
  local n = 0
  for _ in pairs(recipes) do n = n + 1 end
  return n
end

return function(context)
  local config = context.config
    :group("cloud", "Manual recipe synchronization with a self-hosted Artist Cloud")
    :define("url", "HTTP or HTTPS origin of the cloud server, without a path", "", schema.string)
    :define("token", "Private cloud access token; keep this configuration file secret", "", schema.string)
    :get()
  local busy = false
  local manager = {}

  local function endpoint()
    local url = config.url
    if not url:match("^https?://[^/%s?#]+/?$") or url:find("@", 1, true) or url:find("\\", 1, true) then
      error("Configure cloud.url as an HTTP or HTTPS origin", 0)
    end
    if #config.token < 32 or config.token:find("[\r\n]") then error("Configure a valid cloud.token", 0) end
    return url:gsub("/$", "") .. "/api/recipes"
  end

  local function request(method, body)
    if not http or not http.get or not http.post then error("HTTP is not enabled", 0) end
    local options = {
      url = endpoint(), method = method, redirect = false, timeout = 15,
      headers = { Authorization = "Bearer " .. config.token },
    }
    if body then
      options.body = textutils.serializeJSON(body)
      options.headers["Content-Type"] = "application/json"
    end
    local response, err, failure
    if method == "GET" then response, err, failure = http.get(options)
    else response, err, failure = http.post(options) end
    if not response then
      local code
      if failure then code = failure.getResponseCode(); failure.close() end
      if code == 409 then error("Cloud changed; prepare again", 0) end
      if code then error("Cloud request failed (HTTP " .. code .. ")", 0) end
      error("Cloud request failed: " .. tostring(err), 0)
    end
    local read_ok, content = pcall(response.readAll)
    response.close()
    if not read_ok then error("Cannot read cloud response: " .. tostring(content), 0) end
    local ok, result = pcall(textutils.unserializeJSON, content)
    if not ok or type(result) ~= "table" or type(result.revision) ~= "number"
      or result.revision < 0 or result.revision > 9007199254740991
      or result.revision ~= math.floor(result.revision) then
      error("Invalid cloud response", 0)
    end
    crafting.validate_recipes(result.recipes)
    return result
  end

  local function run(work, done)
    if busy then done(nil, "Cloud request already running") return end
    busy = true
    context:spawn(function()
      local ok, result = pcall(work)
      busy = false
      if ok then done(result) else done(nil, tostring(result)) end
    end)
  end

  function manager:prepare(direction, done)
    if direction ~= "upload" and direction ~= "download" then
      done(nil, "Invalid sync direction")
      return
    end
    run(function()
      local local_recipes = crafting.read_recipes()
      local remote = request("GET")
      return {
        direction = direction, local_recipes = local_recipes, remote_recipes = remote.recipes,
        local_count = count(local_recipes), remote_count = count(remote.recipes), revision = remote.revision,
      }
    end, done)
  end

  function manager:apply(preview, done)
    run(function()
      if type(preview) ~= "table" or (preview.direction ~= "upload" and preview.direction ~= "download") then
        error("Invalid sync preview", 0)
      end
      if not equal(crafting.read_recipes(), preview.local_recipes, 0) then
        error("Local recipes changed; prepare again", 0)
      end
      if preview.direction == "upload" then
        local expected = {}
        for hash, recipe in pairs(preview.remote_recipes) do expected[hash] = recipe end
        for hash, recipe in pairs(preview.local_recipes) do expected[hash] = recipe end
        local result = request("PUT", { revision = preview.revision, recipes = preview.local_recipes, mode = "merge" })
        if result.revision ~= preview.revision + 1 or not equal(result.recipes, expected, 0) then
          error("Unexpected upload response; cloud may have changed", 0)
        end
        local ok, unchanged = pcall(function() return equal(crafting.read_recipes(), preview.local_recipes, 0) end)
        return { revision = result.revision, warning = not ok or not unchanged }
      end
      local remote = request("GET")
      if remote.revision ~= preview.revision or not equal(remote.recipes, preview.remote_recipes, 0) then
        error("Cloud changed; prepare again", 0)
      end
      if not equal(crafting.read_recipes(), preview.local_recipes, 0) then
        error("Local recipes changed; prepare again", 0)
      end
      crafting.replace_recipes(remote.recipes)
      context.mediator:publish("item_list.update", {})
      return { revision = remote.revision }
    end, done)
  end

  return manager
end
