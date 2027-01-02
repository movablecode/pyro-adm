-- modules/actions.lua — Core ADM action constructors executed through ActionQueue.

local actor_mod = require("modules.actor")
local projection = require("modules.projection")
local world = require("modules.world")

local M = {}

local ALL_WALK_DIRS = {
  "front_left", "left", "back_left",
  "back_right", "right", "front_right",
}

local STEEP_X_DEADZONE = 2.0

local function is_right_facing(dir)
  return dir == "right" or dir == "front_right" or dir == "back_right"
end

local function pick_steep_dir(dx, dy, last_dir)
  local use_right
  if math.abs(dx) <= STEEP_X_DEADZONE then
    use_right = is_right_facing(last_dir)
  else
    use_right = (dx > 0)
  end
  if dy < 0 then
    return use_right and "back_right" or "back_left"
  end
  return use_right and "front_right" or "front_left"
end

local DEFAULT_DIR_VEC = {
  right       = { 1, 0 },
  front_right = { 0.70710678, 0.70710678 },
  front       = { 0, 1 },
  front_left  = { -0.70710678, 0.70710678 },
  left        = { -1, 0 },
  back_left   = { -0.70710678, -0.70710678 },
  back        = { 0, -1 },
  back_right  = { 0.70710678, -0.70710678 },
}

local ARRIVE_TOL = 2.0
local MIN_SEG_LEN = 2.0

local function stop_idle_dir(actor, dir)
  if actor and actor.hubs then
    return actor:nearest_hub(dir)
  end
  return actor_mod.snap_idle_dir(dir)
end

local function dist_to_polygon_edge(px, py, poly)
  local best = math.huge
  local j = #poly
  for i = 1, #poly do
    local ax, ay = poly[j][1], poly[j][2]
    local bx, by = poly[i][1], poly[i][2]
    local dx, dy = bx - ax, by - ay
    local l2 = dx * dx + dy * dy
    local t = (l2 > 0) and (((px - ax) * dx + (py - ay) * dy) / l2) or 0
    if t < 0 then t = 0 elseif t > 1 then t = 1 end
    local cx, cy = ax + t * dx, ay + t * dy
    local d = math.sqrt((px - cx) * (px - cx) + (py - cy) * (py - cy))
    if d < best then best = d end
    j = i
  end
  return best
end

local function point_ok(px, py, room, eps, extra_obstacles)
  if not room then return true end
  if room.obstacles then
    for _, ob in ipairs(room.obstacles) do
      if world.point_in_obstacle(px, py, ob) then
        return false
      end
    end
  end
  if extra_obstacles then
    for _, ob in ipairs(extra_obstacles) do
      if world.point_in_obstacle(px, py, ob) then
        return false
      end
    end
  end
  if room.walk_area and #room.walk_area >= 3 then
    if world.point_in_polygon(px, py, room.walk_area) then
      return true
    end
    return dist_to_polygon_edge(px, py, room.walk_area) <= (eps or 0.5)
  end
  return true
end

local function segment_ok(ax, ay, bx, by, room, extra_obstacles)
  if not room or (not room.walk_area and (not room.obstacles or #room.obstacles == 0) and (not extra_obstacles or #extra_obstacles == 0)) then
    return true
  end
  if not point_ok(ax, ay, room, 0.5, extra_obstacles) or not point_ok(bx, by, room, 0.5, extra_obstacles) then
    return false
  end
  local dx, dy = bx - ax, by - ay
  local len = math.sqrt(dx * dx + dy * dy)
  local step = math.min(10, math.max(4, (room.cell_size or 20) * 0.5))
  local n = math.max(2, math.ceil(len / step))
  for i = 1, n - 1 do
    local t = i / n
    if not point_ok(ax + dx * t, ay + dy * t, room, 0.5, extra_obstacles) then
      return false
    end
  end
  return true
end

-- Greedy line-of-sight smoothing for multi-waypoint A* paths to prevent tiny oscillating legs.
local function smooth_path(sx, sy, path, room, extra_obstacles)
  if not path or #path <= 1 then return path end
  local out = {}
  local cx, cy = sx, sy
  local idx = 1
  while idx <= #path do
    local furthest = idx
    for j = #path, idx + 1, -1 do
      if segment_ok(cx, cy, path[j].x, path[j].y, room, extra_obstacles) then
        furthest = j
        break
      end
    end
    local wp = path[furthest]
    out[#out + 1] = wp
    cx, cy = wp.x, wp.y
    idx = furthest + 1
  end
  return out
end

local function resolve_walk_motion_exact(actor, dir)
  local motions = actor.motions
  if type(motions) ~= "table" then return nil, false end
  local exact_cid = actor_mod.clip_id("walk", dir)
  local em = motions[exact_cid]
  if type(em) == "table" then
    return em, (em.flip_x == true)
  end
  local canon_d, needs_flip = actor_mod.canonical_dir(dir)
  if needs_flip then
    local cm = motions[actor_mod.clip_id("walk", canon_d)]
    if type(cm) == "table" and cm.allow_flip ~= false and (not cm.flip_gives or cm.flip_gives == dir) then
      return cm, true
    end
  end
  return nil, false
end

local function motion_mean_unit_dir(m, flip_x, dir)
  local mp = m and m.move_px_per_frame
  if type(mp) == "table" and #mp > 0 then
    local sx, sy = 0, 0
    for _, v in ipairs(mp) do
      if type(v) == "table" then
        local vx = tonumber(v.dx) or 0
        local vy = tonumber(v.dy) or 0
        if flip_x then vx = -vx end
        sx = sx + vx
        sy = sy + vy
      end
    end
    local len = math.sqrt(sx * sx + sy * sy)
    if len > 1e-9 then
      return sx / len, sy / len, true
    end
  end
  local mc = m and m.move_cm_per_frame
  if type(mc) == "table" and #mc > 0 then
    if dir == "right" or dir == "front_right" or dir == "back_right" then
      return 1, 0, false
    end
    return -1, 0, false
  end
  local dv = DEFAULT_DIR_VEC[dir] or { 0, 1 }
  return dv[1], dv[2], false
end

local function collect_walk_dirs(actor)
  local dirs = {}
  local has_measured = false
  for _, d in ipairs(ALL_WALK_DIRS) do
    local m, fx = resolve_walk_motion_exact(actor, d)
    if m then
      local ux, uy, measured = motion_mean_unit_dir(m, fx, d)
      if measured then has_measured = true end
      dirs[#dirs + 1] = {
        dir = d,
        ux = ux,
        uy = uy,
        measured = measured,
      }
    end
  end
  return dirs, has_measured
end

-- Decompose a straight leg (sx,sy)->(tx,ty) into at most 2 straight segments along
-- available walk motion directions (angles derived from measured move_px_per_frame mean).
-- Automatically skips tiny segments and picks the in-bounds order if one order exits walk_area.
-- shortest leg (screen px) worth its own walk clip
local MIN_CLIP_LEG = 110

local function plan_segment_pair(sx, sy, tx, ty, dirs, room, last_dir, extra_obstacles)
  local dx, dy = tx - sx, ty - sy
  local dist = math.sqrt(dx * dx + dy * dy)
  if dist <= ARRIVE_TOL then
    return { { x = tx, y = ty } }
  end

  -- 1. Try single segment along any available direction
  local best_1 = nil
  local best_1_err = math.huge
  for _, d in ipairs(dirs) do
    local t = dx * d.ux + dy * d.uy
    if t >= 0 then
      local ex = dx - t * d.ux
      local ey = dy - t * d.uy
      local err = math.sqrt(ex * ex + ey * ey)
      if err <= ARRIVE_TOL and err < best_1_err and segment_ok(sx, sy, tx, ty, room, extra_obstacles) then
        best_1_err = err
        best_1 = d
      end
    end
  end
  if best_1 then
    return { { x = tx, y = ty, dir = best_1.dir, ux = best_1.ux, uy = best_1.uy } }
  end

  -- 2. Try ordered pairs (d1, d2) with t1 >= 0, t2 >= 0 that stay in the same
  --    horizontal/vertical half-plane (no backtracking zigzags).
  --    Skip for nearly-vertical legs so they go straight to steep slide mode
  --    instead of zigzagging left+right with (front_left, front_right).
  local best_cost = math.huge
  local best_plan = nil
  local best_fallback_cost = math.huge
  local best_fallback_plan = nil

  if math.abs(dx) > STEEP_X_DEADZONE then
  for i = 1, #dirs do
    local d1 = dirs[i]
    for j = 1, #dirs do
      if i ~= j then
        local d2 = dirs[j]
        local same_x = (d1.ux * dx >= -1e-4 and d2.ux * dx >= -1e-4)
        local same_y = (math.abs(dy) <= 1e-4) or (d1.uy * dy >= -1e-4 and d2.uy * dy >= -1e-4)
        if same_x and same_y then
          local det = d1.ux * d2.uy - d1.uy * d2.ux
          if math.abs(det) > 1e-6 then
            local t1 = (dx * d2.uy - dy * d2.ux) / det
            local t2 = (d1.ux * dy - d1.uy * dx) / det
            if t1 >= -1e-4 and t2 >= -1e-4 then
              if t1 < 0 then t1 = 0 end
              if t2 < 0 then t2 = 0 end
              local cost = t1 + t2
              local plan
              local valid
              -- a short leg would flash another walk clip for a fraction of a second:
              -- walk the whole way with the longer leg's clip, sliding straight
              if math.min(t1, t2) < math.max(MIN_SEG_LEN, MIN_CLIP_LEG) then
                local d = (t1 >= t2) and d1 or d2
                plan = { { x = tx, y = ty, dir = d.dir, ux = dx / dist, uy = dy / dist, slide = true } }
                valid = segment_ok(sx, sy, tx, ty, room, extra_obstacles)
              else
                local mx = sx + t1 * d1.ux
                local my = sy + t1 * d1.uy
                plan = {
                  { x = mx, y = my, dir = d1.dir, ux = d1.ux, uy = d1.uy },
                  { x = tx, y = ty, dir = d2.dir, ux = d2.ux, uy = d2.uy },
                }
                valid = segment_ok(sx, sy, mx, my, room, extra_obstacles) and segment_ok(mx, my, tx, ty, room, extra_obstacles)
              end
              if valid and cost < best_cost then
                best_cost = cost
                best_plan = plan
              elseif cost < best_fallback_cost then
                best_fallback_cost = cost
                best_fallback_plan = plan
              end
            end
          end
        end
      end
    end
  end
  end

  if best_plan then
    return best_plan
  end
  if best_fallback_plan then
    return best_fallback_plan
  end

  -- 3. Steep / out-of-cone movement: walk straight toward target using
  --    walk_back_left (up) or walk_front_left (down), sliding allowed.
  local sdir = pick_steep_dir(dx, dy, last_dir)
  return { { x = tx, y = ty, dir = sdir, ux = dx / dist, uy = dy / dist, slide = true } }
end

function M.plan_walk(actor, tx, ty, room, start_dir, actors)
  local footprints = world.collect_actor_footprints(actors, actor, room)
  local cell_size = room and room.cell_size or 20
  local path, found = world.find_path(actor.x, actor.y, tx, ty, room, cell_size, footprints)
  local fallback = false
  local active_obs = footprints
  if not found and footprints then
    fallback = true
    active_obs = nil
    path = world.find_path(actor.x, actor.y, tx, ty, room, cell_size)
  end
  local final = path[#path] or { x = tx, y = ty }
  if #path == 0 then
    return { path = path, final = final, waypoints = nil, first_dir = nil, empty = true, arrived = false, fallback = fallback }
  end
  local wp0 = path[1]
  local dx0, dy0 = wp0.x - actor.x, wp0.y - actor.y
  if #path == 1 and dx0 * dx0 + dy0 * dy0 <= ARRIVE_TOL * ARRIVE_TOL then
    return { path = path, final = wp0, waypoints = nil, first_dir = nil, empty = false, arrived = true, fallback = fallback }
  end

  local initial_dir = start_dir or actor.dir
  local dirs, has_measured = collect_walk_dirs(actor)
  local waypoints
  if has_measured then
    local smoothed = smooth_path(actor.x, actor.y, path, room, active_obs)
    local planned = {}
    local cx, cy = actor.x, actor.y
    local last_dir = initial_dir
    for _, raw_wp in ipairs(smoothed) do
      local segs = plan_segment_pair(cx, cy, raw_wp.x, raw_wp.y, dirs, room, last_dir, active_obs)
      for _, s in ipairs(segs) do
        planned[#planned + 1] = s
        if s.dir then last_dir = s.dir end
      end
      cx, cy = raw_wp.x, raw_wp.y
    end
    -- also drop short legs left over from path corners (same flash of another clip):
    -- skip the corner when the straight line past it is walkable
    local i, px, py = 1, actor.x, actor.y
    while planned[i] and planned[i + 1] do
      local w, nx = planned[i], planned[i + 1]
      local len = math.sqrt((w.x - px) ^ 2 + (w.y - py) ^ 2)
      local tx2, ty2 = nx.x - px, nx.y - py
      local d2 = math.sqrt(tx2 * tx2 + ty2 * ty2)
      if len < MIN_CLIP_LEG and d2 > ARRIVE_TOL and segment_ok(px, py, nx.x, nx.y, room, active_obs) then
        planned[i + 1] = { x = nx.x, y = nx.y, dir = nx.dir, ux = tx2 / d2, uy = ty2 / d2, slide = true }
        table.remove(planned, i)
      else
        px, py = w.x, w.y
        i = i + 1
      end
    end
    waypoints = planned
  else
    waypoints = smooth_path(actor.x, actor.y, path, room, active_obs)
  end

  local wp = waypoints[1]
  local dx, dy = wp.x - actor.x, wp.y - actor.y
  local first_dir = wp.dir or actor_mod.dir_from_delta(dx, dy, initial_dir)
  return { path = path, final = final, waypoints = waypoints, first_dir = first_dir, empty = false, arrived = false, fallback = fallback }
end

-- Data-driven start/stop lookup: returns { start_clip, stop_clip, flip_x } or nil
local function resolve_start_stop(actor, dir)
  local wt = actor and actor.walk_transitions
  if type(wt) ~= "table" or wt.enabled == false then return nil end
  local ss = wt.start_stop
  if type(ss) ~= "table" then return nil end
  local entry = ss[dir]
  local flip_x = false
  if not entry then
    local canon_d, needs_flip = actor_mod.canonical_dir(dir)
    if needs_flip and ss[canon_d] then
      entry = ss[canon_d]
      flip_x = true
    end
  end
  if type(entry) ~= "table" then return nil end
  local sm = entry.start_clip and actor.motions and actor.motions[entry.start_clip]
  local em = entry.stop_clip and actor.motions and actor.motions[entry.stop_clip]
  if not sm or not em then return nil end
  return {
    start_clip = entry.start_clip,
    stop_clip = entry.stop_clip,
    start_m = sm,
    stop_m = em,
    flip_x = flip_x,
  }
end

-- Project one frame's move_px_per_frame entry along unit vector (ux, uy) at depth scale s.
local function frame_step_vec(v, flip_x, ux, uy, slide, s)
  if type(v) ~= "table" then return 0, 0, 0 end
  local raw_dx = tonumber(v.dx) or 0
  local raw_dy = tonumber(v.dy) or 0
  if slide then
    local mag = math.sqrt(raw_dx * raw_dx + raw_dy * raw_dy) * s
    return ux * mag, uy * mag, mag
  end
  local vx = raw_dx * (flip_x and -1 or 1) * s
  local vy = raw_dy * s
  return vx, vy, vx * ux + vy * uy
end

-- Sum projected distance of a clip along (ux, uy) accounting for changing depth_scale(y).
local function measure_clip_proj_dist(m, flip_x, ux, uy, slide, y_start, scale_cfg, skip_first)
  local mp = m and m.move_px_per_frame
  if type(mp) ~= "table" or #mp == 0 then return 0, y_start end
  local cy = y_start
  local total = 0
  local i0 = skip_first and 2 or 1
  for i = i0, #mp do
    local s = world.depth_scale(cy, scale_cfg)
    local _, vy, proj = frame_step_vec(mp[i], flip_x, ux, uy, slide, s)
    total = total + proj
    cy = cy + vy
  end
  return total, cy
end

-- Plan start + N * loop (scaled within +-max_loop_scale) + stop for a single leg.
-- Returns nil if distance is too short or error exceeds +-max_loop_scale.
local function plan_start_stop_leg(actor, sx, sy, wp, room)
  local dir = wp.dir or actor_mod.dir_from_delta(wp.x - sx, wp.y - sy, actor.dir)
  local ss = resolve_start_stop(actor, dir)
  if not ss then return nil end
  local walk_m, walk_fx = resolve_walk_motion_exact(actor, dir)
  if not walk_m or type(walk_m.move_px_per_frame) ~= "table" or #walk_m.move_px_per_frame == 0 then
    return nil
  end
  local dx, dy = wp.x - sx, wp.y - sy
  local total_dist = math.sqrt(dx * dx + dy * dy)
  if total_dist <= ARRIVE_TOL then return nil end
  local ux = wp.ux or (dx / total_dist)
  local uy = wp.uy or (dy / total_dist)
  local slide = true
  local scale_cfg = room and room.scale
  local max_scale_err = (actor.walk_transitions and tonumber(actor.walk_transitions.max_loop_scale)) or 0.15

  local d_start, y_after_start = measure_clip_proj_dist(ss.start_m, ss.flip_x, ux, uy, slide, sy, scale_cfg, true)
  local d_stop_approx = measure_clip_proj_dist(ss.stop_m, ss.flip_x, ux, uy, slide, wp.y, scale_cfg, true)
  local est_y_stop = wp.y - uy * d_stop_approx
  local d_stop = measure_clip_proj_dist(ss.stop_m, ss.flip_x, ux, uy, slide, est_y_stop, scale_cfg, true)

  local mid_y = (y_after_start + est_y_stop) * 0.5
  local d_loop = measure_clip_proj_dist(walk_m, walk_fx, ux, uy, slide, mid_y, scale_cfg, false)
  if d_loop <= 1e-3 then return nil end

  -- One scale for the whole movement (start, loops and stop), so the allowed
  -- error grows with the full distance instead of with the loop part only.
  local base = d_start + d_stop
  local raw_n = math.max(0, (total_dist - base) / d_loop)
  local best = nil
  for _, n in ipairs({ math.floor(raw_n), math.ceil(raw_n) }) do
    local k = total_dist / (base + n * d_loop)
    local err = math.abs(k - 1.0)
    if err <= max_scale_err and (not best or err < best.score) then
      best = { n = n, loop_scale = k, score = err }
    end
  end
  if not best then return nil end

  -- depth changes along the way: replay the exact path and correct the scale
  local k = best.loop_scale
  for _ = 1, 4 do
    local cy, sum = sy, 0
    local function run(m, fx, skip_first)
      local mp = m.move_px_per_frame
      for i = (skip_first and 2 or 1), #mp do
        local s = world.depth_scale(cy, scale_cfg) * k
        local _, vy, proj = frame_step_vec(mp[i], fx, ux, uy, slide, s)
        sum, cy = sum + proj, cy + vy
      end
    end
    run(ss.start_m, ss.flip_x, false)
    for _ = 1, best.n do run(walk_m, walk_fx, false) end
    run(ss.stop_m, ss.flip_x, false)
    if sum <= 1e-3 then return nil end
    k = k * total_dist / sum
  end
  if math.abs(k - 1.0) > max_scale_err + 0.02 then return nil end
  best.loop_scale = k
  wp.slide, wp.ux, wp.uy = true, ux, uy

  return {
    dir = dir,
    start_clip = ss.start_clip,
    stop_clip = ss.stop_clip,
    flip_x = ss.flip_x,
    walk_fx = walk_fx,
    n_loops = best.n,
    loop_scale = best.loop_scale,
    loop_frames = #walk_m.move_px_per_frame,
    d_start = d_start,
    d_loop = d_loop,
    d_stop = d_stop,
  }
end

-- Find the best transition frame pair within the next half-loop of the current walk clip.
local function pick_walk_switch_pair(actor, from_dir, to_dir, cur_frame, cur_total_frames)
  local wt = actor and actor.walk_transitions
  if type(wt) ~= "table" or wt.enabled == false then return nil end
  local wpairs = wt.walk_pairs
  if type(wpairs) ~= "table" or type(wpairs[from_dir]) ~= "table" then return nil end
  local info = wpairs[from_dir][to_dir]
  if type(info) ~= "table" or type(info.map) ~= "table" or #info.map == 0 then return nil end
  local n = math.max(1, cur_total_frames or #info.map)
  local max_wait = math.max(0, math.floor(n / 2))
  local best = nil
  for offset = 0, max_wait do
    local f = ((cur_frame - 1 + offset) % n) + 1
    local entry = info.map[f]
    if type(entry) == "table" and entry.to then
      local iou = tonumber(entry.iou) or 0
      if not best or iou > best.iou then
        best = { from_frame = f, to_frame = entry.to, iou = iou, wait = offset }
      end
    end
  end
  return best
end

-- Look up optimal walk entry frame from the last turn clip (when no start clip exists).
local function pick_turn_to_walk_frame(actor, turn_key, walk_dir)
  if not turn_key or not walk_dir then return nil end
  local wt = actor and actor.walk_transitions
  if type(wt) ~= "table" or wt.enabled == false then return nil end
  local tw = wt.turn_to_walk
  if type(tw) ~= "table" or type(tw[turn_key]) ~= "table" then return nil end
  local entry = tw[turn_key][walk_dir]
  if type(entry) == "table" and tonumber(entry.frame) then
    return math.max(1, math.floor(tonumber(entry.frame))), tonumber(entry.iou)
  end
  return nil
end

function M.walk(actor, tx, ty)
  local function clear_fast(self)
    if self.fast_walk then
      self.fast_walk = false
      self.speed_mult = 1.0
      actor.override_speed = nil
    end
  end
  return {
    kind = "walk",
    category = "body",
    waypoints = nil,
    room = nil,
    phase = "loop",     -- "start" | "loop" | "stop"
    ss_plan = nil,
    loop_frames_done = 0,
    pending_switch = nil,
    fast_walk = false,
    speed_mult = 1.0,
    set_fast = function(self, factor)
      local f = tonumber(factor) or 1.6
      if f < 1.0 then f = 1.0 end
      self.fast_walk = true
      self.speed_mult = f
      actor.override_speed = f
      return true
    end,
    start = function(self, ctx)
      local room = ctx.room
      self.room = room
      self.phase = "loop"
      self.ss_plan = nil
      self.loop_frames_done = 0
      self.pending_switch = nil
      local last_turn = actor.last_turn_key
      actor.last_turn_key = nil

      local plan = M.plan_walk(actor, tx, ty, room, actor.dir, ctx and ctx.actors)
      self.tx, self.ty = plan.final.x, plan.final.y
      if plan.fallback then
        local log_set = ctx and ctx._walk_fallback_logged
        if ctx and not log_set then
          log_set = {}
          ctx._walk_fallback_logged = log_set
        end
        local key = tostring(actor.id) .. "@" .. tostring(room and room.id or "?")
        if not log_set or not log_set[key] then
          if log_set then log_set[key] = true end
          if ctx and ctx.dbg then
            ctx.dbg:info(string.format(
              "[walk] no route around standing actors for %s -> (%d,%d); falling back to straight path",
              tostring(actor.id), math.floor(plan.final.x), math.floor(plan.final.y)
            ))
          end
        end
      end
      if plan.empty then
        self.waypoints = nil
        clear_fast(self)
        actor:set_state("idle")
        return "done"
      end
      if plan.arrived then
        actor.x, actor.y = plan.final.x, plan.final.y
        self.waypoints = nil
        clear_fast(self)
        actor:set_state("idle")
        return "done"
      end
      if self.fast_walk then
        actor.override_speed = self.speed_mult or 1.6
      else
        actor.override_speed = nil
      end
      self.waypoints = plan.waypoints
      local first_dir = plan.first_dir

      -- Single-leg start + N*loop + stop when available and distance fits within +-15%
      if #self.waypoints == 1 then
        local ss = plan_start_stop_leg(actor, actor.x, actor.y, self.waypoints[1], room)
        if ss then
          self.ss_plan = ss
          self.phase = "start"
          actor.state = "walk"
          actor.dir = ss.dir
          actor:set_override(ss.start_clip, ss.flip_x, 1, true)
          if ctx.dbg then
            ctx.dbg:info(string.format(
              "[action] %s walk(ss) -> (%d,%d) N=%d scale=%.3f",
              actor.id, math.floor(plan.final.x), math.floor(plan.final.y), ss.n_loops, ss.loop_scale
            ))
          end
          return "running"
        end
      end

      -- No start clip: if coming directly from a turn, enter walk loop at closest-pose frame
      local entry_frame = pick_turn_to_walk_frame(actor, last_turn, first_dir)
      actor:set_state("walk", first_dir, entry_frame)
      if ctx.dbg then
        ctx.dbg:info(string.format(
          "[action] %s walk -> (%d,%d) [%d wp]%s",
          actor.id, math.floor(plan.final.x), math.floor(plan.final.y), #self.waypoints,
          entry_frame and string.format(" entry=f%d", entry_frame) or ""
        ))
      end
      return "running"
    end,
    update = function(self, dt)
      if not self.waypoints or #self.waypoints == 0 then
        clear_fast(self)
        actor:clear_override()
        actor:set_state("idle")
        return "done"
      end
      local room = self.room
      local scale_cfg = room and room.scale
      local wp = self.waypoints[1]
      local dx, dy = wp.x - actor.x, wp.y - actor.y
      local dist = math.sqrt(dx * dx + dy * dy)
      local ux = wp.ux or (dist > 1e-9 and (dx / dist) or 0)
      local uy = wp.uy or (dist > 1e-9 and (dy / dist) or 0)

      -- Phase: START one-shot clip
      if self.phase == "start" and self.ss_plan then
        local _, active_m, active_fx = actor:resolve_motion(actor.state, actor.dir)
        local move_px = active_m and active_m.move_px_per_frame
        local fsteps = actor.frame_steps
        if type(move_px) == "table" and fsteps and #fsteps > 0 then
          for _, fi in ipairs(fsteps) do
            local s = world.depth_scale(actor.y, scale_cfg) * (self.ss_plan.loop_scale or 1.0)
            local vx, vy = frame_step_vec(move_px[fi], active_fx, ux, uy, wp.slide, s)
            local nx, ny = actor.x + vx, actor.y + vy
            if room and not world.is_walkable(nx, ny, room) then
              nx, ny = world.clamp_to_walkable(nx, ny, room)
            end
            actor.x, actor.y = nx, ny
          end
        end
        if actor.override_done then
          actor:clear_override()
          if self.ss_plan.n_loops <= 0 then
            self.phase = "stop"
            actor.state = "walk"
            actor.dir = self.ss_plan.dir
            actor:set_override(self.ss_plan.stop_clip, self.ss_plan.flip_x, 1, true)
          else
            self.phase = "loop"
            self.loop_frames_done = 0
            actor:set_state("walk", self.ss_plan.dir, 1)
          end
        end
        return "running"
      end

      -- Phase: STOP one-shot clip
      if self.phase == "stop" and self.ss_plan then
        local _, active_m, active_fx = actor:resolve_motion(actor.state, actor.dir)
        local move_px = active_m and active_m.move_px_per_frame
        local fsteps = actor.frame_steps
        if type(move_px) == "table" and fsteps and #fsteps > 0 then
          for _, fi in ipairs(fsteps) do
            local s = world.depth_scale(actor.y, scale_cfg) * (self.ss_plan.loop_scale or 1.0)
            local vx, vy = frame_step_vec(move_px[fi], active_fx, ux, uy, wp.slide, s)
            local nx, ny = actor.x + vx, actor.y + vy
            if room and not world.is_walkable(nx, ny, room) then
              nx, ny = world.clamp_to_walkable(nx, ny, room)
            end
            actor.x, actor.y = nx, ny
          end
        end
        if actor.override_done then
          local final_dir = self.ss_plan.dir or wp.dir or actor.dir
          clear_fast(self)
          actor:clear_override()
          actor.x, actor.y = wp.x, wp.y
          self.waypoints = nil
          self.ss_plan = nil
          actor:set_state("idle", stop_idle_dir(actor, final_dir))
          return "done"
        end
        return "running"
      end

      -- Phase: LOOP
      local _, active_m, active_fx = actor:resolve_motion(actor.state, actor.dir)
      local move_px = active_m and active_m.move_px_per_frame

      -- 1. Measured per-frame (dx, dy) vector at pack scale * dynamic depth_scale
      if type(move_px) == "table" and #move_px > 0 then
        local fsteps = actor.frame_steps
        if not fsteps or #fsteps == 0 then
          return "running"
        end
        local lscale = (self.ss_plan and self.ss_plan.loop_scale) or 1.0
        for _, fi in ipairs(fsteps) do
          -- Pending mid-walk clip switch: wait up to half-loop for closest leg pose pair
          if self.pending_switch then
            if fi == self.pending_switch.target_from then
              local ps = self.pending_switch
              self.pending_switch = nil
              actor:set_state("walk", ps.next_dir, ps.target_to)
              return "running"
            end
          end

          -- Planned start/stop mode: count loop frames and transition to stop at loop frame 0 (index 1)
          if self.ss_plan then
            self.loop_frames_done = self.loop_frames_done + 1
            local target_frames = self.ss_plan.n_loops * self.ss_plan.loop_frames
            if self.loop_frames_done <= target_frames then
              local s = world.depth_scale(actor.y, scale_cfg) * lscale
              local vx, vy = frame_step_vec(move_px[fi], active_fx, ux, uy, wp.slide, s)
              local nx, ny = actor.x + vx, actor.y + vy
              if room and not world.is_walkable(nx, ny, room) then
                nx, ny = world.clamp_to_walkable(nx, ny, room)
              end
              actor.x, actor.y = nx, ny
            end
            if self.loop_frames_done >= target_frames then
              self.phase = "stop"
              actor.state = "walk"
              actor.dir = self.ss_plan.dir
              actor:set_override(self.ss_plan.stop_clip, self.ss_plan.flip_x, 1, true)
              return "running"
            end
          else
            local v = move_px[fi]
            if type(v) == "table" then
              local s = world.depth_scale(actor.y, scale_cfg)
              local vx, vy, proj = frame_step_vec(v, active_fx, ux, uy, wp.slide, s)
              local rem = (wp.x - actor.x) * ux + (wp.y - actor.y) * uy
              if rem <= proj or dist <= 0 then
                actor.x, actor.y = wp.x, wp.y
                table.remove(self.waypoints, 1)
                while #self.waypoints > 0 do
                  local nwp = self.waypoints[1]
                  local ndx, ndy = nwp.x - actor.x, nwp.y - actor.y
                  if ndx * ndx + ndy * ndy <= ARRIVE_TOL * ARRIVE_TOL then
                    actor.x, actor.y = nwp.x, nwp.y
                    table.remove(self.waypoints, 1)
                  else
                    break
                  end
                end
                if #self.waypoints == 0 then
                  self.waypoints = nil
                  self.pending_switch = nil
                  clear_fast(self)
                  actor:set_state("idle", stop_idle_dir(actor, wp.dir or actor_mod.dir_from_delta(dx, dy, actor.dir)))
                  return "done"
                end
                local nxt = self.waypoints[1]
                local next_dir = nxt.dir or actor_mod.dir_from_delta(nxt.x - actor.x, nxt.y - actor.y, actor.dir)
                if next_dir ~= actor.dir then
                  local sw = pick_walk_switch_pair(actor, actor.dir, next_dir, fi, #move_px)
                  if sw then
                    if sw.wait == 0 then
                      actor:set_state("walk", next_dir, sw.to_frame)
                    else
                      self.pending_switch = {
                        target_from = sw.from_frame,
                        target_to = sw.to_frame,
                        next_dir = next_dir,
                        iou = sw.iou,
                      }
                    end
                    return "running"
                  end
                end
                actor:set_state("walk", next_dir)
                return "running"
              end
              local nx, ny = actor.x + vx, actor.y + vy
              if room and not world.is_walkable(nx, ny, room) then
                nx, ny = world.clamp_to_walkable(nx, ny, room)
              end
              actor.x, actor.y = nx, ny
              dx, dy = wp.x - actor.x, wp.y - actor.y
              dist = math.sqrt(dx * dx + dy * dy)
            end
          end
        end
        return "running"
      end

      -- 2. Legacy measured horizontal cm per frame * px_per_cm * dynamic depth_scale
      local move_cm = active_m and active_m.move_cm_per_frame
      local px_per_cm = actor.px_per_cm
      local step
      if type(move_cm) == "table" and #move_cm > 0 and type(px_per_cm) == "number" and px_per_cm > 0 then
        step = 0
        local fsteps = actor.frame_steps
        if fsteps and #fsteps > 0 then
          local s = world.depth_scale(actor.y, scale_cfg)
          for _, fi in ipairs(fsteps) do
            local cm = move_cm[fi] or 0
            step = step + cm * px_per_cm * s
          end
        end
        if step <= 0 then
          return "running"
        end
      elseif (actor.dir == "front" or actor.dir == "back")
          and type(actor.speed_cm_s) == "number" and actor.speed_cm_s > 0
          and scale_cfg and scale_cfg.camera then
        -- 3. Camera-model depth walk: advance floor z in cm/s and convert z -> y
        local dz = (actor.dir == "front" and -1 or 1) * actor.speed_cm_s * dt * (self.speed_mult or 1.0)
        local y1 = projection.step_z_to_y(actor.y, dz, scale_cfg.camera)
        local rem_y = wp.y - actor.y
        local arrived = (not y1)
          or (actor.dir == "front" and y1 >= wp.y)
          or (actor.dir == "back" and y1 <= wp.y)
          or (math.abs(rem_y) <= 2)
        if arrived then
          actor.x, actor.y = wp.x, wp.y
          table.remove(self.waypoints, 1)
          if #self.waypoints == 0 then
            self.waypoints = nil
            clear_fast(self)
            actor:set_state("idle", stop_idle_dir(actor, wp.dir or actor_mod.dir_from_delta(dx, dy, actor.dir)))
            return "done"
          end
          local nxt = self.waypoints[1]
          actor:set_state("walk", nxt.dir or actor_mod.dir_from_delta(nxt.x - actor.x, nxt.y - actor.y, actor.dir))
          return "running"
        end
        local t = (math.abs(rem_y) > 1e-9) and ((y1 - actor.y) / rem_y) or 0
        actor.x = actor.x + (wp.x - actor.x) * t
        actor.y = y1
        actor:set_state("walk", wp.dir or actor_mod.dir_from_delta(dx, dy, actor.dir))
        return "running"
      else
        -- 4. Speed-based fallback for legacy actors
        step = actor.speed * dt * (self.speed_mult or 1.0)
      end
      if dist <= step or (not (type(move_cm) == "table" and #move_cm > 0) and dist <= 2) then
        actor.x, actor.y = wp.x, wp.y
        table.remove(self.waypoints, 1)
        if #self.waypoints == 0 then
          self.waypoints = nil
          clear_fast(self)
          actor:set_state("idle", stop_idle_dir(actor, wp.dir or actor_mod.dir_from_delta(dx, dy, actor.dir)))
          return "done"
        end
        local nxt = self.waypoints[1]
        actor:set_state("walk", nxt.dir or actor_mod.dir_from_delta(nxt.x - actor.x, nxt.y - actor.y, actor.dir))
        return "running"
      end
      local nx, ny = dx / dist, dy / dist
      actor.x = actor.x + nx * step
      actor.y = actor.y + ny * step
      actor:set_state("walk", wp.dir or actor_mod.dir_from_delta(dx, dy, actor.dir))
      return "running"
    end,
    cancel = function(self)
      self.waypoints = nil
      self.ss_plan = nil
      self.pending_switch = nil
      clear_fast(self)
      actor:clear_override()
      actor:set_state("idle", stop_idle_dir(actor, actor.dir))
    end,
  }
end

function M.face(actor, dir_or_target)
  return {
    kind = "face",
    category = "body",
    start = function(self, ctx)
      if type(dir_or_target) == "string" then
        if ctx.actors and ctx.actors[dir_or_target] then
          local t = ctx.actors[dir_or_target]
          actor:set_state(actor.state, actor_mod.dir_from_delta(t.x - actor.x, t.y - actor.y, actor.dir))
        else
          actor:set_state(actor.state, dir_or_target)
        end
      end
      return "done"
    end,
  }
end

function M.wait(seconds)
  return {
    kind = "wait",
    category = "body",
    duration = seconds or 0.5,
    update = function(self, dt)
      self.elapsed = (self.elapsed or 0)
      if self.elapsed >= self.duration then
        return "done"
      end
      return "running"
    end,
  }
end

function M.run_script(script_id, kind_label)
  return {
    kind = kind_label or "talk",
    category = "mouth",
    start = function(self, ctx)
      self.finished = false
      local ok = ctx.dialog:play(script_id, function()
        self.finished = true
      end)
      if not ok then
        return "done"
      end
      return "running"
    end,
    update = function(self)
      if self.finished then
        return "done"
      end
      return "running"
    end,
    cancel = function(self, ctx)
      if ctx and ctx.dialog then
        if type(ctx.dialog.cancel) == "function" then
          ctx.dialog:cancel()
        elseif ctx.dialog.active then
          ctx.dialog:finish()
        end
      end
    end,
  }
end

function M.look(script_id) return M.run_script(script_id, "look") end
function M.talk(script_id) return M.run_script(script_id, "talk") end
function M.use(script_id)  return M.run_script(script_id, "use")  end

--- One-shot action clip player (e.g. story motions like hand rub, bottle struggle, drink, tilt, leave).
--- Plays `clip_id` once via `actor:set_override`, then clears override and returns to idle (or calls `on_done`).
--- Fail-open when clip is missing so the story never hangs.
function M.act(actor, clip_id, opts)
  opts = opts or {}
  local blocking = (opts.blocking == true)
  local skippable = (opts.skippable ~= false)
  local return_state = opts.return_state or "idle"
  local return_dir = opts.return_dir

  local act = {
    kind = "act",
    category = opts.category or "body",
    clip_id = clip_id,
    actor = actor,
    blocking = blocking,
    skippable = skippable,
    uninterruptible = (opts.uninterruptible == true),
    done_called = false,
    skipped = false,
    missing = false,
    duration = 0,
    started_at_dir = nil,
  }

  local function finish_once(ctx, status)
    if act.done_called then return end
    act.done_called = true
    if ctx and ctx._active_act_action == act then
      ctx._active_act_action = nil
      ctx._active_act_blocking = false
    end
    if actor and actor.override_clip == clip_id then
      actor:clear_override()
    end
    if actor and not opts.hold_end and not opts.hide_after then
      local rdir = return_dir or act.started_at_dir or actor.dir
      actor:set_state(return_state, rdir)
    end
    if actor and opts.hide_after then
      actor.visible = false
    end
    if type(opts.on_done) == "function" then
      opts.on_done(actor, status, act.skipped)
    end
  end

  function act:skip(ctx)
    if not self.skippable then return false end
    self.skipped = true
    self.state = "cancelled"
    finish_once(ctx, "skipped")
    return true
  end

  function act:start(ctx)
    if not actor or type(clip_id) ~= "string" or clip_id == "" then
      self.missing = true
      finish_once(ctx, "failed")
      return "failed"
    end
    if opts.face then
      actor:set_state(actor.state, opts.face)
    end
    self.started_at_dir = actor.dir
    local m = actor.motions and actor.motions[clip_id]
    if not m then
      self.missing = true
      if ctx and ctx.dbg and type(ctx.dbg.warn) == "function" then
        ctx.dbg:warn(string.format("[act] missing clip '%s' on actor '%s' (fail-open)", tostring(clip_id), tostring(actor.id)))
      end
      finish_once(ctx, "failed")
      return "failed"
    end
    local frames = math.max(1, tonumber(m.frames) or 1)
    local fps = math.max(1, tonumber(m.fps) or 12)
    self.duration = frames / fps
    self.timeout = tonumber(opts.timeout) or (self.duration + 0.35)
    local fx = opts.flip_x
    if fx == nil then
      if m.flip_x == true then
        fx = true
      else
        local _, clip_dir = actor_mod.parse_clip_id(clip_id)
        if clip_dir and is_right_facing(clip_dir) then
          fx = false
        else
          local cur_dir = actor_mod.normalize_dir(actor.dir) or actor.dir
          if cur_dir and is_right_facing(cur_dir) then
            if m.allow_flip == false or (m.flip_gives and m.flip_gives ~= cur_dir) then
              if ctx and ctx.dbg and type(ctx.dbg.warn) == "function" then
                ctx.dbg:warn(string.format(
                  "[act] clip '%s' on actor '%s' cannot flip for dir '%s' (allow_flip=%s)",
                  tostring(clip_id), tostring(actor.id), tostring(cur_dir), tostring(m.allow_flip)
                ))
              end
              fx = false
            else
              fx = true
            end
          else
            fx = false
          end
        end
      end
    else
      fx = (fx == true)
    end
    local hold_end = (opts.hold_end == true) or (opts.hide_after == true)
    local ok = actor:set_override(clip_id, fx, opts.start_frame or 1, hold_end)
    if not ok then
      self.missing = true
      finish_once(ctx, "failed")
      return "failed"
    end
    if ctx then
      ctx._active_act_action = self
      ctx._active_act_blocking = blocking
      if ctx.dbg and type(ctx.dbg.info) == "function" then
        ctx.dbg:info(string.format("[act] start actor=%s clip=%s dur=%.2fs blocking=%s", tostring(actor.id), tostring(clip_id), self.duration, tostring(blocking)))
      end
    end
    return "running"
  end

  function act:update(_dt, ctx)
    if self.done_called or self.skipped then
      return "done"
    end
    if self.missing then
      return "done"
    end
    -- Override cleared externally (e.g. walk/set_state interrupted it)
    if actor.override_clip ~= clip_id then
      finish_once(ctx, "interrupted")
      return "done"
    end
    if actor.override_done then
      finish_once(ctx, "done")
      return "done"
    end
    if (self.elapsed or 0) >= self.duration then
      finish_once(ctx, "done")
      return "done"
    end
    return "running"
  end

  function act:finish(ctx, status)
    finish_once(ctx, status)
  end

  function act:cancel(ctx)
    finish_once(ctx, "cancelled")
  end

  return act
end

return M
