-- modules/renderer.lua — pyro.game frame renderer for ADM.
-- Draws background -> depth-sorted actors -> hotspot debug outlines -> verb HUD -> dialog box.

local world = require("modules.world")
local presentation_mod = require("modules.presentation")
local state_mod = require("modules.state")
local theme_mod = require("modules.theme")

local M = {}

local VERB_BAR_H = 44
local VERBS = { "WALK", "TALK", "LOOK", "USE" }
M.VERBS = VERBS
M.VERB_BAR_H = VERB_BAR_H

local function to_hex(col, fallback)
  if type(col) == "string" and col:sub(1, 1) == "#" then
    return col
  end
  if type(col) == "number" then
    return string.format("#%06X", math.floor(col) % 0x1000000)
  end
  return fallback or "#FFFFFF"
end

function M.verb_layout(width)
  local w = tonumber(width) or 1280
  if w < 800 then
    return { bar_h = 26, bw = 64, bh = 18, pad_x = 6, pad_y = 4, gap = 4, label_dx = 10, label_dy = 8, title_x = 292, title_dy = 8, compact = true }
  end
  return { bar_h = 44, bw = 110, bh = 28, pad_x = 12, pad_y = 8, gap = 8, label_dx = 18, label_dy = 16, title_x = 500, title_dy = 16, compact = false }
end

function M.verb_at(x, y, width)
  local L = M.verb_layout(width)
  if y < 0 or y >= L.bar_h then return nil end
  for i, v in ipairs(VERBS) do
    local bx = L.pad_x + (i - 1) * (L.bw + L.gap)
    if x >= bx and x < bx + L.bw then
      return v
    end
  end
  return nil
end

local function sort_actors_by_y(a, b)
  return a.y < b.y
end

local BUILTIN_DRAWN_HUD = {
  inventory_drawer = true,
  dock = true,
  modal_play = true,
  pie_menu = true,
  cutscene = true,
  intro_card = true,
  expression_cut = true,
}

function M.capture_snapshot(inst, reuse)
  local snap = reuse or {}
  local room = inst.room
  local room_snap = nil
  if room then
    room_snap = (reuse and reuse._room_buf) or {}
    if reuse then reuse._room_buf = room_snap end
    room_snap.id = room.id
    room_snap.title = room.title
    room_snap.bg = room.bg
    room_snap.width = room.width
    room_snap.height = room.height
    room_snap.hotspots = room.hotspots
    room_snap.obstacles = room.obstacles
    room_snap.walk_area = room.walk_area
    room_snap.scale = room.scale
  end

  local actors = (reuse and reuse._actors_buf) or {}
  local actor_pool = (reuse and reuse._actor_pool) or nil
  if reuse then
    reuse._actors_buf = actors
    if not actor_pool then
      actor_pool = {}
      reuse._actor_pool = actor_pool
    end
  end
  local n_actors = 0
  local room_scale = room and room.scale
  for _, a in pairs(inst.actors or {}) do
    local s = world.depth_scale(a.y, room_scale)
    local _, m, flip_x = a:resolve_motion(a.state, a.dir)
    local l, t, w, h = a:bounds(s, m, flip_x)
    local frame_path = nil
    local anim_path = nil
    local anim_frame = nil
    local fi_raw = a.frame_index or 1
    if m and type(m.apng) == "string" and m.apng ~= "" then
      anim_path = m.apng
      local total = math.max(1, tonumber(m.frames) or 1)
      local fi = math.max(1, math.min(total, fi_raw))
      if type(m.frame_indices) == "table" and m.frame_indices[fi] then
        anim_frame = math.max(0, math.floor(m.frame_indices[fi]) - 1)
      else
        anim_frame = fi - 1
      end
    elseif m and type(m.frame_paths) == "table" and #m.frame_paths > 0 then
      local fi = math.max(1, math.min(#m.frame_paths, fi_raw))
      frame_path = m.frame_paths[fi]
    elseif m and m.path then
      frame_path = m.path
    else
      frame_path = a.sprite
    end
    local foot_contacts = nil
    if m and type(m.foot_contacts) == "table" and #m.foot_contacts > 0 then
      local fc_i = math.max(1, math.min(#m.foot_contacts, fi_raw))
      local fc = m.foot_contacts[fc_i]
      if type(fc) == "table" and #fc > 0 then
        foot_contacts = fc
      end
    end
    n_actors = n_actors + 1
    local entry
    if actor_pool then
      entry = actor_pool[n_actors]
      if not entry then
        entry = {}
        actor_pool[n_actors] = entry
      end
    else
      entry = {}
    end
    entry.id = a.id
    entry.name = a.name
    entry.x = a.x
    entry.y = a.y
    entry.state = a.state
    entry.dir = a.dir
    entry.active_clip = a.active_clip
    entry.frame_index = fi_raw
    entry.flip_x = (flip_x == true)
    entry.scale = s
    entry.left = l
    entry.top = t
    entry.w = w
    entry.h = h
    entry.shadow = a.shadow
    entry.foot_contacts = foot_contacts
    entry.frame_path = frame_path
    entry.apng = anim_path
    entry.apng_frame = anim_frame
    entry.color = a.color
    actors[n_actors] = entry
  end
  for i = #actors, n_actors + 1, -1 do
    actors[i] = nil
  end
  if n_actors > 1 then
    table.sort(actors, sort_actors_by_y)
  end

  local pl = inst.player and inst:player()
  local player_snap = nil
  if pl then
    player_snap = (reuse and reuse._player_buf) or {}
    if reuse then reuse._player_buf = player_snap end
    player_snap.x = pl.x
    player_snap.y = pl.y
    player_snap.state = pl.state
    player_snap.dir = pl.dir
    player_snap.active_clip = pl.active_clip
    player_snap.frame_index = pl.frame_index or 1
    player_snap.flip_x = (pl.active_flip_x == true)
  end

  local waypoints = nil
  local act = pl and pl.queue and pl.queue.active and pl.queue.active[1]
  if act and act.waypoints and #act.waypoints > 0 then
    waypoints = (reuse and reuse._waypoints_buf) or {}
    if reuse then reuse._waypoints_buf = waypoints end
    local nw = #act.waypoints
    for i = 1, nw do
      local wp = act.waypoints[i]
      local wpe = waypoints[i]
      if not wpe then
        wpe = {}
        waypoints[i] = wpe
      end
      wpe.x = wp.x
      wpe.y = wp.y
    end
    for i = #waypoints, nw + 1, -1 do
      waypoints[i] = nil
    end
  end

  local dialog_snap = nil
  if inst.dialog and inst.dialog.active then
    local cl = inst.dialog.current_line
    local ac = inst.dialog.active_choices
    if cl or (ac and #ac > 0) then
      dialog_snap = (reuse and reuse._dialog_buf) or {}
      if reuse then reuse._dialog_buf = dialog_snap end
      local cl_snap = nil
      if cl then
        cl_snap = (reuse and reuse._line_buf) or {}
        if reuse then reuse._line_buf = cl_snap end
        cl_snap.speaker = cl.speaker
        cl_snap.speaker_name = cl.speaker_name
        cl_snap.text = cl.text
        cl_snap.style = cl.style
        cl_snap.color = cl.color
        cl_snap.is_narration = cl.is_narration
        local cn = cl.narration
        if cn then
          local nar_snap = (reuse and reuse._nar_buf) or {}
          if reuse then reuse._nar_buf = nar_snap end
          nar_snap.pages = cn.pages
          nar_snap.page_index = cn.page_index
          nar_snap.revealed_chars = cn.revealed_chars
          nar_snap.page_complete = cn.page_complete
          nar_snap.scale = cn.scale
          nar_snap.line_h = cn.line_h
          nar_snap.color = cn.color
          nar_snap.bg_color = cn.bg_color
          nar_snap.width = cn.width
          nar_snap.text = cn.text
          cl_snap.narration = nar_snap
        else
          cl_snap.narration = nil
        end
      end
      dialog_snap.current_line = cl_snap
      dialog_snap.active_choices = ac
      dialog_snap.hovered_choice = inst.dialog.hovered_choice
      dialog_snap.choice_anchor = inst.dialog.choice_anchor
    end
  end

  local ambient_snap = nil
  local al = inst.autonomy and inst.autonomy.ambient_lines
  if type(al) == "table" and #al > 0 then
    ambient_snap = (reuse and reuse._ambient_buf) or {}
    if reuse then reuse._ambient_buf = ambient_snap end
    local na = #al
    for i = 1, na do
      local ln = al[i]
      local ae = ambient_snap[i]
      if not ae then
        ae = {}
        ambient_snap[i] = ae
      end
      ae.actor_id = ln.actor_id
      ae.speaker = ln.speaker
      ae.color = ln.color
      ae.text = ln.text
    end
    for i = #ambient_snap, na + 1, -1 do
      ambient_snap[i] = nil
    end
  end

  snap.tick = inst.loop and inst.loop.tick or 0
  snap.room = room_snap
  snap.room_cleared = inst.flags and inst.flags.room_cleared or false
  snap.verb = inst.verb
  snap.actors = actors
  snap.player = player_snap
  snap.waypoints = waypoints
  snap.dialog = dialog_snap
  snap.ambient_lines = ambient_snap
  return snap
end

local function round_int(v)
  return math.floor(v + 0.5)
end

local _layer_col_cache = {}
local _layer_col_count = 0

local function cached_layer_col(col, a_byte)
  local sub = _layer_col_cache[col]
  if sub then
    local c = sub[a_byte]
    if c then return c end
  end
  local s = string.format("%s%02x", col, a_byte)
  if _layer_col_count > 128 then
    _layer_col_cache = {}
    _layer_col_count = 0
    sub = nil
  end
  if not sub then
    sub = {}
    _layer_col_cache[col] = sub
  end
  sub[a_byte] = s
  _layer_col_count = _layer_col_count + 1
  return s
end

local function draw_layered_ellipse(g, cx, cy, rx, ry, alpha, col, layers, scale_step)
  if rx <= 0 or ry <= 0 or alpha <= 0 then return 0 end
  local per = 1 - (1 - alpha) ^ (1 / layers)
  local a_byte = math.floor(per * 255 + 0.5)
  if a_byte <= 0 then return 0 end
  local layer_col = cached_layer_col(col, a_byte)
  local calls = 0
  for i = 0, layers - 1 do
    local k = 1 - i * scale_step
    local lrx, lry = round_int(rx * k), round_int(ry * k)
    if lrx > 0 and lry > 0 then
      local run_hw = 0
      local run_y0 = 0
      local inv_lry2 = 1 / (lry * lry)
      for dy = -lry, lry do
        local hw = math.floor(lrx * math.sqrt(math.max(0, 1 - (dy * dy) * inv_lry2)) + 0.5)
        if hw ~= run_hw then
          if run_hw > 0 then
            g.fill(cx - run_hw, cy + run_y0, run_hw * 2, dy - run_y0, layer_col)
            calls = calls + 1
          end
          run_hw = hw
          run_y0 = dy
        end
      end
      if run_hw > 0 then
        g.fill(cx - run_hw, cy + run_y0, run_hw * 2, lry - run_y0 + 1, layer_col)
        calls = calls + 1
      end
    end
  end
  return calls
end

--- Compute the exact shadow ellipses (ambient + per-sole contact shadows) for an actor.
--- Returns { ambient = { cx, cy, rx, ry, alpha, layers, step } | nil,
---           contacts = { { cx, cy, rx, ry, alpha, layers, step }, ... },
---           color = "#RRGGBB" }.
function M.compute_shadow_shapes(x, y, s, cfg, foot_contacts, flip_x)
  local sc = (type(cfg) == "table") and cfg or {}
  local base_rx = sc.rx or 56
  local base_ry = sc.ry or 12
  local base_alpha = math.max(0, math.min(1, sc.alpha or 0.35))
  local col = to_hex(sc.color, "#000000"):sub(1, 7)

  local amb_scale = sc.ambient_scale or 0.62
  local amb_alpha = sc.ambient_alpha
  if amb_alpha == nil then amb_alpha = base_alpha * 0.48 end
  amb_alpha = math.max(0, math.min(1, amb_alpha))

  local contact_alpha = sc.contact_alpha
  if contact_alpha == nil then contact_alpha = math.min(0.68, base_alpha * 1.48) end
  contact_alpha = math.max(0, math.min(1, contact_alpha))

  local contact_rx_scale = sc.contact_rx_scale or 0.54
  local contact_ry_scale = sc.contact_ry_scale or 0.28

  local contacts = {}
  local sum_x, sum_y = 0, 0
  if type(foot_contacts) == "table" and #foot_contacts > 0 then
    for i = 1, #foot_contacts do
      local pt = foot_contacts[i]
      if type(pt) == "table" and pt[1] and pt[2] then
        local dx = pt[1]
        if flip_x then dx = -dx end
        local dy = pt[2]
        local fw = pt[3] or 16
        local cx = round_int(x + dx * s)
        local cy = round_int(y + dy * s)
        local crx = math.max(3, round_int(fw * contact_rx_scale * s))
        local cry = math.max(2, round_int(math.max(2.5, base_ry * contact_ry_scale) * s))
        contacts[#contacts + 1] = {
          cx = cx, cy = cy, rx = crx, ry = cry,
          alpha = contact_alpha, layers = 2, step = 0.36,
        }
        sum_x = sum_x + (x + dx * s)
        sum_y = sum_y + (y + dy * s)
      end
    end
  end

  local amb_cx, amb_cy
  if #contacts > 0 then
    amb_cx = round_int(sum_x / #contacts)
    amb_cy = round_int(sum_y / #contacts)
  else
    -- Fallback when motion has no baked foot_contacts: single contact shadow at anchor.
    amb_cx = round_int(x)
    amb_cy = round_int(y)
    local crx = math.max(4, round_int(base_rx * amb_scale * 0.58 * s))
    local cry = math.max(2, round_int(math.max(2.5, base_ry * contact_ry_scale) * s))
    contacts[1] = {
      cx = amb_cx, cy = amb_cy, rx = crx, ry = cry,
      alpha = contact_alpha, layers = 2, step = 0.36,
    }
  end

  local arx = round_int(base_rx * amb_scale * s)
  local ary = round_int(base_ry * amb_scale * s)
  local ambient = nil
  if arx > 0 and ary > 0 and amb_alpha > 0 then
    ambient = {
      cx = amb_cx, cy = amb_cy, rx = arx, ry = ary,
      alpha = amb_alpha, layers = 2, step = 0.28,
    }
  end
  return { ambient = ambient, contacts = contacts, color = col }
end

function M.draw_shadow(g, x, y, s, cfg, foot_contacts, flip_x)
  local sc = (type(cfg) == "table") and cfg or nil
  local base_rx = (sc and sc.rx) or 56
  local base_ry = (sc and sc.ry) or 12
  local base_alpha = (sc and sc.alpha) or 0.35
  if base_alpha < 0 then base_alpha = 0 elseif base_alpha > 1 then base_alpha = 1 end
  local raw_col = sc and sc.color
  local col = (type(raw_col) == "string" and raw_col:sub(1, 1) == "#") and raw_col:sub(1, 7) or to_hex(raw_col, "#000000"):sub(1, 7)

  local amb_scale = (sc and sc.ambient_scale) or 0.62
  local amb_alpha = sc and sc.ambient_alpha
  if amb_alpha == nil then amb_alpha = base_alpha * 0.48 end
  if amb_alpha < 0 then amb_alpha = 0 elseif amb_alpha > 1 then amb_alpha = 1 end

  local contact_alpha = sc and sc.contact_alpha
  if contact_alpha == nil then
    contact_alpha = base_alpha * 1.48
    if contact_alpha > 0.68 then contact_alpha = 0.68 end
  end
  if contact_alpha < 0 then contact_alpha = 0 elseif contact_alpha > 1 then contact_alpha = 1 end

  local contact_rx_scale = (sc and sc.contact_rx_scale) or 0.54
  local contact_ry_scale = (sc and sc.contact_ry_scale) or 0.28
  local base_cry = math.max(2.5, base_ry * contact_ry_scale) * s
  local cry = math.max(2, round_int(base_cry))

  local calls = 0
  local n_fc = (type(foot_contacts) == "table") and #foot_contacts or 0
  if n_fc > 0 then
    local sum_x, sum_y, valid = 0, 0, 0
    for i = 1, n_fc do
      local pt = foot_contacts[i]
      if type(pt) == "table" and pt[1] and pt[2] then
        local dx = flip_x and -pt[1] or pt[1]
        local dy = pt[2]
        sum_x = sum_x + (x + dx * s)
        sum_y = sum_y + (y + dy * s)
        valid = valid + 1
      end
    end
    local amb_cx, amb_cy
    if valid > 0 then
      amb_cx = round_int(sum_x / valid)
      amb_cy = round_int(sum_y / valid)
    else
      amb_cx = round_int(x)
      amb_cy = round_int(y)
    end
    local arx = round_int(base_rx * amb_scale * s)
    local ary = round_int(base_ry * amb_scale * s)
    if arx > 0 and ary > 0 and amb_alpha > 0 then
      calls = calls + draw_layered_ellipse(g, amb_cx, amb_cy, arx, ary, amb_alpha, col, 2, 0.28)
    end
    if valid > 0 then
      for i = 1, n_fc do
        local pt = foot_contacts[i]
        if type(pt) == "table" and pt[1] and pt[2] then
          local dx = flip_x and -pt[1] or pt[1]
          local dy = pt[2]
          local fw = pt[3] or 16
          local cx = round_int(x + dx * s)
          local cy = round_int(y + dy * s)
          local crx = math.max(3, round_int(fw * contact_rx_scale * s))
          calls = calls + draw_layered_ellipse(g, cx, cy, crx, cry, contact_alpha, col, 2, 0.36)
        end
      end
    else
      local crx = math.max(4, round_int(base_rx * amb_scale * 0.58 * s))
      calls = calls + draw_layered_ellipse(g, amb_cx, amb_cy, crx, cry, contact_alpha, col, 2, 0.36)
    end
  else
    local amb_cx = round_int(x)
    local amb_cy = round_int(y)
    local arx = round_int(base_rx * amb_scale * s)
    local ary = round_int(base_ry * amb_scale * s)
    if arx > 0 and ary > 0 and amb_alpha > 0 then
      calls = calls + draw_layered_ellipse(g, amb_cx, amb_cy, arx, ary, amb_alpha, col, 2, 0.28)
    end
    local crx = math.max(4, round_int(base_rx * amb_scale * 0.58 * s))
    calls = calls + draw_layered_ellipse(g, amb_cx, amb_cy, crx, cry, contact_alpha, col, 2, 0.36)
  end
  return calls
end

local function fill_theme_and_font(out, base_opts, kind, th, font_scale, font_line_h)
  for k in pairs(out) do out[k] = nil end
  if type(base_opts) == "table" then
    for k, v in pairs(base_opts) do out[k] = v end
  end
  if out.scale == nil and font_scale then out.scale = font_scale end
  if out.line_h == nil and font_line_h then out.line_h = font_line_h end
  if kind == "speech" then
    out.bg_color = out.bg_color or theme_mod.with_alpha(th.panel, 0.45)
    out.border_color = out.border_color or th.primary
    out.color = out.color or th.text
    out.outline_color = out.outline_color or "#0B0D14"
  elseif kind == "choices" then
    out.bg = out.bg or theme_mod.with_alpha(th.panel, 0.78)
    out.hover_bg = out.hover_bg or theme_mod.with_alpha(theme_mod.mix_hex(th.panel, th.primary, 0.35), 0.90)
    out.border = out.border or th.primary
    out.hover_border = out.hover_border or th.secondary
    out.text = out.text or th.secondary
    out.hover_text = out.hover_text or th.text
    out.outline_color = out.outline_color or "#0B0D14"
  elseif kind == "narration" then
    out.bg_color = out.bg_color or theme_mod.with_alpha(th.panel, 0.85)
    out.border_color = out.border_color or th.primary
    out.divider_color = out.divider_color or th.secondary
    out.color = out.color or th.text
    out.outline_color = out.outline_color or "#0B0D14"
  end
  return out
end

function M.new(opts)
  opts = opts or {}
  local r = {
    sprite_cache = {},
    sprite_size = {},
    anim_cache = {},
    anim_meta = {},
    show_debug = (opts.show_debug ~= false),
    show_hud = (opts.show_hud ~= false),
    _world_labels = {},
    _draw_opts = {},
    _sprite_opts = {},
    _inv_opts = { x = 12, y = 12 },
    _snap = {},
  }

  local round = round_int
  local draw_shadow = M.draw_shadow

  local function load_img(path)
    if not path or not (pyro and pyro.game and pyro.game.load_sprite) then
      return nil
    end
    local cached = r.sprite_cache[path]
    if cached ~= nil then
      if cached == false then return nil end
      local sz = r.sprite_size[path]
      return cached, sz and sz.w, sz and sz.h
    end
    local ok, sp, sw, sh = pcall(pyro.game.load_sprite, path)
    if ok and sp then
      r.sprite_cache[path] = sp
      r.sprite_size[path] = { w = sw, h = sh }
      return sp, sw, sh
    end
    r.sprite_cache[path] = false
    return nil
  end

  local function load_anim_img(path)
    if not path or not (pyro and pyro.game and pyro.game.load_anim) then
      return nil
    end
    local cached = r.anim_cache[path]
    if cached ~= nil then
      if cached == false then return nil end
      local meta = r.anim_meta[path]
      return cached, meta and meta.w, meta and meta.h, meta and meta.frames, meta and meta.delays
    end
    local ok, h, sw, sh, fc, delays = pcall(pyro.game.load_anim, path)
    if ok and h then
      r.anim_cache[path] = h
      r.anim_meta[path] = { w = sw, h = sh, frames = fc, delays = delays }
      return h, sw, sh, fc, delays
    end
    r.anim_cache[path] = false
    return nil
  end

  function r:preload(path)
    return load_img(path) ~= nil
  end

  function r:preload_anim(path)
    return load_anim_img(path) ~= nil
  end

  function r:clear_sprites()
    local free = pyro and pyro.game and pyro.game.free_sprite
    if free then
      for _, sp in pairs(r.sprite_cache) do
        if sp and sp ~= false then
          pcall(free, sp)
        end
      end
    end
    local free_anim = pyro and pyro.game and (pyro.game.free_anim or pyro.game.free_sprite)
    if free_anim then
      for _, h in pairs(r.anim_cache) do
        if h and h ~= false then
          pcall(free_anim, h)
        end
      end
    end
    r.sprite_cache = {}
    r.sprite_size = {}
    r.anim_cache = {}
    r.anim_meta = {}
  end

  function r:draw_snapshot(snap, inst)
    if not (pyro and pyro.game) or not snap then return end
    local g = pyro.game
    local room = snap.room
    local W = (room and room.width) or 1280
    local H = (room and room.height) or 720

    -- Full-screen character introduction card owns the entire 1280x720 canvas once lead-in ends:
    -- hide world, HUD, dock, version text, and system overlay under it.
    if inst and inst.intro_card and type(inst.intro_card.is_active) == "function" and inst.intro_card:is_active()
      and (type(inst.intro_card.is_fullscreen) ~= "function" or inst.intro_card:is_fullscreen())
      and type(inst.intro_card.draw) == "function" then
      inst.intro_card:draw(g, W, H, inst, load_img)
      return
    end

    local th = theme_mod.get(inst)

    g.clear("#161925")

    -- 1. Background
    if room and room.bg then
      local bg_sp = load_img(room.bg)
      if bg_sp then
        g.sprite(bg_sp, 0, 0)
      else
        g.fill(0, 0, W, H, "#22283B")
      end
    end

    -- 1b. Optional midground layer (e.g., animated doors: above background, below actors)
    -- Suppress menu/cutscene draw calls made inside midground_draw so ADM owns the top layer
    -- and never draws them twice.
    if inst and type(inst.midground_draw) == "function" then
      local menu = inst.menu
      local cs = inst.cutscene
      local prev_menu_defer = menu and menu._adm_defer_draw
      local prev_cs_defer = cs and cs._adm_defer_draw
      if menu then menu._adm_defer_draw = true end
      if cs then cs._adm_defer_draw = true end
      local ok_mid, err_mid = pcall(inst.midground_draw, g, W, H, snap, load_img, load_anim_img)
      if menu then menu._adm_defer_draw = prev_menu_defer end
      if cs then cs._adm_defer_draw = prev_cs_defer end
      if not ok_mid and inst.dbg and type(inst.dbg.warn) == "function" then
        inst.dbg:warn("[midground_draw error] " .. tostring(err_mid))
      end
    end

    -- 2. Walk area + hotspots debug overlay (toggle with F1)
    local world_labels = self._world_labels
    local n_labels = 0
    if self.show_debug and room then
      if room.hotspots then
        for _, hs in ipairs(room.hotspots) do
          if hs.enabled ~= false and hs.rect then
            local rc = hs.rect
            local col = (hs.kind == "door") and "#4EA8DE" or "#52B788"
            g.rect(rc.x, rc.y, rc.w, rc.h, col)
            n_labels = n_labels + 1
            local le = world_labels[n_labels]
            if not le then le = {}; world_labels[n_labels] = le end
            le.x, le.y, le.text, le.color = rc.x + 6, rc.y + 6, hs.label or hs.id, col
          end
        end
      end
      if room.obstacles then
        for _, ob in ipairs(room.obstacles) do
          g.rect(ob.x, ob.y, ob.w, ob.h, "#E76F51")
        end
      end
      if room.walk_area and #room.walk_area >= 3 then
        local poly = room.walk_area
        for i = 1, #poly do
          local p1 = poly[i]
          local p2 = poly[(i % #poly) + 1]
          g.line(p1[1], p1[2], p2[1], p2[2], "#F4A261")
        end
      end
      if snap.player and snap.waypoints and #snap.waypoints > 0 then
        local px, py = snap.player.x, snap.player.y
        for _, wp in ipairs(snap.waypoints) do
          g.line(math.floor(px), math.floor(py), math.floor(wp.x), math.floor(wp.y), "#FFD166")
          px, py = wp.x, wp.y
        end
      end
    end

    -- 3. Depth-sorted actors (from immutable tick snapshot)
    local snap_actors = snap.actors
    local sp_opts = self._sprite_opts
    if snap_actors then
      for i = 1, #snap_actors do
        local a = snap_actors[i]
        if a.shadow then
          draw_shadow(g, a.x, a.y, a.scale, a.shadow, a.foot_contacts, a.flip_x)
        end
        local drawn = false
        if a.apng then
          local ah = load_anim_img(a.apng)
          if ah then
            sp_opts.frame = a.apng_frame or 0
            sp_opts.sx = a.scale
            sp_opts.sy = a.scale
            sp_opts.flip_x = a.flip_x and true or nil
            g.sprite(ah, round(a.left), round(a.top), sp_opts)
            drawn = true
          end
        end
        if not drawn then
          local sp = load_img(a.frame_path)
          if sp then
            sp_opts.frame = nil
            sp_opts.sx = a.scale
            sp_opts.sy = a.scale
            sp_opts.flip_x = a.flip_x and true or nil
            g.sprite(sp, round(a.left), round(a.top), sp_opts)
          else
            g.fill(round(a.left), round(a.top), round(a.w), round(a.h), to_hex(a.color, "#3A86FF"))
          end
        end
        if self.show_hud or self.show_debug then
          local tag = string.format("%s [%s/%s]", a.name, a.state, a.dir)
          n_labels = n_labels + 1
          local le = world_labels[n_labels]
          if not le then le = {}; world_labels[n_labels] = le end
          le.x, le.y, le.text, le.color = round(a.left) - 10, round(a.top) - 22, tag, "#FFFFFF"
        end
      end
    end

    -- World layer ends here. The palette + ordered dither filter applies to the world only,
    -- so every text / HUD drawn below stays crisp.
    if inst and inst._palette and g.palette_apply then
      g.palette_apply()
    end

    -- Game HUD hook (panels, cursor labels, version text)
    if inst and type(inst.hud_draw) == "function" then
      local ok_hud, err_hud = pcall(inst.hud_draw, g, W, H, snap)
      if not ok_hud and inst.dbg and type(inst.dbg.warn) == "function" then
        inst.dbg:warn("[hud_draw error] " .. tostring(err_hud))
      end
    end
    -- Minimal inventory line (top-left, drawn in inst.hud_draw order)
    if inst then
      local inv_opts = self._inv_opts
      inv_opts.y = self.show_hud and (M.verb_layout(W).bar_h + 8) or 12
      state_mod.draw_inventory_hud(inst, g, W, H, inv_opts)
    end

    -- 4. World labels (always drawn above all actors, below UI overlays)
    for i = 1, n_labels do
      local lbl = world_labels[i]
      g.text(lbl.x, lbl.y, lbl.text, lbl.color, { scale = 1 })
    end

    -- 5. Top verb bar HUD
    if self.show_hud then
      local L = M.verb_layout(W)
      g.fill(0, 0, W, L.bar_h, theme_mod.with_alpha(th.panel, 0.94))
      for i, v in ipairs(VERBS) do
        local bx = L.pad_x + (i - 1) * (L.bw + L.gap)
        local active = (snap.verb == v)
        g.fill(bx, L.pad_y, L.bw, L.bh, active and th.primary or "#262B3D")
        local lbl = L.compact and v or (i .. ":" .. v)
        g.text(bx + L.label_dx, L.label_dy, lbl, th.text, { scale = 1 })
      end
      local room_label = room and (room.title .. (snap.room_cleared and " [CLEARED]" or "")) or ""
      g.text(L.title_x, L.title_dy, room_label, th.secondary, { scale = 1 })
    end

    -- Active font metrics from scene declaration (nil when using built-in bitmap font)
    local font_info = inst and inst._font
    local font_scale = (font_info and font_info.active and font_info.scale) or nil
    local font_line_h = (font_info and font_info.active and font_info.line_h) or nil
    local draw_opts_buf = self._draw_opts

    -- 5b. Modal play mini-room (drawn BELOW dialog/narration so dialogue renders above modal)
    local modal_open = inst and inst.modal_play and type(inst.modal_play.is_open) == "function" and inst.modal_play:is_open()
    if modal_open and type(inst.modal_play.draw) == "function" then
      inst.modal_play:draw(g, W, H, inst, load_img)
    end

    -- 6. Dialogue & choices rendering (ADM built-in styles are the standard).
    -- Deprecated compatibility: if a game sets presenter_draw or presenter.say /
    -- presenter.choice, that game-side callback takes precedence and disables ADM's
    -- built-in draw for the corresponding overlay.
    local has_presenter_draw = inst and type(inst.presenter_draw) == "function"
    local has_presenter_say = inst and type(inst.presenter) == "table" and type(inst.presenter.say) == "function"
    local has_presenter_choice = inst and type(inst.presenter) == "table" and type(inst.presenter.choice) == "function"

    if has_presenter_draw then
      if inst._warn_deprecated_presenter_draw then
        inst:_warn_deprecated_presenter_draw()
      end
      inst.presenter_draw(g, W, H, snap)
    elseif snap.dialog then
      local styles = inst and inst.styles
      -- Speech overlay (narration box or box_overhead by default)
      if snap.dialog.current_line and not has_presenter_say then
        local cl = snap.dialog.current_line
        if cl.is_narration and cl.narration then
          local nar_opts = fill_theme_and_font(draw_opts_buf, nil, "narration", th, font_scale, font_line_h)
          nar_opts.scale = math.max(presentation_mod.NARRATION_SCALE, tonumber(nar_opts.scale) or presentation_mod.NARRATION_SCALE)
          presentation_mod.draw_narration(g, W, H, cl.narration, nar_opts)
        else
          local anchor_x, anchor_top_y = W / 2, H / 2
          if cl.speaker and snap.actors then
            for _, a in ipairs(snap.actors) do
              if a.id == cl.speaker then
                anchor_x = a.x
                anchor_top_y = a.top
                break
              end
            end
          end
          local speech_impl = styles and styles.get and styles:get("speech")
          local draw_opts = fill_theme_and_font(draw_opts_buf, (inst and inst._resolved_scene and inst._resolved_scene.speech_opts) or nil, "speech", th, font_scale, font_line_h)
          if speech_impl and type(speech_impl.draw) == "function" then
            speech_impl.draw(g, W, H, {
              speaker = cl.speaker,
              speaker_name = cl.speaker_name,
              text = cl.text,
              color = cl.color,
              anchor_x = anchor_x,
              anchor_top_y = anchor_top_y,
            }, draw_opts)
          else
            presentation_mod.draw_box_overhead(g, W, H, {
              speaker = cl.speaker,
              speaker_name = cl.speaker_name,
              text = cl.text,
              color = cl.color,
              anchor_x = anchor_x,
              anchor_top_y = anchor_top_y,
            }, draw_opts)
          end
        end
      end
      -- Choices overlay (near_speakers by default)
      if snap.dialog.active_choices and #snap.dialog.active_choices > 0 and not has_presenter_choice then
        local choice_impl = styles and styles.get and styles:get("choices")
        local choice_opts = fill_theme_and_font(draw_opts_buf, (inst and inst._resolved_scene and inst._resolved_scene.choices_opts) or nil, "choices", th, font_scale, font_line_h)
        if choice_impl and type(choice_impl.draw) == "function" then
          choice_impl.draw(g, W, H, snap.dialog.active_choices, snap.dialog.choice_anchor, snap.dialog.hovered_choice, choice_opts)
        else
          presentation_mod.draw_near_speakers(g, W, H, snap.dialog.active_choices, snap.dialog.choice_anchor, snap.dialog.hovered_choice, choice_opts)
        end
      end
    elseif snap.ambient_lines and #snap.ambient_lines > 0 then
      local styles = inst and inst.styles
      local speech_impl = styles and styles.get and styles:get("speech")
      local draw_opts = fill_theme_and_font(draw_opts_buf, (inst and inst._resolved_scene and inst._resolved_scene.speech_opts) or nil, "speech", th, font_scale, font_line_h)
      for _, ln in ipairs(snap.ambient_lines) do
        local anchor_x, anchor_top_y = W / 2, H / 2
        if ln.actor_id and snap.actors then
          for _, a in ipairs(snap.actors) do
            if a.id == ln.actor_id then
              anchor_x = a.x
              anchor_top_y = a.top
              break
            end
          end
        end
        local payload = {
          speaker = ln.actor_id,
          speaker_name = ln.speaker,
          text = ln.text,
          color = ln.color,
          anchor_x = anchor_x,
          anchor_top_y = anchor_top_y,
        }
        if speech_impl and type(speech_impl.draw) == "function" then
          speech_impl.draw(g, W, H, payload, draw_opts)
        else
          presentation_mod.draw_box_overhead(g, W, H, payload, draw_opts)
        end
      end
    end

    -- 7. Corner dock icons (fan slides behind [인벤토리]), then Inventory drawer (hidden while modal_play is open)
    if not modal_open then
      if inst and inst.dock and type(inst.dock.draw_icons) == "function" then
        inst.dock:draw_icons(g, W, H, snap, inst)
      end
      if inst and inst.inventory_drawer and type(inst.inventory_drawer.draw) == "function" then
        inst.inventory_drawer:draw(g, W, H, snap, inst, load_img)
      end
    end

    -- 8. Pie / context menu (ADM-owned top layer, above dialog, choices & drawer)
    if inst and inst.menu and type(inst.menu.is_open) == "function" and inst.menu:is_open() and type(inst.menu.draw) == "function" then
      if font_scale then inst.menu.text_scale = font_scale end
      if font_line_h then inst.menu.font_line_h = font_line_h end
      if type(inst.menu.apply_theme) == "function" then inst.menu:apply_theme(th) end
      inst.menu:draw(g, W, H)
    end

    -- 9. Cutscene (ADM-owned topmost game HUD layer, above menu, below system)
    if inst and inst.cutscene and type(inst.cutscene.is_active) == "function" and inst.cutscene:is_active() and type(inst.cutscene.draw) == "function" then
      if font_scale then inst.cutscene.font_scale = font_scale end
      if font_line_h then inst.cutscene.font_line_h = font_line_h end
      inst.cutscene.speech_opts = inst._resolved_scene and inst._resolved_scene.speech_opts
      inst.cutscene.dialogue_style = inst._scene_decl and inst._scene_decl.cutscene_style
      inst.cutscene:draw(g, W, H, load_img)
    end

    -- 9b. Corner dock modals / confirm / toast (above menu & dialogs, below system)
    if inst and inst.dock and type(inst.dock.draw_modals) == "function" then
      inst.dock:draw_modals(g, W, H, snap, inst)
    end

    -- 9c. Character introduction card (topmost game HUD overlay, below system)
    if inst and inst.intro_card and type(inst.intro_card.is_active) == "function" and inst.intro_card:is_active() and type(inst.intro_card.draw) == "function" then
      inst.intro_card:draw(g, W, H, inst, load_img)
    end

    -- 9d. Expression cut manga panel (non-blocking, slides beside dialog on speaker side)
    if inst and inst.expression_cut and type(inst.expression_cut.is_active) == "function" and inst.expression_cut:is_active() and type(inst.expression_cut.draw) == "function" then
      inst.expression_cut:draw(g, W, H, inst, load_img)
    end

    -- 10. Screen fade overlay (room transitions)
    local fade = (inst and tonumber(inst.fade_alpha)) or 0
    if fade > 0 then
      local a = math.max(0, math.min(255, math.floor(fade * 255 + 0.5)))
      if a > 0 then
        g.fill(0, 0, W, H, string.format("#000000%02X", a))
      end
    end

    -- 11. Custom registered HUD layers (excluding built-in ones already drawn above to avoid double draw)
    if inst and inst.layers and type(inst.layers.list) == "function" then
      local hud_layers = inst.layers:list("hud")
      for i = 1, #hud_layers do
        local layer = hud_layers[i]
        if layer.enabled and not BUILTIN_DRAWN_HUD[layer.id] and type(layer.draw) == "function" then
          local ok_l, err_l = pcall(layer.draw, g, W, H, snap, inst, load_img)
          if not ok_l and inst.dbg and type(inst.dbg.warn) == "function" then
            inst.dbg:warn(string.format("[layer:%s draw error] %s", tostring(layer.id), tostring(err_l)))
          end
        end
      end
      -- 12. System overlay layer (above all game HUD, toggleable)
      inst.layers:draw_plane("system", g, W, H, snap, inst, load_img)
    end
  end

  function r:draw(inst)
    return self:draw_snapshot(M.capture_snapshot(inst, self._snap), inst)
  end

  return r
end

return M
