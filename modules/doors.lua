-- plugins/local/adm/modules/doors.lua
-- Generic ADM door animation, exit construction, and door midground drawing module.
-- ZERO game-specific character IDs, room IDs, object IDs, clip IDs, or localized strings:
-- the game supplies all data (door tables, asset base dir, clip IDs, frame timings)
-- via `inst:configure_doors(cfg)` or module options.

local M = {}

local function resolve_asset_path(base_dir, rel)
  if type(rel) ~= "string" or rel == "" then return nil end
  if rel:match("^/") or rel:match("^%a:") then return rel end
  if type(base_dir) == "string" and base_dir ~= "" then
    return base_dir .. "/" .. rel
  end
  return rel
end

local function normalize_stand(stand)
  if type(stand) == "table" and stand[1] then
    return { x = stand[1], y = stand[2] }
  end
  return stand
end

local function sorted_door_ids(doors_data)
  local ids = {}
  for did in pairs(doors_data or {}) do
    ids[#ids + 1] = did
  end
  table.sort(ids)
  return ids
end

local function build_open_handler(hs, side, face_hub, flip_x, cfg)
  return function(game, player, _exit_def)
    local c = (game and game._doors_cfg) or cfg or {}
    local seq = {}
    local dir_to_hub = c.dir_to_hub
    local pick_turn_steps = c.pick_turn_steps
    local make_clip_action = c.make_clip_action
    local two_step_turn_speed = c.two_step_turn_speed or 2
    local open_clip_id = c.open_clip_id

    if dir_to_hub and pick_turn_steps and make_clip_action then
      local from_hub = dir_to_hub(player.dir, "front_left")
      local turn_to = pick_turn_steps(from_hub, face_hub)
      for _, st in ipairs(turn_to or {}) do
        if st.clip and player.motions and player.motions[st.clip] then
          seq[#seq + 1] = make_clip_action(player, st.clip, st.flip, nil, st.to_hub, "turn", {
            from_hub = st.from_hub,
            to_hub = st.to_hub,
            speed = (#turn_to >= 2) and two_step_turn_speed or 1,
          })
        end
      end
    end

    if hs.kind == "door" and side ~= "back" and open_clip_id and game._make_door_motion_action then
      seq[#seq + 1] = game._make_door_motion_action(player, hs.id, side, open_clip_id, flip_x, "door_open", face_hub)
    end
    return seq
  end
end

--- Build a single ADM exit definition from a hotspot and its exit spec table.
function M.build_single_exit(_room, hs, ex, cfg)
  if not hs or type(ex) ~= "table" or not ex.to then return nil end
  local side = hs.door_side or "left"
  local face_hub = hs.facing or ((side == "right") and "back_right" or "back_left")
  local flip_x = (side == "right")
  return {
    id = ex.id or ("exit_" .. tostring(hs.id)),
    hotspot = hs.id,
    rect = hs.rect,
    stand = normalize_stand(hs.stand),
    to = ex.to,
    entry = ex.entry,
    entry_dir = ex.entry_dir,
    fade_out = ex.fade_out or 0.25,
    fade_in = ex.fade_in or 0.25,
    requires = ex.requires,
    blocked = ex.blocked,
    blocked_door_motion = ex.blocked_door_motion,
    set_flags = ex.set_flags,
    give_items = ex.give_items,
    take_items = ex.take_items,
    effects = ex.effects,
    open = build_open_handler(hs, side, face_hub, flip_x, cfg),
  }
end

--- Build all ADM exit definitions for a room from its hotspots list.
function M.build_room_exits(hotspots_list, cfg)
  local exits = {}
  for _, hs in ipairs(hotspots_list or {}) do
    if type(hs.exit) == "table" and hs.exit.to then
      local built = M.build_single_exit(nil, hs, hs.exit, cfg)
      if built then
        exits[#exits + 1] = built
      end
    end
  end
  return exits
end

--- Build a lookup set of sprite-bearing door IDs in a room's hotspots list.
function M.build_room_doors_set(hotspots_list)
  local set = {}
  for _, hs in ipairs(hotspots_list or {}) do
    if hs.kind == "door" and hs.id and not hs.no_sprite then
      set[hs.id] = true
    end
  end
  return set
end

--- Return the APNG path for a door ID, or nil if absent.
function M.door_apng_path(inst, door_id, base_dir)
  local def = inst.doors_data and inst.doors_data[door_id]
  if not def or type(def.apng) ~= "string" or def.apng == "" then return nil end
  return resolve_asset_path(base_dir or (inst._doors_cfg and inst._doors_cfg.base_dir), def.apng)
end

--- Return the static frame path for a door ID and frame index, or nil if absent.
function M.door_frame_path(inst, door_id, frame_idx, base_dir)
  local def = inst.doors_data and inst.doors_data[door_id]
  if not def or type(def.frames) ~= "table" then return nil end
  local idx = math.max(0, math.min(#def.frames - 1, math.floor((tonumber(frame_idx) or 0) + 0.5)))
  local rel = def.frames[idx + 1]
  if type(rel) ~= "string" then return nil end
  return resolve_asset_path(base_dir or (inst._doors_cfg and inst._doors_cfg.base_dir), rel)
end

--- Append a door event entry to `inst.door_log`.
function M.log_door(inst, ev)
  if not inst.door_log then inst.door_log = {} end
  inst.door_log[#inst.door_log + 1] = ev
end

--- Set the current animation frame for a door, logging on change.
function M.set_door_frame(inst, door_id, frame_idx, clip_frame, max_frame)
  if not inst.doors_data or not inst.doors_data[door_id] then return end
  local hi = max_frame or (inst._doors_cfg and inst._doors_cfg.max_frame) or 8
  local f = math.max(0, math.min(hi, math.floor((tonumber(frame_idx) or 0) + 0.5)))
  if not inst.door_frames then inst.door_frames = {} end
  if inst.door_frames[door_id] ~= f then
    inst.door_frames[door_id] = f
    M.log_door(inst, { event = "door_frame", door = door_id, frame = f, clip_frame = clip_frame })
  end
end

--- Force-close every door whose current frame is non-zero.
function M.close_all_open_doors(inst, reason)
  for did, f in pairs(inst.door_frames or {}) do
    if f and f ~= 0 then
      inst.door_frames[did] = 0
      M.log_door(inst, { event = "force_close", door = did, prev_frame = f, reason = reason })
    end
  end
end

--- Create a queued door motion action (`door_open`, `door_close`, `door_rattle`).
function M.make_door_motion_action(inst, actor, door_id, door_side, clip_id, flip_x, phase, restore_hub, cfg)
  local c = cfg or inst._doors_cfg or {}
  local max_frame = c.max_frame or 8
  local open_start = c.open_start_frame or 19
  local open_end = c.open_end_frame or 39
  local close_start = c.close_start_frame or 34
  local close_end = c.close_end_frame or 53
  local dir_to_hub = c.dir_to_hub

  local act = {
    kind = phase,
    category = "body",
    door_id = door_id,
    door_side = door_side,
    clip_id = clip_id,
    speed = 1.0,
    clip_time = 0,
    clip_duration = 1.0,
    frames = 1,
    fps = 24,
    cur_frame = 1,
    cancelling = false,
    elapsed = 0,
  }
  function act:start()
    local m = actor.motions and actor.motions[clip_id]
    if not m then
      M.log_door(inst, { event = phase .. "_missing", door = door_id, clip = clip_id })
      if phase == "door_open" and door_side ~= "back" then
        M.set_door_frame(inst, door_id, max_frame, 0, max_frame)
      elseif phase == "door_close" and door_side ~= "back" then
        M.set_door_frame(inst, door_id, 0, 0, max_frame)
      end
      return "done"
    end
    self.frames = math.max(1, m.frames or 1)
    self.fps = math.max(1, m.fps or 24)
    self.clip_duration = self.frames / self.fps
    self.clip_time = 0
    self.cur_frame = 1
    actor.state = "idle"
    actor.override_clip = clip_id
    actor.override_flip_x = (flip_x == true)
    actor.override_speed = self.speed
    actor.active_clip = clip_id
    actor.active_flip_x = (flip_x == true)
    actor.anim_time = 0
    actor.frame_index = 1
    actor.frame_steps = {}
    inst.active_door = { id = door_id, side = door_side, phase = phase, cancelling = self.cancelling }
    M.log_door(inst, { event = phase .. "_start", door = door_id, clip = clip_id, flip_x = (flip_x == true), frames = self.frames })
    return "running"
  end
  function act:update(dt)
    local spd = self.speed or 1.0
    actor.override_speed = spd
    self.clip_time = self.clip_time + (dt or 0) * spd
    self.cur_frame = math.min(self.frames, math.floor(self.clip_time * self.fps) + 1)
    if not self.cancelling and door_side ~= "back" then
      if phase == "door_open" then
        if self.cur_frame <= open_start then
          M.set_door_frame(inst, door_id, 0, self.cur_frame, max_frame)
        elseif self.cur_frame >= open_end then
          M.set_door_frame(inst, door_id, max_frame, self.cur_frame, max_frame)
        else
          local t = (self.cur_frame - open_start) / math.max(1, open_end - open_start)
          M.set_door_frame(inst, door_id, math.floor(t * max_frame + 0.5), self.cur_frame, max_frame)
        end
      elseif phase == "door_close" then
        if self.cur_frame <= close_start then
          M.set_door_frame(inst, door_id, max_frame, self.cur_frame, max_frame)
        elseif self.cur_frame >= close_end then
          M.set_door_frame(inst, door_id, 0, self.cur_frame, max_frame)
        else
          local t = (self.cur_frame - close_start) / math.max(1, close_end - close_start)
          M.set_door_frame(inst, door_id, math.floor((1 - t) * max_frame + 0.5), self.cur_frame, max_frame)
        end
      end
    end
    if self.clip_time >= self.clip_duration then
      actor.override_speed = nil
      actor.override_clip = nil
      actor.override_flip_x = nil
      local hub = restore_hub or (dir_to_hub and dir_to_hub(actor.dir, "back_left")) or actor.dir or "back_left"
      actor:set_state("idle", hub)
      if self.cancelling then
        M.close_all_open_doors(inst, "cancel_2x_done")
        inst.active_door = nil
        M.log_door(inst, { event = "door_cancelled_done", door = door_id, phase = phase })
      elseif phase == "door_open" and door_side ~= "back" then
        M.set_door_frame(inst, door_id, max_frame, self.frames, max_frame)
        M.log_door(inst, { event = "door_open_done", door = door_id })
      elseif phase == "door_close" then
        if door_side ~= "back" then M.set_door_frame(inst, door_id, 0, self.frames, max_frame) end
        inst.active_door = nil
        M.log_door(inst, { event = "door_close_done", door = door_id })
        M.log_door(inst, { event = "idle", door = door_id })
      elseif phase == "door_rattle" then
        M.log_door(inst, { event = "door_rattle_done", door = door_id })
      end
      return "done"
    end
    return "running"
  end
  function act:cancel()
    actor.override_speed = nil
    actor.override_clip = nil
    actor.override_flip_x = nil
    M.close_all_open_doors(inst, "action_cancel")
    if inst.active_door and inst.active_door.id == door_id then
      inst.active_door = nil
    end
  end
  return act
end

--- Draw doors belonging to the active room (midground layer: above background, below actors).
function M.draw_doors(inst, g, load_img, load_anim_img)
  if not inst.doors_data or not (load_img or load_anim_img) then return end
  local room_data = inst.room and inst.room.data
  local doors_set = room_data and room_data.doors_set
  local draw_ids = inst._door_draw_ids or sorted_door_ids(inst.doors_data)
  local base_dir = inst._doors_cfg and inst._doors_cfg.base_dir
  for _, did in ipairs(draw_ids) do
    local def = inst.doors_data[did]
    if def and (not doors_set or doors_set[did]) then
      local df = math.max(0, math.floor((tonumber(inst.door_frames and inst.door_frames[did]) or 0) + 0.5))
      local dx, dy = math.floor((def.x or 0) + 0.5), math.floor((def.y or 0) + 0.5)
      local ap = M.door_apng_path(inst, did, base_dir)
      local drawn_door = false
      if ap and load_anim_img then
        local ah = load_anim_img(ap)
        if ah then
          g.sprite(ah, dx, dy, { frame = df })
          drawn_door = true
        end
      end
      if not drawn_door and load_img then
        local fp = M.door_frame_path(inst, did, df, base_dir)
        if fp then
          local sp = load_img(fp)
          if sp then
            g.sprite(sp, dx, dy)
          end
        end
      end
    end
  end
end

--- Preload door APNG/frame sprites via `renderer`. Returns count of preloaded sprites.
function M.preload_doors(inst, renderer)
  if not renderer or not inst.doors_data then return 0 end
  local count = 0
  local draw_ids = inst._door_draw_ids or sorted_door_ids(inst.doors_data)
  local base_dir = inst._doors_cfg and inst._doors_cfg.base_dir
  local can_anim = renderer.preload_anim and pyro and pyro.game and pyro.game.load_anim
  for _, did in ipairs(draw_ids) do
    local def = inst.doors_data[did]
    if def and type(def.apng) == "string" and can_anim then
      local ap = M.door_apng_path(inst, did, base_dir)
      if ap and renderer:preload_anim(ap) then count = count + 1 end
    elseif def and type(def.frames) == "table" and renderer.preload then
      for i = 0, #def.frames - 1 do
        local fp = M.door_frame_path(inst, did, i, base_dir)
        if fp and renderer:preload(fp) then count = count + 1 end
      end
    end
  end
  return count
end

--- Attach door & exit management methods to an ADM game instance.
function M.attach(inst, cfg)
  cfg = cfg or {}
  inst._doors_cfg = cfg
  inst._door_draw_ids = sorted_door_ids(inst.doors_data)

  function inst:door_apng_path(door_id)
    return M.door_apng_path(self, door_id, cfg.base_dir)
  end

  function inst:door_frame_path(door_id, frame_idx)
    return M.door_frame_path(self, door_id, frame_idx, cfg.base_dir)
  end

  function inst:log_door(ev)
    return M.log_door(self, ev)
  end

  function inst:set_door_frame(door_id, frame_idx, clip_frame)
    return M.set_door_frame(self, door_id, frame_idx, clip_frame, cfg.max_frame)
  end

  function inst:close_all_open_doors(reason)
    return M.close_all_open_doors(self, reason)
  end

  function inst:make_door_motion_action(actor, door_id, door_side, clip_id, flip_x, phase, restore_hub)
    return M.make_door_motion_action(self, actor, door_id, door_side, clip_id, flip_x, phase, restore_hub, cfg)
  end

  inst._make_door_motion_action = function(actor, door_id, door_side, clip_id, flip_x, phase, restore_hub)
    return M.make_door_motion_action(inst, actor, door_id, door_side, clip_id, flip_x, phase, restore_hub, cfg)
  end

  function inst:build_single_exit(room, hs, ex)
    return M.build_single_exit(room, hs, ex, cfg)
  end

  function inst:build_room_exits(hotspots_list)
    return M.build_room_exits(hotspots_list, cfg)
  end

  function inst:build_room_doors_set(hotspots_list)
    return M.build_room_doors_set(hotspots_list)
  end

  function inst:draw_doors(g, load_img, load_anim_img)
    return M.draw_doors(self, g, load_img, load_anim_img)
  end

  function inst:preload_doors(renderer)
    return M.preload_doors(self, renderer)
  end

  return inst
end

return M
