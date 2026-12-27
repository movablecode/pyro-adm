-- tests/test_reload.lua — Tests runtime.reload() preserves game state
-- Run: luajit tests/test_reload.lua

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

local rt = require("core.runtime")
if type(rt.reload) ~= "function" then
  pending = pending + 1
  print("PENDING: runtime.reload() not yet implemented")
  print(string.format("ADV reload tests: %d passed, %d failed, %d pending", pass, fail, pending))
  os.exit(0)
end

local prof = require("core.profile").load("sierra")
local pack = rt.load_pack("packs/smoke", { profile = "sierra" })
local st = rt.new_state(pack, prof)
st.flags.keep_me = true
st.vars.score = 42
st.inventory = { "brass_key" }
local prev_room = st.room_id

local ok_r, err_r = rt.reload(st)
check("runtime.reload succeeds", ok_r == true, tostring(err_r))
check("reload preserves room_id", st.room_id == prev_room)
check("reload preserves flags", st.flags.keep_me == true)
check("reload preserves vars", st.vars.score == 42)
check("reload preserves inventory", st.inventory[1] == "brass_key")

print(string.format("ADV reload tests: %d passed, %d failed, %d pending", pass, fail, pending))
os.exit(fail == 0 and 0 or 1)
