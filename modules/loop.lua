-- modules/loop.lua — SCUMM-style engine-owned 9-slot scheduler with dt clamp
-- and room-transition input blocking (KQ5 CD rule).

local M = {}

local SLOTS = {
  "input",
  "timers",
  "scripts",
  "verbs",
  "walkActors",
  "camera",
  "object_states",
  "render",
  "sound",
}

M.SLOTS = SLOTS

function M.new(opts)
  opts = opts or {}
  local loop = {
    dt_clamp = opts.dt_clamp or 0.05,
    tick = 0,
    time = 0,
    transitioning = false,
    handlers = {},
    timers = {},
    next_timer_id = 1,
    last_dt = 0,
  }

  function loop:set_handler(slot, fn)
    self.handlers[slot] = fn
  end

  function loop:set_transitioning(flag)
    self.transitioning = not not flag
  end

  function loop:after(delay_sec, fn)
    local id = self.next_timer_id
    self.next_timer_id = id + 1
    self.timers[#self.timers + 1] = {
      id = id,
      due = self.time + (delay_sec or 0),
      fn = fn,
    }
    return id
  end

  function loop:clear_room_timers()
    self.timers = {}
  end

  function loop:step(raw_dt, do_render)
    local dt = tonumber(raw_dt) or 0
    if dt < 0 then dt = 0 end
    if dt > self.dt_clamp then dt = self.dt_clamp end
    self.last_dt = dt
    self.time = self.time + dt
    self.tick = self.tick + 1

    for _, slot in ipairs(SLOTS) do
      if slot == "render" and do_render == false then
        -- skip render slot during headless logic steps
      elseif (slot == "input" or slot == "verbs") and self.transitioning then
        -- KQ5 CD rule: block player input/verbs during room transitions
      elseif slot == "timers" then
        for i = #self.timers, 1, -1 do
          local t = self.timers[i]
          if self.time >= t.due then
            table.remove(self.timers, i)
            t.fn(dt)
          end
        end
        if self.handlers.timers then
          self.handlers.timers(dt)
        end
      else
        local fn = self.handlers[slot]
        if fn then
          fn(dt)
        end
      end
    end
    return dt
  end

  return loop
end

return M
