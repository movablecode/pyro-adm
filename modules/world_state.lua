-- modules/world_state.lua — Generic ADM world-level character state registry.
--
-- Responsibilities:
--   1. Single source of truth for every character: current room, position (x, y),
--      facing (dir), state, activity, visibility, and active door-to-door travel.
--   2. room.spawns / npcs are INITIAL placement only, applied once per new game.
--   3. A character exists in exactly one room (or is travelling / off_stage).
--   4. world_tick advances characters in non-shown rooms using cheap abstract simulation
--      (timers, optional room changes through declared doors, travel timers). No drawing,
--      no sprite loading, no animation work for off-screen characters.
--   5. Moving between rooms goes through declared room.exits doors:
--        - leaving visible room: walks to exit door, then disappears into transit
--        - arriving visible room: appears at destination door, then walks in
--        - never pops into the middle of a room
--   6. Autonomy POIs are scoped to the character's current room. Room changes via
--      autonomy are opt-in in data (default: stays unless a script moves it).

local world = require("modules.world")

local M = {}

M.DEFAULT_TRAVEL_TIME_S = 1.5
M.DEFAULT_OFFSCREEN_SPEED = 115
M.DEFAULT_OFFSCREEN_ROAM_MIN_S = 35
M.DEFAULT_OFFSCREEN_ROAM_MAX_S = 65
M.MAX_LOG = 200

local function shallow_copy(src)
  local out = {}
  if type(src) ~= "table" then return out end
  for k, v in pairs(src) do
    if type(v) == "table" then
      out[k] = shallow_copy(v)
    elseif type(v) == "string" or type(v) == "number" or type(v) == "boolean" then
      out[k] = v
    end
  end
  return out
end

local function extract_xy(pt)
  if type(pt) ~= "table" then return nil, nil end
  local x = tonumber(pt.x or pt[1])
  local y = tonumber(pt.y or pt[2])
  return x, y
end

local function rect_center(rect)
  if type(rect) ~= "table" then return nil, nil end
  if rect.x ~= nil then
    return (tonumber(rect.x) or 0) + (tonumber(rect.w) or 0) * 0.5,
           (tonumber(rect.y) or 0) + (tonumber(rect.h) or 0) * 0.5
  end
  local x1 = tonumber(rect[1]) or 0
  local y1 = tonumber(rect[2]) or 0
  local x2 = tonumber(rect[3]) or x1
  local y2 = tonumber(rect[4]) or y1
  return (x1 + x2) * 0.5, (y1 + y2) * 0.5
end

local function exit_stand_pos(ex, room)
  if type(ex) ~= "table" then return nil, nil end
  local x, y = extract_xy(ex.stand)
  if not x or not y then
    x, y = rect_center(ex.rect)
  end
  if x and y and room then
    x, y = world.clamp_to_walkable(x, y, room)
  end
  return x, y
end

local function find_exit(room, exit_id_or_hotspot)
  if not room or type(room.exits) ~= "table" or not exit_id_or_hotspot then return nil end
  for _, ex in ipairs(room.exits) do
    if ex.id == exit_id_or_hotspot or ex.hotspot == exit_id_or_hotspot then
      return ex
    end
  end
  return nil
end

local function find_exit_to(room, target_room_id)
  if not room or type(room.exits) ~= "table" or not target_room_id then return nil end
  for _, ex in ipairs(room.exits) do
    if ex.to == target_room_id then
      return ex
    end
  end
  return nil
end

--- Resolve departure and arrival door positions between two rooms using declared room.exits.
function M.find_door_between(rooms, from_room_id, to_room_id, opts)
  opts = opts or {}
  local from_room = from_room_id and rooms and rooms[from_room_id] or nil
  local to_room = to_room_id and rooms and rooms[to_room_id] or nil

  local out_ex = nil
  if from_room then
    if opts.from_door or opts.door then
      out_ex = find_exit(from_room, opts.from_door or opts.door)
    end
    if not out_ex and to_room_id then
      out_ex = find_exit_to(from_room, to_room_id)
    end
  end

  local in_ex = nil
  if to_room then
    if opts.to_door then
      in_ex = find_exit(to_room, opts.to_door)
    elseif opts.door and not out_ex then
      in_ex = find_exit(to_room, opts.door)
    end
    if not in_ex and from_room_id then
      in_ex = find_exit_to(to_room, from_room_id)
    end
    if not in_ex and type(to_room.exits) == "table" and #to_room.exits > 0 then
      in_ex = to_room.exits[1]
    end
  end

  local depart_x, depart_y = exit_stand_pos(out_ex, from_room)
  local entry_x, entry_y = nil, nil
  local entry_dir = nil

  -- Prefer the destination room's return door stand (exact door threshold) if present,
  -- otherwise fall back to the outgoing exit's declared entry point.
  if in_ex then
    entry_x, entry_y = exit_stand_pos(in_ex, to_room)
  end
  if (not entry_x or not entry_y) and out_ex and out_ex.entry then
    entry_x, entry_y = extract_xy(out_ex.entry)
    if entry_x and entry_y and to_room then
      entry_x, entry_y = world.clamp_to_walkable(entry_x, entry_y, to_room)
    end
  end
  if out_ex and out_ex.entry_dir then
    entry_dir = out_ex.entry_dir
  elseif in_ex and in_ex.entry_dir then
    entry_dir = in_ex.entry_dir
  end

  return {
    out_exit = out_ex,
    in_exit = in_ex,
    depart_id = out_ex and (out_ex.hotspot or out_ex.id) or nil,
    arrive_id = in_ex and (in_ex.hotspot or in_ex.id) or nil,
    depart_pos = (depart_x and depart_y) and { x = depart_x, y = depart_y } or nil,
    entry_pos = (entry_x and entry_y) and { x = entry_x, y = entry_y } or nil,
    entry_dir = entry_dir,
  }
end

local function make_dist(ax, ay, bx, by)
  local dx, dy = bx - ax, by - ay
  return math.sqrt(dx * dx + dy * dy)
end

local function pick_dir_between(ax, ay, bx, by, fallback)
  local dx, dy = bx - ax, by - ay
  if math.abs(dx) < 1e-3 and math.abs(dy) < 1e-3 then return fallback or "front_left" end
  if dx >= 0 then
    return (dy < 0) and "back_right" or "front_right"
  end
  return (dy < 0) and "back_left" or "front_left"
end

function M.new(opts)
  opts = opts or {}
  local ws = {
    initialized = false,
    characters = {},   -- actor_id -> world record
    clock = 0,
    events = {},       -- diagnostic log
    rng = opts.rng,
  }

  local function rand()
    if ws.rng then return ws.rng() end
    return math.random()
  end

  local function log_event(ev)
    ev.t = ws.clock
    ws.events[#ws.events + 1] = ev
    if #ws.events > M.MAX_LOG then
      table.remove(ws.events, 1)
    end
  end

  function ws:get(id)
    return self.characters[id]
  end

  function ws:all_characters()
    return self.characters
  end

  function ws:characters_in_room(room_id)
    local out = {}
    for id, c in pairs(self.characters) do
      if c.room == room_id and not c.off_stage then
        out[#out + 1] = c
      end
    end
    table.sort(out, function(a, b) return tostring(a.id) < tostring(b.id) end)
    return out
  end

  function ws:register_character(id, def)
    if not id or type(def) ~= "table" then return nil end
    local rec = {
      id = id,
      room = def.room,
      home_room = def.home_room or def.room,
      x = tonumber(def.x) or 0,
      y = tonumber(def.y) or 0,
      dir = def.dir or "front_left",
      state = def.state or "idle",
      activity = def.off_stage and "off_stage" or (def.activity or "idle"),
      visible = (def.visible ~= false),
      off_stage = (def.off_stage == true),
      travel = nil,
      autonomy = def.autonomy or "wallpaper",
      autonomy_opts = type(def.autonomy_opts) == "table" and def.autonomy_opts or nil,
      points_of_interest = type(def.points_of_interest) == "table" and def.points_of_interest or nil,
      room_change = type(def.room_change) == "table" and def.room_change or nil,
      speed = tonumber(def.speed) or M.DEFAULT_OFFSCREEN_SPEED,
      roam_timer = nil,
      dwell_timer = 0,
      room_change_timer = nil,
    }
    if rec.autonomy_opts and type(rec.autonomy_opts.room_change) == "table" and not rec.room_change then
      rec.room_change = rec.autonomy_opts.room_change
    end
    if rec.autonomy == "free" then
      local rmin = (rec.autonomy_opts and tonumber(rec.autonomy_opts.roam_min_s)) or M.DEFAULT_OFFSCREEN_ROAM_MIN_S
      local rmax = (rec.autonomy_opts and tonumber(rec.autonomy_opts.roam_max_s)) or M.DEFAULT_OFFSCREEN_ROAM_MAX_S
      rec.roam_timer = rmin + rand() * math.max(0, rmax - rmin)
    end
    if rec.room_change and rec.room_change.enabled == true then
      local cmin = tonumber(rec.room_change.min_s or rec.room_change.interval_s) or 180
      local cmax = tonumber(rec.room_change.max_s or rec.room_change.interval_s) or cmin
      rec.room_change_timer = cmin + rand() * math.max(0, cmax - cmin)
    end
    self.characters[id] = rec
    return rec
  end

  --- Apply initial placement from rooms' `spawns` ONCE per new game.
  function ws:init_from_rooms(rooms, actor_defs, start_room_id, player_id, force)
    if self.initialized and not force then
      return false
    end
    self.characters = {}
    self.events = {}
    self.clock = 0

    -- Deterministic room order: start_room first, then sorted remaining room IDs.
    local order = {}
    local seen = {}
    if start_room_id and rooms and rooms[start_room_id] then
      order[#order + 1] = start_room_id
      seen[start_room_id] = true
    end
    local rest = {}
    for rid in pairs(rooms or {}) do
      if not seen[rid] then rest[#rest + 1] = rid end
    end
    table.sort(rest)
    for _, rid in ipairs(rest) do order[#order + 1] = rid end

    for _, rid in ipairs(order) do
      local room = rooms[rid]
      for _, sp in ipairs((room and room.spawns) or {}) do
        local sid = sp and sp.id
        if sid and not self.characters[sid] then
          -- Player only starts in start_room (never duplicate from another room's spawns)
          if sid == player_id and start_room_id and rid ~= start_room_id then
            -- skip secondary room player spawn during init
          else
            local base = (actor_defs and actor_defs[sid]) or {}
            self:register_character(sid, {
              room = rid,
              home_room = rid,
              x = sp.x or base.x or 0,
              y = sp.y or base.y or 0,
              dir = sp.dir or base.dir or "front_left",
              state = "idle",
              activity = "idle",
              visible = (sp.visible ~= false and base.visible ~= false),
              autonomy = base.autonomy or "wallpaper",
              autonomy_opts = base.autonomy_opts,
              points_of_interest = base.points_of_interest,
              room_change = base.room_change,
              speed = base.speed,
            })
          end
        end
      end
    end

    self.initialized = true
    log_event({ kind = "init", start_room = start_room_id })
    return true
  end

  --- Sync live actor instances in the currently shown room back into the registry.
  function ws:sync_from_actors(inst)
    if not inst or not inst.actors then return end
    local cur_room_id = inst.room and inst.room.id or nil
    for id, act in pairs(inst.actors) do
      local c = self.characters[id]
      if not c then
        c = self:register_character(id, {
          room = cur_room_id,
          x = act.x,
          y = act.y,
          dir = act.dir,
          state = act.state,
          visible = act.visible,
          autonomy = act.autonomy,
          autonomy_opts = act.autonomy_opts,
          points_of_interest = act.points_of_interest,
          speed = act.speed,
        })
      else
        -- Do not overwrite room if character is mid-transit (leaving_room stays in cur_room until door reached)
        if c.travel and c.travel.phase == "in_transit" then
          -- keep c.room == nil
        elseif not c.off_stage and cur_room_id then
          c.room = cur_room_id
        end
        c.x = act.x
        c.y = act.y
        c.dir = act.dir or c.dir
        c.state = act.state or c.state
        if act.visible ~= nil then c.visible = act.visible end
        if act.autonomy ~= nil then c.autonomy = act.autonomy end
        if act.autonomy_opts ~= nil then c.autonomy_opts = act.autonomy_opts end
        if act.points_of_interest ~= nil then c.points_of_interest = act.points_of_interest end
      end
    end
  end

  --- Start moving a character to `to_room` through declared doors (or within the same room).
  function ws:move_character(inst, actor_id, opts)
    opts = opts or {}
    if not inst or not actor_id then return false, "invalid_args" end
    local to_room_id = opts.to_room or opts.room
    local cur_room_id = inst.room and inst.room.id or nil
    local c = self.characters[actor_id]
    if not c then
      local base = inst.actor_defs and inst.actor_defs[actor_id]
      if not base then return false, "unknown_actor:" .. tostring(actor_id) end
      local start_room = opts.from_room or to_room_id or cur_room_id
      c = self:register_character(actor_id, {
        room = start_room,
        home_room = start_room,
        x = tonumber(opts.x) or base.x or 0,
        y = tonumber(opts.y) or base.y or 0,
        dir = opts.dir or base.dir or "front_left",
        state = "idle",
        visible = (opts.visible ~= false),
        autonomy = base.autonomy or "wallpaper",
        autonomy_opts = base.autonomy_opts,
        points_of_interest = base.points_of_interest,
        room_change = base.room_change,
        speed = base.speed,
      })
    end

    if not to_room_id then
      to_room_id = c.room or cur_room_id
    end
    if not to_room_id or not (inst.rooms and inst.rooms[to_room_id]) then
      return false, "unknown_room:" .. tostring(to_room_id)
    end

    local dest_room = inst.rooms[to_room_id]
    local dx, dy = extract_xy(opts.walk_to or opts.dest or opts.to or opts.at)
    local dest_face = opts.face or opts.dir or c.dir
    if opts.flag and type(inst.set_flag) == "function" then
      inst:set_flag(opts.flag, true)
    end

    -- Already in target room: guard against reset/duplicate when script says if_absent / if_already_in_room.
    if c.room == to_room_id and not c.travel and not c.off_stage then
      if opts.if_absent or opts.if_already_in_room or opts.if_not_in_room then
        return true, c
      end
      if dx and dy then
        dx, dy = world.clamp_to_walkable(dx, dy, dest_room)
        if to_room_id == cur_room_id and inst.actors and inst.actors[actor_id] and inst._queue_character_walk then
          c.activity = "walking"
          inst:_queue_character_walk(actor_id, dx, dy, dest_face)
        else
          c.x, c.y = dx, dy
          c.dir = dest_face or c.dir
          c.activity = "idle"
        end
      elseif dest_face then
        c.dir = dest_face
        if to_room_id == cur_room_id and inst.actors and inst.actors[actor_id] then
          inst.actors[actor_id]:set_state("idle", dest_face)
        end
      end
      return true, c
    end

    -- Cross-room move: resolve doors between current room and destination room.
    local from_room_id = c.room
    if not from_room_id and c.travel then
      from_room_id = c.travel.from_room
    end
    local doors = M.find_door_between(inst.rooms, from_room_id, to_room_id, opts)
    local entry_pos = doors.entry_pos
    local entry_dir = doors.entry_dir or dest_face or "front_right"
    if not entry_pos then
      -- Fallback to destination room spawn ONLY if room has zero exits declared.
      local rx, ry = 0, 0
      if dest_room.walk_area and #dest_room.walk_area > 0 then
        rx, ry = dest_room.walk_area[1][1], dest_room.walk_area[1][2]
      end
      entry_pos = { x = rx, y = ry }
    end
    if not dx or not dy then
      dx, dy = entry_pos.x, entry_pos.y
    else
      dx, dy = world.clamp_to_walkable(dx, dy, dest_room)
    end
    local travel_time = tonumber(opts.travel_time)
    if travel_time == nil then
      travel_time = opts.immediate and 0 or M.DEFAULT_TRAVEL_TIME_S
    end
    if travel_time < 0 then travel_time = 0 end

    local travel = {
      from_room = from_room_id,
      to_room = to_room_id,
      depart_door = doors.depart_id,
      arrive_door = doors.arrive_id,
      depart_pos = doors.depart_pos,
      entry_pos = { x = entry_pos.x, y = entry_pos.y },
      entry_dir = entry_dir,
      dest_pos = { x = dx, y = dy },
      dest_face = dest_face,
      elapsed = 0,
      duration = travel_time,
      phase = "in_transit",
      leave_duration = 0,
    }
    c.off_stage = false
    c.visible = (opts.visible ~= false)
    c.travel = travel

    -- Case A: leaving the currently visible room -> walk to the exit door, then disappear.
    if from_room_id and from_room_id == cur_room_id and inst.actors and inst.actors[actor_id] and doors.depart_pos and not opts.immediate then
      travel.phase = "leaving_room"
      c.activity = "walking"
      log_event({ kind = "move_leave_start", actor = actor_id, from = from_room_id, to = to_room_id, door = doors.depart_id })
      if inst._queue_character_exit then
        inst:_queue_character_exit(actor_id, doors.depart_pos.x, doors.depart_pos.y, function()
          self:complete_door_exit(inst, actor_id)
        end)
      else
        self:complete_door_exit(inst, actor_id)
      end
      return true, c
    end

    -- Case B: arriving immediately into the currently visible room -> appear at the door and walk in.
    if to_room_id == cur_room_id and (travel_time <= 0 or opts.immediate) then
      log_event({ kind = "move_arrive_door", actor = actor_id, from = from_room_id, to = to_room_id, door = doors.arrive_id })
      self:complete_door_arrival(inst, actor_id, true)
      return true, c
    end

    -- Case C: off-screen departure (abstract leave timer -> transit timer -> arrival).
    local from_room = from_room_id and inst.rooms[from_room_id] or nil
    if from_room and doors.depart_pos and travel_time > 0 then
      local dist = make_dist(c.x, c.y, doors.depart_pos.x, doors.depart_pos.y)
      local spd = math.max(30, c.speed or M.DEFAULT_OFFSCREEN_SPEED)
      travel.leave_duration = opts.leave_time ~= nil and (tonumber(opts.leave_time) or 0) or (dist / spd)
      if travel.leave_duration > 0 then
        travel.phase = "leaving_room"
        c.activity = "walking"
        log_event({ kind = "move_offscreen_leave", actor = actor_id, from = from_room_id, to = to_room_id, door = doors.depart_id, leave_s = travel.leave_duration })
        return true, c
      end
    end

    -- Direct transit (if travel_time == 0 and off-screen, arrive right away).
    c.room = nil
    c.activity = "travelling"
    if inst.actors and inst.actors[actor_id] then
      inst.actors[actor_id] = nil
    end
    if travel_time <= 0 then
      self:complete_door_arrival(inst, actor_id, to_room_id == cur_room_id)
    else
      log_event({ kind = "move_transit", actor = actor_id, from = from_room_id, to = to_room_id, duration = travel_time })
    end
    return true, c
  end

  --- Called when a character reaches the exit door and disappears from `from_room`.
  function ws:complete_door_exit(inst, actor_id)
    local c = self.characters[actor_id]
    if not c or not c.travel then return false end
    local tr = c.travel
    local from_room = tr.from_room
    c.room = nil
    c.activity = "travelling"
    tr.phase = "in_transit"
    tr.elapsed = 0
    if inst and inst.actors and inst.actors[actor_id] and inst.room and inst.room.id == from_room then
      inst.actors[actor_id] = nil
    end
    log_event({ kind = "door_exit", actor = actor_id, from = from_room, to = tr.to_room, door = tr.depart_door })
    if tr.duration <= 0 then
      return self:complete_door_arrival(inst, actor_id, inst and inst.room and inst.room.id == tr.to_room)
    end
    return true
  end

  --- Called when transit completes and character enters `to_room` at its destination door.
  function ws:complete_door_arrival(inst, actor_id, is_visible)
    local c = self.characters[actor_id]
    if not c or not c.travel then return false end
    local tr = c.travel
    local to_room = tr.to_room
    local entry = tr.entry_pos or tr.dest_pos
    local dest = tr.dest_pos or entry
    local entry_dir = tr.entry_dir or pick_dir_between(entry.x, entry.y, dest.x, dest.y, c.dir)
    local dest_face = tr.dest_face or entry_dir

    c.room = to_room
    c.x = entry.x
    c.y = entry.y
    c.dir = entry_dir
    c.state = "idle"
    c.off_stage = false

    local cur_room_id = inst and inst.room and inst.room.id or nil
    local visible_now = (is_visible ~= false) and (cur_room_id == to_room)

    if visible_now and inst and type(inst._materialize_character) == "function" then
      c.travel = nil
      c.activity = "walking"
      local act = inst:_materialize_character(c)
      if act and (math.abs(dest.x - entry.x) > 2 or math.abs(dest.y - entry.y) > 2) and inst._queue_character_walk then
        inst:_queue_character_walk(actor_id, dest.x, dest.y, dest_face, function()
          if self.characters[actor_id] then
            self.characters[actor_id].activity = "idle"
          end
        end)
      else
        c.x, c.y = dest.x, dest.y
        c.dir = dest_face
        c.activity = "idle"
        if act then act:set_state("idle", dest_face) end
      end
      log_event({ kind = "door_arrive_visible", actor = actor_id, room = to_room, door = tr.arrive_door, entry_x = entry.x, entry_y = entry.y, dest_x = dest.x, dest_y = dest.y })
    else
      -- Off-screen arrival: settle directly at destination inside the target room.
      c.travel = nil
      c.x = dest.x
      c.y = dest.y
      c.dir = dest_face
      c.activity = "idle"
      log_event({ kind = "door_arrive_offscreen", actor = actor_id, room = to_room, door = tr.arrive_door, x = dest.x, y = dest.y })
    end
    return true
  end

  --- Advance abstract world simulation for characters in non-shown rooms (world tick only!).
  function ws:update(dt, inst)
    local d = tonumber(dt) or 0
    if d <= 0 then return end
    self.clock = self.clock + d
    local cur_room_id = inst and inst.room and inst.room.id or nil
    local player_id = inst and inst.player_id or nil

    -- 1. Keep live actors in the currently shown room synced to the registry.
    self:sync_from_actors(inst)

    -- 2. Advance abstract state ONLY for characters not currently live in cur_room_id.
    for id, c in pairs(self.characters) do
      if id ~= player_id and not c.off_stage then
        local live_here = (c.room == cur_room_id) and (not c.travel or c.travel.phase ~= "in_transit")
        if not live_here then
          if c.travel then
            local tr = c.travel
            if tr.phase == "leaving_room" then
              tr.elapsed = tr.elapsed + d
              if tr.elapsed >= (tr.leave_duration or 0) then
                self:complete_door_exit(inst, id)
              end
            elseif tr.phase == "in_transit" then
              tr.elapsed = tr.elapsed + d
              if tr.elapsed >= (tr.duration or 0) then
                self:complete_door_arrival(inst, id, tr.to_room == cur_room_id)
              end
            end
          elseif c.room and c.autonomy == "free" then
            -- Optional data-declared room change (default: stays in current room).
            local rc = c.room_change
            if rc and rc.enabled == true and type(rc.targets) == "table" and #rc.targets > 0 then
              c.room_change_timer = (c.room_change_timer or 180) - d
              if c.room_change_timer <= 0 then
                local cmin = tonumber(rc.min_s or rc.interval_s) or 180
                local cmax = tonumber(rc.max_s or rc.interval_s) or cmin
                c.room_change_timer = cmin + rand() * math.max(0, cmax - cmin)
                local chance = tonumber(rc.chance) or 1.0
                if rand() <= chance then
                  local options = {}
                  for _, t in ipairs(rc.targets) do
                    local tr = (type(t) == "table") and t.room or t
                    if tr and tr ~= c.room and inst.rooms and inst.rooms[tr] then
                      options[#options + 1] = t
                    end
                  end
                  if #options > 0 then
                    local idx = 1 + math.floor(rand() * #options)
                    if idx > #options then idx = #options end
                    local pick = options[idx]
                    local target_room = (type(pick) == "table") and pick.room or pick
                    local at = (type(pick) == "table") and pick.at or nil
                    local face = (type(pick) == "table") and pick.face or nil
                    self:move_character(inst, id, {
                      to_room = target_room,
                      at = at,
                      face = face,
                      travel_time = (type(pick) == "table" and pick.travel_time) or rc.travel_time or M.DEFAULT_TRAVEL_TIME_S,
                    })
                  end
                end
              end
            end

            -- Abstract roaming within the character's current off-screen room.
            if not c.travel and c.points_of_interest and #c.points_of_interest > 0 then
              c.roam_timer = (c.roam_timer or M.DEFAULT_OFFSCREEN_ROAM_MIN_S) - d
              if c.roam_timer <= 0 then
                local rmin = (c.autonomy_opts and tonumber(c.autonomy_opts.roam_min_s)) or M.DEFAULT_OFFSCREEN_ROAM_MIN_S
                local rmax = (c.autonomy_opts and tonumber(c.autonomy_opts.roam_max_s)) or M.DEFAULT_OFFSCREEN_ROAM_MAX_S
                c.roam_timer = rmin + rand() * math.max(0, rmax - rmin)
                local local_pois = {}
                for _, poi in ipairs(c.points_of_interest) do
                  if type(poi) == "table" and (not poi.room or poi.room == c.room) then
                    local_pois[#local_pois + 1] = poi
                  end
                end
                if #local_pois > 0 then
                  local idx = 1 + math.floor(rand() * #local_pois)
                  if idx > #local_pois then idx = #local_pois end
                  local poi = local_pois[idx]
                  local px, py = extract_xy(poi.stand)
                  if px and py then
                    local rm = inst.rooms and inst.rooms[c.room]
                    if rm then px, py = world.clamp_to_walkable(px, py, rm) end
                    c.x, c.y = px, py
                    if poi.facing then c.dir = poi.facing end
                    c.activity = "dwelling"
                  end
                end
              end
            end
          end
        end
      end
    end
  end

  --- Pure-data snapshot for save/load.
  function ws:export_state()
    local chars = {}
    for id, c in pairs(self.characters) do
      chars[id] = {
        id = c.id,
        room = c.room,
        home_room = c.home_room,
        x = c.x,
        y = c.y,
        dir = c.dir,
        state = c.state,
        activity = c.activity,
        visible = c.visible,
        off_stage = c.off_stage,
        travel = c.travel and shallow_copy(c.travel) or nil,
        roam_timer = c.roam_timer,
        room_change_timer = c.room_change_timer,
      }
    end
    return {
      initialized = self.initialized,
      clock = self.clock,
      characters = chars,
    }
  end

  --- Restore pure-data snapshot from save/load.
  function ws:import_state(data)
    if type(data) ~= "table" or type(data.characters) ~= "table" then return false end
    self.initialized = (data.initialized ~= false)
    self.clock = tonumber(data.clock) or 0
    for id, st in pairs(data.characters) do
      local c = self.characters[id]
      if not c then
        c = self:register_character(id, st)
      else
        c.room = st.room
        c.home_room = st.home_room or c.home_room
        c.x = tonumber(st.x) or c.x
        c.y = tonumber(st.y) or c.y
        c.dir = st.dir or c.dir
        c.state = st.state or c.state
        c.activity = st.activity or c.activity
        c.visible = (st.visible ~= false)
        c.off_stage = (st.off_stage == true)
        c.travel = st.travel and shallow_copy(st.travel) or nil
        c.roam_timer = st.roam_timer
        c.room_change_timer = st.room_change_timer
      end
    end
    return true
  end

  return ws
end

return M
