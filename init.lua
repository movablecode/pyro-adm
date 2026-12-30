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
local world = require("modules.world")
local actor_mod = require("modules.actor")
local hotspot = require("modules.hotspot")
local dialog_mod = require("modules.dialog")
local actions = require("modules.actions")
local save = require("modules.save")
local renderer_mod = require("modules.renderer")

local M = {
  VERSION = "0.3.0",
  SELF_DIR = SELF_DIR,
  modules = {
    debug_output = debug_output,
    loop = loop_mod,
    world = world,
    actor = actor_mod,
    hotspot = hotspot,
    dialog = dialog_mod,
    actions = actions,
    save = save,
    renderer = renderer_mod,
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
    loop = loop_mod.new({ dt_clamp = opts.dt_clamp or 0.05 }),
    renderer = renderer_mod.new({ show_debug = opts.show_debug }),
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
    presenter = {},       -- game-registered callbacks: { say, clear_say, choice, cursor, inventory, sound }
    presenter_draw = nil, -- optional game-side overlay draw hook (ADM never draws dialog itself)
    pending_clicks = {},
  }
  inst.dialog = dialog_mod.new(inst)
  inst.dialogue = inst.dialog -- alias matching spec (`adm.dialogue.advance()`)

  function inst:set_presenter(p)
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
              if type(copy.path) == "string" and not copy.path:match("^/") then
                copy.path = self.pack_dir .. "/" .. copy.path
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
    self.loop:set_transitioning(false)
    self.dbg:info("[adm] entered room: " .. tostring(room.id))
    return true
  end

  function inst:player()
    return self.actors[self.player_id]
  end

  function inst:dispatch_click(x, y, verb_override)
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
      return true, verb:lower() .. ":" .. hs.id
    end

    return false, "unhandled"
  end

  function inst:on_mouse(x, y, button, pressed)
    if not pressed then return end
    local v = (button == "right") and "USE" or nil
    self.pending_clicks[#self.pending_clicks + 1] = { x = x, y = y, verb = v }
  end

  function inst:on_key(key, _mods, pressed)
    if not pressed then return end
    local k = tostring(key or ""):lower()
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

  function inst:update(dt, do_render)
    return self.loop:step(dt, do_render)
  end

  function inst:render()
    self.renderer:draw(self)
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
  end)

  inst.loop:set_handler("walkActors", function(dt)
    for _, a in pairs(inst.actors) do
      a.queue:update(dt, inst)
      a:update_anim(dt)
    end
  end)

  inst.loop:set_handler("render", function()
    inst:render()
  end)

  function inst:run(game_opts)
    game_opts = game_opts or {}
    local title = game_opts.title or (self.pack and self.pack.title) or "ADM Game"
    self.dbg.title = game_opts.debug_output_title or ("Debug Output: " .. title)
    self.dbg:open()
    self.dbg:info("[adm] starting " .. title)
    if not (pyro and pyro.game and pyro.game.start) then
      return false, "pyro.game API unavailable"
    end
    return pyro.game.start({
      title = title,
      w = (self.room and self.room.width) or 1280,
      h = (self.room and self.room.height) or 720,
      scale = game_opts.scale or 1,
      fps = game_opts.fps or 60,
      backend = game_opts.backend or "gpu",
      on_frame = function(dt)
        self:update(dt, true)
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
  -- Game-side presenter for adm-dummy-quest (ADM core does NOT draw dialog itself).
  local active_say = nil
  inst:set_presenter({
    say = function(speaker, text, say_opts)
      active_say = {
        speaker = speaker,
        speaker_name = (say_opts and say_opts.speaker_name) or tostring(speaker),
        text = text,
        style = (say_opts and say_opts.style) or "bubble",
        speaker_pos = say_opts and say_opts.speaker_pos,
      }
      inst.dbg:info(string.format("[dummy-presenter:%s] %s: %s", active_say.style, active_say.speaker_name, text))
    end,
    clear_say = function()
      active_say = nil
    end,
  })
  inst.presenter_draw = function(g, W, H)
    if not active_say then return end
    local box_y = H - 124
    g.fill(40, box_y, W - 80, 100, "#101320")
    g.rect(40, box_y, W - 80, 100, "#E9C46A")
    g.text(60, box_y + 16, active_say.speaker_name, "#E9C46A", { scale = 2 })
    g.text(60, box_y + 52, active_say.text, "#FFFFFF", { scale = 2 })
    g.text(W - 220, box_y + 76, "[CLICK / SPACE]", "#90A4AE", { scale = 1 })
  end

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
