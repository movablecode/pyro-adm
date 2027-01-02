-- plugins/local/adm/modules/game_loader.lua
-- Generic Game PAK definition loader for ADM (game-pak-format-v0).
-- Validates format_version and min_adm_version, loads game.lua, theme, settings,
-- text_db, characters (actors, intro_cards, expression_cuts, npc_autonomy),
-- arbitrary number of places (Lua or JSON, combined or split place+interact),
-- arbitrary number of modals, doors, events, and optional motion manifest.
-- Contains ZERO game-specific values.

local text_db_mod = require("modules.text_db")
local game_settings_mod = require("modules.game_settings")
local json_mod = require("modules.json")

local M = {
  SUPPORTED_FORMAT_VERSION = 0,
}

local function read_text(path)
  if type(path) ~= "string" or path == "" then return nil, "invalid path" end
  local f, err = io.open(path, "r")
  if not f then return nil, err or ("cannot open " .. path) end
  local s = f:read("*a")
  f:close()
  return s
end

local function file_exists(path)
  if type(path) ~= "string" or path == "" then return false end
  local f = io.open(path, "rb")
  if f then f:close(); return true end
  return false
end

local function load_manifest_text(text, label)
  if type(text) ~= "string" then return nil, "invalid manifest text" end
  local loader = loadstring or load
  local chunk, err = loader(text, "@" .. tostring(label or "manifest.lua"))
  if not chunk then return nil, err end
  local ok, res = pcall(chunk)
  if not ok or type(res) ~= "table" then return nil, res end
  return res
end

M.read_text = read_text
M.file_exists = file_exists
M.load_manifest_text = load_manifest_text

local function load_lua_table(path)
  local src, rerr = read_text(path)
  if not src then return nil, rerr end
  local loader = loadstring or load
  local chunk, cerr = loader(src, "@" .. tostring(path))
  if not chunk then return nil, cerr end
  local ok, res = pcall(chunk)
  if not ok then return nil, res end
  if type(res) ~= "table" then
    return nil, tostring(path) .. " must return a table"
  end
  return res, src
end

local function resolve_path(root, p)
  if type(p) ~= "string" or p == "" then return nil end
  if p:match("^/") or p:match("^%a:") then
    return p
  end
  if root and root ~= "" then
    return root .. "/" .. p
  end
  return p
end

local function is_json_path(p)
  return type(p) == "string" and p:lower():match("%.json$") ~= nil
end

local function is_lua_path(p)
  return type(p) == "string" and p:lower():match("%.lua$") ~= nil
end

local function load_data_file(path, json_decode)
  if type(path) ~= "string" or path == "" then return nil, "invalid path" end
  local text, rerr = read_text(path)
  if not text then return nil, rerr end
  if is_json_path(path) then
    if type(json_decode) ~= "function" then
      return nil, "json_decode required to load " .. tostring(path)
    end
    local ok, tbl = pcall(json_decode, text)
    if not ok or type(tbl) ~= "table" then
      return nil, "failed to decode json " .. tostring(path) .. ": " .. tostring(tbl)
    end
    return tbl, text
  end
  local loader = loadstring or load
  local chunk, cerr = loader(text, "@" .. tostring(path))
  if not chunk then return nil, cerr end
  local ok, res = pcall(chunk)
  if not ok or type(res) ~= "table" then
    return nil, "failed to load lua table " .. tostring(path) .. ": " .. tostring(res)
  end
  return res, text
end

local function parse_semver(s)
  if type(s) ~= "string" then return nil end
  local maj, min, pat = s:match("^(%d+)%.(%d+)%.(%d+)$")
  if not maj then return nil end
  return { tonumber(maj), tonumber(min), tonumber(pat) }
end

local function semver_lt(a, b)
  for i = 1, 3 do
    if a[i] ~= b[i] then return a[i] < b[i] end
  end
  return false
end

function M.validate_manifest(def, adm_version)
  if type(def) ~= "table" then
    return false, "game definition must be a table"
  end
  if def.format_version ~= M.SUPPORTED_FORMAT_VERSION then
    return false, string.format(
      "unsupported format_version: %s (expected %s)",
      tostring(def.format_version), tostring(M.SUPPORTED_FORMAT_VERSION)
    )
  end
  if type(def.min_adm_version) ~= "string" then
    return false, "game.lua requires string field 'min_adm_version'"
  end
  if adm_version then
    local req = parse_semver(def.min_adm_version)
    local cur = parse_semver(adm_version)
    if not req then
      return false, "invalid min_adm_version: " .. tostring(def.min_adm_version)
    end
    if cur and semver_lt(cur, req) then
      return false, string.format(
        "ADM version %s is lower than required min_adm_version %s",
        tostring(adm_version), tostring(def.min_adm_version)
      )
    end
  end
  local required_strings = { "id", "lang", "player_id", "start_place", "script_index", "characters" }
  for _, k in ipairs(required_strings) do
    if type(def[k]) ~= "string" or def[k] == "" then
      return false, "game.lua missing required field '" .. k .. "'"
    end
  end
  if type(def.font) ~= "table" or type(def.font.path) ~= "string" or def.font.path == "" then
    return false, "game.lua missing required field 'font.path'"
  end
  if type(def.places) ~= "table" or #def.places == 0 then
    return false, "game.lua requires non-empty 'places' list"
  end
  return true
end

local function dirname(path)
  if type(path) ~= "string" then return "." end
  local d = path:match("^(.*)[/\\][^/\\]+$")
  return d or "."
end

local function build_intro_cards_list(chars_def)
  local cards = {}
  local actors = (type(chars_def) == "table" and chars_def.actors) or {}
  -- Deterministic order: sort actor ids so card order is stable across runs.
  local ids = {}
  for id, adef in pairs(actors) do
    if type(adef) == "table" and type(adef.intro_card) == "table" then
      ids[#ids + 1] = id
    end
  end
  table.sort(ids)
  for _, id in ipairs(ids) do
    local adef = actors[id]
    local ic = adef.intro_card
    cards[#cards + 1] = {
      id = id,
      name = ic.name or adef.name or id,
      big_name = ic.big_name,
      subtitle = ic.subtitle or "",
      line = ic.line or "",
      card = ic.image or ic.card,
      color = ic.color or adef.color,
      dark = ic.dark,
      style = ic.style,
    }
  end
  return cards
end

local function build_expression_cuts_map(chars_def)
  local out = {}
  local src = (type(chars_def) == "table" and chars_def.expression_cuts) or {}
  for cut_id, cdef in pairs(src) do
    if type(cdef) == "table" then
      out[cut_id] = {
        id = cdef.id or cut_id,
        who = cdef.who,
        image = cdef.image,
        label = cdef.label,
        side = cdef.side,
      }
    end
  end
  return out
end

--- Load a complete Game PAK definition from `game_path` (e.g. "<root>/game.lua").
--- `opts`:
---   adm_version       : string (optional semver check)
---   json_decode       : function (required only if game uses .json files)
---   root_dir          : override game root directory (defaults to dirname(game_path))
---   manifest_path     : override motion manifest path
---   settings_path     : override settings path
---   puzzle_index_path : override script index path
---   puzzle_path       : override fallback puzzle path
---   doors_path        : override doors path
---   events_path       : override events path
---   characters_path   : override characters path
---   npc_autonomy_path : override npc_autonomy path
---   place_path        : override first place path
---   interact_path     : override first interact path
---   place2_path       : override second place path
---   interact2_path    : override second interact path
function M.load(game_path, opts)
  opts = opts or {}
  local def, gerr = load_lua_table(game_path)
  if not def then
    return nil, "failed to load game manifest " .. tostring(game_path) .. ": " .. tostring(gerr)
  end
  local ok_val, verr = M.validate_manifest(def, opts.adm_version)
  if not ok_val then
    return nil, verr
  end

  local root_dir = opts.root_dir or dirname(game_path)
  local json_decode = opts.json_decode or json_mod.decode

  -- Resolve script index & text tables
  local script_index_path = opts.puzzle_index_path or resolve_path(root_dir, def.script_index)
  local scripts_dir = def.scripts_dir and resolve_path(root_dir, def.scripts_dir) or dirname(script_index_path)
  local tdb = text_db_mod.new({ warn = opts.warn })
  if script_index_path then
    tdb:load_dir_from_index(script_index_path, scripts_dir)
  end

  -- Load theme (optional)
  local theme_cfg = nil
  if def.theme then
    local theme_path = opts.theme_path or resolve_path(root_dir, def.theme)
    local ok_t, res_t = pcall(dofile, theme_path)
    if ok_t and type(res_t) == "table" then
      theme_cfg = res_t
    end
  end

  -- Load game settings (optional; supports JSON or Lua table)
  local settings_path = opts.settings_path or (def.settings and resolve_path(root_dir, def.settings))
  local settings_warns = {}
  local settings, settings_raw_text
  if settings_path then
    if is_json_path(settings_path) or (not is_lua_path(settings_path) and type(json_decode) == "function") then
      settings, _, _, settings_raw_text = game_settings_mod.load_file(
        settings_path,
        function(msg) settings_warns[#settings_warns + 1] = msg end,
        json_decode
      )
    else
      local s_tbl, s_txt = load_lua_table(settings_path)
      if s_tbl then
        settings, settings_warns = game_settings_mod.validate(s_tbl)
        settings_raw_text = s_txt
      else
        settings = game_settings_mod.defaults()
      end
    end
  else
    settings = game_settings_mod.defaults()
  end

  -- Load optional motion manifest
  local manifest_path = opts.manifest_path or (def.manifest and resolve_path(root_dir, def.manifest))
  local manifest, manifest_text = nil, nil
  if manifest_path then
    local mt, merr = read_text(manifest_path)
    if mt then
      local loader = loadstring or load
      local chunk = loader(mt, "@manifest.lua")
      if chunk then
        local ok_m, res_m = pcall(chunk)
        if ok_m and type(res_m) == "table" then
          manifest = res_m
          manifest_text = mt
        end
      end
    end
    if opts.require_manifest and not manifest then
      return nil, "missing or invalid manifest: " .. tostring(manifest_path)
    end
  end

  -- Load characters definition
  local characters_path = opts.characters_path or resolve_path(root_dir, def.characters)
  local chars_def, cerr = load_lua_table(characters_path)
  if not chars_def then
    return nil, "failed to load characters " .. tostring(characters_path) .. ": " .. tostring(cerr)
  end
  tdb:resolve_tree(chars_def)

  -- Validate player_id exists in characters.actors (if actors map is populated)
  if type(chars_def.actors) == "table" and next(chars_def.actors) ~= nil then
    if not chars_def.actors[def.player_id] then
      return nil, "player_id '" .. tostring(def.player_id) .. "' not found in " .. tostring(characters_path)
    end
  end

  -- Load optional npc_autonomy table (separate file for backwards compatibility)
  local npc_autonomy_path = opts.npc_autonomy_path or (def.npc_autonomy and resolve_path(root_dir, def.npc_autonomy))
  local npc_autonomy = {}
  if npc_autonomy_path then
    local na_tbl = load_lua_table(npc_autonomy_path)
    if na_tbl then
      npc_autonomy = tdb:resolve_tree(na_tbl)
    end
  end

  -- Load all places (arbitrary length)
  local places = {}
  local place_by_id = {}
  for i, entry in ipairs(def.places) do
    local p_path, ix_path
    if type(entry) == "string" then
      p_path = resolve_path(root_dir, entry)
      ix_path = nil
    elseif type(entry) == "table" then
      p_path = entry.place and resolve_path(root_dir, entry.place)
      ix_path = entry.interact and resolve_path(root_dir, entry.interact)
    end
    if i == 1 then
      if opts.place_path then p_path = opts.place_path end
      if opts.interact_path then ix_path = opts.interact_path end
    elseif i == 2 then
      if opts.place2_path then p_path = opts.place2_path end
      if opts.interact2_path then ix_path = opts.interact2_path end
    end

    if p_path then
      local p_data, p_text = load_data_file(p_path, json_decode)
      if not p_data then
        return nil, "failed to load place[" .. i .. "] " .. tostring(p_path) .. ": " .. tostring(p_text)
      end
      local ix_data, ix_text
      if ix_path then
        local loaded_ix, ltxt = load_data_file(ix_path, json_decode)
        if type(loaded_ix) == "table" then
          ix_data, ix_text = loaded_ix, ltxt
        else
          ix_data = { colors = {}, hotspots = {}, npcs = {}, talk = {} }
        end
      else
        -- Combined place file (game-pak-format-v0 §2.7)
        ix_data = {
          colors = p_data.colors or {},
          hotspots = p_data.hotspots or {},
          npcs = p_data.npcs or {},
          talk = p_data.talk or {},
          items = p_data.items,
          inventory_label = p_data.inventory_label,
          inventory_label_id = p_data.inventory_label_id,
        }
      end
      tdb:resolve_tree(p_data)
      tdb:resolve_tree(ix_data)
      local rec = {
        index = i,
        id = p_data.id,
        place = p_data,
        place_text = p_text,
        place_path = p_path,
        interact = ix_data,
        interact_text = ix_text,
        interact_path = ix_path,
        is_primary = (i == 1),
      }
      places[#places + 1] = rec
      if rec.id then place_by_id[rec.id] = rec end
    end
  end

  if #places == 0 then
    return nil, "no valid places loaded from game.lua"
  end
  if not place_by_id[def.start_place] then
    return nil, "start_place '" .. tostring(def.start_place) .. "' not found in loaded places"
  end

  -- Load optional doors & events
  local doors_path = opts.doors_path or (def.doors and resolve_path(root_dir, def.doors))
  local doors_data = {}
  if doors_path then
    local d_tbl = load_data_file(doors_path, json_decode)
    if type(d_tbl) == "table" then doors_data = d_tbl end
  end

  local events_path = opts.events_path or (def.events and resolve_path(root_dir, def.events))
  local events_data = { events = {} }
  if events_path then
    local e_tbl = load_data_file(events_path, json_decode)
    if type(e_tbl) == "table" then
      events_data = tdb:resolve_tree(e_tbl)
    end
  end

  -- Load optional items definition (game-pak-format-v0 §2.6)
  local items_data = nil
  local items_path = opts.items_path or (def.items and resolve_path(root_dir, def.items))
  if items_path then
    local it_tbl = load_data_file(items_path, json_decode)
    if type(it_tbl) == "table" then
      items_data = tdb:resolve_tree(it_tbl)
    end
  end

  -- Load all modal scenes (arbitrary length)
  local modals = {}
  for _, mrel in ipairs(def.modals or {}) do
    local mp = resolve_path(root_dir, mrel)
    if mp then
      local m_tbl = load_data_file(mp, json_decode)
      if type(m_tbl) == "table" then
        tdb:resolve_tree(m_tbl)
        modals[#modals + 1] = { path = mp, def = m_tbl }
      end
    end
  end

  local intro_cards = build_intro_cards_list(chars_def)
  local expression_cuts = build_expression_cuts_map(chars_def)
  local plugin_dir = def.plugin_dir and resolve_path(root_dir, def.plugin_dir) or root_dir
  local puzzle_fallback_path = opts.puzzle_path or (def.puzzle_fallback and resolve_path(root_dir, def.puzzle_fallback))

  return {
    game = def,
    root_dir = root_dir,
    plugin_dir = plugin_dir,
    text_db = tdb,
    theme_cfg = theme_cfg,
    settings = settings,
    settings_path = settings_path,
    settings_raw_text = settings_raw_text,
    settings_warns = settings_warns,
    manifest = manifest,
    manifest_text = manifest_text,
    manifest_path = manifest_path,
    characters = chars_def,
    intro_cards = intro_cards,
    expression_cuts = expression_cuts,
    npc_autonomy = npc_autonomy,
    places = places,
    place_by_id = place_by_id,
    doors_data = doors_data,
    doors_path = doors_path,
    events_data = events_data,
    events_path = events_path,
    items_data = items_data,
    modals = modals,
    script_index_path = script_index_path,
    scripts_dir = scripts_dir,
    puzzle_fallback_path = puzzle_fallback_path,
  }
end

return M
