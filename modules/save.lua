-- modules/save.lua — Pure-data snapshot save/load (zero coroutine serialization)
-- plus pure-Lua JSON file persistence for save slots.

local M = {}

local function shallow_copy(src)
  local out = {}
  if type(src) == "table" then
    for k, v in pairs(src) do
      if type(v) == "table" then
        out[k] = shallow_copy(v)
      elseif type(v) == "string" or type(v) == "number" or type(v) == "boolean" then
        out[k] = v
      end
    end
  end
  return out
end

local function is_array(tbl)
  if type(tbl) ~= "table" then return false end
  local count = 0
  for k in pairs(tbl) do
    if type(k) ~= "number" or k < 1 or math.floor(k) ~= k then
      return false
    end
    count = count + 1
  end
  return count == #tbl
end

local function escape_json_str(s)
  local out = { '"' }
  for i = 1, #s do
    local b = s:byte(i)
    if b == 34 then out[#out + 1] = '\\"'
    elseif b == 92 then out[#out + 1] = '\\\\'
    elseif b == 8 then out[#out + 1] = '\\b'
    elseif b == 12 then out[#out + 1] = '\\f'
    elseif b == 10 then out[#out + 1] = '\\n'
    elseif b == 13 then out[#out + 1] = '\\r'
    elseif b == 9 then out[#out + 1] = '\\t'
    elseif b < 32 then out[#out + 1] = string.format("\\u%04x", b)
    else out[#out + 1] = s:sub(i, i)
    end
  end
  out[#out + 1] = '"'
  return table.concat(out)
end

function M.encode_json(val)
  local t = type(val)
  if val == nil then return "null" end
  if t == "boolean" then return val and "true" or "false" end
  if t == "number" then
    if val ~= val or val == math.huge or val == -math.huge then return "0" end
    return tostring(val)
  end
  if t == "string" then return escape_json_str(val) end
  if t == "table" then
    if is_array(val) then
      local parts = {}
      for i = 1, #val do
        parts[i] = M.encode_json(val[i])
      end
      return "[" .. table.concat(parts, ",") .. "]"
    else
      local keys = {}
      for k, v in pairs(val) do
        if (type(k) == "string" or type(k) == "number") and v ~= nil and type(v) ~= "function" and type(v) ~= "userdata" and type(v) ~= "thread" then
          keys[#keys + 1] = k
        end
      end
      table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
      local parts = {}
      for _, k in ipairs(keys) do
        parts[#parts + 1] = escape_json_str(tostring(k)) .. ":" .. M.encode_json(val[k])
      end
      return "{" .. table.concat(parts, ",") .. "}"
    end
  end
  return "null"
end

-- Pure-Lua JSON decoder (UTF-8 safe).
local function decode_str(s, i)
  local out = {}
  i = i + 1
  local len = #s
  while i <= len do
    local c = s:sub(i, i)
    if c == '"' then
      return table.concat(out), i + 1
    elseif c == "\\" then
      local n = s:sub(i + 1, i + 1)
      if n == "n" then out[#out + 1] = "\n"; i = i + 2
      elseif n == "r" then out[#out + 1] = "\r"; i = i + 2
      elseif n == "t" then out[#out + 1] = "\t"; i = i + 2
      elseif n == '"' or n == "\\" or n == "/" then out[#out + 1] = n; i = i + 2
      elseif n == "b" then out[#out + 1] = "\b"; i = i + 2
      elseif n == "f" then out[#out + 1] = "\f"; i = i + 2
      elseif n == "u" then
        local hex = s:sub(i + 2, i + 5)
        local code = tonumber(hex, 16) or 32
        if code < 0x80 then
          out[#out + 1] = string.char(code)
        elseif code < 0x800 then
          out[#out + 1] = string.char(
            0xC0 + math.floor(code / 64),
            0x80 + (code % 64)
          )
        else
          out[#out + 1] = string.char(
            0xE0 + math.floor(code / 4096),
            0x80 + (math.floor(code / 64) % 64),
            0x80 + (code % 64)
          )
        end
        i = i + 6
      else
        error("invalid escape \\" .. n .. " at " .. i)
      end
    else
      out[#out + 1] = c
      i = i + 1
    end
  end
  error("unterminated string")
end

local function skip_ws(s, i)
  local len = #s
  while i <= len do
    local c = s:byte(i)
    if c == 32 or c == 9 or c == 10 or c == 13 then
      i = i + 1
    else
      break
    end
  end
  return i
end

local parse_val

local function parse_array(s, i)
  local arr = {}
  i = skip_ws(s, i + 1)
  if s:sub(i, i) == "]" then return arr, i + 1 end
  while i <= #s do
    local v
    v, i = parse_val(s, i)
    arr[#arr + 1] = v
    i = skip_ws(s, i)
    local c = s:sub(i, i)
    if c == "]" then return arr, i + 1 end
    if c ~= "," then error("expected ',' or ']' at " .. i) end
    i = skip_ws(s, i + 1)
  end
  error("unterminated array")
end

local function parse_object(s, i)
  local obj = {}
  i = skip_ws(s, i + 1)
  if s:sub(i, i) == "}" then return obj, i + 1 end
  while i <= #s do
    if s:sub(i, i) ~= '"' then error("expected string key at " .. i) end
    local k
    k, i = decode_str(s, i)
    i = skip_ws(s, i)
    if s:sub(i, i) ~= ":" then error("expected ':' at " .. i) end
    i = skip_ws(s, i + 1)
    local v
    v, i = parse_val(s, i)
    obj[k] = v
    i = skip_ws(s, i)
    local c = s:sub(i, i)
    if c == "}" then return obj, i + 1 end
    if c ~= "," then error("expected ',' or '}' at " .. i) end
    i = skip_ws(s, i + 1)
  end
  error("unterminated object")
end

parse_val = function(s, i)
  i = skip_ws(s, i)
  local c = s:sub(i, i)
  if c == '"' then return decode_str(s, i)
  elseif c == "{" then return parse_object(s, i)
  elseif c == "[" then return parse_array(s, i)
  elseif s:sub(i, i + 3) == "true" then return true, i + 4
  elseif s:sub(i, i + 4) == "false" then return false, i + 5
  elseif s:sub(i, i + 3) == "null" then return nil, i + 4
  else
    local num = s:match("^-?%d+%.?%d*[eE]?[+-]?%d*", i)
    if num and #num > 0 then
      local val = tonumber(num)
      if val ~= nil then return val, i + #num end
    end
    error("unexpected token at " .. i .. ": " .. s:sub(i, i + 12))
  end
end

function M.decode_json(s)
  if type(s) ~= "string" or s == "" then return nil, "empty_json" end
  local ok, val = pcall(parse_val, s, 1)
  if not ok then return nil, val end
  return val
end

-- Cross-platform text file I/O: uses pyro.fs when available (write_text creates
-- parent directories natively with zero process spawn), falling back to plain
-- io.open for headless checks without any shell calls.
function M.write_text(path, content)
  if type(path) ~= "string" or path == "" then return false, "empty_path" end
  local data = tostring(content or "")
  if pyro and pyro.fs and type(pyro.fs.write_text) == "function" then
    local ok, err = pyro.fs.write_text(path, data)
    if ok == false then return false, tostring(err or "write_failed") end
    return true, nil
  end
  local f, err = io.open(path, "w")
  if not f then return false, tostring(err) end
  local ok_w, err_w = f:write(data)
  f:close()
  if not ok_w then return false, tostring(err_w) end
  return true, nil
end

function M.read_text(path)
  if type(path) ~= "string" or path == "" then return nil, "empty_path" end
  if pyro and pyro.fs and type(pyro.fs.read_text) == "function" then
    local content = pyro.fs.read_text(path)
    if type(content) == "string" then return content, nil end
    return nil, "not_found"
  end
  local f, err = io.open(path, "r")
  if not f then return nil, tostring(err) end
  local content = f:read("*a")
  f:close()
  return content, nil
end

function M.ensure_dir(dir)
  if type(dir) ~= "string" or dir == "" then return false end
  -- No shell / process spawn: pyro.fs.write_text creates parent directories natively.
  return true
end

function M.snapshot(inst, meta)
  local actors = {}
  for id, a in pairs(inst.actors or {}) do
    actors[id] = {
      x = a.x,
      y = a.y,
      dir = a.dir,
      state = a.state,
    }
  end
  local flags = shallow_copy(inst.flags)
  local inv = {}
  for i, item in ipairs(inst.inventory or {}) do
    inv[i] = item
  end
  local blocked_counts = shallow_copy(inst._exit_blocked_count)
  local hotspot_looks = shallow_copy(inst.hotspot_looks)
  local door_uses = shallow_copy(inst.door_uses)
  local door_frames = shallow_copy(inst.door_frames)
  local dialog_history = nil
  if inst.dialog and type(inst.dialog.history) == "table" and #inst.dialog.history > 0 then
    dialog_history = {}
    for i, entry in ipairs(inst.dialog.history) do
      if type(entry) == "table" then
        dialog_history[i] = shallow_copy(entry)
      end
    end
  end
  local autonomy_state = nil
  if inst.autonomy then
    autonomy_state = {
      clock = inst.autonomy.clock or 0,
      last_object_visit = shallow_copy(inst.autonomy.last_object_visit),
      last_room_line_t = inst.autonomy.last_room_line_t,
      line_bags = shallow_copy(inst.autonomy.line_bags),
    }
  end
  local now_str = (os and type(os.date) == "function") and os.date("%Y-%m-%d %H:%M") or ""
  local now_ts = (os and type(os.time) == "function") and os.time() or 0
  return {
    version = 2,
    room_id = inst.room and inst.room.id or nil,
    room_title = (meta and meta.room_title) or (inst.room and (inst.room.title or inst.room.id)) or "",
    saved_at = (meta and meta.saved_at) or now_str,
    timestamp = (meta and meta.timestamp) or now_ts,
    game_uptime_s = inst.game_uptime_s or 0,
    actors = actors,
    flags = flags,
    inventory = inv,
    exit_blocked_count = blocked_counts,
    hotspot_looks = hotspot_looks,
    door_uses = door_uses,
    door_frames = door_frames,
    dialog_history = dialog_history,
    autonomy = autonomy_state,
    world_state = (inst.world_state and type(inst.world_state.export_state) == "function") and inst.world_state:export_state() or nil,
    modal_play = (inst.modal_play and type(inst.modal_play.export_state) == "function") and inst.modal_play:export_state() or nil,
  }
end

function M.restore(inst, snap)
  if type(snap) ~= "table" or not snap.room_id then
    return false, "invalid_snapshot"
  end
  if inst.dialog and type(inst.dialog.cancel) == "function" then
    inst.dialog:cancel({ clear_npc = true, clear_mouths = true })
  else
    inst.active_talk_npc = nil
    if type(inst.cancel_pending_talk_turn) == "function" then
      inst:cancel_pending_talk_turn()
    end
    if inst.dialog then
      inst.dialog:finish()
    end
  end
  if inst.intro_card and type(inst.intro_card.cancel) == "function" then
    inst.intro_card:cancel()
  end
  if inst.cutscene and type(inst.cutscene.cancel) == "function" then
    inst.cutscene:cancel()
  end
  -- Restore data state BEFORE start_room so on_enter_room hooks see the loaded flags/inventory.
  inst.flags = shallow_copy(snap.flags)
  inst.inventory = {}
  if snap.inventory then
    for i, item in ipairs(snap.inventory) do
      inst.inventory[i] = item
    end
  end
  inst._exit_blocked_count = shallow_copy(snap.exit_blocked_count)
  if inst.hotspot_looks ~= nil or snap.hotspot_looks ~= nil then
    inst.hotspot_looks = shallow_copy(snap.hotspot_looks)
  end
  if inst.door_uses ~= nil or snap.door_uses ~= nil then
    inst.door_uses = shallow_copy(snap.door_uses)
  end
  if inst.world_state and type(inst.world_state.import_state) == "function" and snap.world_state ~= nil then
    inst.world_state:import_state(snap.world_state)
  end
  if inst.modal_play and type(inst.modal_play.import_state) == "function" and snap.modal_play ~= nil then
    inst.modal_play:import_state(snap.modal_play)
  end
  if inst.rooms and inst.rooms[snap.room_id] then
    inst:start_room(snap.room_id, { skip_sync = (snap.world_state ~= nil) })
  end
  if snap.actors then
    for id, st in pairs(snap.actors) do
      local a = inst.actors and inst.actors[id]
      if not a and inst.actor_defs and inst.actor_defs[id] and type(inst.spawn_actor) == "function" then
        a = inst:spawn_actor(id, { x = st.x, y = st.y, dir = st.dir })
      end
      if a then
        a.x = st.x or a.x
        a.y = st.y or a.y
        a:set_state("idle", st.dir or a.dir)
        if a.queue and type(a.queue.clear) == "function" then
          a.queue:clear()
        end
      end
    end
  end
  -- Restore door frames after start_room (on_enter_room resets them to 0).
  if snap.door_frames and inst.door_frames then
    for did, df in pairs(snap.door_frames) do
      inst.door_frames[did] = df
    end
  end
  if inst.dialog and type(snap.dialog_history) == "table" then
    inst.dialog.history = {}
    for i, entry in ipairs(snap.dialog_history) do
      if type(entry) == "table" then
        inst.dialog.history[i] = shallow_copy(entry)
      end
    end
  end
  if inst.autonomy and type(snap.autonomy) == "table" then
    inst.autonomy.clock = tonumber(snap.autonomy.clock) or inst.autonomy.clock
    if type(snap.autonomy.last_object_visit) == "table" then
      inst.autonomy.last_object_visit = shallow_copy(snap.autonomy.last_object_visit)
    end
    inst.autonomy.last_room_line_t = snap.autonomy.last_room_line_t
    if type(snap.autonomy.line_bags) == "table" then
      inst.autonomy.line_bags = shallow_copy(snap.autonomy.line_bags)
    end
  end
  if snap.game_uptime_s ~= nil then
    inst.game_uptime_s = tonumber(snap.game_uptime_s) or 0
  end
  if inst.inventory_drawer and type(inst.inventory_drawer.reset_ui) == "function" then
    inst.inventory_drawer:reset_ui()
  end
  return true
end

function M.save_to_file(inst, path, meta)
  if not path or path == "" then return false, "empty_path" end
  local snap = M.snapshot(inst, meta)
  local encoded = M.encode_json(snap)
  local ok_w, err_w = M.write_text(path, encoded .. "\n")
  if not ok_w then return false, tostring(err_w) end
  return true, snap
end

function M.read_file(path)
  if not path or path == "" then return nil, "empty_path" end
  local content, err = M.read_text(path)
  if not content then return nil, tostring(err) end
  local snap, dec_err = M.decode_json(content)
  if not snap then return nil, tostring(dec_err) end
  return snap
end

function M.load_from_file(inst, path)
  local snap, err = M.read_file(path)
  if not snap then return false, err end
  local ok, rerr = M.restore(inst, snap)
  if not ok then return false, rerr end
  return true, snap
end

function M.read_slot_meta(path)
  local snap = M.read_file(path)
  if type(snap) ~= "table" or not snap.room_id then
    return nil
  end
  return {
    exists = true,
    room_id = snap.room_id,
    room_title = snap.room_title or snap.room_id,
    saved_at = snap.saved_at or "",
    timestamp = snap.timestamp or 0,
  }
end

return M
