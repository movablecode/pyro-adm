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

local function room_camera(room)
  return room and room.scale and room.scale.camera or nil
end

local function polygon_far_y(poly, horizon_y)
  local min_y = nil
  if poly then
    for i = 1, #poly do
      local py = poly[i][2]
      if py > horizon_y + 1 and (not min_y or py < min_y) then
        min_y = py
      end
    end
  end
  return min_y or (horizon_y + 1)
end

--- Compute the reference floor target (x_cm, z_cm) for a screen click (px, py).
--- If (px, py) is at or above the horizon, clamp y to the floor polygon's far edge
--- so the target stays at the same screen x on the farthest floor depth.
function M.click_floor_point(px, py, room)
  local cam = room_camera(room)
  if not cam then return nil end
  local p = projection.params(cam)
  if not p then return nil end
  local ref_y = py
  if ref_y <= p.horizon_y + 1 then
    ref_y = polygon_far_y(room.walk_area, p.horizon_y)
  end
  local fx, fz = projection.screen_to_floor(px, ref_y, p)
  return fx, fz, ref_y
end

--- Clamp a floor point (fx, fz) to the nearest point on `poly` measured in floor cm.
function M.clamp_floor_point_to_polygon(fx, fz, poly, cam)
  if not poly or #poly < 3 or not cam then return nil end
  local p = projection.params(cam)
  if not p then return nil end
  local best_cx, best_cz = nil, nil
  local best_d2 = math.huge
  local j = #poly
  for i = 1, #poly do
    local p1y = poly[j][2] > p.horizon_y + 1 and poly[j][2] or (p.horizon_y + 1)
    local p2y = poly[i][2] > p.horizon_y + 1 and poly[i][2] or (p.horizon_y + 1)
    local ax, az = projection.screen_to_floor(poly[j][1], p1y, p)
    local bx, bz = projection.screen_to_floor(poly[i][1], p2y, p)
    if ax and bx then
      local cx, cz = closest_point_on_segment(fx, fz, ax, az, bx, bz)
      local d2 = (fx - cx) * (fx - cx) + (fz - cz) * (fz - cz)
      if d2 < best_d2 then
        best_d2 = d2
        best_cx, best_cz = cx, cz
      end
    end
    j = i
  end
  if not best_cx then return nil end
  return projection.floor_to_screen(best_cx, best_cz, p)
end

function M.clamp_to_polygon_on_floor(px, py, poly, cam)
  if not poly or #poly < 3 then return px, py end
  local p = projection.params(cam)
  if not p then return M.clamp_to_polygon(px, py, poly) end
  if py > p.horizon_y + 1 and M.point_in_polygon(px, py, poly) then
    return px, py
  end
  local ref_y = (py > p.horizon_y + 1) and py or polygon_far_y(poly, p.horizon_y)
  local fx, fz = projection.screen_to_floor(px, ref_y, p)
  if not fx then return M.clamp_to_polygon(px, py, poly) end
  local sx, sy = M.clamp_floor_point_to_polygon(fx, fz, poly, p)
  if not sx then return M.clamp_to_polygon(px, py, poly) end
  return math.floor(sx + 0.5), math.floor(sy + 0.5)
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

local function point_in_ellipse(px, py, e)
  local rx, ry = e.rx or 0, e.ry or 0
  if rx <= 0 or ry <= 0 then return false end
  local dx = (px - e.x) / rx
  local dy = (py - e.y) / ry
  return (dx * dx + dy * dy) <= 1.0
end

local function point_in_obstacle(px, py, ob)
  if ob.kind == "ellipse" then
    return point_in_ellipse(px, py, ob)
  end
  return point_in_rect(px, py, ob)
end

M.point_in_rect = point_in_rect
M.point_in_ellipse = point_in_ellipse
M.point_in_obstacle = point_in_obstacle

-- Default standing character elliptical floor footprint at depth_scale = 1.0.
-- Sized so sprite widths do not visibly overlap when passing at the same depth
-- and so passing in front/behind uses a clear depth offset.
-- Overridable per room via `room.walk_around = { footprint_rx, footprint_ry, prefer_depth, depth_bias }`
-- or per actor via `actor.footprint_rx` / `actor.footprint_ry` / `actor.footprint`.
M.DEFAULT_FOOTPRINT_RX = 125
M.DEFAULT_FOOTPRINT_RY = 48
M.DEFAULT_DEPTH_PREFER = true
M.DEFAULT_DEPTH_BIAS = 0.65

function M.is_actor_standing(a)
  if not a then return false end
  if a.visible == false or a.hidden == true then return false end
  return a.state ~= "walk"
end

function M.actor_footprint(a, room)
  if not a or a.footprint == false then return nil end
  local scale = (room and room.scale) and M.depth_scale(a.y, room.scale) or 1.0
  local wa = room and type(room.walk_around) == "table" and room.walk_around or nil
  local base_rx = (type(a.footprint) == "table" and tonumber(a.footprint.rx))
    or tonumber(a.footprint_rx)
    or (wa and tonumber(wa.footprint_rx))
    or M.DEFAULT_FOOTPRINT_RX
  local base_ry = (type(a.footprint) == "table" and tonumber(a.footprint.ry))
    or tonumber(a.footprint_ry)
    or (wa and tonumber(wa.footprint_ry))
    or M.DEFAULT_FOOTPRINT_RY
  local rx = base_rx * scale
  local ry = base_ry * scale
  if rx <= 0 or ry <= 0 then return nil end
  return {
    kind = "ellipse",
    id = a.id,
    x = a.x,
    y = a.y,
    rx = rx,
    ry = ry,
  }
end

function M.collect_actor_footprints(actors, exclude_actor, room)
  if type(actors) ~= "table" then return nil end
  local out = nil
  local ex_id = exclude_actor and exclude_actor.id
  for _, a in pairs(actors) do
    if a ~= exclude_actor and (not ex_id or a.id ~= ex_id) and M.is_actor_standing(a) then
      local fp = M.actor_footprint(a, room)
      if fp then
        if not out then out = {} end
        out[#out + 1] = fp
      end
    end
  end
  return out
end

function M.is_walkable(px, py, room, extra_obstacles)
  if room and room.walk_area and not M.point_in_polygon(px, py, room.walk_area) then
    return false
  end
  if room and room.obstacles then
    for _, ob in ipairs(room.obstacles) do
      if point_in_obstacle(px, py, ob) then
        return false
      end
    end
  end
  if extra_obstacles then
    for _, ob in ipairs(extra_obstacles) do
      if point_in_obstacle(px, py, ob) then
        return false
      end
    end
  end
  return true
end

local function push_out_candidates(cx, cy, ob)
  local eps = 1.0
  if ob.kind == "ellipse" then
    local cands = {}
    local rx, ry = ob.rx or 0, ob.ry or 0
    if rx <= 0 or ry <= 0 then return cands end
    local nx = (cx - ob.x) / rx
    local ny = (cy - ob.y) / ry
    local nlen = math.sqrt(nx * nx + ny * ny)
    local pad = 1.06
    if nlen > 1e-4 then
      local ux, uy = nx / nlen, ny / nlen
      cands[#cands + 1] = { ob.x + ux * (rx * pad + eps), ob.y + uy * (ry * pad + eps) }
    end
    cands[#cands + 1] = { ob.x - (rx * pad + eps), ob.y }
    cands[#cands + 1] = { ob.x + (rx * pad + eps), ob.y }
    cands[#cands + 1] = { ob.x, ob.y - (ry * pad + eps) }
    cands[#cands + 1] = { ob.x, ob.y + (ry * pad + eps) }
    return cands
  end
  return {
    { ob.x - eps, cy },
    { ob.x + ob.w + eps, cy },
    { cx, ob.y - eps },
    { cx, ob.y + ob.h + eps },
  }
end

function M.clamp_to_walkable(px, py, room, extra_obstacles)
  if not room then return px, py end
  if M.is_walkable(px, py, room, extra_obstacles) then return px, py end
  local cx, cy = px, py
  if room.walk_area and #room.walk_area >= 3 and not M.point_in_polygon(cx, cy, room.walk_area) then
    cx, cy = M.clamp_to_polygon(cx, cy, room.walk_area)
  end
  if M.is_walkable(cx, cy, room, extra_obstacles) then return cx, cy end
  -- If inside an obstacle or footprint, push out to the nearest walkable point just outside its boundary.
  local has_obs = (room.obstacles and #room.obstacles > 0) or (extra_obstacles and #extra_obstacles > 0)
  if has_obs then
    local inside_ob = false
    local best_x, best_y, best_d2 = nil, nil, math.huge
    local function check_list(list)
      if not list then return end
      for _, ob in ipairs(list) do
        if point_in_obstacle(cx, cy, ob) then
          inside_ob = true
          local candidates = push_out_candidates(cx, cy, ob)
          for _, c in ipairs(candidates) do
            local ox, oy = c[1], c[2]
            if M.is_walkable(ox, oy, room, extra_obstacles) then
              local d2 = (ox - px) * (ox - px) + (oy - py) * (oy - py)
              if d2 < best_d2 then
                best_d2 = d2
                best_x, best_y = ox, oy
              end
            end
          end
        end
      end
    end
    check_list(room.obstacles)
    check_list(extra_obstacles)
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
        if M.is_walkable(ox, oy, room, extra_obstacles) then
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

--- 8-way grid A* pathfinder over `room.walk_area` minus `room.obstacles` and optional `extra_obstacles`.
--- Returns `path, found` where `found` is false if A* could not find a route and fell back to straight line.
function M.find_path(sx, sy, tx, ty, room, cell_size, extra_obstacles)
  local gx_world, gy_world = M.clamp_to_walkable(tx, ty, room, extra_obstacles)
  local has_obs = room and ((room.obstacles and #room.obstacles > 0) or (extra_obstacles and #extra_obstacles > 0))
  if not has_obs then
    return { { x = gx_world, y = gy_world } }, true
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

  -- Ensure every small ellipse footprint blocks at least the grid cell containing its center.
  local blocked_cells = nil
  if extra_obstacles then
    for _, ob in ipairs(extra_obstacles) do
      if ob.kind == "ellipse" then
        local ogx, ogy = to_grid(ob.x, ob.y)
        if not blocked_cells then blocked_cells = {} end
        blocked_cells[cell_key(ogx, ogy)] = true
      end
    end
  end

  local function cell_walkable(gx, gy)
    if blocked_cells and blocked_cells[cell_key(gx, gy)] then
      return false
    end
    local wx, wy = to_world(gx, gy)
    return M.is_walkable(wx, wy, room, extra_obstacles)
  end

  if not cell_walkable(tgx, tgy) then
    local best_gx, best_gy, best_d = tgx, tgy, math.huge
    for dy = -2, 2 do
      for dx = -2, 2 do
        local ngx, ngy = tgx + dx, tgy + dy
        if ngx >= 0 and ngx < cols and ngy >= 0 and ngy < rows then
          if cell_walkable(ngx, ngy) then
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
    return { { x = gx_world, y = gy_world } }, true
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

  -- Prefer passing standing actors with a clear depth offset (in front or behind)
  -- when both sides of the floor polygon have room. Configurable via room.walk_around.
  local wa = room and type(room.walk_around) == "table" and room.walk_around or nil
  local prefer_depth = (wa == nil or wa.prefer_depth ~= false) and M.DEFAULT_DEPTH_PREFER
  local depth_bias = (wa and tonumber(wa.depth_bias)) or M.DEFAULT_DEPTH_BIAS
  local depth_penalty = 0
  if prefer_depth and depth_bias > 0 and extra_obstacles and #extra_obstacles > 0 then
    depth_penalty = depth_bias
  end

  local function cell_penalty(wx, wy)
    if depth_penalty <= 0 then return 0 end
    local pen = 0
    for _, ob in ipairs(extra_obstacles) do
      if ob.kind == "ellipse" and ob.rx > 0 and ob.ry > 0 then
        local dx = math.abs(wx - ob.x)
        local dy = math.abs(wy - ob.y)
        -- Softly penalize cells near the same depth band directly alongside the blocker
        -- so A* arcs smoothly in front/behind when there is floor room.
        if dx < ob.rx * 1.45 and dy < ob.ry * 1.15 then
          local t = (1 - dx / (ob.rx * 1.45)) * (1 - dy / (ob.ry * 1.15))
          pen = pen + depth_penalty * t * 1.5
        end
      end
    end
    return pen
  end

  local found_key = nil
  local iter = 0
  while #open > 0 and iter < 6000 do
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
          local is_goal = (ngx == tgx and ngy == tgy)
          if is_goal or cell_walkable(ngx, ngy) then
            local wx, wy = to_world(ngx, ngy)
            local ng = cur.g + d[3] + (is_goal and 0 or cell_penalty(wx, wy))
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
    return { { x = gx_world, y = gy_world } }, false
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
  return raw, true
end

local function nudge_to_walkable(fx_px, fy_px, room, extra_obstacles, dist2_fn)
  local rx, ry = math.floor(fx_px + 0.5), math.floor(fy_px + 0.5)
  if M.is_walkable(rx, ry, room, extra_obstacles) then
    return rx, ry
  end
  local best_x, best_y, best_d2 = nil, nil, math.huge
  local function consider(x, y)
    if M.is_walkable(x, y, room, extra_obstacles) then
      local d2 = dist2_fn(x, y)
      if d2 < best_d2 then
        best_d2, best_x, best_y = d2, x, y
      end
    end
  end
  local fx0, fx1 = math.floor(fx_px), math.ceil(fx_px)
  local fy0, fy1 = math.floor(fy_px), math.ceil(fy_px)
  consider(fx0, fy0)
  consider(fx1, fy0)
  consider(fx0, fy1)
  consider(fx1, fy1)
  if best_x then return best_x, best_y end
  for r = 1, 8 do
    for dy = -r, r do
      for dx = -r, r do
        if math.abs(dx) == r or math.abs(dy) == r then
          consider(rx + dx, ry + dy)
        end
      end
    end
    if best_x then return best_x, best_y end
  end
  return nil, nil
end

--- Choose the walkable AND reachable point (from sx,sy) nearest to click (tx,ty).
--- When the room has a camera, distance is measured on the flat floor plane in cm
--- (and clicks at/above the horizon clamp y to the floor polygon's far edge).
--- Without a camera, screen pixel distance is used.
function M.nearest_reachable(sx, sy, tx, ty, room, cell_size, extra_obstacles)
  if not room then return tx, ty end
  local cam = room_camera(room)
  local p = cam and projection.params(cam) or nil
  local ref_fx, ref_fz = nil, nil
  local ref_y = ty
  if p then
    if ref_y <= p.horizon_y + 1 then
      ref_y = polygon_far_y(room.walk_area, p.horizon_y)
    end
    ref_fx, ref_fz = projection.screen_to_floor(tx, ref_y, p)
  end

  local function dist2(ax, ay)
    if ref_fx then
      local afx, afz = projection.screen_to_floor(ax, ay, p)
      if not afx then return math.huge end
      local dx, dz = afx - ref_fx, afz - ref_fz
      return dx * dx + dz * dz
    end
    local dx, dy = ax - tx, ay - ty
    return dx * dx + dy * dy
  end

  local has_obs = (room.obstacles and #room.obstacles > 0) or (extra_obstacles and #extra_obstacles > 0)

  -- 1. Direct candidate: click itself if walkable, else exact floor-distance polygon clamp.
  local cx, cy = nil, nil
  if M.is_walkable(tx, ty, room, extra_obstacles) then
    cx, cy = tx, ty
  elseif room.walk_area and #room.walk_area >= 3 and not M.point_in_polygon(tx, ty, room.walk_area) then
    if ref_fx then
      local fx_s, fy_s = M.clamp_floor_point_to_polygon(ref_fx, ref_fz, room.walk_area, p)
      if fx_s then
        cx, cy = nudge_to_walkable(fx_s, fy_s, room, extra_obstacles, dist2)
      end
    else
      local px_c, py_c = M.clamp_to_polygon(tx, ty, room.walk_area)
      cx, cy = nudge_to_walkable(px_c, py_c, room, extra_obstacles, dist2)
    end
  end

  -- 2. If candidate is walkable and either there are no obstacles or find_path reaches it, accept it.
  if cx and cy and M.is_walkable(cx, cy, room, extra_obstacles) then
    if not has_obs then
      return cx, cy
    end
    local _, found = M.find_path(sx, sy, cx, cy, room, cell_size, extra_obstacles)
    if found then
      return cx, cy
    end
  end

  -- 3. Fallback when inside an obstacle/footprint or cut off: BFS over the same grid find_path uses.
  if not has_obs then
    return M.clamp_to_walkable(tx, ty, room, extra_obstacles)
  end
  cell_size = cell_size or room.cell_size or 20
  local w = room.width or 1280
  local h = room.height or 720
  local cols = math.max(1, math.floor(w / cell_size))
  local rows = math.max(1, math.floor(h / cell_size))

  local function to_grid(x, y)
    return math.max(0, math.min(cols - 1, math.floor(x / cell_size))),
           math.max(0, math.min(rows - 1, math.floor(y / cell_size)))
  end
  local function to_world(gx, gy)
    return gx * cell_size + cell_size * 0.5, gy * cell_size + cell_size * 0.5
  end

  local blocked_cells = nil
  if extra_obstacles then
    for _, ob in ipairs(extra_obstacles) do
      if ob.kind == "ellipse" then
        local ogx, ogy = to_grid(ob.x, ob.y)
        if not blocked_cells then blocked_cells = {} end
        blocked_cells[cell_key(ogx, ogy)] = true
      end
    end
  end
  local function cell_walkable(gx, gy)
    if blocked_cells and blocked_cells[cell_key(gx, gy)] then
      return false
    end
    local wx, wy = to_world(gx, gy)
    return M.is_walkable(wx, wy, room, extra_obstacles)
  end

  local sgx, sgy = to_grid(sx, sy)
  local start_k = cell_key(sgx, sgy)
  local visited = { [start_k] = true }
  local queue = { { gx = sgx, gy = sgy } }
  local q_head = 1
  local dirs = {
    { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 },
    { 1, 1 }, { -1, 1 }, { 1, -1 }, { -1, -1 },
  }

  local best_wx, best_wy, best_d2 = nil, nil, math.huge
  while q_head <= #queue do
    local cur = queue[q_head]
    q_head = q_head + 1
    local wx, wy = to_world(cur.gx, cur.gy)
    if M.is_walkable(wx, wy, room, extra_obstacles) then
      local d2 = dist2(wx, wy)
      if d2 < best_d2 then
        best_d2, best_wx, best_wy = d2, wx, wy
      end
    end
    for _, d in ipairs(dirs) do
      local ngx, ngy = cur.gx + d[1], cur.gy + d[2]
      if ngx >= 0 and ngx < cols and ngy >= 0 and ngy < rows then
        local nk = cell_key(ngx, ngy)
        if not visited[nk] and cell_walkable(ngx, ngy) then
          visited[nk] = true
          queue[#queue + 1] = { gx = ngx, gy = ngy }
        end
      end
    end
  end

  if not best_wx then
    return math.floor(sx + 0.5), math.floor(sy + 0.5)
  end

  -- Refine locally around best reachable cell (step 2 px within +/- cell_size)
  -- keeping only points that stay walkable and inside a visited reachable cell.
  local rx0, ry0 = best_wx, best_wy
  local half = cell_size
  for dy = -half, half, 2 do
    for dx = -half, half, 2 do
      local px_c, py_c = rx0 + dx, ry0 + dy
      local cgx, cgy = to_grid(px_c, py_c)
      if visited[cell_key(cgx, cgy)] and M.is_walkable(px_c, py_c, room, extra_obstacles) then
        local d2 = dist2(px_c, py_c)
        if d2 < best_d2 then
          best_d2, best_wx, best_wy = d2, px_c, py_c
        end
      end
    end
  end
  local out_x, out_y = nudge_to_walkable(best_wx, best_wy, room, extra_obstacles, dist2)
  return out_x or math.floor(best_wx + 0.5), out_y or math.floor(best_wy + 0.5)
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
    walk_around = def.walk_around,
    look_back_cm = def.look_back_cm, -- how much deeper an object must be to turn the back
    obstacles = def.obstacles or {},
    cell_size = def.cell_size,
    scale = def.scale,
    hotspots = def.hotspots or {},
    spawns = def.spawns or {},
    exits = def.exits or {},
    data = def.data,
  }
end

return M
