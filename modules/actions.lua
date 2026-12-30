-- modules/actions.lua — Core ADM action constructors executed through ActionQueue.

local actor_mod = require("modules.actor")
local world = require("modules.world")

local M = {}

function M.walk(actor, tx, ty)
  return {
    kind = "walk",
    category = "body",
    waypoints = nil,
    start = function(self, ctx)
      local room = ctx.room
      local path = world.find_path(actor.x, actor.y, tx, ty, room, room and room.cell_size or 20)
      self.waypoints = path
      local final = path[#path] or { x = tx, y = ty }
      self.tx, self.ty = final.x, final.y
      if #path == 0 then
        actor:set_state("idle")
        return "done"
      end
      local wp = path[1]
      local dx, dy = wp.x - actor.x, wp.y - actor.y
      if #path == 1 and dx * dx + dy * dy <= 4 then
        actor.x, actor.y = wp.x, wp.y
        self.waypoints = nil
        actor:set_state("idle")
        return "done"
      end
      actor:set_state("walk", actor_mod.dir_from_delta(dx, dy, actor.dir))
      if ctx.dbg then
        ctx.dbg:info(string.format("[action] %s walk -> (%d,%d) [%d wp]", actor.id, math.floor(final.x), math.floor(final.y), #path))
      end
      return "running"
    end,
    update = function(self, dt)
      if not self.waypoints or #self.waypoints == 0 then
        actor:set_state("idle")
        return "done"
      end
      local wp = self.waypoints[1]
      local dx, dy = wp.x - actor.x, wp.y - actor.y
      local dist = math.sqrt(dx * dx + dy * dy)
      local step = actor.speed * dt
      if dist <= step or dist <= 2 then
        actor.x, actor.y = wp.x, wp.y
        table.remove(self.waypoints, 1)
        if #self.waypoints == 0 then
          self.waypoints = nil
          local stop_dir = actor_mod.snap_idle_dir(actor_mod.dir_from_delta(dx, dy, actor.dir))
          actor:set_state("idle", stop_dir)
          return "done"
        end
        local nxt = self.waypoints[1]
        actor:set_state("walk", actor_mod.dir_from_delta(nxt.x - actor.x, nxt.y - actor.y, actor.dir))
        return "running"
      end
      local nx, ny = dx / dist, dy / dist
      actor.x = actor.x + nx * step
      actor.y = actor.y + ny * step
      actor:set_state("walk", actor_mod.dir_from_delta(dx, dy, actor.dir))
      return "running"
    end,
    cancel = function(self)
      self.waypoints = nil
      actor:set_state("idle", actor_mod.snap_idle_dir(actor.dir))
    end,
  }
end

function M.face(actor, dir_or_target)
  return {
    kind = "face",
    category = "body",
    start = function(self, ctx)
      if type(dir_or_target) == "string" then
        if ctx.actors and ctx.actors[dir_or_target] then
          local t = ctx.actors[dir_or_target]
          actor:set_state(actor.state, actor_mod.dir_from_delta(t.x - actor.x, t.y - actor.y, actor.dir))
        else
          actor:set_state(actor.state, dir_or_target)
        end
      end
      return "done"
    end,
  }
end

function M.wait(seconds)
  return {
    kind = "wait",
    category = "body",
    duration = seconds or 0.5,
    update = function(self, dt)
      self.elapsed = (self.elapsed or 0)
      if self.elapsed >= self.duration then
        return "done"
      end
      return "running"
    end,
  }
end

function M.run_script(script_id, kind_label)
  return {
    kind = kind_label or "talk",
    category = "mouth",
    start = function(self, ctx)
      self.finished = false
      local ok = ctx.dialog:play(script_id, function()
        self.finished = true
      end)
      if not ok then
        return "done"
      end
      return "running"
    end,
    update = function(self)
      if self.finished then
        return "done"
      end
      return "running"
    end,
    cancel = function(self, ctx)
      if ctx and ctx.dialog and ctx.dialog.active then
        ctx.dialog:finish()
      end
    end,
  }
end

function M.look(script_id) return M.run_script(script_id, "look") end
function M.talk(script_id) return M.run_script(script_id, "talk") end
function M.use(script_id)  return M.run_script(script_id, "use")  end

return M
