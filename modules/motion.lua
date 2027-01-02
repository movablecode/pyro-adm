-- plugins/local/adm/modules/motion.lua
-- Generic motion loading, subsampling, motion maps, walk speed measurement,
-- turn selection, and clip actions for ADM.
-- Contains ZERO game-specific values; which clip plays which role is data.

local game_loader = require("modules.game_loader")

local M = {
  TURN_MAX_FRAMES = 27,
  TURN_FPS = 30,
  TWO_STEP_TURN_SPEED = 2,
}

local ACTIVE_WALK_DIRS = {
  "front_left", "left", "back_left",
  "back_right", "right", "front_right",
}
M.ACTIVE_WALK_DIRS = ACTIVE_WALK_DIRS

local function subsample_frame_paths(paths, max_frames, reverse)
  if type(paths) ~= "table" or #paths == 0 then return nil, 0 end
  local orig_n = #paths
  local out = {}
  local count = (max_frames and max_frames > 0 and orig_n > max_frames) and max_frames or orig_n
  if count == 1 then
    out[1] = paths[reverse and orig_n or 1]
  else
    for i = 0, count - 1 do
      local idx = math.floor(1 + (orig_n - 1) * i / (count - 1) + 0.5)
      if idx < 1 then idx = 1 elseif idx > orig_n then idx = orig_n end
      if reverse then idx = orig_n - idx + 1 end
      out[#out + 1] = paths[idx]
    end
  end
  return out, orig_n
end
M.subsample_frame_paths = subsample_frame_paths

local function resolve_rel_asset(pack_dir, p)
  if pack_dir and type(p) == "string" and not p:match("^/") and not p:match("^%a:") then
    return pack_dir .. "/" .. p
  end
  return p
end
M.resolve_rel_asset = resolve_rel_asset

local function build_motion(m, pack_dir, fps_override, opts)
  opts = opts or {}
  local fps = fps_override or m.fps
  local raw_fp = m.frame_paths
  local apng_rel = (type(m.apng) == "string" and m.apng ~= "") and m.apng or nil
  local orig_frames = tonumber(m.frames) or (type(raw_fp) == "table" and #raw_fp) or 0
  local frame_indices = nil

  if apng_rel then
    local base_n = math.max(1, orig_frames)
    local idxs = {}
    for i = 1, base_n do idxs[i] = i end
    if opts.picks then
      local chosen = {}
      for i, n in ipairs(opts.picks) do chosen[i] = idxs[n] end
      idxs = chosen
    elseif opts.first then
      local cut = {}
      for i = opts.first, math.min(opts.last or #idxs, #idxs) do cut[#cut + 1] = idxs[i] end
      idxs = cut
    end
    if opts.max_frames or opts.reverse then
      idxs = subsample_frame_paths(idxs, opts.max_frames, opts.reverse)
    end
    if opts.picks or opts.first or opts.max_frames or opts.reverse then
      frame_indices = idxs
    end
    orig_frames = base_n
  elseif type(raw_fp) == "table" then
    if opts.picks then
      local chosen = {}
      for i, n in ipairs(opts.picks) do chosen[i] = raw_fp[n] end
      raw_fp = chosen
    elseif opts.first then
      local cut = {}
      for i = opts.first, math.min(opts.last or #raw_fp, #raw_fp) do cut[#cut + 1] = raw_fp[i] end
      raw_fp = cut
    end
    if opts.max_frames or opts.reverse then
      raw_fp = subsample_frame_paths(raw_fp, opts.max_frames, opts.reverse)
    end
  end

  local resolved_fp = nil
  if type(raw_fp) == "table" then
    resolved_fp = {}
    for i, fp in ipairs(raw_fp) do
      resolved_fp[i] = resolve_rel_asset(pack_dir, fp)
    end
  end
  local loop = m.loop
  if opts.loop ~= nil then loop = opts.loop end
  local out_frames = (frame_indices and #frame_indices) or (resolved_fp and #resolved_fp) or (orig_frames > 0 and orig_frames) or 1
  return {
    frames = out_frames,
    orig_frames = orig_frames,
    subsampled_frames = (frame_indices and #frame_indices) or (resolved_fp and #resolved_fp) or 0,
    fps = fps,
    loop = loop,
    lazy_load = (m.lazy_load == true),
    allow_flip = m.allow_flip,
    w = m.w,
    h = m.h,
    anchor_x = m.anchor_x,
    anchor_y = m.anchor_y,
    foot_contacts = m.foot_contacts,
    move_cm_per_frame = m.move_cm_per_frame,
    move_px_per_frame = m.move_px_per_frame,
    apng = apng_rel and resolve_rel_asset(pack_dir, apng_rel) or nil,
    frame_indices = frame_indices,
    frame_paths = resolved_fp,
  }
end
M.build_motion = build_motion

local DEFAULT_TURN_SPECS = {
  { clip_id = "M_TURN_FL_TO_FR", key = "turn_front_left_to_front_right_v2", fallback_key = "turn_front_left_to_front_right" },
  { clip_id = "M_TURN_FL_TO_BL", key = "turn_front_left_to_back_left" },
  { clip_id = "M_TURN_BL_TO_BR", key = "turn_back_left_to_back_right" },
  { clip_id = "M_TURN_BL_TO_FL", key = "turn_front_left_to_back_left", reverse = true },
}

function M.build_motions_map(manifest, pack_dir, motion_roles, opts)
  opts = opts or {}
  local ms = (manifest and manifest.motions) or {}
  local default_fps = (manifest and manifest.fps) or 24
  local roles = type(motion_roles) == "table" and motion_roles or {}
  local out = {}
  local function map(clip_id, key, mopts)
    if key and ms[key] then
      local clip_fps = ms[key].fps or default_fps
      out[clip_id] = build_motion(ms[key], pack_dir, clip_fps, mopts)
    end
  end

  -- Walks
  map("M_WALK_LEFT", roles.walk_left or "walk_left")
  map("M_WALK_FRONT_LEFT", roles.walk_front_left or "walk_front_left")
  map("M_WALK_BACK_LEFT", roles.walk_back_left or "walk_back_left")
  map("M_WALK_FRONT", roles.walk_front or "walk_front")
  map("M_WALK_START_FRONT_LEFT", roles.walk_start_front_left or "walk_start_front_left", { loop = false })
  map("M_WALK_STOP_FRONT_LEFT", roles.walk_stop_front_left or "walk_stop_front_left", { loop = false })
  map("M_WALK_START_BACK_LEFT", roles.walk_start_back_left or "walk_start_back_left", { loop = false })
  map("M_WALK_STOP_BACK_LEFT", roles.walk_stop_back_left or "walk_stop_back_left", { loop = false })

  -- Idles
  map("M_IDLE_FRONT_LEFT", roles.standing_front_left or "idle_front_left_1")
  if roles.sigh_front_left then
    map("M_IDLE_SIGH", roles.sigh_front_left)
  end
  map("M_IDLE_PLAIN_BREATHE", roles.idle_plain_breathe or "idle_plain_breathe")
  map("M_IDLE_PLAIN_SHIFT", roles.idle_plain_shift or "idle_plain_shift")
  map("M_IDLE_PLAIN_GLANCE", roles.idle_plain_glance or "idle_plain_glance")
  map("M_IDLE_PLAIN_SMILE", roles.idle_plain_smile or "idle_plain_smile")
  map("M_IDLE_FRONT_LEFT_2", roles.idle_front_left_2 or "idle_front_left_2")
  map("M_IDLE_BACK_LEFT", roles.idle_back_left_1 or "idle_back_left_1")
  map("M_IDLE_BACK_LEFT_2", roles.idle_back_left_2 or "idle_back_left_2")
  map("M_IDLE_BORED_1", roles.idle_bored_1 or "idle_bored_1")
  map("M_IDLE_BORED_2", roles.idle_bored_2 or "idle_bored_2")
  map("M_IDLE_BORED_STRETCH", roles.idle_bored_stretch or "idle_bored_stretch")
  map("M_IDLE_BORED_YAWN", roles.idle_bored_yawn or "idle_bored_yawn")
  map("M_IDLE_BORED_BACK_LEFT", roles.idle_bored_back_left or "idle_bored_back_left")
  map("M_IDLE_SIGNATURE_MIRROR", roles.idle_signature_mirror or "idle_signature_mirror")
  map("M_IDLE_SIGNATURE_DANCE", roles.idle_signature_dance or "idle_signature_dance", { loop = false })

  -- Talks
  map("M_TALK_FRONT_LEFT", roles.talk_front_left_a or "talk_front_left_a", { loop = false })
  map("M_TALK_FRONT_LEFT_B", roles.talk_front_left_b or "talk_front_left_b", { loop = false })
  map("M_TALK_FRONT_LEFT_C", roles.talk_front_left_c or "talk_front_left_c", { loop = false })
  map("M_TALK_FRONT_LEFT_D", roles.talk_front_left_d or "talk_front_left_d", { loop = false })
  map("M_TALK_FRONT_LEFT_E", roles.talk_front_left_e or "talk_front_left_e", { loop = false })
  map("M_TALK_FRONT_LEFT_F", roles.talk_front_left_f or "talk_front_left_f", { loop = false })
  map("M_TALK_FRONT_LEFT_G", roles.talk_front_left_g or "talk_front_left_g", { loop = false })
  map("M_TALK_FRONT_LEFT_H", roles.talk_front_left_h or "talk_front_left_h", { loop = false })
  map("M_TALK_BACK_LEFT", roles.talk_back_left_a or "talk_back_left_a", { loop = false })
  map("M_TALK_BACK_LEFT_B", roles.talk_back_left_b or "talk_back_left_b", { loop = false })
  map("M_TALK_BACK_LEFT_C", roles.talk_back_left_c or "talk_back_left_c", { loop = false })

  -- Doors
  map("M_DOOR_RATTLE", roles.door_rattle_back_left or "door_rattle_back_left", { loop = false })
  map("M_DOOR_OPEN", roles.door_open_back_left or "door_open_back_left", { loop = false })
  map("M_DOOR_CLOSE", roles.door_close_back_left or "door_close_back_left", { loop = false })

  -- Extra role mappings from data (character motion_roles.clips = { CLIP_ID = manifest_key or { key = ..., loop = ... } })
  if type(roles.clips) == "table" then
    for clip_id, spec in pairs(roles.clips) do
      if type(spec) == "string" then
        map(clip_id, spec)
      elseif type(spec) == "table" and spec.key then
        map(clip_id, spec.key, spec)
      end
    end
  end

  -- Turns (subsampled for responsive direction changes; frame trims come from character data if present)
  local turn_fps = opts.turn_fps or roles.turn_fps or M.TURN_FPS
  local turn_max = opts.turn_max_frames or roles.turn_max_frames or M.TURN_MAX_FRAMES
  local turn_overrides = (type(roles.turns) == "table") and roles.turns or {}
  for _, spec in ipairs(DEFAULT_TURN_SPECS) do
    local ov = turn_overrides[spec.clip_id] or {}
    local key = ov.key or spec.key
    if not ms[key] and spec.fallback_key and ms[spec.fallback_key] then
      key = spec.fallback_key
    end
    if ms[key] then
      local reverse = ov.reverse
      if reverse == nil then reverse = spec.reverse end
      out[spec.clip_id] = build_motion(ms[key], pack_dir, ov.fps or turn_fps, {
        first = ov.first,
        last = ov.last,
        picks = ov.picks,
        max_frames = ov.max_frames or turn_max,
        loop = false,
        reverse = reverse,
      })
    end
  end

  -- Expose all one-shot story action clips (category == "action") by manifest key
  for k, v in pairs(ms) do
    if not out[k] and type(v) == "table" and v.category == "action" then
      out[k] = build_motion(v, pack_dir, v.fps or default_fps, { loop = (v.loop == true) })
    end
  end
  return out
end

function M.build_npc_motions(npc_id, manifest_tbl, pack_dir, motion_roles)
  local out = {}
  local c = manifest_tbl and manifest_tbl.characters and manifest_tbl.characters[npc_id]
  local cm = c and c.motions
  if type(cm) ~= "table" then return out end
  local default_fps = (manifest_tbl and manifest_tbl.fps) or 24
  local roles = type(motion_roles) == "table" and motion_roles or {}
  local map_defs = {
    -- idles (loop)
    { "M_IDLE_FRONT_LEFT",       roles.standing_front_left or "idle_front_left_1", true },
    { "M_IDLE_PLAIN_BREATHE",    "idle_plain_breathe", true },
    { "M_IDLE_FRONT_LEFT_2",     "idle_front_left_2", true },
    { "M_IDLE_BACK_LEFT",        "idle_back_left_1", true },
    { "M_IDLE_BACK_LEFT_2",      "idle_back_left_2", true },
    { "M_IDLE_BORED_1",          "idle_bored_1", true },
    { "M_IDLE_BORED_2",          "idle_bored_2", true },
    { "M_IDLE_BORED_GLASSES",    "idle_bored_glasses", true },
    { "M_IDLE_BORED_BACK_LEFT",  "idle_bored_back_left", true },
    -- walks (loop)
    { "M_WALK_FRONT_LEFT",       "walk_front_left", true },
    { "M_WALK_BACK_LEFT",        "walk_back_left", true },
    { "M_WALK_LEFT",             "walk_left", true },
    { "M_WALK_FRONT",            "walk_front", true },
    -- walk start/stop (one-shot)
    { "M_WALK_START_FRONT_LEFT", "walk_start_front_left", false },
    { "M_WALK_STOP_FRONT_LEFT",  "walk_stop_front_left", false },
    { "M_WALK_START_BACK_LEFT",  "walk_start_back_left", false },
    { "M_WALK_STOP_BACK_LEFT",   "walk_stop_back_left", false },
    -- turns (one-shot)
    { "M_TURN_FL_TO_FR",         "turn_front_left_to_front_right", false },
    { "M_TURN_FL_TO_BL",         "turn_front_left_to_back_left", false },
    { "M_TURN_BL_TO_BR",         "turn_back_left_to_back_right", false },
    -- talks (one-shot)
    { "M_TALK_FRONT_LEFT",       "talk_front_left_a", false },
    { "M_TALK_FRONT_LEFT_B",     "talk_front_left_b", false },
    { "M_TALK_FRONT_LEFT_C",     "talk_front_left_c", false },
    { "M_TALK_FRONT_LEFT_D",     "talk_front_left_d", false },
    { "M_TALK_FRONT_LEFT_E",     "talk_front_left_e", false },
    { "M_TALK_FRONT_LEFT_F",     "talk_front_left_f", false },
    { "M_TALK_FRONT_LEFT_G",     "talk_front_left_g", false },
    { "M_TALK_FRONT_LEFT_H",     "talk_front_left_h", false },
    { "M_TALK_BACK_LEFT",        "talk_back_left_a", false },
    { "M_TALK_BACK_LEFT_B",      "talk_back_left_b", false },
    { "M_TALK_BACK_LEFT_C",      "talk_back_left_c", false },
  }
  for _, row in ipairs(map_defs) do
    local cid, key, loop_flag = row[1], row[2], row[3]
    if cm[key] then
      out[cid] = build_motion(cm[key], pack_dir, cm[key].fps or default_fps, { loop = loop_flag })
    end
  end
  if cm.turn_front_left_to_back_left then
    out.M_TURN_BL_TO_FL = build_motion(
      cm.turn_front_left_to_back_left,
      pack_dir,
      cm.turn_front_left_to_back_left.fps or default_fps,
      { loop = false, reverse = true }
    )
  end
  for k, v in pairs(cm) do
    if not out[k] and type(v) == "table" and v.category == "action" then
      out[k] = build_motion(v, pack_dir, v.fps or default_fps, { loop = (v.loop == true) })
    end
  end
  return out
end

function M.build_walk_transitions(manifest, enabled)
  local tr = (manifest and manifest.transitions) or {}
  return {
    enabled = (enabled ~= false),
    max_loop_scale = 0.15,
    start_stop = {
      front_left = { start_clip = "M_WALK_START_FRONT_LEFT", stop_clip = "M_WALK_STOP_FRONT_LEFT" },
      back_left  = { start_clip = "M_WALK_START_BACK_LEFT",  stop_clip = "M_WALK_STOP_BACK_LEFT" },
    },
    walk_pairs = tr.walk_pairs or {},
    turn_to_walk = tr.turn_to_walk or {},
  }
end

function M.dir_to_hub(dir, fallback_hub)
  if dir == "front_left" or dir == "front_right" or dir == "back_left" or dir == "back_right" then
    return dir
  end
  if dir == "left" then return "front_left" end
  if dir == "right" then return "front_right" end
  local right_side = (fallback_hub == "front_right" or fallback_hub == "back_right")
  if dir == "front" then return right_side and "front_right" or "front_left" end
  if dir == "back" then return right_side and "back_right" or "back_left" end
  return fallback_hub or "front_left"
end

function M.dir_side(dir)
  if dir == "right" or dir == "front_right" or dir == "back_right" then
    return "right"
  end
  if dir == "left" or dir == "front_left" or dir == "back_left" then
    return "left"
  end
  return nil
end

function M.hub_side(hub)
  return M.dir_side(hub) or "left"
end

function M.pick_turn_steps(from_dir, to_dir)
  local from_hub = M.dir_to_hub(from_dir, "front_left")
  local to_hub = M.dir_to_hub(to_dir, from_hub)
  if from_hub == to_hub then
    return {}, to_hub
  end
  if from_hub == "front_left" and to_hub == "front_right" then
    return {
      { clip = "M_TURN_FL_TO_FR", flip = false, from_hub = "front_left", to_hub = "front_right" },
    }, to_hub
  elseif from_hub == "front_right" and to_hub == "front_left" then
    return {
      { clip = "M_TURN_FL_TO_FR", flip = true, from_hub = "front_right", to_hub = "front_left" },
    }, to_hub
  elseif from_hub == "back_left" and to_hub == "back_right" then
    return {
      { clip = "M_TURN_BL_TO_BR", flip = false, from_hub = "back_left", to_hub = "back_right" },
    }, to_hub
  elseif from_hub == "back_right" and to_hub == "back_left" then
    return {
      { clip = "M_TURN_BL_TO_BR", flip = true, from_hub = "back_right", to_hub = "back_left" },
    }, to_hub
  elseif from_hub == "front_left" and to_hub == "back_left" then
    return {
      { clip = "M_TURN_FL_TO_BL", flip = false, from_hub = "front_left", to_hub = "back_left" },
    }, to_hub
  elseif from_hub == "front_right" and to_hub == "back_right" then
    return {
      { clip = "M_TURN_FL_TO_BL", flip = true, from_hub = "front_right", to_hub = "back_right" },
    }, to_hub
  elseif from_hub == "back_left" and to_hub == "front_left" then
    return {
      { clip = "M_TURN_BL_TO_FL", flip = false, from_hub = "back_left", to_hub = "front_left" },
    }, to_hub
  elseif from_hub == "back_right" and to_hub == "front_right" then
    return {
      { clip = "M_TURN_BL_TO_FL", flip = true, from_hub = "back_right", to_hub = "front_right" },
    }, to_hub
  elseif from_hub == "front_left" and to_hub == "back_right" then
    return {
      { clip = "M_TURN_FL_TO_FR", flip = false, from_hub = "front_left", to_hub = "front_right" },
      { clip = "M_TURN_FL_TO_BL", flip = true, from_hub = "front_right", to_hub = "back_right" },
    }, to_hub
  elseif from_hub == "front_right" and to_hub == "back_left" then
    return {
      { clip = "M_TURN_FL_TO_FR", flip = true, from_hub = "front_right", to_hub = "front_left" },
      { clip = "M_TURN_FL_TO_BL", flip = false, from_hub = "front_left", to_hub = "back_left" },
    }, to_hub
  elseif from_hub == "back_left" and to_hub == "front_right" then
    return {
      { clip = "M_TURN_BL_TO_FL", flip = false, from_hub = "back_left", to_hub = "front_left" },
      { clip = "M_TURN_FL_TO_FR", flip = false, from_hub = "front_left", to_hub = "front_right" },
    }, to_hub
  elseif from_hub == "back_right" and to_hub == "front_left" then
    return {
      { clip = "M_TURN_BL_TO_FL", flip = true, from_hub = "back_right", to_hub = "front_right" },
      { clip = "M_TURN_FL_TO_FR", flip = true, from_hub = "front_right", to_hub = "front_left" },
    }, to_hub
  end
  return {}, to_hub
end

function M.pick_turn_clip(from_dir, to_dir)
  local steps, to_hub = M.pick_turn_steps(from_dir, to_dir)
  local first = steps[1]
  if not first then
    return nil, false, to_hub
  end
  return first.clip, first.flip, to_hub
end

function M.make_clip_action(actor, clip_id, flip_x, duration_s, restore_hub, kind_label, meta)
  local act = {
    kind = kind_label or "clip",
    category = "body",
    clip_id = clip_id,
    duration = duration_s or 0.5,
    elapsed = 0,
    start = function(self)
      local m = actor.motions and actor.motions[clip_id]
      if not m then return "done" end
      actor.state = "idle"
      actor.override_clip = clip_id
      actor.override_flip_x = (flip_x == true)
      actor.active_clip = clip_id
      actor.active_flip_x = (flip_x == true)
      actor.anim_time = 0
      actor.frame_index = 1
      actor.frame_steps = {}
      self.elapsed = 0
      actor.override_speed = self.speed
      if not duration_s then
        local fps = math.max(1, m.fps or 24)
        self.duration = math.max(0.05, (m.frames or 1) / fps / (self.speed or 1))
      end
      return "running"
    end,
    update = function(self, _dt)
      if self.elapsed >= self.duration then
        actor.override_speed = nil
        actor.override_clip = nil
        actor.override_flip_x = nil
        if kind_label == "turn" then
          actor.last_turn_key = clip_id .. ((flip_x == true) and "_flip" or "")
        end
        if restore_hub then
          actor:set_state("idle", restore_hub)
        else
          local cid, _, fx = actor:resolve_motion("idle", actor.dir)
          actor.active_clip = cid
          actor.active_flip_x = fx
          actor.anim_time = 0
          actor.frame_index = 1
        end
        return "done"
      end
      return "running"
    end,
    cancel = function()
      actor.override_speed = nil
      actor.override_clip = nil
      actor.override_flip_x = nil
    end,
  }
  if meta then
    for k, v in pairs(meta) do
      act[k] = v
    end
  end
  return act
end

function M.append_turn_actions(out, player, steps, extra_meta, two_step_speed)
  if not steps then return end
  local spd = two_step_speed or M.TWO_STEP_TURN_SPEED
  for _, step in ipairs(steps) do
    if step.clip and player.motions and player.motions[step.clip] then
      local meta = {
        from_hub = step.from_hub,
        to_hub = step.to_hub,
        from_side = M.hub_side(step.from_hub),
        to_side = M.hub_side(step.to_hub),
        speed = (#steps >= 2) and spd or 1,
      }
      if extra_meta then
        for k, v in pairs(extra_meta) do meta[k] = v end
      end
      out[#out + 1] = M.make_clip_action(player, step.clip, step.flip, nil, step.to_hub, "turn", meta)
    end
  end
end

local function motion_has_frames(m)
  if type(m) ~= "table" then return false end
  if type(m.apng) == "string" and m.apng ~= "" then return true end
  if type(m.frame_paths) == "table" and #m.frame_paths > 0 then return true end
  if type(m.path) == "string" and m.path ~= "" then return true end
  return false
end
M.motion_has_frames = motion_has_frames

function M.compute_walk_speed_cm_s(manifest)
  local wm = manifest and manifest.motions and manifest.motions.walk_left
  local move_cm = wm and wm.move_cm_per_frame
  if type(move_cm) ~= "table" or #move_cm == 0 then
    return nil
  end
  local sum_cm = 0
  for _, cm in ipairs(move_cm) do
    sum_cm = sum_cm + (tonumber(cm) or 0)
  end
  local fps = (wm and wm.fps) or (manifest and manifest.fps) or 24
  return sum_cm * fps / #move_cm
end

function M.compute_character_walk_speed(manifest, char_id)
  local cmotions = manifest and manifest.characters and manifest.characters[char_id] and manifest.characters[char_id].motions
  if type(cmotions) ~= "table" then return nil, nil end
  local wm = cmotions.walk_left or cmotions.walk_front_left or cmotions.walk_back_left
  if not wm then return nil, nil end
  local fps = tonumber(wm.fps) or (manifest and tonumber(manifest.fps)) or 24
  local speed_px_s, speed_cm_s = nil, nil
  if type(wm.move_px_per_frame) == "table" and #wm.move_px_per_frame > 0 then
    local sum_px = 0
    for _, p in ipairs(wm.move_px_per_frame) do
      local dx = tonumber(p.dx) or 0
      local dy = tonumber(p.dy) or 0
      sum_px = sum_px + math.sqrt(dx * dx + dy * dy)
    end
    if sum_px > 0 then
      speed_px_s = sum_px * fps / #wm.move_px_per_frame
    end
  end
  if type(wm.move_cm_per_frame) == "table" and #wm.move_cm_per_frame > 0 then
    local sum_cm = 0
    for _, cm in ipairs(wm.move_cm_per_frame) do
      sum_cm = sum_cm + (tonumber(cm) or 0)
    end
    if sum_cm > 0 then
      speed_cm_s = sum_cm * fps / #wm.move_cm_per_frame
    end
  end
  return speed_px_s, speed_cm_s
end

function M.validate_walk_directions(actor, actor_mod)
  local errors = {}
  local motions = (actor and actor.motions) or {}
  for _, dir in ipairs(ACTIVE_WALK_DIRS) do
    local exact_cid = actor_mod.clip_id("walk", dir)
    local exact_m = motions[exact_cid]
    if motion_has_frames(exact_m) then
      -- OK: exact clip
    else
      local canon_d, needs_flip = actor_mod.canonical_dir(dir)
      if needs_flip then
        local canon_cid = actor_mod.clip_id("walk", canon_d)
        local cm = motions[canon_cid]
        if not cm then
          errors[#errors + 1] = string.format(
            "%s: missing %s and flip source %s", dir, exact_cid, canon_cid
          )
        elseif cm.allow_flip == false or (cm.flip_gives and cm.flip_gives ~= dir) then
          errors[#errors + 1] = string.format(
            "%s: missing %s and %s does not allow flip", dir, exact_cid, canon_cid
          )
        elseif not motion_has_frames(cm) then
          errors[#errors + 1] = string.format(
            "%s: flip source %s has no frames", dir, canon_cid
          )
        end
      else
        if exact_m then
          errors[#errors + 1] = string.format(
            "%s: %s has no frames", dir, exact_cid
          )
        else
          errors[#errors + 1] = string.format(
            "%s: missing %s", dir, exact_cid
          )
        end
      end
    end
  end
  return #errors == 0, errors
end

function M.report_walk_errors(inst, errors)
  inst.walk_errors = errors or {}
  local tag = "[" .. tostring((inst.pack and inst.pack.id) or "game") .. "]"
  for _, msg in ipairs(inst.walk_errors) do
    local line = tag .. " WALK MOTION ERROR: " .. msg
    if io and io.stderr then
      io.stderr:write(line .. "\n")
      io.stderr:flush()
    end
    if inst.dbg then
      inst.dbg:info(line)
    end
  end
end

function M.character_motions_ready(npc_id, manifest_tbl, req_list, base_dir)
  local c = manifest_tbl and manifest_tbl.characters and manifest_tbl.characters[npc_id]
  local cm = c and c.motions
  if type(cm) ~= "table" then return false end
  for _, mkey in ipairs(req_list or {}) do
    local entry = cm[mkey]
    local fp = nil
    if entry and type(entry.apng) == "string" and entry.apng ~= "" then
      fp = entry.apng
    elseif entry and type(entry.frame_paths) == "table" and #entry.frame_paths > 0 then
      fp = entry.frame_paths[1]
    end
    if not fp then
      return false
    end
    if base_dir and not fp:match("^/") and not fp:match("^%a:") then
      fp = base_dir .. "/" .. fp
    end
    if not game_loader.file_exists(fp) then
      return false
    end
  end
  return true
end

function M.make_scale_cfg(place, manifest)
  local cam = place and place.camera
  assert(type(cam) == "table", "place requires 'camera' table")
  local wm = manifest and manifest.motions and manifest.motions.walk_left
  local fig_h = (manifest and manifest.figure_height_px) or place.figure_height_px or 360
  return {
    mode = "camera",
    camera = {
      width = place.width,
      height = place.height,
      pitch_deg = cam.pitch_deg,
      height_cm = cam.height_cm,
      fov_deg = cam.fov_deg,
    },
    actor_height_cm = place.actor_height_cm or (wm and wm.height_cm) or 170,
    figure_height_px = fig_h,
  }
end

return M
