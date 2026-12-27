-- tests/test_inventory.lua — Tests for core/inventory.lua (slots, dedup, combine)
-- Run: luajit tests/test_inventory.lua

package.path = "./?.lua;./?/init.lua;" .. package.path

local pass, fail = 0, 0
local function check(name, cond, detail)
  if cond then
    pass = pass + 1
  else
    fail = fail + 1
    io.stderr:write("FAIL: " .. name .. (detail and (" — " .. tostring(detail)) or "") .. "\n")
  end
end

local inv = require("core.inventory")

local items_db = {
  key_study = { id = "key_study", name = "서재 열쇠", combine = { with = "oil_can", result = "oiled_key" } },
  oil_can = { id = "oil_can", name = "기름통" },
  oiled_key = { id = "oiled_key", name = "기름칠한 열쇠" },
}

local function make_state(slots)
  return {
    profile = { inventory = { slots = slots } },
    pack = { data = { items = items_db } },
    inventory = {},
  }
end

-- 1. Add, has, dedup, combine (Sierra 8-slot)
local st = make_state(8)
check("add key_study", inv.add(st, "key_study") == true)
check("has key_study", inv.has(st, "key_study") == true)
local ok_dup, reason = inv.add(st, "key_study")
check("duplicate returns already_owned", ok_dup == true and reason == "already_owned" and #inv.list(st) == 1)
check("add oil_can", inv.add(st, "oil_can") == true)

local ok_bad, err_bad = inv.combine(st, "key_study", "oiled_key")
check("combine missing item rejected", ok_bad == false and err_bad == "missing_item")

local ok_c, res = inv.combine(st, "key_study", "oil_can")
check("combine produces oiled_key", ok_c == true and res == "oiled_key")
check("combine adds result & removes sources", inv.has(st, "oiled_key") and not inv.has(st, "key_study") and not inv.has(st, "oil_can"))

-- 2. Finite slot cap (8)
local st8 = make_state(8)
for i = 1, 8 do
  check("add slot " .. i, inv.add(st8, "it_" .. i) == true)
end
check("can_carry is false at cap", inv.can_carry(st8) == false)
local ok9, err9 = inv.add(st8, "it_9")
check("rejects 9th item", ok9 == false and err9 == "inventory_full")
check("remove frees slot", inv.remove(st8, "it_1") == true and inv.can_carry(st8) == true)

-- 3. Unlimited slots (LucasArts slots=0)
local st_inf = make_state(0)
for i = 1, 12 do
  check("unlimited add " .. i, inv.add(st_inf, "u_" .. i) == true)
end
check("unlimited can_carry stays true", inv.can_carry(st_inf) == true)

print(string.format("ADV inventory tests: %d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
