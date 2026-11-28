-- Shared by the test files.

local H = {}

--- The Lua files of the add-on, in the load order of the .toc file.
function H.TocFiles()
  local files = {}
  for line in io.lines("Uncharted.toc") do
    line = line:gsub("%s+$", "")
    if line ~= "" and line:sub(1, 2) ~= "##" then
      files[#files + 1] = line
    end
  end
  return files
end

--- Loads the given add-on files into one namespace, as the game does.
function H.Load(files)
  local ns = {}
  for _, file in ipairs(files) do
    assert(loadfile(file))("Uncharted", ns)
  end
  return ns
end

function H.eq(actual, expected, what)
  if actual ~= expected then
    error(string.format("%s: expected %s, got %s", what, tostring(expected), tostring(actual)), 2)
  end
end

function H.near(actual, expected, what)
  if math.abs(actual - expected) > 1e-6 then
    error(string.format("%s: expected %s, got %s", what, tostring(expected), tostring(actual)), 2)
  end
end

return H
