-- modules/world.lua — Room loader, walk_area polygon checks/clamping, and depth scaling.
-- Shared single source of truth usable by both ADM runtime and ADMEX authoring tools.

local projection = require("modules.projection")

local M = {}

function M.point_in_polygon(px, py, poly)
  if not poly or #poly < 3 then return true end
  local inside = false
  local j = #poly
  for i = 1, #poly do
    local xi, yi = poly[i][1], poly[i][2]
    local xj, yj = poly[j][1], poly[j][2]
    local intersect = ((yi > py) ~= (yj > py))
      and (px < (xj - xi) * (py - yi) / ((yj - yi) == 0 and 1e-9 or (yj - yi)) + xi)
    if intersect then inside = not inside end
    j = i
  end
  return inside
end

local function closest_point_on_segment(px, py, ax, ay, bx, by)
  local dx, dy = bx - ax, by - ay
  local len2 = dx * dx + dy * dy
  if len2 == 0 then return ax, ay end
  local t = ((px - ax) * dx + (py - ay) * dy) / len2
  if t < 0 then t = 0 elseif t > 1 then t = 1 end
  return ax + t * dx, ay + t * dy
end

function M.clamp_to_polygon(px, py, poly)
  if not poly or #poly < 3 then return px, py end
  if M.point_in_polygon(px, py, poly) then
    return px, py
  end
  local best_x, best_y = poly[1][1], poly[1][2]
  local best_d2 = math.huge
  local j = #poly
  for i = 1, #poly do
    local ax, ay = poly[j][1], poly[j][2]
    local bx, by = poly[i][1], poly[i][2]
    local cx, cy = closest_point_on_segment(px, py, ax, ay, bx, by)
    local d2 = (px - cx) * (px - cx) + (py - cy) * (py - cy)
    if d2 < best_d2 then
      best_d2 = d2
      best_x, best_y = cx, cy
    end
    j = i
  end
  return math.floor(best_x + 0.5), math.floor(best_y + 0.5)
end

function M.depth_scale(y, scale_cfg)
  if not scale_cfg then return 1.0 end
  if scale_cfg.mode == "camera" or scale_cfg.camera then
    return projection.scale(y, scale_cfg)
  end
  local y_far = scale_cfg.y_far or 360
  local y_near = scale_cfg.y_near or 680
  local s_far = scale_cfg.s_far or 0.75
  local s_near = scale_cfg.s_near or 1.0
  if y_near <= y_far then return 1.0 end
  local t = (y - y_far) / (y_near - y_far)
  if t < 0 then t = 0 elseif t > 1 then t = 1 end
  return s_far + (s_near - s_far) * t
end

local function point_in_rect(px, py, r)
  return px >= r.x and px <= r.x + r.w and py >= r.y and py <= r.y + r.h
end

M.point_in_rect = point_in_rect

function M.is_walkable(px, py, room)
  if room and room.walk_area and not M.point_in_polygon(px, py, room.walk_area) then
    return false
  end
  if room and room.obstacles then
    for _, ob in ipairs(room.obstacles) do
      if point_in_rect(px, py, ob) then
        return false
      end
    end
  end
  return true
end

function M.clamp_to_walkable(px, py, room)
  if not room then return px, py end
  if M.is_walkable(px, py, room) then return px, py end
  local cx, cy = px, py
  if room.walk_area and #room.walk_area >= 3 and not M.point_in_polygon(cx, cy, room.walk_area) then
    cx, cy = M.clamp_to_polygon(cx, cy, room.walk_area)
  end
  if M.is_walkable(cx, cy, room) then return cx, cy end
  -- If inside an obstacle, push out to the nearest walkable point just outside its boundary.
  if room.obstacles and #room.obstacles > 0 then
    local inside_ob = false
    local eps = 1.0
    local best_x, best_y, best_d2 = nil, nil, math.huge
    for _, ob in ipairs(room.obstacles) do
      if point_in_rect(cx, cy, ob) then
        inside_ob = true
        local candidates = {
          { ob.x - eps, cy },
          { ob.x + ob.w + eps, cy },
          { cx, ob.y - eps },
          { cx, ob.y + ob.h + eps },
        }
        for _, c in ipairs(candidates) do
          local ox, oy = c[1], c[2]
          if M.is_walkable(ox, oy, room) then
            local d2 = (ox - px) * (ox - px) + (oy - py) * (oy - py)
            if d2 < best_d2 then
              best_d2 = d2
              best_x, best_y = ox, oy
            end
          end
        end
      end
    end
    if not inside_ob then
      return cx, cy
    end
    if best_x then
      return math.floor(best_x + 0.5), math.floor(best_y + 0.5)
    end
    -- Fallback: radial search around clamped point
    for r = 4, 200, 4 do
      for a = 0, 15 do
        local ang = a * (math.pi * 2 / 16)
        local ox = cx + math.cos(ang) * r
        local oy = cy + math.sin(ang) * r
        if M.is_walkable(ox, oy, room) then
          return math.floor(ox + 0.5), math.floor(oy + 0.5)
        end
      end
    end
  end
  return cx, cy
end

local function cell_key(gx, gy)
  return gx * 10000 + gy
end

--- 8-way grid A* pathfinder over `room.walk_area` minus `room.obstacles`.
function M.find_path(sx, sy, tx, ty, room, cell_size)
  local gx_world, gy_world = M.clamp_to_walkable(tx, ty, room)
  if not room or not room.obstacles or #room.obstacles == 0 then
    return { { x = gx_world, y = gy_world } }
  end
  cell_size = cell_size or 20
  local w = room.width or 1280
  local h = room.height or 720
  local cols = math.max(1, math.floor(w / cell_size))
  local rows = math.max(1, math.floor(h / cell_size))

  local function to_grid(x, y)
    local gx = math.max(0, math.min(cols - 1, math.floor(x / cell_size)))
    local gy = math.max(0, math.min(rows - 1, math.floor(y / cell_size)))
    return gx, gy
  end
  local function to_world(gx, gy)
    return gx * cell_size + cell_size * 0.5, gy * cell_size + cell_size * 0.5
  end

  local sgx, sgy = to_grid(sx, sy)
  local tgx, tgy = to_grid(gx_world, gy_world)

  local wx0, wy0 = to_world(tgx, tgy)
  if not M.is_walkable(wx0, wy0, room) then
    local best_gx, best_gy, best_d = tgx, tgy, math.huge
    for dy = -2, 2 do
      for dx = -2, 2 do
        local ngx, ngy = tgx + dx, tgy + dy
        if ngx >= 0 and ngx < cols and ngy >= 0 and ngy < rows then
          local wx, wy = to_world(ngx, ngy)
          if M.is_walkable(wx, wy, room) then
            local d = dx * dx + dy * dy
            if d < best_d then
              best_d, best_gx, best_gy = d, ngx, ngy
            end
          end
        end
      end
    end
    tgx, tgy = best_gx, best_gy
  end

  if sgx == tgx and sgy == tgy then
    return { { x = gx_world, y = gy_world } }
  end

  local open = { { gx = sgx, gy = sgy, g = 0, f = math.abs(tgx - sgx) + math.abs(tgy - sgy) } }
  local open_map = { [cell_key(sgx, sgy)] = true }
  local g_score = { [cell_key(sgx, sgy)] = 0 }
  local came_from = {}
  local closed = {}

  local dirs = {
    { 1, 0, 1.0 }, { -1, 0, 1.0 }, { 0, 1, 1.0 }, { 0, -1, 1.0 },
    { 1, 1, 1.414 }, { -1, 1, 1.414 }, { 1, -1, 1.414 }, { -1, -1, 1.414 },
  }

  local found_key = nil
  local iter = 0
  while #open > 0 and iter < 4000 do
    iter = iter + 1
    local best_i = 1
    for i = 2, #open do
      if open[i].f < open[best_i].f then best_i = i end
    end
    local cur = table.remove(open, best_i)
    local ck = cell_key(cur.gx, cur.gy)
    open_map[ck] = nil
    if cur.gx == tgx and cur.gy == tgy then
      found_key = ck
      break
    end
    closed[ck] = true

    for _, d in ipairs(dirs) do
      local ngx, ngy = cur.gx + d[1], cur.gy + d[2]
      if ngx >= 0 and ngx < cols and ngy >= 0 and ngy < rows then
        local nk = cell_key(ngx, ngy)
        if not closed[nk] then
          local wx, wy = to_world(ngx, ngy)
          local is_goal = (ngx == tgx and ngy == tgy)
          if is_goal or M.is_walkable(wx, wy, room) then
            local ng = cur.g + d[3]
            if not g_score[nk] or ng < g_score[nk] then
              came_from[nk] = { ck = ck, gx = cur.gx, gy = cur.gy }
              g_score[nk] = ng
              local hval = math.sqrt((tgx - ngx)^2 + (tgy - ngy)^2)
              if not open_map[nk] then
                open[#open + 1] = { gx = ngx, gy = ngy, g = ng, f = ng + hval }
                open_map[nk] = true
              end
            end
          end
        end
      end
    end
  end

  if not found_key then
    return { { x = gx_world, y = gy_world } }
  end

  local raw = {}
  local k = found_key
  local gx, gy = tgx, tgy
  while k and k ~= cell_key(sgx, sgy) do
    local wx, wy = to_world(gx, gy)
    table.insert(raw, 1, { x = wx, y = wy })
    local prev = came_from[k]
    if not prev then break end
    k, gx, gy = prev.ck, prev.gx, prev.gy
  end
  if #raw > 0 then
    raw[#raw] = { x = gx_world, y = gy_world }
  end
  return raw
end

function M.new_room(def)
  assert(type(def) == "table" and def.id, "room definition requires id")
  return {
    id = def.id,
    title = def.title or def.id,
    bg = def.bg,
    width = def.width or 1280,
    height = def.height or 720,
    walk_area = def.walk_area,
    obstacles = def.obstacles or {},
    cell_size = def.cell_size,
    scale = def.scale,
    hotspots = def.hotspots or {},
    spawns = def.spawns or {},
  }
end

return M
