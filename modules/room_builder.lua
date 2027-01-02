-- plugins/local/adm/modules/room_builder.lua
-- Builds the initial room list and actor definitions table from a loaded Game PAK.
-- Contains ZERO game-specific values.

local motion_mod = require("modules.motion")

local M = {}

function M.build_room_list(inst, loaded, ctx)
  local place = ctx.place
  local interact_data = ctx.interact_data
  local gdef = ctx.gdef
  local game_id = ctx.game_id
  local player_id = ctx.player_id
  local start_place_id = ctx.start_place_id
  local spawn = ctx.spawn
  local start_x, start_y, start_dir = ctx.start_x, ctx.start_y, ctx.start_dir
  local manifest = ctx.manifest
  local scale_cfg = ctx.scale_cfg
  local px_per_cm = ctx.px_per_cm
  local idle_m = ctx.idle_m
  local player_char_def = ctx.player_char_def
  local player_motion_roles = ctx.player_motion_roles
  local build_room_parts = ctx.build_room_parts

  local room1_id = place.id or start_place_id
  local init_hotspots, init_obstacles, init_npc_spawns, init_npc_defs =
    build_room_parts(interact_data, place.blocked_zones or {}, room1_id, place)

  local init_spawns = {
    { id = player_id, x = start_x, y = start_y, dir = start_dir },
  }
  for _, sp in ipairs(init_npc_spawns) do
    init_spawns[#init_spawns + 1] = sp
  end

  local init_actors = {
    [player_id] = {
      id = player_id,
      name = player_char_def.name or player_id,
      px_per_cm = px_per_cm,
      speed_cm_s = inst.walk_speed_cm_s,
      w = idle_m.w,
      h = idle_m.h,
      anchor_x = idle_m.anchor_x,
      anchor_y = idle_m.anchor_y,
      hubs = { "front_left", "front_right", "back_left", "back_right" },
      shadow = place.shadow,
      color = (interact_data.colors and interact_data.colors[player_id]) or player_char_def.color or "#FFFFFF",
      motions = motion_mod.build_motions_map(manifest, nil, player_motion_roles),
      idle_pools = player_char_def.idle_pools,
    },
  }
  for nid, ndef in pairs(init_npc_defs) do
    init_actors[nid] = ndef
  end

  local room_list = {
    {
      id = room1_id,
      title = place.title or gdef.title or game_id,
      bg = place.background or "assets/bg.png",
      width = place.width,
      height = place.height,
      walk_area = place.floor_polygon,
      walk_around = place.walk_around,
      look_back_cm = place.look_back_cm,
      obstacles = init_obstacles,
      hotspots = init_hotspots,
      exits = inst:build_room_exits(init_hotspots),
      scale = scale_cfg,
      spawns = init_spawns,
      data = {
        place = place,
        interact = interact_data,
        doors_set = inst:build_room_doors_set(init_hotspots),
        is_primary = true,
      },
    },
  }

  inst._room_data = {
    [room1_id] = room_list[1].data,
  }

  for i = 2, #loaded.places do
    local prec = loaded.places[i]
    local p = prec.place
    local idata = prec.interact or {}
    if type(p) == "table" and p.id then
      local r_hotspots, r_obstacles, r_npc_spawns, r_npc_defs =
        build_room_parts(idata, p.blocked_zones or {}, p.id, p)
      for nid, ndef in pairs(r_npc_defs) do
        if not init_actors[nid] then
          init_actors[nid] = ndef
        end
      end
      local r_spawn = p.spawn or spawn
      local r_spawns = {
        { id = player_id, x = r_spawn.x or start_x, y = r_spawn.y or start_y, dir = r_spawn.dir or "front_right" },
      }
      for _, sp in ipairs(r_npc_spawns) do
        r_spawns[#r_spawns + 1] = sp
      end
      local r_data = {
        place = p,
        interact = idata,
        doors_set = inst:build_room_doors_set(r_hotspots),
        is_primary = false,
      }
      inst._room_data[p.id] = r_data
      room_list[#room_list + 1] = {
        id = p.id,
        title = p.title or p.id,
        bg = p.background or "assets/bg_room02.png",
        width = p.width or place.width,
        height = p.height or place.height,
        walk_area = p.floor_polygon or place.floor_polygon,
        walk_around = p.walk_around or place.walk_around,
        look_back_cm = p.look_back_cm or place.look_back_cm,
        obstacles = r_obstacles,
        hotspots = r_hotspots,
        exits = inst:build_room_exits(r_hotspots),
        scale = motion_mod.make_scale_cfg(p, manifest),
        spawns = r_spawns,
        data = r_data,
      }
    end
  end

  return room_list, init_actors
end

return M
