-- modules/save.lua — Pure-data snapshot save/load (zero coroutine serialization).

local M = {}

function M.snapshot(inst)
  local actors = {}
  for id, a in pairs(inst.actors) do
    actors[id] = {
      x = a.x,
      y = a.y,
      dir = a.dir,
      state = a.state,
    }
  end
  local flags = {}
  for k, v in pairs(inst.flags) do
    flags[k] = v
  end
  local inv = {}
  for i, item in ipairs(inst.inventory or {}) do
    inv[i] = item
  end
  return {
    version = 1,
    room_id = inst.room and inst.room.id or nil,
    actors = actors,
    flags = flags,
    inventory = inv,
  }
end

function M.restore(inst, snap)
  if type(snap) ~= "table" or not snap.room_id then
    return false, "invalid_snapshot"
  end
  if inst.rooms[snap.room_id] then
    inst:start_room(snap.room_id)
  end
  if snap.actors then
    for id, st in pairs(snap.actors) do
      local a = inst.actors[id]
      if a then
        a.x = st.x or a.x
        a.y = st.y or a.y
        a:set_state("idle", st.dir or a.dir)
        a.queue:clear()
      end
    end
  end
  inst.flags = {}
  if snap.flags then
    for k, v in pairs(snap.flags) do
      inst.flags[k] = v
    end
  end
  inst.inventory = {}
  if snap.inventory then
    for i, item in ipairs(snap.inventory) do
      inst.inventory[i] = item
    end
  end
  return true
end

return M
