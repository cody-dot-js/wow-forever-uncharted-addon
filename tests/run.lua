-- Runs all tests. From the repository root: luajit tests/run.lua
-- Each test file gets a fresh environment and returns nothing; a failed
-- check raises an error with the name of the case.

local files = { "tests/core_test.lua", "tests/data_test.lua", "tests/addon_test.lua" }
local failed = 0
for _, file in ipairs(files) do
  local chunk = assert(loadfile(file))
  local ok, message = xpcall(chunk, debug.traceback)
  if ok then
    print("ok    " .. file)
  else
    failed = failed + 1
    print("FAIL  " .. file .. "\n" .. message)
  end
end
os.exit(failed == 0 and 0 or 1)
