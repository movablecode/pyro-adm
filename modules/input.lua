-- plugins/local/adm/modules/input.lua
-- Generic mouse, hover-move, wheel, and keyboard input routing for an ADM game
-- instance. Contains ZERO game-specific values.

local M = {}

--- Attach input routing methods to an ADM game instance.
--- Explicit opts:
---   hotkeys_cfg      (table, optional) game hotkey overrides (e.g. play_default_event)
---   default_event_id (string, optional) event played by play_default_event hotkey
---   base_on_key      (function, required) fallback ADM on_key handler
function M.attach(inst, opts)
  opts = opts or {}
  local hotkeys_cfg = opts.hotkeys_cfg or {}
  local default_event_id = opts.default_event_id
  local base_on_key = opts.base_on_key

  function inst:on_mouse(x, y, button, pressed)
    if self:is_transitioning() then return end
    if not pressed then
      if self.dock and self.dock:is_modal_open() then
        self.dock:on_mouse(x, y, button, false, self)
      end
      return
    end
    local v = (button == "right") and "RIGHT" or nil
    self.pending_clicks[#self.pending_clicks + 1] = { x = x, y = y, verb = v }
  end

  function inst:on_mouse_move(x, y, inside)
    if self:is_transitioning() then return end
    if self.ending_screen and self.ending_screen:is_active() then
      self.hover_label = nil
      self.hover_label_timer = 0
      self.ending_screen:on_mouse_move(x, y, inside, self)
      return
    end
    if self.intro_card and self.intro_card:is_active() then
      self.hover_label = nil
      self.hover_label_timer = 0
      return
    end
    if self.cutscene and self.cutscene:is_active() then
      self.hover_label = nil
      self.hover_label_timer = 0
      return
    end
    if self.menu and self.menu:is_open() then
      self.hover_inside = (inside ~= false)
      self.hover_pos = (inside ~= false) and { x = x, y = y } or nil
      self.hover_label = nil
      self.hover_label_timer = 0
      self.hovered_choice = nil
      self.menu:on_mouse_move(x, y, inside)
      self:update_hover_cursor()
      return
    end
    if self.modal_play and self.modal_play:is_open() then
      self.hover_inside = (inside ~= false)
      self.hover_pos = (inside ~= false) and { x = x, y = y } or nil
      self.hover_label = nil
      self.hover_label_timer = 0
      self.hovered_choice = nil
      self.modal_play:on_mouse_move(x, y, inside, self)
      return
    end
    if self.dock and self.dock:is_open() then
      local consumed_dock = self.dock:on_mouse_move(x, y, inside, self)
      if consumed_dock then
        self.hover_inside = (inside ~= false)
        self.hover_pos = (inside ~= false) and { x = x, y = y } or nil
        self.hover_label = nil
        self.hover_label_timer = 0
        self.hovered_choice = nil
        return
      end
    end
    if self.dock then
      self.dock:on_mouse_move(x, y, inside, self)
    end
    if self.inventory_drawer then
      local consumed_move = self.inventory_drawer:on_mouse_move(x, y, inside, self)
      if consumed_move then
        self.hover_inside = (inside ~= false)
        self.hover_pos = (inside ~= false) and { x = x, y = y } or nil
        self.hover_label = nil
        self.hover_label_timer = 0
        self.hovered_choice = nil
        self:update_hover_cursor()
        return
      end
    end
    if inside == false then
      self.hover_inside = false
      self.hover_pos = nil
      self.hover_label = nil
      self.hover_label_timer = 0
      self.hovered_choice = nil
      self:update_hover_cursor()
      return
    end
    self.hover_inside = true
    self.hover_pos = { x = x, y = y }
    self.hover_label_timer = 0
    self:update_hover_cursor()
  end

  function inst:on_wheel(delta_y)
    if self.dock and self.dock:is_modal_open() then
      return self.dock:on_wheel(delta_y)
    end
    if self.cutscene and self.cutscene:is_active() then return true end
    if self.menu and self.menu:is_open() then
      self.menu:on_wheel(delta_y)
      return true
    end
    return false
  end

  function inst:on_key(key, mods, pressed)
    if not pressed then return end
    if self:is_transitioning() then return end
    if self.ending_screen and self.ending_screen:is_active() then
      self.ending_screen:on_key(key, mods, pressed, self)
      return
    end
    if self.intro_card and self.intro_card:is_active() then
      self.intro_card:on_key(key, mods, pressed, self)
      return
    end
    if self.dock and self.dock:is_modal_open() then
      self.dock:on_key(key, mods, pressed, self)
      return
    end
    if self.cutscene and self.cutscene:is_active() then
      self.cutscene:on_key(key, mods, pressed)
      return
    end
    if self._active_act_blocking and self._active_act_action then
      local kl = tostring(key or ""):lower()
      if kl == "space" or kl == "enter" or kl == "return" or kl == "escape" then
        if self._active_act_action.skippable ~= false then
          self._active_act_action:skip(self)
        end
      end
      return
    end
    if self.menu and self.menu:is_open() then
      self.menu:on_key(key, mods, pressed)
      self:update_hover_cursor()
      return
    end
    if self.modal_play and self.modal_play:is_open() then
      self.modal_play:on_key(key, mods, pressed, self)
      return
    end
    local k_sys = tostring(key or ""):lower()
    if k_sys == "f10" then
      if self.layers then self.layers:cycle_system_mode() end
      return
    end
    if self.dock then
      local consumed_dock = self.dock:on_key(key, mods, pressed, self)
      if consumed_dock then
        self:update_hover_cursor()
        return
      end
    end
    if self.inventory_drawer then
      local consumed = self.inventory_drawer:on_key(key, mods, pressed, self)
      if consumed then
        self:update_hover_cursor()
        return
      end
    end
    self.idle_input_timer = 0
    self.no_input_timer_s = 0
    local k = tostring(key or ""):lower()
    if k == "f1" then
      self.show_pack_info = not self.show_pack_info
      return
    elseif k == "f2" then
      self:cycle_draw_cap()
      return
    elseif k == "f3" then
      self:set_start_stop_enabled(not self.enable_start_stop)
      return
    elseif hotkeys_cfg.play_default_event and k == tostring(hotkeys_cfg.play_default_event):lower() then
      if default_event_id then self:play_event(default_event_id) end
      return
    elseif k == "f6" then
      self:play_rare_idle({ force = true })
      return
    elseif k == "f8" then
      self:cycle_theme()
      return
    elseif k == "escape" or k == "esc" then
      local has_choices = self.dialog and self.dialog.active_choices and #self.dialog.active_choices > 0
      if (self.dialog and self.dialog.active) or has_choices then
        self:skip_dialog()
      elseif self.dock and not self.dock:is_open() then
        self.dock:open_fan(self)
      end
      return
    elseif self.dialog and self.dialog.active_choices and #self.dialog.active_choices > 0 then
      local n = tonumber(k)
      if n and n >= 1 and n <= #self.dialog.active_choices then
        self.dialog:choose(n)
      end
      return
    elseif k == "space" then
      if self.dialog and self.dialog.active then
        self.dialog:advance()
        return
      end
    end
    return base_on_key(self, key, mods, pressed)
  end
end

return M
