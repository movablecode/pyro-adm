-- modules/renderer.lua — pyro.game frame renderer for ADM.
-- Draws background -> depth-sorted actors -> hotspot debug outlines -> verb HUD -> dialog box.

local world = require("modules.world")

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

function M.new(opts)
  opts = opts or {}
  local r = {
    sprite_cache = {},
    show_debug = (opts.show_debug ~= false),
  }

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

  function r:draw(inst)
    if not (pyro and pyro.game) then return end
    local g = pyro.game
    local room = inst.room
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
      local pl = inst.player and inst:player()
      local act = pl and pl.queue and pl.queue.active and pl.queue.active[1]
      if act and act.waypoints and #act.waypoints > 0 then
        local px, py = pl.x, pl.y
        for _, wp in ipairs(act.waypoints) do
          g.line(math.floor(px), math.floor(py), math.floor(wp.x), math.floor(wp.y), "#FFD166")
          px, py = wp.x, wp.y
        end
      end
    end

    -- 3. Depth-sorted actors
    local list = {}
    for _, a in pairs(inst.actors) do
      list[#list + 1] = a
    end
    table.sort(list, function(a, b) return a.y < b.y end)

    for _, a in ipairs(list) do
      local s = world.depth_scale(a.y, room and room.scale)
      local l, t, w, h = a:bounds(s)
      local _, m, flip_x = a:resolve_motion(a.state, a.dir)
      local sp = load_img(m and m.path or a.sprite)
      if sp then
        g.sprite(sp, math.floor(l), math.floor(t), { sx = s, sy = s, flip_x = flip_x and true or nil })
      else
        g.fill(math.floor(l), math.floor(t), math.floor(w), math.floor(h), to_hex(a.color, "#3A86FF"))
      end
      local tag = string.format("%s [%s/%s]", a.name, a.state, a.dir)
      g.text(math.floor(l) - 10, math.floor(t) - 22, tag, "#FFFFFF", { scale = 1 })
    end

    -- 4. Top verb bar HUD
    local L = M.verb_layout(W)
    g.fill(0, 0, W, L.bar_h, "#0F111A")
    for i, v in ipairs(VERBS) do
      local bx = L.pad_x + (i - 1) * (L.bw + L.gap)
      local active = (inst.verb == v)
      g.fill(bx, L.pad_y, L.bw, L.bh, active and "#3A86FF" or "#262B3D")
      local lbl = L.compact and v or (i .. ":" .. v)
      g.text(bx + L.label_dx, L.label_dy, lbl, "#FFFFFF", { scale = 1 })
    end
    local room_label = room and (room.title .. (inst.flags.room_cleared and " [CLEARED]" or "")) or ""
    g.text(L.title_x, L.title_dy, room_label, "#A8DADC", { scale = 1 })

    -- 5. Dialogue rendering is owned strictly by the game's presenter callback.
    -- ADM core NEVER draws dialog UI directly.
    if type(inst.presenter_draw) == "function" then
      inst.presenter_draw(g, W, H)
    end
  end

  return r
end

return M
