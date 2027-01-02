-- modules/dock.lua — ADM corner dock with staggered fan-out icons and built-in translucent modals.
-- Mechanics live here; the game declares which entries exist and supplies save dir / callbacks.
-- Closed (bottom-right): [인벤토리][게임] with [게임] at the very corner.
-- Open fan (left of [인벤토리], nearest = most used): ...entries..., right-to-left.
-- All icons match the exact frame, size, and pixel-art style of modules/inventory.lua's bag icon.

local presentation_mod = require("modules.presentation")
local save_mod = require("modules.save")
local slider_mod = require("modules.slider")
local theme_mod = require("modules.theme")

local M = {}

local function round(v)
  return math.floor(v + 0.5)
end

local function point_in_rect(px, py, r)
  return r and px >= r.x and px <= r.x + r.w and py >= r.y and py <= r.y + r.h
end

local function ease_out_cubic(t)
  local u = 1 - math.max(0, math.min(1, t))
  return 1 - u * u * u
end

local function draw_icon_frame(g, x, y, w, h, border_col, bg_col)
  if type(g.fill) == "function" then
    g.fill(x, y, w, h, bg_col)
  end
  if type(g.rect) == "function" then
    g.rect(x, y, w, h, border_col)
  end
end

-- Pixel-art glyphs drawn in the exact same crisp style and palette as draw_bag_icon.
local function draw_glyph(g, id, x, y, w, h, text_col, dim, primary_col, secondary_col)
  if type(g.fill) ~= "function" then return end
  local cx = x + math.floor(w / 2)
  local cy = y + math.floor(h / 2)
  local fg = dim and "#7C8594" or (text_col or theme_mod.DEFAULT.text)
  local accent2 = dim and "#8C7E55" or (secondary_col or theme_mod.DEFAULT.secondary)
  local warm = dim and "#82715F" or "#D4A373"
  local accent1 = dim and "#5A7085" or (primary_col or theme_mod.DEFAULT.primary)
  local out = "#0B0D14"

  if id == "menu" then
    -- Game corner dock icon: three stacked horizontal bars with a secondary accent bar
    local bw = 28
    local bx = cx - math.floor(bw / 2)
    local by = cy - 11
    g.fill(bx, by, bw, 5, fg)
    g.fill(bx, by + 9, bw, 5, accent2)
    g.fill(bx, by + 18, bw, 5, fg)
    if type(g.rect) == "function" then
      g.rect(bx - 1, by - 1, bw + 2, 7, out)
      g.rect(bx - 1, by + 8, bw + 2, 7, out)
      g.rect(bx - 1, by + 17, bw + 2, 7, out)
    end
  elseif id == "save" then
    -- Floppy disk
    local bx, by, bw, bh = cx - 15, cy - 15, 30, 30
    g.fill(bx, by, bw, bh, accent1)
    -- Metal shutter
    g.fill(cx - 8, by + 2, 16, 10, "#E0FBFC")
    g.fill(cx + 2, by + 4, 3, 6, out)
    -- Bottom label
    g.fill(bx + 5, by + 16, 20, 12, "#F2EFE9")
    g.fill(bx + 8, by + 20, 14, 2, warm)
    g.fill(bx + 8, by + 24, 10, 2, warm)
    if type(g.rect) == "function" then
      g.rect(bx, by, bw, bh, out)
    end
  elseif id == "load" then
    -- Open folder + upward accent arrow
    local bx, by, bw, bh = cx - 16, cy - 10, 32, 22
    g.fill(bx, by - 5, 13, 6, warm)
    g.fill(bx, by, bw, bh, "#D4A373")
    g.fill(bx, by + 5, bw, bh - 5, "#BC8A5F")
    -- Up arrow
    g.fill(cx - 2, cy - 6, 4, 13, accent2)
    g.fill(cx - 6, cy - 2, 12, 3, accent2)
    g.fill(cx - 4, cy - 5, 8, 3, accent2)
    if type(g.rect) == "function" then
      g.rect(bx, by, bw, bh, out)
    end
  elseif id == "log" then
    -- Scroll / notebook page with theme-accented lines
    local bx, by, bw, bh = cx - 13, cy - 16, 26, 32
    g.fill(bx, by, bw, bh, "#F2EFE9")
    g.fill(bx + 4, by + 6, 14, 3, accent1)
    g.fill(bx + 4, by + 12, 18, 3, accent2)
    g.fill(bx + 4, by + 18, 16, 3, accent1)
    g.fill(bx + 4, by + 24, 12, 3, warm)
    if type(g.rect) == "function" then
      g.rect(bx, by, bw, bh, out)
    end
  elseif id == "settings" then
    -- Crisp pixel gear
    g.fill(cx - 3, cy - 16, 6, 32, fg)
    g.fill(cx - 16, cy - 3, 32, 6, fg)
    g.fill(cx - 11, cy - 11, 22, 22, fg)
    g.fill(cx - 9, cy - 9, 18, 18, accent2)
    g.fill(cx - 5, cy - 5, 10, 10, out)
    g.fill(cx - 3, cy - 3, 6, 6, accent1)
  elseif id == "game" then
    -- Power / system icon
    local bx, by, bw, bh = cx - 13, cy - 11, 26, 26
    g.fill(bx, by, bw, bh, "#BC8A5F")
    g.fill(bx + 4, by + 4, bw - 8, bh - 8, out)
    g.fill(cx - 2, by - 4, 4, 16, accent2)
    g.fill(bx + 6, by + 18, bw - 12, 2, accent2)
    if type(g.rect) == "function" then
      g.rect(bx, by, bw, bh, out)
    end
  else
    -- Fallback diamond glyph
    g.fill(cx - 8, cy - 8, 16, 16, accent2)
    if type(g.rect) == "function" then
      g.rect(cx - 8, cy - 8, 16, 16, out)
    end
  end
end

local DEFAULT_LABELS = {
  save = "Save",
  load = "Load",
  log = "Log",
  settings = "Settings",
  game = "Game",
  toggle = "Menu",
  speed_slow = "Slow",
  speed_normal = "Normal",
  speed_fast = "Fast",
  confirm_default = "Confirm?",
  yes = "Yes",
  no = "No",
  toast_saved = "Saved slot %d",
  toast_save_fail = "Save failed: %s",
  toast_loaded = "Loaded slot %d",
  toast_load_fail = "Load failed: %s",
  confirm_overwrite = "Overwrite slot %d?",
  confirm_load = "Load slot %d?",
  confirm_restart = "Restart from the beginning?",
  confirm_quit = "Quit the game?",
  slot_fmt = "Slot %d  —  %s",
  slot_empty_fmt = "Slot %d  —  Empty",
  log_tab_dialog = "Dialog",
  log_tab_chars_fmt = "Characters %d/%d",
  log_empty_chars = "No characters registered.",
  log_replay = "Replay",
  log_narration_tag = "[Narration]",
  log_empty = "No records yet.",
  settings_speed = "Narration speed",
  settings_hud = "System HUD",
  settings_fullscreen = "Fullscreen",
  game_restart = "Restart",
  game_quit = "Quit",
}

local DEFAULT_ENTRIES = {
  { id = "save",     label = DEFAULT_LABELS.save,     icon = "save",     action = "save" },
  { id = "load",     label = DEFAULT_LABELS.load,     icon = "load",     action = "load" },
  { id = "log",      label = DEFAULT_LABELS.log,      icon = "log",      action = "log" },
  { id = "settings", label = DEFAULT_LABELS.settings, icon = "settings", action = "settings" },
  { id = "game",     label = DEFAULT_LABELS.game,     icon = "game",     action = "game" },
}

local DEFAULT_SPEED_STEPS = {
  { id = "slow",   label = DEFAULT_LABELS.speed_slow,   cps = 20 },
  { id = "normal", label = DEFAULT_LABELS.speed_normal, cps = 35 },
  { id = "fast",   label = DEFAULT_LABELS.speed_fast,   cps = 60 },
}

function M.new(opts)
  opts = opts or {}
  local labels = {}
  for k, v in pairs(DEFAULT_LABELS) do
    labels[k] = v
  end
  if type(opts.labels) == "table" then
    for k, v in pairs(opts.labels) do
      if type(v) == "string" then labels[k] = v end
    end
  end
  local entries = (type(opts.entries) == "table" and #opts.entries > 0) and opts.entries or {
    { id = "save",     label = labels.save,     icon = "save",     action = "save" },
    { id = "load",     label = labels.load,     icon = "load",     action = "load" },
    { id = "log",      label = labels.log,      icon = "log",      action = "log" },
    { id = "settings", label = labels.settings, icon = "settings", action = "settings" },
    { id = "game",     label = labels.game,     icon = "game",     action = "game" },
  }
  local dock = {
    enabled = (opts.enabled ~= false),
    labels = labels,
    entries = entries,
    save_dir = opts.save_dir or "saves",
    slot_count = math.max(1, tonumber(opts.slot_count) or 3),
    speed_steps = (type(opts.speed_steps) == "table" and #opts.speed_steps > 0) and opts.speed_steps or {
      { id = "slow",   label = labels.speed_slow,   cps = 20 },
      { id = "normal", label = labels.speed_normal, cps = 35 },
      { id = "fast",   label = labels.speed_fast,   cps = 60 },
    },
    on_new_game = opts.on_new_game,
    on_quit = opts.on_quit,
    can_quit = (opts.can_quit ~= false),

    -- Styling (exact match with inventory bag button)
    icon_w = tonumber(opts.icon_w) or 64,
    icon_h = tonumber(opts.icon_h) or 64,
    icon_gap = tonumber(opts.icon_gap) or 10,
    margin = tonumber(opts.margin) or 18,
    bg_color = opts.bg_color or theme_mod.with_alpha(theme_mod.DEFAULT.panel, 0.72),
    modal_bg = opts.modal_bg or theme_mod.with_alpha(theme_mod.DEFAULT.panel, 0.88),
    outline_color = opts.outline_color or "#0B0D14",
    border_color = opts.border_color or theme_mod.DEFAULT.primary,
    hover_border = opts.hover_border or theme_mod.DEFAULT.secondary,
    text_color = opts.text_color or theme_mod.DEFAULT.text,
    dim_bg_color = opts.dim_bg_color or theme_mod.with_alpha(theme_mod.DEFAULT.panel, 0.44),
    dim_border_color = opts.dim_border_color or "#5C6B80",
    on_fullscreen_change = opts.on_fullscreen_change,
    settings_path = opts.settings_path or ((opts.save_dir or "saves") .. "/settings.json"),
    fast_walk_min = tonumber(opts.fast_walk_min) or 1.6,
    fast_walk_max = tonumber(opts.fast_walk_max) or 3.0,
    fast_walk_step = tonumber(opts.fast_walk_step) or 0.1,
    fast_walk_default = tonumber(opts.fast_walk_default) or 1.6,
    fast_walk_factor = tonumber(opts.fast_walk_factor) or tonumber(opts.fast_walk_default) or 1.6,
    fast_walk_label = (type(opts.fast_walk_label) == "string" and opts.fast_walk_label ~= "") and opts.fast_walk_label or "Fast Walk",

    -- Fan-out animation ("촤라락": ~40ms stagger, short ease-out slide)
    stagger_s = tonumber(opts.stagger_s) or 0.04,
    slide_dur_s = tonumber(opts.slide_dur_s) or 0.14,
    fan_open = false,
    fan_time = 0,
    hovered_id = nil, -- "menu" | "inventory" | entry.id

    -- Active modal: nil | "save" | "load" | "log" | "settings" | "game"
    modal = nil,
    confirm = nil, -- { message, yes_label, no_label, on_yes }
    hover_btn = nil,
    slot_meta = {},
    toast = nil, -- { text, timer }
    log_scroll = 0, -- 0 = pinned to newest (bottom), >0 = scrolled up by N lines
    _log_max_scroll = 0,
    log_tab = "dialog", -- "dialog" | "characters"
    _last_W = 1280,
    _last_H = 720,
    _modal_hits = {},
    _confirm_hits = {},
  }

  function dock:is_fan_open()
    return self.fan_open == true
  end

  function dock:is_modal_open()
    return self.modal ~= nil or self.confirm ~= nil
  end

  function dock:is_open()
    return self:is_fan_open() or self:is_modal_open()
  end

  function dock:show_toast(text, dur)
    self.toast = { text = tostring(text or ""), timer = tonumber(dur) or 1.8 }
  end

  function dock:slot_path(slot_idx)
    return string.format("%s/slot%d.json", self.save_dir, slot_idx)
  end

  function dock:refresh_slots()
    self.slot_meta = {}
    for i = 1, self.slot_count do
      self.slot_meta[i] = save_mod.read_slot_meta(self:slot_path(i))
    end
    return self.slot_meta
  end

  function dock:open_fan(inst)
    if self.modal ~= nil or self._lock_inst ~= nil then
      self:close_modal()
    end
    if inst and inst.inventory_drawer and inst.inventory_drawer:is_open() then
      inst.inventory_drawer:close(inst)
    end
    self.confirm = nil
    self.hover_btn = nil
    self.fan_open = true
    return true
  end

  function dock:close_fan()
    self.fan_open = false
    self.hovered_id = nil
    return true
  end

  function dock:toggle_fan(inst)
    if self.fan_open then
      return self:close_fan()
    end
    return self:open_fan(inst)
  end

  local function perf_now()
    if os and type(os.clock) == "function" then return os.clock() end
    return 0
  end

  local function new_perf_bucket(now)
    return {
      win_start = now or perf_now(),
      draw_n = 0, draw_sum_ms = 0, draw_max_ms = 0,
      move_n = 0, move_sum_ms = 0, move_max_ms = 0,
      save_n = 0, save_sum_ms = 0, save_max_ms = 0,
      click_n = 0,
    }
  end

  function dock:_settings_perf_path()
    if type(self.perf_log_path) == "string" and self.perf_log_path ~= "" then
      return self.perf_log_path
    end
    return nil
  end

  function dock:_record_settings_perf(kind, ms)
    if self.modal ~= "settings" then return end
    if not self:_settings_perf_path() then return end
    local b = self._settings_perf
    if not b then
      b = new_perf_bucket(perf_now())
      self._settings_perf = b
    end
    if kind == "draw" then
      b.draw_n = b.draw_n + 1
      b.draw_sum_ms = b.draw_sum_ms + ms
      if ms > b.draw_max_ms then b.draw_max_ms = ms end
    elseif kind == "move" then
      b.move_n = b.move_n + 1
      b.move_sum_ms = b.move_sum_ms + ms
      if ms > b.move_max_ms then b.move_max_ms = ms end
    elseif kind == "save" then
      b.save_n = b.save_n + 1
      b.save_sum_ms = b.save_sum_ms + ms
      if ms > b.save_max_ms then b.save_max_ms = ms end
    elseif kind == "click" then
      b.click_n = b.click_n + 1
    end
  end

  function dock:_flush_settings_perf(force)
    local path = self:_settings_perf_path()
    local b = self._settings_perf
    if not path or not b then return false end
    local now = perf_now()
    if not force and (now - b.win_start) < 1.0 then return false end
    local has_data = (b.draw_n > 0 or b.move_n > 0 or b.save_n > 0 or b.click_n > 0)
    if has_data and io and type(io.open) == "function" then
      local ts = (os and type(os.date) == "function") and os.date("%H:%M:%S") or "00:00:00"
      local d_avg = (b.draw_n > 0) and (b.draw_sum_ms / b.draw_n) or 0
      local m_avg = (b.move_n > 0) and (b.move_sum_ms / b.move_n) or 0
      local s_avg = (b.save_n > 0) and (b.save_sum_ms / b.save_n) or 0
      local f = io.open(path, "a")
      if f then
        f:write(string.format(
          "%s win=%.2fs draw(n=%d avg=%.2f max=%.2f)ms move(n=%d avg=%.2f max=%.2f)ms save(n=%d avg=%.2f max=%.2f)ms click=%d drag=%s\n",
          ts, now - b.win_start,
          b.draw_n, d_avg, b.draw_max_ms,
          b.move_n, m_avg, b.move_max_ms,
          b.save_n, s_avg, b.save_max_ms,
          b.click_n, tostring(self.fast_walk_slider and self.fast_walk_slider.dragging or false)
        ))
        f:close()
      end
    end
    self._settings_perf = new_perf_bucket(now)
    return has_data
  end

  function dock:close_modal()
    local was_settings = (self.modal == "settings")
    local inst_ref = self._lock_inst
    local lock_who = self._lock_who or (inst_ref and inst_ref.player_id) or nil
    if self.fast_walk_slider then
      if self.fast_walk_slider.dragging then
        self.fast_walk_slider.dragging = false
        pcall(self.set_fast_walk_factor, self, self.fast_walk_slider.value, inst_ref)
      end
      self.fast_walk_slider.hovered = false
    end
    if was_settings then
      self:_flush_settings_perf(true)
      self._settings_perf = nil
    end
    self._lock_inst = nil
    self._lock_who = nil
    if inst_ref and lock_who and type(inst_ref.unlock_character) == "function" then
      inst_ref:unlock_character(lock_who, "dock_modal")
    end
    self.modal = nil
    self.confirm = nil
    self.hover_btn = nil
    self._modal_hits = {}
    self._confirm_hits = {}
    return true
  end

  function dock:close_all()
    self:close_modal()
    self:close_fan()
    return true
  end

  --- Reset transient dock UI state on new game / restart while preserving save slots & user settings.
  function dock:reset_ui()
    self:close_all()
    self.fan_time = 0
    self.hovered_id = nil
    self.hover_btn = nil
    self.toast = nil
    self.log_scroll = 0
    self._log_max_scroll = 0
    self.log_tab = "dialog"
    return true
  end

  function dock:open_modal(name, inst)
    if self.modal ~= nil or self._lock_inst ~= nil then
      self:close_modal()
    end
    if inst and inst.inventory_drawer and inst.inventory_drawer:is_open() then
      inst.inventory_drawer:close(inst)
    end
    self:close_fan()
    self.confirm = nil
    self.hover_btn = nil
    self.modal = name
    self._lock_inst = inst
    self._lock_who = inst and inst.player_id or nil
    if self._lock_inst and self._lock_who and type(self._lock_inst.lock_character) == "function" then
      self._lock_inst:lock_character(self._lock_who, "dock_modal")
    end
    if name == "save" or name == "load" then
      self:refresh_slots()
    elseif name == "log" then
      self.log_scroll = 0 -- newest at bottom
      self.log_tab = "dialog"
    end
    return true
  end

  function dock:ask_confirm(message, on_yes, yes_label, no_label)
    self.confirm = {
      message = tostring(message or self.labels.confirm_default),
      yes_label = yes_label or self.labels.yes,
      no_label = no_label or self.labels.no,
      on_yes = on_yes,
    }
    self.hover_btn = nil
  end

  -- Rects for the two closed corner icons: [인벤토리][게임]
  function dock:menu_rect(W, H)
    local w = tonumber(W) or self._last_W or 1280
    local h = tonumber(H) or self._last_H or 720
    return {
      x = w - self.margin - self.icon_w,
      y = h - self.margin - self.icon_h,
      w = self.icon_w,
      h = self.icon_h,
    }
  end

  function dock:inventory_rect(W, H)
    local mr = self:menu_rect(W, H)
    return {
      x = mr.x - self.icon_gap - self.icon_w,
      y = mr.y,
      w = self.icon_w,
      h = self.icon_h,
    }
  end

  -- Per-entry progress (0 = tucked behind inventory, 1 = fully fanned out)
  function dock:entry_progress(index)
    local delay = (index - 1) * self.stagger_s
    local raw = (self.fan_time - delay) / math.max(0.01, self.slide_dur_s)
    if raw <= 0 then return 0 end
    if raw >= 1 then return 1 end
    return ease_out_cubic(raw)
  end

  -- Entries sit to the LEFT of [인벤토리], index 1 = nearest (most used).
  function dock:entry_rect(index, W, H, progress_override)
    local ir = self:inventory_rect(W, H)
    local p = progress_override
    if p == nil then p = self:entry_progress(index) end
    local target_x = ir.x - index * (self.icon_w + self.icon_gap)
    local start_x = ir.x
    return {
      x = round(start_x + (target_x - start_x) * p),
      y = ir.y,
      w = self.icon_w,
      h = self.icon_h,
      progress = p,
    }
  end

  function dock:total_fan_duration()
    local n = #self.entries
    if n == 0 then return 0 end
    return (n - 1) * self.stagger_s + self.slide_dur_s
  end

  function dock:is_animating()
    local total = self:total_fan_duration()
    if self.fan_open then return self.fan_time < total end
    return self.fan_time > 0
  end

  function dock:update(dt)
    local d = math.max(0, tonumber(dt) or 0)
    local total = self:total_fan_duration()
    if self.fan_open then
      self.fan_time = math.min(total, self.fan_time + d)
    else
      self.fan_time = math.max(0, self.fan_time - d * 1.4)
    end
    if self.toast then
      self.toast.timer = self.toast.timer - d
      if self.toast.timer <= 0 then
        self.toast = nil
      end
    end
  end

  function dock:save_slot(slot_idx, inst)
    local path = self:slot_path(slot_idx)
    local ok, res = save_mod.save_to_file(inst, path)
    if ok then
      self:refresh_slots()
      self:show_toast(string.format(self.labels.toast_saved, slot_idx))
      return true, res
    end
    self:show_toast(string.format(self.labels.toast_save_fail, tostring(res)))
    return false, res
  end

  function dock:load_slot(slot_idx, inst)
    local path = self:slot_path(slot_idx)
    local ok, res = save_mod.load_from_file(inst, path)
    if ok then
      self:close_all()
      self:show_toast(string.format(self.labels.toast_loaded, slot_idx))
      return true, res
    end
    self:show_toast(string.format(self.labels.toast_load_fail, tostring(res)))
    return false, res
  end

  function dock:current_speed_index(inst)
    local cur = (inst and inst.narration_cps) or presentation_mod.NARRATION_CPS
    local best_i, best_d = 2, math.huge
    for i, st in ipairs(self.speed_steps) do
      local d = math.abs((st.cps or 35) - cur)
      if d < best_d then
        best_d = d
        best_i = i
      end
    end
    return best_i
  end

  function dock:set_speed_step(idx, inst)
    local st = self.speed_steps[idx]
    if not st then return false end
    presentation_mod.NARRATION_CPS = st.cps
    if inst then
      inst.narration_cps = st.cps
      if inst.dialog and inst.dialog.current_line and inst.dialog.current_line.narration then
        inst.dialog.current_line.narration.cps = st.cps
      end
      if inst.cutscene and inst.cutscene.narration then
        inst.cutscene.narration.cps = st.cps
      end
    end
    return true
  end

  function dock:toggle_system_hud(inst)
    if not (inst and inst.layers) then return false end
    local cur = inst.layers.system_mode or "off"
    local nxt = (cur == "off") and "simple" or "off"
    inst.layers:set_system_mode(nxt)
    return nxt
  end

  function dock:has_fullscreen_api()
    local g = pyro and pyro.game
    if not g then return false end
    local hf = g.has_fullscreen
    local ok_hf = false
    if type(hf) == "function" then
      local ok, res = pcall(hf)
      ok_hf = (ok and res == true)
    elseif hf == true then
      ok_hf = true
    end
    return ok_hf and type(g.set_fullscreen) == "function" and type(g.is_fullscreen) == "function"
  end

  function dock:is_fullscreen()
    if not self:has_fullscreen_api() then return false end
    local ok, res = pcall(pyro.game.is_fullscreen)
    return (ok and res == true)
  end

  function dock:set_fullscreen(enabled, inst)
    if not self:has_fullscreen_api() then return false end
    local val = (enabled == true)
    local ok = pcall(pyro.game.set_fullscreen, val)
    if not ok then return false end
    self:save_settings({ fullscreen = val })
    if type(self.on_fullscreen_change) == "function" then
      pcall(self.on_fullscreen_change, val, inst)
    end
    return val
  end

  function dock:toggle_fullscreen(inst)
    return self:set_fullscreen(not self:is_fullscreen(), inst)
  end

  function dock:clamp_fast_walk_factor(val)
    if self.fast_walk_slider then
      return self.fast_walk_slider:clamp_snap(val)
    end
    local n = tonumber(val) or self.fast_walk_default or 1.6
    if n < self.fast_walk_min then n = self.fast_walk_min end
    if n > self.fast_walk_max then n = self.fast_walk_max end
    return n
  end

  function dock:get_fast_walk_factor(inst)
    if self.fast_walk_factor ~= nil then
      return self:clamp_fast_walk_factor(self.fast_walk_factor)
    end
    if inst and inst.fast_walk_factor ~= nil then
      return self:clamp_fast_walk_factor(inst.fast_walk_factor)
    end
    return self:clamp_fast_walk_factor(self.fast_walk_default or 1.6)
  end

  local function apply_live_fast_walk_factor(inst, factor)
    if not inst or type(inst.player) ~= "function" then return end
    local pl = inst:player()
    local q = pl and pl.queue
    if not q then return end
    if q.active then
      for _, a in ipairs(q.active) do
        if a.kind == "walk" and a.fast_walk and type(a.set_fast) == "function" then
          a:set_fast(factor)
        end
      end
    end
    if q.groups then
      for _, grp in ipairs(q.groups) do
        for _, a in ipairs(grp) do
          if a.kind == "walk" and a.fast_walk then
            a.speed_mult = factor
          end
        end
      end
    end
  end

  function dock:set_fast_walk_factor(val, inst, opts_set)
    local clamped = self:clamp_fast_walk_factor(val)
    self.fast_walk_factor = clamped
    if self.fast_walk_slider then
      self.fast_walk_slider:set_value(clamped, false)
    end
    if inst then
      inst.fast_walk_factor = clamped
      apply_live_fast_walk_factor(inst, clamped)
    end
    if not (opts_set and opts_set.skip_save) then
      self:save_settings({ fast_walk_factor = clamped })
    end
    return clamped
  end

  function dock:sync_fast_walk_range(min_v, max_v, step_v, default_v)
    if tonumber(min_v) then self.fast_walk_min = tonumber(min_v) end
    if tonumber(max_v) then self.fast_walk_max = tonumber(max_v) end
    if self.fast_walk_max < self.fast_walk_min then
      self.fast_walk_min, self.fast_walk_max = self.fast_walk_max, self.fast_walk_min
    end
    if tonumber(step_v) and tonumber(step_v) >= 0 then
      self.fast_walk_step = tonumber(step_v)
    end
    if tonumber(default_v) then
      self.fast_walk_default = tonumber(default_v)
    end
    if self.fast_walk_slider then
      self.fast_walk_slider:set_range(self.fast_walk_min, self.fast_walk_max, self.fast_walk_step)
      self.fast_walk_factor = self.fast_walk_slider:clamp_snap(self.fast_walk_factor)
      self.fast_walk_slider:set_value(self.fast_walk_factor, false)
    else
      self.fast_walk_factor = self:clamp_fast_walk_factor(self.fast_walk_factor)
    end
    return self.fast_walk_factor
  end

  function dock:load_settings()
    local out = {}
    local raw = save_mod.read_text(self.settings_path)
    if type(raw) ~= "string" then return out end
    local ok, decoded = pcall(save_mod.decode_json, raw)
    if ok and type(decoded) == "table" then
      if type(decoded.fullscreen) == "boolean" then
        out.fullscreen = decoded.fullscreen
      end
      -- Old "fast_walk" true/false is intentionally ignored without error.
      if type(decoded.fast_walk_factor) == "number" then
        out.fast_walk_factor = decoded.fast_walk_factor
      end
      return out
    end
    local fs = raw:match('"fullscreen"%s*:%s*(true)')
    if fs then
      out.fullscreen = true
    elseif raw:match('"fullscreen"%s*:%s*(false)') then
      out.fullscreen = false
    end
    local fwf = raw:match('"fast_walk_factor"%s*:%s*([+-]?%d+%.?%d*)')
    if fwf then
      out.fast_walk_factor = tonumber(fwf)
    end
    return out
  end

  function dock:save_settings(tbl)
    local t0 = (self.modal == "settings" and self:_settings_perf_path()) and perf_now() or nil
    local cur = self:load_settings()
    if type(tbl) == "table" then
      for k, v in pairs(tbl) do cur[k] = v end
    end
    local fs_str = (cur.fullscreen == true) and "true" or "false"
    local raw_f = (cur.fast_walk_factor ~= nil) and cur.fast_walk_factor or self.fast_walk_factor
    local fwf_val = self:clamp_fast_walk_factor(raw_f)
    local body = string.format('{\n  "fullscreen": %s,\n  "fast_walk_factor": %.1f\n}\n', fs_str, fwf_val)
    local ok_w = save_mod.write_text(self.settings_path, body)
    if t0 then self:_record_settings_perf("save", (perf_now() - t0) * 1000) end
    return ok_w == true
  end

  function dock:apply_startup_settings(inst)
    local cfg = self:load_settings()
    if cfg.fast_walk_factor ~= nil then
      self:set_fast_walk_factor(cfg.fast_walk_factor, inst, { skip_save = true })
    else
      self:set_fast_walk_factor(self.fast_walk_default or 1.6, inst, { skip_save = true })
    end
    if cfg.fullscreen == true and self:has_fullscreen_api() then
      pcall(pyro.game.set_fullscreen, true)
      if type(self.on_fullscreen_change) == "function" then
        pcall(self.on_fullscreen_change, true, inst)
      end
      return true
    end
    return false
  end

  function dock:can_system_quit()
    if not self.can_quit then return false end
    if type(self.on_quit) == "function" then
      return true
    end
    if pyro and pyro.game and type(pyro.game.close) == "function" then
      return true
    end
    return false
  end

  function dock:perform_quit(inst)
    if type(self.on_quit) == "function" then
      return self.on_quit(inst)
    end
    if pyro and pyro.game and type(pyro.game.close) == "function" then
      if type(pyro.game.stop) == "function" then
        pcall(pyro.game.stop)
      end
      pcall(pyro.game.close)
      return true
    end
    return false
  end

  function dock:activate_entry(entry, inst)
    if not entry then return false end
    if type(entry.on_click) == "function" then
      return entry.on_click(inst, self)
    end
    local act = entry.action or entry.id
    if act == "save" or act == "load" or act == "log" or act == "settings" or act == "game" then
      return self:open_modal(act, inst)
    end
    return false
  end

  function dock:on_wheel(delta_y)
    if self.modal ~= "log" or self.confirm then return false end
    local dy = tonumber(delta_y) or 0
    if dy == 0 then return true end
    -- wheel up (+dy) -> scroll toward older lines (increase log_scroll)
    local step = (dy > 0) and 2 or -2
    self.log_scroll = math.max(0, math.min(self._log_max_scroll or 0, self.log_scroll + step))
    return true
  end

  function dock:on_mouse_move(x, y, inside, inst)
    if inside == false then
      if self.fast_walk_slider then
        self.fast_walk_slider:on_mouse_move(x, y, false)
        if self.fast_walk_slider.dragging then
          return true
        end
      end
      self.hovered_id = nil
      self.hover_btn = nil
      return self:is_open()
    end
    local W = (inst and inst.room and inst.room.width) or self._last_W or 1280
    local H = (inst and inst.room and inst.room.height) or self._last_H or 720

    if self.confirm then
      self.hover_btn = nil
      for _, h in ipairs(self._confirm_hits) do
        if point_in_rect(x, y, h) then
          self.hover_btn = h.id
          break
        end
      end
      return true
    end

    if self.modal then
      local mv_t0 = (self.modal == "settings" and self:_settings_perf_path()) and perf_now() or nil
      if self.modal == "settings" and self.fast_walk_slider then
        self.fast_walk_slider:on_mouse_move(x, y, true)
        if self.fast_walk_slider.dragging then
          if mv_t0 then
            self:_record_settings_perf("move", (perf_now() - mv_t0) * 1000)
            self:_flush_settings_perf(false)
          end
          return true
        end
      end
      self.hover_btn = nil
      for _, h in ipairs(self._modal_hits) do
        if point_in_rect(x, y, h) then
          self.hover_btn = h.id
          break
        end
      end
      if mv_t0 then
        self:_record_settings_perf("move", (perf_now() - mv_t0) * 1000)
        self:_flush_settings_perf(false)
      end
      return true
    end

    self.hovered_id = nil
    local mr = self:menu_rect(W, H)
    if point_in_rect(x, y, mr) then
      self.hovered_id = "menu"
      return true
    end
    if self.fan_open then
      for i, entry in ipairs(self.entries) do
        local er = self:entry_rect(i, W, H, 1)
        if point_in_rect(x, y, er) then
          self.hovered_id = entry.id
          return true
        end
      end
      return true
    end
    return false
  end

  function dock:on_mouse(x, y, button, pressed, inst)
    local btn = (button == "right" or button == "RIGHT") and "right" or "left"
    if not pressed then
      if self.fast_walk_slider and self.fast_walk_slider.dragging then
        self.fast_walk_slider:on_mouse(x, y, btn, false)
        return true, "slider_release"
      end
      return false
    end
    local W = (inst and inst.room and inst.room.width) or self._last_W or 1280
    local H = (inst and inst.room and inst.room.height) or self._last_H or 720

    -- 1. Confirm modal (topmost)
    if self.confirm then
      if btn == "right" then
        self.confirm = nil
        return true, "confirm_cancel"
      end
      for _, h in ipairs(self._confirm_hits) do
        if point_in_rect(x, y, h) then
          if h.id == "yes" then
            local fn = self.confirm.on_yes
            self.confirm = nil
            if type(fn) == "function" then fn() end
            return true, "confirm_yes"
          elseif h.id == "no" then
            self.confirm = nil
            return true, "confirm_no"
          end
        end
      end
      return true, "confirm_block"
    end

    -- 2. Dock modal (save / load / log / settings / game)
    if self.modal then
      if self.modal == "settings" and self.fast_walk_slider then
        if self.fast_walk_slider.dragging then
          local c_sl, r_sl = self.fast_walk_slider:on_mouse(x, y, btn, true)
          if c_sl then return true, r_sl end
        elseif btn == "left" then
          local c_sl, r_sl = self.fast_walk_slider:on_mouse(x, y, btn, true)
          if c_sl then return true, r_sl end
        end
      end
      if btn == "right" then
        self:close_modal()
        return true, "modal_close"
      end
      for _, h in ipairs(self._modal_hits) do
        if point_in_rect(x, y, h) then
          if h.id == "close" then
            self:close_modal()
            return true, "modal_close"
          elseif h.kind == "slot" then
            local idx = h.slot_index
            local meta = self.slot_meta[idx]
            if self.modal == "save" then
              if meta and meta.exists then
                self:ask_confirm(string.format(self.labels.confirm_overwrite, idx), function()
                  self:save_slot(idx, inst)
                end)
              else
                self:save_slot(idx, inst)
              end
              return true, "save_slot:" .. tostring(idx)
            elseif self.modal == "load" then
              if meta and meta.exists then
                self:ask_confirm(string.format(self.labels.confirm_load, idx), function()
                  self:load_slot(idx, inst)
                end)
              end
              return true, "load_slot:" .. tostring(idx)
            end
          elseif h.id == "log_tab_dialog" then
            self.log_tab = "dialog"
            return true, "log_tab:dialog"
          elseif h.id == "log_tab_characters" then
            self.log_tab = "characters"
            return true, "log_tab:characters"
          elseif h.kind == "char_card" and h.char_id then
            if inst and inst.intro_card and type(inst.intro_card.preview) == "function" then
              inst.intro_card:preview(inst, h.char_id)
              return true, "char_card:" .. tostring(h.char_id)
            end
            return true, "char_card_unavailable"
          elseif h.id == "log_up" then
            self.log_scroll = math.min(self._log_max_scroll or 0, self.log_scroll + 3)
            return true, "log_scroll_up"
          elseif h.id == "log_down" then
            self.log_scroll = math.max(0, self.log_scroll - 3)
            return true, "log_scroll_down"
          elseif h.kind == "speed" then
            self:set_speed_step(h.index, inst)
            return true, "settings_speed:" .. tostring(h.index)
          elseif h.id == "toggle_system_hud" then
            self:toggle_system_hud(inst)
            return true, "settings_system_hud"
          elseif h.id == "toggle_fullscreen" then
            self:toggle_fullscreen(inst)
            return true, "settings_fullscreen"
          elseif h.id == "new_game" then
            self:ask_confirm(self.labels.confirm_restart, function()
              self:close_all()
              if type(self.on_new_game) == "function" then
                self.on_new_game(inst)
              end
            end)
            return true, "game_new_confirm"
          elseif h.id == "quit_game" then
            self:ask_confirm(self.labels.confirm_quit, function()
              self:close_all()
              self:perform_quit(inst)
            end)
            return true, "game_quit_confirm"
          end
          return true, "modal_hit"
        end
      end
      -- Consume all clicks while modal is open (never reach world)
      return true, "modal_block"
    end

    -- 3. Open fan
    if self.fan_open then
      if btn == "left" then
        local mr = self:menu_rect(W, H)
        if point_in_rect(x, y, mr) then
          self:close_fan()
          return true, "dock_close_toggle"
        end
        for i, entry in ipairs(self.entries) do
          local er = self:entry_rect(i, W, H, 1)
          if point_in_rect(x, y, er) then
            self:activate_entry(entry, inst)
            return true, "dock_entry:" .. tostring(entry.id)
          end
        end
        -- Clicking [인벤토리] folds fan and opens inventory drawer cleanly (never open together).
        local ir = self:inventory_rect(W, H)
        if point_in_rect(x, y, ir) then
          self:close_fan()
          if inst and inst.inventory_drawer and inst.inventory_drawer:item_count(inst) > 0 then
            inst.inventory_drawer:open(inst)
            return true, "dock_switch_inventory"
          end
          return true, "dock_close_inv_empty"
        end
      end
      -- Any click outside folds the fan and NEVER reaches the world.
      self:close_fan()
      return true, "dock_close_outside"
    end

    -- 4. Closed dock: only [게임] toggle button responds here.
    if btn == "left" then
      local mr = self:menu_rect(W, H)
      if point_in_rect(x, y, mr) then
        self:open_fan(inst)
        return true, "dock_open"
      end
    end
    return false
  end

  function dock:on_key(key, _mods, pressed, inst)
    if not pressed then return false end
    local k = tostring(key or ""):lower()

    if self.confirm then
      if k == "escape" or k == "esc" or k == "n" then
        self.confirm = nil
        return true, "confirm_cancel"
      elseif k == "enter" or k == "return" or k == "y" then
        local fn = self.confirm.on_yes
        self.confirm = nil
        if type(fn) == "function" then fn() end
        return true, "confirm_yes"
      end
      return true, "confirm_block"
    end

    if self.modal then
      if k == "escape" or k == "esc" then
        self:close_modal()
        return true, "modal_close"
      elseif self.modal == "log" then
        if k == "l" then
          self:close_modal()
          return true, "log_close"
        elseif k == "tab" then
          self.log_tab = (self.log_tab == "characters") and "dialog" or "characters"
          return true, "log_tab:" .. self.log_tab
        elseif k == "up" then
          self.log_scroll = math.min(self._log_max_scroll or 0, self.log_scroll + 1)
          return true, "log_up"
        elseif k == "down" then
          self.log_scroll = math.max(0, self.log_scroll - 1)
          return true, "log_down"
        elseif k == "pageup" then
          self.log_scroll = math.min(self._log_max_scroll or 0, self.log_scroll + 6)
          return true, "log_pageup"
        elseif k == "pagedown" then
          self.log_scroll = math.max(0, self.log_scroll - 6)
          return true, "log_pagedown"
        end
      elseif self.modal == "save" and k == "f5" then
        self:close_modal()
        return true, "save_close"
      elseif self.modal == "load" and k == "f9" then
        self:close_modal()
        return true, "load_close"
      end
      return true, "modal_block"
    end

    if k == "f5" then
      self:open_modal("save", inst)
      return true, "dock_f5_save"
    elseif k == "f9" then
      self:open_modal("load", inst)
      return true, "dock_f9_load"
    elseif k == "l" then
      self:open_modal("log", inst)
      return true, "dock_l_log"
    elseif k == "escape" or k == "esc" then
      if self.fan_open then
        self:close_fan()
        return true, "dock_close_esc"
      end
    end
    return false
  end

  local function draw_panel_box(g, x, y, w, h, bg, outline, border)
    if type(g.fill) == "function" then g.fill(x, y, w, h, bg) end
    if type(g.rect) == "function" then
      g.rect(x, y, w, h, outline)
      g.rect(x + 1, y + 1, w - 2, h - 2, border)
    end
  end

  local function draw_tooltip(g, label, rect, W, sc, lh, dock_ref)
    if not label or label == "" then return end
    local tw = presentation_mod.text_width(label, sc, g)
    local pad_x, pad_y = 10, 6
    local bw = tw + pad_x * 2
    local bh = lh + pad_y * 2
    local tx = rect.x + round((rect.w - bw) * 0.5)
    if tx < 8 then tx = 8 elseif tx + bw > W - 8 then tx = W - bw - 8 end
    local ty = rect.y - bh - 8
    draw_panel_box(g, tx, ty, bw, bh, dock_ref.modal_bg, dock_ref.outline_color, dock_ref.border_color)
    presentation_mod.draw_outlined_text(g, tx + pad_x, ty + pad_y, label, dock_ref.text_color, sc, dock_ref.outline_color)
  end

  local function draw_button(g, x, y, w, h, label, hovered, active, sc, lh, dock_ref, hits, hit_def)
    local p_base = dock_ref._theme_panel or theme_mod.DEFAULT.panel
    local bg = hovered and theme_mod.with_alpha(theme_mod.mix_hex(p_base, dock_ref.border_color, 0.35), 0.88)
      or (active and theme_mod.with_alpha(theme_mod.mix_hex(p_base, dock_ref.border_color, 0.28), 0.85)
      or theme_mod.with_alpha(p_base, 0.65))
    local bd = hovered and dock_ref.hover_border or (active and dock_ref.hover_border or dock_ref.border_color)
    draw_panel_box(g, x, y, w, h, bg, dock_ref.outline_color, bd)
    local tw = presentation_mod.text_width(label, sc, g)
    local tx = x + round((w - tw) * 0.5)
    local ty = y + round((h - lh) * 0.5)
    presentation_mod.draw_outlined_text(g, tx, ty, label, hovered and dock_ref.hover_border or dock_ref.text_color, sc, dock_ref.outline_color)
    if hits and hit_def then
      hit_def.x, hit_def.y, hit_def.w, hit_def.h = x, y, w, h
      hits[#hits + 1] = hit_def
    end
  end

  local function draw_save_load_modal(self_ref, g, W, H, sc, lh)
    local n = math.max(1, self_ref.slot_count or 3)
    local cols = (n > 4) and 2 or 1
    local rows = math.ceil(n / cols)
    local slot_gap = 12
    local header_h = 66
    local pad_bottom = 22
    local max_bh = math.max(200, H - 40)
    local slot_h = math.min(82, math.floor((max_bh - header_h - pad_bottom - (rows - 1) * slot_gap) / rows))
    slot_h = math.max(54, slot_h)
    local bw = (cols == 2) and math.min(920, W - 40) or 560
    local bh = header_h + rows * slot_h + (rows - 1) * slot_gap + pad_bottom
    local bx = round((W - bw) / 2)
    local by = round((H - bh) / 2)
    draw_panel_box(g, bx, by, bw, bh, self_ref.modal_bg, self_ref.outline_color, self_ref.border_color)

    local title = (self_ref.modal == "save") and self_ref.labels.save or self_ref.labels.load
    presentation_mod.draw_outlined_text(g, bx + 22, by + 16, title, self_ref.hover_border, sc, self_ref.outline_color)
    draw_button(g, bx + bw - 54, by + 12, 40, 34, "X", self_ref.hover_btn == "close", false, sc, lh, self_ref, self_ref._modal_hits, { id = "close" })

    local slot_y = by + header_h
    local col_gap = 14
    local sw = math.floor((bw - 44 - (cols - 1) * col_gap) / cols)
    for i = 1, n do
      local col = (i - 1) % cols
      local row = math.floor((i - 1) / cols)
      local sx = bx + 22 + col * (sw + col_gap)
      local sy = slot_y + row * (slot_h + slot_gap)
      local meta = self_ref.slot_meta[i]
      local hovered = (self_ref.hover_btn == ("slot_" .. i))
      local p_base = self_ref._theme_panel or theme_mod.DEFAULT.panel
      local bd = hovered and self_ref.hover_border or self_ref.border_color
      local bg = hovered and theme_mod.with_alpha(theme_mod.mix_hex(p_base, self_ref.border_color, 0.35), 0.88) or theme_mod.with_alpha(p_base, 0.65)
      draw_panel_box(g, sx, sy, sw, slot_h, bg, self_ref.outline_color, bd)
      if meta and meta.exists then
        local head = string.format(self_ref.labels.slot_fmt, i, tostring(meta.room_title or meta.room_id))
        local sub = tostring(meta.saved_at or "")
        presentation_mod.draw_outlined_text(g, sx + 16, sy + 12, head, self_ref.text_color, sc, self_ref.outline_color)
        presentation_mod.draw_outlined_text(g, sx + 16, sy + math.min(46, slot_h - 24), sub, self_ref._theme_name or self_ref.border_color, math.max(1, sc - 1), self_ref.outline_color)
      else
        local head = string.format(self_ref.labels.slot_empty_fmt, i)
        presentation_mod.draw_outlined_text(g, sx + 16, sy + round((slot_h - lh) * 0.5), head, "#7C8594", sc, self_ref.outline_color)
      end
      self_ref._modal_hits[#self_ref._modal_hits + 1] = {
        id = "slot_" .. i, kind = "slot", slot_index = i, x = sx, y = sy, w = sw, h = slot_h,
      }
    end
  end

  local function draw_log_modal(self_ref, g, W, H, inst, sc, lh)
    local bw, bh = 860, 500
    local bx = round((W - bw) / 2)
    local by = round((H - bh) / 2)
    draw_panel_box(g, bx, by, bw, bh, self_ref.modal_bg, self_ref.outline_color, self_ref.border_color)
    presentation_mod.draw_outlined_text(g, bx + 22, by + 16, "Log", self_ref.hover_border, sc, self_ref.outline_color)
    draw_button(g, bx + bw - 54, by + 12, 40, 34, "X", self_ref.hover_btn == "close", false, sc, lh, self_ref, self_ref._modal_hits, { id = "close" })

    -- Tabs: 대화 | 인물 n/m
    local met_n, total_n = 0, 0
    if inst and inst.intro_card and type(inst.intro_card.met_count) == "function" then
      met_n, total_n = inst.intro_card:met_count(inst)
    end
    local char_tab_label = string.format(self_ref.labels.log_tab_chars_fmt, met_n, total_n)
    local tab_y = by + 12
    local tab_h = 34
    draw_button(g, bx + 98, tab_y, 96, tab_h, self_ref.labels.log_tab_dialog, self_ref.hover_btn == "log_tab_dialog", self_ref.log_tab ~= "characters", sc, lh, self_ref, self_ref._modal_hits, { id = "log_tab_dialog" })
    draw_button(g, bx + 204, tab_y, 160, tab_h, char_tab_label, self_ref.hover_btn == "log_tab_characters", self_ref.log_tab == "characters", sc, lh, self_ref, self_ref._modal_hits, { id = "log_tab_characters" })

    local area_x = bx + 22
    local area_y = by + 62
    local area_w = bw - 88
    local area_h = bh - 84
    local p_base = self_ref._theme_panel or theme_mod.DEFAULT.panel
    draw_panel_box(g, area_x, area_y, area_w, area_h, theme_mod.with_alpha(p_base, 0.72), self_ref.outline_color, self_ref.hover_border)

    if self_ref.log_tab == "characters" then
      local chars = (inst and inst.intro_card and type(inst.intro_card.list) == "function") and inst.intro_card:list() or {}
      local row_h = 92
      local row_gap = 12
      local sub_sc = math.max(1, sc - 1)
      if #chars == 0 then
        presentation_mod.draw_outlined_text(g, area_x + 14, area_y + 14, self_ref.labels.log_empty_chars, "#7C8594", math.max(1, sc), self_ref.outline_color)
      else
        for i, c in ipairs(chars) do
          local ry = area_y + 14 + (i - 1) * (row_h + row_gap)
          if ry + row_h > area_y + area_h - 6 then break end
          local rx = area_x + 14
          local rw = area_w - 28
          local met = inst.intro_card:is_met(inst, c.id)
          local hid = "char_card_" .. tostring(c.id)
          local hovered = met and (self_ref.hover_btn == hid)
          local bg = hovered and theme_mod.with_alpha(theme_mod.mix_hex(p_base, self_ref.border_color, 0.35), 0.88) or (met and theme_mod.with_alpha(p_base, 0.80) or theme_mod.with_alpha(p_base, 0.55))
          local bd = hovered and self_ref.hover_border or (met and self_ref.border_color or "#334155")
          draw_panel_box(g, rx, ry, rw, row_h, bg, self_ref.outline_color, bd)
          if met then
            local title = c.name
            if c.subtitle and c.subtitle ~= "" then
              title = title .. "  —  " .. c.subtitle
            end
            presentation_mod.draw_outlined_text(g, rx + 18, ry + 16, title, self_ref._theme_name or self_ref.border_color, math.max(1, sc), self_ref.outline_color)
            presentation_mod.draw_outlined_text(g, rx + 18, ry + 50, c.line or "", self_ref.text_color, sub_sc, self_ref.outline_color)
            local badge = self_ref.labels.log_replay
            local btw = presentation_mod.text_width(badge, sub_sc, g)
            presentation_mod.draw_outlined_text(g, rx + rw - btw - 18, ry + 18, badge, self_ref.hover_border, sub_sc, self_ref.outline_color)
            self_ref._modal_hits[#self_ref._modal_hits + 1] = {
              id = hid, kind = "char_card", char_id = c.id, x = rx, y = ry, w = rw, h = row_h,
            }
          else
            presentation_mod.draw_outlined_text(g, rx + 18, ry + round((row_h - lh) * 0.5), "???", "#64748B", math.max(1, sc), self_ref.outline_color)
          end
        end
      end
      return
    end

    local log_sc = math.max(1, sc)
    local log_lh = presentation_mod.line_height(log_sc, inst._font and inst._font.active and inst._font.line_h or nil)
    local row_gap = 6
    local row_h = log_lh + row_gap
    local max_rows = math.max(1, math.floor((area_h - 16) / row_h))

    local history = (inst and inst.dialog and inst.dialog.history) or {}
    local rows = {}
    for _, entry in ipairs(history) do
      local is_nar = (entry.is_narration == true) or presentation_mod.is_narration(entry.speaker)
      local spk_label = is_nar and self_ref.labels.log_narration_tag or (entry.speaker_name and entry.speaker_name ~= "" and (entry.speaker_name .. ": ") or (tostring(entry.speaker or "") .. ": "))
      if is_nar then spk_label = "" end
      local col = presentation_mod.to_hex(entry.color, is_nar and presentation_mod.NARRATION_TEXT_COLOR or "#FFFFFF")
      local wrapped = presentation_mod.wrap_text(spk_label .. tostring(entry.text or ""), area_w - 24, log_sc, g)
      for _, ln in ipairs(wrapped) do
        rows[#rows + 1] = { text = ln, color = col }
      end
    end

    local max_scroll = math.max(0, #rows - max_rows)
    self_ref._log_max_scroll = max_scroll
    if self_ref.log_scroll > max_scroll then self_ref.log_scroll = max_scroll end
    if self_ref.log_scroll < 0 then self_ref.log_scroll = 0 end

    local end_idx = #rows - self_ref.log_scroll
    local start_idx = math.max(1, end_idx - max_rows + 1)
    if #rows == 0 then
      presentation_mod.draw_outlined_text(g, area_x + 14, area_y + 14, self_ref.labels.log_empty, "#7C8594", log_sc, self_ref.outline_color)
    else
      local ry = area_y + 10
      for i = start_idx, end_idx do
        local r = rows[i]
        presentation_mod.draw_outlined_text(g, area_x + 12, ry, r.text, r.color, log_sc, self_ref.outline_color)
        ry = ry + row_h
      end
    end

    -- Scroll buttons (▲ / ▼)
    local sx = area_x + area_w + 10
    draw_button(g, sx, area_y, 38, 42, "▲", self_ref.hover_btn == "log_up", false, 1, 16, self_ref, self_ref._modal_hits, { id = "log_up" })
    draw_button(g, sx, area_y + area_h - 42, 38, 42, "▼", self_ref.hover_btn == "log_down", false, 1, 16, self_ref, self_ref._modal_hits, { id = "log_down" })
  end

  local function draw_settings_modal(self_ref, g, W, H, inst, sc, lh)
    local has_fs = self_ref:has_fullscreen_api()
    local bw = 540
    local bh = has_fs and 392 or 320
    local bx = round((W - bw) / 2)
    local by = round((H - bh) / 2)
    draw_panel_box(g, bx, by, bw, bh, self_ref.modal_bg, self_ref.outline_color, self_ref.border_color)
    presentation_mod.draw_outlined_text(g, bx + 22, by + 16, self_ref.labels.settings, self_ref.hover_border, sc, self_ref.outline_color)
    draw_button(g, bx + bw - 54, by + 12, 40, 34, "X", self_ref.hover_btn == "close", false, sc, lh, self_ref, self_ref._modal_hits, { id = "close" })

    -- Row 1: Narration text speed (3 steps)
    local r1_y = by + 76
    presentation_mod.draw_outlined_text(g, bx + 24, r1_y + 10, self_ref.labels.settings_speed, self_ref.text_color, sc, self_ref.outline_color)
    local cur_i = self_ref:current_speed_index(inst)
    local btn_w, btn_h, gap = 90, 44, 10
    local sx = bx + bw - 24 - (#self_ref.speed_steps * btn_w + (#self_ref.speed_steps - 1) * gap)
    for i, st in ipairs(self_ref.speed_steps) do
      local bx_i = sx + (i - 1) * (btn_w + gap)
      local id = "speed_" .. i
      draw_button(g, bx_i, r1_y, btn_w, btn_h, st.label, self_ref.hover_btn == id, cur_i == i, sc, lh, self_ref, self_ref._modal_hits, { id = id, kind = "speed", index = i })
    end

    -- Row 2: System HUD on/off
    local r2_y = by + 148
    presentation_mod.draw_outlined_text(g, bx + 24, r2_y + 10, self_ref.labels.settings_hud, self_ref.text_color, sc, self_ref.outline_color)
    local hud_on = (inst and inst.layers and inst.layers.system_mode ~= "off")
    draw_button(g, bx + bw - 24 - 130, r2_y, 130, 44, hud_on and "ON" or "OFF", self_ref.hover_btn == "toggle_system_hud", hud_on, sc, lh, self_ref, self_ref._modal_hits, { id = "toggle_system_hud" })

    -- Row 3: Fast walk (double-click) speed slider (label comes from game data)
    local r3_y = by + 220
    presentation_mod.draw_outlined_text(g, bx + 24, r3_y + 10, self_ref.fast_walk_label, self_ref.text_color, sc, self_ref.outline_color)
    local fw_val = self_ref:get_fast_walk_factor(inst)
    local val_text = string.format("%.1fx", fw_val)
    local val_tw = presentation_mod.text_width(val_text, sc, g)
    local val_slot_w = 56
    local sl_w = 176
    local sl_h = 34
    local sl_x = bx + bw - 24 - val_slot_w - 10 - sl_w
    local sl_y = r3_y + 5
    if self_ref.fast_walk_slider then
      self_ref.fast_walk_slider:set_value(fw_val, false)
      self_ref.fast_walk_slider:draw(g, sl_x, sl_y, sl_w, sl_h, {
        track_bg = theme_mod.with_alpha(self_ref._theme_panel or theme_mod.DEFAULT.panel, 0.85),
        fill_color = self_ref.border_color,
        border_color = self_ref.border_color,
        outline_color = self_ref.outline_color,
        knob_color = self_ref.text_color,
        knob_active_color = self_ref.hover_border,
        knob_active_border = self_ref.hover_border,
      })
    end
    presentation_mod.draw_outlined_text(g, bx + bw - 24 - val_tw, r3_y + 10, val_text, self_ref.hover_border, sc, self_ref.outline_color)

    -- Row 4: Fullscreen toggle (only shown when engine exposes has_fullscreen)
    if has_fs then
      local r4_y = by + 292
      presentation_mod.draw_outlined_text(g, bx + 24, r4_y + 10, self_ref.labels.settings_fullscreen, self_ref.text_color, sc, self_ref.outline_color)
      local fs_on = self_ref:is_fullscreen()
      draw_button(g, bx + bw - 24 - 130, r4_y, 130, 44, fs_on and "ON" or "OFF", self_ref.hover_btn == "toggle_fullscreen", fs_on, sc, lh, self_ref, self_ref._modal_hits, { id = "toggle_fullscreen" })
    end
  end

  local function draw_game_modal(self_ref, g, W, H, sc, lh)
    local has_quit = self_ref:can_system_quit()
    local bw = 420
    local bh = has_quit and 220 or 160
    local bx = round((W - bw) / 2)
    local by = round((H - bh) / 2)
    draw_panel_box(g, bx, by, bw, bh, self_ref.modal_bg, self_ref.outline_color, self_ref.border_color)
    presentation_mod.draw_outlined_text(g, bx + 22, by + 16, self_ref.labels.game, self_ref.hover_border, sc, self_ref.outline_color)
    draw_button(g, bx + bw - 54, by + 12, 40, 34, "X", self_ref.hover_btn == "close", false, sc, lh, self_ref, self_ref._modal_hits, { id = "close" })

    draw_button(g, bx + 40, by + 74, bw - 80, 52, self_ref.labels.game_restart, self_ref.hover_btn == "new_game", false, sc, lh, self_ref, self_ref._modal_hits, { id = "new_game" })
    if has_quit then
      draw_button(g, bx + 40, by + 140, bw - 80, 52, self_ref.labels.game_quit, self_ref.hover_btn == "quit_game", false, sc, lh, self_ref, self_ref._modal_hits, { id = "quit_game" })
    end
  end

  local function draw_confirm_modal(self_ref, g, W, H, sc, lh)
    local c = self_ref.confirm
    if not c then return end
    local bw, bh = 460, 190
    local bx = round((W - bw) / 2)
    local by = round((H - bh) / 2)
    draw_panel_box(g, bx, by, bw, bh, "#0B0D14F0", self_ref.outline_color, self_ref.hover_border)
    local tw = presentation_mod.text_width(c.message, sc, g)
    presentation_mod.draw_outlined_text(g, bx + round((bw - tw) * 0.5), by + 42, c.message, self_ref.text_color, sc, self_ref.outline_color)
    draw_button(g, bx + 64, by + 112, 140, 48, c.yes_label, self_ref.hover_btn == "yes", false, sc, lh, self_ref, self_ref._confirm_hits, { id = "yes" })
    draw_button(g, bx + bw - 204, by + 112, 140, 48, c.no_label, self_ref.hover_btn == "no", false, sc, lh, self_ref, self_ref._confirm_hits, { id = "no" })
  end

  local function sync_theme(self_ref, inst)
    local th = theme_mod.get(inst)
    self_ref.bg_color = theme_mod.with_alpha(th.panel, 0.78)
    self_ref.modal_bg = theme_mod.with_alpha(th.panel, 0.90)
    self_ref.border_color = th.primary
    self_ref.hover_border = th.secondary
    self_ref.text_color = th.text
    self_ref.dim_bg_color = theme_mod.with_alpha(th.panel, 0.44)
    self_ref._theme_panel = th.panel
    self_ref._theme_name = th.name
    return th
  end

  function dock:draw_icons(g, W, H, _snap, inst)
    if not g or not self.enabled then return end
    local w = tonumber(W) or 1280
    local h = tonumber(H) or 720
    self._last_W = w
    self._last_H = h
    local th = sync_theme(self, inst)

    local font_info = inst and inst._font
    local sc = (font_info and font_info.active and font_info.scale) or 1
    local lh = presentation_mod.line_height(sc, font_info and font_info.active and font_info.line_h or nil)

    local tooltip_label, tooltip_rect = nil, nil

    -- 1. Fan-out icons (drawn behind [인벤토리]/[게임] so they slide out cleanly from behind)
    if self.fan_open or self.fan_time > 0.001 then
      for i = #self.entries, 1, -1 do
        local entry = self.entries[i]
        local p = self:entry_progress(i)
        if p > 0.01 then
          local er = self:entry_rect(i, w, h, p)
          local is_hover = (self.hovered_id == entry.id) and self.fan_open
          local bd = is_hover and self.hover_border or self.border_color
          draw_icon_frame(g, er.x, er.y, er.w, er.h, bd, self.bg_color)
          draw_glyph(g, entry.icon or entry.id, er.x, er.y, er.w, er.h, self.text_color, false, th.primary, th.secondary)
          if is_hover then
            tooltip_label = entry.label
            tooltip_rect = er
          end
        end
      end
    end

    -- 2. Very corner [토글] button
    local mr = self:menu_rect(w, h)
    local menu_hover = (self.hovered_id == "menu") or self.fan_open
    draw_icon_frame(g, mr.x, mr.y, mr.w, mr.h, menu_hover and self.hover_border or self.border_color, self.bg_color)
    draw_glyph(g, "menu", mr.x, mr.y, mr.w, mr.h, self.text_color, false, th.primary, th.secondary)
    if self.hovered_id == "menu" and not self.modal and not self.confirm then
      tooltip_label = self.labels.toggle
      tooltip_rect = mr
    end

    if tooltip_label and tooltip_rect then
      draw_tooltip(g, tooltip_label, tooltip_rect, w, sc, lh, self)
    end
  end

  function dock:draw_modals(g, W, H, _snap, inst)
    if not g or not self.enabled then return end
    local w = tonumber(W) or 1280
    local h = tonumber(H) or 720
    self._last_W = w
    self._last_H = h
    sync_theme(self, inst)

    local font_info = inst and inst._font
    local sc = (font_info and font_info.active and font_info.scale) or 1
    local lh = presentation_mod.line_height(sc, font_info and font_info.active and font_info.line_h or nil)

    -- 3. Active modal window
    self._modal_hits = {}
    self._confirm_hits = {}
    if self.modal then
      if self.modal == "save" or self.modal == "load" then
        draw_save_load_modal(self, g, w, h, sc, lh)
      elseif self.modal == "log" then
        draw_log_modal(self, g, w, h, inst, sc, lh)
      elseif self.modal == "settings" then
        local dt0 = self:_settings_perf_path() and perf_now() or nil
        draw_settings_modal(self, g, w, h, inst, sc, lh)
        if dt0 then
          self:_record_settings_perf("draw", (perf_now() - dt0) * 1000)
          self:_flush_settings_perf(false)
        end
      elseif self.modal == "game" then
        draw_game_modal(self, g, w, h, sc, lh)
      end
    end

    -- 4. Confirmation dialog (topmost)
    if self.confirm then
      draw_confirm_modal(self, g, w, h, sc, lh)
    end

    -- 5. Toast notification
    if self.toast and self.toast.text and self.toast.text ~= "" then
      local tw = presentation_mod.text_width(self.toast.text, sc, g)
      local bw = tw + 28
      local bh = lh + 16
      local tx = round((w - bw) / 2)
      local ty = h - self.margin - self.icon_h - bh - 18
      draw_panel_box(g, tx, ty, bw, bh, self.modal_bg, self.outline_color, self.hover_border)
      presentation_mod.draw_outlined_text(g, tx + 14, ty + 8, self.toast.text, self.hover_border, sc, self.outline_color)
    end
  end

  function dock:draw(g, W, H, snap, inst)
    self:draw_icons(g, W, H, snap, inst)
    self:draw_modals(g, W, H, snap, inst)
  end

  dock.fast_walk_slider = slider_mod.new({
    min = dock.fast_walk_min,
    max = dock.fast_walk_max,
    step = dock.fast_walk_step,
    value = dock.fast_walk_factor,
    on_change = function(v)
      dock:set_fast_walk_factor(v, dock._lock_inst, { skip_save = true })
    end,
    on_release = function(v)
      dock:set_fast_walk_factor(v, dock._lock_inst)
    end,
  })
  do
    local saved_cfg = dock:load_settings()
    local init_val = (saved_cfg.fast_walk_factor ~= nil) and saved_cfg.fast_walk_factor or dock.fast_walk_default
    dock.fast_walk_factor = dock.fast_walk_slider:clamp_snap(init_val)
    dock.fast_walk_slider:set_value(dock.fast_walk_factor, false)
  end

  return dock
end

return M
