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
  }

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
    if d.current_line and d.current_line.speaker then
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
    local style = resolve_speech_style(step)
    local timeout = step and step.timeout
    if timeout == nil and not (step and step.auto_advance == false) then
      timeout = presentation_mod.line_duration(text)
    elseif timeout == false then
      timeout = nil
    end

    local act = d.ctx and d.ctx.actors and d.ctx.actors[spk]
    local decl = resolve_actor_decl(spk)
    local speaker_name = (decl and decl.name) or (act and act.name) or tostring(spk)
    local color = presentation_mod.to_hex(
      (decl and decl.color) or (act and act.color) or presentation_mod.DEFAULT_TEXT_COLOR,
      presentation_mod.DEFAULT_TEXT_COLOR
    )

    local opts = {
      style = style,
      timeout = timeout,
      speaker_name = speaker_name,
      color = color,
      speaker_pos = act and { x = act.x, y = act.y } or nil,
    }
    d.current_line = {
      speaker = spk,
      speaker_name = speaker_name,
      text = text,
      style = style,
      color = color,
      timeout = timeout,
    }
    d.active_choices = nil
    d.hovered_choice = nil
    d.choice_callback = nil
    d.elapsed = 0
    d.history[#d.history + 1] = d.current_line
    set_speaker_state(spk, "talk", step and step.target)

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
    self.active = true
    self.steps = opts.steps or nil
    self.index = 0
    self.on_done = opts.on_done or nil
    emit_say(spk, tostring(text or ""), opts)
    return true
  end

  -- Intent-only API: ask(options, callback, [opts])
  function d:ask(options, callback, opts)
    opts = opts or {}
    local list = (type(options) == "table") and options or {}
    self.active = true
    self.active_choices = list
    self.hovered_choice = nil
    self.choice_callback = callback
    self.choice_anchor = opts.anchor or compute_choice_anchor(opts.speaker)

    local p = self.ctx and self.ctx.presenter
    if p and type(p.choice) == "function" then
      local ok, err = pcall(p.choice, list, function(idx, chosen)
        if type(callback) == "function" then
          callback(idx, chosen)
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
    self.active_choices = nil
    self.hovered_choice = nil
    self.choice_callback = nil
    self.choice_anchor = nil
    if self.ctx and self.ctx.dbg then
      self.ctx.dbg:info(string.format("[dialog] choice %d selected", i))
    end
    if self.ctx and type(self.ctx.emit_event) == "function" then
      self.ctx:emit_event("choice", { index = i, choice = chosen })
    end
    if type(cb) == "function" then
      cb(i, chosen)
    elseif self.steps then
      self:advance()
    else
      self:finish()
    end
    return true, chosen
  end

  function d:finish()
    stop_previous_speaker()
    emit_clear()
    local cb = self.on_done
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
    if self.ctx and type(self.ctx.emit_event) == "function" then
      self.ctx:emit_event("dialog_done", {})
    end
    if cb then cb() end
  end

  function d:update(dt)
    if not self.active or not self.current_line then return end
    if self.active_choices and #self.active_choices > 0 then return end
    local to = self.current_line.timeout
    if not to or to <= 0 then return end
    self.elapsed = self.elapsed + (dt or 0)
    if self.elapsed >= to then
      self:advance()
    end
  end

  function d:advance()
    if not self.active then
      return false
    end
    -- Waiting for a choice click/selection: advance does not skip choices.
    if self.active_choices and #self.active_choices > 0 then
      return false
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
      if step.require_flag then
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
      elseif step.set_flag then
        local val = (step.value == nil) and true or step.value
        self.ctx.flags[step.set_flag] = val
        if self.ctx.dbg then
          self.ctx.dbg:info(string.format("[flag] %s = %s", step.set_flag, tostring(val)))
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
    self.active = true
    self.steps = steps
    self.index = 0
    self.on_done = on_done
    if self.ctx.dbg then
      self.ctx.dbg:info("[dialog] start script: " .. tostring(script_id))
    end
    return self:advance()
  end

  return d
end

return M
