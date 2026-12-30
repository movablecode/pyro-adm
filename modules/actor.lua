-- modules/actor.lua — Character entity & 4-direction (L/R/UP/DOWN) state machine.
-- Supports both full 12-clip motion sets (M_WALK_*/M_TALK_*/M_IDLE_*) and
-- single static sprite fallback (for dummy games / early prototyping).

local ActionQueue = require("modules.action_queue")

local M = {}

local DIRS = { L = true, R = true, UP = true, DOWN = true }

function M.dir_from_delta(dx, dy, fallback)
  if math.abs(dx) < 1e-3 and math.abs(dy) < 1e-3 then
    return fallback or "DOWN"
  end
  if math.abs(dx) >= math.abs(dy) then
    return dx < 0 and "L" or "R"
  end
  return dy < 0 and "UP" or "DOWN"
end

function M.clip_id(state, dir)
  local s = (state or "idle"):upper()
  local d = DIRS[dir] and dir or "DOWN"
  return "M_" .. s .. "_" .. d
end

function M.new(def)
  assert(type(def) == "table" and def.id, "actor definition requires id")
  local a = {
    id = def.id,
    name = def.name or def.id,
    x = def.x or 0,
    y = def.y or 0,
    dir = DIRS[def.dir] and def.dir or "DOWN",
    state = "idle",         -- idle | walk | talk | oneshot
    speed = def.speed or 240,
    reach = def.reach or 90,
    anchor_x = def.anchor_x or 0.5,
    anchor_y = def.anchor_y or 1.0,
    w = def.w or 80,
    h = def.h or 160,
    sprite = def.sprite,    -- static fallback image path
    sprites = def.sprites,  -- optional 4-direction static map { L, R, UP, DOWN }
    motions = def.motions or {},
    active_clip = nil,
    anim_time = 0,
    frame_index = 1,
    color = def.color or 0x3A86FF,
    queue = ActionQueue.new(),
  }

  function a:resolve_motion(state, dir)
    local d = DIRS[dir] and dir or self.dir
    local cid = M.clip_id(state or self.state, d)
    if self.motions[cid] then
      return cid, self.motions[cid]
    end
    -- Fallback chain: same state DOWN -> 4-dir static sprites -> single static sprite
    local down = M.clip_id(state or self.state, "DOWN")
    if self.motions[down] then
      return down, self.motions[down]
    end
    if self.sprites then
      local sp = self.sprites[d] or self.sprites.DOWN
      if sp then
        return cid, { path = sp, frames = 1, fps = 1, loop = true }
      end
    end
    return cid, { path = self.sprite, frames = 1, fps = 1, loop = true }
  end

  function a:set_state(state, dir)
    local new_state = state or self.state
    local new_dir = (dir and DIRS[dir]) and dir or self.dir
    local changed = (new_state ~= self.state) or (new_dir ~= self.dir)
    self.state = new_state
    self.dir = new_dir
    if changed or not self.active_clip then
      local cid = self:resolve_motion(self.state, self.dir)
      self.active_clip = cid
      self.anim_time = 0
      self.frame_index = 1
    end
  end

  function a:update_anim(dt)
    local cid, m = self:resolve_motion(self.state, self.dir)
    self.active_clip = cid
    local frames = math.max(1, m.frames or 1)
    local fps = math.max(1, m.fps or 12)
    if frames == 1 then
      self.frame_index = 1
      return
    end
    self.anim_time = self.anim_time + dt
    local raw_idx = math.floor(self.anim_time * fps)
    if m.loop ~= false then
      self.frame_index = (raw_idx % frames) + 1
    elseif raw_idx >= frames then
      -- FLF linkage: transition to m.link_to when non-loop clip finishes
      if m.link_to and self.motions[m.link_to] then
        local st, d = m.link_to:match("^M_([A-Z]+)_([A-Z]+)$")
        if st and d then
          self:set_state(st:lower(), d)
          return
        end
      end
      self.frame_index = frames
      self:set_state("idle", self.dir)
    else
      self.frame_index = raw_idx + 1
    end
  end

  function a:bounds(scale)
    scale = scale or 1.0
    local sw = self.w * scale
    local sh = self.h * scale
    local left = self.x - sw * self.anchor_x
    local top = self.y - sh * self.anchor_y
    return left, top, sw, sh
  end

  a:set_state("idle", a.dir)
  return a
end

return M
