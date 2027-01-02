-- modules/expression_cut.lua — Generic declarative expression cut (표정 컷) panel for ADM.
-- Zero game-specific strings, paths, or character names.
-- Displays a small manga-style panel next to the dialog on the speaker's side with a themed border.
-- Slides in, holds briefly, slides out automatically, and NEVER waits for input.
-- Still logs every trigger into `history` and `inst._expression_cut_log` and emits "expression_cut".

local world = require("modules.world")
local theme_mod = require("modules.theme")

local M = {}

M.ENTER_S = 0.16
M.HOLD_S  = 1.85
M.EXIT_S  = 0.18
M.TOTAL_S = M.ENTER_S + M.HOLD_S + M.EXIT_S

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

local function ease_out_back(u)
  u = clamp(u, 0, 1)
  local c1 = 1.45
  local c3 = c1 + 1
  local x = u - 1
  return 1 + c3 * x * x * x + c1 * x * x
end

local function ease_in_cubic(u)
  u = clamp(u, 0, 1)
  return u * u * u
end

local function resolve_path(path, base_dir)
  if type(path) ~= "string" or path == "" then return nil end
  if path:match("^[A-Za-z]:[/\\]") or path:sub(1, 1) == "/" then
    return path:gsub("\\", "/")
  end
  if type(base_dir) == "string" and base_dir ~= "" then
    local root = base_dir:gsub("\\", "/"):gsub("/+$", "")
    local rel = path:gsub("\\", "/"):gsub("^/+", "")
    if rel:match("^plugins/") and root:match("^plugins/local/[^/]+$") then
      return rel
    end
    if rel:match("^plugins/") then
      local game_root = root:match("^(.*)/plugins/local/[^/]+$")
      if game_root then
        return game_root .. "/" .. rel
      end
    end
    return root .. "/" .. rel
  end
  return path:gsub("\\", "/")
end

local function infer_side(inst, who, explicit_side)
  if explicit_side == "left" or explicit_side == "right" then
    return explicit_side
  end
  if inst and type(inst.actors) == "table" and who then
    local actor = inst.actors[who]
    if actor and type(actor.x) == "number" then
      local rw = (inst.room and tonumber(inst.room.width)) or 1280
      return (actor.x < rw * 0.5) and "left" or "right"
    end
  end
  return "right"
end

function M.new(opts)
  opts = opts or {}
  local self = {
    registry = {},
    active = false,
    current = nil,
    last_id = nil,
    history = {},
    enter_s = opts.enter_s or M.ENTER_S,
    hold_s = opts.hold_s or M.HOLD_S,
    exit_s = opts.exit_s or M.EXIT_S,
    _img_cache = {},
  }

  function self:register(tbl, base_dir)
    if type(tbl) ~= "table" then return 0 end
    local count = 0
    for k, raw in pairs(tbl) do
      if type(raw) == "table" then
        local id = (type(raw.id) == "string" and raw.id ~= "") and raw.id or (type(k) == "string" and k or nil)
        if id then
          local img_raw = raw.image or raw.path or raw.card
          self.registry[id] = {
            id = id,
            image = resolve_path(img_raw, base_dir),
            image_raw = img_raw,
          faces = (raw.faces == "right") and "right" or "left",
            who = raw.who,
            label = raw.label,
            side = raw.side,
            hold_s = tonumber(raw.hold_s),
          }
          count = count + 1
        end
      end
    end
    return count
  end

  function self:get(cut_id)
    return cut_id and self.registry[cut_id] or nil
  end

  function self:trigger(inst, cut_id, cut_opts)
    if type(cut_id) ~= "string" or cut_id == "" then
      return false, "invalid_cut_id"
    end
    cut_opts = (type(cut_opts) == "table") and cut_opts or {}
    local def = self.registry[cut_id]
    local who = cut_opts.who or (def and def.who) or nil
    local side = infer_side(inst, who, cut_opts.side or (def and def.side))
    local entry = {
      id = cut_id,
      who = who,
      source = cut_opts.source or nil,
      side = side,
      image = def and def.image or nil,
    }
    self.last_id = cut_id
    self.history[#self.history + 1] = entry
    self.active = true
    self.current = {
      id = cut_id,
      who = who,
      side = side,
      image = def and def.image or nil,
      faces = def and def.faces or nil,
      label = cut_opts.label or (def and def.label) or nil,
      elapsed = 0,
      enter_s = tonumber(cut_opts.enter_s) or self.enter_s,
      hold_s = tonumber(cut_opts.hold_s) or (def and def.hold_s) or self.hold_s,
      exit_s = tonumber(cut_opts.exit_s) or self.exit_s,
    }
    if inst then
      inst._expression_cut_log = inst._expression_cut_log or {}
      inst._expression_cut_log[#inst._expression_cut_log + 1] = entry
      if inst.dbg and type(inst.dbg.info) == "function" then
        inst.dbg:info(string.format("[expression_cut] show %s (who=%s, side=%s)", cut_id, tostring(who), tostring(side)))
      end
      if type(inst.emit_event) == "function" then
        inst:emit_event("expression_cut", entry)
      end
    end
    return true, cut_id
  end

  function self:update(dt)
    if not self.active or not self.current then return false end
    local cur = self.current
    cur.elapsed = cur.elapsed + math.max(0, tonumber(dt) or 0)
    local total = cur.enter_s + cur.hold_s + cur.exit_s
    if cur.elapsed >= total then
      self.active = false
      self.current = nil
      return false
    end
    return true
  end

  --- Screen rectangle next to the speaking actor, or nil when that actor is not on screen.
  --- Widths come from the standing height: sprite frames carry wide empty margins (arm gestures, turns).
  function self:near_actor_rect(inst, W, H, pw, ph, sc)
    local cur = self.current
    local who = cur and cur.who
    local actors = inst and inst.actors
    local a = who and actors and actors[who]
    if not (a and type(a.bounds) == "function") then return nil end
    local room = inst.room
    local function body(actor)
      local _, t, _, h = actor:bounds(world.depth_scale(actor.y, room and room.scale))
      local half = h * 0.13
      return actor.x - half, actor.x + half, t, h
    end
    local l, r, t = body(a)
    local gap = math.floor(12 * sc + 0.5)
    local margin = math.floor(10 * sc + 0.5)
    local function clamped(x) return math.max(margin, math.min(W - pw - margin, x)) end
    local function covered(x)
      -- how much character width the panel would hide; hiding the speaker counts double
      local sum = math.max(0, math.min(x + pw, r) - math.max(x, l)) * 2
      for id, other in pairs(actors) do
        if id ~= who and type(other.bounds) == "function" then
          local ol, orr = body(other)
          sum = sum + math.max(0, math.min(x + pw, orr) - math.max(x, ol))
        end
      end
      return sum
    end
    local rx, lx = clamped(r + gap), clamped(l - gap - pw)
    local rc, lc = covered(rx), covered(lx)
    -- keep the chosen side while the cut is shown unless the other one becomes clearly better
    if not cur.near_side then
      if rc ~= lc then
        cur.near_side = (rc < lc) and "right" or "left"
      else
        cur.near_side = (a.x > W / 2) and "left" or "right"
      end
    else
      local mine, theirs = (cur.near_side == "right") and rc or lc, (cur.near_side == "right") and lc or rc
      if mine > theirs + math.floor(40 * sc) then cur.near_side = (cur.near_side == "right") and "left" or "right" end
    end
    local x = (cur.near_side == "right") and rx or lx
    -- top edge level with the head: the overhead dialog box sits above it
    local y = math.max(margin, math.min(H - ph - margin, t - math.floor(4 * sc + 0.5)))
    return math.floor(x + 0.5), math.floor(y + 0.5), cur.near_side
  end

  function self:compute_rect(W, H, inst)
    if not self.active or not self.current then return nil end
    W = tonumber(W) or 1280
    H = tonumber(H) or 720
    local sc = math.min(W / 1280, H / 720)
    local pw = math.floor(196 * sc + 0.5)
    local ph = math.floor(236 * sc + 0.5)
    local margin_x = math.floor(26 * sc + 0.5)
    local margin_b = math.floor(110 * sc + 0.5) -- sits beside bottom dialog box

    local cur = self.current
    local t = cur.elapsed
    local slide = 0 -- 0 = fully shown, 1 = off-screen
    if t < cur.enter_s and cur.enter_s > 0 then
      local u = ease_out_back(t / cur.enter_s)
      slide = 1.0 - u
    elseif t > cur.enter_s + cur.hold_s and cur.exit_s > 0 then
      local u = ease_in_cubic((t - cur.enter_s - cur.hold_s) / cur.exit_s)
      slide = u
    end

    local nx, ny, nside = self:near_actor_rect(inst, W, H, pw, ph, sc)
    if nx then
      local dir = (nside == "right") and 1 or -1
      local shift = math.floor(40 * sc + 0.5)
      return {
        x = math.floor(nx + dir * slide * shift + 0.5),
        y = ny, w = pw, h = ph, sc = sc, slide = slide, side = nside, near = true,
      }
    end

    local off_dist = pw + margin_x + math.floor(32 * sc + 0.5)
    local base_x = (cur.side == "left") and margin_x or (W - pw - margin_x)
    local x = (cur.side == "left") and (base_x - slide * off_dist) or (base_x + slide * off_dist)
    local y = H - ph - margin_b
    return {
      x = math.floor(x + 0.5),
      y = math.floor(y + 0.5),
      w = pw,
      h = ph,
      sc = sc,
      slide = slide,
      side = cur.side,
    }
  end

  --- Should the portrait be mirrored so that it looks the way the speaker looks (toward the partner)?
  function self:want_flip(inst, r)
    local cur = self.current
    if not cur then return false end
    if cur.flip ~= nil then return cur.flip end
    local want
    local actors = inst and inst.actors
    local a = cur.who and actors and actors[cur.who]
    if a then
      local nearest
      for id, other in pairs(actors) do
        if id ~= cur.who then
          local dx = other.x - a.x
          if not nearest or math.abs(dx) < math.abs(nearest) then nearest = dx end
        end
      end
      if nearest and nearest ~= 0 then
        want = (nearest > 0) and "right" or "left"
      elseif type(a.dir) == "string" then
        want = a.dir:find("right", 1, true) and "right" or "left"
      end
    end
    -- no speaker on screen: a corner panel looks toward the middle of the screen
    want = want or ((r and r.side == "left") and "right" or "left")
    cur.flip = (cur.faces or "left") ~= want
    return cur.flip
  end

  function self:draw(g, W, H, inst, load_img)
    if not self.active or not self.current or not g then return false end
    local r = self:compute_rect(W, H, inst)
    if not r then return false end
    local th = (inst and type(inst.get_theme) == "function" and inst:get_theme()) or theme_mod.resolve()
    local primary = th.primary or "#C23B4B"
    local secondary = th.secondary or "#EADBB5"
    local panel_bg = th.panel or "#120D11"
    local bw = math.max(2, math.floor(4 * r.sc + 0.5))
    local inner_pad = math.max(3, math.floor(6 * r.sc + 0.5))

    -- No frame lines: the picture itself is the panel
    local ix, iy, iw, ih = r.x, r.y, r.w, r.h

    -- Image sprite (fills the panel)
    local drew_img = false
    local img_path = self.current.image
    if img_path and type(load_img) == "function" then
      local sp, sw, sh = load_img(img_path)
      if sp and sw and sh and sw > 0 and sh > 0 and type(g.sprite) == "function" then
        -- cover: fill the panel, keep proportions, crop the overflow (favour the top, where the face is)
        local fit = math.max(iw / sw, ih / sh)
        local cw = math.min(sw, math.floor(iw / fit + 0.5))
        local ch = math.min(sh, math.floor(ih / fit + 0.5))
        local src = { x = math.floor((sw - cw) / 2), y = math.floor((sh - ch) * 0.25), w = cw, h = ch }
        g.sprite(sp, ix, iy, { src = src, sx = iw / cw, sy = ih / ch,
          flip_x = self:want_flip(inst, r),
          alpha = r.near and math.max(0, math.min(1, 1 - r.slide)) or nil })
        drew_img = true
      end
    end
    if not drew_img then
      g.fill(ix, iy, iw, ih, "#1C141A")
      if type(g.text) == "function" then
        local lbl = self.current.label or self.current.id
        g.text(ix + 10, iy + math.floor(ih / 2) - 8, lbl, secondary, { scale = 1 })
      end
    end


    return true
  end

  function self:reset()
    self.active = false
    self.current = nil
    self.last_id = nil
    self.history = {}
  end

  function self:is_active()
    return self.active == true and self.current ~= nil
  end

  return self
end

return M
