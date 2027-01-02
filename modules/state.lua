-- modules/state.lua — Generic declarative flags, inventory, conditions (requires),
-- effects (set_flags / give_items / take_items), and minimal inventory HUD line.
-- Zero game-specific strings, paths, or coordinates.

local M = {}

local function ensure_tables(inst)
  if type(inst.flags) ~= "table" then inst.flags = {} end
  if type(inst.inventory) ~= "table" then inst.inventory = {} end
  if type(inst.item_defs) ~= "table" then inst.item_defs = {} end
end

function M.has_flag(inst, flag)
  if not inst or flag == nil then return false end
  ensure_tables(inst)
  return not not inst.flags[flag]
end

function M.set_flag(inst, flag, val)
  if not inst or flag == nil then return false end
  ensure_tables(inst)
  local v = (val == nil) and true or val
  inst.flags[flag] = v
  if inst.dbg and type(inst.dbg.info) == "function" then
    inst.dbg:info(string.format("[flag] %s = %s", tostring(flag), tostring(v)))
  end
  return true
end

function M.has_item(inst, item_id)
  if not inst or item_id == nil then return false end
  ensure_tables(inst)
  for _, id in ipairs(inst.inventory) do
    if id == item_id then return true end
  end
  return false
end

function M.give_item(inst, item_id)
  if not inst or item_id == nil then return false end
  ensure_tables(inst)
  if M.has_item(inst, item_id) then return false end
  inst.inventory[#inst.inventory + 1] = item_id
  if inst.dbg and type(inst.dbg.info) == "function" then
    inst.dbg:info(string.format("[inv] +%s", tostring(item_id)))
  end
  if inst.inventory_drawer and type(inst.inventory_drawer.on_item_received) == "function" then
    inst.inventory_drawer:on_item_received(item_id, inst)
  end
  return true
end

function M.take_item(inst, item_id)
  if not inst or item_id == nil then return false end
  ensure_tables(inst)
  for i, id in ipairs(inst.inventory) do
    if id == item_id then
      table.remove(inst.inventory, i)
      if inst.dbg and type(inst.dbg.info) == "function" then
        inst.dbg:info(string.format("[inv] -%s", tostring(item_id)))
      end
      return true
    end
  end
  return false
end

function M.register_items(inst, defs)
  if not inst or type(defs) ~= "table" then return end
  ensure_tables(inst)
  for k, v in pairs(defs) do
    inst.item_defs[k] = v
  end
end

function M.item_label(inst, item_id)
  if item_id == nil then return "" end
  local def = inst and inst.item_defs and inst.item_defs[item_id]
  if type(def) == "string" and def ~= "" then
    return def
  elseif type(def) == "table" then
    if type(def.name) == "string" and def.name ~= "" then return def.name end
    if type(def.label) == "string" and def.label ~= "" then return def.label end
  end
  return tostring(item_id)
end

-- Check declarative condition table:
--   requires = { flags = {...}, not_flags = {...}, items = {...}, not_items = {...} }
function M.check_requires(inst, req)
  if req == nil then return true end
  if type(req) ~= "table" then return true end
  ensure_tables(inst)

  if type(req.flags) == "table" then
    for _, f in ipairs(req.flags) do
      if not inst.flags[f] then
        return false, "flag:" .. tostring(f)
      end
    end
  end
  if type(req.not_flags) == "table" then
    for _, f in ipairs(req.not_flags) do
      if inst.flags[f] then
        return false, "not_flag:" .. tostring(f)
      end
    end
  end
  if type(req.items) == "table" then
    for _, it in ipairs(req.items) do
      if not M.has_item(inst, it) then
        return false, "item:" .. tostring(it)
      end
    end
  end
  if type(req.not_items) == "table" then
    for _, it in ipairs(req.not_items) do
      if M.has_item(inst, it) then
        return false, "not_item:" .. tostring(it)
      end
    end
  end
  return true
end

-- Apply declarative effects directly on a node or inside node.effects:
--   set_flags  = { "a", "b" } or { a = true, b = false }
--   clear_flags = { "a" }
--   give_items = { "opener" }
--   take_items = { "key" }
function M.apply_effects(inst, obj)
  if not inst or type(obj) ~= "table" then return false end
  ensure_tables(inst)
  local src = (type(obj.effects) == "table") and obj.effects or obj
  local changed = false

  if type(src.set_flags) == "table" then
    local is_array = (#src.set_flags > 0)
    if is_array then
      for _, f in ipairs(src.set_flags) do
        M.set_flag(inst, f, true)
        changed = true
      end
    else
      for k, v in pairs(src.set_flags) do
        M.set_flag(inst, k, v)
        changed = true
      end
    end
  end

  if type(src.clear_flags) == "table" then
    for _, f in ipairs(src.clear_flags) do
      inst.flags[f] = nil
      changed = true
    end
  end

  if type(src.give_items) == "table" then
    for _, it in ipairs(src.give_items) do
      if M.give_item(inst, it) then
        changed = true
      end
    end
  end

  if type(src.take_items) == "table" then
    for _, it in ipairs(src.take_items) do
      if M.take_item(inst, it) then
        changed = true
      end
    end
  end

  if changed and type(inst.emit_event) == "function" then
    inst:emit_event("state_changed", { flags = inst.flags, inventory = inst.inventory })
  end
  return changed
end

-- Filter an array (e.g. dialogue choices) by each entry's `requires`.
function M.filter_list(inst, list)
  if type(list) ~= "table" then return {} end
  local out = {}
  for _, entry in ipairs(list) do
    if type(entry) ~= "table" or M.check_requires(inst, entry.requires) then
      out[#out + 1] = entry
    end
  end
  return out
end

-- Recursively filter menu items (and their children) by `requires`.
function M.filter_menu_items(inst, items)
  if type(items) ~= "table" then return {} end
  local out = {}
  for _, item in ipairs(items) do
    if type(item) == "table" and M.check_requires(inst, item.requires) then
      if type(item.children) == "table" then
        local filtered_children = M.filter_menu_items(inst, item.children)
        if #filtered_children > 0 or item.action ~= nil then
          local copy = {}
          for k, v in pairs(item) do copy[k] = v end
          copy.children = filtered_children
          out[#out + 1] = copy
        end
      else
        out[#out + 1] = item
      end
    end
  end
  return out
end

local function approx_text_width(text, scale, g)
  local sc = math.max(1, math.min(8, math.floor(tonumber(scale) or 1)))
  if g and type(g.text_width) == "function" then
    local ok, w = pcall(g.text_width, text, { scale = sc })
    if ok and type(w) == "number" then return w end
  end
  local w = 0
  local i, len = 1, #text
  while i <= len do
    local b = text:byte(i)
    if b < 0x80 then
      w = w + 8 * sc
      i = i + 1
    elseif b >= 0xC0 and b < 0xE0 then
      w = w + 16 * sc
      i = i + 2
    elseif b >= 0xE0 and b < 0xF0 then
      w = w + 16 * sc
      i = i + 3
    else
      w = w + 16 * sc
      i = i + 4
    end
  end
  return w
end

-- Minimal generic inventory line (top-left, drawn in inst.hud_draw order).
function M.draw_inventory_hud(inst, g, _W, _H, opts)
  if not inst or not g or type(g.text) ~= "function" then return false end
  if inst.show_inventory_hud == false then return false end
  if inst.styles and type(inst.styles.get_name) == "function" and inst.styles:get_name("inventory") == "drawer" then
    return false
  end
  ensure_tables(inst)
  if #inst.inventory == 0 then return false end

  opts = opts or {}
  local names = {}
  for _, id in ipairs(inst.inventory) do
    names[#names + 1] = M.item_label(inst, id)
  end
  local prefix = opts.label or inst.inventory_label or "Items"
  local line = prefix .. ": " .. table.concat(names, ", ")

  local font_info = inst._font
  local sc = (font_info and font_info.active and font_info.scale) or 1
  local lh = (font_info and font_info.active and font_info.line_h) or (16 * sc)
  if font_info and font_info.active and font_info.line_h then
    lh = math.max(1, math.floor(font_info.line_h * sc + 0.5))
  end

  local x = tonumber(opts.x) or 12
  local y = tonumber(opts.y) or 12
  local pad_x = 10
  local pad_y = 6
  local tw = approx_text_width(line, sc, g)
  local bw = tw + pad_x * 2
  local bh = lh + pad_y * 2

  local theme_mod = require("modules.theme")
  local th = theme_mod.get(inst)
  if type(g.fill) == "function" then
    g.fill(x, y, bw, bh, theme_mod.with_alpha(th.panel, 0.85))
  end
  if type(g.rect) == "function" then
    g.rect(x, y, bw, bh, th.primary)
  end
  g.text(x + pad_x, y + pad_y, line, th.text, { scale = sc })
  return true
end

return M
