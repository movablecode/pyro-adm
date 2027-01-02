-- plugins/local/adm/modules/scene_builder.lua
-- Generic scene construction, midground/HUD drawing, hover labels, and cursor
-- management for ADM. Contains ZERO game-specific values.

local world = require("modules.world")
local hotspot_mod = require("modules.hotspot")
local pres = require("modules.presentation")
local motion_mod = require("modules.motion")
local game_loader = require("modules.game_loader")

local M = {
  STAND_NEAR_PX = 28,
  HOVER_CLICK_DURATION = 2.0,
}

function M.convert_hotspot(hs)
  local r = hs.rect or { 0, 0, 0, 0 }
  local x1, y1, x2, y2 = tonumber(r[1]) or 0, tonumber(r[2]) or 0, tonumber(r[3]) or 0, tonumber(r[4]) or 0
  local is_door = (hs.kind == "door")
  return {
    id = hs.id,
    label = hs.name or hs.id,
    name = hs.name or hs.id,
    kind = hs.kind or "hotspot",
    door_side = hs.door_side,
    no_sprite = hs.no_sprite,
    facing = hs.facing,
    default_verb = is_door and "USE" or "LOOK",
    enabled = true,
    rect = {
      x = x1,
      y = y1,
      w = math.max(0, x2 - x1),
      h = math.max(0, y2 - y1),
    },
    center = { x = (x1 + x2) / 2, y = (y1 + y2) / 2 },
    stand = hs.stand,
    far = hs.far or {},
    near = hs.near or {},
    far_effects = hs.far_effects,
    near_effects = hs.near_effects,
    requires = hs.requires,
    use = hs.use,
    menu = hs.menu,
    exit = hs.exit,
    modal = hs.modal,
  }
end

function M.npc_obstacle(npc)
  local p = npc and npc.pos or { 0, 0 }
  local px, py = tonumber(p[1]) or 0, tonumber(p[2]) or 0
  local hw, hh = 36, 22
  return {
    x = px - hw,
    y = py - hh,
    w = hw * 2,
    h = hh * 2,
    _npc_id = npc.id,
  }
end

function M.target_hub_from_pos(px, py, tx, ty)
  local is_back = (tonumber(ty) or 0) < (tonumber(py) or 0)
  local is_right = (tonumber(tx) or 0) > (tonumber(px) or 0)
  if is_back then
    return is_right and "back_right" or "back_left"
  else
    return is_right and "front_right" or "front_left"
  end
end

local function make_temp_sprite_motion(tfull, tw, th)
  return {
    M_IDLE_FRONT_LEFT = {
      frames = 1,
      orig_frames = 1,
      subsampled_frames = 1,
      fps = 1,
      loop = true,
      allow_flip = true,
      w = tw,
      h = th,
      anchor_x = 0.5,
      anchor_y = 0.96,
      frame_paths = { tfull },
      is_temp_sprite = true,
    },
  }
end

function M.build_interact_room_parts(inst, idata, base_obstacles, room_id, opts)
  opts = opts or {}
  local manifest = opts.manifest or inst.manifest
  local place = opts.place or inst.place or {}
  local npc_autonomy_data = opts.npc_autonomy_data or {}
  local characters_actors = opts.characters_actors or {}
  local asset_base_dir = opts.asset_base_dir

  local hotspots = {}
  for _, hs in ipairs((idata and idata.hotspots) or {}) do
    hotspots[#hotspots + 1] = M.convert_hotspot(hs)
  end
  local obstacles = {}
  for _, ob in ipairs(base_obstacles or {}) do
    obstacles[#obstacles + 1] = ob
  end

  local npc_spawns = {}
  local npc_defs = {}
  local seen_npcs = {}

  local function resolve_temp(rel)
    if not rel then return nil end
    if rel:match("^/") or rel:match("^%a:") then return rel end
    if asset_base_dir and asset_base_dir ~= "" then return asset_base_dir .. "/" .. rel end
    return rel
  end

  local function add_npc(npc)
    if not npc or not npc.id or seen_npcs[npc.id] then return end
    local auto_cfg = npc_autonomy_data[npc.id] or {}
    local use_temp_sprite = false
    local temp_rel = npc.temp_sprite or auto_cfg.temp_sprite
    if type(auto_cfg.required_motions) == "table" and #auto_cfg.required_motions > 0 then
      if not motion_mod.character_motions_ready(npc.id, manifest, auto_cfg.required_motions, asset_base_dir) then
        local temp_full = resolve_temp(temp_rel)
        if temp_full and game_loader.file_exists(temp_full) then
          use_temp_sprite = true
          if inst.dbg then
            inst.dbg:info("[npc] using temp standing sprite for '" .. tostring(npc.id) .. "' until motions are baked")
          end
        else
          if inst.dbg then
            inst.dbg:info("[npc] skipping '" .. tostring(npc.id) .. "' (motions missing or incomplete)")
          end
          return
        end
      end
    end
    seen_npcs[npc.id] = true
    local pos = npc.pos or auto_cfg.pos or { 0, 0 }
    local nmotions, mode, idle_nm
    if use_temp_sprite then
      local tw = npc.temp_sprite_w or auto_cfg.temp_sprite_w or 84
      local th = npc.temp_sprite_h or auto_cfg.temp_sprite_h or 360
      local tfull = resolve_temp(temp_rel)
      nmotions = make_temp_sprite_motion(tfull, tw, th)
      mode = "wallpaper"
      idle_nm = { w = tw, h = th, anchor_x = 0.5, anchor_y = 0.96, height_cm = 170 }
    elseif npc.sprite_fallback or auto_cfg.sprite_fallback then
      local npc_char_def = characters_actors[npc.id] or {}
      local npc_motion_roles = (type(npc_char_def.motion_roles) == "table") and npc_char_def.motion_roles or {}
      local standing_key = npc_motion_roles.standing_front_left or "idle_front_left_1"
      nmotions = motion_mod.build_npc_motions(npc.id, manifest, nil, npc_motion_roles)
      if not nmotions.M_IDLE_FRONT_LEFT then
        local srel = npc.sprite_fallback or auto_cfg.sprite_fallback
        local sfull = resolve_temp(srel)
        local tw = npc.w or auto_cfg.w or 120
        local th = npc.h or auto_cfg.h or 300
        nmotions = make_temp_sprite_motion(sfull, tw, th)
        idle_nm = { w = tw, h = th, anchor_x = 0.5, anchor_y = 0.96, height_cm = 170 }
      else
        local npc_ms = manifest and manifest.characters and manifest.characters[npc.id] and manifest.characters[npc.id].motions
        idle_nm = npc_ms and (npc_ms[standing_key] or npc_ms.idle_front_left_1)
      end
      mode = npc.autonomy or auto_cfg.autonomy or "wallpaper"
    else
      local npc_char_def = characters_actors[npc.id] or {}
      local npc_motion_roles = (type(npc_char_def.motion_roles) == "table") and npc_char_def.motion_roles or {}
      local standing_key = npc_motion_roles.standing_front_left or "idle_front_left_1"
      nmotions = motion_mod.build_npc_motions(npc.id, manifest, nil, npc_motion_roles)
      local npc_ms = manifest and manifest.characters and manifest.characters[npc.id] and manifest.characters[npc.id].motions
      idle_nm = npc_ms and (npc_ms[standing_key] or npc_ms.idle_front_left_1)
      mode = npc.autonomy or auto_cfg.autonomy or "wallpaper"
    end

    local fig_h = (manifest and manifest.figure_height_px) or place.figure_height_px or 360
    local height_cm = (idle_nm and idle_nm.height_cm) or 178
    local ref_h = (manifest and manifest.reference_height_cm) or place.actor_height_cm or 170
    local ratio = height_cm / ref_h
    local meas_speed_px, meas_speed_cm = motion_mod.compute_character_walk_speed(manifest, npc.id)

    npc_defs[npc.id] = {
      id = npc.id,
      name = npc.name or auto_cfg.name or npc.id,
      px_per_cm = fig_h / ref_h,
      speed = meas_speed_px or npc.speed or auto_cfg.speed or 115,
      speed_cm_s = meas_speed_cm,
      w = (idle_nm and idle_nm.w) or math.floor(114 * ratio + 0.5),
      h = (idle_nm and idle_nm.h) or math.floor(364 * ratio + 0.5),
      anchor_x = (idle_nm and idle_nm.anchor_x) or 0.5,
      anchor_y = (idle_nm and idle_nm.anchor_y) or 0.96,
      hubs = { "front_left", "front_right", "back_left", "back_right" },
      shadow = place.shadow,
      color = auto_cfg.color or (idata and idata.colors and idata.colors[npc.id]) or "#9AD1FF",
      autonomy = mode,
      autonomy_opts = npc.autonomy_opts or auto_cfg.autonomy_opts,
      points_of_interest = npc.points_of_interest or auto_cfg.points_of_interest,
      menu = npc.menu or auto_cfg.menu,
      room_menus = npc.room_menus or auto_cfg.room_menus,
      look_lines = npc.look_lines or auto_cfg.look_lines,
      default_talk = npc.default_talk or auto_cfg.default_talk,
      talk = npc.talk or auto_cfg.talk,
      talk_by_room = npc.talk_by_room or auto_cfg.talk_by_room,
      talk_by_state = npc.talk_by_state or auto_cfg.talk_by_state,
      talk_stand = npc.talk_stand or auto_cfg.talk_stand,
      talk_stand_offset = npc.talk_stand_offset or auto_cfg.talk_stand_offset,
      home_pos = pos,
      home_room = room_id,
      motions = nmotions,
      is_temp_sprite = use_temp_sprite,
    }
    npc_spawns[#npc_spawns + 1] = {
      id = npc.id,
      x = pos[1],
      y = pos[2],
      dir = npc.facing or auto_cfg.facing or "front_left",
    }
    if mode ~= "free" then
      obstacles[#obstacles + 1] = M.npc_obstacle(npc)
    end
  end

  for _, npc in ipairs((idata and idata.npcs) or {}) do
    add_npc(npc)
  end
  for nid, auto_cfg in pairs(npc_autonomy_data) do
    if not seen_npcs[nid] and type(auto_cfg) == "table" and auto_cfg.room == room_id then
      add_npc({
        id = nid,
        name = auto_cfg.name,
        pos = auto_cfg.pos,
        facing = auto_cfg.facing,
        talk_stand = auto_cfg.talk_stand,
        sprite_fallback = auto_cfg.sprite_fallback,
      })
    end
  end
  return hotspots, obstacles, npc_spawns, npc_defs
end

function M.apply_cursor(inst, key, spec)
  if inst._last_cursor_key == key then return end
  inst._last_cursor_key = key
  if pyro and pyro.game and type(pyro.game.set_cursor) == "function" then
    pcall(pyro.game.set_cursor, spec)
  end
end

function M.hover_label_at(inst, x, y, T)
  if not inst.room then return nil end
  local hit = hotspot_mod.pick(x, y, inst.room, inst.actors, inst.player_id)
  if hit.kind == "actor" and hit.target then
    return T("UI-HOVER.TALK") .. (hit.target.name or hit.target.id)
  elseif hit.kind == "hotspot" and hit.target then
    if hit.target.kind == "door" then
      return T("UI-HOVER.OPEN") .. (hit.target.name or hit.target.label or hit.target.id)
    end
    return T("UI-HOVER.LOOK") .. (hit.target.name or hit.target.label or hit.target.id)
  end
  return nil
end

function M.update_hover_cursor(inst, cursors_cfg, T)
  cursors_cfg = cursors_cfg or {}
  if inst.menu and inst.menu:is_open() then
    inst.hovered_choice = nil
    inst.hover_label = nil
    M.apply_cursor(inst, inst.menu:is_hovering() and "pointer" or "default", inst.menu:is_hovering() and "pointer" or "default")
    return
  end
  if inst.modal_play and inst.modal_play:is_open() then
    inst.hovered_choice = nil
    inst.hover_label = nil
    local over = inst.modal_play.hover_hotspot or inst.modal_play.hover_control
    M.apply_cursor(inst, over and "pointer" or "default", over and "pointer" or "default")
    return
  end
  if inst.inventory_drawer and inst.inventory_drawer:is_open() then
    inst.hovered_choice = nil
    inst.hover_label = nil
    local over = inst.inventory_drawer.hovered_item or inst.inventory_drawer.hovered_bag
    M.apply_cursor(inst, over and "pointer" or "default", over and "pointer" or "default")
    return
  end
  if inst.inventory_drawer and inst.inventory_drawer:has_held_item() then
    inst.hovered_choice = nil
    local hp_held = inst.hover_pos
    if hp_held and inst.room then
      local hit_held = hotspot_mod.pick(hp_held.x, hp_held.y, inst.room, inst.actors, inst.player_id)
      local item_name = inst:item_label(inst.inventory_drawer:get_held_item())
      if hit_held.kind == "actor" and hit_held.target then
        inst.hover_label = item_name .. " -> " .. (hit_held.target.name or hit_held.target.id)
      elseif hit_held.kind == "hotspot" and hit_held.target then
        inst.hover_label = item_name .. " -> " .. (hit_held.target.name or hit_held.target.label or hit_held.target.id)
      else
        inst.hover_label = nil
      end
    else
      inst.hover_label = nil
    end
    inst.inventory_drawer:apply_held_cursor(inst)
    return
  end
  if inst.hover_inside == false and inst.hover_pos ~= nil then
    inst.hovered_choice = nil
    inst.hover_label = nil
    M.apply_cursor(inst, "default", "default")
    return
  end
  local hp = inst.hover_pos
  local W = (inst.room and inst.room.width) or 1280
  local H = (inst.room and inst.room.height) or 720
  local g_ref = (pyro and pyro.game) or nil

  local active_choices = inst.dialog and inst.dialog.active_choices
  if active_choices and #active_choices > 0 then
    inst.hover_label = nil
    if hp then
      local idx = pres.hit_choice(hp.x, hp.y, active_choices, W, H, inst.dialog.choice_anchor, nil, g_ref)
      inst.hovered_choice = idx
      inst.dialog.hovered_choice = idx
      if idx then
        M.apply_cursor(inst, "pointer", "pointer")
        return
      end
    else
      inst.hovered_choice = nil
      inst.dialog.hovered_choice = nil
    end
    M.apply_cursor(inst, "default", "default")
    return
  end
  inst.hovered_choice = nil
  if inst.dialog then inst.dialog.hovered_choice = nil end

  if inst.dialog and inst.dialog.active then
    inst.hover_label = nil
    M.apply_cursor(inst, "next", cursors_cfg.next or "pointer")
    return
  end

  if not hp or not inst.room then
    inst.hover_label = nil
    M.apply_cursor(inst, "default", "default")
    return
  end
  local hit = hotspot_mod.pick(hp.x, hp.y, inst.room, inst.actors, inst.player_id)
  if hit.kind == "actor" and hit.target then
    inst.hover_label = T("UI-HOVER.TALK") .. (hit.target.name or hit.target.id)
    M.apply_cursor(inst, "talk", cursors_cfg.talk or "pointer")
  elseif hit.kind == "hotspot" and hit.target then
    if hit.target.kind == "door" then
      inst.hover_label = T("UI-HOVER.OPEN") .. (hit.target.name or hit.target.label or hit.target.id)
      M.apply_cursor(inst, "pointer", "pointer")
    else
      inst.hover_label = T("UI-HOVER.LOOK") .. (hit.target.name or hit.target.label or hit.target.id)
      M.apply_cursor(inst, "eye", cursors_cfg.eye or "pointer")
    end
  else
    inst.hover_label = nil
    M.apply_cursor(inst, "default", "default")
  end
end

function M.make_midground_draw(inst)
  return function(g, _W, _H, _snap, load_img, load_anim_img)
    if inst.draw_doors then
      inst:draw_doors(g, load_img, load_anim_img)
    end
    local mk = inst.click_mark
    if mk and inst.room then
      local s = world.depth_scale(mk.y, inst.room.scale)
      local k = 1.9 - 0.9 * math.min(1, mk.t / 0.25)
      local rx, ry = 34 * s * k, 11 * s * k
      local col = mk.t < 0.55 and "#FFD166" or "#FFD16680"
      for i = 0, 23 do
        local a1, a2 = i * math.pi / 12, (i + 1) * math.pi / 12
        local x1, y1 = math.floor(mk.x + rx * math.cos(a1) + 0.5), math.floor(mk.y + ry * math.sin(a1) + 0.5)
        local x2, y2 = math.floor(mk.x + rx * math.cos(a2) + 0.5), math.floor(mk.y + ry * math.sin(a2) + 0.5)
        g.line(x1, y1, x2, y2, col)
        g.line(x1, y1 + 1, x2, y2 + 1, col)
      end
    end
  end
end

local function normalize_path_segments(path)
  local s = tostring(path or ""):gsub("\\", "/")
  local parts = {}
  local is_abs = s:sub(1, 1) == "/" or s:match("^%a:/") ~= nil
  for seg in s:gmatch("[^/]+") do
    if seg == "." then
      -- skip
    elseif seg == ".." then
      if #parts > 0 and parts[#parts] ~= ".." then
        parts[#parts] = nil
      elseif not is_abs then
        parts[#parts + 1] = ".."
      end
    else
      parts[#parts + 1] = seg
    end
  end
  return parts
end

local function detect_build_folder(root_dir)
  local parts = normalize_path_segments(root_dir)
  if #parts > 0 and parts[#parts] ~= ".." and not parts[#parts]:match("^%a:$") then
    return parts[#parts]
  end
  local pwd = os and os.getenv and (os.getenv("PWD") or os.getenv("CD"))
  if pwd and pwd ~= "" then
    local pparts = normalize_path_segments(pwd)
    if #pparts > 0 and pparts[#pparts] ~= ".." and not pparts[#pparts]:match("^%a:$") then
      return pparts[#pparts]
    end
  end
  return nil
end

local function format_build_label(hud_cfg, gdef, game_id, root_dir)
  if hud_cfg and type(hud_cfg.version_label) == "string" and hud_cfg.version_label ~= "" then
    return hud_cfg.version_label
  end
  local folder = detect_build_folder(root_dir)
  local tag = "build " .. (folder or tostring((gdef and (gdef.id or gdef.title)) or game_id or "local"))
  if hud_cfg and type(hud_cfg.version_prefix) == "string" and hud_cfg.version_prefix ~= "" then
    return hud_cfg.version_prefix .. " " .. tag
  end
  return tag
end
M.detect_build_folder = detect_build_folder
M.format_build_label = format_build_label

function M.make_hud_draw(inst, hud_cfg, gdef, root_dir)
  hud_cfg = hud_cfg or {}
  gdef = gdef or {}
  local build_label = format_build_label(hud_cfg, gdef, gdef.id, root_dir or inst._root_dir)
  return function(g, W, H, snap)
    local h = H or 720
    local w_scr = W or 1280
    local cap_label = inst.draw_cap and tostring(inst.draw_cap) or "off"
    local ss_label = inst.enable_start_stop and "ON" or "OFF"
    g.text(8, h - 48, build_label, inst:get_theme().name, { scale = 1 })
    g.text(8, h - 32, "start/stop [F3]: " .. ss_label, inst.enable_start_stop and "#80ED99" or "#FF595E", { scale = 1 })
    g.text(8, h - 16, "draw cap: " .. cap_label, "#A8DADC", { scale = 1 })
    local has_choices = inst.dialog and inst.dialog.active_choices and #inst.dialog.active_choices > 0
    if not has_choices and inst.hover_label and inst.hover_label ~= "" then
      local tw = pres.text_width(inst.hover_label, 1, g)
      local tx = math.floor((w_scr - tw) / 2 + 0.5)
      pres.draw_outlined_text(g, tx, h - 34, inst.hover_label, "#FFFFFF", 1, pres.OUTLINE_COLOR)
    end
    local errs = inst.walk_errors
    if errs and #errs > 0 then
      local bx, by, bw = 12, 68, 760
      local bh = 24 + #errs * 16
      g.fill(bx, by, bw, bh, "#3D0C11")
      g.rect(bx, by, bw, bh, "#FF595E")
      g.text(bx + 10, by + 6, string.format("WALK MOTION ERROR (%d):", #errs), "#FF595E", { scale = 1 })
      for i, msg in ipairs(errs) do
        g.text(bx + 10, by + 6 + i * 16, msg, "#FFFFFF", { scale = 1 })
      end
    end
    if inst.show_pack_info then
      local pl = (snap and snap.player) or (inst:player())
      local drawn_h = 0
      if pl and inst.room and inst.room.scale then
        local s = world.depth_scale(pl.y, inst.room.scale)
        drawn_h = s * ((inst.manifest and inst.manifest.figure_height_px) or 0)
      end
      local line1 = string.format(
        "PACK fig_h=%dpx  fps=%d  build=%d",
        (inst.manifest and inst.manifest.figure_height_px) or 0,
        (inst.manifest and inst.manifest.fps) or 0,
        (inst.manifest and inst.manifest.build) or 0
      )
      local draw_fps = (inst._draw_stats and inst._draw_stats.fps) or inst.actual_fps or 0
      local line2 = string.format(
        "DRAW h=%.1fpx  actual_fps=%.1f  pos=(%.0f,%.0f)",
        drawn_h,
        draw_fps,
        pl and pl.x or 0,
        pl and pl.y or 0
      )
      g.fill(12, 12, 420, 48, "#0F111A")
      g.rect(12, 12, 420, 48, "#4EA8DE")
      g.text(22, 20, line1, "#FFFFFF", { scale = 1 })
      g.text(22, 38, line2, "#FFD166", { scale = 1 })
    end
    if inst.ending_screen and inst.ending_screen:is_active() then
      inst.ending_screen:draw(g, w_scr, h, inst)
    end
  end
end

return M
