-- modules/puzzle.lua — Generic declarative puzzle loader, split-scene manager, and per-file hot reloader.
-- Supports both:
--   1. Legacy single-file puzzle.lua (`load_and_apply`).
--   2. Split scene layout (`load_index` + `sync_scenes_for_room` + `check_hot_reload`):
--        scripts/index.lua       (scene manifest: id, logic, text, ext?, rooms, global)
--        scripts/<scene>.lua     (logic only, pure data)
--        scripts/<scene>.ko.lua  (text only, line_id -> { speaker?, text })
--        scripts/<scene>_ext.lua (optional hand-written functions receiving ctx only)
-- Zero game-specific names, strings, paths, or coordinates.

local state_mod = require("modules.state")

local M = {}

local function read_text(path)
  if type(path) ~= "string" or path == "" then return nil, "invalid path" end
  local f, err = io.open(path, "r")
  if not f then return nil, err or ("cannot open " .. path) end
  local s = f:read("*a")
  f:close()
  return s
end

local function dir_of(path)
  if type(path) ~= "string" then return "." end
  return path:match("^(.*)[/\\][^/\\]+$") or "."
end

local function join_path(base, rel)
  if type(rel) ~= "string" or rel == "" then return nil end
  if rel:match("^/") or rel:match("^%a:[/\\]") then return rel end
  if not base or base == "" or base == "." then return rel end
  return base .. "/" .. rel
end

local function shallow_copy(tbl)
  local out = {}
  if type(tbl) ~= "table" then return out end
  for k, v in pairs(tbl) do
    out[k] = v
  end
  return out
end

local function as_list(v)
  if v == nil then return {} end
  if type(v) == "table" then return v end
  return { v }
end

local function find_room(inst, room_id)
  if not inst or not inst.rooms then return nil end
  if room_id and inst.rooms[room_id] then return inst.rooms[room_id] end
  return inst.room
end

local function find_hotspot(room, hs_id)
  if not room or type(room.hotspots) ~= "table" then return nil end
  for _, hs in ipairs(room.hotspots) do
    if hs.id == hs_id then return hs end
  end
  return nil
end

local function find_exit(room, exit_or_hs_id)
  if not room or type(room.exits) ~= "table" then return nil end
  for _, ex in ipairs(room.exits) do
    if ex.hotspot == exit_or_hs_id or ex.id == exit_or_hs_id then
      return ex
    end
  end
  return nil
end

local function list_contains(list, val)
  if type(list) ~= "table" then return false end
  for _, v in ipairs(list) do
    if v == val then return true end
  end
  return false
end

-- Parse a Lua puzzle/index/text/ext script string returning a table.
function M.parse(text, source_name)
  if type(text) ~= "string" then return nil, "puzzle text must be a string" end
  local loader = loadstring or load
  local chunk, err = loader(text, "@" .. tostring(source_name or "puzzle.lua"))
  if not chunk then return nil, err end
  local ok, res = pcall(chunk)
  if not ok then return nil, res end
  if type(res) ~= "table" then return nil, tostring(source_name or "puzzle.lua") .. " must return a table" end
  return res
end

-- Load and parse a Lua table file from disk.
function M.load_file(path)
  local text, rerr = read_text(path)
  if not text then return nil, rerr end
  local spec, perr = M.parse(text, path)
  if not spec then return nil, perr end
  return spec, text
end

-- Extract text string from a text table entry ({ speaker?, text } or string).
local function lookup_line(text_tbl, line_id)
  local entry = text_tbl and text_tbl[line_id]
  if entry == nil then return nil, "missing line id: " .. tostring(line_id) end
  if type(entry) == "string" then return entry, nil end
  if type(entry) == "table" and entry.text ~= nil then return entry.text, entry.speaker end
  return nil, "invalid text entry for line id: " .. tostring(line_id)
end

local presentation_mod = require("modules.presentation")

local function is_narration_speaker(spk)
  return presentation_mod.is_narration(spk)
end

local function resolve_id_list(ids, text_tbl)
  local out = {}
  for _, lid in ipairs(ids) do
    local txt, spk_or_err = lookup_line(text_tbl, lid)
    if txt == nil then return nil, spk_or_err end
    if is_narration_speaker(spk_or_err) then
      out[#out + 1] = { who = spk_or_err, speaker = spk_or_err, text = txt }
    else
      out[#out + 1] = txt
    end
  end
  return out
end

-- Resolve stable line id references (*_id / *_ids) in a logic spec into the runtime ADM schema.
-- Returns (resolved_spec, nil) or (nil, error_message).
function M.resolve_text_refs(spec, text_tbl)
  if type(spec) ~= "table" then return nil, "invalid logic spec" end
  if type(text_tbl) ~= "table" then return nil, "invalid text table" end

  local out = {}

  if spec.inventory_label_id ~= nil then
    local txt, err = lookup_line(text_tbl, spec.inventory_label_id)
    if txt == nil then return nil, err end
    out.inventory_label = txt
  elseif spec.inventory_label ~= nil then
    out.inventory_label = spec.inventory_label
  end

  if type(spec.items) == "table" then
    out.items = {}
    for id, item_def in pairs(spec.items) do
      local copy = shallow_copy(item_def)
      if copy.name_id ~= nil then
        local txt, err = lookup_line(text_tbl, copy.name_id)
        if txt == nil then return nil, err end
        copy.name = txt
        copy.name_id = nil
      end
      if copy.look_id ~= nil then
        local txt, err = lookup_line(text_tbl, copy.look_id)
        if txt == nil then return nil, err end
        copy.look = txt
        copy.look_id = nil
      elseif type(copy.look_ids) == "table" then
        local resolved, err = resolve_id_list(copy.look_ids, text_tbl)
        if not resolved then return nil, err end
        copy.look = resolved
        copy.look_ids = nil
      end
      if type(copy.refusal_ids) == "table" then
        local resolved, err = resolve_id_list(copy.refusal_ids, text_tbl)
        if not resolved then return nil, err end
        copy.refusal = resolved
        copy.refusal_ids = nil
      elseif type(copy.refuse_ids) == "table" then
        local resolved, err = resolve_id_list(copy.refuse_ids, text_tbl)
        if not resolved then return nil, err end
        copy.refusal = resolved
        copy.refuse_ids = nil
      end
      out.items[id] = copy
    end
  end

  if type(spec.exits) == "table" then
    out.exits = {}
    for i, ex in ipairs(spec.exits) do
      local copy = shallow_copy(ex)
      if type(copy.blocked_ids) == "table" then
        local blocked = {}
        for bi, group in ipairs(copy.blocked_ids) do
          local resolved, err = resolve_id_list(group, text_tbl)
          if not resolved then return nil, err end
          blocked[bi] = resolved
        end
        copy.blocked = blocked
        copy.blocked_ids = nil
      end
      out.exits[i] = copy
    end
  end

  if type(spec.looks) == "table" then
    out.looks = {}
    for i, lk in ipairs(spec.looks) do
      local copy = shallow_copy(lk)
      if type(copy.far_ids) == "table" then
        local resolved, err = resolve_id_list(copy.far_ids, text_tbl)
        if not resolved then return nil, err end
        copy.far = resolved
        copy.far_ids = nil
      end
      if type(copy.near_ids) == "table" then
        local resolved, err = resolve_id_list(copy.near_ids, text_tbl)
        if not resolved then return nil, err end
        copy.near = resolved
        copy.near_ids = nil
      end
      out.looks[i] = copy
    end
  end

  if type(spec.talk) == "table" then
    out.talk = {}
    for i, tk in ipairs(spec.talk) do
      local copy = shallow_copy(tk)
      if type(copy.choice) == "table" then
        local ch = shallow_copy(copy.choice)
        if ch.say_id ~= nil then
          local txt, err = lookup_line(text_tbl, ch.say_id)
          if txt == nil then return nil, err end
          ch.say = txt
          ch.say_id = nil
        end
        copy.choice = ch
      end
      if type(copy.lines) == "table" then
        local lines = {}
        for li, ln in ipairs(copy.lines) do
          local lcopy = shallow_copy(ln)
          if lcopy.text_id ~= nil then
            local txt, spk = lookup_line(text_tbl, lcopy.text_id)
            if txt == nil then return nil, spk end
            lcopy.text = txt
            if lcopy.who == nil and lcopy.speaker == nil and is_narration_speaker(spk) then
              lcopy.who = spk
              lcopy.speaker = spk
            end
            lcopy.text_id = nil
          end
          lines[li] = lcopy
        end
        copy.lines = lines
      end
      if type(copy.choices) == "table" then
        local choices = {}
        for ci, c in ipairs(copy.choices) do
          local ccopy = shallow_copy(c)
          if ccopy.say_id ~= nil then
            local txt, err = lookup_line(text_tbl, ccopy.say_id)
            if txt == nil then return nil, err end
            ccopy.say = txt
            ccopy.say_id = nil
          end
          choices[ci] = ccopy
        end
        copy.choices = choices
      end
      if type(copy.ending) == "table" then
        local ed = shallow_copy(copy.ending)
        if ed.title_id ~= nil then
          local txt, err = lookup_line(text_tbl, ed.title_id)
          if txt == nil then return nil, err end
          ed.title = txt
          ed.title_id = nil
        end
        if ed.subtitle_id ~= nil then
          local txt, err = lookup_line(text_tbl, ed.subtitle_id)
          if txt == nil then return nil, err end
          ed.subtitle = txt
          ed.subtitle_id = nil
        end
        if type(ed.buttons) == "table" then
          local btns = {}
          for bi, b in ipairs(ed.buttons) do
            local bcopy = shallow_copy(b)
            if bcopy.label_id ~= nil then
              local txt, err = lookup_line(text_tbl, bcopy.label_id)
              if txt == nil then return nil, err end
              bcopy.label = txt
              bcopy.label_id = nil
            end
            btns[bi] = bcopy
          end
          ed.buttons = btns
        end
        copy.ending = ed
      end
      out.talk[i] = copy
    end
  end

  if type(spec.actions) == "table" then
    out.actions = {}
    for i, act in ipairs(spec.actions) do
      local copy = shallow_copy(act)
      if type(copy.item) == "table" then
        local item = shallow_copy(copy.item)
        if item.label_id ~= nil then
          local txt, err = lookup_line(text_tbl, item.label_id)
          if txt == nil then return nil, err end
          item.label = txt
          item.label_id = nil
        end
        if type(item.lines_ids) == "table" then
          local resolved, err = resolve_id_list(item.lines_ids, text_tbl)
          if not resolved then return nil, err end
          item.lines = resolved
          item.lines_ids = nil
        end
        copy.item = item
      end
      out.actions[i] = copy
    end
  end

  if type(spec.events) == "table" then
    out.events = {}
    for eid, ev in pairs(spec.events) do
      local ev_copy = shallow_copy(ev)
      if ev_copy.title_id ~= nil then
        local txt, err = lookup_line(text_tbl, ev_copy.title_id)
        if txt == nil then return nil, err end
        ev_copy.title = txt
        ev_copy.title_id = nil
      end
      if type(ev_copy.lines_ids) == "table" then
        local resolved, err = resolve_id_list(ev_copy.lines_ids, text_tbl)
        if not resolved then return nil, err end
        ev_copy.lines = resolved
        ev_copy.lines_ids = nil
      end
      if type(ev_copy.steps) == "table" then
        local steps = {}
        for si, st in ipairs(ev_copy.steps) do
          local st_copy = shallow_copy(st)
          if type(st_copy.dialogue) == "table" then
            local dlg = shallow_copy(st_copy.dialogue)
            if dlg.text_id ~= nil then
              local txt, spk = lookup_line(text_tbl, dlg.text_id)
              if txt == nil then return nil, spk end
              dlg.text = txt
              if dlg.speaker == nil and type(spk) == "string" then
                dlg.speaker = spk
              end
              dlg.text_id = nil
            end
            st_copy.dialogue = dlg
          end
          if type(st_copy.lines) == "table" then
            local lines = {}
            for li, ln in ipairs(st_copy.lines) do
              local lcopy = shallow_copy(ln)
              if lcopy.text_id ~= nil then
                local txt, spk = lookup_line(text_tbl, lcopy.text_id)
                if txt == nil then return nil, spk end
                lcopy.text = txt
                if lcopy.who == nil and lcopy.speaker == nil and type(spk) == "string" then
                  lcopy.who = spk
                end
                lcopy.text_id = nil
              end
              lines[li] = lcopy
            end
            st_copy.lines = lines
          end
          steps[si] = st_copy
        end
        ev_copy.steps = steps
      end
      out.events[eid] = ev_copy
    end
  end

  if type(spec.on_enter) == "table" then
    out.on_enter = {}
    for i, oe in ipairs(spec.on_enter) do
      local copy = shallow_copy(oe)
      if type(copy.lines_ids) == "table" then
        local resolved, err = resolve_id_list(copy.lines_ids, text_tbl)
        if not resolved then return nil, err end
        copy.lines = resolved
        copy.lines_ids = nil
      end
      out.on_enter[i] = copy
    end
  end

  return out
end

-- Build the restricted ctx table passed to optional <scene>_ext.lua functions.
-- State is kept only in inst.flags / inst.inventory (and numeric values in inst.flags).
function M.make_ctx(inst)
  local ctx = {}
  function ctx.say(text_or_lines, who)
    if not inst or not inst.dialog then return false end
    local actor_id = who or inst.player_id
    if type(text_or_lines) == "table" then
      if #text_or_lines > 0 then
        return inst:say(actor_id, text_or_lines[1])
      end
      return false
    end
    return inst:say(actor_id, tostring(text_or_lines or ""))
  end
  function ctx.has(key)
    if state_mod.has_flag(inst, key) then return true end
    return state_mod.has_item(inst, key)
  end
  function ctx.has_flag(flag)
    return state_mod.has_flag(inst, flag)
  end
  function ctx.has_item(item_id)
    return state_mod.has_item(inst, item_id)
  end
  function ctx.set(flag, val)
    return state_mod.set_flag(inst, flag, val)
  end
  function ctx.give(item_id)
    return state_mod.give_item(inst, item_id)
  end
  function ctx.take(item_id)
    return state_mod.take_item(inst, item_id)
  end
  function ctx.count(key)
    if inst and type(inst.flags) == "table" and type(inst.flags[key]) == "number" then
      return inst.flags[key]
    end
    return 0
  end
  return ctx
end

-- Remove previously applied puzzle overlays so re-apply / hot-reload is idempotent.
-- Never clears inst.flags, inst.inventory, or inst._exit_blocked_count.
local function clear_previous(inst, opts)
  opts = opts or {}

  -- Restore base item definitions if we tracked puzzle-registered item ids.
  if type(inst._puzzle_item_ids) == "table" and type(inst.item_defs) == "table" then
    for _, id in ipairs(inst._puzzle_item_ids) do
      inst.item_defs[id] = nil
    end
  end
  inst._puzzle_item_ids = {}

  -- Restore base looks, strip injected menu items, and restore base exits on all rooms.
  for _, room in pairs(inst.rooms or {}) do
    for _, hs in ipairs(room.hotspots or {}) do
      if hs._puzzle_base_look then
        hs.far = hs._puzzle_base_look.far
        hs.near = hs._puzzle_base_look.near
        hs.far_effects = hs._puzzle_base_look.far_effects
        hs.near_effects = hs._puzzle_base_look.near_effects
        hs._puzzle_base_look = nil
      end
      if type(hs.menu) == "table" then
        for i = #hs.menu, 1, -1 do
          if hs.menu[i] and hs.menu[i]._from_puzzle then
            table.remove(hs.menu, i)
          end
        end
      end
    end
    if type(room.exits) == "table" then
      for i = #room.exits, 1, -1 do
        local ex = room.exits[i]
        if ex._from_puzzle_added then
          table.remove(room.exits, i)
        elseif ex._puzzle_base then
          ex.requires = ex._puzzle_base.requires
          ex.blocked = ex._puzzle_base.blocked
          ex.blocked_door_motion = ex._puzzle_base.blocked_door_motion
          ex.set_flags = ex._puzzle_base.set_flags
          ex.clear_flags = ex._puzzle_base.clear_flags
          ex.give_items = ex._puzzle_base.give_items
          ex.take_items = ex._puzzle_base.take_items
          ex.effects = ex._puzzle_base.effects
          ex._puzzle_base = nil
        end
      end
    end
    -- Strip injected talk nodes and choices.
    local talk_tbl = (type(opts.get_talk) == "function") and opts.get_talk(room.id)
      or (room.data and room.data.interact and room.data.interact.talk)
    if type(talk_tbl) == "table" then
      for _, npc_nodes in pairs(talk_tbl) do
        if type(npc_nodes) == "table" then
          for nid, node in pairs(npc_nodes) do
            if type(node) == "table" then
              if node._from_puzzle then
                npc_nodes[nid] = nil
              elseif type(node.choices) == "table" then
                for i = #node.choices, 1, -1 do
                  if node.choices[i] and node.choices[i]._from_puzzle then
                    table.remove(node.choices, i)
                  end
                end
              end
            end
          end
        end
      end
    end
  end

  -- Strip injected events.
  local ev_tbl = (type(opts.get_events) == "function") and opts.get_events()
    or (inst.events_data and inst.events_data.events)
  if type(ev_tbl) == "table" then
    for eid, ev in pairs(ev_tbl) do
      if type(ev) == "table" and ev._from_puzzle then
        ev_tbl[eid] = nil
      end
    end
  end

  inst._puzzle_on_enter = {}
end

local function insert_menu_item(menu, item_copy, after_label)
  if after_label then
    for i, existing in ipairs(menu) do
      if existing and existing.label == after_label then
        table.insert(menu, i + 1, item_copy)
        return
      end
    end
  end
  menu[#menu + 1] = item_copy
end

-- Overlay a single resolved spec onto inst without clearing previous overlays.
local function apply_spec_overlay(inst, spec, opts)
  opts = opts or {}

  -- Inventory HUD label
  if spec.inventory_label ~= nil then
    inst.inventory_label = spec.inventory_label
  end

  -- Item definitions
  if type(spec.items) == "table" then
    state_mod.register_items(inst, spec.items)
    inst._puzzle_item_ids = inst._puzzle_item_ids or {}
    for k in pairs(spec.items) do
      inst._puzzle_item_ids[#inst._puzzle_item_ids + 1] = k
    end
  end

  -- Exit locks / declarative exits
  if type(spec.exits) == "table" then
    for _, ex_decl in ipairs(spec.exits) do
      local room = find_room(inst, ex_decl.room)
      if room then
        local target_key = ex_decl.hotspot or ex_decl.id
        local existing = find_exit(room, target_key)
        if existing then
          if not existing._puzzle_base then
            existing._puzzle_base = {
              requires = existing.requires,
              blocked = existing.blocked,
              blocked_door_motion = existing.blocked_door_motion,
              set_flags = existing.set_flags,
              clear_flags = existing.clear_flags,
              give_items = existing.give_items,
              take_items = existing.take_items,
              effects = existing.effects,
            }
          end
          if ex_decl.id ~= nil then existing.id = ex_decl.id end
          if ex_decl.to ~= nil then existing.to = ex_decl.to end
          if ex_decl.entry ~= nil then existing.entry = ex_decl.entry end
          if ex_decl.entry_dir ~= nil then existing.entry_dir = ex_decl.entry_dir end
          if ex_decl.requires ~= nil then existing.requires = ex_decl.requires end
          if ex_decl.blocked ~= nil then existing.blocked = ex_decl.blocked end
          if ex_decl.blocked_door_motion ~= nil then existing.blocked_door_motion = ex_decl.blocked_door_motion end
          if ex_decl.set_flags ~= nil then existing.set_flags = ex_decl.set_flags end
          if ex_decl.clear_flags ~= nil then existing.clear_flags = ex_decl.clear_flags end
          if ex_decl.give_items ~= nil then existing.give_items = ex_decl.give_items end
          if ex_decl.take_items ~= nil then existing.take_items = ex_decl.take_items end
          if ex_decl.effects ~= nil then existing.effects = ex_decl.effects end
        elseif ex_decl.to then
          local hs = ex_decl.hotspot and find_hotspot(room, ex_decl.hotspot) or nil
          local built = nil
          if type(opts.build_exit) == "function" then
            built = opts.build_exit(room, hs, ex_decl)
          end
          if not built then
            built = shallow_copy(ex_decl)
            if hs then
              built.rect = built.rect or hs.rect
              built.stand = built.stand or hs.stand
              built.hotspot = built.hotspot or hs.id
            end
          end
          built._from_puzzle_added = true
          room.exits = room.exits or {}
          room.exits[#room.exits + 1] = built
        end
      end
    end
  end

  -- Hotspot LOOK overrides & effects
  if type(spec.looks) == "table" then
    for _, lk in ipairs(spec.looks) do
      local room = find_room(inst, lk.room)
      local hs = room and find_hotspot(room, lk.hotspot)
      if hs then
        if not hs._puzzle_base_look then
          hs._puzzle_base_look = {
            far = hs.far,
            near = hs.near,
            far_effects = hs.far_effects,
            near_effects = hs.near_effects,
          }
        end
        if lk.far ~= nil then hs.far = lk.far end
        if lk.near ~= nil then hs.near = lk.near end
        if lk.far_effects ~= nil then hs.far_effects = lk.far_effects end
        if lk.near_effects ~= nil then hs.near_effects = lk.near_effects end
      end
    end
  end

  -- Conditional hotspot menu actions
  if type(spec.actions) == "table" then
    for _, act in ipairs(spec.actions) do
      local room = find_room(inst, act.room)
      if room and type(act.item) == "table" then
        for _, hs_id in ipairs(as_list(act.hotspot)) do
          local hs = find_hotspot(room, hs_id)
          if hs then
            hs.menu = hs.menu or {}
            local item_copy = shallow_copy(act.item)
            item_copy._from_puzzle = true
            insert_menu_item(hs.menu, item_copy, act.after)
          end
        end
      end
    end
  end

  -- Dialogue nodes & choices
  if type(spec.talk) == "table" then
    for _, tk in ipairs(spec.talk) do
      local room = find_room(inst, tk.room)
      if room and tk.npc then
        local talk_tbl = (type(opts.get_talk) == "function") and opts.get_talk(room.id)
          or (room.data and room.data.interact and room.data.interact.talk)
        if type(talk_tbl) == "table" then
          talk_tbl[tk.npc] = talk_tbl[tk.npc] or {}
          local npc_nodes = talk_tbl[tk.npc]
          if tk.node then
            local node_copy = shallow_copy(tk)
            node_copy.room = nil
            node_copy.npc = nil
            node_copy.choice = nil
            node_copy.attach_to = nil
            node_copy.node = nil
            node_copy._from_puzzle = true
            npc_nodes[tk.node] = node_copy
          end
          if type(tk.choice) == "table" and tk.attach_to then
            for _, target_node_id in ipairs(as_list(tk.attach_to)) do
              local target_node = npc_nodes[target_node_id]
              if type(target_node) == "table" then
                target_node.choices = target_node.choices or {}
                local ch_copy = shallow_copy(tk.choice)
                ch_copy._from_puzzle = true
                local insert_at = tk.insert_at or (#target_node.choices)
                if insert_at < 1 then insert_at = 1 end
                if insert_at > #target_node.choices + 1 then insert_at = #target_node.choices + 1 end
                table.insert(target_node.choices, insert_at, ch_copy)
              end
            end
          end
        end
      end
    end
  end

  -- Cutscene / script events
  if type(spec.events) == "table" then
    local ev_tbl = (type(opts.get_events) == "function") and opts.get_events()
      or (inst.events_data and inst.events_data.events)
    if type(ev_tbl) == "table" then
      for eid, ev in pairs(spec.events) do
        local ev_copy = shallow_copy(ev)
        ev_copy.id = ev_copy.id or eid
        ev_copy._from_puzzle = true
        ev_tbl[eid] = ev_copy
      end
    end
  end

  -- Room on_enter hooks (e.g. first-arrival lines)
  if type(spec.on_enter) == "table" then
    inst._puzzle_on_enter = inst._puzzle_on_enter or {}
    for _, oe in ipairs(spec.on_enter) do
      if type(oe) == "table" and oe.room then
        inst._puzzle_on_enter[oe.room] = inst._puzzle_on_enter[oe.room] or {}
        local list = inst._puzzle_on_enter[oe.room]
        list[#list + 1] = oe
      end
    end
  end
end

-- Apply a single declarative puzzle table onto an ADM instance (legacy single-file API).
function M.apply(inst, spec, text, opts)
  if not inst or type(spec) ~= "table" then return false, "invalid puzzle spec" end
  opts = opts or {}

  clear_previous(inst, opts)
  apply_spec_overlay(inst, spec, opts)

  inst._puzzle_spec = spec
  if text ~= nil then inst._puzzle_text = text end
  if inst.dbg and type(inst.dbg.info) == "function" then
    inst.dbg:info("[puzzle] applied declarative puzzle script")
  end
  if type(inst.emit_event) == "function" then
    inst:emit_event("puzzle_applied", { spec = spec })
  end
  return true, spec
end

-- Execute any matching puzzle on_enter hooks for room_id.
-- Returns array of executed hook tables.
function M.run_on_enter(inst, room_id, play_fn)
  if not inst or not room_id then return {} end
  local hooks = inst._puzzle_on_enter and inst._puzzle_on_enter[room_id]
  if type(hooks) ~= "table" or #hooks == 0 then return {} end
  local ran = {}
  for _, oe in ipairs(hooks) do
    if state_mod.check_requires(inst, oe.requires) then
      state_mod.apply_effects(inst, oe)
      if (oe.move or oe.moves) and type(inst.apply_move_spec) == "function" then
        inst:apply_move_spec(oe.move or oe.moves)
      end
      if (oe.spawn or oe.spawns) and type(inst.apply_spawn_spec) == "function" then
        inst:apply_spawn_spec(oe.spawn or oe.spawns)
      end
      if (oe.halt or oe.halts) and type(inst.apply_halt_spec) == "function" then
        inst:apply_halt_spec(oe.halt or oe.halts)
      end
      if (oe.lock or oe.locks) and type(inst.apply_lock_spec) == "function" then
        inst:apply_lock_spec(oe.lock or oe.locks)
      end
      if (oe.unlock or oe.unlocks) and type(inst.apply_unlock_spec) == "function" then
        inst:apply_unlock_spec(oe.unlock or oe.unlocks)
      end
      if type(oe.func) == "string" and oe.func ~= "" then
        M.call_func(inst, oe.func)
      elseif type(oe.run) == "function" then
        oe.run(inst, oe)
      end
      if type(oe.act) == "string" and oe.act ~= "" and type(inst.act) == "function" then
        inst:act(inst.player_id, oe.act, { blocking = false, skippable = true })
      elseif type(oe.act) == "table" and type(inst.act) == "function" then
        inst:act(oe.act.who or oe.act.actor or inst.player_id, oe.act.clip or oe.act.clip_id or oe.act.motion, oe.act)
      end
      local function after_lines()
        if type(oe.after_intro_card) == "string" and oe.after_intro_card ~= ""
          and inst.intro_card and type(inst.intro_card.try_trigger) == "function" then
          if not inst.intro_card:is_met(inst, oe.after_intro_card) then
            inst.intro_card:try_trigger(inst, oe.after_intro_card)
          end
        end
        if type(oe.after_act) == "string" and oe.after_act ~= "" and type(inst.act) == "function" then
          inst:act(inst.player_id, oe.after_act, { blocking = false, skippable = true })
        elseif type(oe.after_act) == "table" and type(inst.act) == "function" then
          inst:act(oe.after_act.who or oe.after_act.actor or inst.player_id, oe.after_act.clip or oe.after_act.clip_id or oe.after_act.motion, oe.after_act)
        end
      end
      if type(oe.lines) == "table" and #oe.lines > 0 and type(play_fn) == "function" then
        play_fn(oe.lines, inst.player_id, after_lines)
      else
        after_lines()
      end
      ran[#ran + 1] = oe
    end
  end
  return ran
end

-- Call an optional hand-written function from any loaded scene's *_ext.lua with ctx only.
function M.call_func(inst, name)
  if not inst or type(name) ~= "string" or name == "" then
    return false, "invalid func name"
  end
  local loaded = inst._puzzle_loaded_scenes or {}
  for _, sc in pairs(loaded) do
    if type(sc.ext_funcs) == "table" and type(sc.ext_funcs[name]) == "function" then
      local ctx = M.make_ctx(inst)
      return true, sc.ext_funcs[name](ctx)
    end
  end
  return false, "missing func: " .. name
end

-- Load a single legacy puzzle file from disk and apply it to inst.
function M.load_and_apply(inst, path, opts)
  local spec, text_or_err = M.load_file(path)
  if not spec then return false, text_or_err end
  local ok, err = M.apply(inst, spec, text_or_err, opts)
  if not ok then return false, err end
  inst._puzzle_path = path
  return true, spec, text_or_err
end

-- ---------------------------------------------------------------------------
-- Split-scene loader, room-scoped load/unload, and per-file hot reload
-- ---------------------------------------------------------------------------

local function should_load_scene(entry, room_id)
  if type(entry) ~= "table" then return false end
  if entry.global == true then return true end
  if room_id and list_contains(entry.rooms, room_id) then return true end
  return false
end

local function load_scene_entry(base_dir, entry)
  local logic_path = join_path(base_dir, entry.logic)
  local text_path = join_path(base_dir, entry.text)
  local ext_path = entry.ext and join_path(base_dir, entry.ext) or nil

  local logic_spec, logic_text = M.load_file(logic_path)
  if not logic_spec then
    return nil, "failed to load logic " .. tostring(logic_path) .. ": " .. tostring(logic_text)
  end

  local text_tbl, text_text = M.load_file(text_path)
  if not text_tbl then
    return nil, "failed to load text " .. tostring(text_path) .. ": " .. tostring(text_text)
  end

  local resolved, rerr = M.resolve_text_refs(logic_spec, text_tbl)
  if not resolved then
    return nil, "scene '" .. tostring(entry.id) .. "' " .. tostring(rerr)
  end

  local ext_funcs, ext_text = nil, nil
  if ext_path then
    local ef, et = M.load_file(ext_path)
    if not ef then
      return nil, "failed to load ext " .. tostring(ext_path) .. ": " .. tostring(et)
    end
    ext_funcs = ef
    ext_text = et
  end

  return {
    id = entry.id,
    entry = entry,
    logic_path = logic_path,
    text_path = text_path,
    ext_path = ext_path,
    logic_text = logic_text,
    text_text = text_text,
    ext_text = ext_text,
    logic_spec = logic_spec,
    text_tbl = text_tbl,
    resolved_spec = resolved,
    ext_funcs = ext_funcs,
  }
end

-- Re-apply all currently loaded scenes onto inst in deterministic index order.
function M.reapply_loaded(inst, opts)
  if not inst or not inst._puzzle_index then return false, "no puzzle index loaded" end
  opts = opts or inst._puzzle_opts or {}
  clear_previous(inst, opts)
  local loaded = inst._puzzle_loaded_scenes or {}
  for _, entry in ipairs(inst._puzzle_index.scenes or {}) do
    local sc = loaded[entry.id]
    if sc and sc.resolved_spec then
      apply_spec_overlay(inst, sc.resolved_spec, opts)
    end
  end
  if inst.dbg and type(inst.dbg.info) == "function" then
    inst.dbg:info("[puzzle] reapplied loaded scene(s)")
  end
  if type(inst.emit_event) == "function" then
    inst:emit_event("puzzle_applied", { index = inst._puzzle_index })
  end
  return true
end

-- Load only scenes matching room_id + global=true, unloading all others.
-- Flags, inventory, and blocked exit counts always persist.
function M.sync_scenes_for_room(inst, room_id, opts)
  if not inst or not inst._puzzle_index then return false, "no puzzle index loaded" end
  opts = opts or inst._puzzle_opts or {}
  local base_dir = inst._puzzle_index_dir or "."
  inst._puzzle_loaded_scenes = inst._puzzle_loaded_scenes or {}
  local loaded = inst._puzzle_loaded_scenes

  local desired = {}
  for _, entry in ipairs(inst._puzzle_index.scenes or {}) do
    if should_load_scene(entry, room_id) then
      desired[entry.id] = entry
    end
  end

  local changed = false
  local unloaded_ids = {}
  local loaded_ids = {}

  -- Unload scenes no longer needed
  for sc_id in pairs(loaded) do
    if not desired[sc_id] then
      loaded[sc_id] = nil
      unloaded_ids[#unloaded_ids + 1] = sc_id
      changed = true
    end
  end

  -- Load newly needed scenes
  for _, entry in ipairs(inst._puzzle_index.scenes or {}) do
    if desired[entry.id] and not loaded[entry.id] then
      local sc, err = load_scene_entry(base_dir, entry)
      if not sc then
        if inst.dbg and type(inst.dbg.warn) == "function" then
          inst.dbg:warn("[puzzle] " .. tostring(err))
        end
        return false, err
      end
      loaded[entry.id] = sc
      loaded_ids[#loaded_ids + 1] = entry.id
      changed = true
    end
  end

  if changed then
    M.reapply_loaded(inst, opts)
  end

  return true, { loaded = loaded_ids, unloaded = unloaded_ids, changed = changed }
end

-- Load scripts/index.lua and immediately sync scenes for the current room (plus globals).
function M.load_index(inst, index_path, opts)
  if not inst then return false, "invalid inst" end
  opts = opts or {}
  local idx, idx_text = M.load_file(index_path)
  if not idx then return false, idx_text end
  if type(idx.scenes) ~= "table" then
    return false, tostring(index_path) .. " missing 'scenes' table"
  end

  inst._puzzle_index_path = index_path
  inst._puzzle_index_dir = dir_of(index_path)
  inst._puzzle_index_text = idx_text
  inst._puzzle_index = idx
  inst._puzzle_opts = opts
  inst._puzzle_loaded_scenes = {}

  local room_id = inst.room and inst.room.id or nil
  local ok, info_or_err = M.sync_scenes_for_room(inst, room_id, opts)
  if not ok then return false, info_or_err end

  if inst.dbg and type(inst.dbg.info) == "function" then
    inst.dbg:info(string.format("[puzzle] loaded index %s (%d scene(s) active)",
      tostring(index_path), #(info_or_err.loaded or {})))
  end
  return true, idx, info_or_err
end

-- Check index.lua and each loaded scene's logic / text / ext files independently.
-- Only re-parses the specific file(s) that changed.
-- Returns (any_reloaded, changed_paths_array).
function M.check_hot_reload(inst)
  if not inst or not inst._puzzle_index_path then return false, {} end
  local changed_files = {}
  local need_reapply = false
  local opts = inst._puzzle_opts or {}

  -- 1. Check index.lua
  local idx_text = read_text(inst._puzzle_index_path)
  if idx_text and idx_text ~= inst._puzzle_index_text then
    local idx, err = M.parse(idx_text, inst._puzzle_index_path)
    if idx and type(idx.scenes) == "table" then
      inst._puzzle_index_text = idx_text
      inst._puzzle_index = idx
      inst._puzzle_index_dir = dir_of(inst._puzzle_index_path)
      local room_id = inst.room and inst.room.id or nil
      local ok, serr = M.sync_scenes_for_room(inst, room_id, opts)
      if ok then
        changed_files[#changed_files + 1] = inst._puzzle_index_path
        need_reapply = true
      elseif inst.dbg and type(inst.dbg.warn) == "function" then
        inst.dbg:warn("[puzzle] index reload sync failed: " .. tostring(serr))
      end
    elseif inst.dbg and type(inst.dbg.warn) == "function" then
      inst.dbg:warn("[puzzle] index reload parse failed: " .. tostring(err))
    end
  end

  -- 2. Check each loaded scene's files individually
  local loaded = inst._puzzle_loaded_scenes or {}
  for sc_id, sc in pairs(loaded) do
    local re_resolve = false

    -- 2a. logic file (<scene>.lua)
    local lt = read_text(sc.logic_path)
    if lt and lt ~= sc.logic_text then
      local parsed, err = M.parse(lt, sc.logic_path)
      if parsed then
        sc.logic_text = lt
        sc.logic_spec = parsed
        re_resolve = true
        changed_files[#changed_files + 1] = sc.logic_path
      elseif inst.dbg and type(inst.dbg.warn) == "function" then
        inst.dbg:warn(string.format("[puzzle] reload %s failed: %s", tostring(sc.logic_path), tostring(err)))
      end
    end

    -- 2b. text file (<scene>.ko.lua)
    local tt = read_text(sc.text_path)
    if tt and tt ~= sc.text_text then
      local parsed, err = M.parse(tt, sc.text_path)
      if parsed then
        sc.text_text = tt
        sc.text_tbl = parsed
        re_resolve = true
        changed_files[#changed_files + 1] = sc.text_path
      elseif inst.dbg and type(inst.dbg.warn) == "function" then
        inst.dbg:warn(string.format("[puzzle] reload %s failed: %s", tostring(sc.text_path), tostring(err)))
      end
    end

    if re_resolve then
      local resolved, rerr = M.resolve_text_refs(sc.logic_spec, sc.text_tbl)
      if resolved then
        sc.resolved_spec = resolved
        need_reapply = true
      elseif inst.dbg and type(inst.dbg.warn) == "function" then
        inst.dbg:warn(string.format("[puzzle] resolve '%s' failed: %s", tostring(sc_id), tostring(rerr)))
      end
    end

    -- 2c. optional ext file (<scene>_ext.lua)
    if sc.ext_path then
      local et = read_text(sc.ext_path)
      if et and et ~= sc.ext_text then
        local parsed, err = M.parse(et, sc.ext_path)
        if parsed then
          sc.ext_text = et
          sc.ext_funcs = parsed
          changed_files[#changed_files + 1] = sc.ext_path
        elseif inst.dbg and type(inst.dbg.warn) == "function" then
          inst.dbg:warn(string.format("[puzzle] reload %s failed: %s", tostring(sc.ext_path), tostring(err)))
        end
      end
    end
  end

  if need_reapply then
    M.reapply_loaded(inst, opts)
  end

  return #changed_files > 0, changed_files
end

return M
