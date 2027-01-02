-- plugins/local/adm/modules/text_db.lua
-- Generic ADM text table loader and recursive *_id / *_ids resolver.
-- Loads pure-data Lua text tables mapping line_id -> string | { speaker?, text }.

local M = {}

local function read_text(path)
  if type(path) ~= "string" or path == "" then return nil, "invalid path" end
  local f, err = io.open(path, "r")
  if not f then return nil, err or ("cannot open " .. path) end
  local s = f:read("*a")
  f:close()
  return s
end

local function parse_lua_table(path)
  local src, rerr = read_text(path)
  if not src then return nil, rerr end
  local loader = loadstring or load
  local chunk, cerr = loader(src, "@" .. tostring(path))
  if not chunk then return nil, cerr end
  local ok, res = pcall(chunk)
  if not ok then return nil, res end
  if type(res) ~= "table" then return nil, tostring(path) .. " must return a table" end
  return res
end

function M.new(opts)
  opts = opts or {}
  local db = {
    entries = {},
    missing = {},
    warn = opts.warn,
  }

  function db:load_file(path)
    local tbl, err = parse_lua_table(path)
    if not tbl then
      if self.warn then self.warn("[text_db] failed to load " .. tostring(path) .. ": " .. tostring(err)) end
      return false, err
    end
    for k, v in pairs(tbl) do
      if type(k) == "string" then
        if type(v) == "string" then
          self.entries[k] = { text = v }
        elseif type(v) == "table" and v.text ~= nil then
          self.entries[k] = { speaker = v.speaker, text = v.text }
        end
      end
    end
    return true
  end

  function db:load_dir_from_index(index_path, scripts_dir)
    local idx, err = parse_lua_table(index_path)
    if not idx then
      if self.warn then self.warn("[text_db] failed to load index " .. tostring(index_path) .. ": " .. tostring(err)) end
      return false, err
    end
    local loaded = 0
    if type(idx.text_tables) == "table" then
      for _, fname in ipairs(idx.text_tables) do
        local ok = self:load_file(scripts_dir .. "/" .. fname)
        if ok then loaded = loaded + 1 end
      end
    end
    if type(idx.scenes) == "table" then
      for _, sc in ipairs(idx.scenes) do
        if type(sc.text) == "string" and sc.text ~= "" then
          local ok = self:load_file(scripts_dir .. "/" .. sc.text)
          if ok then loaded = loaded + 1 end
        end
      end
    end
    return loaded > 0, loaded
  end

  function db:entry(id)
    if type(id) ~= "string" then return nil end
    return self.entries[id]
  end

  function db:get(id)
    local e = self.entries[id]
    if e and e.text ~= nil then
      return e.text
    end
    if id ~= nil then
      self.missing[tostring(id)] = true
      if self.warn then self.warn("[text_db] missing text id: " .. tostring(id)) end
    end
    return tostring(id or "")
  end

  function db:speaker(id)
    local e = self.entries[id]
    return e and e.speaker or nil
  end

  function db:get_list(ids)
    local out = {}
    if type(ids) ~= "table" then return out end
    for i, id in ipairs(ids) do
      if type(id) == "table" then
        out[i] = self:get_list(id)
      else
        out[i] = self:get(id)
      end
    end
    return out
  end

  local SINGULAR_KEYS = {
    name_id = "name",
    label_id = "label",
    text_id = "text",
    say_id = "say",
    title_id = "title",
    subtitle_id = "subtitle",
    line_id = "line",
    speaker_id = "speaker",
    page_number_id = "page_number",
    close_label_id = "close_label",
    prev_label_id = "prev_label",
    next_label_id = "next_label",
    look_id = "look",
    inventory_label_id = "inventory_label",
    default_talk_text_id = "default_talk_text",
    skip_hint_id = "skip_hint",
  }
  local LIST_KEYS = {
    far_ids = "far",
    near_ids = "near",
    use_ids = "use",
    lines_ids = "lines",
    text_ids = "text",
    look_lines_ids = "look_lines",
    refusal_ids = "refusal",
    blocked_ids = "blocked",
  }

  function db:resolve_tree(node)
    if type(node) ~= "table" then return node end
    local assigns = {}
    for k, v in pairs(node) do
      if type(k) == "string" then
        local dst = SINGULAR_KEYS[k]
        if dst and type(v) == "string" then
          assigns[dst] = self:get(v)
          if k == "text_id" and node.speaker == nil and node.who == nil then
            local spk = self:speaker(v)
            if spk and spk ~= "" then assigns.speaker = spk end
          end
        end
        local ldst = LIST_KEYS[k]
        if ldst and type(v) == "table" then
          assigns[ldst] = self:get_list(v)
        end
      end
      if type(v) == "table" then
        self:resolve_tree(v)
      end
    end
    for k, v in pairs(assigns) do
      node[k] = v
    end
    return node
  end

  return db
end

return M
