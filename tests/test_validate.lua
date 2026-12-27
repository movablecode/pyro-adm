-- tests/test_validate.lua — Runs tools/validate.lua against packs/smoke
-- Contract: blueprint/pyro-adventure/04-data-spec.md §4.11
-- Run: luajit tests/test_validate.lua

package.path = "./?.lua;./?/init.lua;" .. package.path

local pass, fail, pending = 0, 0, 0
local function check(name, cond, detail)
  if cond then
    pass = pass + 1
  else
    fail = fail + 1
    io.stderr:write("FAIL: " .. name .. (detail and (" — " .. tostring(detail)) or "") .. "\n")
  end
end

local vf = io.open("tools/validate.lua", "rb")
local sf = io.open("packs/smoke/pack.lua", "rb")
if not vf or not sf then
  if vf then vf:close() end
  if sf then sf:close() end
  pending = pending + 1
  print("PENDING: tools/validate.lua or packs/smoke/pack.lua not yet ready")
  print(string.format("ADV validate tests: %d passed, %d failed, %d pending", pass, fail, pending))
  os.exit(0)
end
vf:close()
sf:close()

local rc = os.execute("luajit tools/validate.lua packs/smoke")
check("validate.lua passes on packs/smoke", rc == 0 or rc == true, "rc=" .. tostring(rc))

print(string.format("ADV validate tests: %d passed, %d failed, %d pending", pass, fail, pending))
os.exit(fail == 0 and 0 or 1)
