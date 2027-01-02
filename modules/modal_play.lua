-- modules/modal_play.lua — Generic declarative "modal play" mini-room overlay for ADM.
-- Zero game-specific strings, paths, or character names.
--
-- Scene declaration schema:
--   {
--     id = "scene_id",
--     background = "path/to/bg.png",           -- resolved relative to base_dir (backslash-safe)
--     panel_size = { w = 1120, h = 630 },      -- optional, default 1120x630 centered on 1280x720
--     close_label = "X",                       -- optional
--     prev_label = "<",                        -- optional
--     next_label = ">",                        -- optional
--     pages = {                                -- optional page layer (e.g. multi-page score/book)
--       rect = { x = ..., y = ..., w = ..., h = ... },
--       prev_rect = { x = ..., y = ..., w = ..., h = ... },
--       next_rect = { x = ..., y = ..., w = ..., h = ... },
--       paper_color = "#F4EBD0",
--       ink_color = "#1F2430",
--       show_staves = true,
--       items = {
--         {
--           page_number = "1 / 3",
--           notes = { { x = ..., y = ..., kind = "q"|"h"|"w" }, ... },
--           text = { { x = ..., y = ..., text = "...", color = "...", scale = 2 }, ... },
--           hotspots = { ... },
--         },
--       },
--     },
--     hotspots = {
--       {
--         id = "hs_id",
--         rect = { x = ..., y = ..., w = ..., h = ... }, -- panel-local coordinates
--         label = "hover text",
--         requires = { flags = {...}, not_flags = {...}, items = {...}, not_items = {...} },
--         once_key = "optional_found_key",
--         visual = {
--           kind = "key" | "item" | "paper_flap" | "sprite" | "none",
--           icon = "...",       -- or sprite = "..."
--           color = "#...",
--           highlight_color = "#...",
--           highlight_duration = 0.22,
--           align = "center" | "bottom",
--           text = "...",
--         },
--         actions = {
--           { type = "say", who = "...", text = "..." },
--           { type = "narrate", text = "..." },
--           { type = "set_flag", flag = "...", value = true },
--           { type = "clear_flag", flag = "..." },
--           { type = "give_item", item = "..." },
--           { type = "take_item", item = "..." },
--           { type = "mark_found", key = "..." },
--           { type = "event", event_id = "..." },
--           { type = "sound", id = "...", path = "...", volume = 1.0 },
--           { type = "page", page = 2 }, -- or delta = 1 / -1
--           { type = "close" },
--           { type = "conditional", requires = {...}, then_actions = {...}, else_actions = {...} },
--         },
--         menu = {                                   -- optional pie menu items (same format as room menus)
--           { label = "Look", action = "look", text = "A short line." },
--           { label = "Use", action = "primary" },
--         },
--       },
--     },
--   }

local state_mod = require("modules.state")
local presentation_mod = require("modules.presentation")
local theme_mod = require("modules.theme")

local M = {}

M.DEFAULT_PANEL_W = 1120
M.DEFAULT_PANEL_H = 630
M.DEFAULT_HIGHLIGHT_S = 0.22

local function round(v)
  return math.floor((tonumber(v) or 0) + 0.5)
end

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

local function deep_copy(src)
  if type(src) ~= "table" then return src end
  local out = {}
  for k, v in pairs(src) do
    if type(v) == "table" then
      out[k] = deep_copy(v)
    elseif type(v) == "string" or type(v) == "number" or type(v) == "boolean" then
      out[k] = v
    end
  end
  return out
end

-- Normalize separators and resolve relative asset paths safely even when base_dir uses Windows backslashes.
function M.resolve_asset_path(path, base_dir)
  if type(path) ~= "string" or path == "" then return nil end
  local p = path:gsub("\\", "/")
  if p:match("^[A-Za-z]:/") or p:sub(1, 1) == "/" then
    return p
  end
  if type(base_dir) == "string" and base_dir ~= "" then
    local root = base_dir:gsub("\\", "/"):gsub("/+$", "")
    if p:match("^plugins/") and root:match("^plugins/local/[^/]+$") then
      return p
    end
    if p:match("^plugins/") then
      local game_root = root:match("^(.*)/plugins/local/[^/]+$")
      if game_root then
        return game_root .. "/" .. p
      end
    end
    return root .. "/" .. p
  end
  return p
end

local function point_in_rect(px, py, r)
  if type(r) ~= "table" then return false end
  local x = tonumber(r.x) or 0
  local y = tonumber(r.y) or 0
  local w = tonumber(r.w) or 0
  local h = tonumber(r.h) or 0
  return px >= x and px <= x + w and py >= y and py <= y + h
end

local function panel_rect(scene, W, H)
  local w = tonumber(W) or 1280
  local h = tonumber(H) or 720
  local ps = (scene and scene.panel_size) or {}
  local pw = tonumber(ps.w or ps[1] or (scene and scene.width)) or M.DEFAULT_PANEL_W
  local ph = tonumber(ps.h or ps[2] or (scene and scene.height)) or M.DEFAULT_PANEL_H
  pw = math.min(pw, w)
  ph = math.min(ph, h)
  local px = round((w - pw) * 0.5)
  local py = round((h - ph) * 0.5)
  return px, py, pw, ph
end

local function close_button_rect(scene, pw)
  if scene and type(scene.close_rect) == "table" then
    return scene.close_rect
  end
  local bw, bh = 42, 36
  return { x = pw - bw - 14, y = 14, w = bw, h = bh }
end

local function page_arrow_rects(scene, pw, ph)
  local pg = scene and scene.pages
  if type(pg) ~= "table" then return nil, nil end
  local pr = pg.rect or { x = round(pw * 0.25), y = 40, w = round(pw * 0.5), h = round(ph * 0.5) }
  local prev_r = pg.prev_rect or { x = pr.x - 56, y = round(pr.y + pr.h * 0.5 - 24), w = 44, h = 48 }
  local next_r = pg.next_rect or { x = pr.x + pr.w + 12, y = round(pr.y + pr.h * 0.5 - 24), w = 44, h = 48 }
  return prev_r, next_r
end

local function draw_filled_ellipse(g, cx, cy, rx, ry, color)
  if type(g.fill) ~= "function" then return end
  for dy = -ry, ry do
    local t = (ry > 0) and (dy / ry) or 0
    local hw = round(rx * math.sqrt(math.max(0, 1 - t * t)))
    if hw > 0 then
      g.fill(round(cx - hw), round(cy + dy), hw * 2, 1, color)
    end
  end
end

-- Focus light: a wide, thin, translucent bar right BELOW the object. Nothing is drawn over the object itself.
local function draw_soft_radial_glow(g, cx, cy, hw, hh, color, peak_alpha)
  if type(g.fill) ~= "function" then return end
  local a_max = peak_alpha or 0.24
  local top = round(cy + hh * 0.5) + 3
  local has_blend = (type(g.blend) == "function")
  if has_blend then pcall(g.blend, "add") end
  -- stacked strips, widest and faintest first, give soft ends
  for i, ly in ipairs({ { w = 1.50, k = 0.30 }, { w = 1.20, k = 0.45 }, { w = 0.90, k = 0.65 }, { w = 0.55, k = 0.85 } }) do
    local w = round(hw * ly.w * 0.25)
    g.fill(round(cx - w * 0.5), top + (i - 1), w, 12 - (i - 1) * 2, theme_mod.with_alpha(color, a_max * ly.k))
  end
  if has_blend then pcall(g.blend, "alpha") end
end

-- Dim the close-up panel everywhere EXCEPT the hovered hotspot rect.
local function draw_surround_dim(g, px, py, pw, ph, hx, hy, hw, hh, dim_color)
  if type(g.fill) ~= "function" then return end
  local x0 = clamp(round(hx), px, px + pw)
  local y0 = clamp(round(hy), py, py + ph)
  local x1 = clamp(round(hx + hw), px, px + pw)
  local y1 = clamp(round(hy + hh), py, py + ph)
  if y0 > py then g.fill(px, py, pw, y0 - py, dim_color) end
  if y1 < py + ph then g.fill(px, y1, pw, (py + ph) - y1, dim_color) end
  if x0 > px and y1 > y0 then g.fill(px, y0, x0 - px, y1 - y0, dim_color) end
  if x1 < px + pw and y1 > y0 then g.fill(x1, y0, (px + pw) - x1, y1 - y0, dim_color) end
end

-- Very faint occasional glint for idle clickable items (no rectangle outlines).
local function draw_idle_glint(g, cx, cy, clock_s, idx, color)
  local period = 7.5 + (idx % 3) * 1.8
  local phase = (clock_s + idx * 2.3) % period
  if phase > 0.85 then return end
  local t = math.sin((phase / 0.85) * math.pi)
  if t <= 0.05 then return end
  local a = t * 0.22
  local has_blend = (type(g.blend) == "function")
  if has_blend then pcall(g.blend, "add") end
  local r = round(4 + t * 6)
  if type(g.fill_circle) == "function" then
    g.fill_circle(round(cx), round(cy), r, theme_mod.with_alpha(color, a * 0.45))
    g.fill_circle(round(cx), round(cy), math.max(1, round(r * 0.35)), theme_mod.with_alpha("#FFFFFF", a))
  elseif type(g.fill) == "function" then
    g.fill(round(cx - r), round(cy), r * 2, 1, theme_mod.with_alpha("#FFFFFF", a))
    g.fill(round(cx), round(cy - r), 1, r * 2, theme_mod.with_alpha("#FFFFFF", a))
  end
  if has_blend then pcall(g.blend, "alpha") end
end

local function draw_note(g, x, y, kind, color)
  local cx, cy = round(x), round(y)
  local k = kind or "q"
  draw_filled_ellipse(g, cx, cy, 7, 5, color)
  if k == "w" then
    draw_filled_ellipse(g, cx, cy, 4, 3, "#F4EBD0")
  elseif k == "f8" or k == "h" then
    draw_filled_ellipse(g, cx, cy, 4, 3, "#F4EBD0")
    g.fill(cx + 6, cy - 30, 2, 30, color)
  else
    g.fill(cx + 6, cy - 30, 2, 30, color)
  end
end

local function draw_staves(g, pr, ink_color)
  if type(g.fill) ~= "function" then return end
  local x0 = pr.x + 36
  local w = pr.w - 72
  if w <= 0 then return end
  local staff_ys = { pr.y + 72, pr.y + 158, pr.y + 244 }
  local col = theme_mod.with_alpha(ink_color, 0.52)
  for _, sy in ipairs(staff_ys) do
    if sy + 32 < pr.y + pr.h - 24 then
      for line = 0, 4 do
        g.fill(x0, sy + line * 8, w, 1, col)
      end
      -- Left barline & measure divider
      g.fill(x0, sy, 2, 32, col)
      g.fill(x0 + round(w * 0.5), sy, 1, 32, col)
      g.fill(x0 + w - 2, sy, 2, 32, col)
    end
  end
end

function M.new(opts)
  opts = opts or {}
  local mp = {
    scenes = {},         -- id -> scene table
    scene_states = {},   -- id -> { page = 1, found = {} }
    active = false,
    active_id = nil,
    active_scene = nil,
    base_dir = opts.base_dir,
    sound = opts.sound,  -- optional mock sound API; otherwise pyro.sound
    loaded_sounds = {},
    presenter = opts.presenter,
    hover_hotspot = nil,
    hover_label = nil,
    hover_control = nil, -- "close" | "prev" | "next"
    mouse_x = nil,
    mouse_y = nil,
    default_look_label = opts.default_look_label or "Look",
    default_action_label = opts.default_action_label or "Use",
    default_look_text = opts.default_look_text or "...",
    clock = 0,
    show_debug_hits = false,
    highlights = {},     -- hotspot_id -> remaining seconds
    last_played_sounds = {}, -- array of sound ids for inspection/testing
    _last_W = 1280,
    _last_H = 720,
    _on_open = opts.on_open,
    _on_close = opts.on_close,
    _on_event = opts.on_event,
  }

  local function ensure_state(scene_id)
    local st = mp.scene_states[scene_id]
    if type(st) ~= "table" then
      st = { page = 1, found = {} }
      mp.scene_states[scene_id] = st
    end
    if type(st.found) ~= "table" then st.found = {} end
    if type(st.page) ~= "number" or st.page < 1 then st.page = 1 end
    return st
  end

  local function get_sound()
    if mp.sound ~= nil then return mp.sound end
    if pyro and type(pyro.sound) == "table" then return pyro.sound end
    return nil
  end

  function mp:register(scene_or_list, base_dir)
    if type(scene_or_list) ~= "table" then return 0 end
    local bd = base_dir or self.base_dir
    local count = 0
    local function reg_one(sc)
      if type(sc) ~= "table" or not sc.id then return end
      local copy = deep_copy(sc)
      if copy.background then
        copy.background_resolved = M.resolve_asset_path(copy.background, bd or copy.base_dir)
      end
      if type(copy.hotspots) == "table" then
        for _, hs in ipairs(copy.hotspots) do
          if type(hs.visual) == "table" then
            local src_icon = hs.visual.icon or hs.visual.sprite
            if src_icon then
              hs.visual.icon_resolved = M.resolve_asset_path(src_icon, bd or copy.base_dir)
            end
          end
        end
      end
      if type(copy.pages) == "table" and type(copy.pages.items) == "table" then
        for _, pg in ipairs(copy.pages.items) do
          if type(pg.hotspots) == "table" then
            for _, hs in ipairs(pg.hotspots) do
              if type(hs.visual) == "table" then
                local src_icon = hs.visual.icon or hs.visual.sprite
                if src_icon then
                  hs.visual.icon_resolved = M.resolve_asset_path(src_icon, bd or copy.base_dir)
                end
              end
            end
          end
        end
      end
      copy._base_dir = bd or copy.base_dir
      self.scenes[copy.id] = copy
      ensure_state(copy.id)
      count = count + 1
    end
    if scene_or_list.id then
      reg_one(scene_or_list)
    else
      for _, sc in pairs(scene_or_list) do
        reg_one(sc)
      end
    end
    return count
  end

  function mp:get(scene_id)
    return scene_id and self.scenes[scene_id] or nil
  end

  function mp:is_open()
    return self.active == true and self.active_scene ~= nil
  end

  function mp:current_page(scene_id)
    local id = scene_id or self.active_id
    if not id then return 1 end
    return ensure_state(id).page or 1
  end

  function mp:page_count(scene_id)
    local sc = (scene_id and self.scenes[scene_id]) or self.active_scene
    if not sc or type(sc.pages) ~= "table" or type(sc.pages.items) ~= "table" then
      return 0
    end
    return #sc.pages.items
  end

  function mp:set_page(page_num, scene_id)
    local id = scene_id or self.active_id
    local sc = id and self.scenes[id]
    if not sc then return 1 end
    local count = self:page_count(id)
    if count <= 0 then return 1 end
    local p = clamp(round(page_num), 1, count)
    ensure_state(id).page = p
    self.hover_hotspot = nil
    self.hover_label = nil
    return p
  end

  function mp:is_found(key, scene_id)
    local id = scene_id or self.active_id
    if not id or not key then return false end
    return ensure_state(id).found[tostring(key)] == true
  end

  function mp:mark_found(key, val, scene_id)
    local id = scene_id or self.active_id
    if not id or not key then return false end
    local st = ensure_state(id)
    if val == false then
      st.found[tostring(key)] = nil
    else
      st.found[tostring(key)] = true
    end
    return true
  end

  function mp:open(scene_id, inst, open_opts)
    local sc = self.scenes[scene_id]
    if not sc then return false, "unknown_modal_scene:" .. tostring(scene_id) end
    open_opts = open_opts or {}
    if inst then
      if inst.menu and type(inst.menu.is_open) == "function" and inst.menu:is_open() and type(inst.menu.close) == "function" then
        inst.menu:close()
      end
      if type(inst.stop_player_for_menu) == "function" then
        inst:stop_player_for_menu()
      else
        local pl = inst.player and inst:player()
        if pl and pl.queue and type(pl.queue.cancel_category) == "function" then
          pl.queue:cancel_category("body", inst)
        end
      end
      inst.pending_clicks = {}
    end
    if self._lock_inst and self._lock_inst ~= (inst or self.inst)
      and self._lock_inst.player_id and type(self._lock_inst.unlock_character) == "function" then
      self._lock_inst:unlock_character(self._lock_inst.player_id, "modal_play")
    end
    self.active = true
    self.active_id = scene_id
    self.active_scene = sc
    self._lock_inst = inst or self.inst
    if self._lock_inst and self._lock_inst.player_id and type(self._lock_inst.lock_character) == "function" then
      self._lock_inst:lock_character(self._lock_inst.player_id, "modal_play")
    end
    self.hover_hotspot = nil
    self.hover_label = nil
    self.hover_control = nil
    self.highlights = {}
    local st = ensure_state(scene_id)
    local pcount = self:page_count(scene_id)
    if open_opts.page and pcount > 0 then
      st.page = clamp(round(open_opts.page), 1, pcount)
    elseif pcount > 0 then
      st.page = clamp(st.page or 1, 1, pcount)
    end
    if type(self._on_open) == "function" then
      self._on_open(self, scene_id, inst)
    end
    if inst and type(inst.emit_event) == "function" then
      inst:emit_event("modal_play_open", { id = scene_id })
    end
    return true, scene_id
  end

  function mp:close(reason, inst)
    if not self.active then return false end
    local closed_id = self.active_id
    local inst_ref = inst or self._lock_inst or self.inst
    if inst_ref and inst_ref.player_id and type(inst_ref.unlock_character) == "function" then
      inst_ref:unlock_character(inst_ref.player_id, "modal_play")
    end
    self._lock_inst = nil
    self.active = false
    self.active_id = nil
    self.active_scene = nil
    self.hover_hotspot = nil
    self.hover_label = nil
    self.hover_control = nil
    if inst_ref and inst_ref.menu and type(inst_ref.menu.is_open) == "function" and inst_ref.menu:is_open() and type(inst_ref.menu.close) == "function" then
      inst_ref.menu:close()
    end
    if type(self._on_close) == "function" then
      self._on_close(self, closed_id, reason, inst)
    end
    if inst and type(inst.emit_event) == "function" then
      inst:emit_event("modal_play_close", { id = closed_id, reason = reason })
    end
    if inst and type(inst.update_hover_cursor) == "function" then
      inst:update_hover_cursor()
    end
    return true, closed_id
  end

  function mp:export_state()
    return deep_copy(self.scene_states)
  end

  function mp:import_state(tbl)
    if type(tbl) ~= "table" then
      self.scene_states = {}
      return false
    end
    self.scene_states = deep_copy(tbl)
    for id in pairs(self.scenes) do
      ensure_state(id)
    end
    return true
  end

  function mp:active_hotspots(inst)
    local sc = self.active_scene
    if not sc then return {} end
    local out = {}
    local function add_list(list)
      if type(list) ~= "table" then return end
      for _, hs in ipairs(list) do
        if type(hs) == "table" and hs.enabled ~= false then
          local ok_req = true
          if hs.requires and inst then
            ok_req = state_mod.check_requires(inst, hs.requires)
          end
          local ok_once = true
          if hs.once_key and self:is_found(hs.once_key) then
            ok_once = false
          end
          local ok_show_found = true
          if hs.requires_found and not self:is_found(hs.requires_found) then
            ok_show_found = false
          end
          local ok_hide_found = true
          if hs.hide_if_found and self:is_found(hs.hide_if_found) then
            ok_hide_found = false
          end
          if ok_req and ok_once and ok_show_found and ok_hide_found then
            out[#out + 1] = hs
          end
        end
      end
    end
    add_list(sc.hotspots)
    if type(sc.pages) == "table" and type(sc.pages.items) == "table" then
      local p = self:current_page()
      local pg = sc.pages.items[p]
      if pg and type(pg.hotspots) == "table" then
        add_list(pg.hotspots)
      end
    end
    return out
  end

  function mp:play_sound(spec, inst)
    if type(spec) ~= "table" then return false end
    local id = spec.id or spec.sound_id or spec.path
    if not id then return false end
    self.last_played_sounds[#self.last_played_sounds + 1] = id
    local snd = get_sound()
    if not snd then return false end
    if spec.path and not self.loaded_sounds[id] and type(snd.load) == "function" then
      local bd = (self.active_scene and self.active_scene._base_dir) or self.base_dir or (inst and inst.pack_dir)
      local resolved = M.resolve_asset_path(spec.path, bd)
      local ok, loaded = pcall(snd.load, id, resolved)
      if ok and loaded then
        self.loaded_sounds[id] = true
      end
    end
    if type(snd.play) ~= "function" then return false end
    if type(snd.available) == "function" then
      local ok_a, avail = pcall(snd.available)
      if ok_a and avail == false then return false end
    end
    local ok, res = pcall(snd.play, id, {
      volume = tonumber(spec.volume) or 1.0,
      fade = tonumber(spec.fade) or 0.0,
      loop = (spec.loop == true),
      channel = spec.channel or "sfx",
    })
    return ok and (res == true or res == nil)
  end

  local function speak_lines(inst, lines, default_who)
    if not inst or type(lines) ~= "table" or #lines == 0 then return false end
    if type(inst._play_lines) == "function" then
      return inst._play_lines(lines, default_who or inst.player_id)
    end
    if inst.dialog and type(inst.dialog.say) == "function" then
      local first = lines[1]
      if type(first) == "table" then
        return inst:say(first.who or first.speaker or default_who or inst.player_id, first.text or "")
      end
      return inst:say(default_who or inst.player_id, tostring(first or ""))
    end
    return false
  end

  local function run_event(inst, event_id)
    if not inst or not event_id then return false end
    local evs = inst.events_data and inst.events_data.events
    local ev = evs and evs[event_id]
    if ev then
      -- Pure-data puzzle event (no cutscene steps): apply effects & speak lines above the modal.
      if type(ev.steps) ~= "table" or #ev.steps == 0 then
        if ev.requires and not state_mod.check_requires(inst, ev.requires) then
          return false, "requires_not_met"
        end
        state_mod.apply_effects(inst, ev)
        if type(ev.lines) == "table" and #ev.lines > 0 then
          speak_lines(inst, ev.lines, inst.player_id)
        end
        return true, event_id
      end
    end
    if type(inst.play_event) == "function" then
      return inst:play_event(event_id)
    end
    if type(mp._on_event) == "function" then
      return mp._on_event(inst, event_id)
    end
    return false, "missing_event:" .. tostring(event_id)
  end

  function mp:execute_actions(actions, inst, hs)
    if type(actions) ~= "table" then return end
    for _, act in ipairs(actions) do
      if type(act) == "table" then
        local t = tostring(act.type or act.action or ""):lower()
        if t == "conditional" then
          local ok = (not act.requires) or (inst and state_mod.check_requires(inst, act.requires))
          if ok and act.requires_found then ok = self:is_found(act.requires_found) end
          if ok and act.hide_if_found then ok = not self:is_found(act.hide_if_found) end
          if ok then
            self:execute_actions(act.then_actions, inst, hs)
          else
            self:execute_actions(act.else_actions, inst, hs)
          end
        elseif t == "say" then
          if type(act.lines) == "table" then
            speak_lines(inst, act.lines, act.who or act.speaker or (inst and inst.player_id))
          elseif act.text and inst then
            speak_lines(inst, { { who = act.who or act.speaker or inst.player_id, text = act.text } }, inst.player_id)
          end
        elseif t == "narrate" then
          if type(act.lines) == "table" then
            speak_lines(inst, act.lines, "narration")
          elseif act.text and inst then
            speak_lines(inst, { { who = "narration", text = act.text } }, "narration")
          end
        elseif t == "set_flag" then
          if inst and act.flag then state_mod.set_flag(inst, act.flag, act.value ~= false) end
          if inst and act.set_flags then state_mod.apply_effects(inst, { set_flags = act.set_flags }) end
        elseif t == "clear_flag" then
          if inst and act.flag then state_mod.set_flag(inst, act.flag, false) end
          if inst and act.clear_flags then state_mod.apply_effects(inst, { clear_flags = act.clear_flags }) end
        elseif t == "give_item" then
          if inst and act.item then state_mod.give_item(inst, act.item) end
          if inst and act.give_items then state_mod.apply_effects(inst, { give_items = act.give_items }) end
        elseif t == "take_item" then
          if inst and act.item then state_mod.take_item(inst, act.item) end
          if inst and act.take_items then state_mod.apply_effects(inst, { take_items = act.take_items }) end
        elseif t == "mark_found" then
          self:mark_found(act.key or (hs and hs.id), act.value ~= false)
        elseif t == "event" or t == "puzzle_event" then
          run_event(inst, act.event_id or act.id)
        elseif t == "expression_cut" then
          if inst and type(inst.trigger_expression_cut) == "function" then
            inst:trigger_expression_cut(act.cut_id or act.id, { who = act.who, source = self.scene and self.scene.id or "modal_play" })
          end
        elseif t == "act" then
          if inst and type(inst.act) == "function" then
            inst:act(act.who or act.actor or inst.player_id, act.clip or act.clip_id or act.motion, act)
          end
        elseif t == "sound" or t == "play_sound" then
          self:play_sound(act, inst)
        elseif t == "page" or t == "change_page" then
          if act.page ~= nil then
            self:set_page(act.page)
          elseif act.delta ~= nil then
            self:set_page(self:current_page() + act.delta)
          end
        elseif t == "close" then
          self:close("action", inst)
        end
      end
    end
  end

  function mp:trigger_hotspot(hs_id, inst)
    if not self:is_open() then return false, "not_open" end
    local list = self:active_hotspots(inst)
    local found = nil
    for _, hs in ipairs(list) do
      if hs.id == hs_id then found = hs; break end
    end
    if not found then return false, "hotspot_not_available:" .. tostring(hs_id) end
    local dur = (type(found.visual) == "table" and tonumber(found.visual.highlight_duration)) or M.DEFAULT_HIGHLIGHT_S
    if dur > 0 then
      self.highlights[found.id] = dur
    end
    if found.once_key then
      self:mark_found(found.once_key, true)
    end
    if inst then
      state_mod.apply_effects(inst, found)
    end
    if type(found.sound) == "table" then
      self:play_sound(found.sound, inst)
    end
    if type(found.actions) == "table" then
      self:execute_actions(found.actions, inst, found)
    else
      if found.event_id then run_event(inst, found.event_id) end
      if type(found.lines) == "table" then speak_lines(inst, found.lines, inst and inst.player_id) end
    end
    return true, found.id
  end

  function mp:update(dt)
    local d = tonumber(dt) or 0
    if d <= 0 then return end
    self.clock = (self.clock or 0) + d
    for id, rem in pairs(self.highlights) do
      local nxt = rem - d
      if nxt <= 0 then
        self.highlights[id] = nil
      else
        self.highlights[id] = nxt
      end
    end
  end

  function mp:hit_test(x, y, W, H, inst)
    if not self:is_open() then return { kind = "none" } end
    local sc = self.active_scene
    local w = tonumber(W) or self._last_W or 1280
    local h = tonumber(H) or self._last_H or 720
    local px, py, pw, ph = panel_rect(sc, w, h)
    if x < px or x > px + pw or y < py or y > py + ph then
      return { kind = "outside" }
    end
    local lx, ly = x - px, y - py
    if point_in_rect(lx, ly, close_button_rect(sc, pw)) then
      return { kind = "close" }
    end
    local pcount = self:page_count()
    if pcount > 1 then
      local prev_r, next_r = page_arrow_rects(sc, pw, ph)
      local cur = self:current_page()
      if cur > 1 and point_in_rect(lx, ly, prev_r) then
        return { kind = "prev" }
      end
      if cur < pcount and point_in_rect(lx, ly, next_r) then
        return { kind = "next" }
      end
    end
    local list = self:active_hotspots(inst)
    -- Check top-most (last declared) first
    for i = #list, 1, -1 do
      local hs = list[i]
      if point_in_rect(lx, ly, hs.rect) then
        return { kind = "hotspot", hotspot = hs }
      end
    end
    return { kind = "panel" }
  end

  function mp:build_hotspot_menu(hs, inst)
    if type(hs) ~= "table" then return {} end
    if type(hs.menu) == "table" and #hs.menu > 0 then
      local filtered = state_mod.filter_menu_items(inst, hs.menu)
      if #filtered > 0 then
        return filtered
      end
    end
    local sc = self.active_scene
    local look_label = hs.look_label or (sc and sc.default_look_label) or self.default_look_label
    local primary_label = hs.action_label or hs.primary_label or (sc and sc.default_action_label) or self.default_action_label
    return {
      { label = look_label, action = "look" },
      { label = primary_label, action = "primary" },
    }
  end

  function mp:execute_menu_item(item, hs, inst)
    if type(item) ~= "table" or type(hs) ~= "table" then return false, "invalid_menu_item" end
    if type(item.actions) == "table" then
      self:execute_actions(item.actions, inst, hs)
      return true, "modal_menu_actions:" .. tostring(hs.id)
    end
    local action = tostring(item.action or ""):lower()
    if action == "primary" or action == "trigger" or action == "use" or action == "open" or action == "play" then
      return self:trigger_hotspot(hs.id, inst)
    elseif action == "look" then
      local who = item.who or item.speaker or (inst and inst.player_id)
      if type(item.lines) == "table" and #item.lines > 0 then
        speak_lines(inst, item.lines, who)
      elseif type(item.text) == "string" and item.text ~= "" then
        speak_lines(inst, { { who = who, text = item.text } }, who)
      elseif type(hs.look) == "table" and #hs.look > 0 then
        speak_lines(inst, hs.look, who)
      elseif type(hs.look) == "string" and hs.look ~= "" then
        speak_lines(inst, { { who = who, text = hs.look } }, who)
      elseif type(hs.look_text) == "string" and hs.look_text ~= "" then
        speak_lines(inst, { { who = who, text = hs.look_text } }, who)
      else
        local sc = self.active_scene
        local fallback = (sc and sc.default_look_text) or self.default_look_text
        if type(fallback) == "string" and fallback ~= "" then
          speak_lines(inst, { { who = who, text = fallback } }, who)
        end
      end
      return true, "modal_menu_look:" .. tostring(hs.id)
    elseif action == "say" then
      local who = item.who or item.speaker or (inst and inst.player_id)
      if type(item.lines) == "table" then
        speak_lines(inst, item.lines, who)
      elseif item.text then
        speak_lines(inst, { { who = who, text = item.text } }, who)
      end
      return true, "modal_menu_say:" .. tostring(hs.id)
    elseif action == "event" or action == "puzzle_event" then
      return run_event(inst, item.event_id or item.id)
    elseif action ~= "" then
      local act_copy = deep_copy(item)
      act_copy.type = action
      self:execute_actions({ act_copy }, inst, hs)
      return true, "modal_menu_action:" .. action
    end
    return false, "unknown_modal_menu_action"
  end

  function mp:open_hotspot_menu(x, y, hs, inst)
    if not self:is_open() or type(hs) ~= "table" then return false, "not_open" end
    if not (inst and inst.menu and type(inst.menu.open) == "function") then
      return false, "no_menu_system"
    end
    local items = self:build_hotspot_menu(hs, inst)
    if type(items) ~= "table" or #items == 0 then
      return false, "no_menu"
    end
    self.hover_hotspot = nil
    self.hover_label = nil
    self.hover_control = nil
    local W = tonumber(self._last_W) or (inst.room and inst.room.width) or 1280
    local H = tonumber(self._last_H) or (inst.room and inst.room.height) or 720
    local title = tostring(hs.menu_title or hs.label or hs.id or "")
    inst.menu:open({
      x = x,
      y = y,
      title = title,
      target = { kind = "modal_hotspot", id = hs.id, hotspot = hs },
      inst = inst,
      items = items,
      screen_w = W,
      screen_h = H,
      on_select = function(selected_item)
        self:execute_menu_item(selected_item, hs, inst)
      end,
      on_close = function()
        if inst and type(inst.update_hover_cursor) == "function" then
          inst:update_hover_cursor()
        end
      end,
    })
    if inst.hover_pos and type(inst.menu.on_mouse_move) == "function" then
      inst.menu:on_mouse_move(inst.hover_pos.x, inst.hover_pos.y, inst.hover_inside)
    end
    if type(inst.update_hover_cursor) == "function" then
      inst:update_hover_cursor()
    end
    return true, "modal_menu_open:" .. tostring(hs.id)
  end

  function mp:on_mouse_move(x, y, inside, inst)
    if not self:is_open() then return false end
    if inst and inst.menu and type(inst.menu.is_open) == "function" and inst.menu:is_open() then
      return false
    end
    local prev_hov = self.hover_hotspot
    local prev_ctrl = self.hover_control
    if inside == false then
      self.hover_hotspot = nil
      self.hover_label = nil
      self.hover_control = nil
      self.mouse_x = nil
      self.mouse_y = nil
    else
      self.mouse_x = x
      self.mouse_y = y
      local hit = self:hit_test(x, y, self._last_W, self._last_H, inst)
      if hit.kind == "hotspot" and hit.hotspot then
        self.hover_hotspot = hit.hotspot.id
        self.hover_label = hit.hotspot.label
        self.hover_control = nil
      elseif hit.kind == "close" or hit.kind == "prev" or hit.kind == "next" then
        self.hover_hotspot = nil
        self.hover_label = nil
        self.hover_control = hit.kind
      else
        self.hover_hotspot = nil
        self.hover_label = nil
        self.hover_control = nil
      end
    end
    if self.hover_hotspot ~= prev_hov or self.hover_control ~= prev_ctrl then
      local cur = (self.hover_hotspot or self.hover_control) and "pointer" or "default"
      if inst and type(inst.update_hover_cursor) == "function" then
        inst:update_hover_cursor()
      elseif pyro and pyro.game and type(pyro.game.set_cursor) == "function" then
        pcall(pyro.game.set_cursor, cur)
      end
    end
    return true, "modal_play_hover"
  end

  function mp:on_mouse(x, y, button, pressed, inst)
    if not self:is_open() then return false end
    if inst and inst.menu and type(inst.menu.is_open) == "function" and inst.menu:is_open() then
      return false
    end
    if not pressed then return true, "modal_play_release" end
    local btn = tostring(button or "left"):lower()
    -- If dialog is currently open above the modal, let left click advance dialog first; block right click.
    if inst and inst.dialog and inst.dialog.active then
      if btn == "right" then
        return true, "modal_play_dialog_block"
      end
      if not (inst.dialog.active_choices and #inst.dialog.active_choices > 0) then
        inst.dialog:advance()
        return true, "modal_play_dialog_advance"
      end
      return true, "modal_play_choice_block"
    end
    local hit = self:hit_test(x, y, self._last_W, self._last_H, inst)
    if btn == "right" then
      if hit.kind == "hotspot" and hit.hotspot then
        local ok, reason = self:open_hotspot_menu(x, y, hit.hotspot, inst)
        if ok then return true, reason end
      end
      return true, "modal_play_right_noop"
    end
    if hit.kind == "outside" then
      self:close("click_outside", inst)
      return true, "modal_play_close_outside"
    elseif hit.kind == "close" then
      self:close("close_button", inst)
      return true, "modal_play_close_button"
    elseif hit.kind == "prev" then
      self:set_page(self:current_page() - 1)
      return true, "modal_play_prev_page"
    elseif hit.kind == "next" then
      self:set_page(self:current_page() + 1)
      return true, "modal_play_next_page"
    elseif hit.kind == "hotspot" and hit.hotspot then
      self:trigger_hotspot(hit.hotspot.id, inst)
      return true, "modal_play_hotspot:" .. tostring(hit.hotspot.id)
    end
    return true, "modal_play_block"
  end

  function mp:on_key(key, _mods, pressed, inst)
    if not self:is_open() then return false end
    if inst and inst.menu and type(inst.menu.is_open) == "function" and inst.menu:is_open() then
      return false
    end
    if not pressed then return true, "modal_play_key_up" end
    local k = tostring(key or ""):lower()
    if k == "escape" or k == "esc" then
      self:close("escape", inst)
      return true, "modal_play_close_escape"
    end
    if k == "f8" or k == "h" then
      self.show_debug_hits = not self.show_debug_hits
      return true, "modal_play_debug_hits:" .. tostring(self.show_debug_hits)
    end
    if inst and inst.dialog and inst.dialog.active and (k == "space" or k == "enter" or k == "return") then
      inst.dialog:advance()
      return true, "modal_play_dialog_advance"
    end
    if k == "left" or k == "a" then
      if self:page_count() > 1 then self:set_page(self:current_page() - 1) end
      return true, "modal_play_prev_page"
    elseif k == "right" or k == "d" then
      if self:page_count() > 1 then self:set_page(self:current_page() + 1) end
      return true, "modal_play_next_page"
    end
    return true, "modal_play_key_block"
  end

  function mp:layout(W, H)
    local sc = self.active_scene
    if not sc then return nil end
    local px, py, pw, ph = panel_rect(sc, W, H)
    local cr = close_button_rect(sc, pw)
    local prev_r, next_r = page_arrow_rects(sc, pw, ph)
    return {
      panel = { x = px, y = py, w = pw, h = ph },
      close = { x = px + cr.x, y = py + cr.y, w = cr.w, h = cr.h },
      prev = prev_r and { x = px + prev_r.x, y = py + prev_r.y, w = prev_r.w, h = prev_r.h } or nil,
      next = next_r and { x = px + next_r.x, y = py + next_r.y, w = next_r.w, h = next_r.h } or nil,
    }
  end

  function mp:draw(g, W, H, inst, load_img)
    if not self:is_open() or not g then return end
    local sc = self.active_scene
    local w = tonumber(W) or 1280
    local h = tonumber(H) or 720
    self._last_W = w
    self._last_H = h
    local th = theme_mod.get(inst)

    -- Replaceable custom presenter (instance field, opts, or inst.presenter.modal_play)
    local custom = self.presenter or (inst and inst.presenter and inst.presenter.modal_play)
    if type(custom) == "function" then
      custom(self, g, w, h, inst, load_img, th)
      return
    elseif type(custom) == "table" and type(custom.draw) == "function" then
      custom.draw(self, g, w, h, inst, load_img, th)
      return
    end

    local px, py, pw, ph = panel_rect(sc, w, h)
    local panel_bg = sc.panel_color or th.panel
    local border_col = sc.border_color or th.primary
    local text_col = th.text
    local sec_col = th.secondary

    -- 1. Dim overlay across full viewport
    if type(g.fill) == "function" then
      g.fill(0, 0, w, h, theme_mod.with_alpha(th.panel, 0.72))
      g.fill(px - 4, py - 4, pw + 8, ph + 8, border_col)
      g.fill(px, py, pw, ph, panel_bg)
    end

    -- 2. Background picture
    local bg_path = sc.background_resolved or M.resolve_asset_path(sc.background, sc._base_dir or self.base_dir)
    if bg_path and type(load_img) == "function" and type(g.sprite) == "function" then
      local sp, sw, sh = load_img(bg_path)
      if sp and sw and sh and sw > 0 and sh > 0 then
        g.sprite(sp, px, py, { sx = pw / sw, sy = ph / sh })
      end
    end

    -- 3. Optional pages layer (ivory paper, staves, notes, page number, text, arrows)
    if type(sc.pages) == "table" and type(sc.pages.items) == "table" and #sc.pages.items > 0 then
      local pg_cfg = sc.pages
      local pr = pg_cfg.rect or { x = round(pw * 0.25), y = 40, w = round(pw * 0.5), h = round(ph * 0.5) }
      local rx, ry, rw, rh = px + pr.x, py + pr.y, pr.w, pr.h
      local paper = pg_cfg.paper_color or "#F4EBD0"
      local ink = pg_cfg.ink_color or "#1F2430"
      if type(g.fill) == "function" then
        g.fill(rx + 6, ry + 6, rw, rh, theme_mod.with_alpha("#000000", 0.35))
        g.fill(rx, ry, rw, rh, paper)
        if type(g.rect) == "function" then
          g.rect(rx, ry, rw, rh, theme_mod.darken(paper, 0.25))
        end
      end
      if pg_cfg.show_staves ~= false then
        draw_staves(g, { x = rx, y = ry, w = rw, h = rh }, ink)
      end
      local cur_idx = self:current_page()
      local cur_pg = sc.pages.items[cur_idx]
      if cur_pg then
        if type(cur_pg.notes) == "table" then
          for _, nt in ipairs(cur_pg.notes) do
            draw_note(g, rx + (nt.x or 0), ry + (nt.y or 0), nt.kind, nt.color or ink)
          end
        end
        if type(cur_pg.text) == "table" and type(g.text) == "function" then
          for _, tx in ipairs(cur_pg.text) do
            local scale = tx.scale or 2
            if tx.outline then
              presentation_mod.draw_outlined_text(g, rx + (tx.x or 0), ry + (tx.y or 0), tx.text or "", tx.color or ink, scale)
            else
              g.text(rx + (tx.x or 0), ry + (tx.y or 0), tx.text or "", tx.color or ink, { scale = scale })
            end
          end
        end
        local pnum = cur_pg.page_number or string.format("%d / %d", cur_idx, #sc.pages.items)
        if type(g.text) == "function" then
          local nw = presentation_mod.text_width(pnum, 1, g)
          g.text(rx + rw - nw - 16, ry + rh - 24, pnum, ink, { scale = 1 })
        end
      end

      -- Prev / Next arrows
      if #sc.pages.items > 1 then
        local prev_r, next_r = page_arrow_rects(sc, pw, ph)
        local function draw_btn(br, lbl, enabled, hovered)
          if not br then return end
          local bx, by = px + br.x, py + br.y
          local bg = not enabled and theme_mod.with_alpha(th.panel, 0.45)
            or (hovered and theme_mod.with_alpha(th.primary, 0.92) or theme_mod.with_alpha(th.panel, 0.88))
          local bd = enabled and (hovered and th.secondary or th.primary) or theme_mod.darken(th.primary, 0.4)
          local fc = enabled and th.text or theme_mod.darken(th.text, 0.4)
          g.fill(bx, by, br.w, br.h, bg)
          if type(g.rect) == "function" then g.rect(bx, by, br.w, br.h, bd) end
          if type(g.text) == "function" then
            local lw = presentation_mod.text_width(lbl, 2, g)
            g.text(bx + round((br.w - lw) * 0.5), by + round((br.h - 24) * 0.5), lbl, fc, { scale = 2 })
          end
        end
        draw_btn(prev_r, sc.prev_label or "<", cur_idx > 1, self.hover_control == "prev")
        draw_btn(next_r, sc.next_label or ">", cur_idx < #sc.pages.items, self.hover_control == "next")
      end
    end

    -- 4. Active hotspots (game-like: NO rectangle outlines in idle or hover!)
    --    idle  = clean artwork (optional very faint occasional glint)
    --    hover = rest of close-up dims slightly, item brightens / soft radial glow
    --    debug = press H or F8 to show hit-area rectangles
    local active_hs = self:active_hotspots(inst)
    local hov_hs = nil
    if self.hover_hotspot then
      for _, hs in ipairs(active_hs) do
        if hs.id == self.hover_hotspot and type(hs.rect) == "table" then
          hov_hs = hs
          break
        end
      end
    end


    for idx, hs in ipairs(active_hs) do
      local r = hs.rect
      if type(r) == "table" then
        local hx, hy, hw, hh = px + r.x, py + r.y, r.w, r.h
        local cx, cy = hx + hw * 0.5, hy + hh * 0.5
        local vis = hs.visual
        local is_hl = (self.highlights[hs.id] ~= nil)
        local is_hov = (self.hover_hotspot == hs.id)
        local glow_col = (type(vis) == "table" and (vis.hover_color or vis.highlight_color)) or th.secondary or "#FFD166"

        if type(vis) == "table" then
          local kind = vis.kind
          if kind == "key" then
            if is_hl then
              draw_soft_radial_glow(g, cx, cy, hw, hh, vis.highlight_color or th.primary, 0.52)
              if type(g.fill) == "function" then
                g.fill(hx, hy, hw, hh, theme_mod.with_alpha(vis.highlight_color or th.primary, 0.36))
              end
            elseif is_hov then
              draw_soft_radial_glow(g, cx, cy, hw, hh, glow_col, 0.32)
            end
          elseif kind == "sprite" then
            local sp_path = vis.icon_resolved or (vis.sprite and M.resolve_asset_path(vis.sprite, sc._base_dir or self.base_dir))
            if sp_path and type(load_img) == "function" and type(g.sprite) == "function" then
              local sp, sw, sh = load_img(sp_path)
              if sp and sw and sh and sw > 0 and sh > 0 then
                local sc_i = tonumber(vis.scale) or math.min(hw / sw, hh / sh)
                local dw, dh = sw * sc_i, sh * sc_i
                local dx = hx + round((hw - dw) * 0.5)
                local dy = (vis.align == "bottom") and (hy + hh - round(dh)) or (hy + round((hh - dh) * 0.5))
                if is_hov or is_hl then
                  draw_soft_radial_glow(g, dx + dw * 0.5, dy + dh * 0.5, dw, dh, glow_col, is_hl and 0.40 or 0.26)
                end
                local sp_opts = { sx = sc_i, sy = sc_i }
                if is_hl then
                  sp_opts.gain = 1.45
                elseif is_hov then
                  sp_opts.gain = 1.28
                end
                g.sprite(sp, dx, dy, sp_opts)
              end
            end
            if not is_hov and not is_hl and sc.idle_glint ~= false then
              draw_idle_glint(g, cx, hy + hh * 0.35, self.clock or 0, idx, glow_col)
            end
          elseif kind == "item" or kind == "paper_flap" then
            local bg_c = vis.color or theme_mod.with_alpha(th.panel, 0.85)
            g.fill(hx, hy, hw, hh, is_hov and theme_mod.mix_hex(bg_c, th.primary, 0.24) or bg_c)
            if is_hov or is_hl then
              draw_soft_radial_glow(g, cx, cy, hw, hh, glow_col, is_hl and 0.36 or 0.22)
            end
            if vis.icon_resolved and type(load_img) == "function" and type(g.sprite) == "function" then
              local sp, sw, sh = load_img(vis.icon_resolved)
              if sp and sw and sh and sw > 0 and sh > 0 then
                local sc_i = math.min((hw - 12) / sw, (hh - 12) / sh)
                local dw, dh = sw * sc_i, sh * sc_i
                g.sprite(sp, hx + round((hw - dw) * 0.5), hy + round((hh - dh) * 0.5), {
                  sx = sc_i,
                  sy = sc_i,
                  gain = is_hl and 1.45 or (is_hov and 1.28 or 1.0),
                })
              end
            end
            if vis.text and type(g.text) == "function" then
              local tw = presentation_mod.text_width(vis.text, 1, g)
              presentation_mod.draw_outlined_text(g, hx + round((hw - tw) * 0.5), hy + round((hh - 16) * 0.5), vis.text, th.text, 1)
            end
          else
            if is_hl then
              draw_soft_radial_glow(g, cx, cy, hw, hh, vis.highlight_color or th.primary, 0.44)
            elseif is_hov then
              draw_soft_radial_glow(g, cx, cy, hw, hh, glow_col, 0.30)
            elseif sc.idle_glint ~= false then
              draw_idle_glint(g, cx, cy, self.clock or 0, idx, glow_col)
            end
          end
        else
          if is_hl then
            draw_soft_radial_glow(g, cx, cy, hw, hh, th.primary, 0.42)
          elseif is_hov then
            draw_soft_radial_glow(g, cx, cy, hw, hh, glow_col, 0.28)
          elseif sc.idle_glint ~= false then
            draw_idle_glint(g, cx, cy, self.clock or 0, idx, glow_col)
          end
        end

        -- Debug hit-area overlay (toggled with H or F8)
        if self.show_debug_hits and type(g.rect) == "function" then
          g.rect(hx, hy, hw, hh, is_hov and "#FFD166" or "#00F5D4")
          if type(g.text) == "function" then
            g.text(hx + 3, hy + 3, tostring(hs.id), is_hov and "#FFD166" or "#00F5D4", { scale = 1 })
          end
        end
      end
    end

    -- 5. Close button
    local cr = close_button_rect(sc, pw)
    local cx, cy = px + cr.x, py + cr.y
    local close_hov = (self.hover_control == "close")
    g.fill(cx, cy, cr.w, cr.h, close_hov and theme_mod.with_alpha(th.primary, 0.95) or theme_mod.with_alpha(th.panel, 0.9))
    if type(g.rect) == "function" then
      g.rect(cx, cy, cr.w, cr.h, close_hov and sec_col or border_col)
    end
    if type(g.text) == "function" then
      local clbl = sc.close_label or "X"
      local cw = presentation_mod.text_width(clbl, 2, g)
      g.text(cx + round((cr.w - cw) * 0.5), cy + round((cr.h - 24) * 0.5), clbl, text_col, { scale = 2 })
    end

    -- 6. Short hover name label near the cursor (clamped inside panel bounds)
    if self.hover_label and self.hover_label ~= "" and type(g.text) == "function" then
      local tw = presentation_mod.text_width(self.hover_label, 1, g)
      local lx, ly
      if self.mouse_x and self.mouse_y then
        lx = clamp(round(self.mouse_x + 14), px + 10, px + pw - tw - 14)
        ly = clamp(round(self.mouse_y - 26), py + 10, py + ph - 28)
      else
        lx = px + round((pw - tw) * 0.5)
        ly = py + ph - 28
      end
      g.fill(lx - 8, ly - 4, tw + 16, 22, theme_mod.with_alpha(th.panel, 0.86))
      presentation_mod.draw_outlined_text(g, lx, ly, self.hover_label, text_col, 1)
    end

    -- 7. Outer border frame
    if type(g.rect) == "function" then
      g.rect(px, py, pw, ph, border_col)
    end
  end

  return mp
end

return M
