-- tools/audit.lua — Unused line_id and asset auditor for pyro-adventure packs
-- Usage: luajit tools/audit.lua [pack_dir]

package.path = "./?.lua;./?/init.lua;" .. package.path

local runtime = require("core.runtime")

local M = {}

local function list_files(dir, prefix, out)
  out = out or {}
  prefix = prefix or ""
  local p = io.popen('find "' .. dir .. '" -type f 2>/dev/null | sort')
  if not p then return out end
  for line in p:lines() do
    local rel = line:sub(#dir + 2)
    if rel ~= "" then
      out[#out + 1] = prefix ~= "" and (prefix .. "/" .. rel) or rel
    end
  end
  p:close()
  return out
end

local function collect_refs(tbl, used_lines, used_assets, lines_db)
  if type(tbl) ~= "table" then return end
  for _, v in pairs(tbl) do
    if type(v) == "string" then
      if lines_db[v] ~= nil then
        used_lines[v] = true
      end
      if v:match("^assets/") then
        used_assets[v] = true
      end
    elseif type(v) == "table" then
      collect_refs(v, used_lines, used_assets, lines_db)
    end
  end
end

function M.audit(pack_dir)
  local pack, err = runtime.load_pack(pack_dir)
  if not pack then
    return nil, err
  end
  local lines_db = pack.lines or {}
  local used_lines = {}
  local used_assets = {}
  collect_refs(pack.data, used_lines, used_assets, lines_db)

  local total_lines = 0
  local used_line_count = 0
  local unused_lines = {}
  for lid, _ in pairs(lines_db) do
    total_lines = total_lines + 1
    if used_lines[lid] then
      used_line_count = used_line_count + 1
    else
      unused_lines[#unused_lines + 1] = lid
    end
  end
  table.sort(unused_lines)

  local asset_root = pack.dir .. "/assets"
  local all_assets = list_files(asset_root, "assets", {})
  local used_asset_count = 0
  local unused_assets = {}
  for _, rel in ipairs(all_assets) do
    if used_assets[rel] then
      used_asset_count = used_asset_count + 1
    else
      unused_assets[#unused_assets + 1] = rel
    end
  end
  table.sort(unused_assets)

  return {
    pack_id = pack.id,
    total_lines = total_lines,
    used_lines = used_line_count,
    unused_lines = unused_lines,
    total_assets = #all_assets,
    used_assets = used_asset_count,
    unused_assets = unused_assets,
  }, nil
end

if arg and arg[0] and arg[0]:match("audit%.lua$") then
  local target = arg[1] or "packs/smoke"
  local rep, err = M.audit(target)
  if not rep then
    io.stderr:write("AUDIT ERROR: " .. tostring(err) .. "\n")
    os.exit(1)
  end
  print(string.format(
    "AUDIT %s: lines=%d/%d unused_lines=%d assets=%d/%d unused_assets=%d",
    target, rep.used_lines, rep.total_lines, #rep.unused_lines,
    rep.used_assets, rep.total_assets, #rep.unused_assets
  ))
  for _, lid in ipairs(rep.unused_lines) do print("  UNUSED LINE:  " .. lid) end
  for _, ap in ipairs(rep.unused_assets) do print("  UNUSED ASSET: " .. ap) end
  os.exit(0)
end

return M
