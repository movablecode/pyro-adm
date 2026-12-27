-- core/save.lua — Versioned save serializer with pack_id and schema validation (Lua 5.1)

local M = {}
M.VERSION = 1

local function escape_str(s)
  return string.format("%q", s)
end

local function dump_val(v, indent)
  local t = type(v)
  if t == "string" then return escape_str(v) end
  if t == "number" or t == "boolean" then return tostring(v) end
  if t ~= "table" then return "nil" end

  local pad = string.rep("  ", indent)
  local inner = string.rep("  ", indent + 1)
  local parts = {}

  -- Detect array part
  local is_arr = true
  local count = 0
  for k, _ in pairs(v) do
    count = count + 1
    if type(k) ~= "number" or k < 1 or math.floor(k) ~= k then
      is_arr = false
      break
    end
  end
  if is_arr and count == #v then
    for i = 1, #v do
      parts[#parts + 1] = inner .. dump_val(v[i], indent + 1)
    end
  else
    local keys = {}
    for k, _ in pairs(v) do
      if type(k) == "string" or type(k) == "number" then
        keys[#keys + 1] = k
      end
    end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    for _, k in ipairs(keys) do
      local ks = type(k) == "string" and ("[" .. escape_str(k) .. "]") or ("[" .. tostring(k) .. "]")
      parts[#parts + 1] = inner .. ks .. " = " .. dump_val(v[k], indent + 1)
    end
  end
  if #parts == 0 then return "{}" end
  return "{\n" .. table.concat(parts, ",\n") .. "\n" .. pad .. "}"
end

function M.serialize(st)
  local payload = {
    version = M.VERSION,
    pack_id = (st.pack and st.pack.id) or st.pack_id or "unknown",
    profile_id = (st.profile and st.profile.id) or "sierra",
    room_id = st.room_id,
    mode = st.mode or "room",
    clock = st.clock or { day = 1, hour = 0, minute = 0 },
    flags = st.flags or {},
    vars = st.vars or {},
    inventory = st.inventory or {},
    seen_topics = st.seen_topics or {},
    once_done = st.once_done or {},
    pos = st.pos,
    visited_cells = st.visited_cells,
    party = st.party,
  }
  return "return " .. dump_val(payload, 0) .. "\n"
end

function M.deserialize(raw)
  if type(raw) ~= "string" then return nil, "raw must be string" end
  local loader = loadstring or load
  local chunk, err = loader(raw, "save")
  if not chunk then return nil, "parse_error: " .. tostring(err) end
  if setfenv then setfenv(chunk, {}) end
  local ok, data = pcall(chunk)
  if not ok or type(data) ~= "table" then
    return nil, "eval_error: " .. tostring(data)
  end
  if type(data.version) ~= "number" or data.version > M.VERSION then
    return nil, "unsupported_version: " .. tostring(data.version)
  end
  if type(data.pack_id) ~= "string" then
    return nil, "missing_pack_id"
  end
  return data, nil
end

function M.apply(st, data)
  if not st or type(data) ~= "table" then return false, "invalid_args" end
  local expected = (st.pack and st.pack.id) or st.pack_id
  if expected and data.pack_id ~= expected then
    return false, "pack_id_mismatch: expected " .. tostring(expected) .. ", got " .. tostring(data.pack_id)
  end
  st.room_id = data.room_id or st.room_id
  st.mode = data.mode or "room"
  st.clock = data.clock or st.clock
  st.flags = data.flags or {}
  st.vars = data.vars or {}
  st.inventory = data.inventory or {}
  st.seen_topics = data.seen_topics or {}
  st.once_done = data.once_done or {}
  if data.pos ~= nil then st.pos = data.pos end
  if data.visited_cells ~= nil then st.visited_cells = data.visited_cells end
  if data.party ~= nil then st.party = data.party end
  st.dialogue = nil
  st.scene = nil
  return true
end

function M.save(st, path)
  local raw = M.serialize(st)
  local f, err = io.open(path, "w")
  if not f then return false, err end
  f:write(raw)
  f:close()
  return true
end

function M.load(path, st)
  local f, err = io.open(path, "r")
  if not f then return false, err end
  local raw = f:read("*a")
  f:close()
  local data, derr = M.deserialize(raw)
  if not data then return false, derr end
  if st then
    local ok, aerr = M.apply(st, data)
    if not ok then return false, aerr end
    return true, data
  end
  return data, nil
end

return M
