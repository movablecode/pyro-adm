-- plugins/local/adm/modules/boot.lua
-- Generic ADM game boot/lifecycle: loads a Game PAK, wires subsystems
-- (assets, behavior, input, events, room_builder, scene_setup, click_dispatch,
-- dialog_chain), provides start/stop toggle, launch, and run_game.
-- Contains ZERO game-specific values.

local pres = require("modules.presentation")
local game_loader = require("modules.game_loader")
local game_settings_mod = require("modules.game_settings")
local json_mod = require("modules.json")
local motion_mod = require("modules.motion")
local sb = require("modules.scene_builder")
local assets_mod = require("modules.assets")
local behavior_mod = require("modules.behavior")
local input_mod = require("modules.input")
local room_builder = require("modules.room_builder")
local scene_setup = require("modules.scene_setup")
local events_mod = require("modules.events")

local M = {
  RELOAD_INTERVAL = assets_mod.RELOAD_INTERVAL,
  ROAM_IDLE_TIMEOUT_S = behavior_mod.ROAM_IDLE_TIMEOUT_S,
}

local resolve_rel_to = assets_mod.resolve_rel_to

local function normalize_game_path(dir_or_path)
  local p = tostring(dir_or_path or "."):gsub("[/\\]+$", "")
  if p:lower():match("%.lua$") then
    return p, p:match("^(.*)[/\\][^/\\]+$") or "."
  end
  return p .. "/game.lua", p
end

local function load_puzzles(inst, puzzle_index_path, puzzle_path)
  inst._puzzle_opts = {
    build_exit = function(room, hs, ex)
      return inst:build_single_exit(room, hs, ex)
    end,
  }
  local idx_f = puzzle_index_path and io.open(puzzle_index_path, "r")
  if idx_f then
    idx_f:close()
    local ok_idx, _idx_or_err = inst:load_puzzle_index(puzzle_index_path, inst._puzzle_opts)
    if not ok_idx and inst.dbg then
      inst.dbg:warn("[puzzle] index load failed: " .. tostring(_idx_or_err))
    end
  elseif puzzle_path then
    local ok_pz, spec_or_err, pz_text = inst:load_puzzle(puzzle_path, inst._puzzle_opts)
    if ok_pz then
      inst._last_puzzle_text = pz_text
    elseif pz_text == nil and spec_or_err and not tostring(spec_or_err):find("No such file", 1, true)
      and not tostring(spec_or_err):find("cannot open", 1, true) then
      if inst.dbg then inst.dbg:warn("[puzzle] load failed: " .. tostring(spec_or_err)) end
    end
  end
end

function M.new_game(adm, opts)
  opts = opts or {}
  local game_path, inferred_root = normalize_game_path(opts.game_path or opts.game_dir or ".")
  local root_dir = opts.root_dir or inferred_root
  local json = opts.json or json_mod

  local loaded, load_err = game_loader.load(game_path, {
    adm_version = adm.VERSION,
    json_decode = json.decode,
    root_dir = root_dir,
    manifest_path = opts.manifest_path,
    settings_path = opts.settings_path,
    puzzle_index_path = opts.puzzle_index_path,
    puzzle_path = opts.puzzle_path,
    doors_path = opts.doors_path,
    events_path = opts.events_path,
    characters_path = opts.characters_path,
    npc_autonomy_path = opts.npc_autonomy_path,
    place_path = opts.place_path,
    interact_path = opts.interact_path,
    place2_path = opts.place2_path,
    interact2_path = opts.interact2_path,
    require_manifest = (opts.require_manifest ~= false),
  })
  assert(loaded, "failed to load game definition: " .. tostring(load_err))

  local gdef = loaded.game
  local plugin_dir = opts.plugin_dir or loaded.plugin_dir or root_dir
  local asset_base = opts.asset_base or root_dir
  local game_id = gdef.id
  local player_id = gdef.player_id
  local start_place_id = gdef.start_place
  local default_event_id = gdef.default_event_id
  local end_flag = gdef.end_flag
  local hud_cfg = gdef.hud or {}
  local hotkeys_cfg = gdef.hotkeys or {}
  local logs_cfg = gdef.logs or {}
  local dock_cfg = gdef.dock or {}
  local cursors_cfg = gdef.cursors or {}
  local font_cfg = gdef.font or {}
  local ci_cfg = gdef.character_interact or {}
  local dc_cfg = gdef.dialog_chain or {}

  local tdb = loaded.text_db
  local function T(id) return tdb:get(id) end

  local settings = loaded.settings
  local pending_settings_warns = loaded.settings_warns or {}
  local walk_cfg = settings.walk
  local idle_gs = settings.idle
  local doors_gs = settings.doors
  local cam_gs = settings.camera
  local intro_gs = settings.intro_card
  local exp_gs = settings.expression_cut
  local ui_gs = settings.ui
  game_settings_mod.apply(nil, settings, adm.modules)

  local manifest = loaded.manifest or { motions = {}, fps = 24, figure_height_px = 360 }
  local primary_rec = loaded.places[1]
  local place = primary_rec.place
  local interact_data = primary_rec.interact or {}
  local doors_data = loaded.doors_data or {}
  local events_data = loaded.events_data or {}

  local walk_m = (manifest.motions and manifest.motions.walk_left) or { height_cm = 170 }
  local idle_m = (manifest.motions and manifest.motions.idle_front_left_1) or { w = 120, h = 300, anchor_x = 0.5, anchor_y = 0.96 }
  local px_per_cm = (manifest.figure_height_px or 360) / (walk_m.height_cm or 170)
  local start_rec = loaded.place_by_id[start_place_id] or primary_rec
  local spawn = (start_rec.place and start_rec.place.spawn) or place.spawn or {}
  local start_x = opts.start_x or spawn.x or (place.width / 2)
  local start_y = opts.start_y or spawn.y or ((place.floor_polygon and place.floor_polygon[1][2]) or (place.height * 0.8))
  local start_dir = opts.start_dir or spawn.dir or "front_left"

  local theme_cfg = loaded.theme_cfg
  local intro_cfg = (loaded.characters and loaded.characters.intro_card) or {}
  local inst = adm.new({
    show_debug = (hud_cfg.show_debug == true),
    dialog_auto_advance = (opts.dialog_auto_advance ~= nil) and opts.dialog_auto_advance or gdef.dialog_auto_advance,
    dt_clamp = opts.dt_clamp or cam_gs.dt_clamp_s,
    fixed_dt = opts.fixed_dt or cam_gs.fixed_dt_s,
    max_accum = opts.max_accum or cam_gs.max_accum_s,
    debug_output_title = gdef.debug_output_title or ("Debug Output: " .. tostring(gdef.title or game_id)),
    theme = theme_cfg and theme_cfg.active or nil,
    intro_card_opts = {
      lead_s = opts.intro_lead_s or intro_gs.lead_s,
      style = intro_cfg.style or "wide",
      skip_hint = intro_cfg.skip_hint,
    },
    expression_cut_opts = {
      enter_s = exp_gs.enter_s,
      hold_s = exp_gs.hold_s,
      exit_s = exp_gs.exit_s,
    },
    modal_play_opts = {
      sound = opts.sound,
      base_dir = asset_base,
      default_look_label = T("UI-VERB.LOOK"),
      default_action_label = T("UI-VERB.DO"),
      default_look_text = T("UI-MODAL.DEFAULT_LOOK"),
    },
  })
  inst._game_def = gdef
  inst.end_flag = end_flag
  inst._theme_cfg = theme_cfg
  inst._plugin_dir = plugin_dir
  inst._root_dir = root_dir
  local is_headless = (opts.headless == true) or (_G.M0_NO_AUTOSTART == true) or not (pyro and pyro.game)
  inst.settings_path = loaded.settings_path
  local logs_enabled = (logs_cfg.enabled == true)
  if opts.click_refusal_log_path ~= nil then
    inst.click_refusal_log_path = opts.click_refusal_log_path
  elseif is_headless or not logs_enabled then
    inst.click_refusal_log_path = false
  elseif logs_cfg.click_refusals then
    inst.click_refusal_log_path = resolve_rel_to(root_dir, logs_cfg.click_refusals)
  else
    inst.click_refusal_log_path = false
  end
  inst.game_settings = settings
  inst._last_settings_text = loaded.settings_raw_text
  inst.reload_interval_s = cam_gs.reload_interval_s
  inst.text_db = tdb
  for _, wmsg in ipairs(pending_settings_warns) do
    if inst.dbg then inst.dbg:warn(wmsg) end
  end
  inst.theme_name = (theme_cfg and theme_cfg.ACTIVE) or "default"
  function inst:cycle_theme()
    local cfg = self._theme_cfg
    if not (cfg and type(cfg.next_name) == "function" and type(cfg.get) == "function") then
      return nil
    end
    local nxt = cfg.next_name(self.theme_name)
    self.theme_name = nxt
    self:set_theme(cfg.get(nxt), "THEME: " .. nxt)
    return nxt
  end
  inst.renderer.show_hud = false
  inst.manifest_path = loaded.manifest_path
  inst.place_path = primary_rec.place_path
  inst.interact_path = primary_rec.interact_path
  inst.doors_path = loaded.doors_path
  inst.manifest = manifest
  inst.place = place
  inst.interact_data = interact_data
  inst.doors_data = doors_data
  inst.events_path = loaded.events_path
  inst.events_data = events_data
  inst.puzzle_path = loaded.puzzle_fallback_path
  inst.puzzle_index_path = loaded.script_index_path

  events_mod.attach_cutscene(inst, {
    cutscene_mod = adm.modules.cutscene,
    asset_base = asset_base,
    sound = opts.sound,
    default_event_id = default_event_id,
  })

  inst.door_frames = {}
  for did in pairs(doors_data) do
    inst.door_frames[did] = 0
  end
  inst.door_uses = {}
  inst.door_log = {}
  inst.active_door = nil
  inst.ix = opts.interact or {
    STAND_NEAR_PX = sb.STAND_NEAR_PX,
    HOVER_CLICK_DURATION = sb.HOVER_CLICK_DURATION,
    convert_hotspot = sb.convert_hotspot,
    npc_obstacle = sb.npc_obstacle,
    target_hub_from_pos = sb.target_hub_from_pos,
    text_width = pres.text_width,
    line_height = pres.line_height,
    line_duration = pres.line_duration,
    wrap_text = pres.wrap_text,
    draw_outlined_text = pres.draw_outlined_text,
  }
  inst.walk_speed_cm_s = motion_mod.compute_walk_speed_cm_s(manifest)
  inst.walk_errors = {}
  inst.show_pack_info = (opts.show_pack_info == true)
  inst.reload_timer = 0
  inst.actual_fps = 0
  inst._fps_frames = 0
  inst._fps_accum = 0
  inst._last_manifest_text = loaded.manifest_text
  inst._last_place_text = primary_rec.place_text
  inst._last_interact_text = primary_rec.interact_text

  inst.hotspot_looks = {}
  inst.active_talk_npc = nil
  inst.talk_last_clip = {}
  inst.talk_log = {}
  inst._talk_seed = opts.talk_seed or 13579
  inst.hover_label = nil
  inst.hover_label_timer = 0
  inst.hover_pos = nil
  inst.hover_inside = false
  inst.hovered_choice = nil
  inst._last_cursor_key = nil
  inst.menu = adm.modules.menu.new({
    screen_w = place.width or 1280,
    screen_h = place.height or 720,
    more_label = T("UI-VERB.MORE"),
  })
  inst.pending_interact = nil

  local roam_cfg = place.roam or {}
  if opts.roam_enabled ~= nil then
    inst.roam_enabled = opts.roam_enabled
  else
    inst.roam_enabled = (roam_cfg.enabled ~= false)
  end
  inst.roam_idle_timeout_s = opts.roam_idle_timeout_s or roam_cfg.idle_timeout_s or idle_gs.roam_idle_timeout_s
  inst.enable_click_turns = (opts.enable_click_turns == true)
  inst.enable_start_stop = (opts.enable_start_stop == nil) and true or (opts.enable_start_stop == true)
  inst.idle_input_timer = 0
  inst.game_uptime_s = 0
  inst.no_input_timer_s = 0
  inst.rare_idle_cooldown_s = 0
  inst.rare_idle_cfg = (type(place.rare_idle) == "table") and place.rare_idle or nil
  inst.rare_idle_loaded = false
  inst.rare_idle_load_count = 0
  inst.rare_idle_play_count = 0
  inst.rare_idle_interrupt_count = 0
  inst.rare_idle_skip_count = 0
  inst.rare_idle_log = {}
  inst.last_roam_action = nil
  inst.last_roam_clip = nil
  inst._roam_seed = opts.roam_seed or 24680
  inst._roam_history = {}

  local scale_cfg = motion_mod.make_scale_cfg(place, manifest)
  local npc_autonomy_data = loaded.npc_autonomy or {}
  local characters_actors = (loaded.characters and loaded.characters.actors) or {}

  local function build_room_parts(idata, base_obstacles, room_id, room_place)
    return sb.build_interact_room_parts(inst, idata, base_obstacles, room_id, {
      manifest = inst.manifest,
      place = room_place or inst.place,
      npc_autonomy_data = npc_autonomy_data,
      characters_actors = characters_actors,
      asset_base_dir = plugin_dir,
    })
  end

  inst:configure_doors({
    base_dir = plugin_dir,
    open_clip_id = "M_DOOR_OPEN",
    open_start_frame = doors_gs.open_start_frame,
    open_end_frame = doors_gs.open_end_frame,
    close_start_frame = doors_gs.close_start_frame,
    close_end_frame = doors_gs.close_end_frame,
    max_frame = doors_gs.max_frame,
    two_step_turn_speed = doors_gs.two_step_turn_speed,
    dir_to_hub = motion_mod.dir_to_hub,
    pick_turn_steps = motion_mod.pick_turn_steps,
    make_clip_action = motion_mod.make_clip_action,
  })

  local player_char_def = characters_actors[player_id] or {}
  local player_motion_roles = (type(player_char_def.motion_roles) == "table") and player_char_def.motion_roles or {}
  local standing_idle_key = player_motion_roles.standing_front_left or "idle_front_left_1"
  idle_m = (manifest.motions and manifest.motions[standing_idle_key])
    or (manifest.motions and manifest.motions.idle_front_left_1)
    or idle_m

  local room_list, init_actors = room_builder.build_room_list(inst, loaded, {
    place = place,
    interact_data = interact_data,
    gdef = gdef,
    game_id = game_id,
    player_id = player_id,
    start_place_id = start_place_id,
    spawn = spawn,
    start_x = start_x,
    start_y = start_y,
    start_dir = start_dir,
    manifest = manifest,
    scale_cfg = scale_cfg,
    px_per_cm = px_per_cm,
    idle_m = idle_m,
    player_char_def = player_char_def,
    player_motion_roles = player_motion_roles,
    build_room_parts = build_room_parts,
  })

  local ci_menu = {}
  if type(ci_cfg.default_menu) == "table" then
    for _, item in ipairs(ci_cfg.default_menu) do
      ci_menu[#ci_menu + 1] = {
        label = item.label or (item.label_id and T(item.label_id)) or item.action,
        action = item.action,
      }
    end
  end

  inst:load_data({
    base_dir = plugin_dir,
    pack = {
      id = game_id,
      title = place.title or gdef.title or game_id,
      player_id = player_id,
      start_room = start_place_id,
      inventory_label = interact_data.inventory_label,
    },
    items = loaded.items_data or interact_data.items or {},
    character_interact = {
      default_menu = (#ci_menu > 0) and ci_menu or nil,
      default_look_text = ci_cfg.default_look_text or "{name}.",
      default_talk_text = ci_cfg.default_talk_text or (ci_cfg.default_talk_text_id and T(ci_cfg.default_talk_text_id)) or nil,
      default_stand_offset = ci_cfg.default_stand_offset or 110,
      end_flag = end_flag,
    },
    characters = loaded.intro_cards or {},
    expression_cuts = loaded.expression_cuts or {},
    rooms = room_list,
    actors = init_actors,
    scripts = {},
  })

  for _, mrec in ipairs(loaded.modals or {}) do
    if type(mrec.def) == "table" and inst.register_modal_scenes then
      inst:register_modal_scenes(mrec.def, asset_base)
    end
  end

  load_puzzles(inst, loaded.script_index_path, loaded.puzzle_fallback_path)

  local pl_init = inst:player()
  if pl_init then
    pl_init.walk_transitions = motion_mod.build_walk_transitions(manifest, inst.enable_start_stop)
  end

  function inst:set_start_stop_enabled(flag)
    self.enable_start_stop = (flag == true)
    local pl = self:player()
    if pl then
      if not pl.walk_transitions then
        pl.walk_transitions = motion_mod.build_walk_transitions(self.manifest, self.enable_start_stop)
      else
        pl.walk_transitions.enabled = self.enable_start_stop
      end
    end
  end

  inst.midground_draw = sb.make_midground_draw(inst)
  inst.hud_draw = sb.make_hud_draw(inst, hud_cfg, gdef, root_dir)

  inst:configure_talk_mouth({
    front_prefix = "M_TALK_FRONT_LEFT",
    back_prefix = "M_TALK_BACK_LEFT",
    seed = opts.talk_seed or 13579,
    dir_to_hub = motion_mod.dir_to_hub,
  })

  function inst:update_hover_cursor()
    return sb.update_hover_cursor(self, cursors_cfg, T)
  end

  scene_setup.setup(inst, {
    opts = opts,
    T = T,
    gdef = gdef,
    game_id = game_id,
    place = place,
    interact_data = interact_data,
    dock_cfg = dock_cfg,
    font_cfg = font_cfg,
    walk_cfg = walk_cfg,
    ui_gs = ui_gs,
    root_dir = root_dir,
    plugin_dir = plugin_dir,
    is_headless = is_headless,
    default_reload_interval = M.RELOAD_INTERVAL,
  })

  local _, startup_walk_errors = motion_mod.validate_walk_directions(inst:player(), adm.modules.actor)
  motion_mod.report_walk_errors(inst, startup_walk_errors)

  function inst:cycle_draw_cap()
    if self.draw_cap == nil then
      self:set_draw_cap(30)
    elseif self.draw_cap == 30 then
      self:set_draw_cap(20)
    else
      self:set_draw_cap(nil)
    end
    return self.draw_cap
  end

  assets_mod.attach(inst, {
    adm = adm,
    json = json,
    plugin_dir = plugin_dir,
    build_room_parts = build_room_parts,
    player_motion_roles = player_motion_roles,
    characters_actors = characters_actors,
    standing_idle_key = standing_idle_key,
  })

  local behavior_api = behavior_mod.attach(inst, {
    idle_mod = adm.modules.idle,
    player_char_def = player_char_def,
  })

  inst:configure_dialog_chain({
    presentation = pres,
    dir_to_hub = motion_mod.dir_to_hub,
    start_node = dc_cfg.start_node or "start",
    end_flag = end_flag,
    after_end_node = dc_cfg.after_end_node or "after_end",
    choice_anchor_offset = dc_cfg.choice_anchor_offset or { x = 65, y = 16 },
  })

  function inst:hover_label_at(x, y)
    return sb.hover_label_at(self, x, y, T)
  end

  inst:configure_click_dispatch({
    stand_near_px = sb.STAND_NEAR_PX,
    hover_click_duration = sb.HOVER_CLICK_DURATION,
    two_step_turn_speed = doors_gs.two_step_turn_speed,
    fast_walk_factor = walk_cfg.fast_factor_default,
    fast_walk_factor_min = walk_cfg.fast_factor_min,
    fast_walk_factor_max = walk_cfg.fast_factor_max,
    fast_walk_factor_step = walk_cfg.fast_factor_step,
    fast_walk_factor_default = walk_cfg.fast_factor_default,
    fast_walk_window_s = walk_cfg.double_click_s,
    fast_walk_px = walk_cfg.double_click_px,
    default_event_id = default_event_id,
    door_clips = gdef.door_clips or { rattle = "M_DOOR_RATTLE", open = "M_DOOR_OPEN", close = "M_DOOR_CLOSE" },
    blocked_door_act_clip = gdef.blocked_door_act_clip,
    dir_to_hub = motion_mod.dir_to_hub,
    pick_turn_steps = motion_mod.pick_turn_steps,
    target_hub_from_pos = sb.target_hub_from_pos,
    make_clip_action = motion_mod.make_clip_action,
    log_door = function(ev) inst:log_door(ev) end,
    close_all_open_doors = function(reason) inst:close_all_open_doors(reason) end,
    log_rare_idle = behavior_api.log_rare_idle,
    play_lines = inst._play_lines,
  })
  game_settings_mod.apply(inst, settings, adm.modules)

  inst.start_room_id = start_place_id
  inst.start_pos = { x = start_x, y = start_y }
  inst.start_dir = start_dir

  input_mod.attach(inst, {
    hotkeys_cfg = hotkeys_cfg,
    default_event_id = default_event_id,
    base_on_key = inst.on_key,
  })

  events_mod.attach_ending_continue(inst)

  if not opts.skip_opening and inst.run_puzzle_on_enter then
    inst:run_puzzle_on_enter(inst.room and inst.room.id, inst._play_lines)
  end

  return inst
end

function M.launch(adm, opts)
  opts = opts or {}
  if opts.enable_click_turns == nil then
    opts.enable_click_turns = true
  end
  local inst = M.new_game(adm, opts)
  inst:preload_sprites()
  local gdef = inst._game_def or {}
  local logs_cfg = gdef.logs or {}
  local logs_enabled = (logs_cfg.enabled == true)
  local tick_log_path = opts.tick_log_path
  if tick_log_path == nil and logs_enabled and type(logs_cfg.ticks) == "string" and logs_cfg.ticks ~= "" then
    tick_log_path = resolve_rel_to(inst._root_dir, logs_cfg.ticks)
  end
  local stall_log_path = opts.stall_log_path
  if stall_log_path == nil and logs_enabled and type(logs_cfg.stalls) == "string" and logs_cfg.stalls ~= "" then
    stall_log_path = resolve_rel_to(inst._root_dir, logs_cfg.stalls)
  end
  return inst:run({
    title = (inst.place and inst.place.title) or gdef.title or gdef.id or "Game",
    scale = opts.scale or 2,
    fps = opts.fps or 60,
    backend = opts.backend or "gpu",
    tick_log_path = tick_log_path,
    stall_log_path = stall_log_path,
  })
end

function M.run_game(adm, game_dir_or_path, opts)
  opts = opts or {}
  opts.game_path = game_dir_or_path
  if opts.launch == false then
    return M.new_game(adm, opts)
  end
  return M.launch(adm, opts)
end

return M
