-- plugins/local/adm/modules/behavior.lua
-- Generic player behavior wiring: idle pools, autonomy roaming, and rare idle
-- lifecycle for an ADM game instance. Contains ZERO game-specific values.

local world = require("modules.world")
local motion_mod = require("modules.motion")

local M = {
  ROAM_IDLE_TIMEOUT_S = 3.0,
}

function M.build_player_idle_pools(inst, player_char_def)
  local have = inst:player() and inst:player().motions or {}
  local declared = player_char_def and player_char_def.idle_pools
  if type(declared) == "table" then
    local function keep(list)
      local out = {}
      if type(list) == "table" then
        for _, cid in ipairs(list) do
          if have[cid] then out[#out + 1] = cid end
        end
      end
      return out
    end
    local out = {}
    for tname, t in pairs(declared) do
      if type(t) == "table" then
        out[tname] = { front = keep(t.front), back = keep(t.back) }
      end
    end
    if not out.plain or #out.plain.front == 0 then
      out.plain = {
        front = keep({ "M_IDLE_FRONT_LEFT" }),
        back = keep({ "M_IDLE_BACK_LEFT", "M_IDLE_BACK_LEFT_2" }),
      }
      if #out.plain.front == 0 then out.plain.front = { "M_IDLE_FRONT_LEFT" } end
    end
    return out
  end
  return {
    plain = { front = { "M_IDLE_FRONT_LEFT" }, back = { "M_IDLE_BACK_LEFT", "M_IDLE_BACK_LEFT_2" } },
    bored = { front = { "M_IDLE_FRONT_LEFT_2" }, back = { "M_IDLE_BORED_BACK_LEFT" } },
    very_bored = { front = { "M_IDLE_BORED_STRETCH", "M_IDLE_BORED_YAWN" } },
    signature = { front = { "M_IDLE_SIGNATURE_MIRROR" } },
    sigh = { front = {}, back = {} },
  }
end

--- Attach idle pool, autonomy roam, and rare idle methods to an ADM instance.
--- Explicit opts:
---   idle_mod        (table, required) ADM idle module
---   player_char_def (table, optional) character definition for the player
--- Returns a table with explicit exported helpers: { log_rare_idle = fn }.
function M.attach(inst, opts)
  opts = opts or {}
  local idle_mod = opts.idle_mod
  local player_char_def = opts.player_char_def or {}

  local function roam_rand()
    inst._roam_seed = (inst._roam_seed * 1103515245 + 12345) % 2147483648
    return inst._roam_seed / 2147483648
  end

  local function random_walkable_point(min_dist, from_x, from_y)
    local poly = inst.room and inst.room.walk_area
    if not poly or #poly < 3 then return nil, nil end
    local min_x, max_x = math.huge, -math.huge
    local min_y, max_y = math.huge, -math.huge
    for _, pt in ipairs(poly) do
      if pt[1] < min_x then min_x = pt[1] end
      if pt[1] > max_x then max_x = pt[1] end
      if pt[2] < min_y then min_y = pt[2] end
      if pt[2] > max_y then max_y = pt[2] end
    end
    local min_d2 = (min_dist or 60) ^ 2
    for _ = 1, 200 do
      local rx = min_x + roam_rand() * (max_x - min_x)
      local ry = min_y + roam_rand() * (max_y - min_y)
      if world.is_walkable(rx, ry, inst.room) then
        local dx, dy = rx - from_x, ry - from_y
        if dx * dx + dy * dy >= min_d2 then
          return math.floor(rx + 0.5), math.floor(ry + 0.5)
        end
      end
    end
    for _ = 1, 100 do
      local rx = min_x + roam_rand() * (max_x - min_x)
      local ry = min_y + roam_rand() * (max_y - min_y)
      if world.is_walkable(rx, ry, inst.room) then
        return math.floor(rx + 0.5), math.floor(ry + 0.5)
      end
    end
    return nil, nil
  end

  local function log_rare_idle(ev)
    inst.rare_idle_log[#inst.rare_idle_log + 1] = ev
  end

  function inst:is_rare_idle_active()
    local pl = self:player()
    if not pl or not pl.queue then return false end
    for _, a in ipairs(pl.queue.active or {}) do
      if (a.kind == "rare_idle" or a.is_rare_idle == true) and a.state == "running" then
        return true
      end
    end
    for _, grp in ipairs(pl.queue.groups or {}) do
      for _, a in ipairs(grp) do
        if a.kind == "rare_idle" or a.is_rare_idle == true then
          return true
        end
      end
    end
    return false
  end

  function inst:can_play_rare_idle(play_opts)
    play_opts = play_opts or {}
    local force = (play_opts.force == true)
    local cfg = self.rare_idle_cfg
    if not cfg or not cfg.clip then return false, "no_config" end
    local pl = self:player()
    if not pl or not self.room then return false, "no_player" end
    if not (pl.motions and pl.motions[cfg.clip]) then return false, "missing_clip" end
    if self:is_rare_idle_active() then return false, "already_active" end
    local has_choices = self.dialog and self.dialog.active_choices and #self.dialog.active_choices > 0
    local busy_ui = (self.cutscene and self.cutscene:is_active())
      or (self.menu and self.menu:is_open())
      or (self.dialog and self.dialog.active)
      or has_choices
      or (self.active_door ~= nil)
    if busy_ui then return false, "busy_ui" end
    if not force then
      if (self.game_uptime_s or 0) < (tonumber(cfg.min_uptime_s) or 0) then return false, "uptime_too_low" end
      if (self.no_input_timer_s or 0) < (tonumber(cfg.min_idle_s) or 0) then return false, "idle_too_short" end
      if (self.rare_idle_cooldown_s or 0) > 0 then return false, "cooldown" end
    end
    local target_hub = motion_mod.dir_to_hub(cfg.direction or "front_left", "front_left")
    local cur_hub = motion_mod.dir_to_hub(pl.dir, "front_left")
    local turn_steps = {}
    if cur_hub ~= target_hub then
      turn_steps = motion_mod.pick_turn_steps(cur_hub, target_hub) or {}
      if #turn_steps == 0 then return false, "cannot_turn" end
      for _, st in ipairs(turn_steps) do
        if not (st.clip and pl.motions[st.clip]) then return false, "missing_turn_clip" end
      end
    end
    return true, "ok", turn_steps, target_hub
  end

  function inst:play_rare_idle(play_opts)
    play_opts = play_opts or {}
    local ok, reason, turn_steps, target_hub = self:can_play_rare_idle(play_opts)
    if not ok then
      if reason == "cannot_turn" or reason == "missing_turn_clip" then
        self.rare_idle_skip_count = (self.rare_idle_skip_count or 0) + 1
        log_rare_idle({ event = "skip", reason = reason, uptime = self.game_uptime_s, idle = self.no_input_timer_s })
        if self.dbg then self.dbg:info("[rare_idle] skip: " .. tostring(reason)) end
      end
      return false, reason
    end
    local cfg = self.rare_idle_cfg
    local pl = self:player()
    local clip_id = cfg.clip
    if not self.rare_idle_loaded then
      self:preload_motion(clip_id)
    end
    self:cancel_pending_interact()
    self.no_input_timer_s = 0
    self.idle_input_timer = 0
    self.rare_idle_cooldown_s = tonumber(cfg.cooldown_s) or 0
    self.rare_idle_play_count = (self.rare_idle_play_count or 0) + 1

    local seq = {}
    if turn_steps and #turn_steps > 0 then
      motion_mod.append_turn_actions(seq, pl, turn_steps, { is_rare_idle = true }, motion_mod.TWO_STEP_TURN_SPEED)
    end
    seq[#seq + 1] = motion_mod.make_clip_action(pl, clip_id, false, nil, target_hub, "rare_idle", {
      is_rare_idle = true,
      target_hub = target_hub,
    })
    pl.queue:cancel_category("body", self)
    for _, a in ipairs(seq) do
      pl.queue:push({ a })
    end
    log_rare_idle({
      event = "start",
      clip = clip_id,
      forced = (play_opts.force == true),
      from_dir = pl.dir,
      target_hub = target_hub,
      turns = #(turn_steps or {}),
      uptime = self.game_uptime_s,
    })
    if self.dbg then
      self.dbg:info(string.format("[rare_idle] start %s (forced=%s, turns=%d)", clip_id, tostring(play_opts.force == true), #(turn_steps or {})))
    end
    return true, "started"
  end

  inst.idle_pick = idle_mod.new(M.build_player_idle_pools(inst, player_char_def))

  function inst:configure_player_autonomy()
    local pl = self:player()
    if not pl or not self.autonomy or type(self.autonomy.register_actor) ~= "function" then
      return nil
    end
    local gs_idle = (self.game_settings and self.game_settings.idle) or {}
    local st = self.autonomy:register_actor(pl, {
      mode = self.roam_enabled and "idle_roam" or "manual",
      idle_timeout_s = self.roam_idle_timeout_s or gs_idle.roam_idle_timeout_s or 8.0,
      walk_chance = gs_idle.player_walk_chance or 0.35,
      roam_min_margin_px = gs_idle.roam_min_margin_px or 80,
      plain_min_s = gs_idle.plain_min_s or 6.0,
      plain_max_s = gs_idle.plain_max_s or 10.0,
      speed_cm_s = self.walk_speed_cm_s,
      idle_pools = M.build_player_idle_pools(self, player_char_def),
      rare_idle = self.rare_idle_cfg,
      pick_walk_target = function(min_dist, px, py)
        return random_walkable_point(min_dist, px, py)
      end,
      on_roam = function(_actor, info)
        self.last_roam_action = info.action
        if info.clip then self.last_roam_clip = info.clip end
        self._roam_history[#self._roam_history + 1] = {
          action = info.action,
          tx = info.tx,
          ty = info.ty,
          turn = info.turn,
          turns = info.turns,
          clip = info.clip,
          dur = info.dur,
          tier = info.tier,
        }
      end,
      can_play_rare_idle = function(_actor, s)
        if not self.rare_idle_cfg then return false end
        self.no_input_timer_s = s.no_input_timer_s or 0
        self.rare_idle_cooldown_s = s.rare_idle_cooldown_s or 0
        if self:is_rare_idle_active() then
          s.no_input_timer_s = 0
          return false
        end
        return self:can_play_rare_idle()
      end,
      on_play_rare_idle = function(_actor, s)
        self:play_rare_idle()
        s.no_input_timer_s = 0
        s.rare_idle_cooldown_s = self.rare_idle_cooldown_s or 0
      end,
    })
    if st and st.idle_pick then
      self.idle_pick = st.idle_pick
    end
    return st
  end

  inst:configure_player_autonomy()

  function inst:roam_step()
    if not self.autonomy or type(self.autonomy.roam_step) ~= "function" then return nil end
    return self.autonomy:roam_step(self:player())
  end

  return {
    log_rare_idle = log_rare_idle,
  }
end

return M
