-- modules/ending_screen.lua — Generic declarative chapter-ending overlay for ADM.
-- Zero game-specific strings, paths, or character names.
--
-- Data schema:
--   {
--     id = "chapter_end",
--     title = "...",
--     subtitle = "...",       -- optional
--     ending_id = "...",      -- optional identifier stored for telemetry/tests
--     buttons = {
--       { id = "restart", label = "...", action = "restart" },
--       { id = "continue", label = "...", action = "continue" },
--     },
--   }

local theme_mod = require("modules.theme")

local M = {}

local function round(v)
  return math.floor((tonumber(v) or 0) + 0.5)
end

local function point_in_rect(px, py, r)
  return r and px >= r.x and px <= r.x + r.w and py >= r.y and py <= r.y + r.h
end

local function measure_text(g, text, scale)
  local s = tostring(text or "")
  if s == "" then return 0 end
  if type(g.text_width) == "function" then
    local ok, w = pcall(g.text_width, s, { scale = scale })
    if ok and type(w) == "number" and w > 0 then return w end
  end
  return #s * 6 * (scale or 1)
end

local function draw_text_centered(g, cx, y, text, color, scale)
  local w = measure_text(g, text, scale)
  local x = round(cx - w * 0.5)
  g.text(x, round(y), tostring(text or ""), color, { scale = scale or 1 })
end

function M.new()
  local self = {
    active = false,
    def = nil,
    hovered_idx = nil,
    selected_idx = 1,
    button_rects = {},
    last_action = nil,
  }

  local function compute_layout(w, h)
    local panel_w = math.min(540, math.max(360, w - 80))
    local panel_h = 240
    local px = round((w - panel_w) * 0.5)
    local py = round((h - panel_h) * 0.5)
    local buttons = (self.def and self.def.buttons) or {}
    local n = #buttons
    local rects = {}
    if n > 0 then
      local gap = 24
      local btn_w = math.min(200, math.floor((panel_w - 64 - gap * (n - 1)) / n))
      local btn_h = 46
      local total_w = n * btn_w + (n - 1) * gap
      local bx0 = px + round((panel_w - total_w) * 0.5)
      local by = py + panel_h - 72
      for i = 1, n do
        rects[i] = {
          x = bx0 + (i - 1) * (btn_w + gap),
          y = by,
          w = btn_w,
          h = btn_h,
        }
      end
    end
    return { x = px, y = py, w = panel_w, h = panel_h }, rects
  end

  function self:is_active()
    return self.active == true
  end

  function self:open(inst, def)
    if type(def) ~= "table" then return false, "invalid_ending_def" end
    if self.active or self._lock_inst then
      self:close()
    end
    self.active = true
    self.def = def
    self._lock_inst = inst
    if inst and type(inst.lock_all) == "function" then
      inst:lock_all("ending_screen")
    end
    self.hovered_idx = nil
    self.selected_idx = 1
    self.button_rects = {}
    if inst and inst.dbg and type(inst.dbg.info) == "function" then
      inst.dbg:info("[ending_screen] open: " .. tostring(def.id or def.ending_id or "default"))
    end
    return true
  end

  function self:close(inst)
    local inst_ref = inst or self._lock_inst
    if inst_ref and type(inst_ref.unlock_all) == "function" then
      inst_ref:unlock_all("ending_screen")
    end
    self._lock_inst = nil
    self.active = false
    self.hovered_idx = nil
    self.button_rects = {}
  end

  function self:trigger_button(idx, inst)
    local buttons = (self.def and self.def.buttons) or {}
    local btn = buttons[idx]
    if not btn then return false, "invalid_button" end
    local act = btn.action or btn.id
    self.last_action = act
    self:close()
    if act == "restart" then
      if inst and type(inst.restart_game) == "function" then
        inst:restart_game()
      end
      return true, "ending_restart"
    elseif act == "continue" then
      if inst and type(inst.on_ending_continue) == "function" then
        inst:on_ending_continue()
      end
      return true, "ending_continue"
    end
    return true, "ending_action:" .. tostring(act)
  end

  function self:on_mouse_move(x, y, _inside, _inst)
    if not self.active then return false end
    local _, rects = compute_layout(1280, 720)
    self.button_rects = rects
    self.hovered_idx = nil
    for i, r in ipairs(rects) do
      if point_in_rect(x, y, r) then
        self.hovered_idx = i
        self.selected_idx = i
        break
      end
    end
    return true
  end

  function self:on_mouse(x, y, button, pressed, inst)
    if not self.active then return false end
    if not pressed or (button and button ~= "left" and button ~= 1) then
      return true, "ending_block"
    end
    local _, rects = compute_layout(1280, 720)
    self.button_rects = rects
    for i, r in ipairs(rects) do
      if point_in_rect(x, y, r) then
        return self:trigger_button(i, inst)
      end
    end
    return true, "ending_block"
  end

  function self:on_key(key, _mods, pressed, inst)
    if not self.active then return false end
    if not pressed then return true, "ending_key_up" end
    local buttons = (self.def and self.def.buttons) or {}
    local n = #buttons
    if key == "left" or key == "Left" then
      if n > 0 then self.selected_idx = ((self.selected_idx - 2) % n) + 1 end
      return true, "ending_nav"
    elseif key == "right" or key == "Right" or key == "tab" or key == "Tab" then
      if n > 0 then self.selected_idx = (self.selected_idx % n) + 1 end
      return true, "ending_nav"
    elseif key == "enter" or key == "return" or key == "Return" or key == "space" or key == "Space" or key == " " then
      if n > 0 then return self:trigger_button(self.selected_idx, inst) end
      self:close()
      return true, "ending_continue"
    elseif key == "escape" or key == "Escape" then
      self:close()
      return true, "ending_continue"
    end
    return true, "ending_block"
  end

  function self:draw(g, w, h, inst)
    if not self.active or not g then return end
    w = w or 1280
    h = h or 720
    local theme = (inst and type(inst.get_theme) == "function") and inst:get_theme() or theme_mod.DEFAULT
    local panel, rects = compute_layout(w, h)
    self.button_rects = rects

    local panel_bg = theme_mod.with_alpha(theme.panel or theme_mod.DEFAULT.panel, 0.94)
    local panel_alt = theme_mod.mix_hex(theme.panel or theme_mod.DEFAULT.panel, theme.primary or theme_mod.DEFAULT.primary, 0.16)
    local accent = theme.primary or theme_mod.DEFAULT.primary
    local text_col = theme.text or theme_mod.DEFAULT.text
    local dim_col = theme.name or theme_mod.DEFAULT.name
    local active_fg = theme.panel or theme_mod.DEFAULT.panel

    -- Dim backdrop
    g.fill(0, 0, w, h, theme_mod.with_alpha(theme.panel or theme_mod.DEFAULT.panel, 0.88))

    -- Panel background + border
    g.fill(panel.x, panel.y, panel.w, panel.h, panel_bg)
    g.rect(panel.x, panel.y, panel.w, panel.h, accent)
    g.fill(panel.x + 2, panel.y + 2, panel.w - 4, 3, accent)

    local cx = panel.x + panel.w * 0.5
    draw_text_centered(g, cx, panel.y + 42, self.def.title or "", text_col, 4)
    if self.def.subtitle and self.def.subtitle ~= "" then
      draw_text_centered(g, cx, panel.y + 108, self.def.subtitle, dim_col, 2)
    end

    local buttons = self.def.buttons or {}
    for i, btn in ipairs(buttons) do
      local r = rects[i]
      if r then
        local active = (self.hovered_idx == i) or (self.selected_idx == i)
        local bg = active and accent or panel_alt
        local fg = active and active_fg or text_col
        g.fill(r.x, r.y, r.w, r.h, bg)
        g.rect(r.x, r.y, r.w, r.h, accent)
        draw_text_centered(g, r.x + r.w * 0.5, r.y + 13, btn.label or btn.id or "", fg, 2)
      end
    end
  end

  return self
end

return M
