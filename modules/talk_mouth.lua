-- plugins/local/adm/modules/talk_mouth.lua
-- Generic ADM mouth ActionQueue sync module for talking characters.
-- ZERO game-specific character IDs, room IDs, object IDs, clip IDs, or localized strings:
-- the game supplies clip prefixes and tuning data via `inst:configure_talk_mouth(cfg)`.

local M = {}

local function default_dir_to_hub(dir, fallback)
  if type(dir) == "string" and (
    dir == "front_left" or dir == "front_right" or
    dir == "back_left" or dir == "back_right"
  ) then
    return dir
  end
  return fallback or "front_left"
end

local function ensure_state(inst, cfg)
  if not inst.talk_last_clip then inst.talk_last_clip = {} end
  if not inst.talk_log then inst.talk_log = {} end
  if inst._talk_seed == nil then
    inst._talk_seed = (cfg and cfg.seed) or 13579
  end
end

local function talk_rand(inst, cfg)
  ensure_state(inst, cfg)
  inst._talk_seed = (inst._talk_seed * 1103515245 + 12345) % 2147483648
  return inst._talk_seed / 2147483648
end

local function collect_prefix_pool(motions, prefix)
  local pool = {}
  if type(prefix) ~= "string" or prefix == "" then return pool end
  local prefix_us = prefix .. "_"
  local prefix_us_len = #prefix_us
  for cid, m in pairs(motions) do
    if type(cid) == "string" and (cid == prefix or cid:sub(1, prefix_us_len) == prefix_us) then
      if type(m) == "table" and (m.frames or 0) > 0 then
        local fps = math.max(1, m.fps or 24)
        pool[#pool + 1] = { id = cid, dur = m.frames / fps, frames = m.frames, fps = fps }
      end
    end
  end
  return pool
end

--- Collect candidate talk mouth clips for `actor` facing `hub`.
--- Returns `pool, flip_x`.
function M.talk_clip_pool(actor, hub, cfg)
  cfg = cfg or {}
  local motions = actor and actor.motions
  if type(motions) ~= "table" then return {}, false end
  local is_back = (hub == "back_left" or hub == "back_right")
  local flip_x = (hub == "front_right" or hub == "back_right")
  local front_prefix = cfg.front_prefix
  local back_prefix = cfg.back_prefix
  local prefix = is_back and back_prefix or front_prefix
  local pool = collect_prefix_pool(motions, prefix)
  if #pool == 0 and is_back then
    -- Fallback to front talk clips if actor has no back talk clips
    pool = collect_prefix_pool(motions, front_prefix)
  end
  table.sort(pool, function(a, b) return a.id < b.id end)
  return pool, flip_x
end

--- Pick a talk mouth clip avoiding consecutive repeats when possible and fitting `remaining_s`.
function M.pick_talk_clip(inst, actor, hub, remaining_s, last_clip, cfg)
  cfg = cfg or (inst and inst._talk_mouth_cfg) or {}
  local pool, flip_x = M.talk_clip_pool(actor, hub, cfg)
  if #pool == 0 then return nil, false end
  -- Forbid consecutive identical clips when more than one clip is available
  local non_repeat = {}
  for _, item in ipairs(pool) do
    if item.id ~= last_clip then
      non_repeat[#non_repeat + 1] = item
    end
  end
  if #non_repeat == 0 then non_repeat = pool end
  -- Prefer clips whose length fits the remaining line time (short lines -> short clips)
  local short_threshold_s = cfg.short_threshold_s or 2.55
  local long_margin_s = cfg.long_margin_s or 0.35
  local candidates = non_repeat
  if remaining_s and remaining_s > 0 then
    local fit = {}
    if remaining_s <= short_threshold_s then
      for _, item in ipairs(non_repeat) do
        if item.dur <= short_threshold_s then
          fit[#fit + 1] = item
        end
      end
    else
      for _, item in ipairs(non_repeat) do
        if item.dur <= remaining_s + long_margin_s then
          fit[#fit + 1] = item
        end
      end
    end
    if #fit > 0 then
      candidates = fit
    end
  end
  local idx = math.floor(talk_rand(inst, cfg) * #candidates) + 1
  if idx > #candidates then idx = #candidates end
  return candidates[idx].id, flip_x
end

--- Return the currently running mouth action on `actor`, if any.
function M.get_active_mouth(actor)
  local active = actor and actor.queue and actor.queue.active
  if not active then return nil end
  for _, a in ipairs(active) do
    if a.category == "mouth" and a.state == "running" then
      return a
    end
  end
  return nil
end

--- Build a queueable mouth action for `actor`.
function M.make_mouth_action(inst, actor, initial_clip, initial_flip, line_remaining, cfg)
  cfg = cfg or (inst and inst._talk_mouth_cfg) or {}
  ensure_state(inst, cfg)
  local dir_to_hub = cfg.dir_to_hub or default_dir_to_hub
  local default_remaining_s = cfg.default_remaining_s or 2.0
  local act = {
    kind = "mouth",
    category = "mouth",
    clip_id = initial_clip,
    flip_x = (initial_flip == true),
    speaking = true,
    finishing = false,
    speed = 1.0,
    line_remaining = line_remaining or default_remaining_s,
    clip_time = 0,
    clip_duration = 2.0,
    frames = 1,
    fps = 24,
    last_frame = 1,
    elapsed = 0,
  }
  function act:apply_clip(cid, fx, spd)
    local m = actor.motions and actor.motions[cid]
    if not m then return false end
    self.clip_id = cid
    self.flip_x = (fx == true)
    self.speed = spd or 1.0
    self.frames = math.max(1, m.frames or 1)
    self.fps = math.max(1, m.fps or 24)
    self.clip_duration = self.frames / self.fps
    self.clip_time = 0
    self.last_frame = 1
    inst.talk_last_clip[actor.id] = cid
    actor.override_clip = cid
    actor.override_flip_x = self.flip_x
    actor.override_speed = self.speed
    actor.active_clip = cid
    actor.active_flip_x = self.flip_x
    actor.anim_time = 0
    actor.frame_index = 1
    actor.frame_steps = {}
    inst.talk_log[#inst.talk_log + 1] = {
      actor = actor.id,
      event = "clip_start",
      clip = cid,
      flip_x = self.flip_x,
      frames = self.frames,
      remaining = self.line_remaining,
    }
    return true
  end
  function act:cleanup()
    actor.override_speed = nil
    actor.override_clip = nil
    actor.override_flip_x = nil
    local cid, _, fx = actor:resolve_motion(actor.state, actor.dir)
    actor.active_clip = cid
    actor.active_flip_x = fx
    actor.anim_time = 0
    actor.frame_index = 1
  end
  function act:start()
    if not self:apply_clip(initial_clip, initial_flip, 1.0) then
      return "done"
    end
    return "running"
  end
  function act:update(dt)
    local spd = self.speed or 1.0
    actor.override_speed = spd
    self.clip_time = self.clip_time + dt * spd
    local cur_frame = math.min(self.frames, math.floor(self.clip_time * self.fps) + 1)
    if cur_frame > (self.last_frame or 1) then
      self.last_frame = cur_frame
    end
    if self.line_remaining and self.line_remaining > 0 then
      self.line_remaining = math.max(0, self.line_remaining - dt)
    end
    if self.clip_time >= self.clip_duration then
      inst.talk_log[#inst.talk_log + 1] = {
        actor = actor.id,
        event = "clip_end",
        clip = self.clip_id,
        frames = self.frames,
        reached_frame = self.last_frame,
        finishing = self.finishing,
      }
      if self.speaking and not self.finishing then
        local hub = dir_to_hub(actor.dir, "front_left")
        local next_clip, next_flip = M.pick_talk_clip(inst, actor, hub, self.line_remaining, inst.talk_last_clip[actor.id], cfg)
        if next_clip and self:apply_clip(next_clip, next_flip, 1.0) then
          return "running"
        end
      end
      self:cleanup()
      inst.talk_log[#inst.talk_log + 1] = {
        actor = actor.id,
        event = "mouth_done",
        clip = self.clip_id,
      }
      return "done"
    end
    return "running"
  end
  function act:cancel()
    inst.talk_log[#inst.talk_log + 1] = {
      actor = actor.id,
      event = "mouth_cancel",
      clip = self.clip_id,
      reached_frame = self.last_frame,
    }
    self:cleanup()
  end
  return act
end

--- Speed up the active mouth clip to finish smoothly and prune queued mouth actions.
function M.finish_talk_mouth(inst, speaker_id, cfg)
  cfg = cfg or (inst and inst._talk_mouth_cfg) or {}
  ensure_state(inst, cfg)
  local act = speaker_id and inst.actors and inst.actors[speaker_id]
  if not act then return end
  local finish_speed = cfg.finish_speed or 2.0
  local mouth = M.get_active_mouth(act)
  if mouth then
    mouth.speaking = false
    mouth.finishing = true
    mouth.speed = finish_speed
    act.override_speed = finish_speed
    inst.talk_log[#inst.talk_log + 1] = {
      actor = act.id,
      event = "mouth_finish_2x",
      clip = mouth.clip_id,
      reached_frame = mouth.last_frame,
    }
  end
  -- Also prune any queued (not-yet-started) mouth actions so they never start
  -- speaking after the line has already ended and loop forever.
  if act.queue and act.queue.groups then
    for g = #act.queue.groups, 1, -1 do
      local grp = act.queue.groups[g]
      for i = #grp, 1, -1 do
        if grp[i].category == "mouth" then
          grp[i].state = "cancelled"
          table.remove(grp, i)
        end
      end
      if #grp == 0 then
        table.remove(act.queue.groups, g)
      end
    end
  end
end

--- Start or seamlessly continue mouth animation for `speaker_id`.
function M.start_talk_mouth(inst, speaker_id, remaining_s, cfg)
  cfg = cfg or (inst and inst._talk_mouth_cfg) or {}
  ensure_state(inst, cfg)
  local act = speaker_id and inst.actors and inst.actors[speaker_id]
  if not act or not act.queue then return end
  local dir_to_hub = cfg.dir_to_hub or default_dir_to_hub
  local default_remaining_s = cfg.default_remaining_s or 2.0
  local rem = remaining_s or default_remaining_s
  local mouth = M.get_active_mouth(act)
  if mouth then
    -- Never cut the currently playing clip when the line changes; just continue speaking.
    mouth.speaking = true
    mouth.finishing = false
    mouth.speed = 1.0
    mouth.line_remaining = rem
    act.override_speed = 1.0
    inst.talk_log[#inst.talk_log + 1] = {
      actor = act.id,
      event = "line_continue",
      clip = mouth.clip_id,
      reached_frame = mouth.last_frame,
      remaining = mouth.line_remaining,
    }
    return
  end
  local hub = dir_to_hub(act.dir, "front_left")
  local clip_id, flip_x = M.pick_talk_clip(inst, act, hub, rem, inst.talk_last_clip[act.id], cfg)
  if clip_id then
    act.queue:push({ M.make_mouth_action(inst, act, clip_id, flip_x, rem, cfg) })
  end
end

--- Cancel mouth actions and clear mouth overrides on all actors.
function M.cancel_all_mouths(inst)
  for _, act in pairs(inst.actors or {}) do
    if act.queue then
      act.queue:cancel_category("mouth", inst)
    end
    act.override_speed = nil
    act.override_clip = nil
    act.override_flip_x = nil
  end
end

--- Attach talk mouth helpers to an ADM game instance.
--- Config keys (all game data):
---   front_prefix         (string, e.g. talk front clip prefix)
---   back_prefix          (string, e.g. talk back clip prefix)
---   seed                 (number, default 13579)
---   short_threshold_s    (number, default 2.55)
---   long_margin_s        (number, default 0.35)
---   finish_speed         (number, default 2.0)
---   default_remaining_s  (number, default 2.0)
---   dir_to_hub           (fn(dir, fallback))
function M.attach(inst, cfg)
  cfg = cfg or {}
  inst._talk_mouth_cfg = cfg
  ensure_state(inst, cfg)

  function inst:talk_clip_pool(actor, hub)
    return M.talk_clip_pool(actor, hub, self._talk_mouth_cfg)
  end

  function inst:pick_talk_clip(actor, hub, remaining_s, last_clip)
    return M.pick_talk_clip(self, actor, hub, remaining_s, last_clip, self._talk_mouth_cfg)
  end

  function inst:get_active_mouth(actor)
    return M.get_active_mouth(actor)
  end

  function inst:make_mouth_action(actor, initial_clip, initial_flip, line_remaining)
    return M.make_mouth_action(self, actor, initial_clip, initial_flip, line_remaining, self._talk_mouth_cfg)
  end

  function inst:start_talk_mouth(speaker_id, remaining_s)
    return M.start_talk_mouth(self, speaker_id, remaining_s, self._talk_mouth_cfg)
  end

  function inst:finish_talk_mouth(speaker_id)
    return M.finish_talk_mouth(self, speaker_id, self._talk_mouth_cfg)
  end

  function inst:cancel_all_mouths()
    return M.cancel_all_mouths(self)
  end

  return inst
end

return M
