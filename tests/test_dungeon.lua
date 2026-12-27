-- tests/test_dungeon.lua — Tests for modules/dungeon.lua (grid move, walls, locks)
-- Run: luajit tests/test_dungeon.lua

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

local dg = require("modules.dungeon")

local dungeon_db = {
  grid = { w = 4, h = 4 },
  start_cell = 1,
  start_facing = "e",
  cells = {
    [1] = { x = 0, y = 0, image = "assets/ill/c1.webp", walls = { n = true, e = false, s = true, w = true }, exits = { e = { cell = 2 } } },
    [2] = { x = 1, y = 0, image = "assets/ill/c2.webp", walls = { n = true, e = false, s = true, w = false }, exits = { w = { cell = 1 }, e = { cell = 3, locked = "key_iron" } } },
    [3] = { x = 2, y = 0, image = "assets/ill/c3.webp", walls = { n = true, e = true, s = true, w = false }, exits = { w = { cell = 2 } } },
  },
}
local st = {
  inventory = {},
  flags = {},
  pack = { data = { dungeon = dungeon_db } },
}

check("dungeon.init succeeds", dg.init(st) == true and st.pos.cell == 1 and st.pos.facing == "e")

-- Turn left -> north -> blocked by wall
dg.turn_left(st)
check("turn_left from e -> n", st.pos.facing == "n", tostring(st.pos.facing))
local ok_w, err_w = dg.move(st, "forward")
check("north wall blocks move", ok_w == false and err_w == "wall", tostring(err_w))

-- Turn right -> east -> open move 1 -> 2
dg.turn_right(st)
check("turn_right from n -> e", st.pos.facing == "e", tostring(st.pos.facing))
local ok_m = dg.move(st, "forward")
check("move east 1 -> 2 succeeds", ok_m == true and st.pos.cell == 2, tostring(st.pos.cell))
check("visited_count is 2", dg.visited_count(st) == 2)

-- Locked door 2 -> 3 blocks without key
local ok_l, err_l = dg.move(st, "forward")
check("locked door blocks without key_iron", ok_l == false and err_l == "locked:key_iron", tostring(err_l))

-- Unlock with key_iron
st.inventory = { "key_iron" }
local ok_u = dg.move(st, "forward")
check("locked door opens with key_iron", ok_u == true and st.pos.cell == 3, tostring(st.pos.cell))
check("visited_count is 3", dg.visited_count(st) == 3)

-- Backward move 3 -> 2
local ok_b = dg.move(st, "backward")
check("move backward 3 -> 2 succeeds", ok_b == true and st.pos.cell == 2, tostring(st.pos.cell))

print(string.format("ADV dungeon tests: %d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
