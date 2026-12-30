-- modules/dialog.lua — Deterministic script/dialog runner for ADM.
-- Presentation-agnostic: ADM owns timing/wait state and delegates display
-- exclusively to the game-registered presenter callback (`say`, `clear_say`, `choice`).
-- ADM NEVER draws dialog UI directly.

local actor_mod = require("modules.actor")

local M = {}

local function fallback_say(ctx, speaker, text, opts)
  local style = opts and opts.style or "bubble"
  if ctx and ctx.dbg then
    ctx.dbg:info(string.format("[dialog:%s] %s: %s", tostring(style), tostring(speaker), tostring(text)))
  end
end

function M.new(ctx)
  local d = {
    ctx = ctx,
    active = false,
    steps = nil,
    index = 0,
    current_line = nil,   -- { speaker, text, style, timeout }
    elapsed = 0,
    on_done = nil,
    history = {},
  }

  local function set_speaker_state(speaker_id, state, target)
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
  end

  local function stop_previous_speaker()
    if d.current_line and d.current_line.speaker then
      set_speaker_state(d.current_line.speaker, "idle")
    end
  end

  local function emit_say(spk, text, step)
    local style = (step and step.style) or "bubble"
    local timeout = step and step.timeout or nil
    local act = d.ctx and d.ctx.actors and d.ctx.actors[spk]
    local opts = {
      style = style,
      timeout = timeout,
      speaker_name = (act and act.name) or tostring(spk),
      speaker_pos = act and { x = act.x, y = act.y } or nil,
    }
    d.current_line = {
      speaker = spk,
      speaker_name = opts.speaker_name,
      text = text,
      style = style,
      timeout = timeout,
    }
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

  function d:finish()
    stop_previous_speaker()
    emit_clear()
    local cb = self.on_done
    self.active = false
    self.steps = nil
    self.index = 0
    self.current_line = nil
    self.elapsed = 0
    self.on_done = nil
    if cb then cb() end
  end

  function d:update(dt)
    if not self.active or not self.current_line then return end
    local to = self.current_line.timeout
    if not to or to <= 0 then return end
    self.elapsed = self.elapsed + (dt or 0)
    if self.elapsed >= to then
      self:advance()
    end
  end

  function d:advance()
    if not self.active or not self.steps then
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
              style = step.else_style or step.style or "bubble",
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
      elseif step.choices and self.ctx.presenter and type(self.ctx.presenter.choice) == "function" then
        local ok, err = pcall(self.ctx.presenter.choice, step.choices, function()
          self:advance()
        end)
        if not ok and self.ctx.dbg then
          self.ctx.dbg:warn("[presenter.choice error] " .. tostring(err))
        end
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
