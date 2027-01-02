-- plugins/local/adm/modules/dialog_chain.lua
-- Generic ADM dialog line chaining, talk node playback, choice selection, and dialog skip.
-- ZERO game-specific character IDs, room IDs, object IDs, clip IDs, flag names, or localized strings:
-- the game supplies configuration data via `inst:configure_dialog_chain(cfg)`.

local autonomy_mod = require("modules.autonomy")
local presentation_mod = require("modules.presentation")
local talk_mouth_mod = require("modules.talk_mouth")

local M = {}

M.TURN_BEFORE_TALK = true
M.TURN_MAX_WAIT_S = 2.5

local function default_dir_to_hub(dir, fallback)
  if type(dir) == "string" and (
    dir == "front_left" or dir == "front_right" or
    dir == "back_left" or dir == "back_right"
  ) then
    return dir
  end
  return fallback or "front_left"
end

local function is_narration_speaker(pres, spk)
  return pres and type(pres.is_narration) == "function" and pres.is_narration(spk)
end

local function line_duration(pres, txt)
  if pres and type(pres.line_duration) == "function" then
    return pres.line_duration(txt)
  end
  return nil
end

local function start_mouth(inst, speaker_id, rem)
  if type(inst.start_talk_mouth) == "function" then
    return inst:start_talk_mouth(speaker_id, rem)
  end
  return talk_mouth_mod.start_talk_mouth(inst, speaker_id, rem, inst._talk_mouth_cfg)
end

local function finish_mouth(inst, speaker_id)
  if type(inst.finish_talk_mouth) == "function" then
    return inst:finish_talk_mouth(speaker_id)
  end
  return talk_mouth_mod.finish_talk_mouth(inst, speaker_id, inst._talk_mouth_cfg)
end

local function update_cursor(inst)
  if type(inst.update_hover_cursor) == "function" then
    inst:update_hover_cursor()
  end
end

local function collect_participants(inst, npc_id, entries, default_speaker)
  local seen = {}
  local list = {}
  local function add(id)
    if type(id) ~= "string" or id == "" or seen[id] then return end
    if is_narration_speaker(presentation_mod, id) then return end
    if inst and inst.actors and inst.actors[id] then
      seen[id] = true
      list[#list + 1] = id
    end
  end
  local has_actor_line = false
  if type(entries) == "table" and #entries > 0 then
    for _, e in ipairs(entries) do
      if type(e) == "table" then
        local spk = e.who or e.speaker or default_speaker
        if spk and not is_narration_speaker(presentation_mod, spk) and inst and inst.actors and inst.actors[spk] then
          has_actor_line = true
        end
        add(e.who or e.speaker)
        if type(e.act) == "table" then
          add(e.act.who or e.act.actor)
        end
      elseif default_speaker and not is_narration_speaker(presentation_mod, default_speaker) then
        has_actor_line = true
      end
    end
  elseif default_speaker and not is_narration_speaker(presentation_mod, default_speaker) then
    has_actor_line = true
  end
  if not npc_id and not (inst and inst.active_talk_npc) and not has_actor_line then
    return {}
  end
  if inst and inst.player_id then add(inst.player_id) end
  if npc_id then add(npc_id) end
  if inst and inst.active_talk_npc then add(inst.active_talk_npc) end
  if default_speaker then add(default_speaker) end
  return list
end

local function begin_dialog_hold(inst, participants)
  if inst and inst.dialog and type(inst.dialog.begin_hold) == "function" then
    inst.dialog:begin_hold(participants)
  end
end

local function end_dialog_hold(inst)
  if inst and inst.dialog and type(inst.dialog.end_hold) == "function" then
    inst.dialog:end_hold()
  end
end

local function is_turn_before_talk_enabled(inst)
  local gs = inst and inst.game_settings and inst.game_settings.dialog
  if gs and gs.turn_before_talk ~= nil then
    return gs.turn_before_talk == true
  end
  return M.TURN_BEFORE_TALK ~= false
end

local function get_turn_max_wait_s(inst)
  local gs = inst and inst.game_settings and inst.game_settings.dialog
  if gs and tonumber(gs.turn_before_talk_max_wait_s) ~= nil then
    return math.max(0, tonumber(gs.turn_before_talk_max_wait_s))
  end
  return math.max(0, tonumber(M.TURN_MAX_WAIT_S) or 2.5)
end

local function is_right_dir(dir)
  return dir == "right" or dir == "front_right" or dir == "back_right"
end

--- Compute the target half-side hub for `actor` facing `partner`.
--- Keeps the existing front/back depth rule (partner above/deeper on screen => back).
function M.compute_target_hub(actor, partner)
  if not actor or not partner then return actor and actor.dir or "front_left" end
  local dx = (tonumber(partner.x) or 0) - (tonumber(actor.x) or 0)
  local dy = (tonumber(partner.y) or 0) - (tonumber(actor.y) or 0)
  local front = (dy >= 0)
  local right
  if math.abs(dx) < 1e-3 then
    right = is_right_dir(actor.dir)
  else
    right = (dx > 0)
  end
  if front then
    return right and "front_right" or "front_left"
  end
  return right and "back_right" or "back_left"
end

--- Pick the conversation partner for `actor_id` among `participants`.
function M.resolve_partner(actor_id, participants, inst)
  if not actor_id or type(participants) ~= "table" or #participants < 2 then
    return nil
  end
  local actors = inst and inst.actors
  if not actors then return nil end
  local has_id = {}
  for _, id in ipairs(participants) do has_id[id] = true end
  local pid = inst and inst.player_id
  local npc_id = inst and inst.active_talk_npc
  if actor_id == pid and npc_id and npc_id ~= actor_id and has_id[npc_id] and actors[npc_id] then
    return actors[npc_id]
  end
  if actor_id ~= pid and pid and has_id[pid] and actors[pid] then
    return actors[pid]
  end
  for _, id in ipairs(participants) do
    if id ~= actor_id and actors[id] then
      return actors[id]
    end
  end
  return nil
end

local function collect_explicit_faces(entries)
  local seen = {}
  local faces = {}
  if type(entries) ~= "table" then return faces end
  for _, e in ipairs(entries) do
    if type(e) == "table" then
      local spk = e.who or e.speaker
      if spk and not seen[spk] then
        seen[spk] = true
        if type(e.face) == "string" and e.face ~= "" then
          faces[spk] = e.face
        end
      end
    end
  end
  return faces
end

local function current_turn_target_hub(actor)
  local q = actor and actor.queue
  if not q then return nil end
  local target = nil
  local has_turn = false
  if q.active then
    for _, a in ipairs(q.active) do
      if a.kind == "turn" and a.state == "running" then
        has_turn = true
        if a.to_hub then target = a.to_hub end
      end
    end
  end
  if q.groups then
    for _, grp in ipairs(q.groups) do
      for _, a in ipairs(grp) do
        if a.kind == "turn" then
          has_turn = true
          if a.to_hub then target = a.to_hub end
        end
      end
    end
  end
  return has_turn and target or nil
end

local function has_active_walk(actor)
  local q = actor and actor.queue
  if not q then return false end
  if q.active then
    for _, a in ipairs(q.active) do
      if a.kind == "walk" and a.state == "running" then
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

local function is_actor_turning(actor)
  local q = actor and actor.queue
  if not q then return false end
  if q.active then
    for _, a in ipairs(q.active) do
      if a.kind == "turn" and a.state == "running" then
        return true
      end
    end
  end
  if q.groups then
    for _, grp in ipairs(q.groups) do
      for _, a in ipairs(grp) do
        if a.kind == "turn" then
          return true
        end
      end
    end
  end
  return false
end

local function make_talk_turn_action(actor, clip_id, flip_x, to_hub, speed_mult)
  local m = actor and actor.motions and actor.motions[clip_id]
  if not m then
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
  local fps = math.max(1, tonumber(m.fps) or 24)
  local frames = math.max(1, tonumber(m.frames) or 1)
  local spd = tonumber(speed_mult) or 1
  local dur = math.max(0.05, frames / fps / spd)
  return {
    kind = "turn",
    category = "body",
    clip_id = clip_id,
    clip = clip_id,
    to_hub = to_hub,
    speed = spd,
    duration = dur,
    elapsed = 0,
    start = function(self)
      actor.state = "idle"
      actor.override_speed = self.speed
      actor:set_override(clip_id, flip_x == true, 1, true)
      self.elapsed = 0
      return "running"
    end,
    update = function(self, dt)
      self.elapsed = (self.elapsed or 0) + (dt or 0)
      if actor.override_done or actor.override_clip ~= clip_id or self.elapsed >= self.duration then
        actor.override_speed = nil
        if actor.override_clip == clip_id then
          actor:clear_override()
        end
        actor.last_turn_key = clip_id .. ((flip_x == true) and "_flip" or "")
        actor:set_state("idle", to_hub)
        return "done"
      end
      return "running"
    end,
    cancel = function()
      actor.override_speed = nil
      if actor.override_clip == clip_id then
        actor:clear_override()
      end
    end,
  }
end

local function release_turn_push_locks(inst, pt)
  if not pt or not pt.locked_push or not inst or not inst.actors then return end
  for id in pairs(pt.locked_push) do
    local act = inst.actors[id]
    if act and type(act.unlock_push) == "function" then
      act:unlock_push("dialog")
    end
  end
  pt.locked_push = {}
end

local function is_chain_current(inst, tok)
  if inst and inst.dialog and type(inst.dialog.is_chain_current) == "function" then
    return inst.dialog:is_chain_current(tok)
  end
  return false
end

local function begin_chain(inst)
  if inst and inst.dialog and type(inst.dialog.begin_chain) == "function" then
    return inst.dialog:begin_chain()
  end
  return 0
end

local function current_chain(inst)
  if inst and inst.dialog and type(inst.dialog.current_chain) == "function" then
    return inst.dialog:current_chain()
  end
  return 0
end

local function end_chain(inst, tok)
  if inst and inst.dialog and type(inst.dialog.end_chain) == "function" then
    return inst.dialog:end_chain(tok)
  end
  end_dialog_hold(inst)
  return true
end

local function finish_pending_talk_turn(inst, pt, snap_unfinished)
  if not pt or inst._pending_talk_turn ~= pt then return end
  inst._pending_talk_turn = nil
  if snap_unfinished and inst.actors then
    for id, target_hub in pairs(pt.targets or {}) do
      local act = inst.actors[id]
      if act and (act.dir ~= target_hub or is_actor_turning(act)) then
        if act.queue then
          act.queue:cancel_category("body", inst, { by = "dialog" })
        end
        act.override_speed = nil
        act:clear_override()
        act:set_state("idle", target_hub)
      end
    end
  end
  release_turn_push_locks(inst, pt)
  if is_chain_current(inst, pt.gen) and type(pt.on_ready) == "function" then
    local ok, err = pcall(pt.on_ready)
    if not ok then
      if inst.dbg and type(inst.dbg.warn) == "function" then
        inst.dbg:warn("[talk_turn on_ready error] " .. tostring(err))
      end
      end_chain(inst, pt.gen)
    end
  end
end

function M.cancel_pending_talk_turn(inst)
  local pt = inst and inst._pending_talk_turn
  if not pt then return false end
  inst._pending_talk_turn = nil
  if inst.actors then
    for id in pairs(pt.pending or {}) do
      local act = inst.actors[id]
      if act and act.queue and is_actor_turning(act) then
        act.queue:cancel_category("body", inst, { by = "dialog" })
        act.override_speed = nil
        act:clear_override()
        act:set_state("idle", act.dir)
      end
    end
  end
  release_turn_push_locks(inst, pt)
  return true
end

function M.flush_pending_talk_turn(inst)
  local pt = inst and inst._pending_talk_turn
  if not pt then return false end
  finish_pending_talk_turn(inst, pt, true)
  return true
end

function M.update_pending_talk_turn(inst, dt)
  local pt = inst and inst._pending_talk_turn
  if not pt then return false end
  if not is_chain_current(inst, pt.gen) then
    M.cancel_pending_talk_turn(inst)
    return false
  end
  pt.elapsed = (pt.elapsed or 0) + (dt or 0)
  local all_done = true
  for id in pairs(pt.pending or {}) do
    local act = inst.actors and inst.actors[id]
    if act and is_actor_turning(act) then
      all_done = false
    else
      if act and pt.targets and pt.targets[id] and act.dir ~= pt.targets[id] then
        act:clear_override()
        act:set_state("idle", pt.targets[id])
      end
      pt.pending[id] = nil
    end
  end
  if all_done then
    finish_pending_talk_turn(inst, pt, false)
    return true
  end
  if pt.elapsed >= (pt.max_wait or 2.5) then
    finish_pending_talk_turn(inst, pt, true)
    return true
  end
  return false
end

local function pick_turn_steps_for_actor(inst, actor, from_dir, to_hub)
  local steps = autonomy_mod.pick_turn_steps(actor, from_dir, to_hub)
  if #steps > 0 then
    return steps
  end
  local click_pick = inst and inst._click_cfg and inst._click_cfg.pick_turn_steps
  if type(click_pick) == "function" then
    local alt = click_pick(from_dir, to_hub)
    if type(alt) == "table" and #alt > 0 and actor.motions then
      local valid = true
      for _, s in ipairs(alt) do
        if not (s.clip and actor.motions[s.clip]) then
          valid = false
          break
        end
      end
      if valid then return alt end
    end
  end
  return {}
end

--- Ensure every participant turns to face their conversation partner FIRST.
--- Uses turn clip motions when available; snaps cleanly when missing.
--- Calls `on_ready()` synchronously if no turn animation is needed.
function M.ensure_facing_before_talk(inst, participants, opts, on_ready)
  opts = opts or {}
  if not inst or not inst.actors or type(participants) ~= "table" or #participants < 2
    or not is_turn_before_talk_enabled(inst) then
    if type(on_ready) == "function" then on_ready() end
    return true
  end

  local dir_to_hub = (inst._dialog_chain_cfg and inst._dialog_chain_cfg.dir_to_hub) or default_dir_to_hub
  local explicit_faces = opts.explicit_faces or {}
  local targets = {}
  local pending = {}
  local locked_push = {}
  local any_pending = false

  for _, id in ipairs(participants) do
    local actor = inst.actors[id]
    if actor and not explicit_faces[id] then
      local partner = M.resolve_partner(id, participants, inst)
      if partner then
        local target_hub = M.compute_target_hub(actor, partner)
        targets[id] = target_hub
        local walking = has_active_walk(actor)
        local cur_turn_target = current_turn_target_hub(actor)
        local cur_hub = dir_to_hub(actor.dir, target_hub)

        -- If the actor is already turning to the right target hub, just wait for it.
        if not walking and cur_turn_target == target_hub then
          pending[id] = true
          any_pending = true
          if type(actor.lock_push) == "function" then
            actor:lock_push("dialog")
            locked_push[id] = true
          end
        else
          -- Safely stop walking (or an idle/wrong-direction turn) before turning.
          if walking and actor.queue then
            actor.queue:cancel_category("body", inst, { by = "dialog" })
            actor.override_speed = nil
            actor:clear_override()
            actor:set_state("idle", cur_hub)
          elseif cur_turn_target and cur_turn_target ~= target_hub and actor.queue then
            actor.queue:cancel_category("body", inst, { by = "dialog" })
            actor.override_speed = nil
            actor:clear_override()
          end

          if cur_hub ~= target_hub then
            -- Cancel any idle override clip before starting the turn.
            if actor.queue and not is_actor_turning(actor) then
              actor.queue:cancel_category("body", inst, { by = "dialog" })
            end
            actor:clear_override()
            local steps = pick_turn_steps_for_actor(inst, actor, cur_hub, target_hub)
            if #steps > 0 and actor.queue then
              local spd = (#steps >= 2) and 2 or 1
              for _, s in ipairs(steps) do
                actor.queue:push({ make_talk_turn_action(actor, s.clip, s.flip, s.to_hub, spd) }, inst, { by = "dialog" })
              end
              if type(actor.lock_push) == "function" then
                actor:lock_push("dialog")
                locked_push[id] = true
              end
              pending[id] = true
              any_pending = true
            else
              -- Graceful fallback: no turn clip for this transition -> snap cleanly.
              actor:set_state("idle", target_hub)
            end
          elseif actor.dir ~= target_hub then
            actor:clear_override()
            actor:set_state("idle", target_hub)
          end
        end
      end
    end
  end

  if not any_pending then
    if type(on_ready) == "function" then on_ready() end
    return true
  end

  -- Cancel any older pending barrier before installing the new one.
  if inst._pending_talk_turn then
    M.cancel_pending_talk_turn(inst)
  end

  local gen = opts.gen or current_chain(inst)
  inst._pending_talk_turn = {
    gen = gen,
    participants = participants,
    targets = targets,
    pending = pending,
    locked_push = locked_push,
    elapsed = 0,
    max_wait = get_turn_max_wait_s(inst),
    on_ready = on_ready,
  }
  return true
end

--- Chain intent-only `inst:say` calls with mouth ActionQueue sync (and narration support).
function M.play_lines(inst, lines, speaker, on_done, cfg)
  cfg = cfg or (inst and inst._dialog_chain_cfg) or {}
  local pres = cfg.presentation or presentation_mod
  local clean = {}
  for _, entry in ipairs(lines or {}) do
    if type(entry) == "table" then
      local s = tostring(entry.text or "")
      if s ~= "" then
        clean[#clean + 1] = {
          speaker = entry.who or entry.speaker or speaker,
          text = s,
          act = entry.act,
          expression_cut = entry.expression_cut,
        }
      end
    else
      local s = tostring(entry or "")
      if s ~= "" then
        clean[#clean + 1] = { speaker = speaker, text = s }
      end
    end
  end
  if #clean == 0 then
    if on_done then on_done() end
    return false
  end
  local participants = collect_participants(inst, inst.active_talk_npc, clean, speaker)
  local explicit_faces = collect_explicit_faces(lines)
  local gen = begin_chain(inst)
  local function start_lines()
    if not is_chain_current(inst, gen) then return end
    local hold_started = false
    if inst.active_talk_npc and #participants > 0 then
      begin_dialog_hold(inst, participants)
      hold_started = true
    end
    local function play_at(i)
      if not is_chain_current(inst, gen) then return end
      local item = clean[i]
      local spk = item.speaker
      local txt = item.text
      local is_nar = is_narration_speaker(pres, spk)
      local rem
      if is_nar or item.timeout == false then
        rem = nil
      elseif item.timeout ~= nil then
        rem = item.timeout
      elseif item.auto_advance ~= nil then
        rem = (item.auto_advance ~= false) and line_duration(pres, txt) or nil
      elseif inst and inst.dialog_auto_advance == false then
        rem = nil
      else
        rem = line_duration(pres, txt)
      end
      if not is_nar and not hold_started and #participants > 0 then
        begin_dialog_hold(inst, participants)
        hold_started = true
      end
      if not is_nar then
        start_mouth(inst, spk, rem)
      end
      inst:say(spk, txt, {
        timeout = rem,
        act = item.act,
        face = item.face,
        expression_cut = item.expression_cut,
        participants = hold_started and participants or nil,
        keep_hold = hold_started,
        session_token = gen,
        on_done = function()
          if not is_chain_current(inst, gen) then return end
          if i < #clean then
            play_at(i + 1)
          else
            if not is_nar then
              finish_mouth(inst, spk)
            end
            local prev_gen = current_chain(inst)
            if on_done then on_done() end
            if is_chain_current(inst, prev_gen)
              and not (inst.dialog and inst.dialog.active)
              and not inst._pending_talk_turn
              and not inst.active_talk_npc then
              end_dialog_hold(inst)
            end
          end
        end,
      })
      update_cursor(inst)
    end
    play_at(1)
  end
  if #participants >= 2 then
    M.ensure_facing_before_talk(inst, participants, { gen = gen, explicit_faces = explicit_faces }, start_lines)
  else
    start_lines()
  end
  return true
end

--- Cancel active chained dialog, clear mouth overrides, close active door, and restore player idle.
function M.skip_dialog(inst, cfg)
  cfg = cfg or (inst and inst._dialog_chain_cfg) or {}
  local dir_to_hub = cfg.dir_to_hub or default_dir_to_hub
  if inst.dialog and type(inst.dialog.cancel) == "function" then
    inst.dialog:cancel({ clear_npc = true, clear_mouths = true })
  else
    M.cancel_pending_talk_turn(inst)
    inst.active_talk_npc = nil
    if type(inst.cancel_all_mouths) == "function" then
      inst:cancel_all_mouths()
    else
      talk_mouth_mod.cancel_all_mouths(inst)
    end
  end
  if inst.active_door then
    if type(inst.close_all_open_doors) == "function" then
      inst:close_all_open_doors("skip_dialog")
    end
    inst.active_door = nil
  end
  local pl = inst:player()
  if pl then
    pl:set_state("idle", dir_to_hub(pl.dir, "front_left"))
  end
  update_cursor(inst)
end

--- Immediately play a talk node (without intro card check).
function M.play_talk_node_now(inst, npc_id, node_id, cfg)
  cfg = cfg or (inst and inst._dialog_chain_cfg) or {}
  local pres = cfg.presentation or presentation_mod
  local anchor_off = cfg.choice_anchor_offset or { x = 65, y = 16 }
  local node = nil
  if type(inst.resolve_character_talk) == "function" then
    node = inst:resolve_character_talk(npc_id, node_id)
  end
  if not node then
    local npc_talk = inst.interact_data and inst.interact_data.talk and inst.interact_data.talk[npc_id]
    node = npc_talk and npc_talk[node_id]
  end
  if not node then
    inst.active_talk_npc = nil
    end_dialog_hold(inst)
    return false
  end
  inst.active_talk_npc = npc_id
  local participants = collect_participants(inst, npc_id, node.lines, node.who or npc_id)
  if (node.move or node.moves) and type(inst.apply_move_spec) == "function" then
    inst:apply_move_spec(node.move or node.moves)
  end
  if (node.spawn or node.spawns) and type(inst.apply_spawn_spec) == "function" then
    inst:apply_spawn_spec(node.spawn or node.spawns)
  end
  local function after_node()
    inst:apply_effects(node)
    if type(node.ending) == "table" and inst.open_ending_screen then
      inst.active_talk_npc = nil
      end_dialog_hold(inst)
      inst:open_ending_screen(node.ending)
      update_cursor(inst)
      return
    end
    local choices = node.choices and inst:filter_items(node.choices) or nil
    if choices and #choices > 0 then
      local me = inst:player()
      local anchor = me and { x = me.x + (anchor_off.x or 0), y = me.y + (anchor_off.y or 0) } or nil
      inst.active_talk_npc = npc_id
      inst:ask(choices, function(idx, ch)
        inst:choose_dialog_option(idx, ch)
      end, { speaker = inst.player_id, participants = participants, anchor = anchor, keep_hold = true, session_token = current_chain(inst) })
      update_cursor(inst)
    elseif node.next then
      inst:play_talk_node(npc_id, node.next)
    else
      inst.active_talk_npc = nil
      end_dialog_hold(inst)
      update_cursor(inst)
    end
  end
  if type(node.lines) == "table" and #node.lines > 0 then
    local gen = begin_chain(inst)
    local explicit_faces = collect_explicit_faces(node.lines)
    local function start_entries()
      if not is_chain_current(inst, gen) then return end
      begin_dialog_hold(inst, participants)
      local function play_entry(i)
        if not is_chain_current(inst, gen) then return end
        local entry = node.lines[i]
        local spk = (type(entry) == "table" and (entry.who or entry.speaker)) or node.who or npc_id
        local txt = tostring((type(entry) == "table" and entry.text) or entry or "")
        if type(entry) == "table" and type(entry.expression_cut) == "string" and inst.trigger_expression_cut then
          inst:trigger_expression_cut(entry.expression_cut, { who = spk, source = tostring(npc_id) .. ":" .. tostring(node_id) })
        end
        local act_who = nil
        local act_spec = nil
        if type(entry) == "table" and entry.act and inst.act then
          act_spec = entry.act
          if type(act_spec) == "string" then
            act_who = spk
          elseif type(act_spec) == "table" then
            act_who = act_spec.who or act_spec.actor or spk
          end
        end
        local is_nar = is_narration_speaker(pres, spk)
        local rem
        if is_nar or (type(entry) == "table" and entry.timeout == false) then
          rem = nil
        elseif type(entry) == "table" and entry.timeout ~= nil then
          rem = entry.timeout
        elseif type(entry) == "table" and entry.auto_advance ~= nil then
          rem = (entry.auto_advance ~= false) and line_duration(pres, txt) or nil
        elseif inst and inst.dialog_auto_advance == false then
          rem = nil
        else
          rem = line_duration(pres, txt)
        end
        if not is_nar and act_who ~= spk then
          start_mouth(inst, spk, rem)
        end
        inst:say(spk, txt, {
          timeout = rem,
          face = (type(entry) == "table") and entry.face or nil,
          participants = participants,
          keep_hold = true,
          session_token = gen,
          on_done = function()
            if not is_chain_current(inst, gen) then return end
            if not is_nar then
              finish_mouth(inst, spk)
            end
            if i < #node.lines then
              play_entry(i + 1)
            else
              after_node()
            end
          end,
        })
        if act_spec and inst.act then
          if type(act_spec) == "string" then
            inst:act(spk, act_spec, { blocking = false, skippable = true, by = "dialog" })
          elseif type(act_spec) == "table" then
            local aopts = {}
            for k, v in pairs(act_spec) do aopts[k] = v end
            if aopts.by == nil then aopts.by = "dialog" end
            inst:act(act_who, aopts.clip or aopts.clip_id or aopts.motion, aopts)
          end
        end
        update_cursor(inst)
      end
      play_entry(1)
    end
    M.ensure_facing_before_talk(inst, participants, { gen = gen, explicit_faces = explicit_faces }, start_entries)
    return true
  end
  local speaker = node.who or npc_id
  return M.play_lines(inst, node.text or {}, speaker, after_node, cfg)
end

--- Play a talk node, applying optional post-end node redirection and intro card trigger.
function M.play_talk_node(inst, npc_id, node_id, cfg)
  cfg = cfg or (inst and inst._dialog_chain_cfg) or {}
  local start_node = cfg.start_node or "start"
  local end_flag = cfg.end_flag
  local after_end_node = cfg.after_end_node
  local resolved_node_id = node_id
  if end_flag and after_end_node and node_id == start_node and inst.flags and inst.flags[end_flag] then
    local npc_talk = inst.interact_data and inst.interact_data.talk and inst.interact_data.talk[npc_id]
    if npc_talk and npc_talk[after_end_node] then
      resolved_node_id = after_end_node
    elseif inst.character_interact then
      local cdef = inst.character_interact:get(npc_id)
      local rid = inst.room and inst.room.id
      if cdef and (
        (rid and cdef.talk_by_room and cdef.talk_by_room[rid] and cdef.talk_by_room[rid][after_end_node]) or
        (cdef.talk and cdef.talk[after_end_node])
      ) then
        resolved_node_id = after_end_node
      end
    end
  end
  if inst.intro_card and type(inst.intro_card.try_trigger) == "function" then
    local is_fresh_talk = (inst.active_talk_npc ~= npc_id) or (resolved_node_id == start_node) or (node_id == start_node)
    if is_fresh_talk and not inst.intro_card:is_met(inst, npc_id) then
      local participants = collect_participants(inst, npc_id)
      begin_dialog_hold(inst, participants)
      local triggered = inst.intro_card:try_trigger(inst, npc_id, function()
        inst:_play_talk_node_now(npc_id, resolved_node_id)
      end)
      if triggered then
        return true, "intro_card:" .. tostring(npc_id)
      end
      if not inst.active_talk_npc then
        end_dialog_hold(inst)
      end
    end
  end
  return inst:_play_talk_node_now(npc_id, resolved_node_id)
end

--- Choose an active dialog option and chain to its `next` talk node.
function M.choose_dialog_option(inst, idx, ch_arg, cfg)
  local npc_id = inst.active_talk_npc
  if not npc_id then return false end
  local ch = ch_arg
  if not ch and inst.dialog and inst.dialog.active_choices then
    ch = inst.dialog.active_choices[idx]
    if ch then
      inst.dialog.active_choices = nil
      inst.dialog.hovered_choice = nil
      inst.dialog.choice_callback = nil
      inst.dialog.choice_anchor = nil
    end
  end
  if not ch then return false end
  return M.play_lines(inst, { tostring(ch.say or "") }, inst.player_id, function()
    if ch.next then
      inst:play_talk_node(npc_id, ch.next)
    else
      inst.active_talk_npc = nil
    end
  end, cfg)
end

--- Attach dialog chaining helpers to an ADM game instance.
--- Config keys (all game data/hooks):
---   presentation         (table: is_narration, line_duration)
---   dir_to_hub           (fn(dir, fallback))
---   start_node           (string, default "start")
---   end_flag             (string, optional flag switching start_node -> after_end_node)
---   after_end_node       (string, optional node id)
---   choice_anchor_offset (table { x, y }, default { x = 65, y = 16 })
function M.attach(inst, cfg)
  cfg = cfg or {}
  inst._dialog_chain_cfg = cfg

  local function play_lines_fn(lines, speaker, on_done)
    return M.play_lines(inst, lines, speaker, on_done, inst._dialog_chain_cfg)
  end
  inst._play_lines = play_lines_fn

  function inst:play_lines(lines, speaker, on_done)
    return M.play_lines(self, lines, speaker, on_done, self._dialog_chain_cfg)
  end

  function inst:skip_dialog()
    return M.skip_dialog(self, self._dialog_chain_cfg)
  end

  function inst:_play_talk_node_now(npc_id, node_id)
    return M.play_talk_node_now(self, npc_id, node_id, self._dialog_chain_cfg)
  end

  function inst:play_talk_node(npc_id, node_id)
    return M.play_talk_node(self, npc_id, node_id, self._dialog_chain_cfg)
  end

  function inst:choose_dialog_option(idx, ch_arg)
    return M.choose_dialog_option(self, idx, ch_arg, self._dialog_chain_cfg)
  end

  function inst:ensure_facing_before_talk(participants, opts, on_ready)
    return M.ensure_facing_before_talk(self, participants, opts, on_ready)
  end

  function inst:update_pending_talk_turn(dt)
    return M.update_pending_talk_turn(self, dt)
  end

  function inst:flush_pending_talk_turn()
    return M.flush_pending_talk_turn(self)
  end

  function inst:cancel_pending_talk_turn()
    return M.cancel_pending_talk_turn(self)
  end

  return inst
end

return M
