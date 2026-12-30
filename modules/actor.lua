-- modules/actor.lua — Character entity & 8-direction (5 canonical + 3 flip) state machine.
-- Follows sprite spec v0.3 (24-sprite-spec-v0.3.md):
--   canonical (generated): front, front_left, left, back_left, back
--   derived (flip_x):      front_right = flip(front_left), right = flip(left), back_right = flip(back_left)
--   common motions (12 + 5 walk = 17): walk, talk, transition (rewind), idle, idle_bored, idle_signature
--   supports: clip variants (random/sequence/first), rewind/pingpong playback, walk-stop half-side snap,
--             direction/action separation, v0.3 lowercase clip IDs & legacy M_<STATE>_<DIR> / 4-dir aliases.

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

local HALF_SIDE_DIRS = {
  front_left = true,
  front_right = true,
  back_left = true,
  back_right = true,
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

-- Direction names ordered longest-first so suffix matching handles underscored dirs cleanly.
local DIR_SUFFIXES = {
  "front_right",
  "front_left",
  "back_right",
  "back_left",
  "front",
  "right",
  "left",
  "back",
}

M.DIRS = DIRS
M.CANONICAL_DIRS = CANONICAL_DIRS
M.HALF_SIDE_DIRS = HALF_SIDE_DIRS
M.FLIP_SOURCE = FLIP_SOURCE
M.FLIP_GIVES = FLIP_GIVES
M.LEGACY_DIRS = LEGACY_DIRS

-- v0.3 common motion counts per character (canonical generated; right side derived via flip).
M.COMMON_MOTIONS_V03 = {
  walk = { front = 1, front_left = 1, left = 1, back_left = 1, back = 1 },
  talk = { front_left = 2, back_left = 1 },
  transition = { front_left = 1 }, -- rewindable front_left <-> back_left (usable as idle)
  idle = { front_left = 2, back_left = 2 },
  idle_bored = { front_left = 2, back_left = 1 },
  idle_signature = { front_left = 1 },
}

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

--- Snap any 8-dir facing to the nearest half-side (front_left/front_right/back_left/back_right).
--- v0.3 rule [제안]: stopping from front/left/right/back settles on the nearest half-side.
function M.snap_idle_dir(dir)
  local d = M.normalize_dir(dir) or "front"
  if HALF_SIDE_DIRS[d] then
    return d
  end
  if d == "right" then
    return "front_right"
  elseif d == "back" then
    return "back_left"
  end
  -- front or left -> front_left
  return "front_left"
end

--- Pick a half-side facing direction toward `target` ({ x, y }) or freelook (70:30 front_left:back_left).
--- Separates direction (who/what is watched) from action (talk/idle/etc.).
function M.pick_facing_dir(actor, target, opts)
  opts = opts or {}
  if type(target) == "table" and target.x ~= nil and target.y ~= nil then
    local dx = target.x - (actor and actor.x or 0)
    local dy = target.y - (actor and actor.y or 0)
    local front = (dy >= 0)
    local left = (dx < 0)
    if front then
      return left and "front_left" or "front_right"
    end
    return left and "back_left" or "back_right"
  end
  -- Freelook preference: 70% front_left, 30% back_left (configurable via opts.front_prob).
  local front_prob = opts.front_prob
  if front_prob == nil then front_prob = 0.7 end
  local rng = opts.rng or (actor and actor.rng)
  local r
  if rng then
    -- Support both rng() -> [0,1) and rng(n) -> 1..n style functions
    local ok, val = pcall(rng)
    if ok and type(val) == "number" and val >= 0 and val < 1 then
      r = val
    else
      r = (rng(100) - 1) / 100
    end
  else
    r = math.random()
  end
  return (r < front_prob) and "front_left" or "back_left"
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

--- Legacy ADM clip ID format: `M_<STATE>_<DIR>` (e.g. `M_WALK_FRONT_LEFT`).
function M.clip_id(state, dir)
  local s = (state or "idle"):upper()
  local d = M.normalize_dir(dir) or "front"
  return "M_" .. s .. "_" .. d:upper()
end

--- v0.3 sprite spec clip ID format: `<state>_<dir>` (e.g. `walk_front_left`, `idle_bored_back_left`).
function M.v03_clip_id(state, dir)
  local s = (state or "idle"):lower()
  local d = M.normalize_dir(dir) or "front"
  return s .. "_" .. d
end

--- Parse either legacy (`M_WALK_BACK_LEFT`) or v0.3 (`walk_back_left`, `idle_bored_front_left`) clip IDs.
function M.parse_clip_id(cid)
  if type(cid) ~= "string" then
    return nil, nil
  end
  local body = cid
  if cid:sub(1, 2) == "M_" then
    body = cid:sub(3)
  end
  local lower = body:lower()
  for _, d in ipairs(DIR_SUFFIXES) do
    local suffix = "_" .. d
    if lower:sub(-#suffix) == suffix and #lower > #suffix then
      local st = lower:sub(1, #lower - #suffix)
      return st, d
    end
  end
  -- Legacy 4-dir uppercase suffix (e.g. M_WALK_UP/DOWN/L/R)
  local st, d = cid:match("^M_([A-Z_]+)_([A-Z]+)$")
  if st and d then
    local norm = M.normalize_dir(d)
    if norm then
      return st:lower(), norm
    end
  end
  return nil, nil
end

--- Compute 1-based frame index for rewind/ping-pong playback.
--- Example for frames=4: raw_idx 0..6 -> 1, 2, 3, 4, 3, 2, 1.
function M.rewind_frame_index(raw_idx, frames)
  if frames <= 1 then
    return 1, false
  end
  local cycle = 2 * frames - 2
  local pos = raw_idx % cycle
  if pos < frames then
    return pos + 1, false
  end
  return 2 * frames - 1 - pos, true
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
    local fx = (sp.flip_x == true) or (flip_x == true)
    return {
      path = sp.path,
      frames = sp.frames or 1,
      fps = sp.fps or 1,
      loop = (sp.loop ~= false),
      rewind = sp.rewind or sp.pingpong,
      allow_flip = sp.allow_flip,
      flip_gives = sp.flip_gives,
      flip_x = fx,
    }, fx
  end
  return {
    path = sp,
    frames = 1,
    fps = 1,
    loop = true,
    flip_x = (flip_x == true),
  }, (flip_x == true)
end

local function select_variant(actor, key, entry, base_flip_x)
  if type(entry) ~= "table" or type(entry.variants) ~= "table" or #entry.variants == 0 then
    return entry, (entry and entry.flip_x == true) or base_flip_x, nil
  end
  local variants = entry.variants
  local n = #variants
  local pick_mode = entry.pick or "random"
  local idx = 1
  if pick_mode == "first" or n == 1 then
    idx = 1
  elseif pick_mode == "sequence" then
    local prev = actor.variant_cursors[key] or 0
    idx = (prev % n) + 1
    actor.variant_cursors[key] = idx
  else
    -- "random" (default)
    local rng = actor.rng
    if rng then
      idx = math.max(1, math.min(n, rng(n)))
    else
      idx = math.random(n)
    end
  end
  local chosen = variants[idx]
  if type(chosen) == "string" then
    return {
      path = chosen,
      frames = entry.frames or 1,
      fps = entry.fps or 12,
      loop = (entry.loop ~= false),
      rewind = entry.rewind or entry.pingpong,
      link_to = entry.link_to or entry.next,
      allow_flip = entry.allow_flip,
      flip_gives = entry.flip_gives,
      flip_x = base_flip_x,
    }, base_flip_x, idx
  end
  -- Shallow merge base entry defaults with chosen variant overrides
  local merged = {}
  for k, v in pairs(entry) do
    if k ~= "variants" and k ~= "pick" then
      merged[k] = v
    end
  end
  for k, v in pairs(chosen) do
    merged[k] = v
  end
  local fx = (chosen.flip_x == true) or base_flip_x
  merged.flip_x = fx
  return merged, fx, idx
end

function M.new(def)
  assert(type(def) == "table" and def.id, "actor definition requires id")
  local a = {
    id = def.id,
    name = def.name or def.id,
    x = def.x or 0,
    y = def.y or 0,
    dir = M.normalize_dir(def.dir) or "front",
    state = "idle",         -- idle | walk | talk | idle_bored | idle_signature | transition | oneshot
    speed = def.speed or 240,
    reach = def.reach or 90,
    anchor_x = def.anchor_x or 0.5,
    anchor_y = def.anchor_y or 1.0,
    w = def.w or 80,
    h = def.h or 160,
    sprite = def.sprite,    -- static fallback image path
    sprites = def.sprites,  -- optional 8-dir (or legacy 4-dir) static map
    motions = def.motions or {},
    rng = def.rng,          -- optional deterministic RNG fn(n)->1..n
    variant_cursors = {},
    active_clip = nil,
    active_clip_key = nil,
    active_motion = nil,
    active_variant_index = nil,
    active_flip_x = false,
    anim_time = 0,
    anim_reverse = false,
    frame_index = 1,
    color = def.color or 0x3A86FF,
    queue = ActionQueue.new(),
  }

  local function lookup_motion(st, d)
    local v3 = M.v03_clip_id(st, d)
    if a.motions[v3] then
      return v3, a.motions[v3]
    end
    local leg = M.clip_id(st, d)
    if a.motions[leg] then
      return leg, a.motions[leg]
    end
    return nil, nil
  end

  local function resolve_raw(state, dir)
    local st = state or a.state
    local d = M.normalize_dir(dir) or a.dir
    local canon_d, needs_flip = M.canonical_dir(d)
    local cid_leg = M.clip_id(st, d)

    -- 1. Exact 8-direction clip (v0.3 lowercase first, then legacy M_<STATE>_<DIR>)
    local k, m = lookup_motion(st, d)
    if k and m then
      return k, m, (m.flip_x == true)
    end

    -- 2. Derived direction -> canonical clip + horizontal flip (if permitted)
    if needs_flip then
      local ck, cm = lookup_motion(st, canon_d)
      if ck and cm and allow_flip_for(cm, d) then
        return ck, cm, true
      end
    end

    -- 3. Same-state legacy clip key (e.g. M_WALK_UP/DOWN/L/R)
    local leg_key = LEGACY_KEY_FOR_DIR[d]
    if leg_key then
      local leg_cid = "M_" .. st:upper() .. "_" .. leg_key
      if a.motions[leg_cid] then
        local lm = a.motions[leg_cid]
        return leg_cid, lm, (lm.flip_x == true)
      end
    end

    -- 4. Same-state canonical base fallback ("front", or legacy "DOWN")
    local fk, fm = lookup_motion(st, "front")
    if fk and fm then
      return fk, fm, false
    end
    local down_cid = "M_" .. st:upper() .. "_DOWN"
    if a.motions[down_cid] then
      return down_cid, a.motions[down_cid], false
    end

    -- 5. Static sprites table (8-dir, legacy 4-dir alias, canonical+flip, front/DOWN fallback)
    if a.sprites then
      if a.sprites[d] then
        local sm, fx = wrap_sprite_entry(a.sprites[d], false)
        return cid_leg, sm, fx
      end
      if leg_key and a.sprites[leg_key] then
        local sm, fx = wrap_sprite_entry(a.sprites[leg_key], false)
        return cid_leg, sm, fx
      end
      if needs_flip then
        local csp = a.sprites[canon_d]
        if csp and allow_flip_for(csp, d) then
          local canon_cid = M.clip_id(st, canon_d)
          local sm, fx = wrap_sprite_entry(csp, true)
          return canon_cid, sm, fx
        end
        local cleg = LEGACY_KEY_FOR_DIR[canon_d]
        if cleg and a.sprites[cleg] and allow_flip_for(a.sprites[cleg], d) then
          local canon_cid = M.clip_id(st, canon_d)
          local sm, fx = wrap_sprite_entry(a.sprites[cleg], true)
          return canon_cid, sm, fx
        end
      end
      local fb = a.sprites.front or a.sprites.DOWN
      if fb then
        local sm, fx = wrap_sprite_entry(fb, false)
        return cid_leg, sm, fx
      end
    end

    -- 6. Single static sprite fallback
    return cid_leg, { path = a.sprite, frames = 1, fps = 1, loop = true, flip_x = false }, false
  end

  function a:resolve_motion(state, dir, repick)
    local st = state or self.state
    local d = M.normalize_dir(dir) or self.dir
    local key, entry, base_fx = resolve_raw(st, d)
    if not repick and key == self.active_clip_key and self.active_motion and st == self.state and d == self.dir then
      return key, self.active_motion, self.active_flip_x, self.active_variant_index
    end
    if type(entry) == "table" and entry.variants then
      local concrete, fx, vidx = select_variant(self, key, entry, base_fx)
      return key, concrete, fx, vidx
    end
    return key, entry, base_fx, nil
  end

  --- Update only facing direction toward target (or freelook) without altering action state.
  function a:face_target(target, opts)
    local new_dir = M.pick_facing_dir(self, target, opts)
    self:set_state(self.state, new_dir)
    return new_dir
  end

  function a:set_state(state, dir, opts)
    opts = opts or {}
    local new_state = state or self.state
    local norm_dir = dir and M.normalize_dir(dir) or nil
    local new_dir = norm_dir or self.dir
    local changed = (new_state ~= self.state) or (new_dir ~= self.dir) or (opts.repick == true)
    self.state = new_state
    self.dir = new_dir
    if changed or not self.active_clip then
      local cid, concrete, fx, vidx = self:resolve_motion(self.state, self.dir, true)
      self.active_clip = cid
      self.active_clip_key = cid
      self.active_motion = concrete
      self.active_variant_index = vidx
      self.active_flip_x = fx
      self.anim_time = 0
      self.anim_reverse = false
      self.frame_index = 1
    end
  end

  function a:update_anim(dt)
    local cid, m, fx = self:resolve_motion(self.state, self.dir, false)
    self.active_clip = cid
    self.active_flip_x = fx
    local frames = math.max(1, m.frames or 1)
    local fps = math.max(1, m.fps or 12)
    if frames == 1 then
      self.frame_index = 1
      self.anim_reverse = false
      return
    end
    self.anim_time = self.anim_time + dt
    local raw_idx = math.floor(self.anim_time * fps)
    local use_rewind = (m.rewind == true) or (m.pingpong == true)

    if use_rewind then
      if m.loop ~= false then
        local fi, rev = M.rewind_frame_index(raw_idx, frames)
        self.frame_index = fi
        self.anim_reverse = rev
      else
        local total = 2 * frames - 1
        if raw_idx >= total then
          local next_cid = m.link_to or m.next
          if next_cid and self.motions[next_cid] then
            local st, d = M.parse_clip_id(next_cid)
            if st and d then
              self:set_state(st, d)
              return
            end
          end
          self.frame_index = 1
          self.anim_reverse = false
          self:set_state("idle", self.dir)
        else
          local fi, rev = M.rewind_frame_index(raw_idx, frames)
          self.frame_index = fi
          self.anim_reverse = rev
        end
      end
      return
    end

    self.anim_reverse = false
    if m.loop ~= false then
      self.frame_index = (raw_idx % frames) + 1
    elseif raw_idx >= frames then
      -- FLF linkage: transition to m.link_to / m.next when non-loop clip finishes
      local next_cid = m.link_to or m.next
      if next_cid and self.motions[next_cid] then
        local st, d = M.parse_clip_id(next_cid)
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
