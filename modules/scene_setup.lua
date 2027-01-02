-- plugins/local/adm/modules/scene_setup.lua
-- Configures inst.scene.setup (styles, dock labels/entries, font, palette,
-- on_enter_room, on_event, and every_tick callbacks) for an ADM game instance.
-- Contains ZERO game-specific values.

local motion_mod = require("modules.motion")
local assets_mod = require("modules.assets")

local M = {}

local resolve_rel_to = assets_mod.resolve_rel_to

local function build_dock_labels(T)
  return {
    save = T("UI-DOCK.SAVE"),
    load = T("UI-DOCK.LOAD"),
    settings = T("UI-DOCK.SETTINGS"),
    game = T("UI-DOCK.GAME"),
    toggle = T("UI-DOCK.TOGGLE"),
    speed_slow = T("UI-DOCK.SPEED_SLOW"),
    speed_normal = T("UI-DOCK.SPEED_NORMAL"),
    speed_fast = T("UI-DOCK.SPEED_FAST"),
    confirm_default = T("UI-DOCK.CONFIRM_DEFAULT"),
    yes = T("UI-DOCK.YES"),
    no = T("UI-DOCK.NO"),
    toast_saved = T("UI-DOCK.TOAST_SAVED"),
    toast_save_fail = T("UI-DOCK.TOAST_SAVE_FAIL"),
    toast_loaded = T("UI-DOCK.TOAST_LOADED"),
    toast_load_fail = T("UI-DOCK.TOAST_LOAD_FAIL"),
    confirm_overwrite = T("UI-DOCK.CONFIRM_OVERWRITE"),
    confirm_load = T("UI-DOCK.CONFIRM_LOAD"),
    confirm_restart = T("UI-DOCK.CONFIRM_RESTART"),
    confirm_quit = T("UI-DOCK.CONFIRM_QUIT"),
    slot_fmt = T("UI-DOCK.SLOT_FMT"),
    slot_empty_fmt = T("UI-DOCK.SLOT_EMPTY_FMT"),
    log_tab_dialog = T("UI-DOCK.LOG_TAB_DIALOG"),
    log_tab_chars_fmt = T("UI-DOCK.LOG_TAB_CHARS_FMT"),
    log_empty_chars = T("UI-DOCK.LOG_EMPTY_CHARS"),
    log_replay = T("UI-DOCK.LOG_REPLAY"),
    log_narration_tag = T("UI-DOCK.LOG_NARRATION_TAG"),
    log_empty = T("UI-DOCK.LOG_EMPTY"),
    settings_speed = T("UI-DOCK.SETTINGS_SPEED"),
    settings_hud = T("UI-DOCK.SETTINGS_HUD"),
    settings_fullscreen = T("UI-DOCK.SETTINGS_FULLSCREEN"),
    game_restart = T("UI-DOCK.GAME_RESTART"),
    game_quit = T("UI-DOCK.GAME_QUIT"),
  }
end
M.build_dock_labels = build_dock_labels

local function build_actor_decls(interact_data)
  local actor_decls = {}
  if interact_data and interact_data.colors then
    for id, col in pairs(interact_data.colors) do
      actor_decls[id] = { color = col }
    end
  end
  for _, npc in ipairs((interact_data and interact_data.npcs) or {}) do
    actor_decls[npc.id] = actor_decls[npc.id] or {}
    actor_decls[npc.id].name = npc.name or npc.id
  end
  return actor_decls
end

local function build_dock_entries(dock_cfg, T)
  local dock_entries = {}
  for _, e in ipairs(dock_cfg.entries or {}) do
    dock_entries[#dock_entries + 1] = {
      id = e.id,
      label = e.label or (e.label_id and T(e.label_id)) or e.id,
      icon = e.icon,
      action = e.action,
    }
  end
  return dock_entries
end

function M.setup(inst, ctx)
  local opts = ctx.opts or {}
  local T = ctx.T
  local gdef = ctx.gdef or {}
  local game_id = ctx.game_id
  local place = ctx.place or {}
  local interact_data = ctx.interact_data or {}
  local dock_cfg = ctx.dock_cfg or {}
  local font_cfg = ctx.font_cfg or {}
  local walk_cfg = ctx.walk_cfg or {}
  local ui_gs = ctx.ui_gs or {}
  local root_dir = ctx.root_dir
  local plugin_dir = ctx.plugin_dir
  local is_headless = ctx.is_headless
  local default_reload_interval = ctx.default_reload_interval or assets_mod.RELOAD_INTERVAL

  inst.scene.setup({
    style = "modern",
    speech = "box_overhead",
    choices = "near_speakers",
    inventory_style = "drawer",
    inventory_opts = {
      always_show = true,
      label = T("UI-INV.LABEL"),
    },
    dock_style = "corner_fan",
    dock_opts = {
      save_dir = opts.save_dir or (is_headless and ("/tmp/" .. tostring(game_id) .. "_headless_saves")
        or (dock_cfg.save_dir and resolve_rel_to(root_dir, dock_cfg.save_dir) or (plugin_dir .. "/saves"))),
      slot_count = opts.slot_count or dock_cfg.slot_count,
      fast_walk_label = (type(place.fast_walk) == "table" and place.fast_walk.label) or T("UI-FASTWALK.LABEL"),
      fast_walk_min = walk_cfg.fast_factor_min,
      fast_walk_max = walk_cfg.fast_factor_max,
      fast_walk_step = walk_cfg.fast_factor_step,
      fast_walk_default = walk_cfg.fast_factor_default,
      stagger_s = ui_gs.dock_stagger_s,
      slide_dur_s = ui_gs.dock_slide_dur_s,
      labels = build_dock_labels(T),
      entries = build_dock_entries(dock_cfg, T),
      on_new_game = function(self_inst)
        if self_inst and type(self_inst.restart_game) == "function" then
          self_inst:restart_game()
        end
      end,
    },
    cutscene_style = gdef.cutscene_style or "speech",
    palette = place.palette and { colors = place.palette, dither = 1.0 } or nil,
    font = {
      path = resolve_rel_to(root_dir, font_cfg.path),
      size = font_cfg.size or 11,
      scale = font_cfg.scale or 2,
    },
    speech_opts = {},
    choices_opts = {},
    actors = build_actor_decls(interact_data),
    on_enter_room = function(self, room_id, room)
      local rdata = (self._room_data and self._room_data[room_id]) or (room and room.data)
      if rdata then
        if rdata.place then
          self.place = rdata.place
          self.rare_idle_cfg = (type(rdata.place.rare_idle) == "table") and rdata.place.rare_idle or nil
        end
        if rdata.interact then
          self.interact_data = rdata.interact
        end
      end
      for did in pairs(self.doors_data or {}) do
        self.door_frames[did] = 0
      end
      self.active_door = nil
      self.click_mark = nil
      self.pending_interact = nil
      self.active_talk_npc = nil
      self.hover_label = nil
      self.hover_label_timer = 0
      self.hovered_choice = nil
      if self.dialog and type(self.dialog.cancel) == "function" then
        self.dialog:cancel({ clear_npc = true, clear_mouths = true })
      end
      self.idle_input_timer = 0
      self.no_input_timer_s = 0
      local pl = self:player()
      if pl then
        pl.walk_transitions = motion_mod.build_walk_transitions(self.manifest, self.enable_start_stop)
      end
      if self.update_hover_cursor then self:update_hover_cursor() end
      if self.configure_player_autonomy then self:configure_player_autonomy() end
    end,
    on_event = function(self, event_name, _payload)
      if event_name == "dialog_done" then
        self:update_hover_cursor()
      elseif event_name == "room_transition_done" then
        self:run_puzzle_on_enter(self.room and self.room.id, self._play_lines)
      end
    end,
    every_tick = function(self, dt)
      if self.cutscene and self.cutscene:is_active() then
        self.cutscene:update(dt)
        if self.autonomy and self.autonomy.touch_input then self.autonomy:touch_input(self.player_id) end
      end
      if self.click_mark then
        self.click_mark.t = self.click_mark.t + (dt or 0)
        if self.click_mark.t >= 0.8 then self.click_mark = nil end
      end
      self.reload_timer = self.reload_timer + (dt or 0)
      local reload_iv = self.reload_interval_s or default_reload_interval
      if self.reload_timer >= reload_iv then
        self.reload_timer = self.reload_timer - reload_iv
        self:check_hot_reload()
      end
      if dt and dt > 0 then
        self.game_uptime_s = (self.game_uptime_s or 0) + dt
        local pl_st = self.autonomy and self.autonomy.states and self.autonomy.states[self.player_id]
        if pl_st and pl_st.rare_idle then
          self.no_input_timer_s = pl_st.no_input_timer_s or 0
          self.rare_idle_cooldown_s = pl_st.rare_idle_cooldown_s or 0
        end
      end
    end,
  })
end

return M
