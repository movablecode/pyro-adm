-- tests/test_audit.lua — Runs tools/audit.lua on packs/smoke
-- Run: luajit tests/test_audit.lua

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

local af = io.open("tools/audit.lua", "rb")
if not af then
  pending = pending + 1
  print("PENDING: tools/audit.lua not yet implemented")
  print(string.format("ADV audit tests: %d passed, %d failed, %d pending", pass, fail, pending))
  os.exit(0)
end
af:close()

local rc = os.execute("luajit tools/audit.lua packs/smoke")
check("audit.lua runs cleanly on packs/smoke", rc == 0 or rc == true, "rc=" .. tostring(rc))

print(string.format("ADV audit tests: %d passed, %d failed, %d pending", pass, fail, pending))
os.exit(fail == 0 and 0 or 1)
