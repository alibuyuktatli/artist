local files = { "artist/lib/serialise.lua", "artist/remote/crypto.lua", "artist/remote/client.lua", "pocket.lua" }
for _, path in ipairs(files) do
  local response, err = http.get("https://raw.githubusercontent.com/alibuyuktatli/artist/HEAD/src/" .. path)
  if not response then error("Cannot download " .. path .. ": " .. tostring(err), 0) end
  local file, reason = fs.open(".artist-pocket/src/" .. path, "w")
  if not file then response.close(); error("Cannot install " .. path .. ": " .. tostring(reason), 0) end
  file.write(response.readAll())
  file.close()
  response.close()
end
local file, err = fs.open("artist-pocket.lua", "w")
if not file then error("Cannot write launcher: " .. tostring(err), 0) end
file.write('local old = package.path\npackage.path = ".artist-pocket/src/?.lua;.artist-pocket/src/?/init.lua;" .. old\n'
  .. 'local ok, err = pcall(dofile, ".artist-pocket/src/pocket.lua")\npackage.path = old\nif not ok then error(err, 0) end\n')
file.close()
print("Artist Pocket installed. Run artist-pocket.")
