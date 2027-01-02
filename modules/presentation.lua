-- modules/presentation.lua — Built-in ADM presentation renderers & layout helpers.
-- Implements standard styles:
--   speech  = "box_overhead"   (semi-transparent box above speaker's head)
--   choices = "near_speakers"  (choice list positioned beside the speaker)
-- Zero game-specific strings, colors, coordinates, or asset paths.

local theme_mod = require("modules.theme")

local M = {}

M.SPEECH_MARGIN = 16
M.SPEECH_MAX_WIDTH = 440
M.SPEECH_SCALE = 1
M.MIN_LINE_DURATION = 1.5
M.OUTLINE_COLOR = "#0B0D14"
M.DEFAULT_BOX_BG = theme_mod.with_alpha(theme_mod.DEFAULT.panel, 0.45)
M.DEFAULT_TEXT_COLOR = theme_mod.DEFAULT.text
M.DEFAULT_CHOICE_BG = theme_mod.with_alpha(theme_mod.DEFAULT.panel, 0.78)
M.DEFAULT_CHOICE_HOVER_BG = theme_mod.with_alpha(theme_mod.mix_hex(theme_mod.DEFAULT.panel, theme_mod.DEFAULT.primary, 0.35), 0.90)
M.DEFAULT_CHOICE_BORDER = theme_mod.DEFAULT.primary
M.DEFAULT_CHOICE_HOVER_BORDER = theme_mod.DEFAULT.secondary
M.DEFAULT_CHOICE_TEXT = theme_mod.DEFAULT.secondary
M.DEFAULT_CHOICE_HOVER_TEXT = theme_mod.DEFAULT.text

M.NARRATION_WIDTH = 960
M.NARRATION_MARGIN = 24
M.NARRATION_BG = theme_mod.with_alpha(theme_mod.DEFAULT.panel, 0.85)
M.NARRATION_TEXT_COLOR = theme_mod.DEFAULT.text
M.NARRATION_SCALE = 2
M.NARRATION_MAX_LINES = 4
M.NARRATION_CPS = 35
M.NARRATION_PAD_X = 28
M.NARRATION_PAD_Y = 20
M.NARRATION_LINE_GAP = 8

M.NARRATION_SPEAKERS = {
  narration = true,
}

function M.set_narration_speakers(list)
  local set = { narration = true }
  if type(list) == "table" then
    for k, v in pairs(list) do
      if type(k) == "number" and type(v) == "string" and v ~= "" then
        set[v] = true
      elseif type(k) == "string" and v then
        set[k] = true
      end
    end
  end
  M.NARRATION_SPEAKERS = set
  return set
end

function M.is_narration(speaker)
  return speaker ~= nil and (M.NARRATION_SPEAKERS[speaker] == true or speaker == "지문")
end

local OUTLINE_OFFSETS = {
  { -1, -1 }, { 0, -1 }, { 1, -1 },
  { -1,  0 },            { 1,  0 },
  { -1,  1 }, { 0,  1 }, { 1,  1 },
}

-- Pure Lua UTF-8 character splitter (5.1/5.2/5.3/5.4/LuaJIT compatible).
function M.utf8_chars(s)
  local out = {}
  if type(s) ~= "string" then return out end
  local len = #s
  local i = 1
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
    out[#out + 1] = { str = s:sub(i, i + n - 1), cp = cp }
    i = i + n
  end
  return out
end

function M.utf8_len(s)
  return #M.utf8_chars(s)
end

function M.utf8_prefix(s, n_chars)
  local n = math.floor(tonumber(n_chars) or 0)
  if n <= 0 then return "" end
  local chars = M.utf8_chars(s)
  if n >= #chars then return tostring(s or "") end
  local parts = {}
  for i = 1, n do
    parts[i] = chars[i].str
  end
  return table.concat(parts)
end

-- Exact mirror of pyro.game's 8x8 ASCII + 16x16 Hangul bitmap font metrics.
function M.text_width(text, scale, g)
  local sc = math.max(1, math.min(8, math.floor(tonumber(scale) or 1)))
  if g and type(g.text_width) == "function" then
    local ok, w = pcall(g.text_width, tostring(text or ""), { scale = sc })
    if ok and type(w) == "number" then
      return w
    end
  end
  local w = 0
  local chars = M.utf8_chars(tostring(text or ""))
  for _, c in ipairs(chars) do
    local cp = c.cp
    if cp < 0x80 then
      if cp >= 0x20 and cp <= 0x7E then
        w = w + 8 * sc
      end
    else
      w = w + 16 * sc
    end
  end
  return w
end

function M.line_height(scale, line_h_opt)
  local sc = math.max(1, math.min(8, math.floor(tonumber(scale) or 1)))
  local lh = tonumber(line_h_opt)
  if lh and lh > 0 then
    return math.max(1, math.floor(lh * sc + 0.5))
  end
  return 16 * sc
end

-- Character-count-proportional auto-advance duration (minimum 1.5s).
function M.line_duration(text, min_s)
  local n = M.utf8_len(text)
  local floor_s = tonumber(min_s) or M.MIN_LINE_DURATION
  return math.max(floor_s, 0.8 + n * 0.09)
end

function M.wrap_text(text, max_px, scale, g)
  local s = tostring(text or "")
  if s == "" then return { "" } end
  local sc = scale or M.SPEECH_SCALE
  local limit = math.max(32, tonumber(max_px) or M.SPEECH_MAX_WIDTH)
  if M.text_width(s, sc, g) <= limit then
    return { s }
  end

  local lines = {}
  local chars = M.utf8_chars(s)
  local cur = ""
  local cur_w = 0
  local last_space_idx = nil
  local last_space_prefix = nil

  local i = 1
  while i <= #chars do
    local ch = chars[i]
    local cw = M.text_width(ch.str, sc, g)
    if cur ~= "" and cur_w + cw > limit then
      if last_space_idx and last_space_prefix and last_space_prefix ~= "" then
        lines[#lines + 1] = last_space_prefix
        cur = ""
        cur_w = 0
        i = last_space_idx + 1
        while i <= #chars and chars[i].str == " " do
          i = i + 1
        end
        last_space_idx = nil
        last_space_prefix = nil
      else
        lines[#lines + 1] = cur
        cur = ""
        cur_w = 0
        if ch.str == " " then
          i = i + 1
        end
        last_space_idx = nil
        last_space_prefix = nil
      end
    else
      if ch.str == " " then
        last_space_idx = i
        last_space_prefix = cur
      end
      cur = cur .. ch.str
      cur_w = cur_w + cw
      i = i + 1
    end
  end
  if cur ~= "" then
    lines[#lines + 1] = cur
  end
  if #lines == 0 then
    lines[1] = ""
  end
  return lines
end

function M.to_hex(col, fallback)
  if type(col) == "string" and col:sub(1, 1) == "#" then
    return col
  end
  if type(col) == "number" then
    return string.format("#%06X", math.floor(col) % 0x1000000)
  end
  return fallback or M.DEFAULT_TEXT_COLOR
end

local TEXT_OPTS_CACHE = {}

function M.draw_outlined_text(g, x, y, text, color, scale, outline_color)
  if not g or type(g.text) ~= "function" then return end
  local sc = scale or 1
  local opts = TEXT_OPTS_CACHE[sc]
  if not opts then
    opts = { scale = sc }
    TEXT_OPTS_CACHE[sc] = opts
  end
  local oc = outline_color or M.OUTLINE_COLOR
  for i = 1, #OUTLINE_OFFSETS do
    local o = OUTLINE_OFFSETS[i]
    g.text(x + o[1], y + o[2], text, oc, opts)
  end
  g.text(x, y, text, M.to_hex(color, M.DEFAULT_TEXT_COLOR), opts)
end

local function rects_overlap(ax, ay, aw, ah, bx, by, bw, bh)
  return ax < bx + bw and ax + aw > bx and ay < by + bh and ay + ah > by
end

-- Compute speech box layout above speaker's head, clamped inside screen and pushed
-- upward when overlapping existing occupied rectangles.
function M.compute_box_overhead_layout(text, anchor_x, anchor_top_y, W, H, opts, g)
  opts = opts or {}
  local sc = opts.scale or M.SPEECH_SCALE
  local w_scr = tonumber(W) or 1280
  local h_scr = tonumber(H) or 720
  local margin = opts.margin or M.SPEECH_MARGIN
  local max_w = math.min(opts.max_width or M.SPEECH_MAX_WIDTH, math.max(80, w_scr - margin * 2))
  local lines = M.wrap_text(text, max_w, sc, g)
  local lh = M.line_height(sc, opts.line_h)
  local gap = 4 * sc
  local block_w = 0
  local line_ws = {}
  for i, ln in ipairs(lines) do
    local lw = M.text_width(ln, sc, g)
    line_ws[i] = lw
    if lw > block_w then block_w = lw end
  end
  local block_h = #lines * lh + math.max(0, #lines - 1) * gap
  local pad_x = opts.pad_x or 12
  local pad_y = opts.pad_y or 8

  local bx = math.floor((tonumber(anchor_x) or (w_scr / 2)) - block_w / 2 + 0.5)
  local by = math.floor((tonumber(anchor_top_y) or (h_scr / 2)) - 14 - block_h + 0.5)

  if bx < margin then bx = margin end
  if bx + block_w > w_scr - margin then bx = w_scr - margin - block_w end
  if bx < margin then bx = margin end

  if by < margin then by = margin end
  if by + block_h > h_scr - margin then by = h_scr - margin - block_h end
  if by < margin then by = margin end

  local box_x = bx - pad_x
  local box_y = by - pad_y
  local box_w = block_w + pad_x * 2
  local box_h = block_h + pad_y * 2

  -- Avoid overlapping any already-placed boxes by shifting upward (then clamping).
  local occupied = opts.occupied
  if type(occupied) == "table" and #occupied > 0 then
    local guard = 0
    local shifted = true
    while shifted and guard < 8 do
      shifted = false
      guard = guard + 1
      for _, oc in ipairs(occupied) do
        if rects_overlap(box_x, box_y, box_w, box_h, oc.x, oc.y, oc.w, oc.h) then
          local next_by = oc.y - 6 - box_h
          if next_by >= margin - pad_y then
            box_y = next_by
            by = box_y + pad_y
            shifted = true
          end
        end
      end
    end
  end

  return {
    lines = lines,
    line_ws = line_ws,
    x = bx,
    y = by,
    w = block_w,
    h = block_h,
    box_x = box_x,
    box_y = box_y,
    box_w = box_w,
    box_h = box_h,
    pad_x = pad_x,
    pad_y = pad_y,
    line_h = lh,
    gap = gap,
    scale = sc,
  }
end

function M.draw_box_overhead(g, W, H, say_data, opts)
  if not g or not say_data or not say_data.text then return nil end
  opts = opts or {}
  local anchor_x = say_data.anchor_x or ((tonumber(W) or 1280) / 2)
  local anchor_top_y = say_data.anchor_top_y or ((tonumber(H) or 720) / 2)
  local layout = M.compute_box_overhead_layout(say_data.text, anchor_x, anchor_top_y, W, H, opts, g)
  local bg = say_data.bg_color or opts.bg_color or M.DEFAULT_BOX_BG
  local border = opts.border_color
  local color = M.to_hex(say_data.color or opts.color, M.DEFAULT_TEXT_COLOR)
  local outline = opts.outline_color or M.OUTLINE_COLOR

  if type(g.fill) == "function" then
    g.fill(layout.box_x, layout.box_y, layout.box_w, layout.box_h, bg)
  end
  if border and type(g.rect) == "function" then
    g.rect(layout.box_x, layout.box_y, layout.box_w, layout.box_h, border)
  end
  for i, ln in ipairs(layout.lines) do
    local lw = layout.line_ws[i] or 0
    local lx = layout.x + math.floor((layout.w - lw) / 2 + 0.5)
    local ly = layout.y + (i - 1) * (layout.line_h + layout.gap)
    M.draw_outlined_text(g, lx, ly, ln, color, layout.scale, outline)
  end
  return layout
end

function M.choice_label(ch, index)
  if type(ch) == "string" then
    return string.format("%d. %s", index, ch)
  end
  local txt = (ch and (ch.text or ch.say or ch.label)) or ""
  return string.format("%d. %s", index, tostring(txt))
end

-- Compute choice rows placed beside the speaker anchor (or bottom center fallback).
function M.compute_near_speakers_layout(choices, W, H, anchor, opts, g)
  local out = {}
  if type(choices) ~= "table" or #choices == 0 then return out end
  opts = opts or {}
  local w_scr = tonumber(W) or 1280
  local h_scr = tonumber(H) or 720
  local sc = opts.scale or 1
  local lh = M.line_height(sc, opts.line_h)
  local pad_y = opts.pad_y or 6
  local row_h = lh + pad_y * 2
  local gap = opts.gap or 4
  local margin = opts.margin or 16
  local max_text_w = 0
  local labels = {}

  for i, ch in ipairs(choices) do
    local lbl = M.choice_label(ch, i)
    labels[i] = lbl
    local lw = M.text_width(lbl, sc, g)
    if lw > max_text_w then max_text_w = lw end
  end

  local bw = math.min(w_scr - 80, math.max(260, max_text_w + 36))
  local bx = math.floor(((anchor and anchor.x) or (w_scr / 2)) - bw / 2 + 0.5)
  bx = math.max(margin, math.min(bx, w_scr - margin - bw))
  local total_h = #choices * row_h + math.max(0, #choices - 1) * gap
  local start_y = h_scr - 24 - total_h
  if anchor and anchor.y then
    start_y = math.floor(math.max(margin, math.min(anchor.y, h_scr - margin - total_h)))
  end

  for i, ch in ipairs(choices) do
    out[i] = {
      index = i,
      label = labels[i],
      choice = ch,
      x = bx,
      y = start_y + (i - 1) * (row_h + gap),
      w = bw,
      h = row_h,
      pad_y = pad_y,
      scale = sc,
    }
  end
  return out
end

function M.hit_choice(px, py, choices, W, H, anchor, opts, g)
  local layout = M.compute_near_speakers_layout(choices, W, H, anchor, opts, g)
  for _, item in ipairs(layout) do
    if px >= item.x and px < item.x + item.w and py >= item.y and py < item.y + item.h then
      return item.index, item.choice
    end
  end
  return nil, nil
end

function M.draw_near_speakers(g, W, H, choices, anchor, hovered_index, opts)
  if not g or type(choices) ~= "table" or #choices == 0 then return nil end
  opts = opts or {}
  local layout = M.compute_near_speakers_layout(choices, W, H, anchor, opts, g)
  local outline = opts.outline_color or M.OUTLINE_COLOR
  for _, item in ipairs(layout) do
    local is_hovered = (hovered_index == item.index)
    local bg = is_hovered and (opts.hover_bg or M.DEFAULT_CHOICE_HOVER_BG) or (opts.bg or M.DEFAULT_CHOICE_BG)
    local border = is_hovered and (opts.hover_border or M.DEFAULT_CHOICE_HOVER_BORDER) or (opts.border or M.DEFAULT_CHOICE_BORDER)
    local fg = is_hovered and (opts.hover_text or M.DEFAULT_CHOICE_HOVER_TEXT) or (opts.text or M.DEFAULT_CHOICE_TEXT)
    if type(g.fill) == "function" then
      g.fill(item.x, item.y, item.w, item.h, bg)
    end
    if type(g.rect) == "function" then
      g.rect(item.x, item.y, item.w, item.h, border)
    end
    M.draw_outlined_text(g, item.x + 14, item.y + item.pad_y, item.label, fg, item.scale, outline)
  end
  return layout
end

-- Paginate narration text into pages of up to max_lines (default 4) using Korean word wrap.
function M.paginate_narration(text, max_px, scale, max_lines, g)
  local sc = scale or M.NARRATION_SCALE
  local limit_lines = math.max(1, math.floor(tonumber(max_lines) or M.NARRATION_MAX_LINES))
  local wrapped = M.wrap_text(tostring(text or ""), max_px, sc, g)
  local pages = {}
  local i = 1
  while i <= #wrapped do
    local p_lines = {}
    local char_count = 0
    for j = 1, limit_lines do
      local ln = wrapped[i]
      if not ln then break end
      p_lines[#p_lines + 1] = ln
      char_count = char_count + M.utf8_len(ln)
      i = i + 1
    end
    pages[#pages + 1] = {
      lines = p_lines,
      text = table.concat(p_lines, "\n"),
      char_count = char_count,
    }
  end
  if #pages == 0 then
    pages[1] = { lines = { "" }, text = "", char_count = 0 }
  end
  return pages
end

-- Compute wide bottom narration box geometry.
function M.compute_narration_layout(W, H, opts)
  opts = opts or {}
  local w_scr = tonumber(W) or 1280
  local h_scr = tonumber(H) or 720
  local margin = tonumber(opts.margin) or M.NARRATION_MARGIN
  local pad_x = tonumber(opts.pad_x) or M.NARRATION_PAD_X
  local pad_y = tonumber(opts.pad_y) or M.NARRATION_PAD_Y
  local sc = math.max(1, math.min(8, math.floor(tonumber(opts.scale) or M.NARRATION_SCALE)))
  local lh = M.line_height(sc, opts.line_h)
  local gap = tonumber(opts.gap) or M.NARRATION_LINE_GAP
  local max_lines = math.max(1, math.floor(tonumber(opts.max_lines) or M.NARRATION_MAX_LINES))
  local box_w = math.min(tonumber(opts.width) or M.NARRATION_WIDTH, math.max(160, w_scr - margin * 2))
  local box_x = math.floor((w_scr - box_w) / 2 + 0.5)
  local inner_w = math.max(80, box_w - pad_x * 2)
  local line_count = opts.line_count or max_lines
  if line_count > max_lines then line_count = max_lines end
  if line_count < 1 then line_count = 1 end
  local box_h = line_count * lh + math.max(0, line_count - 1) * gap + pad_y * 2
  local box_y = h_scr - margin - box_h
  return {
    box_x = box_x,
    box_y = box_y,
    box_w = box_w,
    box_h = box_h,
    text_x = box_x + pad_x,
    text_y = box_y + pad_y,
    inner_w = inner_w,
    pad_x = pad_x,
    pad_y = pad_y,
    line_h = lh,
    gap = gap,
    scale = sc,
    max_lines = max_lines,
  }
end

local NAR_LAYOUT_OPTS = {}

-- Draw wide bottom narration box with no speaker name and UTF-8-safe typewriter reveal.
function M.draw_narration(g, W, H, nar_data, opts)
  if not g or not nar_data then return nil end
  opts = opts or {}
  local sc = math.max(2, tonumber(opts.scale) or tonumber(nar_data.scale) or M.NARRATION_SCALE)
  NAR_LAYOUT_OPTS.width = opts.width or nar_data.width or M.NARRATION_WIDTH
  NAR_LAYOUT_OPTS.margin = opts.margin or M.NARRATION_MARGIN
  NAR_LAYOUT_OPTS.pad_x = opts.pad_x or M.NARRATION_PAD_X
  NAR_LAYOUT_OPTS.pad_y = opts.pad_y or M.NARRATION_PAD_Y
  NAR_LAYOUT_OPTS.scale = sc
  NAR_LAYOUT_OPTS.line_h = opts.line_h or nar_data.line_h
  NAR_LAYOUT_OPTS.gap = opts.gap or M.NARRATION_LINE_GAP
  NAR_LAYOUT_OPTS.max_lines = opts.max_lines or M.NARRATION_MAX_LINES
  local layout = M.compute_narration_layout(W, H, NAR_LAYOUT_OPTS)
  local pages = nar_data.pages
  if type(pages) ~= "table" or #pages == 0 then
    pages = M.paginate_narration(nar_data.text or "", layout.inner_w, layout.scale, layout.max_lines, g)
  end
  local p_idx = math.max(1, math.min(#pages, math.floor(tonumber(nar_data.page_index) or 1)))
  local page = pages[p_idx]
  local total_chars = page.char_count or 0
  local revealed = nar_data.revealed_chars
  if revealed == nil then
    revealed = total_chars
  else
    revealed = math.max(0, math.min(total_chars, math.floor(revealed)))
  end

  local bg = nar_data.bg_color or opts.bg_color or M.NARRATION_BG
  local border = opts.border_color or M.DEFAULT_CHOICE_BORDER
  local divider = opts.divider_color or M.DEFAULT_CHOICE_HOVER_BORDER
  local color = M.to_hex(opts.color or nar_data.color, M.NARRATION_TEXT_COLOR)
  local outline = opts.outline_color or M.OUTLINE_COLOR

  if type(g.fill) == "function" then
    g.fill(layout.box_x, layout.box_y, layout.box_w, layout.box_h, bg)
    g.fill(layout.box_x + 2, layout.box_y + 2, layout.box_w - 4, 3, divider)
  end
  if type(g.rect) == "function" then
    g.rect(layout.box_x, layout.box_y, layout.box_w, layout.box_h, border)
  end

  local visible_lines = {}
  local is_complete = (revealed >= total_chars)
  local rem = revealed
  local p_lines = page.lines
  for i = 1, #p_lines do
    local ln = p_lines[i]
    local draw_str = ""
    if is_complete then
      draw_str = ln
    elseif rem > 0 then
      local ln_len = M.utf8_len(ln)
      if rem >= ln_len then
        draw_str = ln
        rem = rem - ln_len
      else
        draw_str = M.utf8_prefix(ln, rem)
        rem = 0
      end
    end
    visible_lines[i] = draw_str
    if draw_str ~= "" then
      local ly = layout.text_y + (i - 1) * (layout.line_h + layout.gap)
      M.draw_outlined_text(g, layout.text_x, ly, draw_str, color, layout.scale, outline)
    end
  end

  layout.page_index = p_idx
  layout.page_count = #pages
  layout.revealed_chars = revealed
  layout.total_chars = total_chars
  layout.page_complete = is_complete
  layout.visible_lines = visible_lines
  layout.bg_color = bg
  layout.text_color = color
  return layout
end

return M
