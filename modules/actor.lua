-- modules/actor.lua — Character entity & 8-direction (5 canonical + 3 flip) state machine.
-- Follows sprite spec v0.2 (23-sprite-spec-v0.2.md):
--   canonical (generated): front, front_left, left, back_left, back
--   derived (flip_x):      front_right = flip(front_left), right = flip(left), back_right = flip(back_left)
-- Legacy 4-direction aliases (L/R/UP/DOWN) map transparently for backward compatibility.

local ActionQueue = require("modules.action_queue")

local M = {}

local atan2 = math.atan2 or math.atan

local DIRS = {
  front = true,
  front_left = true,
  left = true,
  back_left = true,
  back = true,
  back_right = true,
  right = true,
  front_right = true,
}

local CANONICAL_DIRS = {
  front = true,
  front_left = true,
  left = true,
  back_left = true,
  back = true,
}

local FLIP_SOURCE = {
  front_right = "front_left",
  right = "left",
  back_right = "back_left",
}

local FLIP_GIVES = {
  front_left = "front_right",
  left = "right",
  back_left = "back_right",
}

local LEGACY_DIRS = {
  L = "left",
  R = "right",
  UP = "back",
  DOWN = "front",
}

local LEGACY_KEY_FOR_DIR = {
  left = "L",
  right = "R",
  back = "UP",
  front = "DOWN",
}

M.DIRS = DIRS
M.CANONICAL_DIRS = CANONICAL_DIRS
M.FLIP_SOURCE = FLIP_SOURCE
M.FLIP_GIVES = FLIP_GIVES
M.LEGACY_DIRS = LEGACY_DIRS

function M.normalize_dir(dir)
  if type(dir) ~= "string" then
    return nil
  end
  if LEGACY_DIRS[dir] then
    return LEGACY_DIRS[dir]
  end
  local lower = dir:lower()
  if LEGACY_DIRS[dir:upper()] then
    return LEGACY_DIRS[dir:upper()]
  end
  if DIRS[lower] then
    return lower
  end
  return nil
end

function M.canonical_dir(dir)
  local d = M.normalize_dir(dir) or "front"
  local src = FLIP_SOURCE[d]
  if src then
    return src, true
  end
  return d, false
end

function M.dir_from_delta(dx, dy, fallback)
  if math.abs(dx) < 1e-3 and math.abs(dy) < 1e-3 then
    return M.normalize_dir(fallback) or "front"
  end
  -- Screen coordinates: +x right, +y down (front), -y up (back).
  local deg = math.deg(atan2(dy, dx))
  if deg >= -22.5 and deg < 22.5 then
    return "right"
  elseif deg >= 22.5 and deg < 67.5 then
    return "front_right"
  elseif deg >= 67.5 and deg < 112.5 then
    return "front"
  elseif deg >= 112.5 and deg < 157.5 then
    return "front_left"
  elseif deg >= -67.5 and deg < -22.5 then
    return "back_right"
  elseif deg >= -112.5 and deg < -67.5 then
    return "back"
  elseif deg >= -157.5 and deg < -112.5 then
    return "back_left"
  end
  return "left"
end

function M.clip_id(state, dir)
  local s = (state or "idle"):upper()
  local d = M.normalize_dir(dir) or "front"
  return "M_" .. s .. "_" .. d:upper()
end

function M.parse_clip_id(cid)
  if type(cid) ~= "string" then
    return nil, nil
  end
  local st, d = cid:match("^M_([A-Z]+)_([A-Z_]+)$")
  if not st or not d then
    return nil, nil
  end
  local norm = M.normalize_dir(d)
  if not norm then
    return nil, nil
  end
  return st:lower(), norm
end

local function allow_flip_for(entry, target_dir)
  if type(entry) ~= "table" then
    return true
  end
  if entry.allow_flip == false then
    return false
  end
  if entry.flip_gives and entry.flip_gives ~= target_dir then
    return false
  end
  return true
end

local function wrap_sprite_entry(sp, flip_x)
  if type(sp) == "table" then
    return {
      path = sp.path,
      frames = sp.frames or 1,
      fps = sp.fps or 1,
      loop = (sp.loop ~= false),
      allow_flip = sp.allow_flip,
      flip_gives = sp.flip_gives,
      flip_x = (sp.flip_x == true) or (flip_x == true),
    }, (sp.flip_x == true) or (flip_x == true)
  end
  return {
    path = sp,
    frames = 1,
    fps = 1,
    loop = true,
    flip_x = (flip_x == true),
  }, (flip_x == true)
end

function M.new(def)
  assert(type(def) == "table" and def.id, "actor definition requires id")
  local a = {
    id = def.id,
    name = def.name or def.id,
    x = def.x or 0,
    y = def.y or 0,
    dir = M.normalize_dir(def.dir) or "front",
    state = "idle",         -- idle | walk | talk | oneshot
    speed = def.speed or 240,
    reach = def.reach or 90,
    anchor_x = def.anchor_x or 0.5,
    anchor_y = def.anchor_y or 1.0,
    w = def.w or 80,
    h = def.h or 160,
    sprite = def.sprite,    -- static fallback image path
    sprites = def.sprites,  -- optional 8-dir (or legacy 4-dir) static map
    motions = def.motions or {},
    active_clip = nil,
    active_flip_x = false,
    anim_time = 0,
    frame_index = 1,
    color = def.color or 0x3A86FF,
    queue = ActionQueue.new(),
  }

  function a:resolve_motion(state, dir)
    local st = state or self.state
    local d = M.normalize_dir(dir) or self.dir
    local canon_d, needs_flip = M.canonical_dir(d)
    local cid = M.clip_id(st, d)

    -- 1. Exact 8-direction clip
    if self.motions[cid] then
      local m = self.motions[cid]
      return cid, m, (m.flip_x == true)
    end

    -- 2. Derived direction -> canonical clip + horizontal flip (if permitted)
    if needs_flip then
      local canon_cid = M.clip_id(st, canon_d)
      local cm = self.motions[canon_cid]
      if cm and allow_flip_for(cm, d) then
        return canon_cid, cm, true
      end
    end

    -- 3. Same-state legacy clip key (e.g. M_WALK_UP/DOWN/L/R)
    local leg_key = LEGACY_KEY_FOR_DIR[d]
    if leg_key then
      local leg_cid = "M_" .. st:upper() .. "_" .. leg_key
      if self.motions[leg_cid] then
        local lm = self.motions[leg_cid]
        return leg_cid, lm, (lm.flip_x == true)
      end
    end

    -- 4. Same-state canonical base fallback ("front", or legacy "DOWN")
    local front_cid = M.clip_id(st, "front")
    if self.motions[front_cid] then
      return front_cid, self.motions[front_cid], false
    end
    local down_cid = "M_" .. st:upper() .. "_DOWN"
    if self.motions[down_cid] then
      return down_cid, self.motions[down_cid], false
    end

    -- 5. Static sprites table (8-dir, legacy 4-dir alias, canonical+flip, front/DOWN fallback)
    if self.sprites then
      if self.sprites[d] then
        local m, fx = wrap_sprite_entry(self.sprites[d], false)
        return cid, m, fx
      end
      if leg_key and self.sprites[leg_key] then
        local m, fx = wrap_sprite_entry(self.sprites[leg_key], false)
        return cid, m, fx
      end
      if needs_flip then
        local csp = self.sprites[canon_d]
        if csp and allow_flip_for(csp, d) then
          local canon_cid = M.clip_id(st, canon_d)
          local m, fx = wrap_sprite_entry(csp, true)
          return canon_cid, m, fx
        end
        local cleg = LEGACY_KEY_FOR_DIR[canon_d]
        if cleg and self.sprites[cleg] and allow_flip_for(self.sprites[cleg], d) then
          local canon_cid = M.clip_id(st, canon_d)
          local m, fx = wrap_sprite_entry(self.sprites[cleg], true)
          return canon_cid, m, fx
        end
      end
      local fb = self.sprites.front or self.sprites.DOWN
      if fb then
        local m, fx = wrap_sprite_entry(fb, false)
        return cid, m, fx
      end
    end

    -- 6. Single static sprite fallback
    return cid, { path = self.sprite, frames = 1, fps = 1, loop = true, flip_x = false }, false
  end

  function a:set_state(state, dir)
    local new_state = state or self.state
    local norm_dir = dir and M.normalize_dir(dir) or nil
    local new_dir = norm_dir or self.dir
    local changed = (new_state ~= self.state) or (new_dir ~= self.dir)
    self.state = new_state
    self.dir = new_dir
    if changed or not self.active_clip then
      local cid, _, fx = self:resolve_motion(self.state, self.dir)
      self.active_clip = cid
      self.active_flip_x = fx
      self.anim_time = 0
      self.frame_index = 1
    end
  end

  function a:update_anim(dt)
    local cid, m, fx = self:resolve_motion(self.state, self.dir)
    self.active_clip = cid
    self.active_flip_x = fx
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
        local st, d = M.parse_clip_id(m.link_to)
        if st and d then
          self:set_state(st, d)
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
