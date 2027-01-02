-- modules/character_interact.lua — Generic ADM character-owned interaction registry.
--
-- Click target, RMB pie menu, talk, look, and talk_stand belong to the CHARACTER,
-- not to a specific room's interact.json. They follow the character to any room and
-- position (including after walking, door travel, and idle rotation).
--
-- Topics/lines per room or story state come from game data, with a sensible default
-- so no character is ever silently unclickable or mute.

local state_mod = require("modules.state")
local world = require("modules.world")

local M = {}

local function shallow_copy_array(arr)
  if type(arr) ~= "table" then return nil end
  local out = {}
  for i, v in ipairs(arr) do out[i] = v end
  return out
end

local function clone_talk_node(node)
  if type(node) ~= "table" then return nil end
  local out = {}
  for k, v in pairs(node) do out[k] = v end
  return out
end

function M.new(opts)
  opts = opts or {}
  local ci = {
    defs = {}, -- actor_id -> character interaction record
    default_menu = opts.default_menu or {
      { label = "Look", action = "look" },
      { label = "Talk", action = "talk" },
    },
    default_look_text = opts.default_look_text,
    default_talk_text = opts.default_talk_text,
    default_stand_offset = tonumber(opts.default_stand_offset) or 110,
    after_end_flag = opts.after_end_flag,
    look_labels = {},
  }
  if type(opts.look_labels) == "table" then
    for _, lbl in ipairs(opts.look_labels) do
      if type(lbl) == "string" and lbl ~= "" then
        ci.look_labels[lbl:lower()] = true
      end
    end
  end

  function ci:set_defaults(d)
    if type(d) ~= "table" then return end
    if type(d.default_menu) == "table" and #d.default_menu > 0 then
      self.default_menu = d.default_menu
    end
    if d.default_look_text ~= nil then
      self.default_look_text = d.default_look_text
    end
    if d.default_talk_text ~= nil then
      self.default_talk_text = d.default_talk_text
    end
    if tonumber(d.default_stand_offset) then
      self.default_stand_offset = tonumber(d.default_stand_offset)
    end
    if d.after_end_flag ~= nil then
      self.after_end_flag = d.after_end_flag
    end
    if type(d.look_labels) == "table" then
      for _, lbl in ipairs(d.look_labels) do
        if type(lbl) == "string" and lbl ~= "" then
          self.look_labels[lbl:lower()] = true
        end
      end
    end
  end

  --- Register or merge interaction fields for a character id.
  function ci:register(actor_id, def)
    if not actor_id or type(def) ~= "table" then return nil end
    local rec = self.defs[actor_id]
    if not rec then
      rec = {
        id = actor_id,
        name = actor_id,
        talk = {},
        talk_by_room = {},
        talk_by_state = {},
        room_menus = {},
      }
      self.defs[actor_id] = rec
    end
    if type(def.name) == "string" and def.name ~= "" then
      rec.name = def.name
    end
    if def.color ~= nil then
      rec.color = def.color
    end
    if type(def.menu) == "table" and #def.menu > 0 then
      rec.menu = def.menu
    end
    if type(def.room_menus) == "table" then
      for rid, rmenu in pairs(def.room_menus) do
        if type(rmenu) == "table" and #rmenu > 0 then
          rec.room_menus[rid] = rmenu
        end
      end
    end
    if type(def.look_lines) == "table" and #def.look_lines > 0 then
      rec.look_lines = def.look_lines
    elseif type(def.look_lines) == "string" and def.look_lines ~= "" then
      rec.look_lines = { def.look_lines }
    end
    if def.default_talk ~= nil then
      rec.default_talk = def.default_talk
    end
    if type(def.talk) == "table" then
      for node_id, node in pairs(def.talk) do
        rec.talk[node_id] = node
      end
    end
    if type(def.talk_by_room) == "table" then
      for rid, nodes in pairs(def.talk_by_room) do
        if type(nodes) == "table" then
          rec.talk_by_room[rid] = rec.talk_by_room[rid] or {}
          for node_id, node in pairs(nodes) do
            rec.talk_by_room[rid][node_id] = node
          end
        end
      end
    end
    if type(def.talk_by_state) == "table" then
      for _, entry in ipairs(def.talk_by_state) do
        if type(entry) == "table" then
          rec.talk_by_state[#rec.talk_by_state + 1] = entry
        end
      end
    end
    if tonumber(def.talk_stand_offset) then
      rec.talk_stand_offset = tonumber(def.talk_stand_offset)
    end
    if type(def.talk_stand) == "table" and #def.talk_stand >= 2 then
      rec.talk_stand = { def.talk_stand[1], def.talk_stand[2] }
    end
    if type(def.home_pos) == "table" and #def.home_pos >= 2 then
      rec.home_pos = { def.home_pos[1], def.home_pos[2] }
    end
    if def.home_room ~= nil then
      rec.home_room = def.home_room
    end
    if def.after_end_flag ~= nil then
      rec.after_end_flag = def.after_end_flag
    end
    return rec
  end

  function ci:get(actor_id)
    return self.defs[actor_id]
  end

  local function find_room_npc_entry(inst, actor_id)
    local idata = (inst and inst.interact_data) or (inst and inst.room and inst.room.data and inst.room.data.interact)
    if idata and type(idata.npcs) == "table" then
      for _, npc in ipairs(idata.npcs) do
        if npc.id == actor_id then return npc end
      end
    end
    return nil
  end

  function ci:get_name(actor_id, inst, actor)
    local room_npc = find_room_npc_entry(inst, actor_id)
    if room_npc and type(room_npc.name) == "string" and room_npc.name ~= "" then
      return room_npc.name
    end
    local rec = self.defs[actor_id]
    if rec and type(rec.name) == "string" and rec.name ~= "" then
      return rec.name
    end
    if actor and type(actor.name) == "string" and actor.name ~= "" then
      return actor.name
    end
    return actor_id
  end

  --- Resolve the RMB pie menu items for a character in any room.
  --- Priority: room npc override -> character room_menus[room_id] -> character menu -> default menu.
  function ci:get_menu(actor_id, inst, room_id)
    local rid = room_id or (inst and inst.room and inst.room.id)
    local room_npc = find_room_npc_entry(inst, actor_id)
    if room_npc and type(room_npc.menu) == "table" and #room_npc.menu > 0 then
      return shallow_copy_array(room_npc.menu), "room_npc"
    end
    local rec = self.defs[actor_id]
    if rec then
      if rid and type(rec.room_menus[rid]) == "table" and #rec.room_menus[rid] > 0 then
        return shallow_copy_array(rec.room_menus[rid]), "char_room_menu"
      end
      if type(rec.menu) == "table" and #rec.menu > 0 then
        return shallow_copy_array(rec.menu), "char_menu"
      end
    end
    if type(self.default_menu) == "table" and #self.default_menu > 0 then
      return shallow_copy_array(self.default_menu), "default_menu"
    end
    return nil, "no_menu"
  end

  --- Resolve look lines for a character when "look" is executed.
  function ci:get_look_lines(actor_id, inst)
    local rec = self.defs[actor_id]
    if rec and type(rec.look_lines) == "table" and #rec.look_lines > 0 then
      return shallow_copy_array(rec.look_lines)
    end
    -- Try extracting "say" lines from the character's menu "look" entry
    local menu = self:get_menu(actor_id, inst)
    if type(menu) == "table" then
      for _, it in ipairs(menu) do
        if type(it) == "table" and it.action == "say" and type(it.lines) == "table" and #it.lines > 0 then
          local lbl = tostring(it.label or ""):lower()
          if it.is_look == true or it.kind == "look" or lbl == "look" or self.look_labels[lbl] then
            return shallow_copy_array(it.lines)
          end
        end
      end
    end
    local name = self:get_name(actor_id, inst)
    if type(self.default_look_text) == "string" and self.default_look_text ~= "" then
      return { (self.default_look_text:gsub("{name}", tostring(name))) }
    end
    return { tostring(name) .. "." }
  end

  --- Resolve a talk node for a character in the current room and story state.
  --- Guarantees a non-silent fallback node for "start" (or missing nodes).
  function ci:resolve_talk_node(actor_id, node_id, inst, room_id)
    local rid = room_id or (inst and inst.room and inst.room.id)
    local target_node = node_id or "start"
    local idata = (inst and inst.interact_data) or (inst and inst.room and inst.room.data and inst.room.data.interact)
    local room_talk = idata and idata.talk and idata.talk[actor_id]
    local rec = self.defs[actor_id]

    -- Check post-ending / after_end redirect when starting a fresh talk.
    local after_flag = (rec and rec.after_end_flag) or self.after_end_flag
    if target_node == "start" and after_flag and inst and inst.flags and inst.flags[after_flag] then
      if room_talk and room_talk.after_end then
        return clone_talk_node(room_talk.after_end), "after_end", "room_talk"
      end
      if rec and rid and rec.talk_by_room[rid] and rec.talk_by_room[rid].after_end then
        return clone_talk_node(rec.talk_by_room[rid].after_end), "after_end", "char_room_talk"
      end
      if rec and rec.talk and rec.talk.after_end then
        return clone_talk_node(rec.talk.after_end), "after_end", "char_talk"
      end
    end

    -- 1. Room-scoped talk table (includes story script nodes injected by puzzle.lua)
    if room_talk and room_talk[target_node] then
      return clone_talk_node(room_talk[target_node]), target_node, "room_talk"
    end

    -- 2. State-gated character talk entries (matched against current room & flags)
    if rec and type(rec.talk_by_state) == "table" then
      for _, entry in ipairs(rec.talk_by_state) do
        local room_ok = (entry.room == nil) or (entry.room == rid)
        local node_ok = ((entry.node or "start") == target_node)
        local req_ok = (type(entry.requires) ~= "table") or state_mod.check_requires(inst, entry.requires)
        if room_ok and node_ok and req_ok then
          return clone_talk_node(entry), target_node, "char_state_talk"
        end
      end
    end

    -- 3. Character room-specific talk nodes
    if rec and rid and rec.talk_by_room[rid] and rec.talk_by_room[rid][target_node] then
      return clone_talk_node(rec.talk_by_room[rid][target_node]), target_node, "char_room_talk"
    end

    -- 4. Character global talk nodes
    if rec and rec.talk and rec.talk[target_node] then
      return clone_talk_node(rec.talk[target_node]), target_node, "char_talk"
    end

    -- 5. Fallback default talk so no character is ever silently mute.
    if rec and rec.default_talk ~= nil then
      if type(rec.default_talk) == "table" then
        if rec.default_talk.lines or rec.default_talk.text then
          local n = clone_talk_node(rec.default_talk)
          n.who = n.who or actor_id
          return n, target_node, "char_default_talk"
        else
          return { who = actor_id, text = shallow_copy_array(rec.default_talk) }, target_node, "char_default_talk"
        end
      elseif type(rec.default_talk) == "string" and rec.default_talk ~= "" then
        return { who = actor_id, text = { rec.default_talk } }, target_node, "char_default_talk"
      end
    end

    local name = self:get_name(actor_id, inst)
    if type(self.default_talk_text) == "string" and self.default_talk_text ~= "" then
      return {
        who = actor_id,
        text = { (self.default_talk_text:gsub("{name}", tostring(name))) },
      }, target_node, "global_default_talk"
    end
    return nil, target_node, "missing"
  end

  --- Compute talk stand position relative to the character's CURRENT position.
  --- Only uses a static talk_stand when the actor is wallpaper and still at its home spot.
  function ci:get_talk_stand(actor, player, inst)
    if not actor then return nil, nil end
    local rec = self.defs[actor.id]
    local room = inst and inst.room
    local rid = room and room.id
    local offset = (rec and rec.talk_stand_offset) or self.default_stand_offset

    local use_static = false
    if rec and rec.talk_stand and actor.autonomy ~= "free" then
      if (not rec.home_room or rec.home_room == rid) and rec.home_pos then
        local dx = (actor.x or 0) - rec.home_pos[1]
        local dy = (actor.y or 0) - rec.home_pos[2]
        if (dx * dx + dy * dy) <= 16 then
          use_static = true
        end
      end
    end

    local tx, ty
    if use_static then
      tx, ty = rec.talk_stand[1], rec.talk_stand[2]
    else
      local px = (player and player.x) or (actor.x - 1)
      local side = (px < actor.x) and -1 or 1
      tx = (actor.x or 0) + side * offset
      ty = (actor.y or 0)
    end
    if room then
      tx, ty = world.clamp_to_walkable(tx, ty, room)
    end
    return tx, ty
  end

  return ci
end

return M
