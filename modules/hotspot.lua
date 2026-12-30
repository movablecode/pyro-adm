-- modules/hotspot.lua — Pixel-coordinate hit-testing for hotspots and actors.
-- Single source of truth shared between ADM runtime and ADMEX authoring tools.

local world = require("modules.world")

local M = {}

function M.point_in_rect(px, py, rect)
  if not rect then return false end
  local x, y, w, h = rect.x or 0, rect.y or 0, rect.w or 0, rect.h or 0
  return px >= x and px < x + w and py >= y and py < y + h
end

function M.hit_actor(px, py, actors, room, exclude_id)
  local best, best_y = nil, -math.huge
  for _, a in pairs(actors) do
    if a.id ~= exclude_id then
      local s = world.depth_scale(a.y, room and room.scale)
      local l, t, w, h = a:bounds(s)
      if px >= l and px < l + w and py >= t and py < t + h then
        if a.y > best_y then
          best = a
          best_y = a.y
        end
      end
    end
  end
  return best
end

function M.hit_hotspot(px, py, room)
  if not room or not room.hotspots then return nil end
  for i = #room.hotspots, 1, -1 do
    local hs = room.hotspots[i]
    if hs.enabled ~= false and M.point_in_rect(px, py, hs.rect) then
      return hs
    end
  end
  return nil
end

--- Unified hit test priority: actors (front-most) > hotspots > floor.
function M.pick(px, py, room, actors, player_id)
  local act = M.hit_actor(px, py, actors, room, player_id)
  if act then
    return { kind = "actor", id = act.id, target = act }
  end
  local hs = M.hit_hotspot(px, py, room)
  if hs then
    return { kind = "hotspot", id = hs.id, target = hs }
  end
  return { kind = "floor", id = nil, target = nil }
end

return M
