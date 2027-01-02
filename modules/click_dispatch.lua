-- plugins/local/adm/modules/click_dispatch.lua
-- Generic ADM click dispatch, context-menu execution, and pending interaction helpers.
-- ZERO game-specific character IDs, room IDs, object IDs, clip IDs, or localized strings:
-- the game supplies all data (verbs, lines, ids, menu entries, clip names, timing constants)
-- via `inst:configure_click_dispatch(cfg)` or module options.

local actions = require("modules.actions")
local actor_mod = require("modules.actor")
local hotspot_mod = require("modules.hotspot")
local presentation_mod = require("modules.presentation")
local projection_mod = require("modules.projection")
local world = require("modules.world")

local M = {}

local REFUSAL_RATE_LIMIT_S = 1.0
local MAX_REFUSAL_MEM_LOG = 100

local function format_state_snapshot(inst)
  local pl = inst and inst.player and inst:player()
  local locks_pop, locks_push = "", ""
  if pl and pl.queue and type(pl.queue.locks_summary) == "function" then
    local s = pl.queue:locks_summary()
    locks_pop = table.concat(s.pop or {}, ",")
    locks_push = table.concat(s.push or {}, ",")
  end
  local dlg_active = (inst and inst.dialog and inst.dialog.active) and true or false
  local dlg_hold = (inst and inst.dialog and inst.dialog.hold_active) and true or false
  local ch_n = (inst and inst.dialog and inst.dialog.active_choices and #inst.dialog.active_choices) or 0
  local hold_parts = {}
  if inst and inst.dialog and type(inst.dialog.hold_participants) == "table" then
    for id, v in pairs(inst.dialog.hold_participants) do
      if v then hold_parts[#hold_parts + 1] = tostring(id) end
    end
    table.sort(hold_parts)
  end
  local chain_id = (inst and inst.dialog and type(inst.dialog.current_chain) == "function" and inst.dialog:current_chain())
    or (inst and inst.dialog and inst.dialog._gen) or 0
  local sess_id = (inst and inst.dialog and inst.dialog.session and not inst.dialog.session.closed and inst.dialog.session.id) or "none"
  local talk_npc = (inst and inst.active_talk_npc) or "none"
  local door_phase = (inst and inst.active_door and inst.active_door.phase) or "none"
  local door_id = (inst and inst.active_door and inst.active_door.id) or "none"
  local modal = (inst and inst.modal_play and type(inst.modal_play.is_open) == "function" and inst.modal_play:is_open())
    and tostring(inst.modal_play.scene_id or "open") or "none"
  local held = (inst and inst.inventory_drawer and type(inst.inventory_drawer.has_held_item) == "function" and inst.inventory_drawer:has_held_item())
    and tostring(inst.inventory_drawer:get_held_item() or "yes") or "none"
  local menu_open = (inst and inst.menu and type(inst.menu.is_open) == "function" and inst.menu:is_open()) and true or false
  local cs_open = (inst and inst.cutscene and type(inst.cutscene.is_active) == "function" and inst.cutscene:is_active()) and true or false
  local intro_open = (inst and inst.intro_card and type(inst.intro_card.is_active) == "function" and inst.intro_card:is_active()) and true or false
  local expr_open = (inst and inst.expression_cut and type(inst.expression_cut.is_active) == "function" and inst.expression_cut:is_active()) and true or false
  local ending_open = (inst and inst.ending_screen and type(inst.ending_screen.is_active) == "function" and inst.ending_screen:is_active()) and true or false
  local turn_wait = (inst and inst._pending_talk_turn ~= nil) and true or false
  local act_blk = (inst and inst._active_act_blocking) and true or false
  return string.format(
    "pop=[%s] push=[%s] dialog=%s hold=%s hold_by=[%s] chain=%s session=%s npc=%s choices=%d door=%s(%s) modal=%s held=%s menu=%s cutscene=%s intro=%s expr_cut=%s ending=%s turn_wait=%s act_blocking=%s",
    locks_pop, locks_push, tostring(dlg_active), tostring(dlg_hold),
    table.concat(hold_parts, ","), tostring(chain_id), tostring(sess_id), tostring(talk_npc),
    ch_n, tostring(door_id), tostring(door_phase), modal, held,
    tostring(menu_open), tostring(cs_open), tostring(intro_open),
    tostring(expr_open), tostring(ending_open), tostring(turn_wait), tostring(act_blk)
  )
end

local function wall_clock_str()
  if os and type(os.date) == "function" then
    return os.date("%Y-%m-%d %H:%M:%S")
  end
  return "0000-00-00 00:00:00"
end

function M.resolve_refusal_log_path(inst)
  if inst and inst.click_refusal_log_path == false then
    return nil
  end
  if inst and type(inst.click_refusal_log_path) == "string" and inst.click_refusal_log_path ~= "" then
    return inst.click_refusal_log_path
  end
  if not (pyro and pyro.game) then
    return nil
  end
  if inst and type(inst.settings_path) == "string" and inst.settings_path ~= "" then
    local dir = inst.settings_path:match("^(.*)[/\\][^/\\]+$")
    if dir and dir ~= "" then
      return dir .. "/click_refusals.log"
    end
  end
  return "click_refusals.log"
end

function M.log_click_refusal(inst, reason, x, y, extra)
  if not inst then return false end
  local now = tonumber(inst.game_uptime_s) or (inst.loop and tonumber(inst.loop.time)) or os.time()
  local rkey = tostring(reason or "unknown")
  inst._refusal_last_t = inst._refusal_last_t or {}
  local last = inst._refusal_last_t[rkey]
  if last ~= nil and (now - last) >= 0 and (now - last) < REFUSAL_RATE_LIMIT_S then
    return false
  end
  inst._refusal_last_t[rkey] = now
  local state_s = format_state_snapshot(inst)
  local pos_s = (x ~= nil and y ~= nil) and string.format(" pos=(%d,%d)", math.floor(tonumber(x) or 0), math.floor(tonumber(y) or 0)) or ""
  local extra_s = extra and (" " .. tostring(extra)) or ""
  local wall_s = wall_clock_str()
  local line = string.format("[%s t=%.2f] reason=%s%s%s | %s", wall_s, now, rkey, pos_s, extra_s, state_s)
  inst.click_refusal_log = inst.click_refusal_log or {}
  inst.click_refusal_log[#inst.click_refusal_log + 1] = { t = now, wall = wall_s, reason = rkey, x = x, y = y, line = line }
  if #inst.click_refusal_log > MAX_REFUSAL_MEM_LOG then
    table.remove(inst.click_refusal_log, 1)
  end
  local path = M.resolve_refusal_log_path(inst)
  if path and io and type(io.open) == "function" then
    local f = io.open(path, "a")
    if f then
      if not inst._refusal_session_logged then
        inst._refusal_session_logged = true
        local start_wall = inst._refusal_session_start or wall_s
        f:write(string.format("=== session start %s (t=%.2f) ===\n", start_wall, now))
      end
      f:write(line .. "\n")
      f:close()
    end
  end
  return true
end

local function get_active_turn(player)
  local active = player and player.queue and player.queue.active
  if not active then return nil end
  for _, a in ipairs(active) do
    if a.kind == "turn" and a.state == "running" then
      return a
    end
  end
  return nil
end

local function cancel_pending_category(q, cat)
  if not q or not q.groups then return 0 end
  local cancelled = 0
  for g = #q.groups, 1, -1 do
    local grp = q.groups[g]
    for i = #grp, 1, -1 do
      local a = grp[i]
      if a.category == cat and not a.uninterruptible then
        a.state = "cancelled"
        table.remove(grp, i)
        cancelled = cancelled + 1
      end
    end
    if #grp == 0 then
      table.remove(q.groups, g)
    end
  end
  return cancelled
end

local function get_active_door_action(player)
  local active = player and player.queue and player.queue.active
  if not active then return nil end
  for _, a in ipairs(active) do
    if (a.kind == "door_rattle" or a.kind == "door_open" or a.kind == "door_close") and a.state == "running" then
      return a
    end
  end
  return nil
end

local function hub_side(hub)
  if hub == "front_right" or hub == "back_right" then return "right" end
  return "left"
end

local function default_dir_to_hub(dir, fallback)
  return actor_mod.dir_to_hub and actor_mod.dir_to_hub(dir, fallback) or dir or fallback or "front_left"
end

local function default_target_hub_from_pos(px, py, tx, ty)
  local dx = (tx or 0) - (px or 0)
  local dy = (ty or 0) - (py or 0)
  local right = dx >= 0
  local back = dy < -10
  if back then return right and "back_right" or "back_left" end
  return right and "front_right" or "front_left"
end

local function plan_first_walk_dir(inst, player, tx, ty, start_dir)
  local plan = actions.plan_walk(player, tx, ty, inst.room, start_dir, inst.actors)
  if plan.empty or plan.arrived then
    return nil
  end
  return plan.first_dir
end

local function object_hub(inst, px, py, hs)
  local r = hs.rect
  return actor_mod.object_facing_dir(px, py, {
    x = (hs.center and hs.center.x) or (r.x + r.w / 2),
    base = hs.base or (r.y + r.h),
    face = hs.face or hs.facing,
  }, {
    back_cm = inst.room and inst.room.look_back_cm,
    depth_of = function(y)
      local cam = inst.room and inst.room.scale and inst.room.scale.camera
      return cam and projection_mod.y_to_z(y, cam)
    end,
  })
end

local function find_npc_def(inst, npc_id)
  for _, npc in ipairs((inst.interact_data and inst.interact_data.npcs) or {}) do
    if npc.id == npc_id then return npc end
  end
  if inst.character_interact and type(inst.character_interact.get) == "function" then
    local cdef = inst.character_interact:get(npc_id)
    if cdef then return cdef end
  end
  if inst.actor_defs and inst.actor_defs[npc_id] then
    return inst.actor_defs[npc_id]
  end
  return nil
end

--- Attach click/menu execution methods to an ADM game instance.
--- `cfg` carries all game-specific data and optional hooks:
---   stand_near_px        (number, default 24)
---   hover_click_duration (number, default 2.5)
---   two_step_turn_speed  (number, default 2)
---   default_event_id     (string or nil)
---   door_clips           ({ rattle=..., open=..., close=... })
---   blocked_door_act_clip (string or nil)
---   dir_to_hub           (fn(dir, fallback) -> hub)
---   pick_turn_steps      (fn(from_hub, to_hub) -> steps, target_hub)
---   target_hub_from_pos  (fn(px, py, tx, ty) -> hub)
---   make_clip_action     (fn(actor, clip_id, flip_x, duration_s, restore_hub, kind_label, meta))
---   log_door             (fn(ev))
---   close_all_open_doors (fn(reason))
---   log_rare_idle        (fn(ev))
---   play_lines           (fn(lines, speaker, on_done))
function M.attach(inst, cfg)
  cfg = cfg or {}
  inst._click_cfg = cfg
  inst._refusal_session_start = inst._refusal_session_start or wall_clock_str()

  local function get_cfg()
    return inst._click_cfg or cfg
  end

  local function dir_to_hub(dir, fallback)
    local c = get_cfg()
    if c.dir_to_hub then return c.dir_to_hub(dir, fallback) end
    return default_dir_to_hub(dir, fallback)
  end

  local function pick_turn_steps(from_hub, to_hub)
    local c = get_cfg()
    if c.pick_turn_steps then return c.pick_turn_steps(from_hub, to_hub) end
    return {}, to_hub
  end

  local function target_hub_from_pos(px, py, tx, ty)
    local c = get_cfg()
    if c.target_hub_from_pos then return c.target_hub_from_pos(px, py, tx, ty) end
    return default_target_hub_from_pos(px, py, tx, ty)
  end

  local function append_turn_actions(out, player, steps, extra_meta)
    local c = get_cfg()
    if not steps or not c.make_clip_action then return end
    local two_step_spd = c.two_step_turn_speed or 2
    for _, step in ipairs(steps) do
      if step.clip and player.motions and player.motions[step.clip] then
        local meta = {
          from_hub = step.from_hub,
          to_hub = step.to_hub,
          from_side = hub_side(step.from_hub),
          to_side = hub_side(step.to_hub),
          speed = (#steps >= 2) and two_step_spd or 1,
        }
        if extra_meta then
          for k, v in pairs(extra_meta) do meta[k] = v end
        end
        out[#out + 1] = c.make_clip_action(player, step.clip, step.flip, nil, step.to_hub, "turn", meta)
      end
    end
  end

  local function log_door(ev)
    local c = get_cfg()
    if c.log_door then
      c.log_door(ev)
    elseif inst.door_log then
      inst.door_log[#inst.door_log + 1] = ev
    end
  end

  local function close_all_open_doors(reason)
    local c = get_cfg()
    if c.close_all_open_doors then c.close_all_open_doors(reason) end
  end

  local function log_rare_idle(ev)
    local c = get_cfg()
    if c.log_rare_idle then
      c.log_rare_idle(ev)
    elseif inst.rare_idle_log then
      inst.rare_idle_log[#inst.rare_idle_log + 1] = ev
    end
  end

  local function play_lines(lines, speaker, on_done)
    local c = get_cfg()
    local fn = c.play_lines or inst._play_lines
    if fn then return fn(lines, speaker, on_done) end
    if on_done then on_done() end
    return false
  end

  local function make_door_motion_action(player, door_id, door_side, clip_id, flip_x, phase, restore_hub)
    if inst._make_door_motion_action then
      return inst._make_door_motion_action(player, door_id, door_side, clip_id, flip_x, phase, restore_hub)
    end
    return {
      kind = phase,
      category = "body",
      door_id = door_id,
      door_side = door_side,
      clip_id = clip_id,
      start = function() return "done" end,
      update = function() return "done" end,
    }
  end

  local function door_clip(kind)
    local clips = get_cfg().door_clips
    return clips and clips[kind] or nil
  end

  local DEFAULT_FAST_WALK_FACTOR = 1.6
  local DEFAULT_FAST_WALK_WINDOW_S = 0.35
  local DEFAULT_FAST_WALK_PX = 12

  local function get_fast_walk_factor()
    if inst.dock and type(inst.dock.get_fast_walk_factor) == "function" then
      return inst.dock:get_fast_walk_factor(inst)
    end
    local c = get_cfg()
    local f = tonumber(inst.fast_walk_factor) or tonumber(c.fast_walk_factor_default) or tonumber(c.fast_walk_factor) or DEFAULT_FAST_WALK_FACTOR
    if f < 1.0 then f = 1.0 end
    return f
  end

  local function has_walk_in_queue(player)
    local q = player and player.queue
    if not q then return false end
    if q.active then
      for _, a in ipairs(q.active) do
        if a.kind == "walk" and a.state ~= "done" and a.state ~= "cancelled" then
          return true
        end
      end
    end
    if q.groups then
      for _, grp in ipairs(q.groups) do
        for _, a in ipairs(grp) do
          if a.kind == "walk" then
            return true
          end
        end
      end
    end
    return false
  end

  local function upgrade_turn_action(a, player, factor)
    if a.fast_walk_applied then return false end
    local base_spd = a.speed or 1
    local new_spd = base_spd * factor
    a.speed = new_spd
    a.fast_walk = true
    a.fast_walk_applied = true
    if a.state == "running" then
      local rem = math.max(0, (a.duration or 0) - (a.elapsed or 0))
      a.duration = (a.elapsed or 0) + rem / factor
      if player then
        player.override_speed = new_spd
      end
    end
    return true
  end

  local function upgrade_walk_sequence(player, factor)
    local q = player and player.queue
    if not q then return false end
    local upgraded = false
    if q.active then
      for _, a in ipairs(q.active) do
        if a.state == "running" then
          if a.kind == "walk" and type(a.set_fast) == "function" then
            a:set_fast(factor)
            upgraded = true
          elseif a.kind == "turn" then
            if upgrade_turn_action(a, player, factor) then
              upgraded = true
            end
          end
        end
      end
    end
    if q.groups then
      for _, grp in ipairs(q.groups) do
        local stop_scan = false
        for _, a in ipairs(grp) do
          if a.kind == "walk" and type(a.set_fast) == "function" then
            a.fast_walk = true
            a.speed_mult = factor
            upgraded = true
          elseif a.kind == "turn" then
            if upgrade_turn_action(a, player, factor) then
              upgraded = true
            end
          else
            -- Stop at interaction/door/exit action following the walk
            stop_scan = true
          end
        end
        if stop_scan then break end
      end
    end
    return upgraded
  end

  inst.get_fast_walk_factor = function() return get_fast_walk_factor() end
  inst.upgrade_fast_walk = function(self_inst, factor)
    local pl = self_inst and self_inst:player() or inst:player()
    if not pl then return false end
    return upgrade_walk_sequence(pl, factor or get_fast_walk_factor())
  end

  function inst:cancel_pending_interact()
    self.pending_interact = nil
    local pl = self:player()
    if pl and pl.queue and pl.queue.groups then
      for g = #pl.queue.groups, 1, -1 do
        local grp = pl.queue.groups[g]
        for i = #grp, 1, -1 do
          local k = grp[i].kind
          if k == "script" or k == "pending_talk" or k == "pending_look" then
            table.remove(grp, i)
          end
        end
        if #grp == 0 then table.remove(pl.queue.groups, g) end
      end
    end
  end

  function inst:stop_player_for_menu()
    local player = self:player()
    self.idle_input_timer = 0
    self:cancel_pending_interact()
    if self.active_door then
      close_all_open_doors("menu_open")
      self.active_door = nil
    end
    if player then
      if player.queue then
        player.queue:cancel_category("body", self)
        player.queue:cancel_category("mouth", self)
      end
      player.override_speed = nil
      player.override_clip = nil
      player.override_flip_x = nil
      player:set_state("idle", dir_to_hub(player.dir, "front_left"))
    end
  end

  function inst:execute_menu_item(item, hit)
    if not item or not hit or not hit.target then return false, "no_target" end
    local player = self:player()
    if not player or not self.room then return false, "no_player" end
    local c = get_cfg()
    local stand_near = c.stand_near_px or 24
    local action = tostring(item.action or ""):lower()
    local tgt = hit.target
    local is_actor = (hit.kind == "actor")
    local cx_t = is_actor and tgt.x or ((tgt.center and tgt.center.x) or (tgt.rect.x + tgt.rect.w / 2))
    local cy_t = is_actor and tgt.y or ((tgt.center and tgt.center.y) or (tgt.rect.y + tgt.rect.h / 2))

    local function refuse_if_push_locked(op_name)
      if player.is_push_locked and player:is_push_locked() then
        if player.queue and player.queue._refuse_push then
          player.queue:_refuse_push(op_name, "player_input", self)
        end
        M.log_click_refusal(self, "push_locked", cx_t, cy_t, "op=" .. tostring(op_name))
        return true
      end
      return false
    end

    if action == "look" then
      if is_actor then
        local lines = (type(self.get_character_look_lines) == "function" and self:get_character_look_lines(tgt.id)) or { tostring(tgt.name or tgt.id) .. "." }
        local face_p = target_hub_from_pos(player.x, player.y, tgt.x, tgt.y)
        player:set_state("idle", face_p)
        play_lines(lines, self.player_id)
        return true, "look_actor:" .. tostring(tgt.id)
      end
      return self:dispatch_click(cx_t, cy_t, "LOOK")
    elseif action == "open" then
      return self:dispatch_click(cx_t, cy_t, "USE")
    elseif action == "talk" then
      if is_actor then
        if refuse_if_push_locked("menu_talk") then
          return false, "push_locked"
        end
        local npc_id = tgt.id
        local node_id = item.node or "start"
        if self.interrupt_npc then
          self:interrupt_npc(npc_id, player)
        end
        local tx, ty
        if type(self.get_character_talk_stand) == "function" then
          tx, ty = self:get_character_talk_stand(tgt, player)
        else
          tx, ty = world.clamp_to_walkable(tgt.x + (player.x < tgt.x and -110 or 110), tgt.y, self.room)
        end
        local dist = math.sqrt((player.x - tx) ^ 2 + (player.y - ty) ^ 2)
        local seq = {}
        local from_hub = dir_to_hub(player.dir, "front_left")
        local walk_mark = nil
        if dist > stand_near then
          local target_dir = plan_first_walk_dir(self, player, tx, ty, from_hub)
          if self.enable_click_turns and target_dir then
            local turn_steps, target_hub = pick_turn_steps(from_hub, target_dir)
            if target_hub ~= from_hub then
              append_turn_actions(seq, player, turn_steps)
            end
          end
          walk_mark = { x = tx, y = ty, t = 0 }
          player.speed_cm_s = self.walk_speed_cm_s
          seq[#seq + 1] = actions.walk(player, tx, ty)
        end
        seq[#seq + 1] = {
          kind = "pending_talk",
          category = "body",
          npc_id = npc_id,
          start = function()
            self.pending_interact = nil
            self:play_talk_node(npc_id, node_id)
            return "done"
          end,
          update = function() return "done" end,
          cancel = function()
            if self.pending_interact and self.pending_interact.id == npc_id then
              self.pending_interact = nil
            end
          end,
        }
        player.queue:cancel_category("body", self)
        local pushed_ok = true
        for _, a in ipairs(seq) do
          local ok_p = player.queue:push({ a })
          if not ok_p then pushed_ok = false; break end
        end
        if not pushed_ok then
          self.pending_interact = nil
          M.log_click_refusal(self, "push_failed", cx_t, cy_t, "op=menu_talk")
          return false, "push_locked"
        end
        self.pending_interact = { kind = "talk", id = npc_id }
        if walk_mark then self.click_mark = walk_mark end
        return true, "talk:" .. npc_id .. ":" .. node_id
      end
      return self:dispatch_click(cx_t, cy_t, "LOOK")
    elseif action == "say" then
      if refuse_if_push_locked("menu_say") then
        return false, "push_locked"
      end
      local lines = item.lines or {}
      local stand_x, stand_y = player.x, player.y
      if is_actor then
        if type(self.get_character_talk_stand) == "function" then
          stand_x, stand_y = self:get_character_talk_stand(tgt, player)
        else
          local npc_def = find_npc_def(self, tgt.id)
          local ts = (npc_def and npc_def.talk_stand) or { tgt.x - 110, tgt.y }
          stand_x, stand_y = world.clamp_to_walkable(ts[1], ts[2], self.room)
        end
      elseif tgt.stand and #tgt.stand >= 2 then
        stand_x, stand_y = world.clamp_to_walkable(tgt.stand[1], tgt.stand[2], self.room)
      end
      local from_hub = dir_to_hub(player.dir, "front_left")
      local seq = {}
      local walk_mark = nil
      local dist = math.sqrt((player.x - stand_x) ^ 2 + (player.y - stand_y) ^ 2)
      if dist > stand_near then
        local target_dir = plan_first_walk_dir(self, player, stand_x, stand_y, from_hub)
        if self.enable_click_turns and target_dir then
          local turn_steps, target_hub = pick_turn_steps(from_hub, target_dir)
          if target_hub ~= from_hub then
            append_turn_actions(seq, player, turn_steps)
            from_hub = target_hub
          end
        end
        walk_mark = { x = stand_x, y = stand_y, t = 0 }
        player.speed_cm_s = self.walk_speed_cm_s
        seq[#seq + 1] = actions.walk(player, stand_x, stand_y)
      end
      local face_hub = (not is_actor and tgt.rect) and object_hub(self, stand_x, stand_y, tgt)
          or target_hub_from_pos(stand_x, stand_y, cx_t, cy_t)
      local turn_to = pick_turn_steps(from_hub, face_hub)
      if #turn_to > 0 then
        append_turn_actions(seq, player, turn_to)
      end
      if item.motion == "rattle" and not is_actor then
        local side = tgt.door_side or "back"
        local rattle_clip = item.clip or door_clip("rattle")
        seq[#seq + 1] = make_door_motion_action(player, tgt.id, side, rattle_clip, side == "right", "door_rattle", face_hub)
      end
      local say_lines = lines
      seq[#seq + 1] = {
        kind = "pending_menu_say",
        category = "body",
        target_id = tgt.id,
        start = function()
          self.pending_interact = nil
          player:set_state("idle", face_hub)
          self:apply_effects(item)
          if #say_lines > 0 then
            play_lines(say_lines, self.player_id)
          end
          return "done"
        end,
        update = function() return "done" end,
        cancel = function()
          if self.pending_interact and self.pending_interact.id == tgt.id then
            self.pending_interact = nil
          end
        end,
      }
      player.queue:cancel_category("body", self)
      local pushed_ok = true
      for _, a in ipairs(seq) do
        local ok_p = player.queue:push({ a })
        if not ok_p then pushed_ok = false; break end
      end
      if not pushed_ok then
        self.pending_interact = nil
        M.log_click_refusal(self, "push_failed", cx_t, cy_t, "op=menu_say")
        return false, "push_locked"
      end
      self.pending_interact = { kind = "menu_say", id = tgt.id, label = item.label }
      if walk_mark then self.click_mark = walk_mark end
      return true, "menu_say:" .. tostring(tgt.id)
    elseif action == "event" then
      local ev_id = item.event_id or c.default_event_id
      if not ev_id then return false, "no_event_id" end
      if item.walk and not is_actor and tgt.stand and #tgt.stand >= 2 then
        local stand_x, stand_y = world.clamp_to_walkable(tgt.stand[1], tgt.stand[2], self.room)
        local dist = math.sqrt((player.x - stand_x) ^ 2 + (player.y - stand_y) ^ 2)
        if dist > stand_near then
          if refuse_if_push_locked("menu_event_walk") then
            return false, "push_locked"
          end
          local seq = {}
          local walk_mark = { x = stand_x, y = stand_y, t = 0 }
          player.speed_cm_s = self.walk_speed_cm_s
          seq[#seq + 1] = actions.walk(player, stand_x, stand_y)
          local face_hub = tgt.rect and object_hub(self, stand_x, stand_y, tgt)
              or target_hub_from_pos(stand_x, stand_y, cx_t, cy_t)
          seq[#seq + 1] = {
            kind = "pending_event",
            category = "body",
            target_id = tgt.id,
            start = function()
              self.pending_interact = nil
              player:set_state("idle", face_hub)
              self:play_event(ev_id)
              return "done"
            end,
            update = function() return "done" end,
            cancel = function()
              if self.pending_interact and self.pending_interact.id == tgt.id then
                self.pending_interact = nil
              end
            end,
          }
          player.queue:cancel_category("body", self)
          local pushed_ok = true
          for _, a in ipairs(seq) do
            local ok_p = player.queue:push({ a })
            if not ok_p then pushed_ok = false; break end
          end
          if not pushed_ok then
            self.pending_interact = nil
            M.log_click_refusal(self, "push_failed", cx_t, cy_t, "op=menu_event_walk")
            return false, "push_locked"
          end
          self.pending_interact = { kind = "event", id = tgt.id, event_id = ev_id }
          self.click_mark = walk_mark
          return true, "menu_event_walk:" .. tostring(ev_id)
        end
      end
      return self:play_event(ev_id)
    elseif action == "modal" then
      local modal_id = item.modal_id or tgt.modal
      if not modal_id then return false, "no_modal_id" end
      local open_opts = item.page and { page = item.page } or nil
      if item.walk and not is_actor and tgt.stand and #tgt.stand >= 2 then
        local stand_x, stand_y = world.clamp_to_walkable(tgt.stand[1], tgt.stand[2], self.room)
        local dist = math.sqrt((player.x - stand_x) ^ 2 + (player.y - stand_y) ^ 2)
        if dist > stand_near then
          if refuse_if_push_locked("menu_modal_walk") then
            return false, "push_locked"
          end
          local seq = {}
          local walk_mark = { x = stand_x, y = stand_y, t = 0 }
          player.speed_cm_s = self.walk_speed_cm_s
          seq[#seq + 1] = actions.walk(player, stand_x, stand_y)
          local face_hub = tgt.rect and object_hub(self, stand_x, stand_y, tgt)
              or target_hub_from_pos(stand_x, stand_y, cx_t, cy_t)
          seq[#seq + 1] = {
            kind = "pending_modal",
            category = "body",
            target_id = tgt.id,
            start = function()
              self.pending_interact = nil
              player:set_state("idle", face_hub)
              self:open_modal(modal_id, open_opts)
              return "done"
            end,
            update = function() return "done" end,
            cancel = function()
              if self.pending_interact and self.pending_interact.id == tgt.id then
                self.pending_interact = nil
              end
            end,
          }
          player.queue:cancel_category("body", self)
          local pushed_ok = true
          for _, a in ipairs(seq) do
            local ok_p = player.queue:push({ a })
            if not ok_p then pushed_ok = false; break end
          end
          if not pushed_ok then
            self.pending_interact = nil
            M.log_click_refusal(self, "push_failed", cx_t, cy_t, "op=menu_modal_walk")
            return false, "push_locked"
          end
          self.pending_interact = { kind = "modal", id = tgt.id, modal_id = modal_id }
          self.click_mark = walk_mark
          return true, "menu_modal_walk:" .. tostring(modal_id)
        end
      end
      return self:open_modal(modal_id, open_opts)
    end
    return false, "unknown_action"
  end

  function inst:open_context_menu(x, y, hit)
    if not hit or not hit.target then return false, "no_target" end
    local tgt = hit.target
    local menu_items = nil
    local title = tgt.name or tgt.label or tgt.id
    if hit.kind == "actor" then
      if type(self.get_character_menu) == "function" then
        menu_items = self:get_character_menu(tgt.id)
      else
        local npc_def = find_npc_def(self, tgt.id)
        menu_items = npc_def and npc_def.menu
      end
      if self.character_interact and type(self.character_interact.get_name) == "function" then
        title = self.character_interact:get_name(tgt.id, self, tgt)
      else
        local npc_def = find_npc_def(self, tgt.id)
        title = (npc_def and npc_def.name) or title
      end
    elseif hit.kind == "hotspot" then
      menu_items = tgt.menu
    end
    if type(menu_items) ~= "table" or #menu_items == 0 then
      return false, "no_menu"
    end
    menu_items = self:filter_menu_items(menu_items)
    if #menu_items == 0 then
      return false, "no_menu"
    end
    self:stop_player_for_menu()
    local W = (self.room and self.room.width) or 1280
    local H = (self.room and self.room.height) or 720
    self.menu:open({
      x = x,
      y = y,
      title = title,
      target = hit,
      inst = self,
      items = menu_items,
      screen_w = W,
      screen_h = H,
      on_select = function(selected_item, selected_hit)
        self:execute_menu_item(selected_item, selected_hit)
      end,
      on_close = function()
        self:update_hover_cursor()
      end,
    })
    if self.hover_pos then
      self.menu:on_mouse_move(self.hover_pos.x, self.hover_pos.y, self.hover_inside)
    end
    self:update_hover_cursor()
    return true, "menu_open:" .. tostring(tgt.id)
  end

  function inst:dispatch_click(x, y, verb_override)
    if self:is_transitioning() then
      if verb_override ~= "RIGHT" then M.log_click_refusal(self, "transitioning", x, y) end
      return true, "transitioning"
    end
    if self.idle_pick then self.idle_pick:touch() end
    local player = self:player()
    if not player or not self.room then
      if verb_override ~= "RIGHT" then M.log_click_refusal(self, "no_player", x, y) end
      return false, "no_player"
    end
    local c = get_cfg()
    local stand_near = c.stand_near_px or 24
    local hover_click_dur = c.hover_click_duration or 2.5
    self.idle_input_timer = 0
    self.no_input_timer_s = 0
    if self.autonomy and self.autonomy.touch_input then self.autonomy:touch_input(self.player_id) end
    local W = self.room.width or 1280
    local H = self.room.height or 720
    local g_ref = (pyro and pyro.game) or nil
    local has_mouse_move = (g_ref and type(g_ref.on_mouse_move) == "function")

    -- -2. If ending screen is active, block ALL world input and route to ending screen.
    if self.ending_screen and self.ending_screen:is_active() then
      local btn = (verb_override == "RIGHT") and "right" or "left"
      local _, reason = self.ending_screen:on_mouse(x, y, btn, true, self)
      return true, tostring(reason or "ending_screen")
    end

    -- -1.5. If character intro card is active, block ALL input; click skips immediately.
    if self.intro_card and self.intro_card:is_active() then
      local btn = (verb_override == "RIGHT") and "right" or "left"
      self.intro_card:on_mouse(x, y, btn, true, self)
      return true, "intro_card_skip"
    end

    -- -1. If cutscene is active, block ALL world input; click advances to next step.
    if self.cutscene and self.cutscene:is_active() then
      local btn = (verb_override == "RIGHT") and "right" or "left"
      self.cutscene:on_mouse(x, y, btn, true)
      return true, "cutscene_advance"
    end

    -- -0.8. If a blocking one-shot act step is running, click skips it cleanly (when skippable).
    if self._active_act_blocking and self._active_act_action then
      if self._active_act_action.skippable ~= false then
        self._active_act_action:skip(self)
        return true, "act_skip"
      end
      if verb_override ~= "RIGHT" then M.log_click_refusal(self, "act_blocking", x, y) end
      return true, "act_blocking"
    end

    -- -0.5. If rare idle dance is playing (or turning to start it), cancel immediately and react normally.
    if self.is_rare_idle_active and self:is_rare_idle_active() then
      player.queue:cancel_category("body", self)
      player.override_speed = nil
      player.override_clip = nil
      player.override_flip_x = nil
      player:set_state("idle", dir_to_hub(player.dir, "front_left"))
      self.rare_idle_interrupt_count = (self.rare_idle_interrupt_count or 0) + 1
      log_rare_idle({ event = "interrupted_by_click", x = x, y = y, uptime = self.game_uptime_s })
      if self.dbg then self.dbg:info("[rare_idle] interrupted by click") end
    end

    -- 0. If context menu is open, route ALL clicks exclusively to the menu.
    if self.menu and self.menu:is_open() then
      local btn = (verb_override == "RIGHT") and "right" or "left"
      local _, reason = self.menu:on_mouse(x, y, btn, true)
      self:update_hover_cursor()
      return true, "menu:" .. tostring(reason)
    end

    -- 0.05. If modal_play mini-room is open, route ALL clicks to it (blocks walking & world).
    if self.modal_play and self.modal_play:is_open() then
      local btn = (verb_override == "RIGHT") and "right" or "left"
      local _, reason = self.modal_play:on_mouse(x, y, btn, true, self)
      return true, tostring(reason or "modal_play")
    end

    -- 0.1. Corner dock modal / confirm / fan layer (blocks ALL world clicks while open).
    if self.dock then
      local btn = (verb_override == "RIGHT") and "right" or "left"
      local consumed_dock, dock_reason = self.dock:on_mouse(x, y, btn, true, self)
      if consumed_dock then
        self:update_hover_cursor()
        return true, tostring(dock_reason)
      end
    end

    -- 0.25. Inventory drawer layer (below pie menu & cutscene, above world & dialogs).
    if self.inventory_drawer then
      local btn = (verb_override == "RIGHT") and "right" or "left"
      local consumed, dr_reason = self.inventory_drawer:on_mouse(x, y, btn, true, self)
      if consumed then
        self:update_hover_cursor()
        return true, tostring(dr_reason)
      end
      -- Holding an item + left click on hotspot/NPC -> use item on target (or rotating refusal line).
      if self.inventory_drawer:has_held_item() and btn == "left" then
        local hit_use = hotspot_mod.pick(x, y, self.room, self.actors, self.player_id)
        if hit_use.kind == "actor" or hit_use.kind == "hotspot" then
          local held_id = self.inventory_drawer:get_held_item()
          local action_item = self.inventory_drawer:find_use_action(self, held_id, hit_use)
          if action_item then
            self.inventory_drawer:release_item(self)
            local ok_act, act_r = self:execute_menu_item(action_item, hit_use)
            return ok_act, "use_item:" .. tostring(held_id) .. "->" .. tostring(hit_use.target and hit_use.target.id) .. ":" .. tostring(act_r)
          else
            local tgt_id = hit_use.target and hit_use.target.id
            self.inventory_drawer:refuse_item(held_id, tgt_id, self)
            return true, "use_item_refused:" .. tostring(held_id) .. "->" .. tostring(tgt_id)
          end
        end
        M.log_click_refusal(self, "held_floor_noop", x, y)
        return true, "held_floor_noop"
      end
    end

    -- 0.4. If choice list is open, route clicks to the choice menu (blocks radial menu & floor walk).
    --      Right click picks the choice marked `exit = true` (if any); otherwise does nothing.
    local active_choices = self.dialog and self.dialog.active_choices
    if active_choices and #active_choices > 0 then
      if verb_override == "RIGHT" then
        for i, ch in ipairs(active_choices) do
          if type(ch) == "table" and ch.exit == true then
            self.dialog:choose(i)
            return true, "choice_exit:" .. tostring(i)
          end
        end
        M.log_click_refusal(self, "choice_waiting", x, y)
      return true, "choice_waiting"
      end
      local idx = presentation_mod.hit_choice(x, y, active_choices, W, H, self.dialog.choice_anchor, nil, g_ref)
      if idx then
        self.dialog:choose(idx)
        return true, "choice:" .. tostring(idx)
      end
      M.log_click_refusal(self, "choice_waiting", x, y)
      return true, "choice_waiting"
    end

    -- 0.5. Right click outside an open menu:
    --      on actor/hotspot -> open radial menu (stops walking/roaming);
    --      on empty floor -> do nothing.
    if verb_override == "RIGHT" then
      local hit_rmb = hotspot_mod.pick(x, y, self.room, self.actors, self.player_id)
      if hit_rmb.kind == "actor" or hit_rmb.kind == "hotspot" then
        local ok, r = self:open_context_menu(x, y, hit_rmb)
        if ok then return true, r end
      end
      return true, "floor_right_noop"
    end

    -- 1.9. If waiting for participants to turn before starting a conversation,
    --      flush the turn so clicking starts line 1 cleanly instead of being refused
    --      by the dialog hold's push lock or walking away.
    if self._pending_talk_turn and type(self.flush_pending_talk_turn) == "function" then
      self:flush_pending_talk_turn()
      return true, "talk_turn_flush"
    end

    -- Player clicks are just another pusher: refused while push-locked.
    if not self.dialog or not self.dialog.active then
      if player.is_push_locked and player:is_push_locked() then
        if player.queue and player.queue._refuse_push then
          player.queue:_refuse_push("click", "player_input", self)
        end
        M.log_click_refusal(self, "push_locked", x, y)
        return false, "push_locked"
      end
    end

    -- 2. If dialogue is active:
    --    during door_say, clicking floor cancels/closes door and walks; otherwise advance line.
    if self.dialog and self.dialog.active then
      if self.active_door and self.active_door.phase == "door_say" then
        local preview_hit = hotspot_mod.pick(x, y, self.room, self.actors, self.player_id)
        local is_same_door_use = (
          preview_hit.kind == "hotspot"
          and preview_hit.target
          and preview_hit.target.kind == "door"
          and preview_hit.target.id == self.active_door.id
          and verb_override ~= "RIGHT"
          and verb_override ~= "LOOK"
        )
        local is_other_door_use = (
          preview_hit.kind == "hotspot"
          and preview_hit.target
          and preview_hit.target.kind == "door"
          and preview_hit.target.id ~= self.active_door.id
          and verb_override ~= "RIGHT"
          and verb_override ~= "LOOK"
        )
        if is_same_door_use then
          local d_id = self.active_door.id
          local d_side = self.active_door.side or "back"
          local d_hs = preview_hit.target
          local d_face_hub = d_hs.facing or ((d_side == "right") and "back_right" or "back_left")
          local d_flip_x = (d_side == "right")
          log_door({ event = "close_during_say", door = d_id })
          if type(self.dialog.cancel) == "function" then
            self.dialog:cancel()
          else
            self.dialog:finish()
          end
          for _, act in pairs(self.actors or {}) do
            if act.queue then act.queue:cancel_category("mouth", self) end
            act.override_speed = nil
            act.override_clip = nil
            act.override_flip_x = nil
          end
          cancel_pending_category(player.queue, "body")
          if player.queue.active then
            for i = #player.queue.active, 1, -1 do
              if player.queue.active[i].kind == "door_say" then
                table.remove(player.queue.active, i)
              end
            end
          end
          self.pending_interact = nil
          if d_side == "back" then
            self.active_door = nil
            player:set_state("idle", d_face_hub)
            log_door({ event = "idle", door = d_id })
          else
            self.active_door = { id = d_id, side = d_side, phase = "door_close", cancelling = false }
            player.queue:push({ make_door_motion_action(player, d_id, d_side, door_clip("close"), d_flip_x, "door_close", d_face_hub) })
          end
          return true, "door_close_request:" .. d_id
        elseif preview_hit.kind == "floor" or is_other_door_use then
          local d_id = self.active_door.id
          log_door({ event = "cancel_during_say", door = d_id })
          if type(self.dialog.cancel) == "function" then
            self.dialog:cancel()
          else
            self.dialog:finish()
          end
          for _, act in pairs(self.actors or {}) do
            if act.queue then act.queue:cancel_category("mouth", self) end
            act.override_speed = nil
            act.override_clip = nil
            act.override_flip_x = nil
          end
          cancel_pending_category(player.queue, "body")
          if player.queue.active then
            for i = #player.queue.active, 1, -1 do
              if player.queue.active[i].kind == "door_say" then
                table.remove(player.queue.active, i)
              end
            end
          end
          close_all_open_doors("cancel_during_say")
          self.active_door = nil
          player:set_state("idle", dir_to_hub(player.dir, "back_left"))
          -- fall through to floor walk below
        else
          self.dialog:advance()
          return true, "dialog_advance"
        end
      else
        self.dialog:advance()
        return true, "dialog_advance"
      end
    end

    -- 3. Fallback hover label on click ONLY on older pyro without on_mouse_move
    if not has_mouse_move then
      local lbl = self.hover_label_at and self:hover_label_at(x, y)
      if lbl then
        self.hover_label = lbl
        self.hover_label_timer = hover_click_dur
      else
        self.hover_label = nil
        self.hover_label_timer = 0
      end
    end

    -- 3.5. Double-click fast walk upgrade (player only, never restarts walk or re-runs action)
    local click_now = tonumber(self.game_uptime_s) or 0
    local prev_click = self._last_world_click
    local dc_win = tonumber(c.fast_walk_window_s) or DEFAULT_FAST_WALK_WINDOW_S
    local dc_tol = tonumber(c.fast_walk_px) or DEFAULT_FAST_WALK_PX
    local is_double_click = false
    if prev_click and verb_override ~= "LOOK" then
      local dt_click = click_now - (prev_click.t or 0)
      local dx_click = x - (prev_click.x or 0)
      local dy_click = y - (prev_click.y or 0)
      if dt_click >= 0 and dt_click <= dc_win and (dx_click * dx_click + dy_click * dy_click) <= dc_tol * dc_tol then
        is_double_click = true
      end
    end
    if is_double_click and prev_click.had_walk then
      local factor = get_fast_walk_factor()
      local upgraded = upgrade_walk_sequence(player, factor)
      self._last_world_click = nil
      if upgraded then
        if self.dbg then
          self.dbg:info(string.format("[fast_walk] upgrade x%.2f at (%d,%d)", factor, math.floor(x), math.floor(y)))
        end
        return true, "fast_walk"
      end
      return true, "fast_walk_noop"
    end

    local function record_world_click()
      self._last_world_click = {
        x = x,
        y = y,
        t = click_now,
        had_walk = has_walk_in_queue(player),
      }
    end

    -- 4. Hit-test via ADM hotspot.pick (actors > hotspots > floor)
    local hit = hotspot_mod.pick(x, y, self.room, self.actors, self.player_id)

    -- 5. Cancel any previously reserved walk-then-interact action
    self:cancel_pending_interact()

    -- 6. NPC click (talk)
    if hit.kind == "actor" and hit.target then
      local npc_id = hit.target.id
      local npc_def = find_npc_def(self, npc_id)
      local npc_act = hit.target
      if self.interrupt_npc then
        self:interrupt_npc(npc_id, player)
      end
      local tx, ty
      if type(self.get_character_talk_stand) == "function" then
        tx, ty = self:get_character_talk_stand(npc_act, player)
      else
        local ts
        if npc_act.autonomy == "free" then
          ts = { npc_act.x + (player.x < npc_act.x and -110 or 110), npc_act.y }
        else
          ts = (npc_def and npc_def.talk_stand) or { npc_act.x - 110, npc_act.y }
        end
        tx, ty = world.clamp_to_walkable(ts[1], ts[2], self.room)
      end
      local dist = math.sqrt((player.x - tx) ^ 2 + (player.y - ty) ^ 2)
      local seq = {}
      local from_hub = dir_to_hub(player.dir, "front_left")
      if dist > stand_near then
        local target_dir = plan_first_walk_dir(self, player, tx, ty, from_hub)
        if self.enable_click_turns and target_dir then
          local turn_steps, target_hub = pick_turn_steps(from_hub, target_dir)
          if target_hub ~= from_hub then
            append_turn_actions(seq, player, turn_steps)
          end
        end
        self.click_mark = { x = tx, y = ty, t = 0 }
        player.speed_cm_s = self.walk_speed_cm_s
        seq[#seq + 1] = actions.walk(player, tx, ty)
      end
      local talk_action = {
        kind = "pending_talk",
        category = "body",
        npc_id = npc_id,
        start = function()
          self.pending_interact = nil
          self:play_talk_node(npc_id, "start")
          return "done"
        end,
        update = function() return "done" end,
        cancel = function()
          if self.pending_interact and self.pending_interact.id == npc_id then
            self.pending_interact = nil
          end
        end,
      }
      seq[#seq + 1] = talk_action
      self.pending_interact = { kind = "talk", id = npc_id }
      player.queue:cancel_category("body", self)
      for _, a in ipairs(seq) do
        player.queue:push({ a })
      end
      record_world_click()
      return true, "talk:" .. npc_id
    end

    -- 7. Hotspot click
    if hit.kind == "hotspot" and hit.target then
      local hs = hit.target
      local is_door = (hs.kind == "door")
      local is_look_click = (verb_override == "RIGHT" or verb_override == "LOOK")
      local function queue_door_sequence(door_lines, visit_num)
        local active_door_act = get_active_door_action(player)
        if active_door_act and active_door_act.door_id == hs.id then
          if active_door_act.kind == "door_open" then
            if not active_door_act.cancelling then
              active_door_act.speed = 2.0
              active_door_act.cancelling = true
              player.override_speed = 2.0
              if self.active_door then self.active_door.cancelling = true end
              cancel_pending_category(player.queue, "body")
              log_door({ event = "cancel_2x", door = active_door_act.door_id, phase = active_door_act.kind, clip_frame = active_door_act.cur_frame })
            end
            return true, "door_close_request:" .. hs.id
          else
            return true, "door_busy:" .. hs.id
          end
        end
        if active_door_act then
          active_door_act.speed = 2.0
          active_door_act.cancelling = true
          player.override_speed = 2.0
          if self.active_door then self.active_door.cancelling = true end
          cancel_pending_category(player.queue, "body")
          log_door({ event = "cancel_2x", door = active_door_act.door_id, phase = active_door_act.kind, clip_frame = active_door_act.cur_frame })
        end
        local lines = door_lines or {}
        local side = hs.door_side or "back"
        local face_hub = hs.facing or ((side == "right") and "back_right" or "back_left")
        local flip_x = (side == "right")
        local stand_x, stand_y = player.x, player.y
        if hs.stand and #hs.stand >= 2 then
          stand_x, stand_y = world.clamp_to_walkable(hs.stand[1], hs.stand[2], self.room)
        end
        local from_hub = dir_to_hub(player.dir, "front_left")
        local seq = {}
        local dist = math.sqrt((player.x - stand_x) ^ 2 + (player.y - stand_y) ^ 2)
        if dist > stand_near then
          local target_dir = plan_first_walk_dir(self, player, stand_x, stand_y, from_hub)
          if self.enable_click_turns and target_dir then
            local turn_steps, target_hub = pick_turn_steps(from_hub, target_dir)
            if target_hub ~= from_hub then
              append_turn_actions(seq, player, turn_steps)
              from_hub = target_hub
            end
          end
          self.click_mark = { x = stand_x, y = stand_y, t = 0 }
          player.speed_cm_s = self.walk_speed_cm_s
          seq[#seq + 1] = actions.walk(player, stand_x, stand_y)
          log_door({ event = "walk_queued", door = hs.id, visit = visit_num, to_x = stand_x, to_y = stand_y })
        end
        local turn_to_door = pick_turn_steps(from_hub, face_hub)
        if #turn_to_door > 0 then
          append_turn_actions(seq, player, turn_to_door)
          log_door({ event = "turn_queued", door = hs.id, from_hub = from_hub, to_hub = face_hub })
        end
        local function make_door_say_action()
          local finished = false
          local started = false
          return {
            kind = "door_say",
            category = "body",
            door_id = hs.id,
            start = function()
              player:set_state("idle", face_hub)
              if #lines == 0 then
                finished = true
                return "done"
              end
              started = true
              self.active_door = { id = hs.id, side = side, phase = "door_say", cancelling = false }
              log_door({ event = "say_start", door = hs.id, visit = visit_num, lines = lines })
              play_lines(lines, self.player_id, function()
                finished = true
                log_door({ event = "say_done", door = hs.id })
                if side == "back" then
                  self.active_door = nil
                  log_door({ event = "idle", door = hs.id })
                end
              end)
              return "running"
            end,
            update = function()
              if finished or (started and not (self.dialog and self.dialog.active)) then
                return "done"
              end
              return "running"
            end,
            cancel = function()
              if started and self.dialog then
                if type(self.dialog.cancel) == "function" then
                  self.dialog:cancel()
                elseif self.dialog.active then
                  self.dialog:finish()
                end
              end
            end,
          }
        end
        if side == "back" then
          seq[#seq + 1] = make_door_motion_action(player, hs.id, side, door_clip("rattle"), side == "right", "door_rattle", face_hub)
          seq[#seq + 1] = make_door_say_action()
        else
          seq[#seq + 1] = make_door_motion_action(player, hs.id, side, door_clip("open"), flip_x, "door_open", face_hub)
          seq[#seq + 1] = make_door_say_action()
          seq[#seq + 1] = make_door_motion_action(player, hs.id, side, door_clip("close"), flip_x, "door_close", face_hub)
        end
        self.pending_interact = { kind = "door", id = hs.id, visit = visit_num }
        if not active_door_act then
          player.queue:cancel_category("body", self)
        end
        for _, a in ipairs(seq) do
          player.queue:push({ a })
        end
        record_world_click()
        return true, "use:" .. hs.id
      end
      if is_door and not is_look_click then
        local exit_def = self:find_exit(hs.id)
        if exit_def then
          self.door_uses = self.door_uses or {}
          self.door_uses[hs.id] = (self.door_uses[hs.id] or 0) + 1
          log_door({ event = "exit_triggered", door = hs.id, to = exit_def.to })
          local ok_ex, r_ex = self:trigger_exit(exit_def, {
            on_walk = function(sx, sy)
              self.click_mark = { x = sx, y = sy, t = 0 }
              player.speed_cm_s = self.walk_speed_cm_s
            end,
            on_blocked = function(lines, blk_exit, count)
              if blk_exit and blk_exit.blocked_door_motion then
                local act_clip = blk_exit.blocked_act_clip or c.blocked_door_act_clip
                if act_clip and self.act then
                  self:act(self.player_id, act_clip, { blocking = false, skippable = true })
                end
                queue_door_sequence(lines, (count or 0) + 1)
              elseif #lines > 0 then
                play_lines(lines, self.player_id)
              end
            end,
          })
          record_world_click()
          return ok_ex, r_ex
        end
        self.door_uses = self.door_uses or {}
        local use_count = self.door_uses[hs.id] or 0
        self.door_uses[hs.id] = use_count + 1
        local use_table = hs.use or {}
        local lines = {}
        if #use_table > 0 then
          local idx = math.min(use_count + 1, #use_table)
          lines = use_table[idx] or {}
        end
        return queue_door_sequence(lines, use_count + 1)
      end

      self.hotspot_looks = self.hotspot_looks or {}
      local count = self.hotspot_looks[hs.id] or 0
      self.hotspot_looks[hs.id] = count + 1
      local from_hub = dir_to_hub(player.dir, "front_left")
      local seq = {}

      local lines
      local need_walk = false
      local stand_x, stand_y = player.x, player.y
      if count == 0 then
        lines = hs.far or {}
        local face_hub = object_hub(self, player.x, player.y, hs)
        if face_hub ~= from_hub then
          local turn_steps = pick_turn_steps(from_hub, face_hub)
          append_turn_actions(seq, player, turn_steps)
        end
      else
        if count == 1 then
          lines = hs.near or {}
        else
          local near = hs.near or {}
          lines = (#near > 0) and { near[#near] } or {}
        end
        if hs.stand and #hs.stand >= 2 then
          stand_x, stand_y = world.clamp_to_walkable(hs.stand[1], hs.stand[2], self.room)
          local dist = math.sqrt((player.x - stand_x) ^ 2 + (player.y - stand_y) ^ 2)
          if dist > stand_near then
            need_walk = true
            local target_dir = plan_first_walk_dir(self, player, stand_x, stand_y, from_hub)
            if self.enable_click_turns and target_dir then
              local turn_steps, target_hub = pick_turn_steps(from_hub, target_dir)
              if target_hub ~= from_hub then
                append_turn_actions(seq, player, turn_steps)
              end
            end
            self.click_mark = { x = stand_x, y = stand_y, t = 0 }
            player.speed_cm_s = self.walk_speed_cm_s
            seq[#seq + 1] = actions.walk(player, stand_x, stand_y)
          end
        end
      end

      local look_lines = lines
      local look_effects = (count == 0) and hs.far_effects or hs.near_effects
      local look_action = {
        kind = "pending_look",
        category = "body",
        hotspot_id = hs.id,
        start = function()
          local face_hub = object_hub(self, player.x, player.y, hs)
          local cur_hub = dir_to_hub(player.dir, face_hub)
          local function speak()
            self.pending_interact = nil
            player:set_state("idle", face_hub)
            if look_effects then
              self:apply_effects(look_effects)
            end
            local open_modal_after = (count >= 1 and hs.modal) and hs.modal or nil
            if #look_lines > 0 then
              play_lines(look_lines, self.player_id, open_modal_after and function()
                self:open_modal(open_modal_after)
              end or nil)
            elseif open_modal_after then
              self:open_modal(open_modal_after)
            end
            return "done"
          end
          if self.enable_click_turns and cur_hub ~= face_hub then
            local after = {}
            append_turn_actions(after, player, (pick_turn_steps(cur_hub, face_hub)))
            if #after > 0 then
              after[#after + 1] = {
                kind = "pending_look",
                category = "body",
                hotspot_id = hs.id,
                start = speak,
                update = function() return "done" end,
                cancel = function() self.pending_interact = nil end,
              }
              for _, a in ipairs(after) do player.queue:push({ a }) end
              return "done"
            end
          end
          return speak()
        end,
        update = function() return "done" end,
        cancel = function()
          if self.pending_interact and self.pending_interact.id == hs.id then
            self.pending_interact = nil
          end
        end,
      }
      seq[#seq + 1] = look_action
      self.pending_interact = { kind = "look", id = hs.id, count = count + 1, walked = need_walk }
      if is_door then
        log_door({ event = "look", door = hs.id, count = count + 1 })
      end
      player.queue:cancel_category("body", self)
      for _, a in ipairs(seq) do
        player.queue:push({ a })
      end
      record_world_click()
      return true, "look:" .. hs.id
    end

    -- 8. Floor click walk (cancel mouth immediately so walk responds right away + click ring)
    player.queue:cancel_category("mouth", self)
    local cx, cy = world.clamp_to_walkable(x, y, self.room)
    self.click_mark = { x = cx, y = cy, t = 0 }
    player.speed_cm_s = self.walk_speed_cm_s

    local active_door_act = get_active_door_action(player)
    if active_door_act then
      active_door_act.speed = 2.0
      active_door_act.cancelling = true
      player.override_speed = 2.0
      if self.active_door then self.active_door.cancelling = true end
      cancel_pending_category(player.queue, "body")
      log_door({ event = "cancel_2x", door = active_door_act.door_id, phase = active_door_act.kind, clip_frame = active_door_act.cur_frame })
      player.queue:push({ actions.walk(player, cx, cy) })
      record_world_click()
      return true, "walk_after_door"
    end

    local active_turn = self.enable_click_turns and get_active_turn(player) or nil
    if active_turn then
      player.queue:cancel_category("body", self)
      local from_hub = dir_to_hub(player.dir, "front_left")
      local target_dir = plan_first_walk_dir(self, player, cx, cy, from_hub)
      local seq = {}
      if target_dir then
        local turn_steps, target_hub = pick_turn_steps(from_hub, target_dir)
        if target_hub ~= from_hub then
          append_turn_actions(seq, player, turn_steps)
        end
      end
      seq[#seq + 1] = actions.walk(player, cx, cy)
      for _, a in ipairs(seq) do
        player.queue:push({ a })
      end
      record_world_click()
      return true, "walk"
    end

    local seq = {}
    if self.enable_click_turns then
      local from_hub = dir_to_hub(player.dir, "front_left")
      local target_dir = plan_first_walk_dir(self, player, cx, cy, from_hub)
      if target_dir then
        local turn_steps, target_hub = pick_turn_steps(from_hub, target_dir)
        if target_hub ~= from_hub then
          append_turn_actions(seq, player, turn_steps)
        end
      end
    end
    seq[#seq + 1] = actions.walk(player, cx, cy)
    player.queue:cancel_category("body", self)
    for _, a in ipairs(seq) do
      player.queue:push({ a })
    end
    record_world_click()
    return true, "walk"
  end

  return inst
end

M.get_active_turn = get_active_turn
M.cancel_pending_category = cancel_pending_category
M.get_active_door_action = get_active_door_action
M.hub_side = hub_side
M.plan_first_walk_dir = plan_first_walk_dir
M.object_hub = object_hub
M.find_npc_def = find_npc_def

return M
