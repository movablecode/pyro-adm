-- pyro-adm — Standalone pure-Lua adventure middleware for pyro.game.
-- Zero dependency on ACM. Uses Pyro core APIs directly (pyro.game, pyro.debug_output).

local function script_dir()
  local info = debug and debug.getinfo and debug.getinfo(1, "S")
  local src = info and info.source or ""
  if src:sub(1, 1) == "@" then src = src:sub(2) end
  return src:match("^(.*)[/\\][^/\\]+$") or "."
end

local SELF_DIR = script_dir()
local pkg_entry = SELF_DIR .. "/?.lua;" .. SELF_DIR .. "/?/init.lua;"
if not package.path:find(pkg_entry, 1, true) then
  package.path = pkg_entry .. package.path
end

local debug_output = require("modules.debug_output")
local loop_mod = require("modules.loop")
local projection = require("modules.projection")
local world = require("modules.world")
local actor_mod = require("modules.actor")
local hotspot = require("modules.hotspot")
local dialog_mod = require("modules.dialog")
local actions = require("modules.actions")
local save = require("modules.save")
local renderer_mod = require("modules.renderer")
local menu_mod = require("modules.menu")
local cutscene_mod = require("modules.cutscene")
local styles_mod = require("modules.styles")
local presentation_mod = require("modules.presentation")
local hot_reload_mod = require("modules.hot_reload")
local idle_mod = require("modules.idle")
local state_mod = require("modules.state")
local puzzle_mod = require("modules.puzzle")
local layers_mod = require("modules.layers")
local inventory_mod = require("modules.inventory")
local dock_mod = require("modules.dock")
local autonomy_mod = require("modules.autonomy")
local intro_card_mod = require("modules.intro_card")
local modal_play_mod = require("modules.modal_play")
local expression_cut_mod = require("modules.expression_cut")
local ending_screen_mod = require("modules.ending_screen")
local theme_mod = require("modules.theme")
local world_state_mod = require("modules.world_state")
local character_interact_mod = require("modules.character_interact")
local click_dispatch_mod = require("modules.click_dispatch")
local doors_mod = require("modules.doors")
local talk_mouth_mod = require("modules.talk_mouth")
local dialog_chain_mod = require("modules.dialog_chain")
local game_settings_mod = require("modules.game_settings")
local text_db_mod = require("modules.text_db")
local game_loader_mod = require("modules.game_loader")
local json_mod = require("modules.json")
local motion_mod = require("modules.motion")
local scene_builder_mod = require("modules.scene_builder")
local assets_mod = require("modules.assets")
local behavior_mod = require("modules.behavior")
local input_mod = require("modules.input")
local room_builder_mod = require("modules.room_builder")
local scene_setup_mod = require("modules.scene_setup")
local events_mod = require("modules.events")
local boot_mod = require("modules.boot")
local runtime_mod = require("modules.runtime")

local M = {
  VERSION = "0.5.0",
  SELF_DIR = SELF_DIR,
  modules = {
    debug_output = debug_output,
    loop = loop_mod,
    projection = projection,
    world = world,
    actor = actor_mod,
    idle = idle_mod,
    hotspot = hotspot,
    dialog = dialog_mod,
    actions = actions,
    save = save,
    renderer = renderer_mod,
    menu = menu_mod,
    cutscene = cutscene_mod,
    styles = styles_mod,
    presentation = presentation_mod,
    hot_reload = hot_reload_mod,
    state = state_mod,
    puzzle = puzzle_mod,
    layers = layers_mod,
    inventory = inventory_mod,
    dock = dock_mod,
    autonomy = autonomy_mod,
    intro_card = intro_card_mod,
    modal_play = modal_play_mod,
    expression_cut = expression_cut_mod,
    ending_screen = ending_screen_mod,
    theme = theme_mod,
    world_state = world_state_mod,
    character_interact = character_interact_mod,
    click_dispatch = click_dispatch_mod,
    doors = doors_mod,
    talk_mouth = talk_mouth_mod,
    dialog_chain = dialog_chain_mod,
    game_settings = game_settings_mod,
    text_db = text_db_mod,
    game_loader = game_loader_mod,
    json = json_mod,
    motion = motion_mod,
    scene_builder = scene_builder_mod,
    assets = assets_mod,
    behavior = behavior_mod,
    input = input_mod,
    room_builder = room_builder_mod,
    scene_setup = scene_setup_mod,
    events = events_mod,
    boot = boot_mod,
    runtime = runtime_mod,
  },
}

local function load_lua_table(path)
  local ok, res = pcall(dofile, path)
  if not ok then
    return nil, "failed to load " .. tostring(path) .. ": " .. tostring(res)
  end
  if type(res) ~= "table" then
    return nil, tostring(path) .. " must return a table"
  end
  return res
end

function M.new(opts)
  opts = opts or {}
  local inst = {
    dbg = debug_output.new({
      debug_output = opts.debug_output,
      debug_output_title = opts.debug_output_title or "Debug Output: ADM",
    }),
    loop = loop_mod.new({
      dt_clamp = opts.dt_clamp or 0.05,
      fixed_dt = opts.fixed_dt or (1 / 60),
      max_accum = opts.max_accum or 0.25,
    }),
    renderer = renderer_mod.new({ show_debug = opts.show_debug }),
    draw_cap = opts.draw_cap or nil, -- nil (off) | 30 | 20
    draw_accum = 0,
    last_snapshot = nil,
    draw_refresh_count = 0,
    draw_reuse_count = 0,
    pack_dir = nil,
    pack = nil,
    rooms = {},
    room = nil,
    actors = {},
    player_id = nil,
    scripts = {},
    flags = {},
    inventory = {},
    item_defs = {},
    inventory_label = opts.inventory_label,
    _exit_blocked_count = {},
    verb = "WALK",
    dialog = nil,
    dialog_auto_advance = (opts.dialog_auto_advance ~= false),
    presenter = {},       -- DEPRECATED compat callbacks: { say, clear_say, choice, cursor, inventory, sound }
    presenter_draw = nil, -- DEPRECATED compat draw hook; ADM built-in styles are the standard
    _warned_presenter = false,
    _warned_presenter_draw = false,
    _warned_font = false,
    _font = { path = nil, size = nil, scale = nil, handle = nil, line_h = nil, active = false },
    _game_defaults = (type(opts.defaults) == "table") and opts.defaults or {},
    _scene_decl = {},
    _resolved_scene = { actors = {} },
    _hooks = {
      on_ready = opts.on_ready,
      on_enter_room = opts.on_enter_room,
      on_event = opts.on_event,
      every_tick = opts.every_tick,
    },
    _ready_fired = false,
    hot_reload = hot_reload_mod.new(opts.hot_reload),
    cursor_cfg = (type(opts.cursors) == "table") and opts.cursors or nil,
    hover_pos = nil,
    hover_inside = false,
    hovered_choice = nil,
    hover_label = nil,
    hover_label_timer = 0,
    _last_cursor_key = nil,
    pending_clicks = {},
    transition = nil,
    fade_alpha = 0,
    styles = styles_mod.new(opts.styles),
    layers = layers_mod.new({ system_mode = opts.system_hud_mode or "off" }),
    theme = theme_mod.resolve(opts.theme),
    ADM_VERSION = M.VERSION,
    inventory_drawer = nil,
    dock = nil,
    expression_cut = expression_cut_mod.new(),
    ending_screen = ending_screen_mod.new(),
    character_interact = character_interact_mod.new(opts.character_interact),
  }
  inst.layers:register({
    id = "ending_screen",
    plane = "hud",
    z = 400,
    on_mouse = function(x, y, button, pressed, self_inst)
      if self_inst and self_inst.ending_screen and self_inst.ending_screen:is_active() then
        return self_inst.ending_screen:on_mouse(x, y, button, pressed, self_inst)
      end
      return false
    end,
    on_mouse_move = function(x, y, inside, self_inst)
      if self_inst and self_inst.ending_screen and self_inst.ending_screen:is_active() then
        return self_inst.ending_screen:on_mouse_move(x, y, inside, self_inst)
      end
      return false
    end,
    on_key = function(key, mods, pressed, self_inst)
      if self_inst and self_inst.ending_screen and self_inst.ending_screen:is_active() then
        return self_inst.ending_screen:on_key(key, mods, pressed, self_inst)
      end
      return false
    end,
  })
  inst.layers:register({
    id = "dock",
    plane = "hud",
    z = 210,
    on_mouse = function(x, y, button, pressed, self_inst)
      if self_inst and self_inst.dock then
        return self_inst.dock:on_mouse(x, y, button, pressed, self_inst)
      end
      return false
    end,
    on_mouse_move = function(x, y, inside, self_inst)
      if self_inst and self_inst.dock then
        return self_inst.dock:on_mouse_move(x, y, inside, self_inst)
      end
      return false
    end,
    on_key = function(key, mods, pressed, self_inst)
      if self_inst and self_inst.dock then
        return self_inst.dock:on_key(key, mods, pressed, self_inst)
      end
      return false
    end,
  })
  inst.layers:register({
    id = "inventory_drawer",
    plane = "hud",
    z = 200,
    on_mouse = function(x, y, button, pressed, self_inst)
      if self_inst and self_inst.inventory_drawer then
        return self_inst.inventory_drawer:on_mouse(x, y, button, pressed, self_inst)
      end
      return false
    end,
    on_mouse_move = function(x, y, inside, self_inst)
      if self_inst and self_inst.inventory_drawer then
        return self_inst.inventory_drawer:on_mouse_move(x, y, inside, self_inst)
      end
      return false
    end,
    on_key = function(key, mods, pressed, self_inst)
      if self_inst and self_inst.inventory_drawer then
        return self_inst.inventory_drawer:on_key(key, mods, pressed, self_inst)
      end
      return false
    end,
  })
  inst.layers:register({
    id = "modal_play",
    plane = "hud",
    z = 250,
    on_mouse = function(x, y, button, pressed, self_inst)
      if self_inst and self_inst.modal_play and self_inst.modal_play:is_open() then
        return self_inst.modal_play:on_mouse(x, y, button, pressed, self_inst)
      end
      return false
    end,
    on_mouse_move = function(x, y, inside, self_inst)
      if self_inst and self_inst.modal_play and self_inst.modal_play:is_open() then
        return self_inst.modal_play:on_mouse_move(x, y, inside, self_inst)
      end
      return false
    end,
    on_key = function(key, mods, pressed, self_inst)
      if self_inst and self_inst.modal_play and self_inst.modal_play:is_open() then
        return self_inst.modal_play:on_key(key, mods, pressed, self_inst)
      end
      return false
    end,
  })
  inst.layers:register({
    id = "pie_menu",
    plane = "hud",
    z = 300,
    on_mouse = function(x, y, button, pressed, self_inst)
      if self_inst and self_inst.menu and type(self_inst.menu.is_open) == "function" and self_inst.menu:is_open() then
        local _, reason = self_inst.menu:on_mouse(x, y, button, pressed)
        return true, reason or "menu"
      end
      return false
    end,
    on_mouse_move = function(x, y, inside, self_inst)
      if self_inst and self_inst.menu and type(self_inst.menu.is_open) == "function" and self_inst.menu:is_open() then
        if type(self_inst.menu.on_mouse_move) == "function" then
          self_inst.menu:on_mouse_move(x, y, inside)
        end
        return true, "menu_hover"
      end
      return false
    end,
    on_key = function(key, mods, pressed, self_inst)
      if self_inst and self_inst.menu and type(self_inst.menu.is_open) == "function" and self_inst.menu:is_open() then
        self_inst.menu:on_key(key, mods, pressed)
        return true, "menu_key"
      end
      return false
    end,
  })
  inst.layers:register({
    id = "cutscene",
    plane = "hud",
    z = 500,
    on_mouse = function(x, y, button, pressed, self_inst)
      if self_inst and self_inst.cutscene and type(self_inst.cutscene.is_active) == "function" and self_inst.cutscene:is_active() then
        if pressed then self_inst.cutscene:on_mouse(x, y, button, true) end
        return true, "cutscene_advance"
      end
      return false
    end,
    on_mouse_move = function(_x, _y, _inside, self_inst)
      if self_inst and self_inst.cutscene and type(self_inst.cutscene.is_active) == "function" and self_inst.cutscene:is_active() then
        return true, "cutscene_hover"
      end
      return false
    end,
    on_key = function(key, mods, pressed, self_inst)
      if self_inst and self_inst.cutscene and type(self_inst.cutscene.is_active) == "function" and self_inst.cutscene:is_active() then
        self_inst.cutscene:on_key(key, mods, pressed)
        return true, "cutscene_key"
      end
      return false
    end,
  })
  inst.layers:register({
    id = "intro_card",
    plane = "hud",
    z = 600,
    on_mouse = function(x, y, button, pressed, self_inst)
      if self_inst and self_inst.intro_card and self_inst.intro_card:is_active() then
        return self_inst.intro_card:on_mouse(x, y, button, pressed, self_inst)
      end
      return false
    end,
    on_mouse_move = function(x, y, inside, self_inst)
      if self_inst and self_inst.intro_card and self_inst.intro_card:is_active() then
        return self_inst.intro_card:on_mouse_move(x, y, inside, self_inst)
      end
      return false
    end,
    on_key = function(key, mods, pressed, self_inst)
      if self_inst and self_inst.intro_card and self_inst.intro_card:is_active() then
        return self_inst.intro_card:on_key(key, mods, pressed, self_inst)
      end
      return false
    end,
  })
  inst.layers:register({
    id = "system_stats",
    plane = "system",
    z = 1000,
    draw = function(g, W, H, snap, self_inst)
      layers_mod.draw_system_stats(g, W, H, snap, self_inst)
    end,
  })
  inst.dialog = dialog_mod.new(inst)
  inst.dialogue = inst.dialog -- alias matching spec (`adm.dialogue.advance()`)
  inst.autonomy = autonomy_mod.new(inst)
  inst.intro_card = intro_card_mod.new(opts.intro_card_opts)
  inst.intro_card.inst = inst
  inst.modal_play = modal_play_mod.new(opts.modal_play_opts)
  inst.modal_play.inst = inst
  if inst.menu then inst.menu.inst = inst end
  inst.world_state = world_state_mod.new(opts.world_state_opts)

  function inst:register_modal_scenes(tbl, base_dir)
    if not self.modal_play then return 0 end
    return self.modal_play:register(tbl, base_dir or self.pack_dir)
  end

  function inst:open_modal(scene_id, open_opts)
    if not self.modal_play then return false, "no_modal_play" end
    return self.modal_play:open(scene_id, self, open_opts)
  end

  function inst:close_modal(reason)
    if not self.modal_play then return false end
    return self.modal_play:close(reason, self)
  end

  function inst:register_characters(tbl, base_dir)
    if not self.intro_card then return 0 end
    return self.intro_card:register(tbl, base_dir or self.pack_dir)
  end

  function inst:get_theme()
    return self.theme or theme_mod.DEFAULT
  end

  function inst:set_theme(theme_tbl, notice_label)
    self.theme = theme_mod.resolve(theme_tbl)
    if self.menu and type(self.menu.apply_theme) == "function" then
      self.menu:apply_theme(self.theme)
    end
    if notice_label and self.layers and type(self.layers.show_notice) == "function" then
      self.layers:show_notice(tostring(notice_label), 1.8)
    end
    return self.theme
  end

  function inst:show_system_notice(text, duration)
    if self.layers and type(self.layers.show_notice) == "function" then
      return self.layers:show_notice(text, duration)
    end
    return false
  end

  function inst:is_player_busy()
    local pl = self:player()
    return pl and type(pl.is_locked) == "function" and pl:is_locked() or false
  end

  -- Owner-keyed character lock helpers (shared uniformly by player and NPCs).
  local OVERLAY_LOCK_OWNERS = {
    "dialog", "menu", "modal_play", "intro_card", "cutscene",
    "dock_modal", "inventory_drawer", "ending_screen",
  }

  local function apply_global_locks_to(self_ref, actor)
    if not actor or type(actor.lock) ~= "function" then return end
    for owner, opts2 in pairs(self_ref._global_locks or {}) do
      actor:lock(owner, (type(opts2) == "table") and opts2 or nil)
    end
  end

  function inst:lock_character(actor_id, owner, opts2)
    local act = self.actors and self.actors[actor_id]
    if not act or type(act.lock) ~= "function" then return false end
    return act:lock(owner, opts2)
  end

  function inst:unlock_character(actor_id, owner, opts2)
    local act = self.actors and self.actors[actor_id]
    if not act or type(act.unlock) ~= "function" then return false end
    return act:unlock(owner, opts2)
  end

  function inst:lock_characters(actor_ids, owner, opts2)
    local n = 0
    for _, id in ipairs(actor_ids or {}) do
      if self:lock_character(id, owner, opts2) then n = n + 1 end
    end
    return n
  end

  function inst:unlock_characters(actor_ids, owner, opts2)
    local n = 0
    for _, id in ipairs(actor_ids or {}) do
      if self:unlock_character(id, owner, opts2) then n = n + 1 end
    end
    return n
  end

  function inst:lock_all(owner, opts2)
    self._global_locks = self._global_locks or {}
    self._global_locks[owner or "default"] = (type(opts2) == "table") and opts2 or true
    for _, act in pairs(self.actors or {}) do
      if type(act.lock) == "function" then
        act:lock(owner, opts2)
      end
    end
    return true
  end

  function inst:unlock_all(owner, opts2)
    if self._global_locks then
      self._global_locks[owner or "default"] = nil
    end
    for _, act in pairs(self.actors or {}) do
      if type(act.unlock) == "function" then
        act:unlock(owner, opts2)
      end
    end
    return true
  end

  function inst:halt_character(actor_id, opts2)
    local act = self.actors and self.actors[actor_id]
    if not act or type(act.halt) ~= "function" then return false, "unknown_actor" end
    return act:halt(self, opts2)
  end

  --- Declarative script helpers (documented for ADM scripts):
  ---
  ---   halt   = "<actor_id>"
  ---   halt   = { who = "<actor_id>", clear = true, force = false, by = "script" }
  ---   halts  = { "<actor_id>", { who = "<player_id>", clear = true } }
  ---
  ---   lock   = { who = "<actor_id>", owner = "cutscene_1", pop = true, push = true }
  ---   lock   = { who = "*", owner = "ending", pop = true, push = true }
  ---   locks  = { { who = "<actor_id>", owner = "s1" }, { who = "<player_id>", owner = "s1" } }
  ---
  ---   unlock = { who = "<actor_id>", owner = "cutscene_1", pop = true, push = true }
  ---   unlock = { who = "*", owner = "ending" }
  ---
  --- Notes:
  ---   - pop-lock: character finishes the currently running action, then pops nothing more.
  ---   - push-lock: only callers passing `by = <owner>` may push/replace/cancel/clear/halt.
  ---   - halt: stops the current action immediately (character stands). Queued items remain
  ---     unless `clear = true`. Actions marked `uninterruptible = true` require `force = true`.
  function inst:apply_halt_spec(spec)
    if not spec then return 0 end
    local list = (type(spec) == "table" and #spec > 0) and spec or { spec }
    local count = 0
    for _, item in ipairs(list) do
      local who, opts2
      if type(item) == "string" then
        who, opts2 = item, {}
      elseif type(item) == "table" then
        who = item.who or item.actor or self.player_id
        opts2 = { clear = item.clear, force = item.force, by = item.by }
      end
      if who == "*" then
        for aid, act in pairs(self.actors or {}) do
          if type(act.halt) == "function" then
            if act:halt(self, opts2) then count = count + 1 end
          end
        end
      elseif who then
        if self:halt_character(who, opts2) then count = count + 1 end
      end
    end
    return count
  end

  function inst:apply_lock_spec(spec)
    if not spec then return 0 end
    local list = (type(spec) == "table" and #spec > 0) and spec or { spec }
    local count = 0
    for _, item in ipairs(list) do
      if type(item) == "table" then
        local who = item.who or item.actor or self.player_id
        local owner = item.owner or item.by or "script"
        local opts2 = { pop = item.pop, push = item.push }
        if who == "*" then
          self:lock_all(owner, opts2)
          count = count + 1
        elseif who then
          if self:lock_character(who, owner, opts2) then count = count + 1 end
        end
      end
    end
    return count
  end

  function inst:apply_unlock_spec(spec)
    if not spec then return 0 end
    local list = (type(spec) == "table" and #spec > 0) and spec or { spec }
    local count = 0
    for _, item in ipairs(list) do
      if type(item) == "table" then
        local who = item.who or item.actor or self.player_id
        local owner = item.owner or item.by or "script"
        local opts2 = { pop = item.pop, push = item.push }
        if who == "*" then
          self:unlock_all(owner, opts2)
          count = count + 1
        elseif who then
          if self:unlock_character(who, owner, opts2) then count = count + 1 end
        end
      end
    end
    return count
  end

  function inst:is_actor_locked(actor_id)
    local act = self.actors and self.actors[actor_id]
    return act and type(act.is_locked) == "function" and act:is_locked() or false
  end

  function inst:get_active_locks()
    local out = {}
    local ids = {}
    for id in pairs(self.actors or {}) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
      local act = self.actors[id]
      if act and type(act.locks_summary) == "function" and act:is_locked() then
        local s = act:locks_summary()
        out[#out + 1] = { actor_id = id, pop = s.pop, push = s.push }
      end
    end
    return out
  end

  function inst:assert_no_locks(label)
    local active = self:get_active_locks()
    if #active == 0 then return true end
    local parts = {}
    for _, entry in ipairs(active) do
      parts[#parts + 1] = string.format("%s(pop=[%s],push=[%s])",
        entry.actor_id, table.concat(entry.pop, ","), table.concat(entry.push, ","))
    end
    local msg = string.format("stuck locks%s: %s", label and (" at " .. tostring(label)) or "", table.concat(parts, "; "))
    return false, msg
  end

  function inst:get_watchdog_releases()
    return self._watchdog_releases or {}
  end

  function inst:assert_no_watchdog_releases(label)
    local list = self._watchdog_releases or {}
    if #list == 0 then return true end
    local parts = {}
    for _, r in ipairs(list) do
      parts[#parts + 1] = tostring(r.detail or "watchdog_release")
    end
    local msg = string.format("watchdog fired %d time(s)%s: %s",
      #list, label and (" at " .. tostring(label)) or "", table.concat(parts, "; "))
    return false, msg
  end

  function inst:release_overlay_locks(include_transition)
    for _, owner in ipairs(OVERLAY_LOCK_OWNERS) do
      self:unlock_all(owner)
    end
    if include_transition then
      self:unlock_all("transition")
    end
  end

  function inst:release_all_locks(owner)
    if owner then
      return self:unlock_all(owner)
    end
    self._global_locks = {}
    for _, act in pairs(self.actors or {}) do
      if act.queue and type(act.queue.clear_all_locks) == "function" then
        act.queue:clear_all_locks()
      end
    end
    return true
  end

  function inst:interrupt_npc(actor_id, target_actor, opts)
    if not self.autonomy then return false end
    return self.autonomy:interrupt(actor_id, target_actor or self:player(), opts)
  end

  local function apply_actor_decls(actors_map)
    if type(actors_map) ~= "table" then return end
    for id, decl in pairs(actors_map) do
      local act = inst.actors and inst.actors[id]
      if act and type(decl) == "table" then
        if decl.name ~= nil then act.name = decl.name end
        if decl.color ~= nil then act.color = decl.color end
        if decl.voice_anims ~= nil then act.voice_anims = decl.voice_anims end
        if decl.autonomy ~= nil then act.autonomy = decl.autonomy end
        if decl.autonomy_opts ~= nil then act.autonomy_opts = decl.autonomy_opts end
        if decl.points_of_interest ~= nil then act.points_of_interest = decl.points_of_interest end
      end
    end
  end

  local function resolve_scene_decl()
    local def = inst._game_defaults or {}
    local sc = inst._scene_decl or {}
    local preset = sc.style or sc.preset or def.style or def.preset or "modern"
    local overrides = {}
    for _, role in ipairs(styles_mod.ROLES) do
      if sc[role] ~= nil then
        overrides[role] = sc[role]
      elseif role == "inventory" and sc.inventory_style ~= nil then
        overrides[role] = sc.inventory_style
      elseif role == "dock" and sc.dock_style ~= nil then
        overrides[role] = sc.dock_style
      elseif def[role] ~= nil then
        overrides[role] = def[role]
      elseif role == "inventory" and def.inventory_style ~= nil then
        overrides[role] = def.inventory_style
      elseif role == "dock" and def.dock_style ~= nil then
        overrides[role] = def.dock_style
      end
    end
    local ok, err, pending = inst.styles:select_preset(preset, overrides)
    if not ok then
      return false, err
    end

    local merged_actors = {}
    if type(def.actors) == "table" then
      for id, a in pairs(def.actors) do
        local copy = {}
        if type(a) == "table" then
          for k, v in pairs(a) do copy[k] = v end
        end
        merged_actors[id] = copy
      end
    end
    if type(sc.actors) == "table" then
      for id, a in pairs(sc.actors) do
        local copy = merged_actors[id] or {}
        if type(a) == "table" then
          for k, v in pairs(a) do copy[k] = v end
        end
        merged_actors[id] = copy
      end
    end

    local font_decl = sc.font
    if font_decl == nil then font_decl = def.font end

    inst._resolved_scene = {
      style = preset,
      speech = inst.styles:get_name("speech"),
      choices = inst.styles:get_name("choices"),
      actions = inst.styles:get_name("actions"),
      inventory = inst.styles:get_name("inventory"),
      dock = inst.styles:get_name("dock"),
      loop = inst.styles:get_name("loop"),
      speech_opts = sc.speech_opts or def.speech_opts,
      choices_opts = sc.choices_opts or def.choices_opts,
      inventory_opts = sc.inventory_opts or def.inventory_opts,
      dock_opts = sc.dock_opts or def.dock_opts,
      font = font_decl,
      actors = merged_actors,
    }
    if inst._resolved_scene.inventory == "drawer" then
      local inv_impl = inst.styles:get("inventory")
      if not inst.inventory_drawer then
        if inv_impl and type(inv_impl.create) == "function" then
          inst.inventory_drawer = inv_impl.create(inst._resolved_scene.inventory_opts)
        else
          inst.inventory_drawer = inventory_mod.new(inst._resolved_scene.inventory_opts)
        end
      end
    else
      inst.inventory_drawer = nil
    end
    if inst._resolved_scene.dock == "corner_fan" then
      local dock_impl = inst.styles:get("dock")
      if not inst.dock then
        if dock_impl and type(dock_impl.create) == "function" then
          inst.dock = dock_impl.create(inst._resolved_scene.dock_opts)
        else
          inst.dock = dock_mod.new(inst._resolved_scene.dock_opts)
        end
      end
    else
      inst.dock = nil
    end
    -- Declarative lifecycle & event hooks (no draw hooks).
    for _, hname in ipairs({ "on_ready", "on_enter_room", "on_event", "every_tick" }) do
      if sc[hname] ~= nil then
        inst._hooks[hname] = sc[hname]
      elseif def[hname] ~= nil then
        inst._hooks[hname] = def[hname]
      end
    end
    if font_decl ~= nil then
      inst:apply_font(font_decl)
      inst:apply_palette(inst._scene_decl and inst._scene_decl.palette)
    end
    apply_actor_decls(merged_actors)
    return true, inst._resolved_scene, pending
  end

  function inst:emit_event(event_name, payload)
    local fn = self._hooks and self._hooks.on_event
    if type(fn) == "function" then
      return fn(self, event_name, payload)
    end
    return nil
  end

  function inst:has_flag(flag) return state_mod.has_flag(self, flag) end
  function inst:set_flag(flag, val) return state_mod.set_flag(self, flag, val) end
  function inst:has_item(item_id) return state_mod.has_item(self, item_id) end
  function inst:give_item(item_id) return state_mod.give_item(self, item_id) end
  function inst:take_item(item_id) return state_mod.take_item(self, item_id) end
  function inst:register_items(defs) return state_mod.register_items(self, defs) end
  function inst:item_label(item_id) return state_mod.item_label(self, item_id) end
  function inst:check_requires(req) return state_mod.check_requires(self, req) end
  function inst:apply_effects(obj) return state_mod.apply_effects(self, obj) end
  function inst:filter_items(list) return state_mod.filter_list(self, list) end
  function inst:filter_menu_items(items) return state_mod.filter_menu_items(self, items) end
  function inst:load_puzzle(path, pz_opts) return puzzle_mod.load_and_apply(self, path, pz_opts) end
  function inst:load_puzzle_index(index_path, pz_opts) return puzzle_mod.load_index(self, index_path, pz_opts) end
  function inst:sync_puzzle_scenes(room_id, pz_opts) return puzzle_mod.sync_scenes_for_room(self, room_id, pz_opts) end
  function inst:check_puzzle_hot_reload() return puzzle_mod.check_hot_reload(self) end
  function inst:call_puzzle_func(name) return puzzle_mod.call_func(self, name) end
  function inst:apply_puzzle(spec, text, pz_opts) return puzzle_mod.apply(self, spec, text, pz_opts) end
  function inst:run_puzzle_on_enter(room_id, play_fn) return puzzle_mod.run_on_enter(self, room_id, play_fn) end

  function inst:play_cutscene(spec, cs_opts)
    cs_opts = cs_opts or {}
    if type(spec) ~= "table" then return false, "invalid_cutscene_spec" end
    if not self.cutscene then
      local self_ref_cs = self
      self.cutscene = cutscene_mod.new({
        asset_base = cs_opts.asset_base or self.pack_dir,
        sound = cs_opts.sound,
        dbg = self.dbg,
        on_step = function(_idx, step)
          if type(step) ~= "table" then return end
          if type(step.expression_cut) == "string" and step.expression_cut ~= "" then
            self_ref_cs:trigger_expression_cut(step.expression_cut, { who = step.who, source = "cutscene:" .. tostring(step.id or _idx) })
          end
          if type(step.act) == "string" and step.act ~= "" then
            self_ref_cs:act(step.who or self_ref_cs.player_id, step.act, { blocking = false, skippable = true })
          elseif type(step.act) == "table" then
            self_ref_cs:act(step.act.who or step.act.actor or self_ref_cs.player_id, step.act.clip or step.act.clip_id or step.act.motion, step.act)
          end
        end,
      })
    end
    local user_on_finish = cs_opts.on_finish
    local self_ref = self
    return self.cutscene:start(spec, {
      on_finish = function(skipped, finished_id)
        state_mod.apply_effects(self_ref, spec)
        if type(user_on_finish) == "function" then
          user_on_finish(skipped, finished_id)
        end
      end,
    })
  end

  function inst:trigger_ready()
    if self._ready_fired then return false end
    self._ready_fired = true
    local fn = self._hooks and self._hooks.on_ready
    if type(fn) == "function" then
      fn(self)
      return true
    end
    return false
  end

  function inst:step(n_ticks, step_opts)
    local loop_impl = self.styles and self.styles.get and self.styles:get("loop")
    if loop_impl and type(loop_impl.step) == "function" then
      return loop_impl.step(self, n_ticks, step_opts)
    end
    local advanced = self.loop:step_ticks(n_ticks)
    if step_opts and step_opts.draw then
      self:draw_tick()
    end
    return advanced
  end

  function inst:set_defaults(cfg)
    self._game_defaults = (type(cfg) == "table") and cfg or {}
    return resolve_scene_decl()
  end

  function inst:scene_setup(cfg)
    self._scene_decl = (type(cfg) == "table") and cfg or {}
    return resolve_scene_decl()
  end

  inst.scene = {
    setup = function(cfg)
      return inst:scene_setup(cfg)
    end,
  }

  -- Intent-only script helpers. Preferred form is one table, which can grow new fields:
  --   say({ who = "id", text = "...", face = "back", timeout = 2, on_done = fn })
  --   ask({ choices = {...}, on_pick = fn, who = "id", face = "front" })
  -- The positional forms say(id, text, opts) / ask(options, callback, opts) still work.
  function inst:register_expression_cuts(tbl, base_dir)
    if not self.expression_cut or type(self.expression_cut.register) ~= "function" then return 0 end
    return self.expression_cut:register(tbl, base_dir or self.pack_dir)
  end

  function inst:trigger_expression_cut(cut_id, cut_opts)
    if self.expression_cut and type(self.expression_cut.trigger) == "function" then
      return self.expression_cut:trigger(self, cut_id, cut_opts)
    end
    return false, "no_expression_cut_module"
  end

  function inst:skip_act(actor_id)
    local target = actor_id and self.actors[actor_id] or nil
    local act = self._active_act_action
    if act and (not target or act.actor == target) and type(act.skip) == "function" then
      return act:skip(self)
    end
    if target and target.override_clip then
      target:clear_override()
      target:set_state("idle", target.dir)
      return true
    end
    return false
  end

  --- Play a one-shot action clip on an actor via ActionQueue (`actions.act`).
  --- Options: { blocking, skippable, face, flip_x, hold_end, hide_after, return_dir, return_state, on_done, urgent }
  function inst:act(actor_id, clip_id, act_opts)
    if type(actor_id) == "table" then
      local spec = actor_id
      return self:act(spec.who or spec.actor or self.player_id, spec.clip or spec.clip_id or spec.motion, spec)
    end
    local actor = self.actors and self.actors[actor_id or self.player_id]
    if not actor then
      if self.dbg and type(self.dbg.warn) == "function" then
        self.dbg:warn("[act] unknown actor: " .. tostring(actor_id))
      end
      if type(act_opts) == "table" and type(act_opts.on_done) == "function" then
        act_opts.on_done(nil, "missing_actor", false)
      end
      return false, "unknown_actor"
    end
    if type(clip_id) ~= "string" or clip_id == "" then
      if type(act_opts) == "table" and type(act_opts.on_done) == "function" then
        act_opts.on_done(actor, "invalid_clip", false)
      end
      return false, "invalid_clip"
    end
    local opts = (type(act_opts) == "table") and act_opts or {}
    local qopts = opts.by and { by = opts.by } or nil
    local action = actions.act(actor, clip_id, opts)
    self._act_log = self._act_log or {}
    self._act_log[#self._act_log + 1] = { actor = actor.id, clip = clip_id, blocking = (opts.blocking == true) }
    if opts.urgent then
      actor.queue:push_front({ action }, self, qopts)
    else
      if not opts.keep_mouth and actor.queue and type(actor.queue.replace_category) == "function" then
        -- Clear any active/pending mouth talk clip on this actor so it cannot overwrite the story action's override_clip.
        actor.queue:replace_category("mouth", {}, self, qopts)
      end
      actor.queue:replace_category(opts.category or "body", { action }, self, qopts)
    end
    if opts.by and actor.queue and not actor.queue.active
      and actor.queue.pop_locks and actor.queue.pop_locks[opts.by]
      and type(actor.queue._start_next) == "function" then
      actor.queue:_start_next(self)
    end
    return true, action
  end

  --- Resolve the RMB pie menu items for a character in any room.
  function inst:get_character_menu(actor_id, room_id)
    if not self.character_interact then return nil, "no_character_interact" end
    return self.character_interact:get_menu(actor_id, self, room_id)
  end

  --- Resolve a talk node for a character in the current room and story state.
  function inst:resolve_character_talk(actor_id, node_id, room_id)
    if not self.character_interact then return nil, node_id, "no_character_interact" end
    return self.character_interact:resolve_talk_node(actor_id, node_id, self, room_id)
  end

  --- Resolve look lines for a character.
  function inst:get_character_look_lines(actor_id)
    if not self.character_interact then return nil end
    return self.character_interact:get_look_lines(actor_id, self)
  end

  --- Compute talk stand position relative to the character's current position.
  function inst:get_character_talk_stand(actor, player)
    if not self.character_interact then
      if not actor then return nil, nil end
      local side = (player and player.x and player.x < actor.x) and -110 or 110
      return actor.x + side, actor.y
    end
    return self.character_interact:get_talk_stand(actor, player, self)
  end

  function inst:open_ending_screen(def)
    if self.ending_screen and type(self.ending_screen.open) == "function" then
      return self.ending_screen:open(self, def)
    end
    return false, "no_ending_screen_module"
  end

  function inst:say(actor_id, text, say_opts)
    local who, txt, opts
    if type(actor_id) == "table" then
      opts = actor_id
      who = opts.who or opts.actor
      txt = opts.text
    else
      who = actor_id
      txt = text
      opts = say_opts
    end
    if type(opts) == "table" then
      if type(opts.expression_cut) == "string" and opts.expression_cut ~= "" then
        self:trigger_expression_cut(opts.expression_cut, { who = who, source = opts.source or "say" })
      end
      if type(opts.act) == "string" and opts.act ~= "" then
        self:act(who or self.player_id, opts.act, { blocking = false, skippable = true })
      elseif type(opts.act) == "table" then
        self:act(opts.act.who or opts.act.actor or who or self.player_id, opts.act.clip or opts.act.clip_id or opts.act.motion, opts.act)
      end
    end
    return self.dialog:say(who, txt, opts)
  end

  function inst:ask(options, callback, ask_opts)
    if type(options) == "table" and options.choices then
      local a = options
      if a.speaker == nil then a.speaker = a.who end
      return self.dialog:ask(a.choices, a.on_pick, a)
    end
    return self.dialog:ask(options, callback, ask_opts)
  end

  function inst:_warn_deprecated_presenter_draw()
    if self._warned_presenter_draw then return end
    self._warned_presenter_draw = true
    if self.dbg then
      self.dbg:warn("[deprecated] presenter_draw is deprecated compat only; add or select a style in ADM instead.")
    end
  end

  function inst:_warn_font_once(msg)
    if self._warned_font then return end
    self._warned_font = true
    if self.dbg then
      self.dbg:warn("[font] " .. tostring(msg))
    end
  end

  -- palette = { colors = { "#rrggbb", ... }, dither = 1.0 }. Files stay full color;
  -- only the drawn world layer is quantised. Fails open when the engine lacks the filter.
  function inst:apply_palette(decl)
    self._palette = nil
    local g = pyro and pyro.game
    if not (g and g.palette) then return false end
    if type(decl) ~= "table" or type(decl.colors) ~= "table" or #decl.colors == 0 then
      pcall(g.palette, nil)
      return false
    end
    local ok, err = pcall(g.palette, decl.colors, { dither = decl.dither or 1.0 })
    if not ok then
      if self.dbg then self.dbg:warn("[palette] " .. tostring(err)) end
      return false
    end
    self._palette = { count = #decl.colors }
    return true
  end

  function inst:apply_font(font_decl)
    local g = pyro and pyro.game
    if font_decl == nil or font_decl == false then
      if self._font and self._font.active and g and type(g.set_font) == "function" then
        pcall(g.set_font, nil)
      end
      if self._font and self._font.handle and g and type(g.free_font) == "function" then
        pcall(g.free_font, self._font.handle)
      end
      self._font = { path = nil, size = nil, scale = nil, handle = nil, line_h = nil, active = false }
      return true
    end
    if type(font_decl) ~= "table" or type(font_decl.path) ~= "string" or font_decl.path == "" then
      self:_warn_font_once("invalid font declaration; using built-in font.")
      return false
    end
    local path = font_decl.path
    local size = tonumber(font_decl.size) or 11
    local scale = math.max(1, math.min(8, math.floor(tonumber(font_decl.scale) or 1)))
    if not (g and type(g.load_font) == "function" and type(g.set_font) == "function") then
      self._font = { path = path, size = size, scale = scale, handle = nil, line_h = nil, active = false }
      self:_warn_font_once("pyro.game.load_font/set_font unavailable; using built-in font.")
      return false
    end
    local resolved_path = path
    if self.pack_dir and not path:match("^/") and not path:match("^%a:[/\\]") then
      resolved_path = self.pack_dir .. "/" .. path
    end
    local load_opts = nil
    if font_decl.threshold ~= nil or font_decl.aa ~= nil then
      load_opts = { threshold = font_decl.threshold, aa = font_decl.aa }
    end
    local ok, handle, line_h
    if load_opts then
      ok, handle, line_h = pcall(g.load_font, resolved_path, size, load_opts)
    else
      ok, handle, line_h = pcall(g.load_font, resolved_path, size)
    end
    if not ok or not handle then
      local err_msg = not ok and tostring(handle) or tostring(line_h or "load_font returned nil")
      self._font = { path = path, size = size, scale = scale, handle = nil, line_h = nil, active = false }
      self:_warn_font_once("failed to load font '" .. resolved_path .. "' (" .. err_msg .. "); using built-in font.")
      return false
    end
    local ok_set, set_res = pcall(g.set_font, handle)
    if not ok_set or set_res == false then
      if type(g.free_font) == "function" then
        pcall(g.free_font, handle)
      end
      self._font = { path = path, size = size, scale = scale, handle = nil, line_h = nil, active = false }
      self:_warn_font_once("failed to activate font '" .. resolved_path .. "'; using built-in font.")
      return false
    end
    local prev_handle = self._font and self._font.handle
    if prev_handle and prev_handle ~= handle and type(g.free_font) == "function" then
      pcall(g.free_font, prev_handle)
    end
    local lh = tonumber(line_h) or size
    self._font = {
      path = resolved_path,
      size = size,
      scale = scale,
      handle = handle,
      line_h = lh,
      active = true,
    }
    if self.menu then
      self.menu.text_scale = scale
      self.menu.font_line_h = lh
    end
    if self.cutscene then
      self.cutscene.font_scale = scale
      self.cutscene.font_line_h = lh
    end
    return true, self._font
  end

  function inst:set_presenter(p)
    local has_hooks = false
    if type(p) == "table" then
      for _, v in pairs(p) do
        if v ~= nil then has_hooks = true; break end
      end
    end
    if has_hooks and not self._warned_presenter then
      self._warned_presenter = true
      if self.dbg then
        self.dbg:warn("[deprecated] set_presenter is deprecated compat only; add or select a style in ADM instead.")
      end
    end
    self.presenter = (type(p) == "table") and p or {}
    return self
  end

  function inst:load_data(data)
    if type(data) ~= "table" then return false, "load_data requires a table" end
    local pack = data.pack or {}
    self.pack_dir = data.base_dir
    self.pack = pack
    self.player_id = pack.player_id or "player"
    if pack.dialog_auto_advance ~= nil then
      self.dialog_auto_advance = (pack.dialog_auto_advance ~= false)
    elseif data.dialog_auto_advance ~= nil then
      self.dialog_auto_advance = (data.dialog_auto_advance ~= false)
    end

    local rooms_def = data.rooms or {}
    self.rooms = {}
    if rooms_def.id then
      local r = world.new_room(rooms_def)
      if r.bg and self.pack_dir and not r.bg:match("^/") then
        r.bg = self.pack_dir .. "/" .. r.bg
      end
      self.rooms[r.id] = r
    else
      for _, rd in ipairs(rooms_def) do
        local r = world.new_room(rd)
        if r.bg and self.pack_dir and not r.bg:match("^/") then
          r.bg = self.pack_dir .. "/" .. r.bg
        end
        self.rooms[r.id] = r
      end
    end

    self.actor_defs = data.actors or {}
    self.scripts = data.scripts or {}
    if type(data.items) == "table" then
      state_mod.register_items(self, data.items)
    elseif type(pack.items) == "table" then
      state_mod.register_items(self, pack.items)
    end
    if pack.inventory_label ~= nil then
      self.inventory_label = pack.inventory_label
    end
    if type(data.characters) == "table" and self.intro_card then
      self.intro_card:register(data.characters, data.base_dir or self.pack_dir)
    elseif type(pack.characters) == "table" and self.intro_card then
      self.intro_card:register(pack.characters, data.base_dir or self.pack_dir)
    end
    if type(data.expression_cuts) == "table" and self.expression_cut then
      self.expression_cut:register(data.expression_cuts, data.base_dir or self.pack_dir)
    elseif type(pack.expression_cuts) == "table" and self.expression_cut then
      self.expression_cut:register(pack.expression_cuts, data.base_dir or self.pack_dir)
    end
    if self.character_interact then
      if type(data.character_interact) == "table" then
        self.character_interact:set_defaults(data.character_interact)
      elseif type(pack.character_interact) == "table" then
        self.character_interact:set_defaults(pack.character_interact)
      end
      local char_list = (type(data.characters) == "table" and data.characters)
        or (type(pack.characters) == "table" and pack.characters)
        or {}
      for _, ch in ipairs(char_list) do
        if type(ch) == "table" and ch.id then
          self.character_interact:register(ch.id, ch)
        end
      end
      for aid, adef in pairs(self.actor_defs) do
        if type(adef) == "table" then
          self.character_interact:register(aid, adef)
        end
      end
    end
    self.dbg:info(string.format("[adm] loaded data '%s' (%s)", tostring(pack.id or "game"), tostring(pack.title or "")))
    if self.world_state then
      self.world_state:init_from_rooms(self.rooms, self.actor_defs, pack.start_room, self.player_id, true)
    end
    if pack.start_room then
      self:start_room(pack.start_room)
    end
    return true
  end

  function inst:load_pack(dir)
    local pack, err = load_lua_table(dir .. "/pack.lua")
    if not pack then return false, err end
    local rooms_def, err_r = load_lua_table(dir .. "/" .. (pack.room_file or "room_01.lua"))
    if not rooms_def then return false, err_r end
    local actors_def, err_a = load_lua_table(dir .. "/" .. (pack.actors_file or "actors.lua"))
    if not actors_def then return false, err_a end
    local scripts_def, err_s = load_lua_table(dir .. "/" .. (pack.script_file or "script.lua"))
    if not scripts_def then return false, err_s end
    return self:load_data({
      base_dir = dir,
      pack = pack,
      rooms = rooms_def,
      actors = actors_def,
      scripts = scripts_def,
    })
  end

  local function build_merged_actor_def(base, sp)
    local merged = {}
    for k, v in pairs(base) do merged[k] = v end
    if sp then
      merged.x = sp.x or merged.x
      merged.y = sp.y or merged.y
      merged.dir = sp.dir or merged.dir
    end
    local pdir = inst.pack_dir
    if merged.sprite and pdir and not merged.sprite:match("^/") and not merged.sprite:match("^%a:") then
      merged.sprite = pdir .. "/" .. merged.sprite
    end
    if type(merged.sprites) == "table" and pdir then
      local resolved = {}
      for d, entry in pairs(merged.sprites) do
        if type(entry) == "string" and not entry:match("^/") and not entry:match("^%a:") then
          resolved[d] = pdir .. "/" .. entry
        elseif type(entry) == "table" and type(entry.path) == "string" and not entry.path:match("^/") and not entry.path:match("^%a:") then
          local copy = {}
          for ek, ev in pairs(entry) do copy[ek] = ev end
          copy.path = pdir .. "/" .. entry.path
          resolved[d] = copy
        else
          resolved[d] = entry
        end
      end
      merged.sprites = resolved
    end
    if type(merged.motions) == "table" and pdir then
      local resolved_m = {}
      for cid, entry in pairs(merged.motions) do
        if type(entry) == "table" then
          local copy = {}
          for ek, ev in pairs(entry) do copy[ek] = ev end
          if type(entry.path) == "string" and not entry.path:match("^/") and not entry.path:match("^%a:") then
            copy.path = pdir .. "/" .. entry.path
          end
          if type(entry.apng) == "string" and not entry.apng:match("^/") and not entry.apng:match("^%a:") then
            copy.apng = pdir .. "/" .. entry.apng
          end
          if type(entry.frame_paths) == "table" then
            local resolved_fp = {}
            for fi, fp in ipairs(entry.frame_paths) do
              if type(fp) == "string" and not fp:match("^/") and not fp:match("^%a:") then
                resolved_fp[fi] = pdir .. "/" .. fp
              else
                resolved_fp[fi] = fp
              end
            end
            copy.frame_paths = resolved_fp
          end
          if type(copy.variants) == "table" then
            local rvars = {}
            for vi, v in ipairs(copy.variants) do
              if type(v) == "string" and not v:match("^/") and not v:match("^%a:") then
                rvars[vi] = pdir .. "/" .. v
              elseif type(v) == "table" then
                local vcopy = {}
                for vk, vv in pairs(v) do vcopy[vk] = vv end
                if type(vcopy.path) == "string" and not vcopy.path:match("^/") and not vcopy.path:match("^%a:") then
                  vcopy.path = pdir .. "/" .. vcopy.path
                end
                rvars[vi] = vcopy
              else
                rvars[vi] = v
              end
            end
            copy.variants = rvars
          end
          resolved_m[cid] = copy
        else
          resolved_m[cid] = entry
        end
      end
      merged.motions = resolved_m
    end
    return merged
  end

  --- Unified reset-owner registry: every stateful ADM/game module registers here so
  --- restart_game() resets the entire world back to a freshly started state.
  inst._reset_owners = {}
  inst._reset_owner_index = {}

  function inst:register_reset_owner(name, fn)
    if type(name) ~= "string" or name == "" or type(fn) ~= "function" then return false end
    local idx = self._reset_owner_index[name]
    if idx then
      self._reset_owners[idx].reset = fn
    else
      idx = #self._reset_owners + 1
      self._reset_owners[idx] = { name = name, reset = fn }
      self._reset_owner_index[name] = idx
    end
    return true
  end

  function inst:run_reset_owners(opts)
    for _, entry in ipairs(self._reset_owners) do
      entry.reset(self, opts)
    end
  end

  inst:register_reset_owner("dialog", function(self)
    if self.dialog and type(self.dialog.cancel) == "function" then
      self.dialog:cancel({ clear_npc = true, clear_mouths = true })
    else
      if type(self.cancel_pending_talk_turn) == "function" then
        self:cancel_pending_talk_turn()
      end
      if self.dialog then
        self.dialog:finish()
      end
    end
    if self.dialog then
      self.dialog.history = {}
      self.dialog.active = false
      self.dialog.steps = nil
      self.dialog.index = 0
      self.dialog.current_line = nil
      self.dialog.active_choices = nil
      self.dialog.hovered_choice = nil
      self.dialog.choice_callback = nil
      self.dialog.choice_anchor = nil
      self.dialog.elapsed = 0
      self.dialog.on_done = nil
      self.dialog._keep_hold_on_finish = false
      self.dialog._session_token = nil
    end
  end)

  inst:register_reset_owner("intro_card", function(self)
    if self.intro_card then
      if type(self.intro_card.cancel) == "function" then
        self.intro_card:cancel()
      end
      self.intro_card.active = false
      self.intro_card.current_id = nil
      self.intro_card.current = nil
      self.intro_card.t = 0
      self.intro_card.review = false
      self.intro_card.on_done = nil
      self.intro_card.last_skipped = false
    end
  end)

  inst:register_reset_owner("cutscene", function(self)
    if self.cutscene and type(self.cutscene.cancel) == "function" then
      self.cutscene:cancel()
    end
  end)

  inst:register_reset_owner("menu", function(self)
    if self.menu and type(self.menu.is_open) == "function" and self.menu:is_open() and type(self.menu.close) == "function" then
      self.menu:close()
    end
  end)

  inst:register_reset_owner("inventory_drawer", function(self)
    if self.inventory_drawer and type(self.inventory_drawer.reset_ui) == "function" then
      self.inventory_drawer:reset_ui()
    end
  end)

  inst:register_reset_owner("dock", function(self)
    if self.dock then
      if type(self.dock.reset_ui) == "function" then
        self.dock:reset_ui()
      elseif type(self.dock.close_all) == "function" then
        self.dock:close_all()
      end
    end
  end)

  inst:register_reset_owner("ending_screen", function(self)
    if self.ending_screen then
      if type(self.ending_screen.reset) == "function" then
        self.ending_screen:reset(self)
      elseif type(self.ending_screen.close) == "function" then
        self.ending_screen:close(self)
      end
    end
  end)

  inst:register_reset_owner("modal_play", function(self)
    if self.modal_play then
      if type(self.modal_play.reset) == "function" then
        self.modal_play:reset(self)
      else
        if type(self.modal_play.is_open) == "function" and self.modal_play:is_open() and type(self.modal_play.close) == "function" then
          self.modal_play:close("restart", self)
        end
        if type(self.modal_play.import_state) == "function" then
          self.modal_play:import_state({})
        end
      end
    end
  end)

  inst:register_reset_owner("expression_cut", function(self)
    if self.expression_cut and type(self.expression_cut.reset) == "function" then
      self.expression_cut:reset()
    end
    self._expression_cut_log = {}
  end)

  inst:register_reset_owner("autonomy", function(self)
    if self.autonomy and type(self.autonomy.reset_all) == "function" then
      self.autonomy:reset_all()
    end
  end)

  inst:register_reset_owner("loop", function(self)
    if self.loop then
      if type(self.loop.clear_room_timers) == "function" then
        self.loop:clear_room_timers()
      end
      if type(self.loop.reset_clock) == "function" then
        self.loop:reset_clock()
      end
      if type(self.loop.set_transitioning) == "function" then
        self.loop:set_transitioning(false)
      end
    end
  end)

  inst:register_reset_owner("core_state", function(self)
    self.flags = {}
    self.inventory = {}
    self._exit_blocked_count = {}
    self.hotspot_looks = {}
    self.door_uses = {}
    self.door_log = {}
    if type(self.door_frames) == "table" then
      for did in pairs(self.door_frames) do
        self.door_frames[did] = 0
      end
    end
    self.pending_clicks = {}
    self.pending_interact = nil
    self.active_talk_npc = nil
    self.active_door = nil
    self._pending_talk_turn = nil
    self.talk_last_clip = {}
    self.talk_log = {}
    self.hovered_choice = nil
    self.hover_label = nil
    self.hover_label_timer = 0
    self.hover_pos = nil
    self.hover_inside = false
    self._last_cursor_key = nil
    self.click_mark = nil
    self._last_world_click = nil
    self.idle_input_timer = 0
    self.game_uptime_s = 0
    self.no_input_timer_s = 0
    self.rare_idle_cooldown_s = 0
    self.rare_idle_play_count = 0
    self.rare_idle_interrupt_count = 0
    self.rare_idle_skip_count = 0
    self.rare_idle_log = {}
    self.last_roam_action = nil
    self.last_roam_clip = nil
    self._roam_history = {}
    self.transition = nil
    self.fade_alpha = 0
    self._active_act_blocking = false
    self._active_act_action = nil
    if self.release_all_locks then self:release_all_locks() end
    -- Clear active room and live actors BEFORE reset_world_state/start_room so
    -- start_room() never syncs stale actors from the previous run back into world_state.
    self.actors = {}
    self.room = nil
  end)

  --- Reset the world-level character registry from rooms' initial `spawns` (new game / restart).
  function inst:reset_world_state(start_room_id)
    if not self.world_state then return false end
    local sr = start_room_id or (self.pack and self.pack.start_room) or (self.room and self.room.id)
    return self.world_state:init_from_rooms(self.rooms, self.actor_defs, sr, self.player_id, true)
  end

  --- Unified new-game / restart reset (zero game-specific IDs; game supplies start_room_id, start_pos, start_dir).
  function inst:restart_game(restart_opts)
    restart_opts = restart_opts or {}
    local start_room_id = restart_opts.room_id or self.start_room_id
      or (self.pack and self.pack.start_room)
      or (self.place and self.place.id)
      or (self.room and self.room.id)
    local start_pos = restart_opts.entry or restart_opts.start_pos or self.start_pos
    local start_dir = restart_opts.entry_dir or restart_opts.start_dir or self.start_dir
    self:run_reset_owners(restart_opts)
    if self.reset_world_state and start_room_id then
      self:reset_world_state(start_room_id)
    end
    if start_room_id then
      local room_opts = { skip_sync = true }
      if start_pos then room_opts.entry = { x = start_pos.x, y = start_pos.y } end
      if start_dir then room_opts.entry_dir = start_dir end
      self:start_room(start_room_id, room_opts)
    end
    if self.run_puzzle_on_enter and start_room_id then
      self:run_puzzle_on_enter(start_room_id, self._play_lines)
    end
    if self.autonomy and type(self.autonomy.touch_input) == "function" then
      self.autonomy:touch_input(self.player_id)
    end
    if type(self.update_hover_cursor) == "function" then
      self:update_hover_cursor()
    end
    return true
  end

  --- Instantiate a live actor object in `self.actors` from a world_state character record.
  function inst:_materialize_character(rec)
    if not rec or not rec.id then return nil end
    local base = self.actor_defs and self.actor_defs[rec.id]
    if not base then return nil end
    local merged = build_merged_actor_def(base, { x = rec.x, y = rec.y, dir = rec.dir })
    local act = actor_mod.new(merged)
    act.visible = (rec.visible ~= false)
    if rec.state then act:set_state(rec.state, rec.dir or act.dir) end
    self.actors = self.actors or {}
    self.actors[rec.id] = act
    apply_actor_decls(self._resolved_scene and self._resolved_scene.actors)
    if self.autonomy and type(self.autonomy.register_actor) == "function" then
      self.autonomy:register_actor(act)
    end
    return act
  end

  --- Queue a walk (and optional facing + completion callback) on a live actor.
  function inst:_queue_character_walk(actor_id, tx, ty, face_dir, on_done)
    local act = self.actors and self.actors[actor_id]
    if not act or not act.queue then
      if type(on_done) == "function" then on_done() end
      return false
    end
    local seq = { actions.walk(act, tx, ty) }
    if face_dir then
      seq[#seq + 1] = actions.face(act, face_dir)
    end
    if type(on_done) == "function" then
      seq[#seq + 1] = {
        kind = "callback",
        category = "body",
        start = function()
          on_done()
          return "done"
        end,
        update = function() return "done" end,
      }
    end
    act.queue:clear(self, { force = true })
    act.queue:push(seq, self)
    return true
  end

  --- Queue a walk to a room's exit door, invoking `on_arrive` when the actor reaches it.
  function inst:_queue_character_exit(actor_id, door_x, door_y, on_arrive)
    local act = self.actors and self.actors[actor_id]
    if not act or not act.queue then
      if type(on_arrive) == "function" then on_arrive() end
      return false
    end
    local seq = { actions.walk(act, door_x, door_y) }
    if type(on_arrive) == "function" then
      seq[#seq + 1] = {
        kind = "door_exit",
        category = "body",
        uninterruptible = true,
        start = function()
          on_arrive()
          return "done"
        end,
        update = function() return "done" end,
      }
    end
    act.queue:clear(self, { force = true })
    act.queue:push(seq, self)
    return true
  end

  --- Move a character generically through declared doors (or within its current room).
  function inst:move_character(actor_id, move_opts)
    if not self.world_state then return false, "no_world_state" end
    return self.world_state:move_character(self, actor_id, move_opts)
  end

  --- Apply a declarative move entry or array of entries (`{ actor = "id", to_room = "...", walk_to = {x,y}, face, travel_time, flag }`).
  function inst:apply_move_spec(spec)
    if type(spec) ~= "table" then return {} end
    local list = (spec.actor or spec.id) and { spec } or spec
    local out = {}
    for _, entry in ipairs(list) do
      if type(entry) == "table" then
        local aid = entry.actor or entry.id
        if type(aid) == "string" and aid ~= "" then
          local ok, rec = self:move_character(aid, entry)
          if ok and rec then out[#out + 1] = rec end
        end
      end
    end
    return out
  end

  --- Dynamically spawn (or reposition / move through door) an actor from `self.actor_defs`.
  --- Options: { x, y, dir, to_room, room, walk_to = {x,y}, face, replace, if_absent, flag, visible, travel_time, immediate }
  function inst:spawn_actor(actor_id, spawn_opts)
    spawn_opts = spawn_opts or {}
    local base = self.actor_defs and self.actor_defs[actor_id]
    if not base then
      if self.dbg and type(self.dbg.warn) == "function" then
        self.dbg:warn("[adm] spawn_actor: unknown actor_def '" .. tostring(actor_id) .. "'")
      end
      return nil, "unknown_actor"
    end
    local ws_rec = self.world_state and self.world_state:get(actor_id)
    local cur_room_id = self.room and self.room.id or nil
    local target_room = spawn_opts.to_room or spawn_opts.room

    -- Cross-room move request or actor currently living in another room: route through world_state door movement.
    if self.world_state and (target_room or (ws_rec and ws_rec.room and ws_rec.room ~= cur_room_id)) then
      local mopts = {}
      for k, v in pairs(spawn_opts) do mopts[k] = v end
      mopts.to_room = target_room or cur_room_id
      if mopts.immediate == nil then mopts.immediate = true end
      if mopts.travel_time == nil then mopts.travel_time = 0 end
      self.world_state:move_character(self, actor_id, mopts)
      return self.actors and self.actors[actor_id] or nil
    end

    local existing = self.actors and self.actors[actor_id]
    if existing and spawn_opts.if_absent then
      if spawn_opts.flag and type(self.set_flag) == "function" then
        self:set_flag(spawn_opts.flag, true)
      end
      return existing
    end
    local sx = spawn_opts.x
    local sy = spawn_opts.y
    if type(spawn_opts.at) == "table" then
      sx = sx or spawn_opts.at.x or spawn_opts.at[1]
      sy = sy or spawn_opts.at.y or spawn_opts.at[2]
    end
    local act
    if existing and not spawn_opts.replace then
      act = existing
      if sx ~= nil then act.x = sx end
      if sy ~= nil then act.y = sy end
      if spawn_opts.dir then act:set_state(act.state or "idle", spawn_opts.dir) end
      if spawn_opts.visible ~= nil then act.visible = spawn_opts.visible end
    else
      local merged = build_merged_actor_def(base, { x = sx, y = sy, dir = spawn_opts.dir })
      act = actor_mod.new(merged)
      if spawn_opts.visible ~= nil then act.visible = spawn_opts.visible end
      self.actors = self.actors or {}
      self.actors[actor_id] = act
    end
    if self.world_state then
      if ws_rec then
        ws_rec.room = cur_room_id
        ws_rec.x = act.x
        ws_rec.y = act.y
        ws_rec.dir = act.dir
        ws_rec.visible = (act.visible ~= false)
        ws_rec.off_stage = false
      else
        self.world_state:register_character(actor_id, {
          room = cur_room_id,
          x = act.x,
          y = act.y,
          dir = act.dir,
          state = act.state,
          visible = (act.visible ~= false),
          autonomy = base.autonomy or "wallpaper",
          autonomy_opts = base.autonomy_opts,
          points_of_interest = base.points_of_interest,
          room_change = base.room_change,
          speed = base.speed,
        })
      end
    end
    if spawn_opts.flag and type(self.set_flag) == "function" then
      self:set_flag(spawn_opts.flag, true)
    end
    if type(spawn_opts.walk_to) == "table" and self.room then
      local wx = spawn_opts.walk_to.x or spawn_opts.walk_to[1]
      local wy = spawn_opts.walk_to.y or spawn_opts.walk_to[2]
      if wx and wy and act.queue then
        local seq = { actions.walk(act, wx, wy) }
        if spawn_opts.face then
          seq[#seq + 1] = actions.face(act, spawn_opts.face)
        end
        act.queue:push(seq, self)
      end
    end
    if self.dbg and type(self.dbg.info) == "function" then
      self.dbg:info(string.format("[adm] spawn_actor id=%s pos=(%s,%s) dir=%s",
        tostring(actor_id), tostring(act.x), tostring(act.y), tostring(act.dir)))
    end
    return act
  end

  --- Apply a declarative spawn entry or array of entries (`{ actor = "id", at = {x,y}, dir, walk_to, face, flag, if_absent }`).
  function inst:apply_spawn_spec(spec)
    if type(spec) ~= "table" then return {} end
    local list = (spec.actor or spec.id) and { spec } or spec
    local out = {}
    for _, entry in ipairs(list) do
      if type(entry) == "table" then
        local aid = entry.actor or entry.id
        if type(aid) == "string" and aid ~= "" then
          local a = self:spawn_actor(aid, entry)
          if a then out[#out + 1] = a end
        end
      end
    end
    return out
  end

  function inst:start_room(room_id, room_opts)
    room_opts = room_opts or {}
    local room = self.rooms[room_id]
    if not room then
      return false, "unknown room: " .. tostring(room_id)
    end
    self.loop:set_transitioning(true)
    self.loop:clear_room_timers()
    self.pending_clicks = {}
    self.click_mark = nil
    self._last_world_click = nil
    self.pending_interact = nil
    self.hover_label = nil
    self.hover_label_timer = 0
    if self.menu and type(self.menu.is_open) == "function" and self.menu:is_open() and type(self.menu.close) == "function" then
      self.menu:close()
    end
    if self.intro_card and type(self.intro_card.cancel) == "function" then
      self.intro_card:cancel()
    end
    if self.cutscene and type(self.cutscene.cancel) == "function" then
      self.cutscene:cancel()
    end
    if self.dialog and type(self.dialog.cancel) == "function" then
      self.dialog:cancel({ clear_npc = true, clear_mouths = true })
    else
      self.active_talk_npc = nil
      if type(self.cancel_pending_talk_turn) == "function" then
        self:cancel_pending_talk_turn()
      end
      if self.dialog then
        self.dialog:finish()
      end
    end
    -- Persist live actor state back to world registry before leaving previous room.
    if self.world_state and not room_opts.skip_sync then
      if not self.world_state.initialized then
        self.world_state:init_from_rooms(self.rooms, self.actor_defs, (self.pack and self.pack.start_room) or room.id, self.player_id, true)
      elseif self.room then
        self.world_state:sync_from_actors(self)
      end
    end
    self.room = room
    if self._puzzle_index then
      puzzle_mod.sync_scenes_for_room(self, room.id, self._puzzle_opts)
    end
    -- Update player position in world_state on room change (only character that moves with player camera).
    if self.world_state and self.player_id then
      local pl_rec = self.world_state:get(self.player_id)
      if not pl_rec then
        local pbase = self.actor_defs and self.actor_defs[self.player_id] or {}
        pl_rec = self.world_state:register_character(self.player_id, {
          room = room.id,
          home_room = room.id,
          x = pbase.x or 0,
          y = pbase.y or 0,
          dir = pbase.dir or "front_left",
          state = "idle",
          visible = true,
        })
      end
      pl_rec.room = room.id
      pl_rec.off_stage = false
      local ent = room_opts.entry
      if type(ent) == "table" then
        local ex_x = ent.x or ent[1]
        local ex_y = ent.y or ent[2]
        if ex_x ~= nil then pl_rec.x = ex_x end
        if ex_y ~= nil then pl_rec.y = ex_y end
      elseif room.spawns then
        for _, sp in ipairs(room.spawns) do
          if sp.id == self.player_id and not room_opts.keep_player_pos then
            if sp.x ~= nil then pl_rec.x = sp.x end
            if sp.y ~= nil then pl_rec.y = sp.y end
            if sp.dir and not room_opts.entry_dir then pl_rec.dir = sp.dir end
            break
          end
        end
      end
      if room_opts.entry_dir then
        pl_rec.dir = room_opts.entry_dir
      end
      pl_rec.state = "idle"
      local cx, cy = world.clamp_to_walkable(pl_rec.x, pl_rec.y, room)
      pl_rec.x, pl_rec.y = cx, cy
    end
    self.actors = {}
    -- Release overlay locks belonging to the previous room (keep "transition" if transitioning).
    self:release_overlay_locks(not room_opts.keep_transitioning)
    if self.world_state then
      local residents = self.world_state:characters_in_room(room.id)
      for _, rec in ipairs(residents) do
        local base = self.actor_defs and self.actor_defs[rec.id]
        if base then
          local merged = build_merged_actor_def(base, { x = rec.x, y = rec.y, dir = rec.dir })
          local act = actor_mod.new(merged)
          act.visible = (rec.visible ~= false)
          if rec.state then act:set_state(rec.state, rec.dir or act.dir) end
          apply_global_locks_to(self, act)
          self.actors[rec.id] = act
        end
      end
    else
      for _, sp in ipairs(room.spawns or {}) do
        local base = self.actor_defs and self.actor_defs[sp.id]
        if base then
          local merged = build_merged_actor_def(base, { x = sp.x, y = sp.y, dir = sp.dir })
          local act = actor_mod.new(merged)
          apply_global_locks_to(self, act)
          self.actors[sp.id] = act
        end
      end
    end
    local pl = self:player()
    if pl and room_opts.entry then
      local cx, cy = world.clamp_to_walkable(pl.x, pl.y, room)
      pl.x, pl.y = cx, cy
      if room_opts.entry_dir then
        pl:set_state("idle", room_opts.entry_dir)
      end
    end
    apply_actor_decls(self._resolved_scene and self._resolved_scene.actors)
    if self.autonomy then
      self.autonomy:reset_room(room)
    end
    if not room_opts.keep_transitioning then
      self.loop:set_transitioning(false)
    end
    self.dbg:info("[adm] entered room: " .. tostring(room.id))
    local enter_fn = self._hooks and self._hooks.on_enter_room
    if type(enter_fn) == "function" then
      enter_fn(self, room.id, room)
    end
    self:emit_event("room_entered", { room_id = room.id, room = room })
    return true
  end

  function inst:is_transitioning()
    return (self.loop and self.loop.transitioning == true) or self.transition ~= nil
  end

  function inst:find_exit(exit_or_hotspot_id)
    local exits = self.room and self.room.exits
    if type(exits) ~= "table" or not exit_or_hotspot_id then return nil end
    for _, ex in ipairs(exits) do
      if ex.hotspot == exit_or_hotspot_id or ex.id == exit_or_hotspot_id then
        return ex
      end
    end
    return nil
  end

  function inst:find_exit_at(x, y)
    local exits = self.room and self.room.exits
    if type(exits) ~= "table" then return nil end
    for _, ex in ipairs(exits) do
      if type(ex.rect) == "table" then
        local r = ex.rect
        local rx, ry, rw, rh
        if r.x ~= nil then
          rx, ry, rw, rh = r.x, r.y, r.w, r.h
        else
          rx, ry = tonumber(r[1]) or 0, tonumber(r[2]) or 0
          rw = math.max(0, (tonumber(r[3]) or 0) - rx)
          rh = math.max(0, (tonumber(r[4]) or 0) - ry)
        end
        if x >= rx and x <= rx + rw and y >= ry and y <= ry + rh then
          return ex
        end
      end
    end
    return nil
  end

  function inst:begin_room_transition(exit_def, fade_opts)
    if type(exit_def) ~= "table" or not exit_def.to then
      return false, "invalid_exit"
    end
    if not self.rooms[exit_def.to] then
      return false, "unknown_room:" .. tostring(exit_def.to)
    end
    if self.transition then
      return false, "already_transitioning"
    end
    fade_opts = fade_opts or {}
    local dur_out = tonumber(fade_opts.fade_out or exit_def.fade_out or exit_def.fade_duration) or 0.25
    local dur_in = tonumber(fade_opts.fade_in or exit_def.fade_in or exit_def.fade_duration) or 0.25
    self.loop:set_transitioning(true)
    self.pending_clicks = {}
    self.click_mark = nil
    self._last_world_click = nil
    self.pending_interact = nil
    self.hover_label = nil
    self.hover_label_timer = 0
    if self.menu and type(self.menu.is_open) == "function" and self.menu:is_open() and type(self.menu.close) == "function" then
      self.menu:close()
    end
    if self.intro_card and type(self.intro_card.cancel) == "function" then
      self.intro_card:cancel()
    end
    if self.cutscene and type(self.cutscene.cancel) == "function" then
      self.cutscene:cancel()
    end
    if self.dialog and type(self.dialog.cancel) == "function" then
      self.dialog:cancel({ clear_npc = true, clear_mouths = true })
    else
      self.active_talk_npc = nil
      if self.dialog then
        self.dialog:finish()
      end
    end
    for _, a in pairs(self.actors or {}) do
      if a.queue then
        a.queue:clear(self, { force = true })
      end
    end
    self:lock_all("transition")
    self.transition = {
      phase = "fade_out",
      elapsed = 0,
      fade_out = math.max(0.01, dur_out),
      fade_in = math.max(0.01, dur_in),
      exit = exit_def,
      room_switched = false,
    }
    self.fade_alpha = 0
    self.dbg:info(string.format("[adm] transition fade_out -> %s", tostring(exit_def.to)))
    self:emit_event("room_transition_start", { exit = exit_def, to = exit_def.to })
    return true
  end

  function inst:update_transition(dt)
    local tr = self.transition
    if not tr then return false end
    tr.elapsed = tr.elapsed + (tonumber(dt) or 0)
    if tr.phase == "fade_out" then
      self.fade_alpha = math.min(1, tr.elapsed / tr.fade_out)
      if tr.elapsed >= tr.fade_out then
        self.fade_alpha = 1
        local ex = tr.exit
        local pcall_ok, ok, err = pcall(self.start_room, self, ex.to, {
          entry = ex.entry,
          entry_dir = ex.entry_dir,
          keep_transitioning = true,
        })
        if not pcall_ok then
          ok, err = false, ok
        end
        if not ok then
          self.dbg:warn("[adm] transition failed: " .. tostring(err))
          self.transition = nil
          self.fade_alpha = 0
          self.loop:set_transitioning(false)
          self:unlock_all("transition")
          return false
        end
        tr.room_switched = true
        tr.phase = "fade_in"
        tr.elapsed = 0
      end
      return true
    elseif tr.phase == "fade_in" then
      self.fade_alpha = math.max(0, 1 - tr.elapsed / tr.fade_in)
      if tr.elapsed >= tr.fade_in then
        local ex = tr.exit
        self.fade_alpha = 0
        self.transition = nil
        self.loop:set_transitioning(false)
        self:unlock_all("transition")
        self.dbg:info(string.format("[adm] transition done -> %s", tostring(ex.to)))
        self:emit_event("room_transition_done", { exit = ex, to = ex.to })
      end
      return true
    end
    return false
  end

  function inst:trigger_exit(exit_def, opts)
    opts = opts or {}
    if self:is_transitioning() then
      return false, "transitioning"
    end
    if type(exit_def) ~= "table" or not exit_def.to then
      return false, "invalid_exit"
    end
    if not self.rooms[exit_def.to] then
      return false, "unknown_room:" .. tostring(exit_def.to)
    end
    if exit_def.requires and not state_mod.check_requires(self, exit_def.requires) then
      local key = exit_def.id or exit_def.hotspot or exit_def.to
      self._exit_blocked_count = self._exit_blocked_count or {}
      local count = self._exit_blocked_count[key] or 0
      self._exit_blocked_count[key] = count + 1
      local blocked = exit_def.blocked
      local lines = {}
      if type(blocked) == "table" and #blocked > 0 then
        local entry = blocked[(count % #blocked) + 1]
        if type(entry) == "string" then
          lines = { entry }
        elseif type(entry) == "table" then
          lines = entry
        end
      elseif type(blocked) == "string" and blocked ~= "" then
        lines = { blocked }
      end
      if type(opts.on_blocked) == "function" then
        opts.on_blocked(lines, exit_def, count)
      elseif #lines > 0 and self.dialog then
        self:say(self.player_id, lines[1])
      end
      self.dbg:info(string.format("[exit] blocked %s (%s)", tostring(key), tostring(lines[1] or "")))
      self:emit_event("exit_blocked", { exit = exit_def, lines = lines, count = count + 1 })
      return true, "exit_blocked:" .. tostring(key)
    end
    local player = self:player()
    if not player or not self.room then
      return false, "no_player_or_room"
    end
    local near_px = tonumber(opts.near_px) or 28
    local seq = {}
    if exit_def.stand then
      local sx = exit_def.stand.x or exit_def.stand[1]
      local sy = exit_def.stand.y or exit_def.stand[2]
      if sx and sy then
        sx, sy = world.clamp_to_walkable(sx, sy, self.room)
        local dist = math.sqrt((player.x - sx)^2 + (player.y - sy)^2)
        if dist > near_px then
          if opts.on_walk then
            opts.on_walk(sx, sy)
          end
          seq[#seq + 1] = actions.walk(player, sx, sy)
        end
      end
    end
    local hook = exit_def.open or exit_def.motion or opts.open_hook
    if type(hook) == "function" then
      local extra = hook(self, player, exit_def)
      if type(extra) == "table" then
        if type(extra.update) == "function" or type(extra.start) == "function" then
          seq[#seq + 1] = extra
        else
          for _, a in ipairs(extra) do
            seq[#seq + 1] = a
          end
        end
      end
    elseif type(hook) == "table" and (type(hook.update) == "function" or type(hook.start) == "function") then
      seq[#seq + 1] = hook
    end
    seq[#seq + 1] = {
      kind = "exit_fade",
      category = "body",
      uninterruptible = true,
      exit_id = exit_def.id,
      to = exit_def.to,
      start = function()
        state_mod.apply_effects(self, exit_def)
        self:begin_room_transition(exit_def)
        return "done"
      end,
      update = function() return "done" end,
    }
    player.queue:clear(self)
    for _, a in ipairs(seq) do
      player.queue:push({ a })
    end
    self.dbg:info(string.format("[exit] %s -> %s", tostring(exit_def.id or exit_def.hotspot), tostring(exit_def.to)))
    return true, "exit:" .. tostring(exit_def.id or exit_def.to)
  end

  function inst:configure_click_dispatch(cfg)
    return click_dispatch_mod.attach(self, cfg)
  end

  function inst:configure_doors(cfg)
    return doors_mod.attach(self, cfg)
  end

  function inst:configure_talk_mouth(cfg)
    return talk_mouth_mod.attach(self, cfg)
  end

  function inst:configure_dialog_chain(cfg)
    return dialog_chain_mod.attach(self, cfg)
  end

  function inst:player()
    return self.actors[self.player_id]
  end

  function inst:dispatch_click(x, y, verb_override)
    -- Block all input during room transitions (fade out / switch / fade in).
    if self:is_transitioning() then
      return true, "transitioning"
    end
    -- Route input top-down through registered overlay layers (system -> hud by descending z).
    if self.layers then
      local btn = (verb_override == "USE" or verb_override == "RIGHT") and "right" or "left"
      local consumed, lid, reason = self.layers:dispatch_mouse(x, y, btn, true, self)
      if consumed then
        return true, tostring(reason or lid)
      end
    end
    -- If dialog choices are open, check choice hit before advancing or walking.
    -- Right click selects the choice marked `exit = true` (if any); otherwise does nothing.
    if self.dialog.active and self.dialog.active_choices and #self.dialog.active_choices > 0 then
      if verb_override == "RIGHT" then
        for i, ch in ipairs(self.dialog.active_choices) do
          if type(ch) == "table" and ch.exit == true then
            self.dialog:choose(i)
            return true, "choice_exit:" .. tostring(i)
          end
        end
        return true, "choice_waiting"
      end
      local W = (self.room and self.room.width) or 1280
      local H = (self.room and self.room.height) or 720
      local choice_impl = self.styles and self.styles.get and self.styles:get("choices")
      local choice_opts = (self._resolved_scene and self._resolved_scene.choices_opts) or nil
      if self._font and self._font.active then
        local merged = {}
        if type(choice_opts) == "table" then
          for k, v in pairs(choice_opts) do merged[k] = v end
        end
        if merged.scale == nil then merged.scale = self._font.scale end
        if merged.line_h == nil then merged.line_h = self._font.line_h end
        choice_opts = merged
      end
      local idx
      if choice_impl and type(choice_impl.hit) == "function" then
        idx = choice_impl.hit(x, y, self.dialog.active_choices, W, H, self.dialog.choice_anchor, choice_opts, pyro and pyro.game)
      else
        idx = presentation_mod.hit_choice(x, y, self.dialog.active_choices, W, H, self.dialog.choice_anchor, choice_opts, pyro and pyro.game)
      end
      if idx then
        self.dialog:choose(idx)
        return true, "choice:" .. tostring(idx)
      end
      return true, "choice_waiting"
    end
    -- If dialog is currently open, click advances dialog immediately.
    if self.dialog.active then
      self.dialog:advance()
      return true, "dialog_advance"
    end
    -- If a blocking one-shot act step is running, click skips it cleanly (when skippable).
    if self._active_act_blocking and self._active_act_action then
      if self._active_act_action.skippable ~= false then
        self._active_act_action:skip(self)
        return true, "act_skip"
      end
      return true, "act_blocking"
    end
    -- Check top verb bar HUD first.
    local bar_verb = renderer_mod.verb_at(x, y, self.room and self.room.width or 1280)
    if bar_verb then
      self.verb = bar_verb
      self.dbg:info("[verb] selected " .. bar_verb)
      return true, "verb:" .. bar_verb
    end

    local player = self:player()
    if not player or not self.room then
      return false, "no_player_or_room"
    end

    local hit = hotspot.pick(x, y, self.room, self.actors, self.player_id)
    local verb = verb_override or self.verb

    -- Default smart verb when in WALK mode and clicking an actor or hotspot
    if not verb_override and verb == "WALK" then
      if hit.kind == "actor" then
        verb = "TALK"
      elseif hit.kind == "hotspot" then
        verb = (hit.target.default_verb or "LOOK"):upper()
      end
    end

    if hit.kind == "floor" then
      if verb == "WALK" or verb == "USE" then
        local ex = self:find_exit_at(x, y)
        if ex then
          return self:trigger_exit(ex)
        end
      end
      local fps = world.collect_actor_footprints(self.actors, player, self.room)
      local cx, cy = world.nearest_reachable(player.x, player.y, x, y, self.room, self.room.cell_size, fps)
      local ok, err = player.queue:replace_category("body", { actions.walk(player, cx, cy) }, self)
      if ok == false and err == "push_locked" then
        return false, "push_locked"
      end
      return true, "walk"
    end

    if hit.kind == "actor" then
      local target = hit.target
      if verb == "TALK" and self.autonomy then
        self.autonomy:interrupt(target.id, player)
      end
      local script_id = nil
      if verb == "TALK" then
        script_id = target.talk_script or ("talk_" .. target.id)
      elseif verb == "LOOK" then
        script_id = target.look_script or ("look_" .. target.id)
      else
        script_id = target.talk_script or ("talk_" .. target.id)
      end
      local dist = math.sqrt((target.x - player.x)^2 + (target.y - player.y)^2)
      player.queue:clear(self)
      if verb == "TALK" and dist > player.reach then
        local stand_x = target.x + (player.x < target.x and -player.reach * 0.7 or player.reach * 0.7)
        local fps = world.collect_actor_footprints(self.actors, player, self.room)
        local sx, sy = world.clamp_to_walkable(stand_x, target.y, self.room, fps)
        player.queue:push({ actions.walk(player, sx, sy) })
      end
      player.queue:push({ actions.face(player, target.id) })
      player.queue:push({ actions.run_script(script_id, verb:lower()) })
      self.dbg:info(string.format("[interact] %s -> actor:%s (%s)", verb, target.id, script_id))
      self:emit_event("actor", { verb = verb, id = target.id, target = target, script_id = script_id })
      return true, verb:lower() .. ":" .. target.id
    end

    if hit.kind == "hotspot" then
      local hs = hit.target
      if verb == "USE" then
        local ex = self:find_exit(hs.id)
        if ex then
          return self:trigger_exit(ex)
        end
      end
      local script_id = nil
      if verb == "USE" then
        script_id = hs.use_script or ("use_" .. hs.id)
      elseif verb == "TALK" then
        script_id = hs.talk_script or hs.look_script or ("look_" .. hs.id)
      else
        script_id = hs.look_script or ("look_" .. hs.id)
      end
      player.queue:clear(self)
      if verb == "USE" and hs.walk_to then
        player.queue:push({ actions.walk(player, hs.walk_to[1], hs.walk_to[2]) })
      end
      player.queue:push({ actions.run_script(script_id, verb:lower()) })
      self.dbg:info(string.format("[interact] %s -> hotspot:%s (%s)", verb, hs.id, script_id))
      self:emit_event("hotspot", { verb = verb, id = hs.id, target = hs, script_id = script_id })
      return true, verb:lower() .. ":" .. hs.id
    end

    return false, "unhandled"
  end

  local function apply_cursor(self, key, spec)
    if key == self._last_cursor_key then return end
    self._last_cursor_key = key
    if pyro and pyro.game and type(pyro.game.set_cursor) == "function" then
      pcall(pyro.game.set_cursor, spec)
    end
  end

  function inst:update_hover_cursor()
    local cfg = self.cursor_cfg
    local default_cur = (cfg and cfg.default) or "default"
    if self.menu and type(self.menu.is_open) == "function" and self.menu:is_open() then
      self.hovered_choice = nil
      self.hover_label = nil
      if type(self.menu.is_hovering) == "function" and self.menu:is_hovering() then
        apply_cursor(self, "menu", (cfg and cfg.menu) or "pointer")
      else
        apply_cursor(self, "default", default_cur)
      end
      return
    end
    if self.hover_inside == false and self.hover_pos ~= nil then
      self.hovered_choice = nil
      self.hover_label = nil
      apply_cursor(self, "default", default_cur)
      return
    end
    local hp = self.hover_pos
    local W = (self.room and self.room.width) or 1280
    local H = (self.room and self.room.height) or 720
    if self.dialog and self.dialog.active and self.dialog.active_choices and #self.dialog.active_choices > 0 then
      self.hover_label = nil
      if hp then
        local choice_impl = self.styles and self.styles.get and self.styles:get("choices")
        local choice_opts = (self._resolved_scene and self._resolved_scene.choices_opts) or nil
        if self._font and self._font.active then
          local merged = {}
          if type(choice_opts) == "table" then
            for k, v in pairs(choice_opts) do merged[k] = v end
          end
          if merged.scale == nil then merged.scale = self._font.scale end
          if merged.line_h == nil then merged.line_h = self._font.line_h end
          choice_opts = merged
        end
        local idx
        if choice_impl and type(choice_impl.hit) == "function" then
          idx = choice_impl.hit(hp.x, hp.y, self.dialog.active_choices, W, H, self.dialog.choice_anchor, choice_opts, pyro and pyro.game)
        else
          idx = presentation_mod.hit_choice(hp.x, hp.y, self.dialog.active_choices, W, H, self.dialog.choice_anchor, choice_opts, pyro and pyro.game)
        end
        self.hovered_choice = idx
        if idx then
          apply_cursor(self, "choice", (cfg and cfg.choice) or "pointer")
          return
        end
      else
        self.hovered_choice = nil
      end
      apply_cursor(self, "default", default_cur)
      return
    end
    self.hovered_choice = nil
    if self.dialog and self.dialog.active then
      self.hover_label = nil
      apply_cursor(self, "dialog", (cfg and cfg.dialog) or default_cur)
      return
    end
    if self.modal_play and type(self.modal_play.is_open) == "function" and self.modal_play:is_open() then
      self.hovered_choice = nil
      self.hover_label = self.modal_play.hover_label
      if self.modal_play.hover_hotspot or self.modal_play.hover_control then
        apply_cursor(self, "hotspot", (cfg and cfg.hotspot) or "pointer")
      else
        apply_cursor(self, "default", default_cur)
      end
      return
    end
    if not hp or not self.room then
      self.hover_label = nil
      apply_cursor(self, "default", default_cur)
      return
    end
    local hit = hotspot.pick(hp.x, hp.y, self.room, self.actors, self.player_id)
    if hit.kind == "actor" and hit.target then
      self.hover_label = hit.target.name or hit.target.id
      apply_cursor(self, "actor", (cfg and cfg.actor) or default_cur)
    elseif hit.kind == "hotspot" and hit.target then
      self.hover_label = hit.target.label or hit.target.id
      if hit.target.kind == "door" and cfg and cfg.door then
        apply_cursor(self, "door", cfg.door)
      else
        apply_cursor(self, "hotspot", (cfg and cfg.hotspot) or default_cur)
      end
    else
      self.hover_label = nil
      apply_cursor(self, "default", default_cur)
    end
  end

  function inst:on_mouse_move(x, y, inside)
    self.hover_pos = { x = x, y = y }
    self.hover_inside = (inside ~= false)
    if self.layers then
      self.layers:dispatch_mouse_move(x, y, inside, self)
    elseif self.menu and type(self.menu.is_open) == "function" and self.menu:is_open() and type(self.menu.on_mouse_move) == "function" then
      self.menu:on_mouse_move(x, y)
    end
    if self.cursor_cfg then
      self:update_hover_cursor()
    end
  end

  function inst:on_mouse(x, y, button, pressed)
    if self:is_transitioning() then return end
    if self.layers then
      local consumed = self.layers:dispatch_mouse(x, y, button, pressed, self)
      if consumed then return end
    else
      if self.cutscene and type(self.cutscene.is_active) == "function" and self.cutscene:is_active() then
        if pressed then self.cutscene:on_mouse(x, y, button, true) end
        return
      end
      if self.menu and type(self.menu.is_open) == "function" and self.menu:is_open() then
        return self.menu:on_mouse(x, y, button, pressed)
      end
    end
    if not pressed then return end
    local v = (button == "right") and "USE" or nil
    self.pending_clicks[#self.pending_clicks + 1] = { x = x, y = y, verb = v }
  end

  function inst:on_key(key, _mods, pressed)
    if not pressed then return end
    if self:is_transitioning() then return end
    local k_pre = tostring(key or ""):lower()
    if k_pre == "f10" then
      if self.layers then self.layers:cycle_system_mode() end
      return
    end
    if self.layers then
      local consumed = self.layers:dispatch_key(key, _mods, pressed, self)
      if consumed then return end
    else
      if self.cutscene and type(self.cutscene.is_active) == "function" and self.cutscene:is_active() then
        self.cutscene:on_key(key, _mods, true)
        return
      end
      if self.menu and type(self.menu.is_open) == "function" and self.menu:is_open() then
        return self.menu:on_key(key, _mods, pressed)
      end
    end
    local k = k_pre
    if self.dialog.active and self.dialog.current_line and self.dialog.current_line.is_narration then
      if k == "space" or k == "enter" or k == "return" then
        self.dialog:advance()
      end
      return
    end
    if self.dialog.active and self.dialog.active_choices and #self.dialog.active_choices > 0 then
      local num = tonumber(k)
      if num and num >= 1 and num <= #self.dialog.active_choices then
        self.dialog:choose(num)
        return
      end
    end
    if k == "1" then self.verb = "WALK"
    elseif k == "2" then self.verb = "TALK"
    elseif k == "3" then self.verb = "LOOK"
    elseif k == "4" then self.verb = "USE"
    elseif k == "space" or k == "enter" or k == "return" then
      if self.dialog.active then self.dialog:advance() end
    elseif k == "f1" then
      self.renderer.show_debug = not self.renderer.show_debug
    elseif k == "f10" then
      if self.layers then self.layers:cycle_system_mode() end
    end
  end

  function inst:capture_snapshot(reuse)
    return renderer_mod.capture_snapshot(self, reuse)
  end

  function inst:set_draw_cap(cap)
    if cap == 30 or cap == 20 then
      self.draw_cap = cap
    else
      self.draw_cap = nil
    end
    self.draw_accum = 0
  end

  function inst:reset_world_clock(now)
    -- Drop pending accumulator so loading time (startup, asset load, room change)
    -- never advances the simulation clock.
    if self.loop and type(self.loop.reset_clock) == "function" then
      self.loop:reset_clock()
    elseif self.loop then
      self.loop.accum = 0
      self.loop.last_ticks = 0
    end
    self._world_clock_reset = true
    self._last_world_time = now
    self._probe_end = nil
  end

  function inst:world_tick(real_elapsed)
    local frame_dt = tonumber(real_elapsed) or 0
    if frame_dt < 0 then frame_dt = 0 end
    return self.loop:step(frame_dt, false)
  end

  function inst:draw_tick()
    local snap = self._frame_snap
    if not snap then
      snap = {}
      self._frame_snap = snap
    end
    self:capture_snapshot(snap)
    self.renderer:draw_snapshot(snap, self)
    return snap
  end

  function inst:update(dt, do_render)
    local stepped = self:world_tick(dt)
    if do_render ~= false then
      self:draw_tick()
    end
    return stepped
  end

  function inst:render(snap)
    local s = snap or self:capture_snapshot()
    self.renderer:draw_snapshot(s, self)
  end

  function inst:save_state()
    return save.snapshot(self)
  end

  function inst:load_state(snap)
    return save.restore(self, snap)
  end

  -- Wire SCUMM-style loop slots
  inst.loop:set_handler("input", function()
    if #inst.pending_clicks > 0 then
      local ev = table.remove(inst.pending_clicks, 1)
      inst:dispatch_click(ev.x, ev.y, ev.verb)
    end
  end)

  inst.loop:set_handler("timers", function(dt)
    if inst.transition then
      inst:update_transition(dt)
    end
    if inst._pending_talk_turn and type(inst.update_pending_talk_turn) == "function" then
      inst:update_pending_talk_turn(dt)
    end
    if inst.dialog and inst.dialog.active then
      inst.dialog:update(dt)
    end
    if inst.inventory_drawer and type(inst.inventory_drawer.update) == "function" then
      inst.inventory_drawer:update(dt)
    end
    if inst.dock and type(inst.dock.update) == "function" then
      inst.dock:update(dt)
    end
    if inst.autonomy and type(inst.autonomy.update) == "function" then
      inst.autonomy:update(dt)
    end
    if inst.world_state and type(inst.world_state.update) == "function" then
      inst.world_state:update(dt, inst)
    end
    if inst.intro_card and type(inst.intro_card.update) == "function" and inst.intro_card:is_active() then
      inst.intro_card:update(dt)
    end
    if inst.expression_cut and type(inst.expression_cut.update) == "function" and inst.expression_cut:is_active() then
      inst.expression_cut:update(dt)
    end
    if inst.modal_play and type(inst.modal_play.update) == "function" then
      inst.modal_play:update(dt)
    end
    if inst.layers and type(inst.layers.update) == "function" then
      inst.layers:update(dt)
    end
    if inst.hover_label_timer and inst.hover_label_timer > 0 then
      inst.hover_label_timer = inst.hover_label_timer - (dt or 0)
      if inst.hover_label_timer <= 0 then
        inst.hover_label_timer = 0
        inst.hover_label = nil
      end
    end
    -- Watchdog: release orphaned overlay/push player locks with no dialog, sequence, or modal owner.
    do
      local pl = inst.player and inst:player()
      local sum = pl and pl.queue and pl.queue.locks_summary and pl.queue:locks_summary() or nil
      local has_overlay_lock = false
      if sum then
        for _, list in ipairs({ sum.pop or {}, sum.push or {} }) do
          for _, owner in ipairs(list) do
            for _, ov in ipairs(OVERLAY_LOCK_OWNERS) do
              if owner == ov or owner == "transition" then
                has_overlay_lock = true
                break
              end
            end
            if has_overlay_lock then break end
          end
          if has_overlay_lock then break end
        end
      end
      local has_lock = has_overlay_lock
      local has_owner = (inst.dialog and inst.dialog.active)
        or (inst.dialog and inst.dialog.active_choices and #inst.dialog.active_choices > 0)
        or (inst.active_door ~= nil)
        or (inst.transition ~= nil)
        or (inst._active_act_blocking == true)
        or (inst.cutscene and type(inst.cutscene.is_active) == "function" and inst.cutscene:is_active())
        or (inst.intro_card and type(inst.intro_card.is_active) == "function" and inst.intro_card:is_active())
        or (inst.modal_play and type(inst.modal_play.is_open) == "function" and inst.modal_play:is_open())
        or (inst.menu and type(inst.menu.is_open) == "function" and inst.menu:is_open())
        or (inst.dock and type(inst.dock.is_modal_open) == "function" and inst.dock:is_modal_open())
        or (inst.ending_screen and type(inst.ending_screen.is_active) == "function" and inst.ending_screen:is_active())
      if has_lock and not has_owner then
        inst._stuck_lock_timer_s = (inst._stuck_lock_timer_s or 0) + (dt or 0)
        local limit = tonumber(inst.stuck_lock_release_s) or 4.0
        if inst._stuck_lock_timer_s >= limit then
          local extra = string.format("[BUG] watchdog_after=%.2fs released_pop=[%s] released_push=[%s]",
            inst._stuck_lock_timer_s,
            table.concat((sum and sum.pop) or {}, ","),
            table.concat((sum and sum.push) or {}, ","))
          inst._watchdog_releases = inst._watchdog_releases or {}
          inst._watchdog_releases[#inst._watchdog_releases + 1] = {
            time = tonumber(inst.game_uptime_s) or 0,
            pop = (sum and sum.pop) or {},
            push = (sum and sum.push) or {},
            detail = extra,
          }
          if inst.dbg then
            if type(inst.dbg.error) == "function" then
              inst.dbg:error("[watchdog] " .. extra)
            elseif type(inst.dbg.warn) == "function" then
              inst.dbg:warn("[watchdog] " .. extra)
            end
          end
          click_dispatch_mod.log_click_refusal(inst, "watchdog_release", nil, nil, extra)
          if inst.dialog and type(inst.dialog.cancel) == "function" then
            inst.dialog:cancel({ clear_npc = false, clear_mouths = false })
          end
          if pl.queue and type(pl.queue.clear_all_locks) == "function" then
            pl.queue:clear_all_locks()
          end
          inst._stuck_lock_timer_s = 0
        end
      else
        inst._stuck_lock_timer_s = 0
      end
    end
    if inst.hot_reload and inst.hot_reload.enabled then
      inst.hot_reload:update(dt)
    end
    local every_fn = inst._hooks and inst._hooks.every_tick
    if type(every_fn) == "function" then
      every_fn(inst, dt)
    end
  end)

  inst.loop:set_handler("walkActors", function(dt)
    for _, a in pairs(inst.actors) do
      a:update_anim(dt)
      a.queue:update(dt, inst)
    end
  end)

  inst.loop:set_handler("render", function()
    inst:render()
  end)

  local function percentile_ms(samples, p)
    local n = #samples
    if n == 0 then return 0, 0, 0 end
    local copy = {}
    for i = 1, n do copy[i] = samples[i] end
    table.sort(copy)
    local function pick(q)
      local idx = math.ceil(q * n)
      if idx < 1 then idx = 1 elseif idx > n then idx = n end
      return copy[idx]
    end
    return pick(p or 0.5), pick(0.95), copy[n]
  end

  function inst:run(game_opts)
    game_opts = game_opts or {}
    local title = game_opts.title or (self.pack and self.pack.title) or "ADM Game"
    self.dbg.title = game_opts.debug_output_title or ("Debug Output: " .. title)
    self.dbg:open()
    self.dbg:info("[adm] starting " .. title)
    if not (pyro and pyro.game and pyro.game.start) then
      return false, "pyro.game API unavailable"
    end
    if type(pyro.game.on_mouse_move) == "function" and type(self.on_mouse_move) == "function" then
      pyro.game.on_mouse_move(function(x, y, inside)
        self:on_mouse_move(x, y, inside)
      end)
    end
    if type(pyro.game.on_mouse_wheel) == "function" and type(self.on_wheel) == "function" then
      pyro.game.on_mouse_wheel(function(_dx, dy)
        self:on_wheel(dy)
      end)
    elseif type(pyro.game.on_wheel) == "function" and type(self.on_wheel) == "function" then
      pyro.game.on_wheel(function(dy)
        self:on_wheel(dy)
      end)
    end

    local clock = game_opts.clock or os.clock
    local tick_log_path = (type(game_opts.tick_log_path) == "string" and game_opts.tick_log_path ~= "") and game_opts.tick_log_path or nil
    local log_every = game_opts.tick_log_every or 300

    -- World clock starts on the FIRST screen turn (never during window open / asset loading).
    self._last_world_time = nil
    self._world_clock_reset = false
    local last_frame_time = nil
    local frame_intervals = tick_log_path and {} or nil
    local frame_count = 0
    local zero_tick_frames = 0
    local multi_tick_frames = 0
    local win_ms_sum = 0
    local win_ms_n = 0
    local win_ms_max = 0
    local stall_threshold_ms = game_opts.stall_threshold_ms or 25
    local gap_threshold_ms = game_opts.gap_threshold_ms or 40
    local stall_log_path = (type(game_opts.stall_log_path) == "string" and game_opts.stall_log_path ~= "") and game_opts.stall_log_path or nil
    local diag_on = (tick_log_path ~= nil) or (stall_log_path ~= nil)

    self._draw_stats = self._draw_stats or { fps = 0, frames = 0, accum = 0 }
    local draw_stats = self._draw_stats

    if self.dock and type(self.dock.apply_startup_settings) == "function" then
      self.dock:apply_startup_settings(self)
    end
    self:trigger_ready()

    local function flush_tick_log()
      if not tick_log_path then
        zero_tick_frames = 0
        multi_tick_frames = 0
        return
      end
      local f_p50, f_p95, f_max = percentile_ms(frame_intervals, 0.5)
      local line = string.format(
        "frames=%d on_frame_ms p50=%.2f p95=%.2f max=%.2f | ticks_0=%d ticks_2plus=%d\n",
        frame_count, f_p50, f_p95, f_max, zero_tick_frames, multi_tick_frames
      )
      frame_intervals = {}
      zero_tick_frames = 0
      multi_tick_frames = 0
      win_ms_sum = 0
      win_ms_n = 0
      win_ms_max = 0
      local f = io.open(tick_log_path, "a")
      if f then
        f:write(line)
        f:close()
      end
    end

    return pyro.game.start({
      title = title,
      w = (self.room and self.room.width) or 1280,
      h = (self.room and self.room.height) or 720,
      scale = game_opts.scale or 1,
      fps = game_opts.fps or 60,
      backend = game_opts.backend or "gpu",
      on_frame = function(_dt)
        local now = clock()
        local gap_out = (stall_log_path and self._probe_end) and (now - self._probe_end) * 1000 or 0
        local show_sys = self.layers and self.layers.system_mode ~= "off"
        if last_frame_time ~= nil then
          local f_dt = now - last_frame_time
          if f_dt < 0 then f_dt = 0 end
          if diag_on or show_sys then
            local f_ms = f_dt * 1000
            if frame_intervals then
              frame_intervals[#frame_intervals + 1] = f_ms
            end
            win_ms_sum = win_ms_sum + f_ms
            win_ms_n = win_ms_n + 1
            if f_ms > win_ms_max then win_ms_max = f_ms end
          end
          draw_stats.frames = draw_stats.frames + 1
          draw_stats.accum = draw_stats.accum + f_dt
          if draw_stats.accum >= 0.5 then
            draw_stats.fps = draw_stats.frames / draw_stats.accum
            draw_stats.frames = 0
            draw_stats.accum = 0
            if show_sys and win_ms_n > 0 then
              draw_stats.avg_ms = win_ms_sum / win_ms_n
              draw_stats.max_ms = win_ms_max
              win_ms_sum = 0
              win_ms_n = 0
              win_ms_max = 0
            end
          end
        end
        last_frame_time = now

        local elapsed
        if self._last_world_time == nil or self._world_clock_reset then
          self._last_world_time = now
          self._world_clock_reset = false
          elapsed = 0
        else
          elapsed = now - self._last_world_time
          if elapsed < 0 then elapsed = 0 end
          self._last_world_time = now
        end

        -- 1. World tick: delegate to selected loop style (default: realtime_fixed)
        local loop_impl = self.styles and self.styles.get and self.styles:get("loop")
        local auto_advance = (not loop_impl) or (loop_impl.auto_advance ~= false)
        if loop_impl and type(loop_impl.advance) == "function" then
          loop_impl.advance(self, elapsed)
        else
          self:world_tick(elapsed)
        end
        local after_world = stall_log_path and clock() or nil

        if diag_on or show_sys then
          local lt = (self.loop and self.loop.last_ticks) or 0
          if lt == 0 then
            zero_tick_frames = zero_tick_frames + 1
          elseif lt >= 2 then
            multi_tick_frames = multi_tick_frames + 1
          end
          draw_stats.ticks_0 = zero_tick_frames
          draw_stats.ticks_2plus = multi_tick_frames
          if win_ms_n > 0 then
            draw_stats.avg_ms = win_ms_sum / win_ms_n
            draw_stats.max_ms = win_ms_max
          end
        end
        frame_count = frame_count + 1
        if tick_log_path and frame_count % log_every == 0 then
          flush_tick_log()
        end

        -- 2. Draw tick: read-only render of current world state (skipped for manual "step" loop)
        if auto_advance then
          self:draw_tick()
        end
        if stall_log_path then
          local done = clock()
          self._probe_start = self._probe_start or now
          self._probe_end = done
          local world_ms, draw_ms = (after_world - now) * 1000, (done - after_world) * 1000
          if gap_out > gap_threshold_ms or world_ms > stall_threshold_ms or draw_ms > stall_threshold_ms then
            local pf = io.open(stall_log_path, "a")
            if pf then
              local p = self.player and self:player()
              pf:write(string.format("%s t=%.1fs frame=%d outside=%.0fms world=%.0fms draw=%.0fms lua=%.0fKB clip=%s\n",
                os.date("%H:%M:%S"), now - self._probe_start, frame_count, gap_out, world_ms, draw_ms,
                collectgarbage("count"), tostring(p and (p.override_clip or p.active_clip))))
              pf:close()
            end
          end
        end
      end,
      on_mouse = function(x, y, btn, pressed)
        self:on_mouse(x, y, btn, pressed)
      end,
      on_key = function(key, mods, pressed)
        self:on_key(key, mods, pressed)
      end,
      on_close = function()
        self.dbg:info("[adm] game window closed")
      end,
    })
  end

  return inst
end

function M.launch_dummy(opts)
  opts = opts or {}
  local inst = M.new({
    debug_output_title = "Debug Output: adm-dummy-quest",
  })
  -- Use ADM's built-in presentation styles (no game-side presenter).
  inst.scene.setup({
    style = "modern",
    speech = "box_overhead",
    choices = "near_speakers",
    actors = {
      player = { color = "#9AD1FF" },
      npc = { color = "#FFD166" },
    },
  })

  local ok, err = inst:load_pack(SELF_DIR .. "/samples/adm-dummy-quest")
  if not ok then
    inst.dbg:error(err)
    return false, err
  end
  return inst:run({
    title = "adm-dummy-quest",
    scale = opts.scale or 1,
    backend = opts.backend or "gpu",
  })
end

function M.run_game(game_dir_or_path, opts)
  return runtime_mod.run_game(M, game_dir_or_path, opts)
end

if pyro and type(pyro.command) == "function" then
  pyro.command("adm:dummy", function()
    M.launch_dummy()
  end, "ADM: Play adm-dummy-quest")
end

return M
