-- modules/rpg.lua — Party stats, HP/MP, XP/leveling, equipment module (06-first-person-rpg.md)

local M = {}

local function deep_copy(t)
  if type(t) ~= "table" then return t end
  local out = {}
  for k, v in pairs(t) do
    out[k] = deep_copy(v)
  end
  return out
end

function M.init(st)
  local pdata = st and st.pack and st.pack.data and st.pack.data.party
  if not pdata or not pdata.members then
    st.party = { members = {} }
    return false, "no_party_data"
  end
  local members = {}
  for i, m in ipairs(pdata.members) do
    local c = deep_copy(m)
    c.max_hp = c.max_hp or c.hp or 10
    c.hp = c.hp or c.max_hp
    c.max_mp = c.max_mp or c.mp or 0
    c.mp = c.mp or c.max_mp
    c.str = c.str or 5
    c.dex = c.dex or 5
    c.def = c.def or 0
    c.level = c.level or 1
    c.xp = c.xp or 0
    c.spells = c.spells or {}
    c.equipment = c.equipment or {}
    members[i] = c
  end
  st.party = { members = members }
  return true
end

function M.party(st)
  return (st and st.party and st.party.members) or {}
end

function M.get_member(st, id)
  local list = M.party(st)
  if not id then return list[1] end
  for _, m in ipairs(list) do
    if m.id == id then return m end
  end
  return nil
end

function M.damage(st, id, amt)
  local m = M.get_member(st, id)
  if not m then return false, "unknown_member" end
  amt = math.max(0, math.floor(tonumber(amt) or 0))
  m.hp = math.max(0, m.hp - amt)
  return true, m.hp
end

function M.heal(st, id, amt)
  local m = M.get_member(st, id)
  if not m then return false, "unknown_member" end
  amt = math.max(0, math.floor(tonumber(amt) or 0))
  m.hp = math.min(m.max_hp, m.hp + amt)
  return true, m.hp
end

function M.spend_mp(st, id, amt)
  local m = M.get_member(st, id)
  if not m then return false, "unknown_member" end
  amt = math.max(0, math.floor(tonumber(amt) or 0))
  if m.mp < amt then return false, "not_enough_mp" end
  m.mp = m.mp - amt
  return true, m.mp
end

function M.add_xp(st, id, xp)
  local m = M.get_member(st, id)
  if not m then return false, "unknown_member" end
  xp = math.max(0, math.floor(tonumber(xp) or 0))
  m.xp = (m.xp or 0) + xp

  local prog = (st.pack and st.pack.data and st.pack.data.progression) or {}
  local thresholds = prog.thresholds or { [1] = 0, [2] = 10, [3] = 25, [4] = 50, [5] = 100 }
  local growth = prog.growth or { max_hp = 5, max_mp = 2, str = 1, dex = 1, def = 1 }

  local leveled = false
  while true do
    local next_lvl = m.level + 1
    local req = thresholds[next_lvl]
    if req and m.xp >= req then
      m.level = next_lvl
      m.max_hp = m.max_hp + (growth.max_hp or 0)
      m.hp = m.max_hp
      m.max_mp = m.max_mp + (growth.max_mp or 0)
      m.mp = m.max_mp
      m.str = m.str + (growth.str or 0)
      m.dex = m.dex + (growth.dex or 0)
      m.def = m.def + (growth.def or 0)
      leveled = true
    else
      break
    end
  end
  return leveled, m.level
end

function M.equip(st, id, slot, item_id)
  local m = M.get_member(st, id)
  if not m then return false, "unknown_member" end
  if not slot then return false, "missing_slot" end
  m.equipment = m.equipment or {}
  m.equipment[slot] = item_id
  return true
end

function M.is_wiped(st)
  local list = M.party(st)
  if #list == 0 then return false end
  for _, m in ipairs(list) do
    if m.hp > 0 then return false end
  end
  return true
end

return M
