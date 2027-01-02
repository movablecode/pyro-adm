-- modules/theme.lua — Neutral theme token helpers for ADM.
-- Zero game-specific colors. Games inject concrete palettes via adm.new({ theme = ... })
-- or inst:set_theme(tbl).
-- Tokens:
--   primary   : borders, bands, bars, badge
--   secondary : choices, dividers, emphasis
--   text      : body text (white)
--   panel     : dark panel surface base (#RRGGBB)
--   name      : lighter primary for small text on dark

local M = {}

M.DEFAULT = {
  primary   = "#9CA3AF",
  secondary = "#E5E7EB",
  text      = "#FFFFFF",
  panel     = "#0B0D14",
  name      = "#D1D5DB",
}

local function round(v)
  return math.floor((tonumber(v) or 0) + 0.5)
end

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

function M.parse_rgb(hex)
  local h = tostring(hex or ""):gsub("^#", "")
  if #h >= 6 then
    local r = tonumber(h:sub(1, 2), 16)
    local g = tonumber(h:sub(3, 4), 16)
    local b = tonumber(h:sub(5, 6), 16)
    if r and g and b then return r, g, b end
  end
  return 156, 163, 175
end

function M.rgb_hex(r, g, b, a)
  r = clamp(round(r), 0, 255)
  g = clamp(round(g), 0, 255)
  b = clamp(round(b), 0, 255)
  if a ~= nil then
    a = clamp(round(a), 0, 255)
    return string.format("#%02X%02X%02X%02X", r, g, b, a)
  end
  return string.format("#%02X%02X%02X", r, g, b)
end

function M.base_hex(hex, fallback)
  local h = tostring(hex or ""):gsub("^#", "")
  if #h >= 6 and h:sub(1, 6):match("^[0-9A-Fa-f]+$") then
    return "#" .. h:sub(1, 6):upper()
  end
  return fallback or M.DEFAULT.panel
end

function M.mix_hex(c1, c2, t)
  local r1, g1, b1 = M.parse_rgb(c1)
  local r2, g2, b2 = M.parse_rgb(c2)
  t = clamp(tonumber(t) or 0, 0, 1)
  return M.rgb_hex(r1 + (r2 - r1) * t, g1 + (g2 - g1) * t, b1 + (b2 - b1) * t)
end

function M.lighten(hex, t)
  return M.mix_hex(hex, "#FFFFFF", t or 0.35)
end

function M.darken(hex, t)
  return M.mix_hex(hex, "#000000", t or 0.35)
end

local _with_alpha_cache = {}
local _with_alpha_count = 0

function M.with_alpha(hex, alpha)
  local hkey = tostring(hex or "")
  local akey = tostring(alpha)
  local sub = _with_alpha_cache[hkey]
  if sub then
    local cached = sub[akey]
    if cached then return cached end
  end
  local r, g, b = M.parse_rgb(hex)
  local res
  if type(alpha) == "string" then
    local a = tonumber(alpha, 16)
    if a then res = M.rgb_hex(r, g, b, a) end
  end
  if not res then
    local a01 = clamp(tonumber(alpha) or 1, 0, 1)
    res = M.rgb_hex(r, g, b, a01 * 255)
  end
  if _with_alpha_count > 256 then
    _with_alpha_cache = {}
    _with_alpha_count = 0
    sub = nil
  end
  if not sub then
    sub = {}
    _with_alpha_cache[hkey] = sub
  end
  sub[akey] = res
  _with_alpha_count = _with_alpha_count + 1
  return res
end

function M.resolve(tbl)
  local src = (type(tbl) == "table") and tbl or {}
  local primary = M.base_hex(src.primary, M.DEFAULT.primary)
  local secondary = M.base_hex(src.secondary, M.DEFAULT.secondary)
  local text = M.base_hex(src.text, M.DEFAULT.text)
  local panel = M.base_hex(src.panel, M.DEFAULT.panel)
  local name = src.name and M.base_hex(src.name, nil) or M.lighten(primary, 0.35)
  return {
    primary = primary,
    secondary = secondary,
    text = text,
    panel = panel,
    name = name,
  }
end

function M.get(inst)
  if inst and type(inst.theme) == "table" then
    return inst.theme
  end
  return M.DEFAULT
end

return M
