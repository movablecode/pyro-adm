-- modules/dungeon.lua — First-person grid dungeon crawler module (06-first-person-rpg.md)

local conditions = require("core.conditions")
local inventory_mod = require("core.inventory")

local M = {}

local LEFT = { n = "w", w = "s", s = "e", e = "n" }
local RIGHT = { n = "e", e = "s", s = "w", w = "n" }
local BACK = { n = "s", s = "n", e = "w", w = "e" }

local function get_data(st)
  return (st and st.pack and st.pack.data and st.pack.data.dungeon) or nil
end

function M.init(st)
  local dg = get_data(st)
  if not dg then return false, "no_dungeon_data" end
  local start_cell = (st.pack and st.pack.manifest and st.pack.manifest.start_cell) or dg.start_cell or 1
  local start_facing = (st.pack and st.pack.manifest and st.pack.manifest.start_facing) or dg.start_facing or "n"
  st.pos = { cell = start_cell, facing = start_facing }
  st.visited_cells = st.visited_cells or {}
  st.visited_cells[start_cell] = true
  return true
end

function M.current_cell(st)
  local dg = get_data(st)
  if not dg or not dg.cells or not st.pos then return nil end
  return dg.cells[st.pos.cell]
end

function M.turn_left(st)
  if not st.pos then return false, "no_pos" end
  st.pos.facing = LEFT[st.pos.facing] or "n"
  return true, st.pos.facing
end

function M.turn_right(st)
  if not st.pos then return false, "no_pos" end
  st.pos.facing = RIGHT[st.pos.facing] or "n"
  return true, st.pos.facing
end

local function resolve_dir(st, dir)
  if not dir or dir == "forward" then
    return st.pos.facing
  elseif dir == "backward" then
    return BACK[st.pos.facing] or "s"
  elseif dir == "left" then
    return LEFT[st.pos.facing] or "w"
  elseif dir == "right" then
    return RIGHT[st.pos.facing] or "e"
  end
  return dir
end

function M.available_exits(st)
  local cell = M.current_cell(st)
  if not cell then return {} end
  local out = {}
  for d, ex in pairs(cell.exits or {}) do
    out[#out + 1] = { dir = d, cell = ex.cell, locked = ex.locked }
  end
  table.sort(out, function(a, b) return a.dir < b.dir end)
  return out
end

function M.move(st, dir_or_rel)
  local dg = get_data(st)
  if not dg or not dg.cells or not st.pos then
    return false, "no_dungeon"
  end
  local dir = resolve_dir(st, dir_or_rel)
  local cell = dg.cells[st.pos.cell]
  if not cell then return false, "invalid_current_cell" end

  local ex = cell.exits and cell.exits[dir]
  if not ex then
    if cell.walls and cell.walls[dir] then
      return false, "wall"
    end
    return false, "blocked"
  end

  if ex.locked then
    if type(ex.locked) == "string" then
      if not inventory_mod.has(st, ex.locked) then
        return false, "locked:" .. ex.locked
      end
    elseif type(ex.locked) == "table" then
      if not conditions.eval(ex.locked, st) then
        return false, "locked"
      end
    end
  end

  if not dg.cells[ex.cell] then
    return false, "invalid_target_cell"
  end

  st.pos.cell = ex.cell
  st.visited_cells = st.visited_cells or {}
  st.visited_cells[ex.cell] = true
  return true, ex.cell
end

function M.visited_count(st)
  local n = 0
  for _, v in pairs((st and st.visited_cells) or {}) do
    if v then n = n + 1 end
  end
  return n
end

return M
