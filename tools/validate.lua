-- tools/validate.lua — Pack schema, line_id, asset existence & reachability validator
-- Usage: luajit tools/validate.lua [pack_dir]

package.path = "./?.lua;./?/init.lua;" .. package.path

local runtime = require("core.runtime")
local profile_mod = require("core.profile")

local M = {}

local function file_exists(path)
  local f = io.open(path, "r")
  if f then f:close(); return true end
  return false
end

local function is_line_ref(lines, val)
  if type(val) ~= "string" then return false end
  return lines[val] ~= nil
end

function M.validate(pack_dir)
  local errors = {}
  local warnings = {}

  local pack, err = runtime.load_pack(pack_dir)
  if not pack then
    return false, { err }, warnings
  end

  local pok, perrs = profile_mod.validate(pack.profile)
  if not pok then
    for _, e in ipairs(perrs) do errors[#errors + 1] = "profile: " .. e end
  end

  local d = pack.data or {}
  local rooms = d.rooms or {}
  local exits = d.exits or {}
  local hotspots = d.hotspots or {}
  local items = d.items or {}
  local topics = d.topics or {}
  local trees = d.dialogue_trees or {}
  local scenes = d.scenes or {}
  local lines = pack.lines or {}

  -- 1. Rooms & start_room
  if not pack.start_room or not rooms[pack.start_room] then
    errors[#errors + 1] = "missing or invalid start_room: " .. tostring(pack.start_room)
  end

  for rid, r in pairs(rooms) do
    if r.bg then
      local ap = pack.dir .. "/" .. r.bg
      if not file_exists(ap) then
        errors[#errors + 1] = "missing room bg asset: " .. ap .. " (room " .. rid .. ")"
      end
    end
  end

  -- 2. Exits & BFS reachability
  local adj = {}
  for _, ex in ipairs(exits) do
    if not rooms[ex.from] then
      errors[#errors + 1] = "exit.from unknown room: " .. tostring(ex.from)
    end
    if not rooms[ex.to] then
      errors[#errors + 1] = "exit.to unknown room: " .. tostring(ex.to)
    end
    adj[ex.from] = adj[ex.from] or {}
    adj[ex.from][#adj[ex.from] + 1] = ex.to
  end

  if pack.start_room and rooms[pack.start_room] then
    local visited = { [pack.start_room] = true }
    local queue = { pack.start_room }
    local qi = 1
    while qi <= #queue do
      local cur = queue[qi]
      qi = qi + 1
      for _, nxt in ipairs(adj[cur] or {}) do
        if not visited[nxt] then
          visited[nxt] = true
          queue[#queue + 1] = nxt
        end
      end
    end
    for rid, _ in pairs(rooms) do
      if not visited[rid] then
        warnings[#warnings + 1] = "unreachable room from start_room: " .. rid
      end
    end
  end

  -- 3. Hotspots
  for _, hs in ipairs(hotspots) do
    if not hs.id then errors[#errors + 1] = "hotspot missing id" end
    if hs.room and not rooms[hs.room] then
      errors[#errors + 1] = "hotspot " .. tostring(hs.id) .. " references unknown room: " .. tostring(hs.room)
    end
    for vname, spec in pairs(hs.verbs or {}) do
      if type(spec) == "string" and not is_line_ref(lines, spec) then
        errors[#errors + 1] = "hotspot " .. tostring(hs.id) .. ".verbs." .. vname .. " missing line_id: " .. spec
      elseif type(spec) == "table" and spec.scene and not scenes[spec.scene] then
        errors[#errors + 1] = "hotspot " .. tostring(hs.id) .. ".verbs." .. vname .. " unknown scene: " .. spec.scene
      end
    end
  end

  -- 4. Items
  for iid, it in pairs(items) do
    if it.desc and not is_line_ref(lines, it.desc) then
      errors[#errors + 1] = "item " .. iid .. ".desc missing line_id: " .. tostring(it.desc)
    end
    if it.icon then
      local ip = pack.dir .. "/" .. it.icon
      if not file_exists(ip) then
        errors[#errors + 1] = "missing item icon asset: " .. ip .. " (item " .. iid .. ")"
      end
    end
  end

  -- 5. Topics & dialogue trees
  for _, t in ipairs(topics) do
    if t.label and not is_line_ref(lines, t.label) then
      errors[#errors + 1] = "topic " .. tostring(t.id) .. ".label missing line_id: " .. tostring(t.label)
    end
    for _, lid in ipairs(t.lines or {}) do
      if not is_line_ref(lines, lid) then
        errors[#errors + 1] = "topic " .. tostring(t.id) .. " missing line_id: " .. tostring(lid)
      end
    end
  end
  for nid, node in pairs(trees) do
    if node.prompt and not is_line_ref(lines, node.prompt) then
      errors[#errors + 1] = "dialogue_tree " .. nid .. ".prompt missing line_id: " .. tostring(node.prompt)
    end
    for _, ch in ipairs(node.choices or {}) do
      if ch.label and not is_line_ref(lines, ch.label) then
        errors[#errors + 1] = "dialogue_tree " .. nid .. " choice missing line_id: " .. tostring(ch.label)
      end
      if ch["goto"] and ch["goto"] ~= "end" and not trees[ch["goto"]] then
        errors[#errors + 1] = "dialogue_tree " .. nid .. " choice goto unknown node: " .. tostring(ch["goto"])
      end
    end
  end

  -- 6. Scenes
  for sid, sc in pairs(scenes) do
    for _, f in ipairs(sc.frames or {}) do
      if f.image then
        local fp = pack.dir .. "/" .. f.image
        if not file_exists(fp) then
          errors[#errors + 1] = "missing scene frame asset: " .. fp .. " (scene " .. sid .. ")"
        end
      end
    end
    for _, lid in ipairs(sc.lines or {}) do
      if not is_line_ref(lines, lid) then
        errors[#errors + 1] = "scene " .. sid .. " missing line_id: " .. tostring(lid)
      end
    end
    if sc.prompt and not is_line_ref(lines, sc.prompt) then
      errors[#errors + 1] = "scene " .. sid .. ".prompt missing line_id: " .. tostring(sc.prompt)
    end
  end

  return #errors == 0, errors, warnings
end

if arg and arg[0] and arg[0]:match("validate%.lua$") then
  local target = arg[1] or "packs/smoke"
  local ok, errs, warns = M.validate(target)
  print("VALIDATE " .. target .. ": " .. (ok and "PASS" or "FAIL") .. " (errors=" .. #errs .. " warnings=" .. #warns .. ")")
  for _, e in ipairs(errs) do print("  ERROR: " .. e) end
  for _, w in ipairs(warns) do print("  WARN:  " .. w) end
  os.exit(ok and 0 or 1)
end

return M
