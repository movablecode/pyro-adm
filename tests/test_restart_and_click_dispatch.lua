-- tests/test_restart_and_click_dispatch.lua — Headless tests for unified restart_game()
-- and modules/click_dispatch.lua. Uses only neutral fixture data.

local actor_mod = require("modules.actor")
local dialog_mod = require("modules.dialog")
local menu_mod = require("modules.menu")
local modal_play_mod = require("modules.modal_play")
local dock_mod = require("modules.dock")
local inventory_mod = require("modules.inventory")
local ending_screen_mod = require("modules.ending_screen")
local expression_cut_mod = require("modules.expression_cut")
local click_dispatch_mod = require("modules.click_dispatch")

local function make_actor(id, x, y, dir, extra)
  local def = {
    id = id,
    name = extra and extra.name or id,
    x = x or 300,
    y = y or 520,
    dir = dir or "front_left",
    speed = 240,
    motions = {
      idle_front_left = { frames = 2, fps = 8, loop = true },
      idle_front_right = { frames = 2, fps = 8, loop = true },
      idle_back_left = { frames = 2, fps = 8, loop = true },
      idle_back_right = { frames = 2, fps = 8, loop = true },
      walk_front_left = { frames = 4, fps = 10, loop = true },
      walk_front_right = { frames = 4, fps = 10, loop = true },
      walk_back_left = { frames = 4, fps = 10, loop = true },
      walk_back_right = { frames = 4, fps = 10, loop = true },
      talk_front_left = { frames = 2, fps = 8, loop = true },
      turn_fl_to_fr = { frames = 2, fps = 10, loop = false },
      door_rattle_clip = { frames = 2, fps = 10, loop = false },
    },
  }
  if extra then
    for k, v in pairs(extra) do def[k] = v end
  end
  return actor_mod.new(def)
end

local function make_fixture(adm)
  local inst = adm.new({ debug_output_title = "Debug Output: restart-click-test", show_debug = false })
  local room_a = {
    id = "room_a",
    width = 1280,
    height = 720,
    walk_area = { { 100, 380 }, { 1180, 380 }, { 1180, 680 }, { 100, 680 } },
    spawns = {
      { id = "hero", x = 320, y = 520, dir = "front_right" },
      { id = "npc_a", x = 760, y = 520, dir = "front_left" },
    },
    hotspots = {
      {
        id = "sign_a",
        name = "Sign A",
        kind = "prop",
        rect = { x = 480, y = 260, w = 80, h = 60 },
        stand = { 520, 480 },
        far = { "A wooden sign." },
        near = { "It says Room A." },
        menu = {
          { label = "Look", action = "look" },
          { label = "Read", action = "say", lines = { "Nothing else written." }, set_flags = { read_sign = true } },
          { label = "Trigger", action = "event", event_id = "ev_sign" },
          { label = "Inspect", action = "modal", modal_id = "modal_sign" },
        },
      },
      {
        id = "door_a",
        name = "Door A",
        kind = "door",
        door_side = "back",
        facing = "back_left",
        rect = { x = 1020, y = 280, w = 90, h = 160 },
        stand = { 1060, 440 },
        use = {
          { "The door is locked." },
          { "Still locked." },
        },
        menu = {
          { label = "Open", action = "open" },
          { label = "Look", action = "look" },
        },
      },
    },
  }
  local room_b = {
    id = "room_b",
    width = 1280,
    height = 720,
    walk_area = { { 100, 380 }, { 1180, 380 }, { 1180, 680 }, { 100, 680 } },
    spawns = {
      { id = "hero", x = 400, y = 520, dir = "back_left" },
    },
    hotspots = {},
  }
  inst.pack = { start_room = "room_a", player_id = "hero" }
  inst.rooms = { room_a = room_a, room_b = room_b }
  inst.room = room_a
  inst.start_room_id = "room_a"
  inst.start_pos = { x = 320, y = 520 }
  inst.start_dir = "front_right"
  inst.player_id = "hero"
  inst.walk_speed_cm_s = 220
  inst.actor_defs = {
    hero = { id = "hero", name = "Hero", speed = 240, motions = make_actor("hero").motions },
    npc_a = {
      id = "npc_a",
      name = "NPC A",
      speed = 200,
      motions = make_actor("npc_a").motions,
      menu = {
        { label = "Look", action = "look" },
        { label = "Talk", action = "talk", node = "start" },
      },
      look_lines = { "An observer." },
    },
  }
  inst.actors = {
    hero = make_actor("hero", 320, 520, "front_right", { name = "Hero" }),
    npc_a = make_actor("npc_a", 760, 520, "front_left", { name = "NPC A" }),
  }
  inst.dialog = dialog_mod.new(inst)
  inst.dialogue = inst.dialog
  inst.menu = menu_mod.new({ screen_w = 1280, screen_h = 720, inst = inst })
  inst.modal_play = modal_play_mod.new({ inst = inst })
  inst.dock = dock_mod.new({})
  inst.inventory_drawer = inventory_mod.new({})
  inst.ending_screen = ending_screen_mod.new()
  inst.expression_cut = expression_cut_mod.new()
  inst.modal_play:register({ modal_sign = { id = "modal_sign", hotspots = {} } })
  inst:reset_world_state("room_a")
  inst:start_room("room_a", { entry = { x = 320, y = 520 }, entry_dir = "front_right" })

  -- Neutral helper hooks used by click_dispatch and restart_game
  inst.spoken = {}
  inst._play_lines = function(lines, speaker, on_done)
    inst.spoken[#inst.spoken + 1] = { speaker = speaker, lines = lines }
    if lines and #lines > 0 then
      inst.dialog:say(speaker or inst.player_id, lines[1])
    end
    if on_done then on_done() end
    return true
  end
  inst.talk_calls = {}
  inst.play_talk_node = function(_, npc_id, node_id)
    inst.talk_calls[#inst.talk_calls + 1] = { npc_id = npc_id, node_id = node_id }
    return true
  end
  inst.events_played = {}
  inst.play_event = function(_, ev_id)
    inst.events_played[#inst.events_played + 1] = ev_id
    return true, "event:" .. tostring(ev_id)
  end
  inst.apply_effects = function(self, eff)
    if eff and eff.set_flags then
      for k, v in pairs(eff.set_flags) do self.flags[k] = v end
    end
  end
  inst.filter_menu_items = function(_, items) return items end
  inst.open_modal = function(self, modal_id)
    return self.modal_play:open(modal_id, self)
  end
  inst.find_exit = function() return nil end
  inst.update_hover_cursor = function() end
  return inst
end

return function(adm, test, assert_eq)
  test("restart_game: resets all transient, UI, lock, flag, and world state", function()
    local inst = make_fixture(adm)

    -- Dirty every field that unified restart_game must clear.
    inst.dialog:say("hero", "Active line")
    inst.dialog.history = { { speaker = "hero", text = "old" } }
    inst.dialog.active_choices = { { text = "opt" } }
    inst.dialog.hovered_choice = 1
    inst.dialog.choice_callback = function() end
    inst.dialog.choice_anchor = { x = 10, y = 20 }

    inst.menu:open({ x = 500, y = 500, title = "M", items = { { label = "A" } }, inst = inst })
    inst.inventory = { "token_a" }
    inst.inventory_drawer:open(inst)
    inst.dock:open_modal("settings", inst)
    inst.ending_screen:open(inst, { title = "End", buttons = {} })
    inst.modal_play:open("modal_sign", inst)
    inst.expression_cut:register({ e1 = { id = "e1", who = "hero", label = "!" } })
    inst.expression_cut:trigger(inst, "e1")
    inst._expression_cut_log = { "old_cut" }

    inst.flags = { some_flag = true }
    inst._exit_blocked_count = { door_a = 3 }
    inst.hotspot_looks = { sign_a = 2 }
    inst.door_uses = { door_a = 1 }
    inst.door_log = { { event = "old" } }
    inst.pending_clicks = { { x = 10, y = 10 } }
    inst.pending_interact = { kind = "talk", id = "npc_a" }
    inst.active_talk_npc = "npc_a"
    inst.active_door = { id = "door_a", side = "back", phase = "door_say" }
    inst.hovered_choice = 2
    inst.hover_label = "Sign A"
    inst.hover_label_timer = 1.5
    inst.idle_input_timer = 12.0
    inst.no_input_timer_s = 15.0
    inst.transition = { to = "room_b" }
    inst.fade_alpha = 0.8
    inst._active_act_blocking = true
    inst._active_act_action = { kind = "act" }
    inst:lock_character("hero", "dirty_lock")

    -- Move to room_b and displace hero to confirm start room/pos/dir restoration.
    inst:start_room("room_b", { entry = { x = 900, y = 600 }, entry_dir = "back_left" })

    local pre_enter_snapshot = nil
    local on_enter_calls = 0
    inst.run_puzzle_on_enter = function(self, room_id)
      on_enter_calls = on_enter_calls + 1
      pre_enter_snapshot = {
        room_id = room_id,
        dialog_active = self.dialog.active,
        history_len = #self.dialog.history,
        flags_empty = next(self.flags) == nil,
      }
    end

    inst.dialog:begin_hold({ inst.player_id })
    local sid_before = (inst.dialog.session and inst.dialog.session.id) or 0
    assert_eq(inst:restart_game(), true)

    assert(pre_enter_snapshot ~= nil, "run_puzzle_on_enter must fire")
    assert_eq(on_enter_calls, 1)
    assert_eq(pre_enter_snapshot.room_id, "room_a")
    assert_eq(pre_enter_snapshot.dialog_active, false, "dialog must be inactive before on_enter")
    assert_eq(pre_enter_snapshot.history_len, 0, "dialog.history must be empty before on_enter")
    assert_eq(pre_enter_snapshot.flags_empty, true, "flags must be empty before on_enter")

    assert(sid_before > 0, "expected active dialog session before restart")
    assert(inst.dialog.session == nil or inst.dialog.session.closed, "dialog session must close on restart")
    assert_eq(inst.dialog.hold_active, false, "dialog hold must clear on restart")
    assert_eq(inst.dialog.active, false)
    assert_eq(#inst.dialog.history, 0)
    assert_eq(inst.dialog.active_choices, nil)
    assert_eq(inst.dialog.hovered_choice, nil)
    assert_eq(inst.dialog.choice_callback, nil)
    assert_eq(inst.dialog.choice_anchor, nil)
    assert_eq(inst.menu:is_open(), false)
    assert_eq(inst.inventory_drawer.open_state, false)
    assert_eq(inst.dock:is_modal_open(), false)
    assert_eq(inst.ending_screen:is_active(), false)
    assert_eq(inst.modal_play:is_open(), false)
    assert_eq(inst.expression_cut:is_active(), false)
    assert_eq(#inst._expression_cut_log, 0)
    assert_eq(inst.flags.some_flag, nil)
    assert_eq(#inst.inventory, 0)
    assert_eq(next(inst._exit_blocked_count), nil)
    assert_eq(next(inst.hotspot_looks), nil)
    assert_eq(next(inst.door_uses), nil)
    assert_eq(#inst.door_log, 0)
    assert_eq(#inst.pending_clicks, 0)
    assert_eq(inst.pending_interact, nil)
    assert_eq(inst.active_talk_npc, nil)
    assert_eq(inst.active_door, nil)
    assert_eq(inst.hovered_choice, nil)
    assert_eq(inst.hover_label, nil)
    assert_eq(inst.hover_label_timer, 0)
    assert_eq(inst.idle_input_timer, 0)
    assert_eq(inst.no_input_timer_s, 0)
    assert_eq(inst.transition, nil)
    assert_eq(inst.fade_alpha, 0)
    assert_eq(inst._active_act_blocking, false)
    assert_eq(inst._active_act_action, nil)
    assert(inst:assert_no_locks("after_restart"))

    assert_eq(inst.room.id, "room_a")
    assert_eq(inst:player().x, 320)
    assert_eq(inst:player().y, 520)
    assert_eq(inst:player().dir, "front_right")

    -- Explicit restart_opts override start room, position, and direction.
    assert_eq(inst:restart_game({ room_id = "room_b", entry = { x = 450, y = 550 }, entry_dir = "front_left" }), true)
    assert_eq(inst.room.id, "room_b")
    assert_eq(inst:player().x, 450)
    assert_eq(inst:player().y, 550)
    assert_eq(inst:player().dir, "front_left")
  end)

  test("click_dispatch: floor walk, push-lock refusal, NPC talk, hotspot look & door use", function()
    local inst = make_fixture(adm)
    inst:configure_click_dispatch({
      stand_near_px = 24,
      hover_click_duration = 2.0,
      two_step_turn_speed = 2,
      door_clips = { rattle = "door_rattle_clip", open = "door_open_clip", close = "door_close_clip" },
    })

    -- Floor click queues walk and sets click_mark.
    local ok_w, r_w = inst:dispatch_click(520, 560, "WALK")
    assert_eq(ok_w, true)
    assert_eq(r_w, "walk")
    assert(inst.click_mark ~= nil and inst.click_mark.x == 520 and inst.click_mark.y == 560)

    -- Push-lock refuses click identically to ADM core.
    inst:lock_character("hero", "lock_owner", { pop = false, push = true })
    local ok_lock, r_lock = inst:dispatch_click(600, 560, "WALK")
    assert_eq(ok_lock, false)
    assert_eq(r_lock, "push_locked")
    inst:unlock_character("hero", "lock_owner")

    -- Right-click on empty floor is a no-op.
    local ok_fr, r_fr = inst:dispatch_click(200, 620, "RIGHT")
    assert_eq(ok_fr, true)
    assert_eq(r_fr, "floor_right_noop")

    -- Right-click on hotspot opens context menu; clicks while open route to menu.
    local ok_m, r_m = inst:dispatch_click(520, 290, "RIGHT")
    assert_eq(ok_m, true)
    assert_eq(r_m, "menu_open:sign_a")
    assert_eq(inst.menu:is_open(), true)
    local ok_mc, r_mc = inst:dispatch_click(10, 10, "WALK")
    assert_eq(ok_mc, true)
    assert(tostring(r_mc):find("^menu:"), "click while menu open must route to menu, got: " .. tostring(r_mc))
    assert_eq(inst.menu:is_open(), false)

    -- Hotspot look increments hotspot_looks (far -> near).
    local ok_l1, r_l1 = inst:dispatch_click(520, 290, "LOOK")
    assert_eq(ok_l1, true)
    assert_eq(r_l1, "look:sign_a")
    assert_eq(inst.hotspot_looks.sign_a, 1)
    inst:player().queue:update(0.05, inst)
    assert_eq(inst.spoken[#inst.spoken].lines[1], "A wooden sign.")
    inst.dialog:finish()

    -- Door USE increments door_uses and queues rattle + say sequence.
    local ok_d, r_d = inst:dispatch_click(1060, 360, "USE")
    assert_eq(ok_d, true)
    assert_eq(r_d, "use:door_a")
    assert_eq(inst.door_uses.door_a, 1)

    -- NPC click cancels pending door interaction and queues talk.
    local npc = inst.actors.npc_a
    local ok_t, r_t = inst:dispatch_click(npc.x, npc.y - 40, "LEFT")
    assert_eq(ok_t, true)
    assert_eq(r_t, "talk:npc_a")
    assert_eq(inst.pending_interact.kind, "talk")
    assert_eq(inst.pending_interact.id, "npc_a")

    -- stop_player_for_menu cancels pending interact and closes active door.
    local closed_doors = 0
    inst:configure_click_dispatch({
      close_all_open_doors = function() closed_doors = closed_doors + 1 end,
    })
    inst.active_door = { id = "door_a", side = "back", phase = "door_say" }
    inst:stop_player_for_menu()
    assert_eq(inst.pending_interact, nil)
    assert_eq(inst.active_door, nil)
    assert_eq(closed_doors, 1)
  end)

  test("click_dispatch: execute_menu_item actions & exported helpers", function()
    local inst = make_fixture(adm)
    inst:configure_click_dispatch({ stand_near_px = 24 })

    local sign_hit = { kind = "hotspot", target = inst.room.hotspots[1] }
    local door_hit = { kind = "hotspot", target = inst.room.hotspots[2] }
    local npc_hit = { kind = "actor", target = inst.actors.npc_a }

    -- Actor look
    local ok_la, r_la = inst:execute_menu_item({ action = "look" }, npc_hit)
    assert_eq(ok_la, true)
    assert_eq(r_la, "look_actor:npc_a")
    inst.dialog:finish()

    -- Hotspot say with set_flags effect
    local ok_s, r_s = inst:execute_menu_item({
      label = "Read",
      action = "say",
      lines = { "Neutral note." },
      set_flags = { read_sign = true },
    }, sign_hit)
    assert_eq(ok_s, true)
    assert_eq(r_s, "menu_say:sign_a")
    for _ = 1, 120 do
      inst:update(0.05, false)
      if inst.flags.read_sign then break end
    end
    assert_eq(inst.flags.read_sign, true)
    inst.dialog:finish()

    -- Hotspot open delegates to USE click
    local ok_o, r_o = inst:execute_menu_item({ action = "open" }, door_hit)
    assert_eq(ok_o, true)
    assert_eq(r_o, "use:door_a")

    -- Event action (immediate, no walk)
    local ok_ev, r_ev = inst:execute_menu_item({ action = "event", event_id = "ev_sign" }, sign_hit)
    assert_eq(ok_ev, true)
    assert_eq(r_ev, "event:ev_sign")
    assert_eq(inst.events_played[1], "ev_sign")

    -- Modal action (immediate, no walk)
    local ok_md = inst:execute_menu_item({ action = "modal", modal_id = "modal_sign" }, sign_hit)
    assert_eq(ok_md, true)
    assert_eq(inst.modal_play:is_open(), true)
    inst.modal_play:close("done", inst)

    -- Unknown action fails cleanly
    local ok_u, r_u = inst:execute_menu_item({ action = "bogus" }, sign_hit)
    assert_eq(ok_u, false)
    assert_eq(r_u, "unknown_action")

    -- Exported pure helpers
    assert_eq(click_dispatch_mod.hub_side("front_right"), "right")
    assert_eq(click_dispatch_mod.hub_side("back_left"), "left")
    local npc_def = click_dispatch_mod.find_npc_def(inst, "npc_a")
    assert(npc_def ~= nil and npc_def.id == "npc_a")
  end)

  test("click_dispatch: right click selects exit choice and blocks radial menu while choices are open", function()
    local inst = make_fixture(adm)
    inst:start_room("room_a")
    inst:configure_click_dispatch({})
    local npc = inst.actors.npc_a
    local picked = nil

    -- 1. Open choices WITH an exit = true item (filtered through filter_items)
    inst.flags.can_leave = true
    inst.dialog:ask({
      { say = "Topic A", next = "a" },
      { say = "Locked Exit", next = "x", exit = true, requires = { flags = { "missing_flag" } } },
      { say = "Leave", next = "bye", exit = true, requires = { flags = { "can_leave" } } },
    }, function(idx, ch)
      picked = { idx = idx, ch = ch }
    end, { speaker = "hero" })
    assert_eq(#inst.dialog.active_choices, 2)
    assert_eq(inst.dialog.active_choices[2].exit, true)

    -- Right click on the NPC (where radial menu would normally open) selects the exit choice instead
    local ok, reason = inst:dispatch_click(npc.x, npc.y - 30, "RIGHT")
    assert_eq(ok, true)
    assert_eq(reason, "choice_exit:2")
    assert_eq(inst.menu:is_open(), false)
    assert(picked ~= nil and picked.idx == 2 and picked.ch.say == "Leave")
    assert_eq(inst.dialog.active_choices, nil)

    -- 2. Open choices WITHOUT an exit item -> right click does nothing and does NOT open radial menu
    inst.dialog:finish()
    picked = nil
    inst.dialog:ask({
      { say = "Option 1", next = "a" },
      { say = "Option 2", next = "b" },
    }, function(idx, ch)
      picked = { idx = idx, ch = ch }
    end, { speaker = "hero" })
    local ok2, reason2 = inst:dispatch_click(npc.x, npc.y - 30, "RIGHT")
    assert_eq(ok2, true)
    assert_eq(reason2, "choice_waiting")
    assert_eq(inst.menu:is_open(), false)
    assert_eq(picked, nil)
    assert_eq(#inst.dialog.active_choices, 2)

    -- 3. No choices open -> right click on NPC opens radial menu as before
    inst.dialog:finish()
    local ok3, reason3 = inst:dispatch_click(npc.x, npc.y - 30, "RIGHT")
    assert_eq(ok3, true)
    assert_eq(reason3, "menu_open:npc_a")
    assert_eq(inst.menu:is_open(), true)
  end)
end
