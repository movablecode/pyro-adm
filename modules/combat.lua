-- modules/combat.lua — Data-driven turn-based combat module (06-first-person-rpg.md)

local rpg = require("modules.rpg")
local inventory_mod = require("core.inventory")

local M = {}

local function deep_copy(t)
  if type(t) ~= "table" then return t end
  local out = {}
  for k, v in pairs(t) do
    out[k] = deep_copy(v)
  end
  return out
end

-- Simple deterministic LCG for seeded combat tests
local function next_rand(c, lo, hi)
  if hi <= lo then return lo end
  c.rng = (c.rng * 1103515245 + 12345) % 2147483648
  return lo + (c.rng % (hi - lo + 1))
end

local function find_encounter(st, enc_id)
  local list = (st.pack and st.pack.data and st.pack.data.encounters) or {}
  for _, enc in ipairs(list) do
    if enc.id == enc_id then return enc end
  end
  return nil
end

local function exec_list(st, actions)
  if actions and st._exec_actions then
    st._exec_actions(st, actions)
  end
end

function M.is_active(st)
  return st ~= nil and st.combat ~= nil and st.combat.status == "ongoing"
end

function M.current(st)
  return st and st.combat or nil
end

function M.start(st, enc_id, opts)
  opts = opts or {}
  local enc = find_encounter(st, enc_id)
  if not enc then return false, "unknown_encounter:" .. tostring(enc_id) end

  local enemies = {}
  for i, e in ipairs(enc.enemies or {}) do
    local ec = deep_copy(e)
    ec.max_hp = ec.max_hp or ec.hp or 10
    ec.hp = ec.hp or ec.max_hp
    ec.atk = ec.atk or 3
    ec.def = ec.def or 0
    ec.xp = ec.xp or 5
    enemies[i] = ec
  end

  st.combat = {
    encounter_id = enc.id,
    enemies = enemies,
    turn = 1,
    status = "ongoing",
    rng = tonumber(opts.seed) or 42,
    on_win = enc.on_win,
    on_lose = enc.on_lose,
    log = {},
    prev_mode = st.mode or "room",
  }
  st.mode = "combat"
  return true
end

local function first_alive_enemy(c)
  for i, e in ipairs(c.enemies) do
    if e.hp > 0 then return i, e end
  end
  return nil, nil
end

local function all_enemies_dead(c)
  return first_alive_enemy(c) == nil
end

local function enemy_turn(st, c)
  local party = rpg.party(st)
  for _, e in ipairs(c.enemies) do
    if e.hp > 0 then
      local target = nil
      for _, m in ipairs(party) do
        if m.hp > 0 then target = m; break end
      end
      if not target then break end
      local raw_dmg = math.max(1, (e.atk or 1) - (target.def or 0))
      rpg.damage(st, target.id, raw_dmg)
      c.log[#c.log + 1] = { actor = e.id, action = "attack", target = target.id, dmg = raw_dmg }
    end
  end
end

local function finish_combat(st, c, status)
  c.status = status
  local prev = c.prev_mode or "room"
  st.mode = prev
  if status == "win" then
    local total_xp = 0
    for _, e in ipairs(c.enemies) do total_xp = total_xp + (e.xp or 0) end
    for _, m in ipairs(rpg.party(st)) do
      if m.hp > 0 and total_xp > 0 then
        rpg.add_xp(st, m.id, total_xp)
      end
    end
    exec_list(st, c.on_win)
  elseif status == "lose" then
    exec_list(st, c.on_lose)
  end
end

function M.command(st, cmd)
  local c = st and st.combat
  if not c or c.status ~= "ongoing" then
    return false, "no_active_combat"
  end
  if type(cmd) ~= "table" or not cmd.type then
    return false, "invalid_command"
  end

  local actor = rpg.get_member(st, cmd.actor)
  if not actor then return false, "unknown_actor" end
  if actor.hp <= 0 then return false, "actor_down" end

  local t_idx = cmd.target
  local target = t_idx and c.enemies[t_idx] or nil
  if not target or target.hp <= 0 then
    t_idx, target = first_alive_enemy(c)
  end

  if cmd.type == "attack" then
    if not target then return false, "no_target" end
    local dmg = math.max(1, (actor.str or 5) - (target.def or 0))
    target.hp = math.max(0, target.hp - dmg)
    c.log[#c.log + 1] = { actor = actor.id, action = "attack", target = target.id, dmg = dmg }
  elseif cmd.type == "spell" then
    local spells = (st.pack and st.pack.data and st.pack.data.spells) or {}
    local sp = spells[cmd.spell]
    if not sp then return false, "unknown_spell:" .. tostring(cmd.spell) end
    local ok, err = rpg.spend_mp(st, actor.id, sp.mp or 0)
    if not ok then return false, err end
    local lo, hi = 1, 1
    if type(sp.dmg) == "table" then
      lo, hi = sp.dmg[1] or 1, sp.dmg[2] or sp.dmg[1] or 1
    elseif type(sp.dmg) == "number" then
      lo, hi = sp.dmg, sp.dmg
    end
    local dmg = next_rand(c, lo, hi)
    if not target then return false, "no_target" end
    target.hp = math.max(0, target.hp - dmg)
    c.log[#c.log + 1] = { actor = actor.id, action = "spell", spell = cmd.spell, target = target.id, dmg = dmg }
  elseif cmd.type == "item" then
    if not cmd.item or not inventory_mod.has(st, cmd.item) then
      return false, "missing_item"
    end
    inventory_mod.remove(st, cmd.item)
    rpg.heal(st, actor.id, cmd.heal or 10)
    c.log[#c.log + 1] = { actor = actor.id, action = "item", item = cmd.item }
  elseif cmd.type == "flee" then
    c.log[#c.log + 1] = { actor = actor.id, action = "flee" }
    finish_combat(st, c, "fled")
    return true, "fled"
  else
    return false, "unknown_command_type:" .. tostring(cmd.type)
  end

  if all_enemies_dead(c) then
    finish_combat(st, c, "win")
    return true, "win"
  end

  enemy_turn(st, c)
  if rpg.is_wiped(st) then
    finish_combat(st, c, "lose")
    return true, "lose"
  end

  c.turn = c.turn + 1
  return true, "ongoing"
end

return M
