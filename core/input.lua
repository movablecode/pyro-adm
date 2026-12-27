-- core/input.lua — Profile-aware cursor modes (verb / smart2 / smart1 / sentence) & hit-testing

local conditions = require("core.conditions")
local inventory_mod = require("core.inventory")
local runtime = require("core.runtime")
local scene_mod = require("core.scene")
local dialogue_mod = require("core.dialogue")

local M = {}

local function in_rect(x, y, r)
  if type(r) ~= "table" then return false end
  return x >= r.x and x <= (r.x + r.w) and y >= r.y and y <= (r.y + r.h)
end

function M.hit_test(st, x, y)
  if not st then return { kind = "floor" } end
  local hs_list = runtime.room_hotspots(st, st.room_id)
  for i = #hs_list, 1, -1 do
    local hs = hs_list[i]
    if in_rect(x, y, hs.rect) then
      return { kind = "hotspot", target = hs }
    end
  end
  local exits = runtime.room_exits(st, st.room_id)
  for i = #exits, 1, -1 do
    local ex = exits[i]
    if in_rect(x, y, ex.door) then
      return { kind = "exit", target = ex }
    end
  end
  return { kind = "floor", x = x, y = y }
end

function M.resolve_verb(st, button, hit)
  local prof = st.profile or {}
  local cursor = prof.cursor or "verb"
  button = button or 1

  if cursor == "smart2" then
    if button == 2 then
      if hit.kind == "hotspot" and hit.target.verbs and hit.target.verbs.talk then
        return "talk"
      end
      return "look"
    end
    if hit.kind == "exit" then return "walk" end
    if hit.kind == "hotspot" then
      local v = hit.target.verbs or {}
      if v.use then return "use" end
      if v.hand then return "hand" end
      if v.talk then return "talk" end
      return "look"
    end
    return "walk"
  elseif cursor == "smart1" then
    if hit.kind == "exit" then return "walk" end
    if hit.kind == "hotspot" then
      local v = hit.target.verbs or {}
      if v.use then return "use" end
      if v.hand then return "hand" end
      if v.talk then return "talk" end
      return "look"
    end
    return "walk"
  elseif cursor == "sentence" then
    return st.selected_verb or (prof.verbs and prof.verbs[1] and prof.verbs[1].id) or "look"
  end

  -- Default: "verb" (Sierra)
  return st.selected_verb or "look"
end

function M.hover(st, x, y)
  local hit = M.hit_test(st, x, y)
  st.hover_target = nil
  if hit.kind == "hotspot" then
    local name = hit.target.name
    st.hover_target = {
      kind = "hotspot",
      id = hit.target.id,
      label = (st.profile and st.profile.tooltip_names) and runtime.text(st, name) or nil,
    }
  elseif hit.kind == "exit" then
    st.hover_target = {
      kind = "exit",
      id = hit.target.to,
      label = (st.profile and st.profile.tooltip_names) and tostring(hit.target.to) or nil,
    }
  end
  runtime.call_hook(st, "on_hover", hit)
  return hit
end

function M.handle_click(st, x, y, button)
  button = button or 1

  if st.mode == "scene" or scene_mod.is_active(st) then
    return scene_mod.advance(st)
  end

  if st.dialogue then
    return dialogue_mod.advance(st)
  end

  local hit = M.hit_test(st, x, y)
  local verb = M.resolve_verb(st, button, hit)

  if hit.kind == "exit" then
    local ex = hit.target
    if ex.locked then
      if type(ex.locked) == "string" then
        if not inventory_mod.has(st, ex.locked) then
          return false, "locked:" .. ex.locked
        end
      elseif type(ex.locked) == "table" then
        if not conditions.eval(ex.locked, st) then
          return false, "locked"
        end
      end
    end
    return runtime.goto_room(st, ex.to)
  elseif hit.kind == "hotspot" then
    return runtime.interact(st, hit.target.id, verb)
  end

  st.player_target = { x = x, y = y }
  return true, "walk"
end

function M.select_verb(st, verb_id)
  st.selected_verb = verb_id
  return true
end

return M
