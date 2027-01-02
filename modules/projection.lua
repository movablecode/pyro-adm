-- modules/projection.lua — Single source of truth for flat-floor pinhole camera projection.
-- Coordinate convention (world, cm):
--   origin = camera optical center
--   +X     = right
--   +Y     = down  (flat floor plane is at Y = height_cm)
--   +Z     = forward horizontal along the floor
-- Camera parameters (no game-specific defaults):
--   width, height : viewport size in pixels (principal point cx = width/2, cy = height/2)
--   fov_deg       : horizontal field of view in degrees
--   pitch_deg     : downward pitch in degrees (+ looks down)
--   height_cm     : camera height above the flat floor in cm

local M = {}

local function resolve(cam)
  if type(cam) ~= "table" then return nil end
  local w = tonumber(cam.width)
  local h = tonumber(cam.height)
  local fov_deg = tonumber(cam.fov_deg)
  local pitch_deg = tonumber(cam.pitch_deg)
  local height_cm = tonumber(cam.height_cm)
  if not w or w <= 0 or not h or h <= 0 then return nil end
  if not fov_deg or fov_deg <= 0 or fov_deg >= 180 then return nil end
  if not pitch_deg or not height_cm or height_cm <= 0 then return nil end

  local cx = w * 0.5
  local cy = h * 0.5
  local pitch = math.rad(pitch_deg)
  local cos_p = math.cos(pitch)
  local sin_p = math.sin(pitch)
  if math.abs(cos_p) < 1e-9 then return nil end
  local tan_p = sin_p / cos_p
  local f = (w * 0.5) / math.tan(math.rad(fov_deg) * 0.5)
  local horizon_y = cy - f * tan_p

  return {
    width = w,
    height = h,
    cx = cx,
    cy = cy,
    pitch_deg = pitch_deg,
    pitch = pitch,
    cos_p = cos_p,
    sin_p = sin_p,
    tan_p = tan_p,
    height_cm = height_cm,
    fov_deg = fov_deg,
    f = f,
    horizon_y = horizon_y,
  }
end

--- Return derived camera parameters table (cx, cy, f, horizon_y, cos_p, sin_p, tan_p, ...).
function M.params(cam)
  return resolve(cam)
end

--- Focal length in pixels from horizontal FOV and viewport width.
function M.focal_px(cam)
  local p = resolve(cam)
  return p and p.f or nil
end

--- Screen Y coordinate of the horizon line: cy - f * tan(pitch).
function M.horizon_y(cam)
  local p = resolve(cam)
  return p and p.horizon_y or nil
end

--- Horizontal pixels per cm on the flat floor at foot screen coordinate y.
--- Formula: (y - horizon_y) * cos(pitch) / height_cm
function M.px_per_cm(y, cam)
  local p = resolve(cam)
  if not p then return nil end
  local dy = y - p.horizon_y
  if dy <= 0 then return 0 end
  return dy * p.cos_p / p.height_cm
end

--- Projected height in pixels for an actor of height actor_height_cm standing at foot screen y.
function M.height_px(y, actor_height_cm, cam)
  local ppm = M.px_per_cm(y, cam)
  if not ppm then return nil end
  return math.max(1, (tonumber(actor_height_cm) or 0) * ppm)
end

--- Sprite draw scale relative to reference figure_height_px.
function M.scale(y, scale_cfg)
  if type(scale_cfg) ~= "table" or not scale_cfg.camera then return 1.0 end
  local actor_cm = scale_cfg.actor_height_cm
  local ref_h = scale_cfg.figure_height_px
  if not actor_cm or not ref_h or ref_h <= 0 then return 1.0 end
  local px_h = M.height_px(y, actor_cm, scale_cfg.camera)
  if not px_h then return 1.0 end
  return px_h / ref_h
end

--- Direct 3D pinhole projection of world point (x_cm, y_cm, z_cm).
--- Returns screen_x, screen_y, cam_z (or nil if behind the camera plane).
function M.project_3d(x_cm, y_cm, z_cm, cam)
  local p = resolve(cam)
  if not p then return nil end
  local xc = x_cm
  local yc = y_cm * p.cos_p - z_cm * p.sin_p
  local zc = y_cm * p.sin_p + z_cm * p.cos_p
  if zc <= 1e-6 then return nil end
  return p.cx + p.f * (xc / zc), p.cy + p.f * (yc / zc), zc
end

--- Convert floor depth z (cm) to foot screen coordinate y.
--- Exact projection of world floor point (0, height_cm, z).
function M.z_to_y(z_cm, cam)
  local p = resolve(cam)
  if not p then return nil end
  local _, sy = M.project_3d(0, p.height_cm, z_cm, p)
  return sy
end

--- Convert foot screen coordinate y to floor depth z (cm).
--- Exact inverse of z_to_y on the flat floor plane Y = height_cm.
function M.y_to_z(y, cam)
  local p = resolve(cam)
  if not p then return nil end
  local dy = y - p.horizon_y
  if dy <= 1e-6 then return nil end
  return p.height_cm * (p.f / (dy * p.cos_p * p.cos_p) - p.tan_p)
end

--- Convert screen point (sx, sy) to floor coordinates (x_cm, z_cm) on Y = height_cm.
--- Returns nil if the point is at or above the horizon (no ground intersection).
function M.screen_to_floor(sx, sy, cam)
  local p = resolve(cam)
  if not p then return nil end
  local z = M.y_to_z(sy, p)
  if not z then return nil end
  local zc = p.height_cm * p.sin_p + z * p.cos_p
  if zc <= 1e-6 then return nil end
  local x = (sx - p.cx) * zc / p.f
  return x, z
end

--- Convert floor coordinates (x_cm, z_cm) on Y = height_cm back to screen (sx, sy).
function M.floor_to_screen(x_cm, z_cm, cam)
  local p = resolve(cam)
  if not p then return nil end
  local sx, sy = M.project_3d(x_cm, p.height_cm, z_cm, p)
  return sx, sy
end

--- Move along floor depth z by dz_cm (positive = farther/back, negative = closer/front)
--- and return the resulting foot screen coordinate y1, new z1, and previous z0.
function M.step_z_to_y(y, dz_cm, cam)
  local z0 = M.y_to_z(y, cam)
  if not z0 then return nil end
  local z1 = z0 + dz_cm
  local y1 = M.z_to_y(z1, cam)
  return y1, z1, z0
end

return M
