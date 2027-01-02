-- modules/autonomy.lua — Generic ADM NPC autonomy ("wallpaper" | "free").
--
-- Rules:
--   - Per NPC, declared in data: autonomy = "wallpaper" (stays, plain idle only) or "free".
--   - Free NPCs:
--       * own tiered idle (modules/idle.lua)
--       * occasionally walk to a declared point of interest in their room
--         (point = { id, object, stand = { x, y }, facing = optional_override, lines = {...} })
--       * look at the object using ADM's facing rule (actor.object_facing_dir: front 3/4 preferred)
--       * sometimes say a short line from that object's offer list, stay a while, then move on
--   - Pacing & safety invariants:
--       * rare roaming (configurable roam_min_s / roam_max_s, dwell_min_s / dwell_max_s)
--       * one object visited at most once every 5 minutes (300s) per room
--       * whole room speaks at most one autonomous line per minute (60s)
--       * no line repeats until the object's line pool is exhausted (shuffled bag)
--       * silent while the player is in dialogue / menu / cutscene / transition / modal
--       * never block the player's path or overlap another actor's spot
--       * stop and turn to the player when she talks to them
--       * missing motions (turn, walk, bored/signature idle) degrade gracefully, never crash

local idle_mod = require("modules.idle")
local actor_mod = require("modules.actor")
local actions_mod = require("modules.actions")
local projection = require("modules.projection")
local world = require("modules.world")

local M = {}

M.OBJECT_COOLDOWN_S = 300       -- 5 minutes per object
M.ROOM_LINE_COOLDOWN_S = 60     -- 1 minute across whole room
M.MIN_ACTOR_SEP_PX = 84         -- never overlap another actor's spot
M.PLAYER_PATH_CLEAR_PX = 72     -- never walk onto player's active path / destination
M.DEFAULT_ROAM_MIN_S = 28
M.DEFAULT_ROAM_MAX_S = 52
M.DEFAULT_DWELL_MIN_S = 14
M.DEFAULT_DWELL_MAX_S = 26
M.DEFAULT_SPEAK_CHANCE = 0.65
M.DEFAULT_LINE_DURATION = 3.2
M.MAX_EVENT_LOG = 200

local function norm_hub(dir, fallback)
  if dir == "front_left" or dir == "front_right" or dir == "back_left" or dir == "back_right" then
    return dir
  end
  if dir == "left" then return "front_left" end
  if dir == "right" then return "front_right" end
  local right = (fallback == "front_right" or fallback == "back_right")
  if dir == "front" then return right and "front_right" or "front_left" end
  if dir == "back" then return right and "back_right" or "back_left" end
  return fallback or "front_left"
end

--- Compute turn clip steps for `actor`, returning empty table if turn clips are missing.
--- Missing turn clips degrade gracefully to a fade-free direction change while standing.
function M.pick_turn_steps(actor, from_dir, to_dir)
  local from_hub = norm_hub(from_dir, "front_left")
  local to_hub = norm_hub(to_dir, from_hub)
  if from_hub == to_hub then
    return {}, to_hub
  end
  local motions = actor and actor.motions or {}
  local function has(cid) return cid and motions[cid] ~= nil end
  local steps = {}
  local function add(cid, flip, fh, th)
    steps[#steps + 1] = { clip = cid, flip = flip, from_hub = fh, to_hub = th }
  end
  if from_hub == "front_left" and to_hub == "front_right" then
    if has("M_TURN_FL_TO_FR") then add("M_TURN_FL_TO_FR", false, from_hub, to_hub) end
  elseif from_hub == "front_right" and to_hub == "front_left" then
    if has("M_TURN_FL_TO_FR") then add("M_TURN_FL_TO_FR", true, from_hub, to_hub) end
  elseif from_hub == "back_left" and to_hub == "back_right" then
    if has("M_TURN_BL_TO_BR") then add("M_TURN_BL_TO_BR", false, from_hub, to_hub) end
  elseif from_hub == "back_right" and to_hub == "back_left" then
    if has("M_TURN_BL_TO_BR") then add("M_TURN_BL_TO_BR", true, from_hub, to_hub) end
  elseif from_hub == "front_left" and to_hub == "back_left" then
    if has("M_TURN_FL_TO_BL") then add("M_TURN_FL_TO_BL", false, from_hub, to_hub) end
  elseif from_hub == "back_left" and to_hub == "front_left" then
    if has("M_TURN_BL_TO_FL") then add("M_TURN_BL_TO_FL", false, from_hub, to_hub) end
  elseif from_hub == "front_right" and to_hub == "back_right" then
    if has("M_TURN_FL_TO_BL") then add("M_TURN_FL_TO_BL", true, from_hub, to_hub) end
  elseif from_hub == "back_right" and to_hub == "front_right" then
    if has("M_TURN_BL_TO_FL") then add("M_TURN_BL_TO_FL", true, from_hub, to_hub) end
  elseif from_hub == "front_left" and to_hub == "back_right" then
    if has("M_TURN_FL_TO_BL") and has("M_TURN_BL_TO_BR") then
      add("M_TURN_FL_TO_BL", false, "front_left", "back_left")
      add("M_TURN_BL_TO_BR", false, "back_left", "back_right")
    elseif has("M_TURN_FL_TO_FR") and has("M_TURN_FL_TO_BL") then
      add("M_TURN_FL_TO_FR", false, "front_left", "front_right")
      add("M_TURN_FL_TO_BL", true, "front_right", "back_right")
    end
  elseif from_hub == "back_right" and to_hub == "front_left" then
    if has("M_TURN_BL_TO_BR") and has("M_TURN_BL_TO_FL") then
      add("M_TURN_BL_TO_BR", true, "back_right", "back_left")
      add("M_TURN_BL_TO_FL", false, "back_left", "front_left")
    end
  elseif from_hub == "front_right" and to_hub == "back_left" then
    if has("M_TURN_FL_TO_BL") and has("M_TURN_BL_TO_BR") then
      add("M_TURN_FL_TO_BL", true, "front_right", "back_right")
      add("M_TURN_BL_TO_BR", true, "back_right", "back_left")
    end
  elseif from_hub == "back_left" and to_hub == "front_right" then
    if has("M_TURN_BL_TO_BR") and has("M_TURN_BL_TO_FL") then
      add("M_TURN_BL_TO_BR", false, "back_left", "back_right")
      add("M_TURN_BL_TO_FL", true, "back_right", "front_right")
    end
  end
  return steps, to_hub
end

local function make_turn_or_snap_action(actor, clip_id, flip_x, to_hub, speed_mult)
  if clip_id and actor.motions and actor.motions[clip_id] then
    return {
      kind = "turn",
      category = "body",
      clip = clip_id,
      to_hub = to_hub,
      start = function(self)
        actor.state = "idle"
        actor.override_speed = speed_mult or 1
        actor:set_override(clip_id, flip_x, 1, true)
        return "running"
      end,
      update = function(self)
        if actor.override_done then
          actor.override_speed = nil
          actor:clear_override()
          actor:set_state("idle", to_hub)
          return "done"
        end
        return "running"
      end,
      cancel = function(self)
        actor.override_speed = nil
        actor:clear_override()
      end,
    }
  end
  -- Graceful fallback: no turn clip -> short fade-free direction change while standing.
  return {
    kind = "snap_dir",
    category = "body",
    to_hub = to_hub,
    start = function()
      actor:clear_override()
      actor:set_state("idle", to_hub)
      return "done"
    end,
    update = function() return "done" end,
  }
end

local function make_idle_clip_action(actor, clip_id, flip_x, duration_s, hub, kind, one_shot)
  return {
    kind = kind or "rest",
    category = "body",
    clip = clip_id,
    duration = duration_s or 4.0,
    one_shot = (one_shot == true),
    elapsed = 0,
    start = function()
      if clip_id and actor.motions and actor.motions[clip_id] then
        actor.state = "idle"
        actor.dir = hub
        actor:set_override(clip_id, flip_x, 1, one_shot == true)
      else
        actor:clear_override()
        actor:set_state("idle", hub)
      end
      return "running"
    end,
    update = function(self, dt)
      self.elapsed = self.elapsed + (dt or 0)
      if self.one_shot and actor.override_done then
        actor:clear_override()
        actor:set_state("idle", hub)
        return "done"
      end
      if self.elapsed >= self.duration then
        actor:clear_override()
        actor:set_state("idle", hub)
        return "done"
      end
      return "running"
    end,
    cancel = function()
      actor:clear_override()
      actor:set_state("idle", hub)
    end,
  }
end

local function build_actor_idle_pools(actor)
  local m = actor and actor.motions or {}
  local function keep(list)
    local out = {}
    if type(list) == "table" then
      for _, cid in ipairs(list) do
        if m[cid] then out[#out + 1] = cid end
      end
    end
    return out
  end
  local cfg = (actor and type(actor.autonomy_opts) == "table" and actor.autonomy_opts) or {}
  local declared = cfg.idle_pools or (actor and actor.idle_pools)
  if type(declared) == "table" then
    local function pick_tier(tname)
      local t = declared[tname]
      if type(t) ~= "table" then return { front = {}, back = {} } end
      return { front = keep(t.front), back = keep(t.back) }
    end
    local plain = pick_tier("plain")
    if #plain.front == 0 then plain.front = keep({ "M_IDLE_FRONT_LEFT_2", "M_IDLE_FRONT_LEFT" }) end
    if #plain.front == 0 then plain.front = { "M_IDLE_FRONT_LEFT" } end
    if #plain.back == 0 then plain.back = plain.front end
    return {
      plain = plain,
      bored = pick_tier("bored"),
      very_bored = pick_tier("very_bored"),
      signature = pick_tier("signature"),
      sigh = pick_tier("sigh"),
    }
  end
  local plain_front = keep({ "M_IDLE_FRONT_LEFT", "M_IDLE_FRONT_LEFT_2", "M_IDLE_PLAIN_BREATHE", "M_IDLE_PLAIN_SHIFT", "M_IDLE_PLAIN_GLANCE", "M_IDLE_PLAIN_SMILE" })
  local plain_back = keep({ "M_IDLE_BACK_LEFT", "M_IDLE_BACK_LEFT_2" })
  local bored_front = keep({ "M_IDLE_BORED_1", "M_IDLE_BORED_2", "M_IDLE_BORED_GLASSES", "M_IDLE_BORED_STRETCH", "M_IDLE_BORED_YAWN" })
  local bored_back = keep({ "M_IDLE_BORED_BACK_LEFT" })
  local very_bored_front = keep({ "M_IDLE_BORED_GLASSES", "M_IDLE_BORED_STRETCH", "M_IDLE_BORED_YAWN" })
  local signature_front = keep({ "M_IDLE_SIGNATURE_MIRROR" })
  if #plain_front == 0 then plain_front = { "M_IDLE_FRONT_LEFT" } end
  if #plain_back == 0 then plain_back = plain_front end
  return {
    plain = { front = plain_front, back = plain_back },
    bored = { front = bored_front, back = bored_back },
    very_bored = { front = very_bored_front, back = bored_back },
    signature = { front = signature_front, back = {} },
    sigh = { front = {}, back = {} },
  }
end

local function has_any_walk_motion(actor)
  local m = actor and actor.motions or {}
  for _, cid in ipairs({
    "M_WALK_FRONT_LEFT", "M_WALK_LEFT", "M_WALK_BACK_LEFT",
    "M_WALK_FRONT", "M_WALK_BACK", "walk_front_left", "walk_left", "walk_back_left",
  }) do
    if m[cid] then return true end
  end
  return false
end

local function find_hotspot(room, obj_id)
  if not room or not obj_id then return nil end
  for _, hs in ipairs(room.hotspots or {}) do
    if hs.id == obj_id then return hs end
  end
  return nil
end

local function resolve_poi_facing(room, stand_x, stand_y, poi)
  if poi.facing then
    return norm_hub(poi.facing, "front_left")
  end
  local hs = find_hotspot(room, poi.object or poi.id)
  if hs and hs.rect then
    local r = hs.rect
    local obj = { x = r.x + r.w * 0.5, base = r.y + r.h, face = poi.face }
    local depth_of = nil
    if room.scale and room.scale.camera then
      depth_of = function(sy) return projection.y_to_z(sy, room.scale.camera) end
    end
    return actor_mod.object_facing_dir(stand_x, stand_y, obj, {
      depth_of = depth_of,
      back_cm = room.look_back_cm,
    })
  end
  return "front_left"
end

local function dist(ax, ay, bx, by)
  local dx, dy = bx - ax, by - ay
  return math.sqrt(dx * dx + dy * dy)
end

local function point_to_segment_dist(px, py, ax, ay, bx, by)
  local dx, dy = bx - ax, by - ay
  local len2 = dx * dx + dy * dy
  if len2 < 1e-6 then return dist(px, py, ax, ay) end
  local t = ((px - ax) * dx + (py - ay) * dy) / len2
  if t < 0 then t = 0 elseif t > 1 then t = 1 end
  return dist(px, py, ax + t * dx, ay + t * dy)
end

--- Check whether (sx, sy) overlaps another actor or blocks the player's current walk path.
function M.is_spot_clear(inst, mover_id, sx, sy, claimed_targets, opts)
  opts = opts or {}
  local min_sep = tonumber(opts.min_actor_sep_px) or M.MIN_ACTOR_SEP_PX
  local path_clear = tonumber(opts.player_path_clear_px) or M.PLAYER_PATH_CLEAR_PX
  for aid, other in pairs(inst.actors or {}) do
    if aid ~= mover_id then
      if dist(sx, sy, other.x, other.y) < min_sep then
        return false, "actor_overlap:" .. tostring(aid)
      end
      -- Also respect player's active walk target / segment
      if aid == inst.player_id and other.queue and other.queue.active and #other.queue.active > 0 then
        local act = other.queue.active[1]
        if act and act.kind == "walk" and act.waypoints and #act.waypoints > 0 then
          local px, py = other.x, other.y
          for _, wp in ipairs(act.waypoints) do
            if point_to_segment_dist(sx, sy, px, py, wp.x, wp.y) < path_clear then
              return false, "player_path"
            end
            px, py = wp.x, wp.y
          end
        end
      end
    end
  end
  if claimed_targets then
    for aid, pt in pairs(claimed_targets) do
      if aid ~= mover_id and dist(sx, sy, pt.x, pt.y) < min_sep then
        return false, "claimed:" .. tostring(aid)
      end
    end
  end
  return true
end

function M.new(inst, opts)
  opts = opts or {}
  local mgr = {
    inst = inst,
    clock = 0,
    room_id = nil,
    last_object_visit = {},   -- object_id -> clock time
    last_room_line_t = nil,   -- last time ANY NPC spoke autonomously in this room
    line_bags = {},           -- "<actor>:<object>" -> shuffled remaining indices
    states = {},              -- actor_id -> per-NPC autonomy state
    ambient_lines = {},       -- active non-blocking overhead lines
    events = {},              -- diagnostic log: visits, lines, interruptions, etc.
    rng = opts.rng,           -- optional deterministic () -> [0,1)
    object_cooldown_s = tonumber(opts.object_cooldown_s) or M.OBJECT_COOLDOWN_S,
    room_line_cooldown_s = tonumber(opts.room_line_cooldown_s) or M.ROOM_LINE_COOLDOWN_S,
    min_actor_sep_px = tonumber(opts.min_actor_sep_px) or M.MIN_ACTOR_SEP_PX,
    player_path_clear_px = tonumber(opts.player_path_clear_px) or M.PLAYER_PATH_CLEAR_PX,
  }

  local function rand()
    if mgr.rng then return mgr.rng() end
    return math.random()
  end

  local function log_event(ev)
    ev.t = mgr.clock
    mgr.events[#mgr.events + 1] = ev
    if #mgr.events > M.MAX_EVENT_LOG then
      table.remove(mgr.events, 1)
    end
  end

  -- Check whether an individual actor is locked (no global "player is busy" list).
  local function is_actor_locked(actor)
    if not actor then return false end
    if type(actor.is_locked) == "function" then
      return actor:is_locked()
    end
    if actor.queue then
      if type(actor.queue.has_any_lock) == "function" and actor.queue:has_any_lock() then
        return true
      end
      if type(actor.queue.is_pop_locked) == "function" and actor.queue:is_pop_locked() then
        return true
      end
    end
    return false
  end

  function mgr:is_player_busy()
    local pl = inst and inst.player and inst:player()
    return is_actor_locked(pl)
  end

  function mgr:touch_input(actor_id)
    local aid = actor_id or (inst and inst.player_id)
    local st = aid and mgr.states[aid]
    if st then
      st.idle_input_timer = 0
      st.no_input_timer_s = 0
      if st.idle_pick then st.idle_pick:touch() end
    end
  end

  function mgr:clear_ambient(actor_id)
    if not actor_id then
      mgr.ambient_lines = {}
      return
    end
    for i = #mgr.ambient_lines, 1, -1 do
      if mgr.ambient_lines[i].actor_id == actor_id then
        table.remove(mgr.ambient_lines, i)
      end
    end
  end

  --- Pick next line from object's offer list with no repeats until the pool is exhausted.
  function mgr:pick_line(actor_id, object_id, lines)
    if type(lines) ~= "table" or #lines == 0 then return nil end
    local key = tostring(actor_id) .. ":" .. tostring(object_id)
    local bag = mgr.line_bags[key]
    if not bag or #bag == 0 then
      bag = {}
      for i = 1, #lines do bag[i] = i end
      -- Fisher-Yates shuffle
      for i = #bag, 2, -1 do
        local j = 1 + math.floor(rand() * i)
        if j > i then j = i end
        bag[i], bag[j] = bag[j], bag[i]
      end
      mgr.line_bags[key] = bag
    end
    local idx = table.remove(bag, 1)
    return lines[idx], idx
  end

  local function is_player_in_speech_overlay()
    local pl = inst and inst.player and inst:player()
    if not pl or not pl.queue then return false end
    local locks = pl.queue.pop_locks
    if not locks then return false end
    return (locks.dialog == true) or (locks.menu == true) or (locks.cutscene == true)
  end

  function mgr:can_speak_now(actor)
    if actor and is_actor_locked(actor) then return false end
    if is_player_in_speech_overlay() then return false end
    if mgr.last_room_line_t and (mgr.clock - mgr.last_room_line_t) < mgr.room_line_cooldown_s then
      return false
    end
    return true
  end

  function mgr:say_ambient(actor, text, object_id, duration_s)
    if not actor or not text or text == "" then return false end
    if not mgr:can_speak_now(actor) then return false end
    local dur = tonumber(duration_s) or M.DEFAULT_LINE_DURATION
    mgr.last_room_line_t = mgr.clock
    mgr:clear_ambient(actor.id)
    local entry = {
      actor_id = actor.id,
      speaker = actor.name or actor.id,
      color = actor.color or "#FFFFFF",
      text = text,
      object = object_id,
      remaining = dur,
      duration = dur,
    }
    mgr.ambient_lines[#mgr.ambient_lines + 1] = entry
    -- Record in dialogue history if available so Log shows ambient remarks lightly (optional)
    if inst.dialog and type(inst.dialog.record_line) == "function" then
      pcall(inst.dialog.record_line, inst.dialog, entry.speaker, text, entry.color, false)
    end
    log_event({ kind = "line", actor = actor.id, object = object_id, text = text })
    if inst.dbg and type(inst.dbg.info) == "function" then
      inst.dbg:info(string.format("[autonomy] %s @ %s: %s", tostring(actor.id), tostring(object_id), tostring(text)))
    end
    return true
  end

  function mgr:register_actor(actor, override_cfg)
    if not actor then return end
    local aid = actor.id
    if override_cfg and type(override_cfg) == "table" then
      actor.autonomy_opts = actor.autonomy_opts or {}
      for k, v in pairs(override_cfg) do
        actor.autonomy_opts[k] = v
      end
      if override_cfg.mode then
        actor.autonomy = override_cfg.mode
      end
    end
    if mgr.states[aid] and not override_cfg then return mgr.states[aid] end
    local mode = actor.autonomy or "wallpaper"
    local cfg = type(actor.autonomy_opts) == "table" and actor.autonomy_opts or {}
    if mode == "manual" then
      -- Purely input/script-driven (no automatic idle roam or POI wandering).
      mgr.states[aid] = {
        mode = "manual",
        phase = "idle",
        idle_input_timer = 0,
        no_input_timer_s = 0,
        rare_idle_cooldown_s = 0,
        idle_timeout_s = cfg.idle_timeout_s and tonumber(cfg.idle_timeout_s) or nil,
        walk_chance = (cfg.walk_chance ~= nil) and tonumber(cfg.walk_chance) or 0.35,
        roam_min_margin_px = tonumber(cfg.roam_min_margin_px) or 80,
        plain_min_s = tonumber(cfg.plain_min_s) or 6.0,
        plain_max_s = tonumber(cfg.plain_max_s) or 10.0,
        idle_pick = cfg.idle_pools and idle_mod.new(build_actor_idle_pools(actor), cfg.idle_tiers) or nil,
        rare_idle = cfg.rare_idle,
        pick_walk_target = cfg.pick_walk_target,
        on_roam = cfg.on_roam,
        can_play_rare_idle = cfg.can_play_rare_idle,
        on_play_rare_idle = cfg.on_play_rare_idle,
      }
      return mgr.states[aid]
    elseif mode == "idle_roam" then
      -- Unified idle-timeout roam mode (usable by player or any NPC):
      -- after idle_timeout_s with no input and idle queue, either walks (walk_chance)
      -- to a random walkable point or picks a tiered idle clip.
      mgr.states[aid] = {
        mode = "idle_roam",
        phase = "idle",
        idle_input_timer = 0,
        no_input_timer_s = 0,
        rare_idle_cooldown_s = 0,
        idle_timeout_s = tonumber(cfg.idle_timeout_s) or 8.0,
        walk_chance = (cfg.walk_chance ~= nil) and tonumber(cfg.walk_chance) or 0.35,
        roam_min_margin_px = tonumber(cfg.roam_min_margin_px) or 80,
        plain_min_s = tonumber(cfg.plain_min_s) or 6.0,
        plain_max_s = tonumber(cfg.plain_max_s) or 10.0,
        idle_pick = idle_mod.new(build_actor_idle_pools(actor), cfg.idle_tiers),
        rare_idle = cfg.rare_idle,
        speed_cm_s = cfg.speed_cm_s,
        pick_walk_target = cfg.pick_walk_target,
        on_roam = cfg.on_roam,
        can_play_rare_idle = cfg.can_play_rare_idle,
        on_play_rare_idle = cfg.on_play_rare_idle,
      }
      return mgr.states[aid]
    elseif mode == "free" then
      local rmin = tonumber(cfg.roam_min_s) or M.DEFAULT_ROAM_MIN_S
      local rmax = tonumber(cfg.roam_max_s) or M.DEFAULT_ROAM_MAX_S
      mgr.states[aid] = {
        mode = "free",
        phase = "idle",
        timer = rmin + rand() * math.max(0, rmax - rmin),
        roam_min_s = rmin,
        roam_max_s = rmax,
        dwell_min_s = tonumber(cfg.dwell_min_s) or M.DEFAULT_DWELL_MIN_S,
        dwell_max_s = tonumber(cfg.dwell_max_s) or M.DEFAULT_DWELL_MAX_S,
        speak_chance = (cfg.speak_chance ~= nil) and tonumber(cfg.speak_chance) or M.DEFAULT_SPEAK_CHANCE,
        plain_min_s = tonumber(cfg.plain_min_s) or 6.0,
        plain_max_s = tonumber(cfg.plain_max_s) or 10.0,
        idle_input_timer = 0,
        no_input_timer_s = 0,
        rare_idle_cooldown_s = 0,
        idle_pick = idle_mod.new(build_actor_idle_pools(actor), cfg.idle_tiers),
        current_poi = nil,
        pending_target = nil,
        home = { x = actor.x, y = actor.y, dir = actor.dir },
      }
    else
      mgr.states[aid] = {
        mode = "wallpaper",
        phase = "idle",
        plain_min_s = tonumber(cfg.plain_min_s) or 4.0,
        plain_max_s = tonumber(cfg.plain_max_s) or 7.0,
        idle_input_timer = 0,
        no_input_timer_s = 0,
        rare_idle_cooldown_s = 0,
        idle_pick = idle_mod.new(build_actor_idle_pools(actor), cfg.idle_tiers),
      }
    end
    return mgr.states[aid]
  end

  function mgr:reset_room(room)
    mgr.room_id = room and room.id or nil
    mgr.last_object_visit = {}
    mgr.last_room_line_t = nil
    mgr.ambient_lines = {}
    mgr.states = {}
    if not room then return end
    for _, actor in pairs(inst.actors or {}) do
      local st = mgr:register_actor(actor)
      if st and st.mode == "wallpaper" then
        actor:clear_override()
        actor:set_state("idle", actor.dir)
      end
    end
  end

  --- Full reset for new game / restart (clears timers, cooldowns, bags, events, and per-actor state).
  function mgr:reset_all()
    mgr.clock = 0
    mgr.room_id = nil
    mgr.last_object_visit = {}
    mgr.last_room_line_t = nil
    mgr.line_bags = {}
    mgr.states = {}
    mgr.ambient_lines = {}
    mgr.events = {}
  end

  --- Default random walkable point picker for idle_roam (used when no custom picker is passed).
  local function pick_default_walk_target(actor, min_dist)
    local room = inst and inst.room
    if not room or not room.walk_area or #room.walk_area < 3 then return nil, nil end
    local min_x, max_x = math.huge, -math.huge
    local min_y, max_y = math.huge, -math.huge
    for _, pt in ipairs(room.walk_area) do
      local px, py = pt[1], pt[2]
      if px < min_x then min_x = px end
      if px > max_x then max_x = px end
      if py < min_y then min_y = py end
      if py > max_y then max_y = py end
    end
    if max_x <= min_x or max_y <= min_y then return nil, nil end
    min_dist = min_dist or 80
    for _ = 1, 24 do
      local rx = min_x + rand() * (max_x - min_x)
      local ry = min_y + rand() * (max_y - min_y)
      if world.is_walkable(rx, ry, room) then
        local dx, dy = rx - actor.x, ry - actor.y
        if math.sqrt(dx * dx + dy * dy) >= min_dist then
          return rx, ry
        end
      end
    end
    return nil, nil
  end

  --- Execute one idle-roam step on ANY character (player or NPC).
  --- Uses data-driven walk_chance (default 0.35), idle_pick pools, and room walk area.
  function mgr:roam_step(actor_or_id)
    local actor = (type(actor_or_id) == "table") and actor_or_id
      or (inst and inst.actors and inst.actors[actor_or_id])
    if not actor or not inst or not inst.room then return nil end
    if is_actor_locked(actor) then return nil end
    local st = mgr.states[actor.id] or mgr:register_actor(actor)
    if not st then return nil end
    local walk_chance = (st.walk_chance ~= nil) and st.walk_chance or 0.35
    local action_kind = (rand() < walk_chance) and "walk" or "stand"
    local hub = norm_hub(actor.dir, "front_left")
    local is_back = (hub == "back_left" or hub == "back_right")
    local is_right = (hub == "front_right" or hub == "back_right")

    if action_kind == "walk" and has_any_walk_motion(actor) then
      local tx, ty
      if type(st.pick_walk_target) == "function" then
        tx, ty = st.pick_walk_target(st.roam_min_margin_px or 80, actor.x, actor.y, actor)
      else
        tx, ty = pick_default_walk_target(actor, st.roam_min_margin_px or 80)
      end
      if not tx or not ty then return nil end
      local move_dir = actor_mod.dir_from_delta(tx - actor.x, ty - actor.y, hub)
      local turn_steps = M.pick_turn_steps(actor, hub, move_dir)
      if st.speed_cm_s then
        actor.speed_cm_s = st.speed_cm_s
      end
      actor.queue:cancel_category("body", inst)
      for _, t in ipairs(turn_steps) do
        actor.queue:push({ make_turn_or_snap_action(actor, t.clip, t.flip, t.to_hub, (#turn_steps >= 2) and 2 or 1) })
      end
      actor.queue:push({ actions_mod.walk(actor, tx, ty) })
      local info = {
        kind = "roam",
        action = "walk",
        actor = actor.id,
        tx = tx,
        ty = ty,
        turn = turn_steps[1] and turn_steps[1].clip or nil,
        turns = turn_steps,
      }
      log_event(info)
      if type(st.on_roam) == "function" then st.on_roam(actor, info) end
      return "walk"
    else
      if not st.idle_pick then return nil end
      local cid, tier = st.idle_pick:pick(is_back and "back" or "front", rand)
      if not cid then return nil end
      local plain = (tier == "plain")
      local m = actor.motions and actor.motions[cid]
      local len = m and (m.frames or 24) / math.max(1, m.fps or 24) or 4
      local pmin = st.plain_min_s or 6.0
      local pmax = st.plain_max_s or 10.0
      local dur = plain and (pmin + rand() * math.max(0, pmax - pmin)) or math.min(7.0, math.max(2.0, len))
      local kind = plain and "rest" or "bored"
      actor.queue:replace_category("body", {
        make_idle_clip_action(actor, cid, is_right, dur, hub, kind, m and m.loop == false),
      }, inst)
      local info = { kind = "roam", action = kind, actor = actor.id, clip = cid, dur = dur, tier = tier }
      log_event(info)
      if type(st.on_roam) == "function" then st.on_roam(actor, info) end
      return kind
    end
  end

  --- Stop an NPC's autonomous roaming and turn toward `target_actor` (usually the player).
  function mgr:interrupt(actor_id, target_actor, opts)
    opts = opts or {}
    local actor = inst.actors and inst.actors[actor_id]
    if not actor then return false end
    local st = mgr.states[actor_id]
    mgr:clear_ambient(actor_id)
    if actor.queue then
      actor.queue:clear(inst, { force = true })
    end
    actor:clear_override()
    if target_actor then
      local look_dir = actor_mod.pick_facing_dir(actor, target_actor)
      local steps, to_hub = M.pick_turn_steps(actor, actor.dir, look_dir)
      if #steps > 0 and opts.instant ~= true then
        for _, s in ipairs(steps) do
          actor.queue:push({ make_turn_or_snap_action(actor, s.clip, s.flip, s.to_hub, (#steps >= 2) and 2 or 1) })
        end
      else
        actor:set_state("idle", to_hub)
      end
    else
      actor:set_state("idle", actor.dir)
    end
    if st then
      st.phase = "interrupted"
      st.pending_target = nil
      st.current_poi = nil
      if st.idle_pick then st.idle_pick:touch() end
    end
    log_event({ kind = "interrupt", actor = actor_id, by = target_actor and target_actor.id or nil })
    return true
  end

  --- Resume an NPC after dialogue ends (fresh roam cooldown).
  function mgr:resume(actor_id)
    local st = mgr.states[actor_id]
    if not st or st.mode ~= "free" then return end
    if st.phase == "interrupted" then
      st.phase = "idle"
      st.timer = st.roam_min_s + rand() * math.max(0, st.roam_max_s - st.roam_min_s)
      if st.idle_pick then st.idle_pick:touch() end
    end
  end

  function mgr:get_pois(actor)
    if not actor then return {} end
    local room_id = inst.room and inst.room.id
    local all = actor.points_of_interest or {}
    local out = {}
    for _, poi in ipairs(all) do
      if type(poi) == "table" and (not poi.room or poi.room == room_id) then
        out[#out + 1] = poi
      end
    end
    return out
  end

  function mgr:pick_next_poi(actor, st)
    local pois = mgr:get_pois(actor)
    if #pois == 0 then return nil end
    local claimed = {}
    for aid, other_st in pairs(mgr.states) do
      if aid ~= actor.id and other_st.pending_target then
        claimed[aid] = other_st.pending_target
      end
    end
    local candidates = {}
    for _, poi in ipairs(pois) do
      local obj_id = poi.object or poi.id
      local last_t = mgr.last_object_visit[obj_id]
      local off_cd = (not last_t) or ((mgr.clock - last_t) >= mgr.object_cooldown_s)
      local sx, sy
      if type(poi.stand) == "table" then
        sx = tonumber(poi.stand.x or poi.stand[1])
        sy = tonumber(poi.stand.y or poi.stand[2])
      end
      if off_cd and sx and sy and inst.room then
        sx, sy = world.clamp_to_walkable(sx, sy, inst.room)
        local ok = M.is_spot_clear(inst, actor.id, sx, sy, claimed, {
          min_actor_sep_px = mgr.min_actor_sep_px,
          player_path_clear_px = mgr.player_path_clear_px,
        })
        if ok then
          candidates[#candidates + 1] = { poi = poi, object = obj_id, x = sx, y = sy }
        end
      end
    end
    if #candidates == 0 then return nil end
    local idx = 1 + math.floor(rand() * #candidates)
    if idx > #candidates then idx = #candidates end
    return candidates[idx]
  end

  local function send_to_poi(actor, st, pick)
    if not pick or not has_any_walk_motion(actor) then
      return false
    end
    local face_dir = resolve_poi_facing(inst.room, pick.x, pick.y, pick.poi)
    local move_dir = actor_mod.dir_from_delta(pick.x - actor.x, pick.y - actor.y, actor.dir)
    local turn_go = M.pick_turn_steps(actor, actor.dir, move_dir)
    local turn_face = M.pick_turn_steps(actor, move_dir, face_dir)

    actor.queue:clear(inst, { force = true })
    actor:clear_override()
    for _, t in ipairs(turn_go) do
      actor.queue:push({ make_turn_or_snap_action(actor, t.clip, t.flip, t.to_hub, (#turn_go >= 2) and 2 or 1) })
    end
    actor.queue:push({ actions_mod.walk(actor, pick.x, pick.y) })
    for _, t in ipairs(turn_face) do
      actor.queue:push({ make_turn_or_snap_action(actor, t.clip, t.flip, t.to_hub, (#turn_face >= 2) and 2 or 1) })
    end
    if #turn_face == 0 then
      actor.queue:push({ make_turn_or_snap_action(actor, nil, false, face_dir, 1) })
    end

    st.phase = "walking"
    st.current_poi = pick
    st.pending_target = { x = pick.x, y = pick.y }
    mgr.last_object_visit[pick.object] = mgr.clock
    log_event({ kind = "depart", actor = actor.id, object = pick.object, x = pick.x, y = pick.y, face = face_dir })
    return true
  end

  local function try_idle_variant(actor, st)
    if not st.idle_pick then return end
    local hub = norm_hub(actor.dir, "front_left")
    local is_back = (hub == "back_left" or hub == "back_right")
    local is_right = (hub == "front_right" or hub == "back_right")
    local cid, tier = st.idle_pick:pick(is_back and "back" or "front", rand)
    if not cid then return end
    local m = actor.motions and actor.motions[cid]
    if not m then
      actor:clear_override()
      actor:set_state("idle", hub)
      return
    end
    local len = (m.frames or 24) / math.max(1, m.fps or 24)
    local is_one_shot = (m.loop == false)
    local pmin = st.plain_min_s or 4.5
    local pmax = st.plain_max_s or 8.0
    local dur
    if tier == "plain" then
      dur = pmin + rand() * math.max(0, pmax - pmin)
    elseif is_one_shot then
      dur = math.max(1.5, len + 0.5)
    else
      dur = math.min(6.0, math.max(2.0, len))
    end
    actor.queue:replace_category("body", {
      make_idle_clip_action(actor, cid, is_right, dur, hub, (tier == "plain") and "rest" or "bored", is_one_shot),
    }, inst)
    log_event({ kind = "idle_tier", actor = actor.id, tier = tier, clip = cid })
  end

  function mgr:update(dt)
    local d = tonumber(dt) or 0
    if d <= 0 then return end
    mgr.clock = mgr.clock + d

    -- Tick active ambient lines (clear for locked actors, or while player is in dialog/menu/cutscene)
    local speech_suppressed = is_player_in_speech_overlay()
    for i = #mgr.ambient_lines, 1, -1 do
      local ln = mgr.ambient_lines[i]
      local lactor = inst.actors and inst.actors[ln.actor_id]
      if speech_suppressed or (lactor and is_actor_locked(lactor)) then
        table.remove(mgr.ambient_lines, i)
      else
        ln.remaining = ln.remaining - d
        if ln.remaining <= 0 then
          table.remove(mgr.ambient_lines, i)
        end
      end
    end

    if not inst.room or inst.room.id ~= mgr.room_id then
      mgr:reset_room(inst.room)
      return
    end

    for aid, st in pairs(mgr.states) do
      local actor = inst.actors and inst.actors[aid]
      local locked = is_actor_locked(actor)

      -- Optional rare-idle timer (unified for any actor that declares rare_idle data)
      if actor and st.rare_idle then
        if (st.rare_idle_cooldown_s or 0) > 0 then
          st.rare_idle_cooldown_s = math.max(0, st.rare_idle_cooldown_s - d)
        end
        if locked then
          st.no_input_timer_s = 0
        else
          st.no_input_timer_s = (st.no_input_timer_s or 0) + d
          if type(st.can_play_rare_idle) == "function" and st.can_play_rare_idle(actor, st) then
            if type(st.on_play_rare_idle) == "function" then
              st.on_play_rare_idle(actor, st)
            end
          end
        end
      end

      if actor and st.mode == "manual" then
        if locked then
          if st.idle_pick then st.idle_pick:touch() end
        elseif st.idle_pick then
          st.idle_pick:update(d)
        end
      elseif actor and st.mode == "idle_roam" then
        if locked then
          st.idle_input_timer = 0
          if st.idle_pick then st.idle_pick:touch() end
        else
          if st.idle_pick then st.idle_pick:update(d) end
          local body_busy = actor.queue and not actor.queue:is_idle()
          if actor.state == "idle" and not body_busy then
            st.idle_input_timer = (st.idle_input_timer or 0) + d
            if st.idle_input_timer >= (st.idle_timeout_s or 8.0) then
              st.idle_input_timer = 0
              mgr:roam_step(actor)
            end
          end
        end
      elseif actor and st.mode == "wallpaper" then
        -- Wallpaper NPCs stay in place (never walk), but rotate through tiered idles
        -- so they never look like a frozen cardboard cut-out.
        if locked then
          if st.idle_pick then st.idle_pick:touch() end
        else
          if st.idle_pick then st.idle_pick:update(d) end
          if actor.queue and actor.queue:is_idle() then
            try_idle_variant(actor, st)
          end
        end
      elseif actor and st.mode == "free" then
        if locked then
          if st.idle_pick then st.idle_pick:touch() end
        else
          if st.phase == "interrupted" then
            mgr:resume(aid)
          end
          if st.idle_pick then st.idle_pick:update(d) end

          if st.phase == "walking" then
            -- Safety check: if player walked right onto our destination or we finished
            if actor.queue and actor.queue:is_idle() then
              local pick = st.current_poi
              st.pending_target = nil
              st.phase = "dwelling"
              st.timer = st.dwell_min_s + rand() * math.max(0, st.dwell_max_s - st.dwell_min_s)
              if pick then
                local face_dir = resolve_poi_facing(inst.room, actor.x, actor.y, pick.poi)
                actor:set_state("idle", face_dir)
                log_event({ kind = "visit", actor = aid, object = pick.object, x = actor.x, y = actor.y, face = face_dir })
                if pick.poi.lines and #pick.poi.lines > 0 and rand() < st.speak_chance then
                  if mgr:can_speak_now(actor) then
                    local line = mgr:pick_line(aid, pick.object, pick.poi.lines)
                    if line then
                      mgr:say_ambient(actor, line, pick.object)
                    end
                  end
                end
              end
            end
          elseif st.phase == "dwelling" then
            st.timer = st.timer - d
            if actor.queue and actor.queue:is_idle() and st.timer > 5 then
              try_idle_variant(actor, st)
            end
            if st.timer <= 0 then
              st.phase = "idle"
              st.current_poi = nil
              st.timer = st.roam_min_s + rand() * math.max(0, st.roam_max_s - st.roam_min_s)
            end
          elseif st.phase == "idle" then
            st.timer = st.timer - d
            if st.timer <= 0 then
              local pick = mgr:pick_next_poi(actor, st)
              if pick and send_to_poi(actor, st, pick) then
                -- started walking to POI
              else
                if actor.queue and actor.queue:is_idle() then
                  try_idle_variant(actor, st)
                end
                st.timer = 10 + rand() * 12
              end
            elseif actor.queue and actor.queue:is_idle() then
              try_idle_variant(actor, st)
            end
          end
        end
      end
    end
  end

  return mgr
end

return M
