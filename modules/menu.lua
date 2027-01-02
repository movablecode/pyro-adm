-- plugins/local/adm/modules/menu.lua — Generic radial + expandable vertical list menu for ADM.
-- Zero game-specific data. Draws strictly with pyro.game primitives (fill/rect/line/text).
-- Uses g.text_width when available (with 8px ASCII / 16px wide glyph fallback).

local theme_mod = require("modules.theme")
local presentation_mod = require("modules.presentation")

local M = {}

local SLOT_DIRS = {
  { name = "top",    dx =  0, dy = -1 },
  { name = "right",  dx =  1, dy =  0 },
  { name = "left",   dx = -1, dy =  0 },
  { name = "bottom", dx =  0, dy =  1 },
}

-- Pure Lua UTF-8 width fallback matching pyro.game's 8x8 ASCII + 16x16 wide glyph font.
local function utf8_text_width(text, scale, g)
  local s = tostring(text or "")
  local sc = math.max(1, math.min(8, math.floor(tonumber(scale) or 1)))
  if g and type(g.text_width) == "function" then
    local ok, w = pcall(g.text_width, s, { scale = sc })
    if ok and type(w) == "number" then
      return w
    end
  end
  local w = 0
  local i = 1
  local len = #s
  while i <= len do
    local b1 = s:byte(i)
    local n, cp
    if b1 < 0x80 then
      n, cp = 1, b1
    elseif b1 >= 0xC0 and b1 < 0xE0 and i + 1 <= len then
      local b2 = s:byte(i + 1)
      n, cp = 2, (b1 - 0xC0) * 64 + (b2 - 0x80)
    elseif b1 >= 0xE0 and b1 < 0xF0 and i + 2 <= len then
      local b2, b3 = s:byte(i + 1), s:byte(i + 2)
      n, cp = 3, (b1 - 0xE0) * 4096 + (b2 - 0x80) * 64 + (b3 - 0x80)
    elseif b1 >= 0xF0 and i + 3 <= len then
      local b2, b3, b4 = s:byte(i + 1), s:byte(i + 2), s:byte(i + 3)
      n, cp = 4, (b1 - 0xF0) * 262144 + (b2 - 0x80) * 4096 + (b3 - 0x80) * 64 + (b4 - 0x80)
    else
      n, cp = 1, b1
    end
    if cp < 0x80 then
      if cp >= 0x20 and cp <= 0x7E then
        w = w + 8 * sc
      end
    else
      w = w + 16 * sc
    end
    i = i + n
  end
  return w
end

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

local function point_in_rect(px, py, r)
  return r and px >= r.x and px < r.x + r.w and py >= r.y and py < r.y + r.h
end

local function rects_overlap(a, b, gap)
  local g = gap or 0
  return a.x < b.x + b.w + g and a.x + a.w + g > b.x
     and a.y < b.y + b.h + g and a.y + a.h + g > b.y
end

-- Draw a rounded button using only g.fill and g.line (CPU backend safe).
local function draw_rounded_box(g, x, y, w, h, radius, fill_col, border_col)
  local r = math.min(radius or 6, math.floor(w / 2), math.floor(h / 2))
  x = math.floor(x + 0.5)
  y = math.floor(y + 0.5)
  w = math.floor(w + 0.5)
  h = math.floor(h + 0.5)
  if r <= 1 then
    if fill_col then g.fill(x, y, w, h, fill_col) end
    if border_col then g.rect(x, y, w, h, border_col) end
    return
  end
  if fill_col then
    -- Main inner cross-rectangles leaving chamfered corners
    g.fill(x + r, y, w - 2 * r, h, fill_col)
    g.fill(x, y + r, w, h - 2 * r, fill_col)
    -- Step-fill corner chamfers
    for i = 1, r - 1 do
      local inset = r - i
      g.fill(x + inset, y + i, w - 2 * inset, 1, fill_col)
      g.fill(x + inset, y + h - 1 - i, w - 2 * inset, 1, fill_col)
    end
  end
  if border_col then
    -- Top & bottom edges
    g.line(x + r, y, x + w - 1 - r, y, border_col)
    g.line(x + r, y + h - 1, x + w - 1 - r, y + h - 1, border_col)
    -- Left & right edges
    g.line(x, y + r, x, y + h - 1 - r, border_col)
    g.line(x + w - 1, y + r, x + w - 1, y + h - 1 - r, border_col)
    -- Diagonal corner bevels
    g.line(x + r, y, x, y + r, border_col)
    g.line(x + w - 1 - r, y, x + w - 1, y + r, border_col)
    g.line(x, y + h - 1 - r, x + r, y + h - 1, border_col)
    g.line(x + w - 1, y + h - 1 - r, x + w - 1 - r, y + h - 1, border_col)
  end
end

local function is_expandable(item)
  if type(item) ~= "table" then return false end
  if item.more == true then return true end
  return type(item.children) == "table" and #item.children > 0
end

function M.new(opts)
  opts = opts or {}
  local menu = {
    open_state = false,
    title = "",
    target = nil,
    radial_items = {},
    panels = {},           -- stack of { items, x, y, w, h, scroll, visible_count, parent_depth, parent_index, anchor_rect, hovered_idx, side }
    cx = 0,
    cy = 0,
    screen_w = opts.screen_w or 1280,
    screen_h = opts.screen_h or 720,
    radius = opts.radius or 74,
    margin = opts.margin or 14,
    btn_min_w = opts.btn_min_w or 84,
    btn_max_w = opts.btn_max_w or 120,
    btn_h = opts.btn_h or 36,
    btn_pad_x = opts.btn_pad_x or 14,
    btn_pad_y = opts.btn_pad_y or 6,
    panel_min_w = opts.panel_min_w or 144,
    panel_row_h = opts.panel_row_h or 32,
    panel_pad_x = opts.panel_pad_x or 14,
    panel_gap = opts.panel_gap or 8,
    text_scale = opts.text_scale or 1,
    font_line_h = opts.font_line_h or nil,
    more_label = opts.more_label or "More",
    hovered_slot = nil,    -- 1..4
    hovered_panel = nil,   -- panel depth
    hovered_row = nil,     -- item index inside panel
    on_select = nil,
    on_close = nil,
    last_layout = nil,
    theme = opts.theme or {
      bg = theme_mod.with_alpha(theme_mod.DEFAULT.panel, 0.92),
      bg_hover = theme_mod.with_alpha(theme_mod.mix_hex(theme_mod.DEFAULT.panel, theme_mod.DEFAULT.primary, 0.30), 0.95),
      bg_active = theme_mod.with_alpha(theme_mod.mix_hex(theme_mod.DEFAULT.panel, theme_mod.DEFAULT.primary, 0.45), 0.96),
      border = theme_mod.DEFAULT.primary,
      border_hover = theme_mod.DEFAULT.secondary,
      text = theme_mod.DEFAULT.text,
      text_hover = theme_mod.DEFAULT.secondary,
      title_bg = theme_mod.with_alpha(theme_mod.DEFAULT.panel, 0.91),
      title_border = theme_mod.DEFAULT.primary,
      title_text = theme_mod.DEFAULT.name,
      arrow = theme_mod.DEFAULT.secondary,
      scroll_bg = theme_mod.with_alpha(theme_mod.mix_hex(theme_mod.DEFAULT.panel, "#FFFFFF", 0.08), 0.92),
    },
  }

  function menu:apply_theme(th)
    local t = theme_mod.resolve(th)
    self.theme = {
      bg = theme_mod.with_alpha(t.panel, 0.92),
      bg_hover = theme_mod.with_alpha(theme_mod.mix_hex(t.panel, t.primary, 0.32), 0.95),
      bg_active = theme_mod.with_alpha(theme_mod.mix_hex(t.panel, t.primary, 0.45), 0.96),
      border = t.primary,
      border_hover = t.secondary,
      text = t.text,
      text_hover = t.secondary,
      title_bg = theme_mod.with_alpha(t.panel, 0.91),
      title_border = t.primary,
      title_text = t.name,
      arrow = t.secondary,
      scroll_bg = theme_mod.with_alpha(theme_mod.mix_hex(t.panel, "#FFFFFF", 0.08), 0.92),
    }
    return self.theme
  end

  local function g_ref()
    return (pyro and pyro.game) or nil
  end

  local function measure_w(text, g)
    return utf8_text_width(text, menu.text_scale, g or g_ref())
  end

  local function line_h()
    local sc = math.max(1, math.min(8, math.floor(tonumber(menu.text_scale) or 1)))
    local flh = tonumber(menu.font_line_h)
    if flh and flh > 0 then
      return math.max(1, math.floor(flh * sc + 0.5))
    end
    return 16 * sc
  end

  local function effective_btn_h()
    return math.max(menu.btn_h, line_h() + 12)
  end

  local function effective_row_h()
    return math.max(menu.panel_row_h, line_h() + 10)
  end

  -- Build normalized radial items (max 4 slots).
  local function build_radial_items(items)
    local out = {}
    if type(items) ~= "table" then return out end
    if #items <= 4 then
      for i = 1, #items do
        out[i] = items[i]
      end
    else
      for i = 1, 3 do
        out[i] = items[i]
      end
      local rest = {}
      for i = 4, #items do
        rest[#rest + 1] = items[i]
      end
      out[4] = { label = menu.more_label, more = true, children = rest }
    end
    return out
  end

  -- Compute radial button dimensions & center clamped inside screen bounds.
  function menu:compute_radial_layout(g)
    local gr = g or g_ref()
    local W = self.screen_w
    local H = self.screen_h
    local m = self.margin
    local r = self.radius
    local sc = math.max(1, math.min(8, math.floor(tonumber(self.text_scale) or 1)))
    local lh = line_h()
    local line_gap = 2 * sc
    local btn_pad_x = self.btn_pad_x
    local btn_pad_y = self.btn_pad_y or 6
    local title_pad_x = 10
    local title_pad_y = 7
    local slot_gap = 6
    local max_box_w = math.max(self.btn_min_w, tonumber(self.btn_max_w) or 120)
    local btn_inner_max = math.max(32, max_box_w - btn_pad_x * 2)
    local title_inner_max = math.max(32, max_box_w - title_pad_x * 2)

    local function wrap_and_measure(text, inner_max)
      local lines = presentation_mod.wrap_text(tostring(text or ""), inner_max, sc, gr)
      local ws = {}
      local max_w = 0
      for j, ln in ipairs(lines) do
        local lw = measure_w(ln, gr)
        ws[j] = lw
        if lw > max_w then max_w = lw end
      end
      local text_h = #lines * lh + math.max(0, #lines - 1) * line_gap
      return lines, ws, max_w, text_h
    end

    -- Wrap and measure center title badge
    local title_lines, title_ws, title_max_lw, title_text_h = wrap_and_measure(self.title, title_inner_max)
    local title_w = math.max(68, title_max_lw + title_pad_x * 2)
    local title_h = title_text_h + title_pad_y * 2

    -- Wrap and measure each radial slot first, then push outward if overlapping
    local slot_infos = {}
    for i, item in ipairs(self.radial_items) do
      local d = SLOT_DIRS[i]
      local lbl = tostring(item.label or "")
      local lines, ws, max_lw, text_h = wrap_and_measure(lbl, btn_inner_max)
      local bw = math.max(self.btn_min_w, max_lw + btn_pad_x * 2)
      local bh = math.max(self.btn_h, text_h + btn_pad_y * 2)
      local ox = d.dx * r
      local oy = d.dy * r
      if d.dx ~= 0 then
        local min_dist = math.ceil((title_w + bw) / 2) + slot_gap
        if math.abs(ox) < min_dist then ox = d.dx * min_dist end
      end
      if d.dy ~= 0 then
        local min_dist = math.ceil((title_h + bh) / 2) + slot_gap
        if math.abs(oy) < min_dist then oy = d.dy * min_dist end
      end
      slot_infos[i] = {
        index = i,
        dir = d.name,
        dx = d.dx,
        dy = d.dy,
        ox = ox,
        oy = oy,
        item = item,
        label = lbl,
        lines = lines,
        line_ws = ws,
        line_h = lh,
        line_gap = line_gap,
        w = bw,
        h = bh,
        expandable = is_expandable(item),
      }
    end

    -- Resolve any slot-vs-slot overlap (including diagonal pairs) by pushing outward
    for _ = 1, 8 do
      local pushed = false
      for i = 1, #slot_infos do
        local si = slot_infos[i]
        local ri = { x = si.ox - si.w / 2, y = si.oy - si.h / 2, w = si.w, h = si.h }
        for j = i + 1, #slot_infos do
          local sj = slot_infos[j]
          local rj = { x = sj.ox - sj.w / 2, y = sj.oy - sj.h / 2, w = sj.w, h = sj.h }
          if rects_overlap(ri, rj, slot_gap) then
            local need_x = (si.w + sj.w) / 2 + slot_gap - math.abs(si.ox - sj.ox)
            local need_y = (si.h + sj.h) / 2 + slot_gap - math.abs(si.oy - sj.oy)
            if need_x <= need_y then
              if si.dx ~= 0 then si.ox = si.ox + si.dx * math.ceil(need_x) end
              if sj.dx ~= 0 then sj.ox = sj.ox + sj.dx * math.ceil(need_x) end
            else
              if si.dy ~= 0 then si.oy = si.oy + si.dy * math.ceil(need_y) end
              if sj.dy ~= 0 then sj.oy = sj.oy + sj.dy * math.ceil(need_y) end
            end
            ri.x = si.ox - si.w / 2
            ri.y = si.oy - si.h / 2
            pushed = true
          end
        end
      end
      if not pushed then break end
    end

    -- Determine radial bounding extents relative to (cx, cy)
    local min_dx = -title_w / 2
    local max_dx = title_w / 2
    local min_dy = -title_h / 2
    local max_dy = title_h / 2
    for i = 1, #slot_infos do
      local si = slot_infos[i]
      min_dx = math.min(min_dx, si.ox - si.w / 2)
      max_dx = math.max(max_dx, si.ox + si.w / 2)
      min_dy = math.min(min_dy, si.oy - si.h / 2)
      max_dy = math.max(max_dy, si.oy + si.h / 2)
    end

    local lo_x, hi_x = m - min_dx, W - m - max_dx
    local lo_y, hi_y = m - min_dy, H - m - max_dy
    local cx = (lo_x <= hi_x) and clamp(self.cx, lo_x, hi_x) or (W / 2 - (min_dx + max_dx) / 2)
    local cy = (lo_y <= hi_y) and clamp(self.cy, lo_y, hi_y) or (H / 2 - (min_dy + max_dy) / 2)

    local slots = {}
    for i, si in ipairs(slot_infos) do
      slots[i] = {
        index = si.index,
        dir = si.dir,
        item = si.item,
        label = si.label,
        lines = si.lines,
        line_ws = si.line_ws,
        line_h = si.line_h,
        line_gap = si.line_gap,
        x = math.floor(cx + si.ox - si.w / 2 + 0.5),
        y = math.floor(cy + si.oy - si.h / 2 + 0.5),
        w = si.w,
        h = si.h,
        expandable = si.expandable,
      }
    end

    local title_rect = {
      x = math.floor(cx - title_w / 2 + 0.5),
      y = math.floor(cy - title_h / 2 + 0.5),
      w = title_w,
      h = title_h,
      lines = title_lines,
      line_ws = title_ws,
      line_h = lh,
      line_gap = line_gap,
    }

    local bounds = {
      x = math.floor(cx + min_dx + 0.5),
      y = math.floor(cy + min_dy + 0.5),
      w = math.floor(max_dx - min_dx + 0.5),
      h = math.floor(max_dy - min_dy + 0.5),
    }

    return {
      cx = cx,
      cy = cy,
      slots = slots,
      title_rect = title_rect,
      bounds = bounds,
    }
  end

  -- Position and size a vertical panel next to an anchor rect with auto left/right flip and scroll metrics.
  function menu:layout_panel(panel, g)
    local gr = g or g_ref()
    local W = self.screen_w
    local H = self.screen_h
    local m = self.margin
    local row_h = effective_row_h()
    local pad_x = self.panel_pad_x
    local items = panel.items or {}

    local max_lbl_w = 0
    local has_children = false
    for _, it in ipairs(items) do
      local lbl = tostring(it.label or "")
      local exp = is_expandable(it)
      if exp then has_children = true end
      local extra = exp and (measure_w(" >", gr) + 8) or 0
      local w = measure_w(lbl, gr) + extra
      if w > max_lbl_w then max_lbl_w = w end
    end
    local pw = math.min(W - m * 2, math.max(self.panel_min_w, max_lbl_w + pad_x * 2))

    local indicator_h = 20
    local max_body_h = math.max(row_h, H - m * 2)
    local full_h = #items * row_h
    local scrollable = (full_h > max_body_h)
    local visible_count
    local ph
    if scrollable then
      local avail = math.max(row_h, H - m * 2 - indicator_h * 2)
      visible_count = math.max(1, math.floor(avail / row_h))
      if visible_count > #items then visible_count = #items end
      ph = visible_count * row_h + indicator_h * 2
    else
      visible_count = #items
      ph = math.max(row_h, full_h)
    end

    local max_scroll = math.max(0, #items - visible_count)
    panel.scroll = clamp(panel.scroll or 0, 0, max_scroll)
    panel.visible_count = visible_count
    panel.max_scroll = max_scroll
    panel.scrollable = scrollable
    panel.indicator_h = scrollable and indicator_h or 0
    panel.w = pw
    panel.h = ph

    local anchor = panel.anchor_rect or { x = self.cx, y = self.cy, w = 0, h = 0 }
    local gap = self.panel_gap
    local px_right = anchor.x + anchor.w + gap
    local px_left = anchor.x - gap - pw
    -- Reserve room for a child submenu when laying out a parent panel that has expandable items.
    local reserve = (panel.parent_slot and has_children) and (self.panel_min_w + gap + 24) or 0

    local side = "right"
    local px
    if px_right + pw + reserve <= W - m then
      px = px_right
      side = "right"
    elseif px_left - reserve >= m then
      px = px_left
      side = "left"
    elseif px_right + pw <= W - m then
      px = px_right
      side = "right"
    elseif px_left >= m then
      px = px_left
      side = "left"
    else
      -- Choose whichever side has more room, then clamp inside screen
      local space_right = (W - m) - px_right
      local space_left = anchor.x - gap - m
      if space_left > space_right then
        side = "left"
        px = clamp(px_left, m, math.max(m, W - m - pw))
      else
        side = "right"
        px = clamp(px_right, m, math.max(m, W - m - pw))
      end
    end

    -- For nested panels, prefer inheriting parent's side so submenus fan outward cleanly.
    if panel.prefer_side == "left" and px_left >= m then
      px = px_left
      side = "left"
    elseif panel.prefer_side == "right" and px_right + pw <= W - m then
      px = px_right
      side = "right"
    end

    local py = clamp(anchor.y, m, math.max(m, H - m - ph))
    panel.x = math.floor(px + 0.5)
    panel.y = math.floor(py + 0.5)
    panel.side = side
    return panel
  end

  function menu:relayout(g)
    if not self.open_state then return nil end
    local rad = self:compute_radial_layout(g)
    for depth, p in ipairs(self.panels) do
      if depth == 1 and p.parent_slot and rad.slots[p.parent_slot] then
        p.anchor_rect = rad.slots[p.parent_slot]
      elseif depth > 1 then
        local prev = self.panels[depth - 1]
        if prev and p.parent_index then
          local row_h = effective_row_h()
          local row_offset = p.parent_index - 1 - (prev.scroll or 0)
          local ry = prev.y + (prev.indicator_h or 0) + row_offset * row_h
          p.anchor_rect = { x = prev.x, y = ry, w = prev.w, h = row_h }
        end
      end
      self:layout_panel(p, g)
    end
    self.last_layout = { radial = rad, panels = self.panels }
    return self.last_layout
  end

  function menu:open(cfg)
    cfg = cfg or {}
    self.screen_w = cfg.screen_w or self.screen_w or 1280
    self.screen_h = cfg.screen_h or self.screen_h or 720
    self.cx = tonumber(cfg.x) or (self.screen_w / 2)
    self.cy = tonumber(cfg.y) or (self.screen_h / 2)
    self.title = tostring(cfg.title or "")
    self.target = cfg.target
    self.radial_items = build_radial_items(cfg.items or {})
    self.panels = {}
    self.hovered_slot = nil
    self.hovered_panel = nil
    self.hovered_row = nil
    self.on_select = cfg.on_select
    self.on_close = cfg.on_close
    self.open_state = true
    if self._locked_ids then
      local prev_inst = self._lock_inst or self.inst
      if prev_inst then
        for _, id in ipairs(self._locked_ids) do
          if type(prev_inst.unlock_character) == "function" then
            prev_inst:unlock_character(id, "menu")
          end
        end
      end
      self._locked_ids = nil
      self._lock_inst = nil
    end
    local inst_ref = cfg.inst or self.inst
    self._lock_inst = inst_ref
    self._locked_ids = {}
    if inst_ref and inst_ref.actors then
      if inst_ref.player_id and inst_ref.actors[inst_ref.player_id] then
        inst_ref:lock_character(inst_ref.player_id, "menu")
        self._locked_ids[#self._locked_ids + 1] = inst_ref.player_id
      end
      local tid = cfg.target_id
      if not tid and type(cfg.target) == "table" then
        if cfg.target.kind == "actor" and type(cfg.target.target) == "table" then
          tid = cfg.target.target.id
        else
          tid = cfg.target.id
        end
      elseif not tid and type(cfg.target) == "string" then
        tid = cfg.target
      end
      if type(tid) == "string" and tid ~= inst_ref.player_id and inst_ref.actors[tid] then
        inst_ref:lock_character(tid, "menu")
        self._locked_ids[#self._locked_ids + 1] = tid
      end
    end
    self:relayout(cfg.g)
    return true
  end

  function menu:is_open()
    return self.open_state == true
  end

  function menu:is_hovering()
    if not self.open_state then return false end
    return (self.hovered_slot ~= nil) or (self.hovered_panel ~= nil and self.hovered_row ~= nil)
  end

  function menu:close()
    if not self.open_state then return false end
    local cb = self.on_close
    local inst_ref = self._lock_inst or self.inst
    if inst_ref and self._locked_ids then
      for _, id in ipairs(self._locked_ids) do
        if type(inst_ref.unlock_character) == "function" then
          inst_ref:unlock_character(id, "menu")
        end
      end
    end
    self._locked_ids = nil
    self._lock_inst = nil
    self.open_state = false
    self.panels = {}
    self.radial_items = {}
    self.hovered_slot = nil
    self.hovered_panel = nil
    self.hovered_row = nil
    self.last_layout = nil
    self.on_select = nil
    self.on_close = nil
    self.target = nil
    if cb then
      local ok, err = pcall(cb)
      if not ok and inst_ref and inst_ref.dbg and type(inst_ref.dbg.warn) == "function" then
        inst_ref.dbg:warn("[menu on_close error] " .. tostring(err))
      end
    end
    return true
  end

  function menu:pop_layer()
    if not self.open_state then return false, "closed" end
    if #self.panels > 0 then
      table.remove(self.panels)
      self.hovered_panel = nil
      self.hovered_row = nil
      self:relayout()
      return true, "pop_panel"
    end
    self:close()
    return true, "close"
  end

  local function open_panel_from_slot(slot_idx)
    local lay = menu.last_layout or menu:relayout()
    if not lay then return false end
    local slot = lay.radial.slots[slot_idx]
    if not slot or not is_expandable(slot.item) then return false end
    menu.panels = {}
    local p = {
      items = slot.item.children or {},
      scroll = 0,
      parent_slot = slot_idx,
      parent_index = nil,
      anchor_rect = slot,
    }
    menu.panels[1] = p
    menu:layout_panel(p)
    return true
  end

  local function open_child_panel(depth, item_idx)
    local parent = menu.panels[depth]
    if not parent then return false end
    local item = parent.items and parent.items[item_idx]
    if not item or not is_expandable(item) then
      -- Trim any deeper child panel that belonged to a sibling
      while #menu.panels > depth do
        table.remove(menu.panels)
      end
      return false
    end
    -- Already open for this exact parent item
    if menu.panels[depth + 1] and menu.panels[depth + 1].parent_index == item_idx then
      return true
    end
    while #menu.panels > depth do
      table.remove(menu.panels)
    end
    local row_h = effective_row_h()
    local row_offset = item_idx - 1 - (parent.scroll or 0)
    local ry = parent.y + (parent.indicator_h or 0) + row_offset * row_h
    local child = {
      items = item.children or {},
      scroll = 0,
      parent_slot = nil,
      parent_index = item_idx,
      prefer_side = parent.side,
      anchor_rect = { x = parent.x, y = ry, w = parent.w, h = row_h },
    }
    menu.panels[depth + 1] = child
    menu:layout_panel(child)
    return true
  end

  -- Hit test a panel: returns "up", "down", or row index (1..#items), or nil if outside.
  local function hit_panel(px, py, p)
    if not point_in_rect(px, py, p) then return nil end
    local ih = p.indicator_h or 0
    if p.scrollable then
      if py < p.y + ih then return "up" end
      if py >= p.y + p.h - ih then return "down" end
    end
    local rel_y = py - (p.y + ih)
    local vis_idx = math.floor(rel_y / effective_row_h())
    if vis_idx < 0 or vis_idx >= p.visible_count then return nil end
    local idx = (p.scroll or 0) + vis_idx + 1
    if idx >= 1 and idx <= #(p.items or {}) then
      return idx
    end
    return nil
  end

  function menu:on_mouse_move(x, y, inside)
    if not self.open_state then return false end
    if inside == false then
      self.hovered_slot = nil
      self.hovered_panel = nil
      self.hovered_row = nil
      return true
    end
    local lay = self.last_layout or self:relayout()
    if not lay then return true end

    -- Check panels from topmost (deepest) to bottom
    for depth = #self.panels, 1, -1 do
      local p = self.panels[depth]
      local h = hit_panel(x, y, p)
      if h ~= nil then
        self.hovered_slot = nil
        if type(h) == "number" then
          self.hovered_panel = depth
          self.hovered_row = h
          -- Hovering an item with children expands its submenu
          local item = p.items[h]
          if is_expandable(item) then
            open_child_panel(depth, h)
          else
            while #self.panels > depth do
              table.remove(self.panels)
            end
          end
        else
          self.hovered_panel = depth
          self.hovered_row = nil
        end
        return true
      end
    end

    -- Check radial slots
    for i, slot in ipairs(lay.radial.slots) do
      if point_in_rect(x, y, slot) then
        self.hovered_slot = i
        self.hovered_panel = nil
        self.hovered_row = nil
        return true
      end
    end

    self.hovered_slot = nil
    self.hovered_panel = nil
    self.hovered_row = nil
    return true
  end

  function menu:scroll_panel(depth, delta)
    local p = self.panels[depth or #self.panels]
    if not p or not p.scrollable then return false end
    local old = p.scroll or 0
    local nxt = clamp(old + delta, 0, p.max_scroll or 0)
    if nxt == old then return false end
    p.scroll = nxt
    -- Close deeper child panels since parent anchor rows shifted
    while #self.panels > (depth or #self.panels) do
      table.remove(self.panels)
    end
    return true
  end

  function menu:on_wheel(delta_y)
    if not self.open_state then return false end
    if #self.panels == 0 then return true end
    local d = tonumber(delta_y) or 0
    if d == 0 then return true end
    local target_depth = self.hovered_panel or #self.panels
    -- Positive delta_y typically scrolls up (-1), negative scrolls down (+1)
    local step = (d > 0) and -1 or 1
    self:scroll_panel(target_depth, step)
    return true
  end

  function menu:on_mouse(x, y, button, pressed)
    if not self.open_state then return false, nil end
    if not pressed then return true, "ignore_release" end

    if button == "right" then
      self:close()
      return true, "close_all"
    end

    local lay = self.last_layout or self:relayout()
    if not lay then
      self:close()
      return true, "close_all"
    end

    -- Check panels from topmost (deepest) to bottom
    for depth = #self.panels, 1, -1 do
      local p = self.panels[depth]
      local h = hit_panel(x, y, p)
      if h ~= nil then
        if h == "up" then
          self:scroll_panel(depth, -1)
          return true, "scroll_up"
        elseif h == "down" then
          self:scroll_panel(depth, 1)
          return true, "scroll_down"
        elseif type(h) == "number" then
          local item = p.items[h]
          if is_expandable(item) then
            open_child_panel(depth, h)
            return true, "expand:" .. tostring(item.label or "")
          end
          local cb = self.on_select
          local tgt = self.target
          self:close()
          if cb then cb(item, tgt) end
          return true, "select:" .. tostring(item.label or "")
        end
      end
    end

    -- Check radial slots
    for i, slot in ipairs(lay.radial.slots) do
      if point_in_rect(x, y, slot) then
        local item = slot.item
        if is_expandable(item) then
          open_panel_from_slot(i)
          return true, "expand:" .. tostring(item.label or "")
        end
        local cb = self.on_select
        local tgt = self.target
        self:close()
        if cb then cb(item, tgt) end
        return true, "select:" .. tostring(item.label or "")
      end
    end

    -- Click on center title badge absorbs without closing? Spec says outside click closes all.
    if point_in_rect(x, y, lay.radial.title_rect) then
      return true, "title_noop"
    end

    -- Outside click closes all
    self:close()
    return true, "close_all"
  end

  function menu:on_key(key, _mods, pressed)
    if not self.open_state then return false, nil end
    if not pressed then return true, "ignore_release" end
    local k = tostring(key or ""):lower()
    if k == "escape" or k == "esc" then
      return self:pop_layer()
    elseif k == "up" or k == "arrowup" then
      if #self.panels > 0 then
        self:scroll_panel(#self.panels, -1)
        return true, "scroll_up"
      end
      return true, "noop"
    elseif k == "down" or k == "arrowdown" then
      if #self.panels > 0 then
        self:scroll_panel(#self.panels, 1)
        return true, "scroll_down"
      end
      return true, "noop"
    end
    -- Swallow all other keys while menu is open
    return true, "swallowed"
  end

  function menu:draw(g, W, H)
    if self._adm_defer_draw then return end
    if not self.open_state or not g then return end
    if W then self.screen_w = W end
    if H then self.screen_h = H end
    local lay = self:relayout(g)
    if not lay then return end
    local th = self.theme
    local sc = self.text_scale
    local lh = line_h()
    local row_h = effective_row_h()

    local function draw_centered_lines(rect, color)
      local lines = rect.lines or { "" }
      local lws = rect.line_ws or {}
      local r_lh = rect.line_h or lh
      local r_gap = rect.line_gap or 0
      local total_h = #lines * r_lh + math.max(0, #lines - 1) * r_gap
      local start_y = rect.y + math.floor((rect.h - total_h) / 2 + 0.5)
      for j, ln in ipairs(lines) do
        local lw = lws[j] or measure_w(ln, g)
        local tx = rect.x + math.floor((rect.w - lw) / 2 + 0.5)
        local ty = start_y + (j - 1) * (r_lh + r_gap)
        g.text(tx, ty, ln, color, { scale = sc })
      end
    end

    -- Draw radial slots (rounded buttons)
    for i, slot in ipairs(lay.radial.slots) do
      local is_hov = (self.hovered_slot == i)
      local is_exp_open = (self.panels[1] and self.panels[1].parent_slot == i)
      local bg = is_hov and th.bg_hover or (is_exp_open and th.bg_active or th.bg)
      draw_rounded_box(g, slot.x, slot.y, slot.w, slot.h, 8, bg, nil)
      draw_centered_lines(slot, is_hov and th.text_hover or th.text)
    end

    -- Draw center target title badge
    local tr = lay.radial.title_rect
    draw_rounded_box(g, tr.x, tr.y, tr.w, tr.h, 6, th.title_bg, nil)
    draw_centered_lines(tr, th.title_text)

    -- Draw Stage 2+ vertical panels
    for depth, p in ipairs(self.panels) do
      g.fill(p.x, p.y, p.w, p.h, th.bg)

      local ih = p.indicator_h or 0
      if p.scrollable then
        -- Top scroll indicator (fill only — no divider line per pie-menu rule)
        local can_up = (p.scroll > 0)
        g.fill(p.x + 1, p.y + 1, p.w - 2, ih - 1, th.scroll_bg)
        local up_lbl = "^"
        local up_tw = measure_w(up_lbl, g)
        g.text(p.x + math.floor((p.w - up_tw) / 2 + 0.5), p.y + math.floor((ih - lh) / 2 + 0.5), up_lbl, can_up and th.text_hover or th.border, { scale = sc })
        -- Bottom scroll indicator (fill only — no divider line per pie-menu rule)
        local can_dn = (p.scroll < p.max_scroll)
        local by = p.y + p.h - ih
        g.fill(p.x + 1, by, p.w - 2, ih - 1, th.scroll_bg)
        local dn_lbl = "v"
        local dn_tw = measure_w(dn_lbl, g)
        g.text(p.x + math.floor((p.w - dn_tw) / 2 + 0.5), by + math.floor((ih - lh) / 2 + 0.5), dn_lbl, can_dn and th.text_hover or th.border, { scale = sc })
      end

      for vi = 0, p.visible_count - 1 do
        local idx = (p.scroll or 0) + vi + 1
        local it = p.items[idx]
        if it then
          local ry = p.y + ih + vi * row_h
          local is_hov = (self.hovered_panel == depth and self.hovered_row == idx)
          local is_open_parent = (self.panels[depth + 1] and self.panels[depth + 1].parent_index == idx)
          if is_hov then
            g.fill(p.x + 1, ry + 1, p.w - 2, row_h - 2, th.bg_hover)
            -- no hover outline
          elseif is_open_parent then
            g.fill(p.x + 1, ry + 1, p.w - 2, row_h - 2, th.bg_active)
          end
          local lbl = tostring(it.label or "")
          local ty = ry + math.floor((row_h - lh) / 2 + 0.5)
          g.text(p.x + self.panel_pad_x, ty, lbl, is_hov and th.text_hover or th.text, { scale = sc })
          if is_expandable(it) then
            local aw = measure_w(">", g)
            g.text(p.x + p.w - self.panel_pad_x - aw, ty, ">", is_hov and th.text_hover or th.arrow, { scale = sc })
          end
        end
      end
    end
  end

  return menu
end

return M
