-- modules/slider.lua — Generic reusable horizontal slider UI widget for ADM.
-- Zero game-specific IDs, paths, or localized strings.

local M = {}

local function round(v)
  return math.floor(v + 0.5)
end

local function is_finite_number(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function decimals_for_step(step)
  if not is_finite_number(step) or step <= 0 then return 2 end
  local s = string.format("%.6f", step):gsub("0+$", "")
  local dot = s:find("%.")
  if not dot then return 0 end
  return #s - dot
end

local function round_decimals(v, decimals)
  local mul = 10 ^ math.max(0, decimals or 0)
  return math.floor(v * mul + 0.5) / mul
end

local function point_in_rect(px, py, r)
  return r and px >= r.x and px <= r.x + r.w and py >= r.y and py <= r.y + r.h
end

function M.new(opts)
  opts = opts or {}
  local min_v = tonumber(opts.min) or 0
  local max_v = tonumber(opts.max) or 1
  if max_v < min_v then
    min_v, max_v = max_v, min_v
  end
  local step_v = tonumber(opts.step) or 0
  if step_v < 0 then step_v = 0 end

  local s = {
    min = min_v,
    max = max_v,
    step = step_v,
    value = min_v,
    on_change = (type(opts.on_change) == "function") and opts.on_change or nil,
    on_release = (type(opts.on_release) == "function") and opts.on_release or nil,
    dragging = false,
    hovered = false,
    knob_w = tonumber(opts.knob_w) or 16,
    knob_h = tonumber(opts.knob_h) or 28,
    track_h = tonumber(opts.track_h) or 8,
    _rect = nil,
  }

  function s:clamp_snap(v)
    local n = tonumber(v)
    if not is_finite_number(n) then
      return self.value
    end
    if n < self.min then n = self.min end
    if n > self.max then n = self.max end
    if self.step and self.step > 0 then
      local steps = math.floor((n - self.min) / self.step + 0.5)
      n = self.min + steps * self.step
      if n < self.min then n = self.min end
      if n > self.max then n = self.max end
      n = round_decimals(n, decimals_for_step(self.step))
      -- Normalize -0 to 0
      if n == 0 then n = 0 end
    end
    return n
  end

  function s:set_range(new_min, new_max, new_step)
    local lo = tonumber(new_min)
    local hi = tonumber(new_max)
    if is_finite_number(lo) and is_finite_number(hi) then
      if hi < lo then lo, hi = hi, lo end
      self.min = lo
      self.max = hi
    elseif is_finite_number(lo) then
      self.min = lo
      if self.max < self.min then self.max = self.min end
    elseif is_finite_number(hi) then
      self.max = hi
      if self.min > self.max then self.min = self.max end
    end
    if new_step ~= nil then
      local st = tonumber(new_step)
      if is_finite_number(st) and st >= 0 then
        self.step = st
      end
    end
    self.value = self:clamp_snap(self.value)
    return self.value
  end

  function s:get_value()
    return self.value
  end

  function s:set_value(v, fire_callback)
    local next_v = self:clamp_snap(v)
    local changed = math.abs(next_v - self.value) > 1e-9
    self.value = next_v
    if fire_callback and changed and type(self.on_change) == "function" then
      self.on_change(self.value, self)
    end
    return self.value, changed
  end

  function s:ratio()
    local span = self.max - self.min
    if span <= 1e-9 then return 0 end
    local r = (self.value - self.min) / span
    if r < 0 then return 0 end
    if r > 1 then return 1 end
    return r
  end

  function s:set_rect(x, y, w, h)
    self._rect = { x = x, y = y, w = w, h = h }
    return self._rect
  end

  function s:track_bounds()
    local r = self._rect
    if not r then return nil end
    local pad = round(self.knob_w * 0.5)
    local tx = r.x + pad
    local tw = math.max(1, r.w - pad * 2)
    return tx, tw
  end

  function s:knob_rect()
    local r = self._rect
    if not r then return nil end
    local tx, tw = self:track_bounds()
    local kx = round(tx + self:ratio() * tw - self.knob_w * 0.5)
    local ky = r.y + round((r.h - self.knob_h) * 0.5)
    return { x = kx, y = ky, w = self.knob_w, h = self.knob_h }
  end

  function s:value_from_x(px)
    local tx, tw = self:track_bounds()
    if not tx then return self.value end
    local t = (px - tx) / tw
    if t < 0 then t = 0 end
    if t > 1 then t = 1 end
    return self:clamp_snap(self.min + t * (self.max - self.min))
  end

  function s:hit_test(px, py)
    if point_in_rect(px, py, self._rect) then return true end
    if point_in_rect(px, py, self:knob_rect()) then return true end
    return false
  end

  function s:on_mouse(x, y, button, pressed)
    local btn = (button == "right" or button == "RIGHT") and "right" or "left"
    if not pressed then
      if self.dragging then
        self.dragging = false
        if type(self.on_release) == "function" then
          self.on_release(self.value, self)
        end
        return true, "slider_release"
      end
      return false
    end
    if btn ~= "left" then
      if self.dragging then
        return true, "slider_drag_block"
      end
      return false
    end
    if self:hit_test(x, y) then
      self.dragging = true
      local nv = self:value_from_x(x)
      self:set_value(nv, true)
      return true, "slider_press"
    end
    return false
  end

  function s:on_mouse_move(x, y, inside)
    if inside == false then
      self.hovered = false
      return self.dragging
    end
    self.hovered = self:hit_test(x, y)
    if self.dragging then
      local nv = self:value_from_x(x)
      self:set_value(nv, true)
      return true
    end
    return self.hovered
  end

  function s:draw(g, x, y, w, h, style)
    self:set_rect(x, y, w, h)
    if not g then return self._rect end
    style = style or {}
    local track_bg = style.track_bg or "#1E293B"
    local fill_col = style.fill_color or "#38BDF8"
    local border_col = style.border_color or "#64748B"
    local outline_col = style.outline_color or "#0B0D14"
    local knob_col = (self.dragging or self.hovered)
      and (style.knob_active_color or "#FDE68A")
      or (style.knob_color or "#E2E8F0")
    local knob_bd = (self.dragging or self.hovered)
      and (style.knob_active_border or "#F59E0B")
      or border_col

    local tx, tw = self:track_bounds()
    local ty = y + round((h - self.track_h) * 0.5)
    local fill_w = round(self:ratio() * tw)

    if type(g.fill) == "function" then
      g.fill(tx, ty, tw, self.track_h, track_bg)
      if fill_w > 0 then
        g.fill(tx, ty, fill_w, self.track_h, fill_col)
      end
    end
    if type(g.rect) == "function" then
      g.rect(tx - 1, ty - 1, tw + 2, self.track_h + 2, outline_col)
      g.rect(tx, ty, tw, self.track_h, border_col)
    end

    local kr = self:knob_rect()
    if kr then
      if type(g.fill) == "function" then
        g.fill(kr.x, kr.y, kr.w, kr.h, knob_col)
      end
      if type(g.rect) == "function" then
        g.rect(kr.x - 1, kr.y - 1, kr.w + 2, kr.h + 2, outline_col)
        g.rect(kr.x, kr.y, kr.w, kr.h, knob_bd)
      end
    end

    return self._rect
  end

  s.value = s:clamp_snap(opts.value ~= nil and opts.value or min_v)
  return s
end

return M
