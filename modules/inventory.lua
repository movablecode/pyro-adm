-- modules/inventory.lua — ADM "drawer" inventory style (edge drawer along bottom edge).
-- Closed: small bag button bottom-right with item count (hidden when inventory empty).
-- Open (click bag or key I): row of item icons slides up along the bottom, translucent panel.
-- Left click item = hold (OS mouse cursor via set_cursor, drawer closes).
-- Right click item = look line from item declaration.
-- Click hotspot/NPC while holding = matching puzzle action (requires.items) or rotating refusal line.
-- Right click / Esc while holding = put it back.
-- Item received: icon flies from player to bag (~0.6s), bag bumps.
-- Zero game-specific names, strings, or paths.

local state_mod = require("modules.state")
local presentation_mod = require("modules.presentation")
local theme_mod = require("modules.theme")

local M = {}

local DEFAULT_REFUSAL_LINES = {
  "That doesn't work there.",
  "I don't think that goes together.",
  "Hmm, no luck.",
}

local function round(v)
  return math.floor(v + 0.5)
end

local function point_in_rect(px, py, r)
  return r and px >= r.x and px <= r.x + r.w and py >= r.y and py <= r.y + r.h
end

local function pick_rotating_line(lines, counter_tbl, key)
  if type(lines) == "string" and lines ~= "" then
    return lines
  end
  if type(lines) ~= "table" or #lines == 0 then
    return nil
  end
  local idx = (counter_tbl[key] or 0) % #lines
  counter_tbl[key] = (counter_tbl[key] or 0) + 1
  return lines[idx + 1]
end

local function item_def(inst, item_id)
  if not inst or not inst.item_defs or not item_id then return nil end
  local d = inst.item_defs[item_id]
  if type(d) == "table" then return d end
  return nil
end

local function item_icon_path(inst, item_id)
  local d = item_def(inst, item_id)
  if d and type(d.icon) == "string" and d.icon ~= "" then
    return d.icon
  end
  return nil
end

local function list_contains(list, val)
  if type(list) ~= "table" then return false end
  for _, v in ipairs(list) do
    if v == val then return true end
  end
  return false
end

local function draw_bag_icon(g, x, y, w, h, border_col, bg_col, text_col, accent_col, dim)
  if type(g.fill) == "function" then
    g.fill(x, y, w, h, bg_col)
  end
  if type(g.rect) == "function" then
    g.rect(x, y, w, h, border_col)
  end
  -- Simple crisp pixel satchel glyph centered inside button
  local cx = x + math.floor(w / 2)
  local cy = y + math.floor(h / 2)
  local bw = math.floor(w * 0.56)
  local bh = math.floor(h * 0.44)
  local bx = cx - math.floor(bw / 2)
  local by = cy - math.floor(bh / 2) + 4
  local handle_col = dim and "#7C8594" or text_col
  local body_col = dim and "#7D6B58" or "#D4A373"
  local flap_col = dim and "#695A4B" or "#BC8A5F"
  local clasp_col = dim and "#8C7E55" or (accent_col or theme_mod.DEFAULT.secondary)
  if type(g.fill) == "function" then
    -- handle
    g.fill(cx - 8, by - 9, 16, 3, handle_col)
    g.fill(cx - 8, by - 9, 3, 9, handle_col)
    g.fill(cx + 5, by - 9, 3, 9, handle_col)
    -- body
    g.fill(bx, by, bw, bh, body_col)
    g.fill(bx, by, bw, math.floor(bh * 0.42), flap_col)
    -- clasp
    g.fill(cx - 3, by + math.floor(bh * 0.36), 6, 7, clasp_col)
  end
  if type(g.rect) == "function" then
    g.rect(bx, by, bw, bh, "#0B0D14")
  end
end

function M.new(opts)
  opts = opts or {}
  local dr = {
    open_state = false,
    slide = 0,               -- 0 (closed) .. 1 (open)
    slide_speed = tonumber(opts.slide_speed) or 6.5,
    held_item = nil,         -- item_id currently held on OS cursor
    hovered_bag = false,
    hovered_slot = nil,      -- 1-based slot index
    hovered_item = nil,      -- item_id under cursor in drawer
    bag_bump = 0,            -- seconds remaining on bag bump animation
    bag_bump_dur = tonumber(opts.bag_bump_dur) or 0.28,
    fly = nil,               -- active fly animation table
    fly_duration = tonumber(opts.fly_duration) or 0.6,
    bg_color = opts.bg_color or theme_mod.with_alpha(theme_mod.DEFAULT.panel, 0.72),
    outline_color = opts.outline_color or "#0B0D14",
    border_color = opts.border_color or theme_mod.DEFAULT.primary,
    hover_border = opts.hover_border or theme_mod.DEFAULT.secondary,
    text_color = opts.text_color or theme_mod.DEFAULT.text,
    bag_w = tonumber(opts.bag_w) or 64,
    bag_h = tonumber(opts.bag_h) or 64,
    slot_size = tonumber(opts.slot_size) or 76,
    slot_gap = tonumber(opts.slot_gap) or 12,
    panel_pad = tonumber(opts.panel_pad) or 14,
    margin = tonumber(opts.margin) or 18,
    label = opts.label or "Inventory",
    always_show = (opts.always_show == true),
    dim_bg_color = opts.dim_bg_color or "#0B0D1444",
    dim_border_color = opts.dim_border_color or "#5C6B80",
    default_refusal = opts.refusal_lines or DEFAULT_REFUSAL_LINES,
    _look_counts = {},
    _refusal_counts = {},
    _last_W = 1280,
    _last_H = 720,
    _dock_ref = nil,
  }

  function dr:is_open()
    return self.open_state == true
  end

  function dr:has_held_item()
    return self.held_item ~= nil
  end

  function dr:get_held_item()
    return self.held_item
  end

  function dr:item_count(inst)
    return (inst and type(inst.inventory) == "table" and #inst.inventory) or 0
  end

  function dr:bag_rect(W, H, inst)
    local w = tonumber(W) or self._last_W or 1280
    local h = tonumber(H) or self._last_H or 720
    local bump_off = 0
    if self.bag_bump > 0 and self.bag_bump_dur > 0 then
      local t = self.bag_bump / self.bag_bump_dur
      bump_off = math.sin(t * math.pi) * 10
    end
    local grow = (bump_off > 0) and round(bump_off * 0.6) or 0
    local bw = self.bag_w + grow * 2
    local bh = self.bag_h + grow * 2
    local dref = (inst and inst.dock) or self._dock_ref
    if dref and dref.enabled and type(dref.inventory_rect) == "function" then
      local ir = dref:inventory_rect(w, h)
      return {
        x = ir.x - grow,
        y = ir.y - round(bump_off) - grow,
        w = bw,
        h = bh,
      }
    end
    return {
      x = w - self.margin - self.bag_w - grow,
      y = h - self.margin - self.bag_h - round(bump_off) - grow,
      w = bw,
      h = bh,
    }
  end

  function dr:panel_rect(inst, W, H, slide_override)
    local w = tonumber(W) or self._last_W or 1280
    local h = tonumber(H) or self._last_H or 720
    local s = slide_override
    if s == nil then s = self.slide end
    local count = math.max(1, self:item_count(inst))
    local slots_w = count * self.slot_size + (count - 1) * self.slot_gap
    local pw = slots_w + self.panel_pad * 2
    local ph = self.slot_size + self.panel_pad * 2
    local px = round((w - pw) / 2)
    local open_y = h - self.margin - ph
    local closed_y = h + 12
    -- Ease-out cubic for smooth slide-up
    local eased = 1 - (1 - math.max(0, math.min(1, s))) ^ 3
    local py = round(closed_y + (open_y - closed_y) * eased)
    return { x = px, y = py, w = pw, h = ph }
  end

  function dr:slot_rects(inst, W, H, slide_override)
    local pr = self:panel_rect(inst, W, H, slide_override)
    local inv = (inst and inst.inventory) or {}
    local out = {}
    for i, item_id in ipairs(inv) do
      local sx = pr.x + self.panel_pad + (i - 1) * (self.slot_size + self.slot_gap)
      local sy = pr.y + self.panel_pad
      out[#out + 1] = {
        index = i,
        item_id = item_id,
        x = sx,
        y = sy,
        w = self.slot_size,
        h = self.slot_size,
      }
    end
    return out, pr
  end

  function dr:open(inst)
    if self:item_count(inst) == 0 then
      self.open_state = false
      return false
    end
    if inst and inst.dock and type(inst.dock.close_fan) == "function" and inst.dock:is_fan_open() then
      inst.dock:close_fan()
    end
    if self._lock_inst and inst and self._lock_inst ~= inst
      and self._lock_inst.player_id and type(self._lock_inst.unlock_character) == "function" then
      self._lock_inst:unlock_character(self._lock_inst.player_id, "inventory_drawer")
    end
    self.open_state = true
    self._lock_inst = inst or self._lock_inst
    if self._lock_inst and self._lock_inst.player_id and type(self._lock_inst.lock_character) == "function" then
      self._lock_inst:lock_character(self._lock_inst.player_id, "inventory_drawer")
    end
    if self.hovered_bag then self.hovered_bag = false end
    return true
  end

  function dr:close(inst)
    local inst_ref = inst or self._lock_inst
    if inst_ref and inst_ref.player_id and type(inst_ref.unlock_character) == "function" then
      inst_ref:unlock_character(inst_ref.player_id, "inventory_drawer")
    end
    self._lock_inst = nil
    self.open_state = false
    self.hovered_slot = nil
    self.hovered_item = nil
    return true
  end

  function dr:toggle(inst)
    if self.open_state then
      self:close(inst)
      return false
    end
    return self:open(inst)
  end

  function dr:reset_ui()
    local inst_ref = self._lock_inst
    if inst_ref and inst_ref.player_id and type(inst_ref.unlock_character) == "function" then
      inst_ref:unlock_character(inst_ref.player_id, "inventory_drawer")
    end
    self._lock_inst = nil
    self.open_state = false
    self.slide = 0
    self.held_item = nil
    self.hovered_bag = false
    self.hovered_slot = nil
    self.hovered_item = nil
    self.fly = nil
    self.bag_bump = 0
  end

  function dr:apply_held_cursor(inst)
    if not self.held_item then return false end
    local icon = item_icon_path(inst, self.held_item)
    if inst then inst._last_cursor_key = "item:" .. tostring(self.held_item) end
    if pyro and pyro.game and type(pyro.game.set_cursor) == "function" then
      if icon then
        pcall(pyro.game.set_cursor, { image = icon, hot_x = 32, hot_y = 32 })
      else
        pcall(pyro.game.set_cursor, "pointer")
      end
      return true
    end
    return false
  end

  function dr:hold_item(item_id, inst)
    if not item_id or not (inst and state_mod.has_item(inst, item_id)) then
      return false
    end
    self.held_item = item_id
    self:close(inst)
    self:apply_held_cursor(inst)
    if inst and inst.dbg then
      inst.dbg:info("[inv_drawer] hold " .. tostring(item_id))
    end
    return true
  end

  function dr:release_item(inst)
    if not self.held_item then return false end
    local prev = self.held_item
    self.held_item = nil
    if inst then
      inst._last_cursor_key = nil
      if type(inst.update_hover_cursor) == "function" then
        inst:update_hover_cursor()
      elseif pyro and pyro.game and type(pyro.game.set_cursor) == "function" then
        pcall(pyro.game.set_cursor, "default")
      end
      if inst.dbg then
        inst.dbg:info("[inv_drawer] release " .. tostring(prev))
      end
    end
    return true
  end

  function dr:look_item(item_id, inst)
    local d = item_def(inst, item_id)
    local line = nil
    if d then
      line = pick_rotating_line(d.look or d.look_lines, self._look_counts, item_id)
    end
    if not line then
      line = state_mod.item_label(inst, item_id)
    end
    if inst and inst.dialog and line then
      inst:say(inst.player_id, line)
    end
    return line
  end

  function dr:refuse_item(item_id, target_id, inst)
    local d = item_def(inst, item_id)
    local lines = (d and (d.refusal or d.refuse or d.refusal_lines)) or self.default_refusal
    local key = tostring(item_id or "") .. ":" .. tostring(target_id or "")
    local line = pick_rotating_line(lines, self._refusal_counts, key)
    if not line then
      line = DEFAULT_REFUSAL_LINES[1]
    end
    if inst and inst.dialog and line then
      inst:say(inst.player_id, line)
    end
    if inst and inst.dbg then
      inst.dbg:info(string.format("[inv_drawer] refuse %s on %s -> %s", tostring(item_id), tostring(target_id), tostring(line)))
    end
    return line
  end

  -- Find a declarative menu/puzzle action on target_hit that explicitly requires item_id.
  function dr:find_use_action(inst, item_id, target_hit)
    if not inst or not item_id or not target_hit or not target_hit.target then return nil end
    local tgt = target_hit.target
    local menu_items = nil
    if target_hit.kind == "actor" then
      local room_data = inst.room and inst.room.data
      local interact = room_data and room_data.interact
      if interact and type(interact.npcs) == "table" then
        for _, npc in ipairs(interact.npcs) do
          if npc.id == tgt.id then
            menu_items = npc.menu
            break
          end
        end
      end
      if not menu_items and type(inst.get_character_menu) == "function" then
        menu_items = inst:get_character_menu(tgt.id)
      end
      if not menu_items then menu_items = tgt.menu end
    elseif target_hit.kind == "hotspot" then
      menu_items = tgt.menu
    end
    if type(menu_items) ~= "table" then return nil end

    local function search(list)
      for _, it in ipairs(list) do
        if type(it) == "table" then
          local req = it.requires
          if type(req) == "table" and list_contains(req.items, item_id) then
            if state_mod.check_requires(inst, req) then
              return it
            end
          end
          if type(it.children) == "table" then
            local found = search(it.children)
            if found then return found end
          end
        end
      end
      return nil
    end

    return search(menu_items)
  end

  function dr:on_item_received(item_id, inst)
    if not item_id or not inst then return end
    local W = (inst.room and inst.room.width) or self._last_W or 1280
    local H = (inst.room and inst.room.height) or self._last_H or 720
    local pl = inst.player and inst:player()
    local sx = (pl and pl.x) or (W * 0.5)
    local sy = (pl and (pl.y - 120)) or (H * 0.5)
    local br = self:bag_rect(W, H)
    self.fly = {
      item_id = item_id,
      icon = item_icon_path(inst, item_id),
      start_x = sx,
      start_y = sy,
      end_x = br.x + br.w * 0.5,
      end_y = br.y + br.h * 0.5,
      elapsed = 0,
      duration = self.fly_duration,
    }
    if inst.dbg then
      inst.dbg:info("[inv_drawer] fly start " .. tostring(item_id))
    end
  end

  function dr:update(dt)
    local d = tonumber(dt) or 0
    if d < 0 then d = 0 end

    -- Slide animation
    local target = self.open_state and 1 or 0
    if self.slide < target then
      self.slide = math.min(1, self.slide + self.slide_speed * d)
    elseif self.slide > target then
      self.slide = math.max(0, self.slide - self.slide_speed * d)
    end

    -- Fly animation
    if self.fly then
      self.fly.elapsed = self.fly.elapsed + d
      if self.fly.elapsed >= self.fly.duration then
        self.fly = nil
        self.bag_bump = self.bag_bump_dur
      end
    end

    -- Bag bump bounce
    if self.bag_bump > 0 then
      self.bag_bump = math.max(0, self.bag_bump - d)
    end
  end

  function dr:on_mouse_move(x, y, inside, inst)
    if inside == false then
      self.hovered_bag = false
      self.hovered_slot = nil
      self.hovered_item = nil
      return self.open_state
    end
    local W = (inst and inst.room and inst.room.width) or self._last_W or 1280
    local H = (inst and inst.room and inst.room.height) or self._last_H or 720
    local dref = inst and inst.dock
    if dref and dref.enabled then self._dock_ref = dref end
    local show_bag = self.always_show or (dref and dref.enabled)
    local count = self:item_count(inst)
    if count == 0 and not show_bag then
      self.hovered_bag = false
      self.hovered_slot = nil
      self.hovered_item = nil
      return false
    end

    local br = self:bag_rect(W, H, inst)
    self.hovered_bag = point_in_rect(x, y, br)

    if self.open_state then
      local slots = self:slot_rects(inst, W, H, 1)
      self.hovered_slot = nil
      self.hovered_item = nil
      for _, sl in ipairs(slots) do
        if point_in_rect(x, y, sl) then
          self.hovered_slot = sl.index
          self.hovered_item = sl.item_id
          break
        end
      end
      return true
    end
    self.hovered_slot = nil
    self.hovered_item = nil
    return false
  end

  function dr:on_mouse(x, y, button, pressed, inst)
    if not pressed then return false end
    local W = (inst and inst.room and inst.room.width) or self._last_W or 1280
    local H = (inst and inst.room and inst.room.height) or self._last_H or 720
    local count = self:item_count(inst)
    local btn = (button == "right" or button == "RIGHT") and "right" or "left"

    if self.open_state then
      local br = self:bag_rect(W, H)
      if point_in_rect(x, y, br) then
        self:close(inst)
        return true, "drawer_close_bag"
      end
      local slots, pr = self:slot_rects(inst, W, H, 1)
      for _, sl in ipairs(slots) do
        if point_in_rect(x, y, sl) then
          if btn == "right" then
            self:look_item(sl.item_id, inst)
            return true, "drawer_look:" .. tostring(sl.item_id)
          else
            self:hold_item(sl.item_id, inst)
            return true, "drawer_hold:" .. tostring(sl.item_id)
          end
        end
      end
      if point_in_rect(x, y, pr) then
        return true, "drawer_panel"
      end
      -- Click outside closes drawer and NEVER reaches the world.
      self:close(inst)
      return true, "drawer_close_outside"
    end

    -- Closed drawer
    local show_bag = self.always_show or (inst and inst.dock and inst.dock.enabled)
    if btn == "left" and self.held_item == nil then
      local br = self:bag_rect(W, H, inst)
      if point_in_rect(x, y, br) then
        if count > 0 then
          self:open(inst)
          return true, "drawer_open"
        elseif show_bag then
          if inst and inst.dock and inst.dock:is_fan_open() then
            inst.dock:close_fan()
          end
          return true, "drawer_empty"
        end
      end
    end

    if self.held_item ~= nil and btn == "right" then
      self:release_item(inst)
      return true, "held_cancel"
    end

    return false
  end

  function dr:on_key(key, _mods, pressed, inst)
    if not pressed then return false end
    local k = tostring(key or ""):lower()
    if k == "i" then
      if inst and inst.dock and inst.dock:is_modal_open() then
        return true, "drawer_blocked_by_modal"
      end
      if self.open_state then
        self:close(inst)
        return true, "drawer_close"
      elseif self:item_count(inst) > 0 then
        self:open(inst)
        return true, "drawer_open"
      end
      return true, "drawer_empty"
    end
    if k == "escape" or k == "esc" then
      if self.open_state then
        self:close(inst)
        return true, "drawer_close"
      end
      if self.held_item ~= nil then
        self:release_item(inst)
        return true, "held_cancel"
      end
    end
    return false
  end

  function dr:draw(g, W, H, _snap, inst, load_img)
    if not g or not inst then return end
    local w = tonumber(W) or 1280
    local h = tonumber(H) or 720
    self._last_W = w
    self._last_H = h

    local count = self:item_count(inst)
    local dref = inst and inst.dock
    if dref and dref.enabled then self._dock_ref = dref end
    local show_bag = self.always_show or (dref and dref.enabled)
    local font_info = inst._font
    local sc = (font_info and font_info.active and font_info.scale) or 1
    local lh = (font_info and font_info.active and font_info.line_h and round(font_info.line_h * sc)) or (16 * sc)

    local th = theme_mod.get(inst)
    local t_bg = theme_mod.with_alpha(th.panel, 0.78)
    local t_dim_bg = theme_mod.with_alpha(th.panel, 0.44)
    local t_border = th.primary
    local t_hover = th.secondary
    local t_text = th.text

    -- 1. Bag button bottom-right (always shown when dock/always_show active; dim & no badge when empty)
    if count > 0 or show_bag then
      local is_dim = (count == 0)
      local br = self:bag_rect(w, h, inst)
      local bg = is_dim and t_dim_bg or t_bg
      local base_border = is_dim and self.dim_border_color or t_border
      local border = (self.hovered_bag or self.open_state) and t_hover or base_border
      draw_bag_icon(g, br.x, br.y, br.w, br.h, border, bg, t_text, t_hover, is_dim)
      -- Count badge (bottom-right of bag button, only when non-empty)
      if count > 0 then
        local cnt_str = tostring(count)
        local badge_w = math.max(20, #cnt_str * 10 + 10)
        local badge_h = 20
        local bx = br.x + br.w - badge_w + 4
        local by = br.y + br.h - badge_h + 4
        if type(g.fill) == "function" then
          g.fill(bx, by, badge_w, badge_h, theme_mod.with_alpha(th.panel, 0.90))
        end
        if type(g.rect) == "function" then
          g.rect(bx, by, badge_w, badge_h, t_hover)
        end
        if type(g.text) == "function" then
          g.text(bx + 6, by + 3, cnt_str, t_text, { scale = 1 })
        end
      end
      -- Hover label above bag icon when dock is enabled
      if self.hovered_bag and show_bag and not self.open_state and not (dref and dref:is_modal_open()) then
        local lbl = (inst and inst.inventory_label) or self.label or "Inventory"
        local tw = presentation_mod.text_width(lbl, sc, g)
        local pad_x, pad_y = 10, 6
        local bw = tw + pad_x * 2
        local bh = lh + pad_y * 2
        local tx = br.x + round((br.w - bw) * 0.5)
        if tx < 8 then tx = 8 elseif tx + bw > w - 8 then tx = w - bw - 8 end
        local ty = br.y - bh - 8
        if type(g.fill) == "function" then g.fill(tx, ty, bw, bh, theme_mod.with_alpha(th.panel, 0.85)) end
        if type(g.rect) == "function" then
          g.rect(tx, ty, bw, bh, self.outline_color)
          g.rect(tx + 1, ty + 1, bw - 2, bh - 2, t_border)
        end
        presentation_mod.draw_outlined_text(g, tx + pad_x, ty + pad_y, lbl, t_text, sc, self.outline_color)
      end
    end

    -- 2. Drawer panel (while open or sliding closed)
    if count > 0 and (self.open_state or self.slide > 0.01) then
      local slots, pr = self:slot_rects(inst, w, h, self.slide)
      if type(g.fill) == "function" then
        g.fill(pr.x, pr.y, pr.w, pr.h, t_bg)
      end
      if type(g.rect) == "function" then
        g.rect(pr.x, pr.y, pr.w, pr.h, self.outline_color)
        g.rect(pr.x + 1, pr.y + 1, pr.w - 2, pr.h - 2, t_border)
      end

      local hovered_slot_rect = nil
      for _, sl in ipairs(slots) do
        local is_hover = (self.hovered_slot == sl.index)
        local is_held = (self.held_item == sl.item_id)
        local s_border = is_hover and t_hover or (is_held and t_hover or t_border)
        if type(g.fill) == "function" then
          g.fill(sl.x, sl.y, sl.w, sl.h, is_hover and theme_mod.with_alpha(theme_mod.mix_hex(th.panel, th.primary, 0.35), 0.72) or theme_mod.with_alpha(th.panel, 0.45))
        end
        if type(g.rect) == "function" then
          g.rect(sl.x, sl.y, sl.w, sl.h, s_border)
        end

        local icon_path = item_icon_path(inst, sl.item_id)
        local sp, sw, sh = nil, nil, nil
        if icon_path and type(load_img) == "function" then
          sp, sw, sh = load_img(icon_path)
        end
        if sp and type(g.sprite) == "function" then
          local iw = tonumber(sw) or 64
          local ih = tonumber(sh) or 64
          local fit = math.min((sl.w - 12) / math.max(1, iw), (sl.h - 12) / math.max(1, ih))
          local dx = sl.x + round((sl.w - iw * fit) * 0.5)
          local dy = sl.y + round((sl.h - ih * fit) * 0.5)
          g.sprite(sp, dx, dy, { sx = fit, sy = fit })
        elseif type(g.text) == "function" then
          local lbl = state_mod.item_label(inst, sl.item_id)
          presentation_mod.draw_outlined_text(g, sl.x + 6, sl.y + round((sl.h - lh) * 0.5), lbl, t_text, sc, self.outline_color)
        end

        if is_hover then
          hovered_slot_rect = sl
        end
      end

      -- Hover tooltip: item name above hovered slot in speech style
      if hovered_slot_rect and self.open_state then
        local name = state_mod.item_label(inst, hovered_slot_rect.item_id)
        if name and name ~= "" then
          local tw = presentation_mod.text_width(name, sc, g)
          local pad_x, pad_y = 10, 6
          local bw = tw + pad_x * 2
          local bh = lh + pad_y * 2
          local tx = hovered_slot_rect.x + round((hovered_slot_rect.w - bw) * 0.5)
          if tx < 8 then tx = 8 elseif tx + bw > w - 8 then tx = w - bw - 8 end
          local ty = pr.y - bh - 8
          if type(g.fill) == "function" then
            g.fill(tx, ty, bw, bh, t_bg)
          end
          if type(g.rect) == "function" then
            g.rect(tx, ty, bw, bh, self.outline_color)
            g.rect(tx + 1, ty + 1, bw - 2, bh - 2, t_border)
          end
          presentation_mod.draw_outlined_text(g, tx + pad_x, ty + pad_y, name, t_text, sc, self.outline_color)
        end
      end
    end

    -- 3. Flying item icon (player -> bag button, ~0.6s arc)
    if self.fly then
      local f = self.fly
      local t = math.max(0, math.min(1, f.elapsed / math.max(0.01, f.duration)))
      local ease = 1 - (1 - t) ^ 2
      local arc_h = math.sin(t * math.pi) * 110
      local fx = f.start_x + (f.end_x - f.start_x) * ease
      local fy = f.start_y + (f.end_y - f.start_y) * ease - arc_h
      local sp, sw, sh = nil, nil, nil
      if f.icon and type(load_img) == "function" then
        sp, sw, sh = load_img(f.icon)
      end
      if sp and type(g.sprite) == "function" then
        local iw = tonumber(sw) or 64
        local ih = tonumber(sh) or 64
        local scale = 0.9 - 0.35 * t
        local dx = round(fx - iw * scale * 0.5)
        local dy = round(fy - ih * scale * 0.5)
        g.sprite(sp, dx, dy, { sx = scale, sy = scale })
      elseif type(g.fill) == "function" then
        g.fill(round(fx - 12), round(fy - 12), 24, 24, t_hover)
      end
    end
  end

  return dr
end

return M
