-- core/runtime.lua — Pack loader, state factory, action executor, hook dispatcher

local conditions = require("core.conditions")
local profile_mod = require("core.profile")
local inventory_mod = require("core.inventory")
local dialogue_mod = require("core.dialogue")
local scene_mod = require("core.scene")

local M = {}

local function load_lua_file(path)
  local chunk, err = loadfile(path)
  if not chunk then
    return nil, "loadfile failed (" .. path .. "): " .. tostring(err)
  end
  local ok, res = pcall(chunk)
  if not ok then
    return nil, "exec failed (" .. path .. "): " .. tostring(res)
  end
  return res, nil
end

local function mod_to_path(base_dir, mod_ref)
  if type(mod_ref) ~= "string" then return nil end
  if mod_ref:match("%.lua$") then
    return base_dir .. "/" .. mod_ref
  end
  return base_dir .. "/" .. mod_ref:gsub("%.", "/") .. ".lua"
end

function M.load_pack(pack_dir, opts)
  opts = opts or {}
  if type(pack_dir) ~= "string" or pack_dir == "" then
    return nil, "pack_dir required"
  end
  pack_dir = pack_dir:gsub("/+$", "")
  local manifest_path = pack_dir .. "/pack.lua"
  local manifest, err = load_lua_file(manifest_path)
  if not manifest then return nil, err end
  if type(manifest) ~= "table" or not manifest.id then
    return nil, "invalid pack.lua (missing id)"
  end

  local data = {}
  if type(manifest.data) == "table" then
    for key, mod_ref in pairs(manifest.data) do
      local p = mod_to_path(pack_dir, mod_ref)
      local f = io.open(p, "r")
      if f then
        f:close()
        local tbl, derr = load_lua_file(p)
        if not tbl then return nil, derr end
        data[key] = tbl
      else
        data[key] = {}
      end
    end
  end

  local lines = {}
  if manifest.lines then
    local lp = mod_to_path(pack_dir, manifest.lines)
    local f = io.open(lp, "r")
    if f then
      f:close()
      local tbl, lerr = load_lua_file(lp)
      if not tbl then return nil, lerr end
      lines = tbl
    end
  end

  local hooks = {}
  if manifest.hooks then
    local hp = mod_to_path(pack_dir, manifest.hooks)
    local f = io.open(hp, "r")
    if f then
      f:close()
      local tbl, herr = load_lua_file(hp)
      if tbl and type(tbl) == "table" then hooks = tbl end
    end
  end

  local profile_override = opts.profile or manifest.profile or "sierra"
  local prof, perr = profile_mod.load(profile_override)
  if not prof then return nil, perr end

  return {
    id = manifest.id,
    title = manifest.title or manifest.id,
    version = manifest.version or "0.1.0",
    dir = pack_dir,
    manifest = manifest,
    profile = prof,
    start_room = manifest.start_room,
    start_clock = manifest.start_clock or { day = 1, hour = 19, minute = 0 },
    modules = manifest.modules or {},
    data = data,
    lines = lines,
    hooks = hooks,
    assets = manifest.assets or "assets/",
  }, nil
end

function M.text(st, line_id)
  if not line_id then return "" end
  local lines = (st and st.pack and st.pack.lines) or {}
  if lines[line_id] ~= nil then
    return lines[line_id]
  end
  return tostring(line_id)
end

function M.call_hook(st, name, ...)
  local hooks = st and st.pack and st.pack.hooks
  if hooks and type(hooks[name]) == "function" then
    return hooks[name](st, ...)
  end
  return nil
end

function M.goto_room(st, room_id)
  local rooms = (st.pack and st.pack.data and st.pack.data.rooms) or {}
  if not rooms[room_id] then
    return false, "unknown_room:" .. tostring(room_id)
  end
  local prev = st.room_id
  st.room_id = room_id
  st.mode = "room"
  st.dialogue = nil
  local r = rooms[room_id]
  if r.chapter and st.profile and st.profile.chapter_cards then
    if st.last_chapter ~= r.chapter then
      st.chapter_card = r.chapter
      st.last_chapter = r.chapter
    end
  end
  M.call_hook(st, "on_enter_room", room_id, prev)
  return true
end

function M.say(st, line_id)
  st.subtitle = {
    line_id = line_id,
    text = M.text(st, line_id),
  }
  st.log = st.log or {}
  st.log[#st.log + 1] = { kind = "say", line_id = line_id, text = st.subtitle.text }
  return true
end

function M.exec_action(st, act)
  if type(act) ~= "table" or not act.action then
    return false, "invalid_action"
  end
  local a = act.action
  if a == "set_flag" then
    local val = act.value
    if val == nil then val = true end
    st.flags[act.flag] = val
    return true
  elseif a == "clear_flag" then
    st.flags[act.flag] = nil
    return true
  elseif a == "give" then
    return inventory_mod.add(st, act.item)
  elseif a == "take" then
    return inventory_mod.remove(st, act.item)
  elseif a == "set_var" then
    local cur = st.vars[act.name] or 0
    local op = act.op or "set"
    local val = act.value or 0
    if op == "add" then
      st.vars[act.name] = cur + val
    elseif op == "sub" then
      st.vars[act.name] = cur - val
    else
      st.vars[act.name] = val
    end
    return true
  elseif a == "say" then
    return M.say(st, act.line or act.line_id)
  elseif a == "scene" or a == "goto_scene" then
    return scene_mod.start(st, act.id)
  elseif a == "goto_room" then
    return M.goto_room(st, act.room or act.id)
  elseif a == "dialogue" then
    return dialogue_mod.start(st, act.npc, act.node)
  elseif a == "credits" then
    st.mode = "credits"
    return true
  elseif a == "end_game" then
    st.mode = "ending"
    st.ending = act.ending
    return true
  elseif a == "play_sfx" or a == "music" then
    st.last_audio = { kind = a, id = act.id }
    return true
  elseif a == "wait" then
    st.log = st.log or {}
    st.log[#st.log + 1] = { kind = "wait", sec = act.sec or 0 }
    return true
  elseif a == "hook" then
    M.call_hook(st, act.name, act.args)
    return true
  end
  return false, "unknown_action:" .. tostring(a)
end

function M.exec_actions(st, list)
  if type(list) ~= "table" then return true end
  for _, act in ipairs(list) do
    local ok, err = M.exec_action(st, act)
    if not ok then return false, err end
  end
  return true
end

function M.new_state(pack, profile_override)
  local prof = pack.profile
  if profile_override then
    local p, err = profile_mod.load(profile_override)
    if not p then error(err) end
    prof = p
  end

  local start_verb = nil
  if prof.verbs and prof.verbs[1] then
    start_verb = prof.verbs[1].id
  end

  local sc = pack.start_clock or { day = 1, hour = 19, minute = 0 }
  local st = {
    pack = pack,
    pack_id = pack.id,
    profile = prof,
    mode = "room",
    room_id = pack.start_room,
    clock = { day = sc.day or 1, hour = sc.hour or 0, minute = sc.minute or 0 },
    flags = {},
    vars = {},
    inventory = {},
    seen_topics = {},
    once_done = {},
    selected_verb = start_verb,
    selected_item = nil,
    hover_target = nil,
    subtitle = nil,
    dialogue = nil,
    scene = nil,
    chapter_card = nil,
    last_chapter = nil,
    log = {},
    _exec_actions = M.exec_actions,
    _get_text = M.text,
  }
  local mods = pack.modules or {}
  if mods.dungeon or (prof.movement == "grid" and pack.data and pack.data.dungeon) then
    local ok_d, dmod = pcall(require, "modules.dungeon")
    if ok_d and dmod and dmod.init then dmod.init(st) end
  end
  if mods.rpg or (prof.rpg and pack.data and pack.data.party) then
    local ok_r, rmod = pcall(require, "modules.rpg")
    if ok_r and rmod and rmod.init then rmod.init(st) end
  end
  return st
end

function M.reload(st)
  if not st or not st.pack or not st.pack.dir then
    return false, "no_pack_dir"
  end
  local fresh, err = M.load_pack(st.pack.dir, { profile = st.profile })
  if not fresh then return false, err end
  st.pack.data = fresh.data
  st.pack.lines = fresh.lines
  st.pack.hooks = fresh.hooks
  st.pack.modules = fresh.modules
  st.pack.manifest = fresh.manifest
  return true
end

local function list_dir_entries(dir)
  if pyro and pyro.fs and type(pyro.fs.list_dir) == "function" then
    local ok, entries = pcall(pyro.fs.list_dir, dir)
    if ok and type(entries) == "table" then
      table.sort(entries)
      return entries
    end
  end
  local out = {}
  local p = io.popen('ls -1 "' .. dir .. '" 2>/dev/null | sort')
  if not p then return out end
  for name in p:lines() do
    if name and name ~= "" then
      out[#out + 1] = name
    end
  end
  p:close()
  return out
end

function M.plugin_root()
  local info = debug.getinfo(1, "S")
  local src = info and info.source or ""
  if src:sub(1, 1) == "@" then
    src = src:sub(2)
  end
  src = src:gsub("\\", "/")
  local root = src:match("^(.*)/core/runtime%.lua$")
  if root and root ~= "" then
    return root
  end
  return "."
end

function M.sibling_plugin_roots(root)
  root = (root or M.plugin_root()):gsub("/+$", "")
  local plugins_base = root:match("^(.*)/installed/[^/]+$")
    or root:match("^(.*)/local/[^/]+$")
  if not plugins_base then
    return {}
  end
  return {
    plugins_base .. "/installed",
    plugins_base .. "/local",
  }
end

local function scan_packs_dir(dir, source, seen_ids, out, skip_dir)
  if type(dir) ~= "string" or dir == "" then return end
  dir = dir:gsub("/+$", "")
  local entries = list_dir_entries(dir)
  for _, name in ipairs(entries) do
    local cand = dir .. "/" .. name
    if (not skip_dir or cand ~= skip_dir) then
      local ppath = cand .. "/pack.lua"
      local f = io.open(ppath, "r")
      if f then
        f:close()
        local manifest = load_lua_file(ppath)
        if type(manifest) == "table" and manifest.id and not seen_ids[manifest.id] then
          seen_ids[manifest.id] = true
          out[#out + 1] = {
            id = manifest.id,
            title = manifest.title or manifest.id,
            version = manifest.version or "0.1.0",
            profile = manifest.profile or "sierra",
            dir = cand,
            source = source or "bundled",
          }
        end
      end
    end
  end
end

function M.list_packs(packs_dir, opts)
  opts = opts or {}
  local root = (opts.plugin_root or M.plugin_root()):gsub("/+$", "")
  local primary = packs_dir or (root .. "/packs")
  local out = {}
  local seen_ids = {}

  -- 1. Bundled packs inside this plugin's packs/* directory
  scan_packs_dir(primary, "bundled", seen_ids, out, nil)

  -- 2. Sibling installed/local plugin directories containing pack.lua (e.g. adventure-pack-*)
  if opts.include_siblings ~= false then
    local sib_roots = opts.sibling_roots or M.sibling_plugin_roots(root)
    for _, sr in ipairs(sib_roots) do
      scan_packs_dir(sr, "plugin", seen_ids, out, root)
    end
  end

  return out
end

local function find_hotspot(st, hs_id)
  local hs_list = (st.pack and st.pack.data and st.pack.data.hotspots) or {}
  for _, hs in ipairs(hs_list) do
    if hs.id == hs_id then
      return hs
    end
  end
  return nil
end

function M.interact(st, hotspot_id, verb)
  local hs = find_hotspot(st, hotspot_id)
  if not hs then
    return false, "unknown_hotspot:" .. tostring(hotspot_id)
  end
  if hs.room and hs.room ~= st.room_id then
    return false, "wrong_room"
  end
  if hs.once and st.once_done[hs.id] then
    return false, "already_done"
  end
  if not conditions.eval(hs.cond, st) then
    return false, "condition_failed"
  end

  local verbs = hs.verbs or {}
  local v = verb or st.selected_verb or "look"
  local spec = verbs[v] or verbs.look or verbs.use or verbs.hand or verbs.talk
  if type(spec) == "string" then
    M.say(st, spec)
  elseif type(spec) == "table" then
    if spec.npc then
      dialogue_mod.start(st, spec.npc, spec.node)
    elseif spec.scene then
      scene_mod.start(st, spec.scene)
    elseif spec.line then
      M.say(st, spec.line)
    end
  end

  if hs["then"] then
    M.exec_actions(st, hs["then"])
  end
  if hs.once then
    st.once_done[hs.id] = true
  end
  M.call_hook(st, "on_interact", hs, v)
  return true
end

function M.room_hotspots(st, room_id)
  room_id = room_id or st.room_id
  local out = {}
  local hs_list = (st.pack and st.pack.data and st.pack.data.hotspots) or {}
  for _, hs in ipairs(hs_list) do
    if hs.room == room_id and conditions.eval(hs.cond, st) then
      if not (hs.once and st.once_done[hs.id]) then
        out[#out + 1] = hs
      end
    end
  end
  return out
end

function M.room_exits(st, room_id)
  room_id = room_id or st.room_id
  local out = {}
  local exits = (st.pack and st.pack.data and st.pack.data.exits) or {}
  for _, ex in ipairs(exits) do
    if ex.from == room_id then
      out[#out + 1] = ex
    end
  end
  return out
end

return M
