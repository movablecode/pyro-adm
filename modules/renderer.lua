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

function M.capture_snapshot(inst)
  local room = inst.room
  local room_snap = nil
  if room then
    room_snap = {
      id = room.id,
      title = room.title,
      bg = room.bg,
      width = room.width,
      height = room.height,
      hotspots = room.hotspots,
      obstacles = room.obstacles,
      walk_area = room.walk_area,
      scale = room.scale,
    }
  end

  local actors = {}
  for _, a in pairs(inst.actors or {}) do
    local s = world.depth_scale(a.y, room and room.scale)
    local _, m, flip_x = a:resolve_motion(a.state, a.dir)
    local l, t, w, h = a:bounds(s, m, flip_x)
    local frame_path = nil
    local anim_path = nil
    local anim_frame = nil
    if m and type(m.apng) == "string" and m.apng ~= "" then
      anim_path = m.apng
      local total = math.max(1, tonumber(m.frames) or 1)
      local fi = math.max(1, math.min(total, a.frame_index or 1))
      if type(m.frame_indices) == "table" and m.frame_indices[fi] then
        anim_frame = math.max(0, math.floor(m.frame_indices[fi]) - 1)
      else
        anim_frame = fi - 1
      end
    elseif m and type(m.frame_paths) == "table" and #m.frame_paths > 0 then
      local fi = math.max(1, math.min(#m.frame_paths, a.frame_index or 1))
      frame_path = m.frame_paths[fi]
    elseif m and m.path then
      frame_path = m.path
    else
      frame_path = a.sprite
    end
    actors[#actors + 1] = {
      id = a.id,
      name = a.name,
      x = a.x,
      y = a.y,
      state = a.state,
      dir = a.dir,
      active_clip = a.active_clip,
      frame_index = a.frame_index or 1,
      flip_x = (flip_x == true),
      scale = s,
      left = l,
      top = t,
      w = w,
      h = h,
      shadow = a.shadow,
      frame_path = frame_path,
      apng = anim_path,
      apng_frame = anim_frame,
      color = a.color,
    }
  end
  table.sort(actors, function(a, b) return a.y < b.y end)

  local pl = inst.player and inst:player()
  local player_snap = pl and {
    x = pl.x,
    y = pl.y,
    state = pl.state,
    dir = pl.dir,
    active_clip = pl.active_clip,
    frame_index = pl.frame_index or 1,
    flip_x = (pl.active_flip_x == true),
  } or nil

  local waypoints = nil
  local act = pl and pl.queue and pl.queue.active and pl.queue.active[1]
  if act and act.waypoints and #act.waypoints > 0 then
    waypoints = {}
    for i, wp in ipairs(act.waypoints) do
      waypoints[i] = { x = wp.x, y = wp.y }
    end
  end

  local dialog_snap = nil
  if inst.dialog and inst.dialog.active then
    local cl = inst.dialog.current_line
    local ac = inst.dialog.active_choices
    if cl or (ac and #ac > 0) then
      dialog_snap = {
        current_line = cl and {
          speaker = cl.speaker,
          speaker_name = cl.speaker_name,
          text = cl.text,
          style = cl.style,
          color = cl.color,
          is_narration = cl.is_narration,
          narration = cl.narration and {
            pages = cl.narration.pages,
            page_index = cl.narration.page_index,
            revealed_chars = cl.narration.revealed_chars,
            page_complete = cl.narration.page_complete,
            scale = cl.narration.scale,
            line_h = cl.narration.line_h,
            color = cl.narration.color,
            bg_color = cl.narration.bg_color,
            width = cl.narration.width,
            text = cl.narration.text,
          } or nil,
        } or nil,
        active_choices = ac,
        hovered_choice = inst.dialog.hovered_choice,
        choice_anchor = inst.dialog.choice_anchor,
      }
    end
  end

  local ambient_snap = nil
  if inst.autonomy and type(inst.autonomy.ambient_lines) == "table" and #inst.autonomy.ambient_lines > 0 then
    ambient_snap = {}
    for i, ln in ipairs(inst.autonomy.ambient_lines) do
      ambient_snap[i] = {
        actor_id = ln.actor_id,
        speaker = ln.speaker,
        color = ln.color,
        text = ln.text,
      }
    end
  end

  return {
    tick = inst.loop and inst.loop.tick or 0,
    room = room_snap,
    room_cleared = inst.flags and inst.flags.room_cleared or false,
    verb = inst.verb,
    actors = actors,
    player = player_snap,
    waypoints = waypoints,
    dialog = dialog_snap,
    ambient_lines = ambient_snap,
  }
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
  }

  local function round(v)
    return math.floor(v + 0.5)
  end

  local function draw_shadow(g, x, y, s, cfg)
    local sc = (type(cfg) == "table") and cfg or {}
    local rx = round((sc.rx or 56) * s)
    local ry = round((sc.ry or 12) * s)
    local alpha = math.max(0, math.min(1, sc.alpha or 0.35))
    local col = to_hex(sc.color, "#000000"):sub(1, 7)
    local cx, cy = round(x), round(y)
    if rx <= 0 or ry <= 0 or alpha <= 0 then return end
    -- pyro.game primitives blend "#rrggbbaa" colours. Three nested ellipses give a soft edge;
    -- their alphas add up to about `alpha` in the middle.
    local layers = 3
    local per = 1 - (1 - alpha) ^ (1 / layers)
    local layer_col = string.format("%s%02x", col, math.floor(per * 255 + 0.5))
    for i = 0, layers - 1 do
      local k = 1 - i * 0.22
      local lrx, lry = round(rx * k), round(ry * k)
      for dy = -lry, lry do
        local t = lry > 0 and dy / lry or 0
        local hw = math.floor(lrx * math.sqrt(math.max(0, 1 - t * t)) + 0.5)
        if hw > 0 then
          g.fill(cx - hw, cy + dy, hw * 2, 1, layer_col)
        end
      end
    end
  end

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
    local world_labels = {}
    if self.show_debug and room then
      if room.hotspots then
        for _, hs in ipairs(room.hotspots) do
          if hs.enabled ~= false and hs.rect then
            local rc = hs.rect
            local col = (hs.kind == "door") and "#4EA8DE" or "#52B788"
            g.rect(rc.x, rc.y, rc.w, rc.h, col)
            world_labels[#world_labels + 1] = { x = rc.x + 6, y = rc.y + 6, text = hs.label or hs.id, color = col }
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
    for _, a in ipairs(snap.actors or {}) do
      if a.shadow then
        draw_shadow(g, a.x, a.y, a.scale, a.shadow)
      end
      local drawn = false
      if a.apng then
        local ah = load_anim_img(a.apng)
        if ah then
          g.sprite(ah, round(a.left), round(a.top), {
            frame = a.apng_frame or 0,
            sx = a.scale,
            sy = a.scale,
            flip_x = a.flip_x and true or nil,
          })
          drawn = true
        end
      end
      if not drawn then
        local sp = load_img(a.frame_path)
        if sp then
          g.sprite(sp, round(a.left), round(a.top), { sx = a.scale, sy = a.scale, flip_x = a.flip_x and true or nil })
        else
          g.fill(round(a.left), round(a.top), round(a.w), round(a.h), to_hex(a.color, "#3A86FF"))
        end
      end
      if self.show_hud or self.show_debug then
        local tag = string.format("%s [%s/%s]", a.name, a.state, a.dir)
        world_labels[#world_labels + 1] = { x = round(a.left) - 10, y = round(a.top) - 22, text = tag, color = "#FFFFFF" }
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
      local inv_y = self.show_hud and (M.verb_layout(W).bar_h + 8) or 12
      state_mod.draw_inventory_hud(inst, g, W, H, { x = 12, y = inv_y })
    end

    -- 4. World labels (always drawn above all actors, below UI overlays)
    for _, lbl in ipairs(world_labels) do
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

    local function with_theme_and_font(base_opts, kind)
      local merged = {}
      if type(base_opts) == "table" then
        for k, v in pairs(base_opts) do merged[k] = v end
      end
      if merged.scale == nil and font_scale then merged.scale = font_scale end
      if merged.line_h == nil and font_line_h then merged.line_h = font_line_h end
      if kind == "speech" then
        merged.bg_color = merged.bg_color or theme_mod.with_alpha(th.panel, 0.45)
        merged.border_color = merged.border_color or th.primary
        merged.outline_color = merged.outline_color or "#0B0D14"
      elseif kind == "choices" then
        merged.bg = merged.bg or theme_mod.with_alpha(th.panel, 0.78)
        merged.hover_bg = merged.hover_bg or theme_mod.with_alpha(theme_mod.mix_hex(th.panel, th.primary, 0.35), 0.90)
        merged.border = merged.border or th.primary
        merged.hover_border = merged.hover_border or th.secondary
        merged.text = merged.text or th.secondary
        merged.hover_text = merged.hover_text or th.text
        merged.outline_color = merged.outline_color or "#0B0D14"
      elseif kind == "narration" then
        merged.bg_color = merged.bg_color or theme_mod.with_alpha(th.panel, 0.85)
        merged.border_color = merged.border_color or th.primary
        merged.divider_color = merged.divider_color or th.secondary
        merged.color = merged.color or th.text
        merged.outline_color = merged.outline_color or "#0B0D14"
      end
      return merged
    end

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
          local nar_opts = with_theme_and_font(nil, "narration")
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
          local draw_opts = with_theme_and_font((inst and inst._resolved_scene and inst._resolved_scene.speech_opts) or nil, "speech")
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
        local choice_opts = with_theme_and_font((inst and inst._resolved_scene and inst._resolved_scene.choices_opts) or nil, "choices")
        if choice_impl and type(choice_impl.draw) == "function" then
          choice_impl.draw(g, W, H, snap.dialog.active_choices, snap.dialog.choice_anchor, snap.dialog.hovered_choice, choice_opts)
        else
          presentation_mod.draw_near_speakers(g, W, H, snap.dialog.active_choices, snap.dialog.choice_anchor, snap.dialog.hovered_choice, choice_opts)
        end
      end
    elseif snap.ambient_lines and #snap.ambient_lines > 0 then
      local styles = inst and inst.styles
      local speech_impl = styles and styles.get and styles:get("speech")
      local draw_opts = with_theme_and_font((inst and inst._resolved_scene and inst._resolved_scene.speech_opts) or nil, "speech")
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
      local builtin_drawn = {
        inventory_drawer = true,
        dock = true,
        modal_play = true,
        pie_menu = true,
        cutscene = true,
        intro_card = true,
        expression_cut = true,
      }
      for _, layer in ipairs(inst.layers:list("hud")) do
        if layer.enabled and not builtin_drawn[layer.id] and type(layer.draw) == "function" then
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
    return self:draw_snapshot(M.capture_snapshot(inst), inst)
  end

  return r
end

return M
