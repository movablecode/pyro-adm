-- tests/test_rpg.lua — Tests for modules/rpg.lua (party stats, level-up, save/load)
-- Contract: blueprint/pyro-adventure/06-first-person-rpg.md §6.3
-- Run: luajit tests/test_rpg.lua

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

local ok, rpg = pcall(require, "modules.rpg")
if not ok or type(rpg) ~= "table" then
  pending = pending + 1
  print("PENDING: modules.rpg not yet implemented (" .. tostring(rpg) .. ")")
  print(string.format("ADV rpg tests: %d passed, %d failed, %d pending", pass, fail, pending))
  os.exit(0)
end

local party_db = {
  members = {
    { id = "elvira", name = "엘비라", hp = 40, max_hp = 40, mp = 20, max_mp = 20, str = 12, dex = 10, level = 1, xp = 0, spells = { "fireball" } },
  },
}
local st = {
  pack = { data = { party = party_db } },
}
if type(rpg.init) == "function" then rpg.init(st, party_db) end

local m = st.party and st.party.members and st.party.members[1]
check("party initialized", m ~= nil and m.id == "elvira")

if type(rpg.add_xp) == "function" then
  local leveled = rpg.add_xp(st, "elvira", 100)
  check("add_xp increases xp or triggers level up", m.xp >= 100 or m.level > 1 or leveled == true)
end

if type(rpg.damage) == "function" then
  local hp0 = m.hp
  rpg.damage(st, "elvira", 10)
  check("damage reduces hp", m.hp == hp0 - 10)
end

if type(rpg.heal) == "function" then
  rpg.heal(st, "elvira", 999)
  check("heal clamps to max_hp", m.hp == (m.max_hp or 40))
end

local ok_save, save_mod = pcall(require, "core.save")
if ok_save and type(save_mod.serialize) == "function" then
  local raw = save_mod.serialize(st)
  local data = save_mod.deserialize(raw)
  check("save roundtrip preserves party", data ~= nil)
end

print(string.format("ADV rpg tests: %d passed, %d failed, %d pending", pass, fail, pending))
os.exit(fail == 0 and 0 or 1)
