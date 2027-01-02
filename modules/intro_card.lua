-- modules/intro_card.lua — Generic declarative full-screen VN-style character intro card for ADM.
-- Zero game-specific strings, paths, or character names.
--
-- Data schema (declared by game via inst:load_data({ characters = ... })):
--   {
--     id = "npc_a",
--     name = "...",
--     big_name = "NPC_A",    -- optional, defaults to id:upper()
--     subtitle = "...",
--     line = "...",
--     card = "path/to/card.png",
--     color = "#9AD1FF",     -- ignored for accent when theme is injected
--     dark = false,          -- optional, true for dark textured background (full style)
--     style = "wide",        -- optional per-character override ("full" | "wide")
--   }
--
-- Styles (opts.style via intro_card_opts = { style = "wide" | "full" }):
--   - "full" (default): opaque 1280x720 VN card with halftone dots, angled panel,
--                       giant name letters, right portrait, bottom-left rounded band.
--   - "wide": dimmed live scene underneath, full-width horizontal band (y~190..530 at 1280x720)
--             with top/bottom accent lines, left portrait popping above the band (feet aligned
--             to bottom line, scaled to fit height + max width without overlapping text column),
--             right column (accent bar + subtitle + big name + rule + line), skip hint bottom-right.
--
-- Behaviour (timings unchanged):
--   - Triggered automatically the FIRST time talking to a character (flag "met_<id>", saved).
--   - Card slams in from the right in 0.20 s (overshoot + snap), holds 2.80 s,
--     shoots out to the LEFT in 0.15 s.
--   - Background giant name / accent panel (0 ms), character picture (35 ms),
--     and left rounded band + badge + text (55 ms) enter with 30-60 ms parallax offsets.
--   - Full-screen 1280x720 opaque background hides HUD, dock, and version text.
--   - Never waits for input. Click or Space skips. Conversation callback fires right after exit/skip.
--   - Log "Characters" tab can re-view met cards via preview(inst, id) without altering flags or starting dialog.

local state_mod = require("modules.state")
local presentation_mod = require("modules.presentation")
local theme_mod = require("modules.theme")

local M = {}

M.LEAD_S          = 0.40
M.DIM_IN_S        = 0.10
M.ENTER_S         = 0.20
M.HOLD_S          = 2.80
M.EXIT_S          = 0.15
M.TOTAL_S         = M.LEAD_S + M.ENTER_S + M.HOLD_S + M.EXIT_S -- 3.55 s

-- Parallax stagger delays on entry (seconds, 30-60 ms)
M.PARALLAX_BAND_S = 0.000
M.PARALLAX_PIC_S  = 0.035 -- 35 ms
M.PARALLAX_TEXT_S = 0.055 -- 55 ms

-- Visual constants
M.DIM_MAX_ALPHA   = 0.72
M.OUTLINE_COLOR   = "#0B0D14"

local function round(v)
  return math.floor((tonumber(v) or 0) + 0.5)
end

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

-- Fast ease-out with slight overshoot then snap (c1 = 1.35 -> ~6% overshoot)
local function ease_out_back(u)
  u = clamp(u, 0, 1)
  local c1 = 1.35
  local c3 = c1 + 1
  local x = u - 1
  return 1 + c3 * x * x * x + c1 * x * x
end

-- Sharp accelerating exit to the left
local function ease_in_cubic(u)
  u = clamp(u, 0, 1)
  return u * u * u
end

local function parse_rgb(hex)
  local h = tostring(hex or ""):gsub("^#", "")
  if #h >= 6 then
    local r = tonumber(h:sub(1, 2), 16)
    local g = tonumber(h:sub(3, 4), 16)
    local b = tonumber(h:sub(5, 6), 16)
    if r and g and b then return r, g, b end
  end
  return 154, 209, 255
end

local function rgb_hex(r, g, b, a)
  r = clamp(round(r), 0, 255)
  g = clamp(round(g), 0, 255)
  b = clamp(round(b), 0, 255)
  if a ~= nil then
    a = clamp(round(a), 0, 255)
    return string.format("#%02X%02X%02X%02X", r, g, b, a)
  end
  return string.format("#%02X%02X%02X", r, g, b)
end

local function mix_hex(c1, c2, t)
  local r1, g1, b1 = parse_rgb(c1)
  local r2, g2, b2 = parse_rgb(c2)
  t = clamp(t, 0, 1)
  return rgb_hex(r1 + (r2 - r1) * t, g1 + (g2 - g1) * t, b1 + (b2 - b1) * t)
end

local function hex_with_alpha(hex, alpha_01)
  local r, g, b = parse_rgb(hex)
  return rgb_hex(r, g, b, alpha_01 * 255)
end

-- Clean rounded rectangle via horizontal fill scanlines (works on every pyro build)
local function fill_round_rect(g, x, y, w, h, r, color)
  if type(g.fill) ~= "function" or w <= 0 or h <= 0 then return end
  r = math.max(0, math.min(round(r), math.floor(math.min(w, h) * 0.5)))
  if r == 0 then
    g.fill(round(x), round(y), round(w), round(h), color)
    return
  end
  local rx, ry, rw, rh = round(x), round(y), round(w), round(h)
  -- Middle solid band
  if rh - 2 * r > 0 then
    g.fill(rx, ry + r, rw, rh - 2 * r, color)
  end
  -- Top & bottom rounded caps (2px horizontal strips keep draw call count low & smooth)
  local step = 2
  local dy = 0
  while dy < r do
    local band = math.min(step, r - dy)
    local yc = r - (dy + band * 0.5)
    local inset = r - math.sqrt(math.max(0, r * r - yc * yc))
    local i_px = round(inset)
    local sw = rw - 2 * i_px
    if sw > 0 then
      g.fill(rx + i_px, ry + dy, sw, band, color)
      g.fill(rx + i_px, ry + rh - dy - band, sw, band, color)
    end
    dy = dy + step
  end
end

-- Smooth filled circle via horizontal fill scanlines (works on every pyro build)
local function fill_circle(g, cx, cy, r, color)
  if type(g.fill) ~= "function" or r <= 0 then return end
  local icx, icy, ir = round(cx), round(cy), round(r)
  local step = 2
  local y = -ir
  while y < ir do
    local band = math.min(step, ir - y)
    local ym = y + band * 0.5
    local hw = math.sqrt(math.max(0, ir * ir - ym * ym))
    local ihw = round(hw)
    if ihw > 0 then
      g.fill(icx - ihw, icy + y, ihw * 2, band, color)
    end
    y = y + step
  end
end

-- Compact 5x7 bold block font for giant background character name letters (never capped at text scale 8).
local BIG_FONT = {
  A = { "01110", "10001", "10001", "11111", "10001", "10001", "10001" },
  B = { "11110", "10001", "10001", "11110", "10001", "10001", "11110" },
  C = { "01111", "10000", "10000", "10000", "10000", "10000", "01111" },
  D = { "11110", "10001", "10001", "10001", "10001", "10001", "11110" },
  E = { "11111", "10000", "10000", "11110", "10000", "10000", "11111" },
  F = { "11111", "10000", "10000", "11110", "10000", "10000", "10000" },
  G = { "01111", "10000", "10000", "10111", "10001", "10001", "01110" },
  H = { "10001", "10001", "10001", "11111", "10001", "10001", "10001" },
  I = { "11111", "00100", "00100", "00100", "00100", "00100", "11111" },
  J = { "00111", "00010", "00010", "00010", "10010", "10010", "01100" },
  K = { "10001", "10010", "10100", "11000", "10100", "10010", "10001" },
  L = { "10000", "10000", "10000", "10000", "10000", "10000", "11111" },
  M = { "10001", "11011", "10101", "10101", "10001", "10001", "10001" },
  N = { "10001", "11001", "10101", "10011", "10001", "10001", "10001" },
  O = { "01110", "10001", "10001", "10001", "10001", "10001", "01110" },
  P = { "11110", "10001", "10001", "11110", "10000", "10000", "10000" },
  Q = { "01110", "10001", "10001", "10001", "10101", "10010", "01101" },
  R = { "11110", "10001", "10001", "11110", "10100", "10010", "10001" },
  S = { "01111", "10000", "10000", "01110", "00001", "00001", "11110" },
  T = { "11111", "00100", "00100", "00100", "00100", "00100", "00100" },
  U = { "10001", "10001", "10001", "10001", "10001", "10001", "01110" },
  V = { "10001", "10001", "10001", "10001", "01010", "01010", "00100" },
  W = { "10001", "10001", "10001", "10101", "10101", "11011", "10001" },
  X = { "10001", "10001", "01010", "00100", "01010", "10001", "10001" },
  Y = { "10001", "10001", "01010", "00100", "00100", "00100", "00100" },
  Z = { "11111", "00001", "00010", "00100", "01000", "10000", "11111" },
  ["0"] = { "01110", "10011", "10101", "10101", "11001", "10001", "01110" },
  ["1"] = { "00100", "01100", "00100", "00100", "00100", "00100", "01110" },
  ["2"] = { "01110", "10001", "00001", "00110", "01000", "10000", "11111" },
  ["3"] = { "11110", "00001", "00001", "01110", "00001", "00001", "11110" },
  ["4"] = { "00010", "00110", "01010", "10010", "11111", "00010", "00010" },
  ["5"] = { "11111", "10000", "11110", "00001", "00001", "10001", "01110" },
  ["6"] = { "01110", "10000", "11110", "10001", "10001", "10001", "01110" },
  ["7"] = { "11111", "00001", "00010", "00100", "01000", "01000", "01000" },
  ["8"] = { "01110", "10001", "10001", "01110", "10001", "10001", "01110" },
  ["9"] = { "01110", "10001", "10001", "01111", "00001", "00010", "01100" },
  ["-"] = { "00000", "00000", "00000", "11111", "00000", "00000", "00000" },
}

-- Draw giant bold block letters merged into horizontal runs to minimize fill calls.
local function draw_giant_name(g, text, start_x, start_y, cell_w, cell_h, gap_px, color)
  if type(g.fill) ~= "function" then return end
  local s = tostring(text or ""):upper()
  local cx = start_x
  for i = 1, #s do
    local ch = s:sub(i, i)
    local glyph = BIG_FONT[ch]
    if glyph then
      for row = 1, 7 do
        local line = glyph[row]
        local col = 1
        while col <= 5 do
          if line:sub(col, col) == "1" then
            local run_end = col
            while run_end < 5 and line:sub(run_end + 1, run_end + 1) == "1" do
              run_end = run_end + 1
            end
            local rx = round(cx + (col - 1) * cell_w)
            local ry = round(start_y + (row - 1) * cell_h)
            local rw = round((run_end - col + 1) * cell_w)
            local rh = round(cell_h)
            g.fill(rx, ry, rw, rh, color)
            col = run_end + 1
          else
            col = col + 1
          end
        end
      end
      cx = cx + 5 * cell_w + gap_px
    elseif ch == " " then
      cx = cx + 3 * cell_w
    end
  end
end

local function resolve_card_path(path, base_dir)
  if type(path) ~= "string" or path == "" then return nil end
  if path:match("^[A-Za-z]:[/\\]") or path:sub(1, 1) == "/" then
    return path
  end
  if type(base_dir) == "string" and base_dir ~= "" then
    local root = base_dir:gsub("\\", "/"):gsub("/+$", "")
    if path:match("^plugins/") and root:match("^plugins/local/[^/]+$") then
      return path
    end
    if path:match("^plugins/") then
      local game_root = root:match("^(.*)/plugins/local/[^/]+$")
      if game_root then
        return game_root .. "/" .. path
      end
    end
    return root .. "/" .. path
  end
  return path
end

local function normalize_style(s)
  if tostring(s or ""):lower() == "wide" then
    return "wide"
  end
  return "full"
end

local function normalize_entry(raw, key_id, base_dir)
  if type(raw) ~= "table" then return nil end
  local id = raw.id or key_id
  if type(id) ~= "string" or id == "" then return nil end
  local card_path = raw.card or raw.picture or raw.image
  local big_name = raw.big_name or raw.en_name or id:upper()
  return {
    id = id,
    name = tostring(raw.name or id),
    big_name = tostring(big_name):upper(),
    subtitle = tostring(raw.subtitle or ""),
    line = tostring(raw.line or ""),
    card = resolve_card_path(card_path, base_dir),
    card_raw = card_path,
    color = raw.color and presentation_mod.to_hex(raw.color, nil) or nil,
    lead_s = raw.lead_s and tonumber(raw.lead_s) or nil,
    style = raw.style and normalize_style(raw.style) or nil,
    dark = (raw.dark == true),
    bg_color = raw.bg_color and presentation_mod.to_hex(raw.bg_color, nil) or nil,
  }
end

function M.new(opts)
  opts = opts or {}
  local ic = {
    characters = {},      -- id -> normalized entry
    order = {},           -- ordered list of ids
    active = false,
    current_id = nil,
    current = nil,
    t = 0,
    review = false,
    on_done = nil,
    last_skipped = false,
    style = normalize_style(opts.style),
    lead_s = (opts.lead_s ~= nil) and math.max(0, tonumber(opts.lead_s) or 0) or M.LEAD_S,
    dim_in_s = tonumber(opts.dim_in_s) or M.DIM_IN_S,
    enter_s = tonumber(opts.enter_s) or M.ENTER_S,
    hold_s = tonumber(opts.hold_s) or M.HOLD_S,
    exit_s = tonumber(opts.exit_s) or M.EXIT_S,
    parallax_band_s = tonumber(opts.parallax_band_s) or M.PARALLAX_BAND_S,
    parallax_pic_s = tonumber(opts.parallax_pic_s) or M.PARALLAX_PIC_S,
    parallax_text_s = tonumber(opts.parallax_text_s) or M.PARALLAX_TEXT_S,
  }

  function ic:active_style()
    local c = self.current
    if c and c.style then
      return normalize_style(c.style)
    end
    return normalize_style(self.style)
  end

  function ic:effective_lead_s()
    local c = self.current
    if c and c.lead_s ~= nil then
      return math.max(0, tonumber(c.lead_s) or 0)
    end
    return math.max(0, tonumber(self.lead_s) or 0)
  end

  function ic:total_s()
    return self:effective_lead_s() + self.enter_s + self.hold_s + self.exit_s
  end

  function ic:is_fullscreen()
    if not self.active then return false end
    if self:active_style() == "wide" then return false end
    return self.t >= self:effective_lead_s()
  end

  --- Pre-baked cards: <base_dir>/assets/cards/baked/cards_manifest.lua = { style=, cards = { id = "file.png" } }.
  --- Swapping the card look is a bake-time setting; the game code does not change.
  function ic:load_baked(base_dir)
    if type(base_dir) ~= "string" or base_dir == "" then return 0 end
    local dir = base_dir:gsub("\\", "/"):gsub("/+$", "") .. "/assets/cards/baked"
    local chunk = loadfile and loadfile(dir .. "/cards_manifest.lua")
    if not chunk then return 0 end
    local ok, manifest = pcall(chunk)
    if not ok or type(manifest) ~= "table" or type(manifest.cards) ~= "table" then return 0 end
    local n = 0
    for id, entry in pairs(self.characters) do
      local file = manifest.cards[id]
      entry.baked = (type(file) == "string") and (dir .. "/" .. file) or nil
      entry.baked_style = entry.baked and manifest.style or nil
      if entry.baked then n = n + 1 end
    end
    return n
  end

  function ic:register(tbl, base_dir)
    if type(tbl) ~= "table" then return 0 end
    local count = 0
    local is_arr = (#tbl > 0)
    if is_arr then
      for i = 1, #tbl do
        local entry = normalize_entry(tbl[i], nil, base_dir)
        if entry then
          if not self.characters[entry.id] then
            self.order[#self.order + 1] = entry.id
          end
          self.characters[entry.id] = entry
          count = count + 1
        end
      end
    else
      local keys = {}
      for k in pairs(tbl) do keys[#keys + 1] = k end
      table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
      for _, k in ipairs(keys) do
        local entry = normalize_entry(tbl[k], tostring(k), base_dir)
        if entry then
          if not self.characters[entry.id] then
            self.order[#self.order + 1] = entry.id
          end
          self.characters[entry.id] = entry
          count = count + 1
        end
      end
    end
    self:load_baked(base_dir)
    return count
  end

  function ic:get(char_id)
    if not char_id then return nil end
    return self.characters[tostring(char_id)]
  end

  function ic:list()
    local out = {}
    for _, id in ipairs(self.order) do
      local c = self.characters[id]
      if c then out[#out + 1] = c end
    end
    return out
  end

  function ic.met_flag(char_id)
    return "met_" .. tostring(char_id)
  end

  function ic:is_met(inst, char_id)
    if not inst or not char_id then return false end
    return state_mod.has_flag(inst, self.met_flag(char_id))
  end

  function ic:met_count(inst)
    local total = #self.order
    local met = 0
    for _, id in ipairs(self.order) do
      if self:is_met(inst, id) then
        met = met + 1
      end
    end
    return met, total
  end

  function ic:is_active()
    return self.active == true
  end

  local function lock_intro_participants(self_ref, inst, char_id)
    local inst_ref = inst or self_ref.inst
    self_ref._lock_inst = inst_ref
    self_ref._locked_ids = {}
    if inst_ref and inst_ref.actors then
      if inst_ref.player_id and inst_ref.actors[inst_ref.player_id] then
        inst_ref:lock_character(inst_ref.player_id, "intro_card")
        self_ref._locked_ids[#self_ref._locked_ids + 1] = inst_ref.player_id
      end
      if char_id and char_id ~= inst_ref.player_id and inst_ref.actors[char_id] then
        inst_ref:lock_character(char_id, "intro_card")
        self_ref._locked_ids[#self_ref._locked_ids + 1] = char_id
      end
    end
  end

  local function unlock_intro_participants(self_ref)
    local inst_ref = self_ref._lock_inst or self_ref.inst
    if inst_ref and self_ref._locked_ids then
      for _, id in ipairs(self_ref._locked_ids) do
        if type(inst_ref.unlock_character) == "function" then
          inst_ref:unlock_character(id, "intro_card")
        end
      end
    end
    self_ref._locked_ids = nil
    self_ref._lock_inst = nil
  end

  local function begin_card(self_ref, entry, review, on_done, inst)
    if self_ref._locked_ids then
      unlock_intro_participants(self_ref)
    end
    self_ref.active = true
    self_ref.current_id = entry.id
    self_ref.current = entry
    self_ref.t = 0
    self_ref.review = (review == true)
    self_ref.on_done = (type(on_done) == "function") and on_done or nil
    self_ref.last_skipped = false
    lock_intro_participants(self_ref, inst, entry.id)
    return true
  end

  -- Trigger intro card only if met_<id> is not set yet.
  -- If already met (or character unregistered), calls on_done immediately and returns false.
  function ic:try_trigger(inst, char_id, on_done)
    local entry = self:get(char_id)
    if not entry then
      if type(on_done) == "function" then on_done(false) end
      return false, "unknown_character"
    end
    if self:is_met(inst, entry.id) then
      if type(on_done) == "function" then on_done(false) end
      return false, "already_met"
    end
    state_mod.set_flag(inst, self.met_flag(entry.id), true)
    if inst and inst.dbg and type(inst.dbg.info) == "function" then
      inst.dbg:info(string.format("[intro_card] trigger %s", entry.id))
    end
    begin_card(self, entry, false, on_done, inst)
    return true, "triggered"
  end

  -- Re-view a character card without modifying flags.
  function ic:preview(inst, char_id, on_done)
    local entry = self:get(char_id)
    if not entry then
      if type(on_done) == "function" then on_done(false) end
      return false, "unknown_character"
    end
    begin_card(self, entry, true, on_done, inst)
    return true, "preview"
  end

  function ic:finish(skipped)
    if not self.active and not self._locked_ids then return false end
    local cb = self.on_done
    local inst_ref = self._lock_inst or self.inst
    unlock_intro_participants(self)
    self.active = false
    self.current_id = nil
    self.current = nil
    self.t = 0
    self.on_done = nil
    self.last_skipped = (skipped == true)
    if type(cb) == "function" then
      local ok, err = pcall(cb, self.last_skipped)
      if not ok and inst_ref and inst_ref.dbg and type(inst_ref.dbg.warn) == "function" then
        inst_ref.dbg:warn("[intro_card on_done error] " .. tostring(err))
      end
    end
    return true
  end

  function ic:cancel()
    if not self.active and not self._locked_ids then return false end
    self.on_done = nil
    return self:finish(true)
  end

  function ic:skip()
    return self:finish(true)
  end

  function ic:update(dt)
    if not self.active then return false end
    local d = tonumber(dt) or 0
    if d < 0 then d = 0 end
    self.t = self.t + d
    if self.t >= self:total_s() then
      self:finish(false)
      return true
    end
    return false
  end

  function ic:on_mouse(_x, _y, _button, pressed, _inst)
    if not self.active then return false end
    if pressed then
      self:skip()
      return true, "intro_card_skip"
    end
    return true, "intro_card_block"
  end

  function ic:on_mouse_move(_x, _y, _inside, _inst)
    if not self.active then return false end
    return true, "intro_card_hover"
  end

  function ic:on_key(key, _mods, pressed, _inst)
    if not self.active then return false end
    if not pressed then return true, "intro_card_key_up" end
    local k = tostring(key or ""):lower()
    if k == "space" or k == "enter" or k == "return" or k == "escape" or k == "esc" then
      self:skip()
      return true, "intro_card_skip"
    end
    return true, "intro_card_block"
  end

  -- Compute per-element screen offset (in px) relative to resting position.
  -- Entry: slams in from +W (right) with slight overshoot (ease_out_back) and parallax delay.
  -- Hold: resting offset = 0.
  -- Exit: shoots out to -W (left) rapidly with ease_in_cubic.
  function ic:element_offset_x(W, delay_s, exit_lag_s)
    local lead = self:effective_lead_s()
    local t = self.t - lead
    if t < 0 then
      return W
    end
    local exit_start = self.enter_s + self.hold_s
    if t < exit_start then
      local local_t = t - (delay_s or 0)
      if local_t <= 0 then
        return W
      end
      local u = clamp(local_t / math.max(0.01, self.enter_s), 0, 1)
      local eased = ease_out_back(u)
      return (1 - eased) * W
    else
      local ex_t = (t - exit_start) - (exit_lag_s or 0)
      if ex_t <= 0 then
        return 0
      end
      local dur = math.max(0.01, self.exit_s - (exit_lag_s or 0))
      local u = clamp(ex_t / dur, 0, 1)
      local eased = ease_in_cubic(u)
      return -eased * (W + 160)
    end
  end

  -- Full layout snapshot for current tick (used by draw() and headless verification / preview).
  function ic:layout_state(W, H)
    local w = tonumber(W) or 1280
    local h = tonumber(H) or 720
    local lead = self:effective_lead_s()
    local t = self.t
    local ct = t - lead
    local exit_start = self.enter_s + self.hold_s

    local phase = "hold"
    local dim_alpha = M.DIM_MAX_ALPHA
    if lead > 0 and t < lead then
      phase = "lead"
      local u = clamp(t / lead, 0, 1)
      dim_alpha = M.DIM_MAX_ALPHA * (1 - (1 - u) * (1 - u))
    elseif ct < self.enter_s then
      phase = "enter"
      if lead > 0 then
        dim_alpha = M.DIM_MAX_ALPHA
      else
        dim_alpha = M.DIM_MAX_ALPHA * clamp(ct / math.max(0.01, self.dim_in_s), 0, 1)
      end
    elseif ct < exit_start then
      phase = "hold"
      if lead <= 0 and ct < self.dim_in_s then
        dim_alpha = M.DIM_MAX_ALPHA * clamp(ct / math.max(0.01, self.dim_in_s), 0, 1)
      end
    else
      phase = "exit"
      local u = clamp((ct - exit_start) / math.max(0.01, self.exit_s), 0, 1)
      dim_alpha = M.DIM_MAX_ALPHA * (1 - u)
    end

    local band_dx = self:element_offset_x(w, self.parallax_band_s, 0.000)
    local pic_dx  = self:element_offset_x(w, self.parallax_pic_s,  0.010)
    local text_dx = self:element_offset_x(w, self.parallax_text_s, 0.020)
    local style = self:active_style()

    if style == "wide" then
      local band_y = round(h * 190 / 720)
      local band_h = round(h * 340 / 720)
      local band_bottom = band_y + band_h
      local text_col_x = round(w * 420 / 1280)
      local pic_margin_left = round(w * 40 / 1280)
      local pic_gap = round(w * 24 / 1280)
      local pic_slot_w = math.max(120, text_col_x - pic_margin_left - pic_gap)
      local pic_h_target = round(h * 450 / 720)
      local text_pad = 28

      return {
        style = "wide",
        phase = phase,
        t = t,
        card_t = ct,
        lead_s = lead,
        total_s = self:total_s(),
        dim_alpha = dim_alpha,
        fullscreen = false,
        band_x = round(band_dx),
        band_y = band_y,
        band_w = w,
        band_h = band_h,
        band_bottom = band_bottom,
        bg_dx = band_dx,
        pic_x = round(pic_margin_left + pic_dx),
        pic_y = band_bottom - pic_h_target,
        pic_slot_w = pic_slot_w,
        pic_h_target = pic_h_target,
        bar_x = round(text_col_x + text_dx),
        text_col_x = text_col_x,
        text_x = round(text_col_x + text_pad + text_dx),
        text_y = band_y,
        text_w = math.max(160, w - (text_col_x + text_pad) - 48),
        band_dx = band_dx,
        pic_dx = pic_dx,
        text_dx = text_dx,
      }
    end

    -- Left wide rounded band (contains round name badge + one line)
    local band_w = 810
    local band_h = 136
    local band_rest_x = 42
    local band_y = round(h * 0.63) - round(band_h * 0.5)

    -- Character picture large on the RIGHT, head to knees, nearly full screen height
    local pic_h_target = h - 14 -- 706px on 720p
    local pic_slot_w = 400
    local pic_rest_x = w - pic_slot_w - 36

    return {
      style = "full",
      phase = phase,
      t = t,
      card_t = ct,
      lead_s = lead,
      total_s = self:total_s(),
      dim_alpha = dim_alpha,
      fullscreen = (phase ~= "lead"),
      band_x = round(band_rest_x + text_dx),
      band_y = band_y,
      band_w = band_w,
      band_h = band_h,
      bg_dx = band_dx,
      pic_x = round(pic_rest_x + pic_dx),
      pic_y = round(h - pic_h_target),
      pic_slot_w = pic_slot_w,
      pic_h_target = pic_h_target,
      text_x = round(band_rest_x + 174 + text_dx),
      text_y = band_y,
      text_w = band_w - 200,
      badge_cx = round(band_rest_x + 84 + text_dx),
      badge_cy = round(band_y + band_h * 0.5),
      badge_r = 72,
      band_dx = band_dx,
      pic_dx = pic_dx,
      text_dx = text_dx,
    }
  end

  -- Helper: compute fitted portrait draw rectangle (never exceeding slot width or target height)
  -- with bottom aligned to bottom_y.
  function ic.fit_picture_rect(sw, sh, slot_x, slot_w, max_h, bottom_y)
    if not sw or not sh or sw <= 0 or sh <= 0 then return nil end
    local sc = math.min(max_h / sh, slot_w / sw)
    local draw_w = round(sw * sc)
    local draw_h = round(sh * sc)
    local px = round(slot_x + (slot_w - draw_w) * 0.5)
    local py = round(bottom_y - draw_h)
    return px, py, draw_w, draw_h, sc
  end

  local function draw_wide(self_ref, g, w, h, c, L, inst, load_img, th)
    local accent = th.primary
    local text_col = th.text
    local panel_base = th.panel
    local name_accent = th.name or th.secondary or accent

    -- 1. Dimmed live scene overlay
    if type(g.fill) == "function" then
      g.fill(0, 0, w, h, hex_with_alpha(panel_base, L.dim_alpha))
    end
    if L.phase == "lead" then
      return
    end

    local bx = round(L.band_dx)
    local bw = w
    if L.phase == "enter" and bx < 0 then
      bw = w - bx -- keep right edge flush during overshoot
    end
    local by = L.band_y
    local bh = L.band_h
    local band_bottom = L.band_bottom
    local line_thick = 4

    local band_fill = hex_with_alpha(mix_hex(panel_base, accent, 0.06), 0.96)
    local hint_col = mix_hex(panel_base, text_col, 0.58)

    -- 2. Full-width horizontal band with top & bottom accent lines (parallax 0 ms)
    if type(g.fill) == "function" then
      g.fill(bx, by, bw, bh, band_fill)
      g.fill(bx, by, bw, line_thick, accent)
      g.fill(bx, band_bottom - line_thick, bw, line_thick, accent)
    end

    -- 3. Left character portrait popping above the band, feet aligned to bottom line (parallax 35 ms)
    local drew_pic = false
    if c.card and type(load_img) == "function" then
      local sp, sw, sh = load_img(c.card)
      if sp and sw and sh and sw > 0 and sh > 0 then
        local px, py, _dw, _dh, sc = self_ref.fit_picture_rect(
          sw, sh, L.pic_x, L.pic_slot_w, L.pic_h_target, band_bottom
        )
        if px and type(g.sprite) == "function" then
          g.sprite(sp, px, py, { sx = sc, sy = sc })
          drew_pic = true
        end
      end
    end
    if not drew_pic then
      local pw = math.min(260, L.pic_slot_w)
      local ph = math.min(390, L.pic_h_target)
      local px = L.pic_x + round((L.pic_slot_w - pw) * 0.5)
      local py = band_bottom - ph
      fill_round_rect(g, px, py, pw, ph, 18, hex_with_alpha(mix_hex(panel_base, accent, 0.16), 0.92))
      fill_round_rect(g, px + 6, py + 6, pw - 12, ph - 12, 14, hex_with_alpha(panel_base, 0.45))
      local mark = "?"
      local mw = presentation_mod.text_width(mark, 4, g)
      presentation_mod.draw_outlined_text(g, px + round((pw - mw) * 0.5), py + round((ph - 64) * 0.5), mark, accent, 4, M.OUTLINE_COLOR)
    end

    -- 4. Right column: vertical accent bar + subtitle + big name + rule + line (parallax 55 ms)
    local font_info = inst and inst._font
    local base_lh = (font_info and font_info.active and font_info.line_h) or nil

    local bar_pad_y = round(bh * 34 / 340)
    if type(g.fill) == "function" then
      g.fill(L.bar_x, by + bar_pad_y, 6, bh - bar_pad_y * 2, accent)
    end

    local tx = L.text_x
    local cur_y = by + round(bh * 46 / 340)

    if c.subtitle and c.subtitle ~= "" then
      local sub_sc = 2
      local sub_lh = presentation_mod.line_height(sub_sc, base_lh)
      if type(g.text) == "function" then
        g.text(tx, cur_y, c.subtitle, name_accent, { scale = sub_sc })
      end
      cur_y = cur_y + sub_lh + 22
    else
      cur_y = by + round(bh * 78 / 340)
    end

    local name_sc = 4
    if presentation_mod.text_width(c.name, 4, g) > L.text_w then
      if presentation_mod.text_width(c.name, 3, g) <= L.text_w then
        name_sc = 3
      else
        name_sc = 2
      end
    end
    local name_lh = presentation_mod.line_height(name_sc, base_lh)
    if type(g.text) == "function" then
      g.text(tx, cur_y, c.name, text_col, { scale = name_sc })
    end
    cur_y = cur_y + name_lh + 18

    local rule_w = math.min(round(w * 420 / 1280), L.text_w)
    if type(g.fill) == "function" then
      g.fill(tx, cur_y, rule_w, 3, accent)
    end
    cur_y = cur_y + 24

    local line_sc = 2
    local line_lh = presentation_mod.line_height(line_sc, base_lh)
    local wrapped = presentation_mod.wrap_text(c.line, L.text_w, line_sc, g)
    local max_lines = math.min(#wrapped, 2)
    for i = 1, max_lines do
      presentation_mod.draw_outlined_text(g, tx, cur_y + (i - 1) * (line_lh + 8), wrapped[i], text_col, line_sc, M.OUTLINE_COLOR)
    end

    -- 5. Skip hint at bottom-right inside the band (1x scale)
    local hint = c.skip_hint or (inst and inst.intro_card_skip_hint) or "[Space / Click] Skip"
    if type(g.text) == "function" then
      local hw = presentation_mod.text_width(hint, 1, g)
      g.text(round(w - 28 - hw + L.text_dx), band_bottom - line_thick - 22, hint, hint_col, { scale = 1 })
    end
  end

  function ic:draw(g, W, H, inst, load_img)
    if not self.active or not self.current or not g then return end
    local w = tonumber(W) or 1280
    local h = tonumber(H) or 720
    local c = self.current
    local L = self:layout_state(w, h)
    local th = theme_mod.get(inst)
    local accent = th.primary
    local secondary = th.secondary
    local text_col = th.text
    local panel_base = th.panel

    -- Pre-baked card: the picture already holds band, portrait and text; slide it in over the dimmed game.
    if c.baked and type(load_img) == "function" then
      local sp, sw, sh = load_img(c.baked)
      if sp and sw and sh and sw > 0 and sh > 0 and type(g.sprite) == "function" then
        if type(g.fill) == "function" then
          g.fill(0, 0, w, h, hex_with_alpha(panel_base, L.dim_alpha))
        end
        if L.phase ~= "lead" then
          g.sprite(sp, round(L.pic_dx or L.band_dx or 0), 0, { sx = w / sw, sy = h / sh })
          if self.baked_skip_hint ~= false and type(g.text) == "function" then
            local hint = self.skip_hint or "Space"
            g.text(w - 24 - presentation_mod.text_width(hint, 1, g), h - 28, hint, mix_hex(panel_base, text_col, 0.6), { scale = 1 })
          end
        end
        return
      end
    end

    if L.style == "wide" then
      draw_wide(self, g, w, h, c, L, inst, load_img, th)
      return
    end

    -- Lead-in beat: gently dim the live game world before the card slams in.
    if L.phase == "lead" then
      if type(g.fill) == "function" then
        g.fill(0, 0, w, h, hex_with_alpha(panel_base, L.dim_alpha))
      end
      return
    end

    -- Palette derived strictly from injected ADM theme (per-character color never overrides theme accent).
    local bg_base, tex_dot, tex_stripe, side_panel, giant_col, band_fill, band_edge, sub_col, line_col, badge_inner, badge_txt, hint_col
    if c.dark then
      bg_base = c.bg_color or mix_hex(panel_base, accent, 0.14)
      tex_dot = mix_hex(bg_base, text_col, 0.06)
      tex_stripe = mix_hex(bg_base, secondary, 0.12)
      side_panel = mix_hex("#0B0D14", accent, 0.24)
      giant_col = mix_hex(bg_base, accent, 0.22)
      band_fill = panel_base
      band_edge = accent
      sub_col = secondary
      line_col = text_col
      badge_inner = accent
      badge_txt = text_col
      hint_col = mix_hex(bg_base, text_col, 0.45)
    else
      bg_base = c.bg_color or mix_hex("#F4F5F7", accent, 0.08)
      tex_dot = mix_hex(bg_base, accent, 0.20)
      tex_stripe = mix_hex(bg_base, secondary, 0.22)
      side_panel = mix_hex(panel_base, accent, 0.22)
      giant_col = mix_hex(bg_base, accent, 0.30)
      band_fill = mix_hex(panel_base, accent, 0.08)
      band_edge = accent
      sub_col = mix_hex("#1E293B", accent, 0.20)
      line_col = text_col
      badge_inner = accent
      badge_txt = text_col
      hint_col = mix_hex("#475569", accent, 0.18)
    end

    -- 1. Full-screen opaque background (covers all 1280x720 — hides HUD, dock, and version text)
    if type(g.fill) == "function" then
      g.fill(0, 0, w, h, bg_base .. "FF")

      -- Subtle paper/manga halftone dot texture (fast coarse grid for crisp retro feel)
      local step_x, step_y = 32, 32
      for py = 12, h - 1, step_y do
        local offset = ((math.floor(py / step_y) % 2) == 1) and 16 or 0
        for px = 8 + offset, w - 1, step_x do
          g.fill(px, py, 3, 3, tex_dot)
        end
      end

      -- Subtle thin horizontal editorial rule bars (top and bottom margins)
      g.fill(0, 0, w, 10, accent)
      g.fill(0, h - 10, w, 10, accent)

      -- Subtle horizontal texture lines across mid background
      g.fill(0, 74, w, 2, tex_stripe)
      g.fill(0, h - 76, w, 2, tex_stripe)
    end

    -- Sliding background group (parallax 0 ms)
    local bgx = round(L.bg_dx)
    if type(g.fill) == "function" then
      -- Bold angled graphic block behind the RIGHT portrait (clean contrast for white cutout edge)
      local panel_x_top = 860 + bgx
      local slant = 120
      local strip_h = 8
      for y = 10, h - 10, strip_h do
        local u = (y - 10) / math.max(1, h - 20)
        local sx = round(panel_x_top - u * slant)
        local bh = math.min(strip_h, (h - 10) - y)
        local sw = w - sx + 80
        if sw > 0 then
          -- Accent leading edge stripe
          g.fill(sx - 18, y, 18, bh, accent)
          g.fill(sx, y, sw, bh, side_panel)
        end
      end

      -- Thin secondary accent line parallel to the angled panel
      for y = 10, h - 10, 12 do
        local u = (y - 10) / math.max(1, h - 20)
        local lx = round(panel_x_top - u * slant - 42)
        g.fill(lx, y, 6, 12, hex_with_alpha(secondary, 0.72))
      end

      -- 2. Character's name in HUGE letters behind, partly cut off at screen edges!
      local big_text = c.big_name or tostring(c.id or ""):upper()
      local len = math.max(1, #big_text)
      -- Crisp bold proportions so the full name reads clearly while partly cropped off the top edge
      local cell_h = (len <= 5) and 48 or ((len <= 8) and 40 or 32)
      local cell_w = (len <= 5) and 38 or ((len <= 8) and 30 or 22)
      local gap = (len <= 5) and 32 or 20
      local giant_y = -24 -- intentionally cut off slightly at the top edge
      local giant_x = -8 + bgx -- slight left crop while keeping all letters unmistakable
      draw_giant_name(g, big_text, giant_x, giant_y, cell_w, cell_h, gap, giant_col)
    end

    -- 3. Large character picture on the RIGHT, head to knees, nearly full screen height (parallax 35 ms)
    local drew_pic = false
    if c.card and type(load_img) == "function" then
      local sp, sw, sh = load_img(c.card)
      if sp and sw and sh and sw > 0 and sh > 0 then
        local sc = L.pic_h_target / sh
        local draw_w = round(sw * sc)
        local draw_h = round(sh * sc)
        local px = L.pic_x + round((L.pic_slot_w - draw_w) * 0.5)
        local py = h - draw_h -- flush to bottom edge, head near top
        if type(g.sprite) == "function" then
          g.sprite(sp, px, py, { sx = sc, sy = sc })
          drew_pic = true
        end
      end
    end
    if not drew_pic then
      -- Clean large portrait placeholder on the right when card art is not yet drawn
      local pw = 320
      local ph = h - 76
      local px = L.pic_x + round((L.pic_slot_w - pw) * 0.5)
      local py = 46
      fill_round_rect(g, px, py, pw, ph, 24, hex_with_alpha(side_panel, 0.90))
      fill_round_rect(g, px + 8, py + 8, pw - 16, ph - 16, 18, hex_with_alpha(bg_base, 0.14))
      local mark = "?"
      local mw = presentation_mod.text_width(mark, 4, g)
      presentation_mod.draw_outlined_text(g, px + round((pw - mw) * 0.5), py + round((ph - 64) * 0.5), mark, accent, 4, M.OUTLINE_COLOR)
    end

    -- 4. Left wide rounded band + round name badge + subtitle above + one line (parallax 55 ms)
    local bx = L.band_x
    local by = L.band_y
    local bw = L.band_w
    local bh = L.band_h
    local badge_cx = L.badge_cx
    local badge_cy = L.badge_cy
    local badge_r = L.badge_r

    local font_info = inst and inst._font
    local base_lh = (font_info and font_info.active and font_info.line_h) or nil

    -- Subtitle small above the rounded band
    if c.subtitle and c.subtitle ~= "" then
      local sub_sc = 2
      local sub_lh = presentation_mod.line_height(sub_sc, base_lh)
      local sub_x = L.text_x
      local sub_y = by - sub_lh - 14
      -- Crisp small accent pill tick next to subtitle
      if type(g.fill) == "function" then
        g.fill(sub_x - 14, sub_y + 4, 6, math.max(18, sub_lh - 8), secondary)
      end
      if type(g.text) == "function" then
        g.text(sub_x, sub_y, c.subtitle, sub_col, { scale = sub_sc })
      end
    end

    -- Wide rounded band shadow + accent outer pill + dark inner pill
    fill_round_rect(g, bx + 6, by + 8, bw, bh, 32, "#00000044")
    fill_round_rect(g, bx - 4, by - 4, bw + 8, bh + 8, 36, band_edge)
    fill_round_rect(g, bx, by, bw, bh, 32, band_fill)

    -- Round circular name badge overlapping the left of the band
    fill_circle(g, badge_cx + 4, badge_cy + 6, badge_r + 6, "#00000044")
    fill_circle(g, badge_cx, badge_cy, badge_r + 8, "#FFFFFF")
    fill_circle(g, badge_cx, badge_cy, badge_r + 2, band_fill)
    fill_circle(g, badge_cx, badge_cy, badge_r - 5, badge_inner)

    -- Character name centered inside the round badge
    local name_sc = 3
    if presentation_mod.text_width(c.name, 4, g) <= (badge_r * 1.45) then
      name_sc = 4
    elseif presentation_mod.text_width(c.name, 2, g) > (badge_r * 1.65) then
      name_sc = 2
    end
    local nw = presentation_mod.text_width(c.name, name_sc, g)
    local nh = presentation_mod.line_height(name_sc, base_lh)
    local nx = badge_cx - round(nw * 0.5)
    local ny = badge_cy - round(nh * 0.5)
    if type(g.text) == "function" then
      g.text(nx, ny, c.name, badge_txt, { scale = name_sc })
    end

    -- One-line quote inside the wide rounded band
    local line_sc = 2
    local line_lh = presentation_mod.line_height(line_sc, base_lh)
    local wrapped = presentation_mod.wrap_text(c.line, L.text_w, line_sc, g)
    local max_lines = math.min(#wrapped, 2)
    local total_text_h = max_lines * line_lh + math.max(0, max_lines - 1) * 10
    local line_start_y = by + round((bh - total_text_h) * 0.5)
    for i = 1, max_lines do
      presentation_mod.draw_outlined_text(g, L.text_x, line_start_y + (i - 1) * (line_lh + 10), wrapped[i], line_col, line_sc, M.OUTLINE_COLOR)
    end

    -- Subtle skip hint at strictly 1x scale (bottom-left)
    local hint = c.skip_hint or (inst and inst.intro_card_skip_hint) or "[Space / Click] Skip"
    if type(g.text) == "function" then
      g.text(28, h - 34, hint, hint_col, { scale = 1 })
    end
  end

  return ic
end

return M
