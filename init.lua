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

local M = {
  VERSION = "0.4.0",
  SELF_DIR = SELF_DIR,
  modules = {
    debug_output = debug_output,
    loop = loop_mod,
    projection = projection,
    world = world,
    actor = actor_mod,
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
    verb = "WALK",
    dialog = nil,
    presenter = {},       -- DEPRECATED compat callbacks: { say, clear_say, choice, cursor, inventory, sound }
    presenter_draw = nil, -- DEPRECATED compat draw hook; ADM built-in styles are the standard
    _warned_presenter = false,
    _warned_presenter_draw = false,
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
    styles = styles_mod.new(opts.styles),
  }
  inst.dialog = dialog_mod.new(inst)
  inst.dialogue = inst.dialog -- alias matching spec (`adm.dialogue.advance()`)

  local function apply_actor_decls(actors_map)
    if type(actors_map) ~= "table" then return end
    for id, decl in pairs(actors_map) do
      local act = inst.actors and inst.actors[id]
      if act and type(decl) == "table" then
        if decl.name ~= nil then act.name = decl.name end
        if decl.color ~= nil then act.color = decl.color end
        if decl.voice_anims ~= nil then act.voice_anims = decl.voice_anims end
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
      elseif def[role] ~= nil then
        overrides[role] = def[role]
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

    inst._resolved_scene = {
      style = preset,
      speech = inst.styles:get_name("speech"),
      choices = inst.styles:get_name("choices"),
      actions = inst.styles:get_name("actions"),
      inventory = inst.styles:get_name("inventory"),
      loop = inst.styles:get_name("loop"),
      speech_opts = sc.speech_opts or def.speech_opts,
      choices_opts = sc.choices_opts or def.choices_opts,
      actors = merged_actors,
    }
    -- Declarative lifecycle & event hooks (no draw hooks).
    for _, hname in ipairs({ "on_ready", "on_enter_room", "on_event", "every_tick" }) do
      if sc[hname] ~= nil then
        inst._hooks[hname] = sc[hname]
      elseif def[hname] ~= nil then
        inst._hooks[hname] = def[hname]
      end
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

  -- Intent-only script helpers
  function inst:say(actor_id, text, say_opts)
    return self.dialog:say(actor_id, text, say_opts)
  end

  function inst:ask(options, callback, ask_opts)
    return self.dialog:ask(options, callback, ask_opts)
  end

  function inst:_warn_deprecated_presenter_draw()
    if self._warned_presenter_draw then return end
    self._warned_presenter_draw = true
    if self.dbg then
      self.dbg:warn("[deprecated] presenter_draw is deprecated compat only; add or select a style in ADM instead.")
    end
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
    self.dbg:info(string.format("[adm] loaded data '%s' (%s)", tostring(pack.id or "game"), tostring(pack.title or "")))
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

  function inst:start_room(room_id)
    local room = self.rooms[room_id]
    if not room then
      return false, "unknown room: " .. tostring(room_id)
    end
    self.loop:set_transitioning(true)
    self.loop:clear_room_timers()
    self.room = room
    self.actors = {}
    for _, sp in ipairs(room.spawns or {}) do
      local base = self.actor_defs and self.actor_defs[sp.id]
      if base then
        local merged = {}
        for k, v in pairs(base) do merged[k] = v end
        merged.x = sp.x or merged.x
        merged.y = sp.y or merged.y
        merged.dir = sp.dir or merged.dir
        if merged.sprite and self.pack_dir and not merged.sprite:match("^/") then
          merged.sprite = self.pack_dir .. "/" .. merged.sprite
        end
        if type(merged.sprites) == "table" and self.pack_dir then
          local resolved = {}
          for d, entry in pairs(merged.sprites) do
            if type(entry) == "string" and not entry:match("^/") then
              resolved[d] = self.pack_dir .. "/" .. entry
            elseif type(entry) == "table" and type(entry.path) == "string" and not entry.path:match("^/") then
              local copy = {}
              for ek, ev in pairs(entry) do copy[ek] = ev end
              copy.path = self.pack_dir .. "/" .. entry.path
              resolved[d] = copy
            else
              resolved[d] = entry
            end
          end
          merged.sprites = resolved
        end
        if type(merged.motions) == "table" and self.pack_dir then
          local resolved_m = {}
          for cid, entry in pairs(merged.motions) do
            if type(entry) == "table" then
              local copy = {}
              for ek, ev in pairs(entry) do copy[ek] = ev end
              if type(entry.path) == "string" and not entry.path:match("^/") then
                copy.path = self.pack_dir .. "/" .. entry.path
              end
              if type(entry.frame_paths) == "table" then
                local resolved_fp = {}
                for fi, fp in ipairs(entry.frame_paths) do
                  if type(fp) == "string" and not fp:match("^/") then
                    resolved_fp[fi] = self.pack_dir .. "/" .. fp
                  else
                    resolved_fp[fi] = fp
                  end
                end
                copy.frame_paths = resolved_fp
              end
              if type(copy.variants) == "table" then
                local rvars = {}
                for vi, v in ipairs(copy.variants) do
                  if type(v) == "string" and not v:match("^/") then
                    rvars[vi] = self.pack_dir .. "/" .. v
                  elseif type(v) == "table" then
                    local vcopy = {}
                    for vk, vv in pairs(v) do vcopy[vk] = vv end
                    if type(vcopy.path) == "string" and not vcopy.path:match("^/") then
                      vcopy.path = self.pack_dir .. "/" .. vcopy.path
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
        self.actors[sp.id] = actor_mod.new(merged)
      end
    end
    apply_actor_decls(self._resolved_scene and self._resolved_scene.actors)
    self.loop:set_transitioning(false)
    self.dbg:info("[adm] entered room: " .. tostring(room.id))
    local enter_fn = self._hooks and self._hooks.on_enter_room
    if type(enter_fn) == "function" then
      enter_fn(self, room.id, room)
    end
    self:emit_event("room_entered", { room_id = room.id, room = room })
    return true
  end

  function inst:player()
    return self.actors[self.player_id]
  end

  function inst:dispatch_click(x, y, verb_override)
    -- When a radial/context menu is open, world clicks and movement are blocked.
    if self.menu and type(self.menu.is_open) == "function" and self.menu:is_open() then
      return true, "menu_blocked"
    end
    -- If dialog choices are open, check choice hit before advancing or walking.
    if self.dialog.active and self.dialog.active_choices and #self.dialog.active_choices > 0 then
      local W = (self.room and self.room.width) or 1280
      local H = (self.room and self.room.height) or 720
      local choice_impl = self.styles and self.styles.get and self.styles:get("choices")
      local idx
      if choice_impl and type(choice_impl.hit) == "function" then
        idx = choice_impl.hit(x, y, self.dialog.active_choices, W, H, self.dialog.choice_anchor)
      else
        idx = presentation_mod.hit_choice(x, y, self.dialog.active_choices, W, H, self.dialog.choice_anchor)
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
      local cx, cy = world.clamp_to_polygon(x, y, self.room.walk_area)
      player.queue:replace_category("body", { actions.walk(player, cx, cy) }, self)
      return true, "walk"
    end

    if hit.kind == "actor" then
      local target = hit.target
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
        player.queue:push({ actions.walk(player, stand_x, target.y) })
      end
      player.queue:push({ actions.face(player, target.id) })
      player.queue:push({ actions.run_script(script_id, verb:lower()) })
      self.dbg:info(string.format("[interact] %s -> actor:%s (%s)", verb, target.id, script_id))
      self:emit_event("actor", { verb = verb, id = target.id, target = target, script_id = script_id })
      return true, verb:lower() .. ":" .. target.id
    end

    if hit.kind == "hotspot" then
      local hs = hit.target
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
        local idx
        if choice_impl and type(choice_impl.hit) == "function" then
          idx = choice_impl.hit(hp.x, hp.y, self.dialog.active_choices, W, H, self.dialog.choice_anchor)
        else
          idx = presentation_mod.hit_choice(hp.x, hp.y, self.dialog.active_choices, W, H, self.dialog.choice_anchor)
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
    if self.menu and type(self.menu.is_open) == "function" and self.menu:is_open() and type(self.menu.on_mouse_move) == "function" then
      self.menu:on_mouse_move(x, y)
    end
    if self.cursor_cfg then
      self:update_hover_cursor()
    end
  end

  function inst:on_mouse(x, y, button, pressed)
    if self.menu and type(self.menu.is_open) == "function" and self.menu:is_open() then
      return self.menu:on_mouse(x, y, button, pressed)
    end
    if not pressed then return end
    local v = (button == "right") and "USE" or nil
    self.pending_clicks[#self.pending_clicks + 1] = { x = x, y = y, verb = v }
  end

  function inst:on_key(key, _mods, pressed)
    if self.menu and type(self.menu.is_open) == "function" and self.menu:is_open() then
      return self.menu:on_key(key, _mods, pressed)
    end
    if not pressed then return end
    local k = tostring(key or ""):lower()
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
    end
  end

  function inst:capture_snapshot()
    return renderer_mod.capture_snapshot(self)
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
    local snap = self:capture_snapshot()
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
    if inst.dialog and inst.dialog.active then
      inst.dialog:update(dt)
    end
    if inst.hover_label_timer and inst.hover_label_timer > 0 then
      inst.hover_label_timer = inst.hover_label_timer - (dt or 0)
      if inst.hover_label_timer <= 0 then
        inst.hover_label_timer = 0
        inst.hover_label = nil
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
    local tick_log_path = game_opts.tick_log_path
    local log_every = game_opts.tick_log_every or 300

    -- World clock starts on the FIRST screen turn (never during window open / asset loading).
    self._last_world_time = nil
    self._world_clock_reset = false
    local last_frame_time = nil
    local frame_intervals = {}
    local frame_count = 0
    local zero_tick_frames = 0
    local multi_tick_frames = 0
    local stall_threshold_ms = game_opts.stall_threshold_ms or 25
    local gap_threshold_ms = game_opts.gap_threshold_ms or 40
    local stall_log_path = game_opts.stall_log_path or (tick_log_path and tick_log_path:gsub("ticks_", "stalls_"))

    self._draw_stats = self._draw_stats or { fps = 0, frames = 0, accum = 0 }
    local draw_stats = self._draw_stats

    self:trigger_ready()

    local function flush_tick_log()
      if not tick_log_path then
        frame_intervals = {}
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
        local gap_out = self._probe_end and (now - self._probe_end) * 1000 or 0
        if last_frame_time ~= nil then
          local f_dt = now - last_frame_time
          if f_dt < 0 then f_dt = 0 end
          frame_intervals[#frame_intervals + 1] = f_dt * 1000
          draw_stats.frames = draw_stats.frames + 1
          draw_stats.accum = draw_stats.accum + f_dt
          if draw_stats.accum >= 0.5 then
            draw_stats.fps = draw_stats.frames / draw_stats.accum
            draw_stats.frames = 0
            draw_stats.accum = 0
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
        local after_world = clock()

        local lt = (self.loop and self.loop.last_ticks) or 0
        if lt == 0 then
          zero_tick_frames = zero_tick_frames + 1
        elseif lt >= 2 then
          multi_tick_frames = multi_tick_frames + 1
        end
        frame_count = frame_count + 1
        if frame_count % log_every == 0 then
          flush_tick_log()
        end

        -- 2. Draw tick: read-only render of current world state (skipped for manual "step" loop)
        if auto_advance then
          self:draw_tick()
        end
        local done = clock()
        self._probe_start = self._probe_start or now
        self._probe_end = done
        local world_ms, draw_ms = (after_world - now) * 1000, (done - after_world) * 1000
        if stall_log_path and (gap_out > gap_threshold_ms or world_ms > stall_threshold_ms or draw_ms > stall_threshold_ms) then
          local pf = io.open(stall_log_path, "a")
          if pf then
            local p = self.player and self:player()
            pf:write(string.format("%s t=%.1fs frame=%d outside=%.0fms world=%.0fms draw=%.0fms lua=%.0fKB clip=%s\n",
              os.date("%H:%M:%S"), now - self._probe_start, frame_count, gap_out, world_ms, draw_ms,
              collectgarbage("count"), tostring(p and (p.override_clip or p.active_clip))))
            pf:close()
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

if pyro and type(pyro.command) == "function" then
  pyro.command("adm:dummy", function()
    M.launch_dummy()
  end, "ADM: Play adm-dummy-quest")
end

return M
