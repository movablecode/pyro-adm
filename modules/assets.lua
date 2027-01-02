-- plugins/local/adm/modules/assets.lua
-- Generic asset preloading, manifest/place/interact application, and hot reload
-- for an ADM game instance. Contains ZERO game-specific values.

local world = require("modules.world")
local game_loader = require("modules.game_loader")
local game_settings_mod = require("modules.game_settings")
local motion_mod = require("modules.motion")

local M = {
  RELOAD_INTERVAL = 1.0,
}

local function resolve_rel_to(base, p)
  if type(p) ~= "string" or p == "" then return nil end
  if p:match("^/") or p:match("^%a:") then return p end
  if base and base ~= "" then return base .. "/" .. p end
  return p
end
M.resolve_rel_to = resolve_rel_to

--- Attach preload, apply_*, and hot-reload methods to an ADM game instance.
--- Explicit opts:
---   adm                 (table, required) ADM root module
---   json                (table, required) JSON codec with .decode
---   plugin_dir          (string, required) base directory for relative assets
---   build_room_parts    (function, required) fn(idata, base_obstacles, room_id, room_place)
---   player_motion_roles (table, optional) player character motion role mapping
---   standing_idle_key   (string, optional) manifest key for standing idle
function M.attach(inst, opts)
  opts = opts or {}
  local adm = opts.adm
  local json = opts.json
  local plugin_dir = opts.plugin_dir
  local build_room_parts = opts.build_room_parts
  local player_motion_roles = opts.player_motion_roles or {}
  local characters_actors = opts.characters_actors or {}
  local standing_idle_key = opts.standing_idle_key or "idle_front_left_1"
  local read_text = game_loader.read_text
  local load_manifest_text = game_loader.load_manifest_text

  function inst:preload_motion(clip_id)
    if not (self.renderer and self.renderer.preload and pyro and pyro.game and pyro.game.load_sprite) then
      return 0
    end
    local pl = self:player()
    local m = pl and pl.motions and pl.motions[clip_id]
    if not m then return 0 end
    local count = 0
    if m.apng and self.renderer.preload_anim and pyro and pyro.game and pyro.game.load_anim then
      if self.renderer:preload_anim(m.apng) then count = count + 1 end
    elseif type(m.frame_paths) == "table" then
      for _, fp in ipairs(m.frame_paths) do
        if self.renderer:preload(fp) then count = count + 1 end
      end
    elseif m.path then
      if self.renderer:preload(m.path) then count = count + 1 end
    end
    if self.rare_idle_cfg and clip_id == self.rare_idle_cfg.clip then
      self.rare_idle_loaded = (count > 0)
      self.rare_idle_load_count = (self.rare_idle_load_count or 0) + count
    end
    if self.rare_idle_cfg and self.rare_idle_cfg.clip and clip_id ~= self.rare_idle_cfg.clip and not self.rare_idle_loaded then
      count = count + self:preload_motion(self.rare_idle_cfg.clip)
    end
    return count
  end

  function inst:preload_sprites()
    if not (self.renderer and self.renderer.preload and pyro and pyro.game and pyro.game.load_sprite) then
      return 0
    end
    local count = 0
    if self.room and self.room.bg then
      if self.renderer:preload(self.room.bg) then count = count + 1 end
    end
    count = count + self:preload_doors(self.renderer)
    local pl = self:player()
    if pl and type(pl.motions) == "table" then
      for _, m in pairs(pl.motions) do
        if not m.lazy_load then
          if m.apng and self.renderer.preload_anim and pyro and pyro.game and pyro.game.load_anim then
            if self.renderer:preload_anim(m.apng) then count = count + 1 end
          elseif type(m.frame_paths) == "table" then
            for _, fp in ipairs(m.frame_paths) do
              if self.renderer:preload(fp) then count = count + 1 end
            end
          elseif m.path then
            if self.renderer:preload(m.path) then count = count + 1 end
          end
        end
      end
    end
    for aid, act in pairs(self.actors or {}) do
      if aid ~= self.player_id and type(act.motions) == "table" then
        for _, m in pairs(act.motions) do
          if m.apng and self.renderer.preload_anim and pyro and pyro.game and pyro.game.load_anim then
            if self.renderer:preload_anim(m.apng) then count = count + 1 end
          elseif type(m.frame_paths) == "table" then
            for _, fp in ipairs(m.frame_paths) do
              if self.renderer:preload(fp) then count = count + 1 end
            end
          elseif m.path then
            if self.renderer:preload(m.path) then count = count + 1 end
          end
        end
      end
    end
    if self.rare_idle_cfg and self.rare_idle_cfg.clip and not self.rare_idle_loaded then
      count = count + self:preload_motion(self.rare_idle_cfg.clip)
    end
    return count
  end

  function inst:apply_manifest(new_manifest, new_text)
    if self.renderer and self.renderer.clear_sprites then
      self.renderer:clear_sprites()
    end
    self.manifest = new_manifest
    self.walk_speed_cm_s = motion_mod.compute_walk_speed_cm_s(new_manifest)
    self._last_manifest_text = new_text
    local player = self:player()
    local wm = new_manifest.motions and new_manifest.motions.walk_left
    local im = new_manifest.motions and (new_manifest.motions[standing_idle_key] or new_manifest.motions.idle_front_left_1)
    if player then
      player.speed_cm_s = self.walk_speed_cm_s
      if wm and wm.height_cm then
        player.px_per_cm = new_manifest.figure_height_px / wm.height_cm
      end
      if im then
        player.w = im.w
        player.h = im.h
        player.anchor_x = im.anchor_x
        player.anchor_y = im.anchor_y
      end
      player.motions = motion_mod.build_motions_map(new_manifest, plugin_dir, player_motion_roles)
      player.walk_transitions = motion_mod.build_walk_transitions(new_manifest, self.enable_start_stop)
      player.active_clip = nil
      local cid, _, fx = player:resolve_motion(player.state, player.dir)
      player.active_clip = cid
      player.active_flip_x = fx
      local _, errs = motion_mod.validate_walk_directions(player, adm.modules.actor)
      motion_mod.report_walk_errors(self, errs)
    end
    for _, npc in ipairs((self.interact_data and self.interact_data.npcs) or {}) do
      local act = self.actors and self.actors[npc.id]
      if act then
        local npc_char_def = characters_actors[npc.id] or {}
        local npc_motion_roles = (type(npc_char_def.motion_roles) == "table") and npc_char_def.motion_roles or {}
        local standing_key = npc_motion_roles.standing_front_left or "idle_front_left_1"
        local nm = motion_mod.build_npc_motions(npc.id, new_manifest, plugin_dir, npc_motion_roles)
        act.motions = nm
        local npc_ms = new_manifest.characters and new_manifest.characters[npc.id] and new_manifest.characters[npc.id].motions
        local idle_nm = npc_ms and (npc_ms[standing_key] or npc_ms.idle_front_left_1)
        if idle_nm then
          act.w = idle_nm.w
          act.h = idle_nm.h
          act.anchor_x = idle_nm.anchor_x
          act.anchor_y = idle_nm.anchor_y
        end
        act.active_clip = nil
        local cid, _, fx = act:resolve_motion(act.state, act.dir)
        act.active_clip = cid
        act.active_flip_x = fx
      end
    end
    if self.room then
      self.room.scale = motion_mod.make_scale_cfg(self.place, new_manifest)
    end
    self:preload_sprites()
  end

  function inst:apply_interact(new_data, new_text)
    if self.text_db and type(new_data) == "table" then self.text_db:resolve_tree(new_data) end
    self.interact_data = new_data
    self._last_interact_text = new_text
    local hotspots, obstacles, npc_spawns, npc_defs =
      build_room_parts(new_data, (self.place and self.place.blocked_zones) or {}, self.room and self.room.id, self.place)
    if self.room then
      self.room.hotspots = hotspots
      self.room.obstacles = obstacles
      self.room.exits = self:build_room_exits(hotspots)
    end
    local pl = self:player()
    if pl and new_data.colors and new_data.colors[self.player_id] then
      pl.color = new_data.colors[self.player_id]
    end
    local keep = { [self.player_id] = true }
    for _, sp in ipairs(npc_spawns) do
      keep[sp.id] = true
      local existing = self.actors[sp.id]
      local ndef = npc_defs[sp.id]
      if ndef and ndef.motions then
        for _, m in pairs(ndef.motions) do
          if type(m.apng) == "string" and not m.apng:match("^/") and not m.apng:match("^%a:") then
            m.apng = plugin_dir .. "/" .. m.apng
          end
          if type(m.frame_paths) == "table" then
            for i, fp in ipairs(m.frame_paths) do
              if type(fp) == "string" and not fp:match("^/") and not fp:match("^%a:") then
                m.frame_paths[i] = plugin_dir .. "/" .. fp
              end
            end
          end
        end
      end
      if existing then
        existing.name = ndef.name
        existing.x = sp.x
        existing.y = sp.y
        existing.dir = sp.dir
        existing.color = ndef.color
        existing.motions = ndef.motions
      else
        local merged = {}
        for k, v in pairs(ndef) do merged[k] = v end
        merged.x = sp.x
        merged.y = sp.y
        merged.dir = sp.dir
        self.actors[sp.id] = adm.modules.actor.new(merged)
      end
    end
    for aid in pairs(self.actors) do
      if not keep[aid] then
        self.actors[aid] = nil
      end
    end
    if self._puzzle_index then
      adm.modules.puzzle.reapply_loaded(self, self._puzzle_opts)
    elseif self._puzzle_spec then
      self:apply_puzzle(self._puzzle_spec, self._last_puzzle_text, self._puzzle_opts)
    end
  end

  function inst:apply_place(new_place, new_text)
    local prev_bg = self.place and self.place.background
    self.place = new_place
    self.rare_idle_cfg = (type(new_place.rare_idle) == "table") and new_place.rare_idle or nil
    self._last_place_text = new_text
    if self.room then
      self.room.title = new_place.title or self.room.title
      self.room.width = new_place.width or self.room.width
      self.room.height = new_place.height or self.room.height
      if new_place.background and new_place.background ~= prev_bg then
        if self.renderer and self.renderer.clear_sprites then
          self.renderer:clear_sprites()
        end
        self.room.bg = resolve_rel_to(plugin_dir, new_place.background)
      end
      self.room.walk_area = new_place.floor_polygon
      self.room.look_back_cm = new_place.look_back_cm
      local _, obstacles = build_room_parts(self.interact_data or {}, new_place.blocked_zones or {}, self.room and self.room.id, new_place)
      self.room.obstacles = obstacles
      self.room.scale = motion_mod.make_scale_cfg(new_place, self.manifest)
    end
    local player = self:player()
    if player then
      player.shadow = new_place.shadow
      if self.room and self.room.walk_area and #self.room.walk_area >= 3 then
        local cx, cy = world.clamp_to_polygon(player.x, player.y, self.room.walk_area)
        player.x, player.y = cx, cy
      end
    end
  end

  function inst:check_hot_reload()
    local reloaded = false
    local log_tag = "[" .. tostring((self.pack and self.pack.id) or "game") .. "]"
    if self._puzzle_index then
      local ok_sc, changed_files = self:check_puzzle_hot_reload()
      if ok_sc then
        self.dbg:info(log_tag .. " reloaded puzzle script(s): " .. table.concat(changed_files or {}, ", "))
        reloaded = true
      end
    elseif self.puzzle_path then
      local pzt = read_text(self.puzzle_path)
      if pzt and pzt ~= self._last_puzzle_text then
        local ok_pz, spec_or_err = self:load_puzzle(self.puzzle_path, self._puzzle_opts)
        if ok_pz then
          self._last_puzzle_text = pzt
          self.dbg:info(log_tag .. " reloaded puzzle script")
          reloaded = true
        elseif self.dbg then
          self.dbg:warn(log_tag .. " puzzle script reload failed: " .. tostring(spec_or_err))
        end
      end
    end
    local st_text = self.settings_path and read_text(self.settings_path)
    if st_text and st_text ~= self._last_settings_text then
      local prev_s = self.game_settings
      local next_s, warnings, ok_parse = game_settings_mod.load_text(st_text, self.dbg, json.decode)
      self._last_settings_text = st_text
      if ok_parse then
        game_settings_mod.apply(self, next_s, adm.modules)
        self.reload_interval_s = next_s.camera.reload_interval_s
        local changed, restart_needed = game_settings_mod.diff(prev_s, next_s)
        if #changed > 0 and self.dbg then
          self.dbg:info(log_tag .. " reloaded settings (" .. table.concat(changed, ", ") .. ")")
        end
        if #restart_needed > 0 and self.dbg then
          self.dbg:warn(log_tag .. " restart required for: " .. table.concat(restart_needed, ", "))
        end
        reloaded = true
      elseif self.dbg and #warnings == 0 then
        self.dbg:warn(log_tag .. " settings reload failed; keeping defaults")
      end
    end
    local rdata = self.room and self.room.data
    if rdata and rdata.is_primary == false then
      return reloaded
    end
    local mt = self.manifest_path and read_text(self.manifest_path)
    if mt and mt ~= self._last_manifest_text then
      local nm = load_manifest_text(mt)
      if nm and nm.build ~= nil then
        local cur_build = self.manifest and self.manifest.build or -1
        if nm.build ~= cur_build or mt ~= self._last_manifest_text then
          self:apply_manifest(nm, mt)
          self.dbg:info(string.format("%s reloaded manifest build=%s fig_h=%s fps=%s",
            log_tag, tostring(nm.build), tostring(nm.figure_height_px), tostring(nm.fps)))
          reloaded = true
        end
      end
    end
    local pt = self.place_path and read_text(self.place_path)
    if pt and pt ~= self._last_place_text then
      local ok, np = pcall(json.decode, pt)
      if ok and type(np) == "table" then
        self:apply_place(np, pt)
        self.dbg:info(string.format("%s reloaded place (pitch_deg=%s, height_cm=%s, fov_deg=%s)",
          log_tag,
          tostring(np.camera and np.camera.pitch_deg),
          tostring(np.camera and np.camera.height_cm),
          tostring(np.camera and np.camera.fov_deg)))
        reloaded = true
      end
    end
    local it = self.interact_path and read_text(self.interact_path)
    if it and it ~= self._last_interact_text then
      local ok, ni = pcall(json.decode, it)
      if ok and type(ni) == "table" then
        self:apply_interact(ni, it)
        self.dbg:info(log_tag .. " reloaded interact")
        reloaded = true
      end
    end
    return reloaded
  end
end

return M
