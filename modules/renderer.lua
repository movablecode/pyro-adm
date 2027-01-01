-- modules/renderer.lua — pyro.game frame renderer for ADM.
-- Draws background -> depth-sorted actors -> hotspot debug outlines -> verb HUD -> dialog box.

local world = require("modules.world")
local presentation_mod = require("modules.presentation")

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
    if m and type(m.frame_paths) == "table" and #m.frame_paths > 0 then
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
        } or nil,
        active_choices = ac,
        hovered_choice = inst.dialog.hovered_choice,
        choice_anchor = inst.dialog.choice_anchor,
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
  }
end

function M.new(opts)
  opts = opts or {}
  local r = {
    sprite_cache = {},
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
      return cached or nil
    end
    local ok, sp = pcall(pyro.game.load_sprite, path)
    if ok and sp then
      r.sprite_cache[path] = sp
      return sp
    end
    r.sprite_cache[path] = false
    return nil
  end

  function r:preload(path)
    return load_img(path) ~= nil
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
    r.sprite_cache = {}
  end

  function r:draw_snapshot(snap, inst)
    if not (pyro and pyro.game) or not snap then return end
    local g = pyro.game
    local room = snap.room
    local W = (room and room.width) or 1280
    local H = (room and room.height) or 720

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
    if inst and type(inst.midground_draw) == "function" then
      inst.midground_draw(g, W, H, snap, load_img)
    end

    -- 2. Walk area + hotspots debug overlay (toggle with F1)
    if self.show_debug and room then
      if room.hotspots then
        for _, hs in ipairs(room.hotspots) do
          if hs.enabled ~= false and hs.rect then
            local rc = hs.rect
            local col = (hs.kind == "door") and "#4EA8DE" or "#52B788"
            g.rect(rc.x, rc.y, rc.w, rc.h, col)
            g.text(rc.x + 6, rc.y + 6, hs.label or hs.id, col, { scale = 1 })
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
      local sp = load_img(a.frame_path)
      if sp then
        g.sprite(sp, round(a.left), round(a.top), { sx = a.scale, sy = a.scale, flip_x = a.flip_x and true or nil })
      else
        g.fill(round(a.left), round(a.top), round(a.w), round(a.h), to_hex(a.color, "#3A86FF"))
      end
      if self.show_hud or self.show_debug then
        local tag = string.format("%s [%s/%s]", a.name, a.state, a.dir)
        g.text(round(a.left) - 10, round(a.top) - 22, tag, "#FFFFFF", { scale = 1 })
      end
    end

    -- 4. Top verb bar HUD
    if self.show_hud then
      local L = M.verb_layout(W)
      g.fill(0, 0, W, L.bar_h, "#0F111A")
      for i, v in ipairs(VERBS) do
        local bx = L.pad_x + (i - 1) * (L.bw + L.gap)
        local active = (snap.verb == v)
        g.fill(bx, L.pad_y, L.bw, L.bh, active and "#3A86FF" or "#262B3D")
        local lbl = L.compact and v or (i .. ":" .. v)
        g.text(bx + L.label_dx, L.label_dy, lbl, "#FFFFFF", { scale = 1 })
      end
      local room_label = room and (room.title .. (snap.room_cleared and " [CLEARED]" or "")) or ""
      g.text(L.title_x, L.title_dy, room_label, "#A8DADC", { scale = 1 })
    end

    -- 5. Dialogue & choices rendering (ADM built-in styles are the standard).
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
      -- Speech overlay (box_overhead by default)
      if snap.dialog.current_line and not has_presenter_say then
        local cl = snap.dialog.current_line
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
        local draw_opts = (inst and inst._resolved_scene and inst._resolved_scene.speech_opts) or nil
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
      -- Choices overlay (near_speakers by default)
      if snap.dialog.active_choices and #snap.dialog.active_choices > 0 and not has_presenter_choice then
        local choice_impl = styles and styles.get and styles:get("choices")
        local choice_opts = (inst and inst._resolved_scene and inst._resolved_scene.choices_opts) or nil
        if choice_impl and type(choice_impl.draw) == "function" then
          choice_impl.draw(g, W, H, snap.dialog.active_choices, snap.dialog.choice_anchor, snap.dialog.hovered_choice, choice_opts)
        else
          presentation_mod.draw_near_speakers(g, W, H, snap.dialog.active_choices, snap.dialog.choice_anchor, snap.dialog.hovered_choice, choice_opts)
        end
      end
    end
  end

  function r:draw(inst)
    return self:draw_snapshot(M.capture_snapshot(inst), inst)
  end

  return r
end

return M
