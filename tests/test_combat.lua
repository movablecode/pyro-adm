-- tests/test_combat.lua — Tests for modules/combat.lua (turn-based win/lose/spell/flee/on_win)
-- Run: luajit tests/test_combat.lua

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

local combat = require("modules.combat")
local rpg = require("modules.rpg")

local function make_state(hp, enemy_atk)
  local st = {
    flags = {},
    inventory = {},
    pack = {
      data = {
        party = {
          members = {
            { id = "elvira", name = "엘비라", hp = hp, max_hp = 40, mp = 20, max_mp = 20, str = 12, dex = 10, def = 1, level = 1, xp = 0, spells = { "fireball" } },
          },
        },
        spells = {
          fireball = { mp = 4, dmg = { 6, 10 }, target = "one" },
        },
        encounters = {
          {
            id = "enc_skel",
            enemies = { { id = "skeleton", hp = 12, atk = enemy_atk, def = 0, xp = 12 } },
            on_win = { { action = "set_flag", flag = "won_skel", value = true } },
            on_lose = { { action = "set_flag", flag = "lost_skel", value = true } },
          },
        },
      },
    },
    _exec_actions = function(s, actions)
      for _, a in ipairs(actions or {}) do
        if a.action == "set_flag" then s.flags[a.flag] = (a.value == nil) and true or a.value end
      end
    end,
  }
  rpg.init(st)
  return st
end

-- 1. Victory via attack + on_win + XP
local st_win = make_state(40, 2)
check("combat.start succeeds", combat.start(st_win, "enc_skel", { seed = 7 }) == true and combat.is_active(st_win))
local ok_a, res_a = combat.command(st_win, { type = "attack", actor = "elvira", target = 1 })
check("attack kills skeleton & wins", ok_a == true and res_a == "win", tostring(res_a))
check("on_win flag set", st_win.flags.won_skel == true)
check("xp granted & leveled up", rpg.get_member(st_win, "elvira").xp == 12 and rpg.get_member(st_win, "elvira").level >= 2)

-- 2. Spell cast then defeat via enemy turn
local st_lose = make_state(2, 10)
combat.start(st_lose, "enc_skel", { seed = 11 })
local ok_sp, res_sp = combat.command(st_lose, { type = "spell", actor = "elvira", spell = "fireball", target = 1 })
check("spell triggers enemy counterattack -> lose", ok_sp == true and res_sp == "lose", tostring(res_sp))
check("on_lose flag set", st_lose.flags.lost_skel == true)
check("party wiped", rpg.is_wiped(st_lose) == true)

-- 3. Flee command
local st_flee = make_state(40, 2)
combat.start(st_flee, "enc_skel", { seed = 3 })
local ok_f, res_f = combat.command(st_flee, { type = "flee", actor = "elvira" })
check("flee exits combat", ok_f == true and res_f == "fled" and not combat.is_active(st_flee))

print(string.format("ADV combat tests: %d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
