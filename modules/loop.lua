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
    fixed_dt = opts.fixed_dt or (1 / 60),
    max_accum = opts.max_accum or 0.25,
    accum = 0,
    last_ticks = 0,
    dropped_time = 0,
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

  function loop:reset_clock()
    self.accum = 0
    self.last_ticks = 0
  end

  local function run_one_tick(self, dt)
    self.last_dt = dt
    self.time = self.time + dt
    self.tick = self.tick + 1

    for _, slot in ipairs(SLOTS) do
      if slot == "render" then
        -- render runs once after the fixed-tick catch-up loop, never inside it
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
  end

  -- Deterministic step execution: advance exactly `count` fixed ticks (used by the "step" loop).
  function loop:step_ticks(count)
    local n = math.floor(tonumber(count) or 1)
    if n < 0 then n = 0 end
    local dt = self.fixed_dt
    for _ = 1, n do
      run_one_tick(self, dt)
    end
    self.last_ticks = n
    return n * dt
  end

  function loop:step(raw_dt, do_render)
    local frame_dt = tonumber(raw_dt) or 0
    if frame_dt < 0 then frame_dt = 0 end

    self.accum = self.accum + frame_dt
    if self.accum > self.max_accum then
      self.dropped_time = self.dropped_time + (self.accum - self.max_accum)
      self.accum = self.max_accum
    end

    local dt = self.fixed_dt
    local ticks = 0
    -- Step when at least half a tick is due and let accum go negative. Truncating
    -- at a full tick made frames alternate between 0 and 2 ticks whenever the
    -- screen interval wobbled around 1/60 s.
    while self.accum >= dt * 0.5 do
      self.accum = self.accum - dt
      ticks = ticks + 1
      run_one_tick(self, dt)
    end

    self.last_ticks = ticks

    if do_render ~= false then
      local rfn = self.handlers.render
      if rfn then
        rfn(frame_dt)
      end
    end
    return ticks * dt
  end

  return loop
end

return M
