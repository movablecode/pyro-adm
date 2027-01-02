-- modules/layers.lua — Draw & input layer stack for ADM.
-- Planes: world -> overlay/hud (z-ordered) -> overlay/system (toggleable engine stats).
-- Draw order: bottom-up (lowest z first).
-- Input order: top-down (highest z first); first layer returning true consumes the event.

local theme_mod = require("modules.theme")

local M = {}

local PLANE_ORDER = { "world", "hud", "system" }
local SYSTEM_MODES = { "off", "simple", "detail" }

local function layer_cmp(a, b)
  if a.z ~= b.z then return a.z < b.z end
  return a._seq < b._seq
end

local function sort_layers(list)
  table.sort(list, layer_cmp)
  return list
end

function M.new(opts)
  opts = opts or {}
  local reg = {
    _by_id = {},
    _sorted_cache = {},
    _seq = 0,
    system_mode = opts.system_mode or "off", -- "off" | "simple" | "detail"
    notice = nil, -- { text, timer }
  }

  function reg:show_notice(text, duration)
    if not text or tostring(text) == "" then
      self.notice = nil
      return false
    end
    self.notice = {
      text = tostring(text),
      timer = tonumber(duration) or 1.8,
    }
    return true
  end

  function reg:update(dt)
    if self.notice then
      self.notice.timer = self.notice.timer - math.max(0, tonumber(dt) or 0)
      if self.notice.timer <= 0 then
        self.notice = nil
      end
    end
  end

  function reg:register(def)
    if type(def) ~= "table" or type(def.id) ~= "string" or def.id == "" then
      return false, "layer requires non-empty string id"
    end
    local existing = self._by_id[def.id]
    local seq
    if existing then
      seq = existing._seq
    else
      self._seq = self._seq + 1
      seq = self._seq
    end
    local plane = def.plane or "hud"
    if plane ~= "world" and plane ~= "hud" and plane ~= "system" then
      plane = "hud"
    end
    local entry = {
      id = def.id,
      plane = plane,
      z = tonumber(def.z) or 0,
      enabled = (def.enabled ~= false),
      draw = def.draw,
      on_mouse = def.on_mouse,
      on_mouse_move = def.on_mouse_move,
      on_key = def.on_key,
      _seq = seq,
    }
    self._by_id[def.id] = entry
    self._sorted_cache[plane] = nil
    self._sorted_cache[""] = nil
    if existing and existing.plane ~= plane then
      self._sorted_cache[existing.plane] = nil
    end
    return true, entry
  end

  function reg:unregister(id)
    local existing = id and self._by_id[id]
    if not existing then return false end
    self._by_id[id] = nil
    self._sorted_cache[existing.plane] = nil
    self._sorted_cache[""] = nil
    return true
  end

  function reg:get(id)
    return self._by_id[id]
  end

  function reg:set_enabled(id, enabled)
    local entry = self._by_id[id]
    if not entry then return false end
    entry.enabled = (enabled == true)
    return true
  end

  function reg:list(plane)
    local key = plane or ""
    local cached = self._sorted_cache[key]
    if cached then return cached end
    local out = {}
    for _, entry in pairs(self._by_id) do
      if plane == nil or entry.plane == plane then
        out[#out + 1] = entry
      end
    end
    sort_layers(out)
    self._sorted_cache[key] = out
    return out
  end

  function reg:list_draw_order()
    local out = {}
    for _, plane in ipairs(PLANE_ORDER) do
      local pl = self:list(plane)
      for _, entry in ipairs(pl) do
        if entry.enabled and (plane ~= "system" or self.system_mode ~= "off") then
          out[#out + 1] = entry
        end
      end
    end
    return out
  end

  function reg:list_input_order()
    local out = {}
    for pi = #PLANE_ORDER, 1, -1 do
      local plane = PLANE_ORDER[pi]
      if plane ~= "system" or self.system_mode ~= "off" then
        local pl = self:list(plane)
        for i = #pl, 1, -1 do
          local entry = pl[i]
          if entry.enabled then
            out[#out + 1] = entry
          end
        end
      end
    end
    return out
  end

  function reg:cycle_system_mode()
    local cur = self.system_mode or "off"
    for i, m in ipairs(SYSTEM_MODES) do
      if m == cur then
        self.system_mode = SYSTEM_MODES[(i % #SYSTEM_MODES) + 1]
        return self.system_mode
      end
    end
    self.system_mode = "simple"
    return self.system_mode
  end

  function reg:set_system_mode(mode)
    if mode == "off" or mode == "simple" or mode == "detail" then
      self.system_mode = mode
      return true
    end
    return false
  end

  function reg:draw_plane(plane, g, W, H, snap, inst, load_img)
    if plane == "system" and self.system_mode == "off" and not self.notice then
      return 0
    end
    local count = 0
    local list = self:list(plane)
    for _, entry in ipairs(list) do
      if entry.enabled and type(entry.draw) == "function" then
        local ok, err = pcall(entry.draw, g, W, H, snap, inst, load_img)
        if not ok and inst and inst.dbg and type(inst.dbg.warn) == "function" then
          inst.dbg:warn(string.format("[layer:%s draw error] %s", tostring(entry.id), tostring(err)))
        end
        count = count + 1
      end
    end
    return count
  end

  function reg:dispatch_mouse(x, y, button, pressed, inst)
    local order = self:list_input_order()
    for _, entry in ipairs(order) do
      if type(entry.on_mouse) == "function" then
        local consumed, reason = entry.on_mouse(x, y, button, pressed, inst)
        if consumed then
          return true, entry.id, reason
        end
      end
    end
    return false, nil, nil
  end

  function reg:dispatch_mouse_move(x, y, inside, inst)
    local order = self:list_input_order()
    for _, entry in ipairs(order) do
      if type(entry.on_mouse_move) == "function" then
        local consumed, reason = entry.on_mouse_move(x, y, inside, inst)
        if consumed then
          return true, entry.id, reason
        end
      end
    end
    return false, nil, nil
  end

  function reg:dispatch_key(key, mods, pressed, inst)
    local order = self:list_input_order()
    for _, entry in ipairs(order) do
      if type(entry.on_key) == "function" then
        local consumed, reason = entry.on_key(key, mods, pressed, inst)
        if consumed then
          return true, entry.id, reason
        end
      end
    end
    return false, nil, nil
  end

  return reg
end

-- Default ADM system stats overlay (drawn on plane="system" when mode ~= "off" or notice active).
function M.draw_system_stats(g, W, _H, _snap, inst)
  if not g or type(g.text) ~= "function" or not inst then return end
  local layers = inst.layers
  local mode = layers and layers.system_mode or "off"
  local notice = layers and layers.notice
  local th = theme_mod.get(inst)
  local w_scr = tonumber(W) or 1280

  if notice and notice.text and notice.text ~= "" then
    local ntxt = notice.text
    local nw = #ntxt * 8 + 20
    local nh = 26
    local nx = math.floor((w_scr - nw) / 2 + 0.5)
    local ny = 14
    if type(g.fill) == "function" then
      g.fill(nx, ny, nw, nh, theme_mod.with_alpha(th.panel, 0.88))
    end
    if type(g.rect) == "function" then
      g.rect(nx, ny, nw, nh, th.primary)
    end
    g.text(nx + 10, ny + 6, ntxt, th.name, { scale = 1 })
  end

  if mode == "off" then return end

  local stats = inst._draw_stats or {}
  local fps = tonumber(stats.fps) or 0
  local avg_ms = tonumber(stats.avg_ms) or 0
  local max_ms = tonumber(stats.max_ms) or 0
  local z0 = tonumber(stats.ticks_0) or 0
  local z2 = tonumber(stats.ticks_2plus) or 0
  local tick = (inst.loop and inst.loop.tick) or 0
  local mem_kb = (collectgarbage and collectgarbage("count")) or 0
  local ver = tostring(inst.ADM_VERSION or "0.5.0")

  local lines = {}
  if mode == "simple" then
    lines[1] = string.format("FPS %.1f | tick %d | %.0fKB | ADM %s", fps, tick, mem_kb, ver)
  else
    lines[1] = string.format("ADM %s [F10: %s]", ver, mode)
    lines[2] = string.format("FPS %.1f  frame avg %.1fms / max %.1fms", fps, avg_ms, max_ms)
    lines[3] = string.format("turns: 0t=%d  2+t=%d  world_tick=%d", z0, z2, tick)
    lines[4] = string.format("mem: %.0f KB", mem_kb)
    if type(inst.get_active_locks) == "function" then
      local locks = inst:get_active_locks()
      if #locks == 0 then
        lines[#lines + 1] = "locks: (none)"
      else
        lines[#lines + 1] = string.format("locks (%d):", #locks)
        for _, entry in ipairs(locks) do
          local parts = {}
          if #entry.pop > 0 then parts[#parts + 1] = "pop=" .. table.concat(entry.pop, ",") end
          if #entry.push > 0 then parts[#parts + 1] = "push=" .. table.concat(entry.push, ",") end
          lines[#lines + 1] = string.format("  %s: %s", tostring(entry.actor_id), table.concat(parts, " "))
        end
      end
    end
  end

  local line_h = 16
  local pad = 8
  local max_len = 0
  for _, s in ipairs(lines) do
    if #s > max_len then max_len = #s end
  end
  local bw = math.max(200, max_len * 8 + pad * 2)
  local bh = #lines * line_h + pad * 2
  local bx = math.max(8, w_scr - bw - 12)
  local by = 12

  if type(g.fill) == "function" then
    g.fill(bx, by, bw, bh, theme_mod.with_alpha(th.panel, 0.85))
  end
  if type(g.rect) == "function" then
    g.rect(bx, by, bw, bh, th.primary)
  end
  for i, s in ipairs(lines) do
    g.text(bx + pad, by + pad + (i - 1) * line_h, s, i == 1 and th.name or th.text, { scale = 1 })
  end
end

return M
