-- modules/dialog.lua — Deterministic script/dialog runner for ADM.
-- Scripts pass intent only: say(actor, text), ask(options, callback).
-- ADM owns presentation state (speaker color, auto-advance timing, talk animation,
-- active speech/choices) and renders via the selected styles (e.g. box_overhead,
-- near_speakers).
-- Deprecated compatibility: if a game registers presenter.say / presenter.choice,
-- those callbacks still take precedence.

local actor_mod = require("modules.actor")
local presentation_mod = require("modules.presentation")

local M = {}

local function fallback_say(ctx, speaker, text, opts)
  local style = opts and opts.style or "box_overhead"
  if ctx and ctx.dbg then
    ctx.dbg:info(string.format("[dialog:%s] %s: %s", tostring(style), tostring(speaker), tostring(text)))
  end
end

local function match_voice_anim(actor, pattern)
  if not actor or not actor.motions or not pattern then return nil end
  if type(pattern) == "table" then
    for _, cid in ipairs(pattern) do
      if actor.motions[cid] then return cid end
    end
    return nil
  end
  if type(pattern) ~= "string" then return nil end
  if actor.motions[pattern] then return pattern end
  if pattern:sub(-1) == "*" then
    local prefix = pattern:sub(1, -2):lower()
    local matches = {}
    for cid in pairs(actor.motions) do
      if cid:lower():sub(1, #prefix) == prefix then
        matches[#matches + 1] = cid
      end
    end
    table.sort(matches)
    return matches[1]
  end
  return nil
end

function M.new(ctx)
  local d = {
    ctx = ctx,
    active = false,
    steps = nil,
    index = 0,
    current_line = nil,   -- { speaker, speaker_name, text, style, color, timeout }
    active_choices = nil, -- list of choice tables when ADM built-in choices are open
    hovered_choice = nil,
    choice_callback = nil,
    choice_anchor = nil,
    elapsed = 0,
    on_done = nil,
    history = {},
    locked_participants = {},
    hold_participants = {},
    hold_active = false,
    session = nil,
    _session_seq = 0,
    _gen = 0,
    _keep_hold_on_finish = false,
    _session_token = nil,
  }

  local function sync_hold_mirrors()
    local s = d.session
    if s and not s.closed then
      d.hold_active = (s.held == true)
      d.hold_participants = s.participants
      d.locked_participants = s.locked
    else
      d.hold_active = false
      d.hold_participants = {}
      d.locked_participants = {}
    end
  end

  local function ensure_session(held)
    if d.session and not d.session.closed then
      if held then d.session.held = true end
      sync_hold_mirrors()
      return d.session
    end
    d._session_seq = (d._session_seq or 0) + 1
    d.session = {
      id = d._session_seq,
      gen = d._gen,
      participants = {},
      locked = {},
      held = (held == true),
      closed = false,
    }
    sync_hold_mirrors()
    return d.session
  end

  local function lock_participant(actor_id, session)
    if not actor_id or not d.ctx or not d.ctx.actors then return end
    local act = d.ctx.actors[actor_id]
    if act and type(act.lock) == "function" then
      local s = session or ensure_session(false)
      if s.closed then return end
      act:lock("dialog")
      s.locked[actor_id] = true
      sync_hold_mirrors()
    end
  end

  local function lock_participants(list, session)
    if type(list) ~= "table" then return end
    for _, id in ipairs(list) do
      lock_participant(id, session)
    end
  end

  -- Single release function for a conversation session's locks.
  -- Guarantees each session releases exactly its own locks once, and a stale
  -- session can never unlock actors owned by a newer active session.
  local function release_session(session)
    if not session or session.closed then return false end
    session.closed = true
    session.held = false
    if d.session == session then
      d.session = nil
    end
    local newer = (d.session and not d.session.closed) and d.session or nil
    if d.ctx and d.ctx.actors then
      local ids = {}
      for id in pairs(session.locked) do ids[id] = true end
      for id in pairs(session.participants) do ids[id] = true end
      for id in pairs(ids) do
        if not (newer and (newer.locked[id] or newer.participants[id])) then
          local act = d.ctx.actors[id]
          if act and type(act.unlock) == "function" then
            act:unlock("dialog")
          end
        end
      end
    end
    session.locked = {}
    session.participants = {}
    sync_hold_mirrors()
    return true
  end

  local function has_continuation_owner()
    if d.active then return true end
    if d.ctx then
      if d.ctx._pending_talk_turn then return true end
      if d.ctx.intro_card and type(d.ctx.intro_card.is_active) == "function" and d.ctx.intro_card:is_active() then
        return true
      end
    end
    return false
  end

  local function safe_call(tag, fn, ...)
    if type(fn) ~= "function" then return true end
    local ok, err = pcall(fn, ...)
    if not ok and d.ctx and d.ctx.dbg then
      d.ctx.dbg:warn(string.format("[dialog %s error] %s", tostring(tag), tostring(err)))
    end
    return ok, err
  end

  -- Generation / chain token API owned strictly by dialog module.
  function d:begin_chain()
    self._gen = (self._gen or 0) + 1
    if self.ctx and type(self.ctx.cancel_pending_talk_turn) == "function" then
      self.ctx:cancel_pending_talk_turn()
    end
    return self._gen
  end

  function d:is_chain_current(tok)
    if tok == nil then return false end
    return self._gen == tok
  end

  function d:current_chain()
    return self._gen
  end

  function d:end_chain(tok)
    if tok ~= nil and self._gen ~= tok then
      return false
    end
    if not has_continuation_owner() then
      release_session(self.session)
      return true
    end
    return false
  end

  -- Keep a set of conversation participants pop+push locked under owner "dialog"
  -- across line chains, choices, intro cards, expression cuts, and acts.
  function d:begin_hold(actor_ids)
    local s = ensure_session(true)
    s.held = true
    if type(actor_ids) == "table" then
      for _, id in ipairs(actor_ids) do
        if id then
          s.participants[id] = true
          lock_participant(id, s)
        end
      end
    end
    sync_hold_mirrors()
    return s.id
  end

  function d:add_hold_participants(actor_ids)
    if type(actor_ids) ~= "table" then return false end
    local s = self.session
    for _, id in ipairs(actor_ids) do
      if id then
        if s and not s.closed then
          s.participants[id] = true
          if s.held then
            lock_participant(id, s)
          end
        end
      end
    end
    sync_hold_mirrors()
    return true
  end

  function d:end_hold(session_id)
    local s = self.session
    if not s or s.closed then
      sync_hold_mirrors()
      return false
    end
    if session_id ~= nil and s.id ~= session_id then
      return false
    end
    s.held = false
    if not self.active then
      return release_session(s)
    end
    sync_hold_mirrors()
    return true
  end

  local function manages_speaker_state()
    local p = d.ctx and d.ctx.presenter
    return p and p.manages_speaker_state == true
  end

  local function resolve_actor_decl(speaker_id)
    local sd = d.ctx and d.ctx._resolved_scene
    if sd and sd.actors and sd.actors[speaker_id] then
      return sd.actors[speaker_id]
    end
    return nil
  end

  local function resolve_speech_style(step)
    if step and step.style then return step.style end
    if d.ctx and d.ctx.styles and type(d.ctx.styles.get_name) == "function" then
      local s = d.ctx.styles:get_name("speech")
      if s then return s end
    end
    return "box_overhead"
  end

  -- face: "front" | "back" (keeps the current left/right side) or a full hub like "back_left".
  -- A script's explicit choice wins over the automatic facing rule.
  -- The game may animate the turn itself by providing ctx.on_face(actor, dir) -> true.
  local function apply_face(speaker_id, face)
    if type(face) ~= "string" then return end
    local act = speaker_id and d.ctx and d.ctx.actors and d.ctx.actors[speaker_id]
    if not act then return end
    local dir = face
    if face == "front" or face == "back" then
      local cur = tostring(act.dir or "")
      dir = face .. (cur:find("right", 1, true) and "_right" or "_left")
    end
    if type(d.ctx.on_face) == "function" then
      local ok, handled = pcall(d.ctx.on_face, act, dir)
      if ok and handled then return end
    end
    act:set_state(act.state or "idle", dir)
  end

  local function set_speaker_state(speaker_id, state, target)
    if manages_speaker_state() then return end
    if not speaker_id or not d.ctx or not d.ctx.actors then return end
    local act = d.ctx.actors[speaker_id]
    if not act then return end
    if target then
      local t = (type(target) == "string") and d.ctx.actors[target] or target
      local dir = actor_mod.pick_facing_dir(act, t, { rng = act.rng })
      act:set_state(state, dir)
    else
      act:set_state(state)
    end
    if state == "talk" then
      local decl = resolve_actor_decl(speaker_id)
      local va = (decl and decl.voice_anims) or act.voice_anims
      if va and type(act.set_override) == "function" then
        local cid = match_voice_anim(act, va)
        if cid then
          act:set_override(cid, act.active_flip_x)
        end
      end
    elseif state == "idle" and type(act.clear_override) == "function" then
      local decl = resolve_actor_decl(speaker_id)
      if (decl and decl.voice_anims) or act.voice_anims then
        act:clear_override()
      end
    end
  end

  local function stop_previous_speaker()
    if d.current_line and d.current_line.speaker and not d.current_line.is_narration then
      set_speaker_state(d.current_line.speaker, "idle")
    end
  end

  local function compute_choice_anchor(speaker_id)
    local act = speaker_id and d.ctx and d.ctx.actors and d.ctx.actors[speaker_id]
    if not act and d.ctx and type(d.ctx.player) == "function" then
      act = d.ctx:player()
    end
    if act then
      return { x = act.x + 65, y = act.y - 80 }
    end
    return nil
  end

  local function emit_say(spk, text, step)
    local is_nar = presentation_mod.is_narration(spk) or (step and step.narration == true)
    local style = is_nar and "narration" or resolve_speech_style(step)
    local timeout = step and step.timeout
    if is_nar then
      timeout = nil -- Never auto-advance narration.
    elseif timeout == false then
      timeout = nil
    elseif timeout == nil then
      local step_aa = step and step.auto_advance
      local should_auto
      if step_aa ~= nil then
        should_auto = (step_aa ~= false)
      else
        should_auto = not (d.ctx and d.ctx.dialog_auto_advance == false)
      end
      if should_auto then
        timeout = presentation_mod.line_duration(text)
      end
    end

    local act = (not is_nar) and d.ctx and d.ctx.actors and d.ctx.actors[spk] or nil
    local decl = (not is_nar) and resolve_actor_decl(spk) or nil
    local speaker_name = is_nar and "" or ((decl and decl.name) or (act and act.name) or tostring(spk))
    local color
    if is_nar then
      color = presentation_mod.to_hex(
        (step and step.color) or presentation_mod.NARRATION_TEXT_COLOR,
        presentation_mod.NARRATION_TEXT_COLOR
      )
    else
      color = presentation_mod.to_hex(
        (decl and decl.color) or (act and act.color) or presentation_mod.DEFAULT_TEXT_COLOR,
        presentation_mod.DEFAULT_TEXT_COLOR
      )
    end

    local narration_state = nil
    if is_nar then
      local W = (d.ctx and d.ctx.room and d.ctx.room.width) or 1280
      local H = (d.ctx and d.ctx.room and d.ctx.room.height) or 720
      local font_info = d.ctx and d.ctx._font
      local nar_scale = math.max(
        presentation_mod.NARRATION_SCALE,
        (font_info and font_info.active and tonumber(font_info.scale)) or presentation_mod.NARRATION_SCALE
      )
      local nar_line_h = (font_info and font_info.active and font_info.line_h) or nil
      local nar_layout = presentation_mod.compute_narration_layout(W, H, {
        width = step and step.width,
        scale = nar_scale,
        line_h = nar_line_h,
        max_lines = step and step.max_lines,
      })
      local g = pyro and pyro.game
      local pages = presentation_mod.paginate_narration(text, nar_layout.inner_w, nar_scale, nar_layout.max_lines, g)
      narration_state = {
        pages = pages,
        page_index = 1,
        revealed_chars = 0,
        reveal_accum = 0,
        cps = (step and tonumber(step.cps)) or presentation_mod.NARRATION_CPS,
        page_complete = (pages[1].char_count == 0),
        scale = nar_scale,
        line_h = nar_line_h,
        color = color,
        bg_color = (step and step.bg_color) or presentation_mod.NARRATION_BG,
        width = nar_layout.box_w,
        text = text,
      }
    end

    local opts = {
      style = style,
      timeout = timeout,
      speaker_name = speaker_name,
      color = color,
      speaker_pos = act and { x = act.x, y = act.y } or nil,
      is_narration = is_nar,
    }
    d.current_line = {
      speaker = spk,
      speaker_name = speaker_name,
      text = text,
      style = style,
      color = color,
      timeout = timeout,
      is_narration = is_nar,
      narration = narration_state,
    }
    d.active_choices = nil
    d.hovered_choice = nil
    d.choice_callback = nil
    d.elapsed = 0
    d.history[#d.history + 1] = d.current_line
    if not is_nar then
      lock_participant(spk)
      if d.ctx and d.ctx.active_talk_npc then
        lock_participant(d.ctx.active_talk_npc)
        if d.ctx.player_id then lock_participant(d.ctx.player_id) end
      end
      if step and step.target then
        local tid = (type(step.target) == "table") and step.target.id or step.target
        lock_participant(tid)
      end
      if step and step.listeners then
        lock_participants(step.listeners)
      end
      local effective_target = step and step.target or nil
      if not effective_target and not (step and step.face) and d.ctx then
        local gs = d.ctx.game_settings and d.ctx.game_settings.dialog
        local turn_on = (not gs or gs.turn_before_talk == nil) and true or (gs.turn_before_talk == true)
        if turn_on and d.ctx.active_talk_npc and d.ctx.actors then
          if spk == d.ctx.player_id then
            effective_target = d.ctx.active_talk_npc
          elseif spk == d.ctx.active_talk_npc and d.ctx.player_id then
            effective_target = d.ctx.player_id
          end
        end
      end
      set_speaker_state(spk, "talk", (step and step.face) and nil or effective_target)
      apply_face(spk, step and step.face)
    elseif d.ctx and d.ctx.active_talk_npc then
      lock_participant(d.ctx.active_talk_npc)
      if d.ctx.player_id then lock_participant(d.ctx.player_id) end
    end

    local p = d.ctx and d.ctx.presenter
    if p and type(p.say) == "function" then
      local ok, err
      if p.contract == "opts" then
        ok, err = pcall(p.say, {
          speaker = spk,
          speaker_name = opts.speaker_name,
          text = text,
          style = opts.style,
          timeout = opts.timeout,
          color = opts.color,
          speaker_pos = opts.speaker_pos,
        })
      else
        ok, err = pcall(p.say, spk, text, opts)
      end
      if not ok and d.ctx and d.ctx.dbg then
        d.ctx.dbg:warn("[presenter.say error] " .. tostring(err))
      end
    else
      fallback_say(d.ctx, spk, text, opts)
    end
  end

  local function emit_clear()
    local p = d.ctx and d.ctx.presenter
    if p and type(p.clear_say) == "function" then
      if p.contract == "opts" then
        pcall(p.clear_say, {})
      else
        pcall(p.clear_say)
      end
    end
  end

  -- Intent-only API: say(actor, text, [opts])
  function d:say(actor_id, text, opts)
    opts = opts or {}
    local spk = actor_id or (self.ctx and self.ctx.player_id)
    local keep_hold = (opts.keep_hold == true)
    if opts.session_token ~= nil and opts.session_token ~= self._gen then
      return false
    end
    if not keep_hold and self.session and not self.session.closed and not self.session.held then
      release_session(self.session)
    end
    self.active = true
    self.steps = opts.steps or nil
    self.index = 0
    self.on_done = opts.on_done or nil
    self._keep_hold_on_finish = keep_hold
    self._session_token = opts.session_token or self._gen
    if opts.listeners then lock_participants(opts.listeners) end
    if opts.participants then lock_participants(opts.participants) end
    emit_say(spk, tostring(text or ""), opts)
    return true
  end

  -- Intent-only API: ask(options, callback, [opts])
  function d:ask(options, callback, opts)
    opts = opts or {}
    if opts.session_token ~= nil and opts.session_token ~= self._gen then
      return false
    end
    local raw_list = (type(options) == "table") and options or {}
    local list = raw_list
    if self.ctx and type(self.ctx.filter_items) == "function" then
      list = self.ctx:filter_items(raw_list)
    end
    self.active = true
    self.active_choices = list
    self.hovered_choice = nil
    self.choice_callback = callback
    self.choice_anchor = opts.anchor or compute_choice_anchor(opts.speaker)
    self._keep_hold_on_finish = (opts.keep_hold == true)
    self._session_token = opts.session_token or self._gen
    if opts.speaker then lock_participant(opts.speaker) end
    if opts.listeners then lock_participants(opts.listeners) end
    if opts.participants then lock_participants(opts.participants) end
    if self.ctx and self.ctx.player_id then lock_participant(self.ctx.player_id) end
    if self.ctx and self.ctx.active_talk_npc then lock_participant(self.ctx.active_talk_npc) end
    apply_face(opts.speaker or (self.ctx and self.ctx.player_id), opts.face)

    local p = self.ctx and self.ctx.presenter
    if p and type(p.choice) == "function" then
      local ok, err = pcall(p.choice, list, function(idx, chosen)
        if type(callback) == "function" then
          safe_call("presenter.choice_cb", callback, idx, chosen)
        end
      end)
      if not ok and self.ctx and self.ctx.dbg then
        self.ctx.dbg:warn("[presenter.choice error] " .. tostring(err))
      end
    end
    return true
  end

  function d:choose(idx)
    local list = self.active_choices
    if not list or #list == 0 then return false end
    local i = tonumber(idx)
    if not i or i < 1 or i > #list then return false end
    local chosen = list[i]
    local cb = self.choice_callback
    local active_session = self.session
    local keep_hold = (self._keep_hold_on_finish == true)
    self.active_choices = nil
    self.hovered_choice = nil
    self.choice_callback = nil
    self.choice_anchor = nil
    if self.ctx and self.ctx.dbg then
      self.ctx.dbg:info(string.format("[dialog] choice %d selected", i))
    end
    if self.ctx and type(self.ctx.apply_effects) == "function" then
      self.ctx:apply_effects(chosen)
    end
    if self.ctx and type(self.ctx.emit_event) == "function" then
      self.ctx:emit_event("choice", { index = i, choice = chosen })
    end
    if type(cb) == "function" then
      -- Clear active while running the callback so we can detect whether it continued the conversation.
      self.active = false
      local ok = safe_call("choice_cb", cb, i, chosen)
      if (not ok or not keep_hold or not has_continuation_owner()) and self.session == active_session then
        release_session(active_session)
      end
    elseif self.steps then
      self:advance()
    else
      self:finish()
    end
    return true, chosen
  end

  -- End the current line/script. Releases the session's locks BY DEFAULT.
  -- Keeping the hold across a chain transition requires explicit opts.keep_hold == true
  -- (or an active line started with keep_hold = true); even then, a callback error or
  -- callback that returns without continuing automatically releases the session.
  function d:finish(finish_opts)
    local has_explicit = type(finish_opts) == "table"
    local skip_cb = has_explicit and (finish_opts.skip_cb == true)
    local emit_done = not (has_explicit and finish_opts.emit_done == false)
    local explicit_release = has_explicit and (finish_opts.release_hold == true)
    local explicit_keep = has_explicit and (finish_opts.keep_hold == true)
    local keep_hold = false
    if explicit_release then
      keep_hold = false
    elseif explicit_keep then
      keep_hold = true
    elseif not has_explicit and self._keep_hold_on_finish == true then
      keep_hold = true
    end
    local target_session = (has_explicit and finish_opts.session) or self.session
    local cb = self.on_done
    if skip_cb then cb = nil end
    stop_previous_speaker()
    emit_clear()
    self.active = false
    self.steps = nil
    self.index = 0
    self.current_line = nil
    self.active_choices = nil
    self.hovered_choice = nil
    self.choice_callback = nil
    self.choice_anchor = nil
    self.elapsed = 0
    self.on_done = nil
    self._keep_hold_on_finish = false
    self._session_token = nil
    if not keep_hold then
      release_session(target_session)
    end
    if emit_done and self.ctx and type(self.ctx.emit_event) == "function" then
      safe_call("dialog_done_event", self.ctx.emit_event, self.ctx, "dialog_done", {})
    end
    if cb then
      local ok = safe_call("on_done", cb)
      if keep_hold and (not ok or not has_continuation_owner()) and self.session == target_session then
        release_session(target_session)
      end
    elseif keep_hold and not has_continuation_owner() and self.session == target_session then
      release_session(target_session)
    end
  end

  -- Single public cancellation entry point for all external callers.
  -- Bumps the internal session generation, cancels any pending turn wait / mouths,
  -- clears dialog state without firing stale on_done callbacks, and releases locks.
  function d:cancel(opts)
    opts = opts or {}
    self._gen = (self._gen or 0) + 1
    if self.ctx and type(self.ctx.cancel_pending_talk_turn) == "function" then
      self.ctx:cancel_pending_talk_turn()
    end
    if self.ctx and opts.clear_npc ~= false then
      self.ctx.active_talk_npc = nil
    end
    if self.ctx and opts.clear_mouths ~= false and type(self.ctx.cancel_all_mouths) == "function" then
      self.ctx:cancel_all_mouths()
    end
    local target = self.session
    local had_state = self.active or (target ~= nil and not target.closed) or self.active_choices ~= nil
    self:finish({
      release_hold = true,
      skip_cb = true,
      emit_done = (opts.emit_done == true),
      session = target,
    })
    return had_state
  end

  function d:update(dt)
    if not self.active or not self.current_line then return end
    if self.active_choices and #self.active_choices > 0 then return end
    if self.current_line.is_narration and self.current_line.narration then
      local nar = self.current_line.narration
      local page = nar.pages and nar.pages[nar.page_index]
      if page and not nar.page_complete then
        nar.reveal_accum = (nar.reveal_accum or 0) + (dt or 0) * (nar.cps or presentation_mod.NARRATION_CPS)
        nar.revealed_chars = math.min(page.char_count, math.floor(nar.reveal_accum))
        if nar.revealed_chars >= page.char_count then
          nar.page_complete = true
        end
      end
      -- Never auto-advance narration.
      return
    end
    local to = self.current_line.timeout
    if not to or to <= 0 then return end
    self.elapsed = self.elapsed + (dt or 0)
    if self.elapsed >= to then
      self:advance()
    end
  end

  function d:advance()
    if self.ctx and self.ctx._pending_talk_turn and type(self.ctx.flush_pending_talk_turn) == "function" then
      self.ctx:flush_pending_talk_turn()
      return true
    end
    if not self.active then
      return false
    end
    -- Waiting for a choice click/selection: advance does not skip choices.
    if self.active_choices and #self.active_choices > 0 then
      return false
    end
    -- Narration: first click/Space completes current page; second advances page or line.
    if self.current_line and self.current_line.is_narration and self.current_line.narration then
      local nar = self.current_line.narration
      local page = nar.pages and nar.pages[nar.page_index]
      if page and not nar.page_complete and nar.revealed_chars < page.char_count then
        nar.revealed_chars = page.char_count
        nar.reveal_accum = page.char_count
        nar.page_complete = true
        return true
      end
      if nar.pages and nar.page_index < #nar.pages then
        nar.page_index = nar.page_index + 1
        local next_page = nar.pages[nar.page_index]
        nar.revealed_chars = 0
        nar.reveal_accum = 0
        nar.page_complete = (not next_page or next_page.char_count == 0)
        return true
      end
    end
    -- Standalone say() without steps finishes on advance.
    if not self.steps then
      self:finish()
      return false
    end
    stop_previous_speaker()
    while true do
      self.index = self.index + 1
      local step = self.steps[self.index]
      if not step then
        self:finish()
        return false
      end
      if step.requires and self.ctx and type(self.ctx.check_requires) == "function" then
        if not self.ctx:check_requires(step.requires) then
          if step.else_text then
            local spk = step.else_speaker or self.ctx.player_id
            emit_say(spk, step.else_text, {
              style = step.else_style or step.style,
              timeout = step.else_timeout or step.timeout,
            })
            self.index = #self.steps
            return true
          end
          -- skip step if condition fails and no else_text
          step = { _skip = true }
        end
      end
      if step._skip then
        -- continue loop
      elseif step.require_flag then
        local ok = self.ctx.flags[step.require_flag] == (step.expected ~= nil and step.expected or true)
        if not ok then
          if step.else_text then
            local spk = step.else_speaker or self.ctx.player_id
            emit_say(spk, step.else_text, {
              style = step.else_style or step.style,
              timeout = step.else_timeout or step.timeout,
            })
            self.index = #self.steps
            return true
          end
          self:finish()
          return false
        end
      elseif step.halt or step.halts then
        if self.ctx and type(self.ctx.apply_halt_spec) == "function" then
          self.ctx:apply_halt_spec(step.halt or step.halts)
        end
      elseif step.lock or step.locks then
        if self.ctx and type(self.ctx.apply_lock_spec) == "function" then
          self.ctx:apply_lock_spec(step.lock or step.locks)
        end
      elseif step.unlock or step.unlocks then
        if self.ctx and type(self.ctx.apply_unlock_spec) == "function" then
          self.ctx:apply_unlock_spec(step.unlock or step.unlocks)
        end
      elseif step.set_flag then
        local val = (step.value == nil) and true or step.value
        self.ctx.flags[step.set_flag] = val
        if self.ctx.dbg then
          self.ctx.dbg:info(string.format("[flag] %s = %s", step.set_flag, tostring(val)))
        end
      elseif step.set_flags or step.give_items or step.take_items or step.clear_flags or step.effects then
        if self.ctx and type(self.ctx.apply_effects) == "function" then
          self.ctx:apply_effects(step)
        end
      elseif step.choices then
        local spk = step.speaker or self.ctx.player_id
        self:ask(step.choices, function(idx, chosen)
          if type(step.on_choice) == "function" then
            step.on_choice(idx, chosen)
          end
          if self.active then
            self:advance()
          end
        end, { speaker = spk, anchor = step.anchor })
        return true
      elseif step.text then
        local spk = step.speaker or self.ctx.player_id
        emit_say(spk, step.text, step)
        return true
      end
    end
  end

  function d:play(script_id, on_done)
    local steps = self.ctx.scripts and self.ctx.scripts[script_id]
    if not steps or #steps == 0 then
      if self.ctx.dbg then
        self.ctx.dbg:warn("[dialog] missing script: " .. tostring(script_id))
      end
      if on_done then on_done() end
      return false
    end
    local function start_script()
      self.active = true
      self.steps = steps
      self.index = 0
      self.on_done = on_done
      if self.ctx and self.ctx.player_id then lock_participant(self.ctx.player_id) end
      if self.ctx.dbg then
        self.ctx.dbg:info("[dialog] start script: " .. tostring(script_id))
      end
      return self:advance()
    end
    if self.ctx and type(self.ctx.ensure_facing_before_talk) == "function" and self.ctx.actors then
      local seen = {}
      local participants = {}
      local explicit_faces = {}
      local first_seen = {}
      local function add(id)
        if type(id) == "string" and id ~= "" and not seen[id]
          and not presentation_mod.is_narration(id) and self.ctx.actors[id] then
          seen[id] = true
          participants[#participants + 1] = id
        end
      end
      for _, st in ipairs(steps) do
        if type(st) == "table" then
          local spk = st.speaker or st.who
          if spk then
            add(spk)
            if not first_seen[spk] then
              first_seen[spk] = true
              if type(st.face) == "string" and st.face ~= "" then
                explicit_faces[spk] = st.face
              end
            end
          end
          if type(st.target) == "string" then add(st.target) end
          if type(st.listeners) == "table" then
            for _, lid in ipairs(st.listeners) do add(lid) end
          end
        end
      end
      if self.ctx.active_talk_npc then add(self.ctx.active_talk_npc) end
      if #participants >= 2 and self.ctx.player_id then add(self.ctx.player_id) end
      if #participants >= 2 then
        self.ctx:ensure_facing_before_talk(participants, { explicit_faces = explicit_faces }, start_script)
        return true
      end
    end
    return start_script()
  end

  return d
end

return M
