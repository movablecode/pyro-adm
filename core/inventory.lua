-- core/inventory.lua — Profile-aware inventory slots/bar and item combining

local M = {}

local function inv_slots_limit(st)
  local prof = st and st.profile
  if prof and prof.inventory and type(prof.inventory.slots) == "number" then
    return prof.inventory.slots
  end
  return 0 -- 0 means unlimited
end

local function ensure(st)
  st.inventory = st.inventory or {}
  return st.inventory
end

function M.has(st, item_id)
  if not st or not st.inventory or not item_id then return false end
  for _, id in ipairs(st.inventory) do
    if id == item_id then return true end
  end
  return false
end

function M.list(st)
  if not st or not st.inventory then return {} end
  local out = {}
  local items_db = (st.pack and st.pack.data and st.pack.data.items) or {}
  for i, id in ipairs(st.inventory) do
    local def = items_db[id]
    out[i] = { id = id, def = def }
  end
  return out
end

function M.can_carry(st)
  local inv = ensure(st)
  local limit = inv_slots_limit(st)
  if limit == 0 then return true end
  return #inv < limit
end

function M.add(st, item_id)
  if not st or not item_id or item_id == "" then
    return false, "invalid item_id"
  end
  local inv = ensure(st)
  if M.has(st, item_id) then
    return true, "already_owned"
  end
  local limit = inv_slots_limit(st)
  if limit > 0 and #inv >= limit then
    return false, "inventory_full"
  end
  inv[#inv + 1] = item_id
  return true
end

function M.remove(st, item_id)
  if not st or not st.inventory then return false end
  for i, id in ipairs(st.inventory) do
    if id == item_id then
      table.remove(st.inventory, i)
      return true
    end
  end
  return false
end

local function find_combine_rule(items_db, a, b)
  local da = items_db[a]
  if da and type(da.combine) == "table" then
    if da.combine.with == b and da.combine.result then
      return da.combine.result
    end
    for _, rule in ipairs(da.combine) do
      if type(rule) == "table" and rule.with == b and rule.result then
        return rule.result
      end
    end
  end
  return nil
end

function M.combine(st, item_a, item_b)
  if not st or not item_a or not item_b or item_a == item_b then
    return false, "invalid_pair"
  end
  if not M.has(st, item_a) or not M.has(st, item_b) then
    return false, "missing_item"
  end
  local items_db = (st.pack and st.pack.data and st.pack.data.items) or {}
  local result = find_combine_rule(items_db, item_a, item_b)
    or find_combine_rule(items_db, item_b, item_a)
  if not result then
    return false, "no_combination"
  end
  M.remove(st, item_a)
  M.remove(st, item_b)
  M.add(st, result)
  return true, result
end

return M
