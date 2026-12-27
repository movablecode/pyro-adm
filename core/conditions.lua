-- core/conditions.lua — Declarative condition DSL evaluator (Lua 5.1 / LuaJIT)
-- Supported keys:
--   flag = "name" | { "a", "b" }
--   not_flag = "name" | { "a", "b" }
--   item = "id"
--   not_item = "id"
--   seen_topic = "topic_id"
--   not_seen_topic = "topic_id"
--   var = { name = "trust", gte = 1, lte = 5, eq = 2, gt = 0, lt = 10, neq = 0 }
--   clock = { day = 1, hour_gte = 19, hour_lte = 23, minute_gte = 0, minute_lte = 59 }
--   any = { cond1, cond2, ... }
--   all = { cond1, cond2, ... }
--   ["not"] = cond

local M = {}

local function has_item(st, item_id)
  if not st or not st.inventory then return false end
  if st.inventory[item_id] == true then return true end
  for _, v in ipairs(st.inventory) do
    if v == item_id then return true end
    if type(v) == "table" and v.id == item_id then return true end
  end
  return false
end

local function check_flag_set(flags, spec)
  if type(spec) == "table" then
    for _, name in ipairs(spec) do
      if not flags[name] then return false end
    end
    return true
  end
  return not not flags[spec]
end

local function eval_var(spec, vars)
  if type(spec) ~= "table" or not spec.name then return false end
  local v = vars[spec.name]
  if v == nil then v = 0 end
  if spec.eq ~= nil and v ~= spec.eq then return false end
  if spec.neq ~= nil and v == spec.neq then return false end
  if spec.gte ~= nil and v < spec.gte then return false end
  if spec.lte ~= nil and v > spec.lte then return false end
  if spec.gt ~= nil and v <= spec.gt then return false end
  if spec.lt ~= nil and v >= spec.lt then return false end
  return true
end

local function eval_clock(spec, clock)
  if type(spec) ~= "table" or type(clock) ~= "table" then return false end
  local day = clock.day or 1
  local hour = clock.hour or 0
  local minute = clock.minute or 0
  if spec.day ~= nil and day ~= spec.day then return false end
  if spec.day_gte ~= nil and day < spec.day_gte then return false end
  if spec.day_lte ~= nil and day > spec.day_lte then return false end
  if spec.hour_gte ~= nil and hour < spec.hour_gte then return false end
  if spec.hour_lte ~= nil and hour > spec.hour_lte then return false end
  if spec.minute_gte ~= nil and minute < spec.minute_gte then return false end
  if spec.minute_lte ~= nil and minute > spec.minute_lte then return false end
  return true
end

function M.eval(cond, st)
  if cond == nil then return true end
  if type(cond) == "boolean" then return cond end
  if type(cond) ~= "table" then return false end

  local flags = (st and st.flags) or {}
  local vars = (st and st.vars) or {}
  local seen = (st and st.seen_topics) or {}
  local clock = (st and st.clock) or { day = 1, hour = 0, minute = 0 }

  if cond.flag ~= nil and not check_flag_set(flags, cond.flag) then
    return false
  end
  if cond.not_flag ~= nil and check_flag_set(flags, cond.not_flag) then
    return false
  end
  if cond.item ~= nil and not has_item(st, cond.item) then
    return false
  end
  if cond.not_item ~= nil and has_item(st, cond.not_item) then
    return false
  end
  if cond.seen_topic ~= nil and not seen[cond.seen_topic] then
    return false
  end
  if cond.not_seen_topic ~= nil and seen[cond.not_seen_topic] then
    return false
  end
  if cond.var ~= nil and not eval_var(cond.var, vars) then
    return false
  end
  if cond.clock ~= nil and not eval_clock(cond.clock, clock) then
    return false
  end
  if cond.all ~= nil then
    if type(cond.all) ~= "table" then return false end
    for _, sub in ipairs(cond.all) do
      if not M.eval(sub, st) then return false end
    end
  end
  if cond.any ~= nil then
    if type(cond.any) ~= "table" then return false end
    local ok = false
    for _, sub in ipairs(cond.any) do
      if M.eval(sub, st) then
        ok = true
        break
      end
    end
    if not ok then return false end
  end
  if cond["not"] ~= nil then
    if M.eval(cond["not"], st) then return false end
  end

  return true
end

return M
