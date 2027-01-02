-- tests/test_locks.lua — Headless tests for owner-keyed queue locks, halt,
-- overlay participant locks, player/NPC parity, unified autonomy, and HUD readout.
-- Uses only neutral fixture data.

local actor_mod = require("modules.actor")
local actions_mod = require("modules.actions")
local ActionQueue = require("modules.action_queue")
local dialog_mod = require("modules.dialog")
local menu_mod = require("modules.menu")
local cutscene_mod = require("modules.cutscene")
local modal_play_mod = require("modules.modal_play")
local intro_card_mod = require("modules.intro_card")
local dock_mod = require("modules.dock")
local inventory_mod = require("modules.inventory")
local ending_screen_mod = require("modules.ending_screen")
local puzzle_mod = require("modules.puzzle")
local layers_mod = require("modules.layers")

local function make_dbg()
  local logs = {}
  return {
    logs = logs,
    info = function(_, msg) logs[#logs + 1] = tostring(msg) end,
    warn = function(_, msg) logs[#logs + 1] = tostring(msg) end,
  }
end

local function make_action(kind, dur, opts)
  opts = opts or {}
  local act = {
    kind = kind,
    category = opts.category or "body",
    uninterruptible = opts.uninterruptible or false,
    elapsed = 0,
    started = false,
    cancelled = false,
    done = false,
  }
  function act:start()
    self.started = true
  end
  function act:update(dt)
    self.elapsed = self.elapsed + dt
    if self.elapsed >= dur then
      self.done = true
      return "done"
    end
    return "running"
  end
  function act:cancel()
    self.cancelled = true
  end
  return act
end

local function make_actor(id, x, y, autonomy_mode, extra)
  local def = {
    id = id,
    name = id,
    x = x or 200,
    y = y or 500,
    dir = "front_left",
    speed = 120,
    autonomy = autonomy_mode or "wallpaper",
    motions = {
      idle_front_left = { frames = 4, fps = 12, loop = true },
      walk_front_left = { frames = 4, fps = 12, loop = true },
      walk_front_right = { frames = 4, fps = 12, loop = true },
      walk_back_left = { frames = 4, fps = 12, loop = true },
      talk_front_left = { frames = 4, fps = 12, loop = true },
    },
  }
  if extra then
    for k, v in pairs(extra) do def[k] = v end
  end
  return actor_mod.new(def)
end

local function make_inst(adm)
  local dbg = make_dbg()
  local inst = adm.new({ debug_output_title = "Debug Output: locks-test", show_debug = false })
  inst.dbg = dbg
  inst.room = {
    id = "room_a",
    width = 1280,
    height = 720,
    walk_area = { { 100, 350 }, { 1180, 350 }, { 1180, 680 }, { 100, 680 } },
    spawns = {
      { id = "hero", x = 300, y = 520, dir = "front_left" },
      { id = "npc_a", x = 600, y = 520, dir = "front_left" },
      { id = "npc_b", x = 900, y = 520, dir = "front_left" },
    },
  }
  inst.rooms = {
    room_a = inst.room,
    room_b = {
      id = "room_b",
      width = 1280,
      height = 720,
      walk_area = { { 100, 350 }, { 1180, 350 }, { 1180, 680 }, { 100, 680 } },
      spawns = {
        { id = "hero", x = 400, y = 520, dir = "front_right" },
      },
    },
  }
  inst.actor_defs = {
    hero = { id = "hero", name = "Hero", autonomy = "manual", speed = 120, motions = make_actor("hero").motions },
    npc_a = { id = "npc_a", name = "NPC A", autonomy = "wallpaper", speed = 120, motions = make_actor("npc_a").motions },
    npc_b = { id = "npc_b", name = "NPC B", autonomy = "wallpaper", speed = 120, motions = make_actor("npc_b").motions },
  }
  inst.player_id = "hero"
  inst.actors = {
    hero = make_actor("hero", 300, 520, "manual"),
    npc_a = make_actor("npc_a", 600, 520, "wallpaper"),
    npc_b = make_actor("npc_b", 900, 520, "wallpaper"),
  }
  inst.actors.hero.queue.dbg = dbg
  inst.actors.npc_a.queue.dbg = dbg
  inst.actors.npc_b.queue.dbg = dbg
  inst.dialog = dialog_mod.new(inst)
  inst.dialogue = inst.dialog
  inst.menu = menu_mod.new({ screen_w = 1280, screen_h = 720, inst = inst })
  inst.cutscene = cutscene_mod.new({ inst = inst })
  inst.modal_play = modal_play_mod.new({ inst = inst })
  inst.intro_card = intro_card_mod.new({})
  inst.intro_card.inst = inst
  inst.dock = dock_mod.new({})
  inst.inventory_drawer = inventory_mod.new({})
  inst.ending_screen = ending_screen_mod.new()
  return inst, dbg
end

return function(adm, test, assert_eq)
  test("locks: owner-keyed pop-lock finishes current action and holds queue until all owners unlock", function()
    local dbg = make_dbg()
    local q = ActionQueue.new({ actor_id = "hero", dbg = dbg })
    local a1 = make_action("step1", 0.2)
    local a2 = make_action("step2", 0.2)
    assert(q:push({ a1 }))
    assert(q:push({ a2 }))

    -- Start step1
    assert_eq(q:update(0.05, { dbg = dbg }), "running")
    assert_eq(a1.started, true)
    assert_eq(a2.started, false)

    -- Two owners pop-lock
    assert(q:lock_pop("owner_a"))
    assert(q:lock_pop("owner_b"))
    assert_eq(q:is_pop_locked(), true)

    -- step1 finishes, step2 must NOT start
    local st = q:update(0.2, { dbg = dbg })
    assert_eq(a1.done, true, "current action must finish under pop-lock")
    assert_eq(a2.started, false, "queued action must stay held under pop-lock")
    assert_eq(st, "pop_locked")

    -- Releasing only owner_a must keep lock held
    assert(q:unlock_pop("owner_a"))
    assert_eq(q:is_pop_locked(), true, "second owner must remain locked")
    assert_eq(q:update(0.1, { dbg = dbg }), "pop_locked")
    assert_eq(a2.started, false)

    -- Releasing owner_b resumes queued step2
    assert(q:unlock_pop("owner_b"))
    assert_eq(q:is_pop_locked(), false)
    assert_eq(q:update(0.05, { dbg = dbg }), "running")
    assert_eq(a2.started, true, "queued action must start once all owners unlock")
  end)

  test("locks: owner-keyed push-lock refuses mutators with debug log and allows owners", function()
    local dbg = make_dbg()
    local ctx = { dbg = dbg }
    local q = ActionQueue.new({ actor_id = "npc_a", dbg = dbg })
    assert(q:push({ make_action("walk", 1.0) }))
    q:update(0.05, ctx)

    assert(q:lock_push("owner_a"))
    assert(q:lock_push("owner_b"))
    assert_eq(q:is_push_locked(), true)
    assert_eq(q:is_push_locked("owner_a"), false)
    assert_eq(q:is_push_locked("intruder"), true)

    local before = #dbg.logs
    local ops = {
      { q:push({ make_action("x", 0.1) }) },
      { q:push_front({ make_action("x", 0.1) }, ctx) },
      { q:replace_category("body", { make_action("x", 0.1) }, ctx) },
      { q:cancel_category("body", ctx) },
      { q:clear(ctx) },
      { q:halt(ctx) },
    }
    for i, res in ipairs(ops) do
      assert_eq(res[1], false, "op #" .. i .. " must return false while push-locked")
      assert_eq(res[2], "push_locked", "op #" .. i .. " must return push_locked")
    end
    assert_eq(#dbg.logs, before + 6, "each refused op must emit one debug log line")

    -- Owner bypass succeeds
    assert(q:push({ make_action("owned", 0.2) }, { by = "owner_a", ctx = ctx }))

    -- Unlocking only owner_a leaves owner_b enforced
    assert(q:unlock_push("owner_a"))
    assert_eq(q:is_push_locked("owner_a"), true)
    assert_eq(q:is_push_locked("owner_b"), false)
    local ok_after, err_after = q:push({ make_action("bad", 0.1) }, { by = "owner_a", ctx = ctx })
    assert_eq(ok_after, false)
    assert_eq(err_after, "push_locked")

    -- Unlocking owner_b restores normal access
    assert(q:unlock_push("owner_b"))
    assert_eq(q:is_push_locked(), false)
    assert(q:push({ make_action("ok", 0.1) }))
  end)

  test("locks: halt stops immediately, preserves queue unless clear, respects uninterruptible/force", function()
    local inst = make_inst(adm)
    local hero = inst:player()
    local a1 = make_action("walk", 2.0)
    local a2 = make_action("follow_up", 1.0)
    hero:set_state("walk", "front_left")
    assert(hero.queue:push({ a1 }))
    assert(hero.queue:push({ a2 }))
    hero.queue:update(0.05, inst)
    assert_eq(a1.started, true)

    -- Halt keeps queued follow_up and sets hero idle
    local ok, stopped = hero:halt(inst)
    assert_eq(ok, true)
    assert_eq(stopped, 1)
    assert_eq(a1.cancelled, true)
    assert_eq(hero.state, "idle")
    assert_eq(#hero.queue.groups, 1, "queued item must remain after halt without clear")

    -- Advance: follow_up runs
    hero.queue:update(0.05, inst)
    assert_eq(a2.started, true)

    -- Halt with clear = true removes queued items too
    assert(hero.queue:push({ make_action("queued", 1.0) }))
    local ok_c, stopped_c = hero:halt(inst, { clear = true })
    assert_eq(ok_c, true)
    assert_eq(stopped_c, 1)
    assert_eq(#hero.queue.groups, 0, "halt with clear=true must empty queue")

    -- Uninterruptible action requires force = true
    local u = make_action("cutscene_pose", 2.0, { uninterruptible = true })
    assert(hero.queue:push({ u }))
    hero.queue:update(0.05, inst)
    local ok_u1, stopped_u1 = hero:halt(inst)
    assert_eq(ok_u1, true)
    assert_eq(stopped_u1, 0, "uninterruptible action must survive non-forced halt")
    assert_eq(u.cancelled, false)

    local ok_u2, stopped_u2 = hero:halt(inst, { force = true })
    assert_eq(ok_u2, true)
    assert_eq(stopped_u2, 1, "force=true must halt uninterruptible action")
    assert_eq(u.cancelled, true)
  end)

  test("locks: player click walk refused while push-locked", function()
    local inst, dbg = make_inst(adm)
    inst:lock_character("hero", "test_lock", { pop = false, push = true })
    local before = #dbg.logs
    local ok, err = inst:dispatch_click(500, 560, "WALK")
    assert_eq(ok, false)
    assert_eq(err, "push_locked")
    assert_eq(#dbg.logs, before + 1, "refused click must log one debug line")
    inst:unlock_character("hero", "test_lock")
    assert(inst:assert_no_locks("after_click"))
  end)

  test("locks: overlay participant locks & clean release across all overlays", function()
    local inst = make_inst(adm)

    -- 1. Dialog locks speaker + target; uninvolved npc_b stays unlocked
    inst.dialog:say("hero", "Hello.", { target = "npc_a" })
    assert_eq(inst:is_actor_locked("hero"), true)
    assert_eq(inst:is_actor_locked("npc_a"), true)
    assert_eq(inst:is_actor_locked("npc_b"), false, "uninvolved NPC must remain unlocked")
    inst.dialog:finish()
    assert(inst:assert_no_locks("dialog"))

    -- 2. Menu locks player + target actor
    assert(inst.menu:open({
      x = 600,
      y = 500,
      title = "Actions",
      target = { kind = "actor", target = inst.actors.npc_a },
      items = { { id = "look", label = "Look" } },
      inst = inst,
    }))
    assert_eq(inst:is_actor_locked("hero"), true)
    assert_eq(inst:is_actor_locked("npc_a"), true)
    assert_eq(inst:is_actor_locked("npc_b"), false)
    inst.menu:close()
    assert(inst:assert_no_locks("menu"))

    -- 3. Modal play locks player only
    inst.modal_play:register({ id = "closeup_a", hotspots = {} })
    assert(inst.modal_play:open("closeup_a", inst))
    assert_eq(inst:is_actor_locked("hero"), true)
    assert_eq(inst:is_actor_locked("npc_a"), false)
    inst.modal_play:close("done", inst)
    assert(inst:assert_no_locks("modal_play"))

    -- 4. Intro card locks player + shown character (trigger and preview)
    inst.intro_card:register({ { id = "npc_a", name = "NPC A", style = "wide" } })
    local ok_ic = inst.intro_card:try_trigger(inst, "npc_a")
    assert_eq(ok_ic, true)
    assert_eq(inst:is_actor_locked("hero"), true)
    assert_eq(inst:is_actor_locked("npc_a"), true)
    assert_eq(inst:is_actor_locked("npc_b"), false)
    inst.intro_card:finish(true)
    assert(inst:assert_no_locks("intro_card_trigger"))

    local ok_pv = inst.intro_card:preview(inst, "npc_a")
    assert_eq(ok_pv, true)
    assert_eq(inst:is_actor_locked("hero"), true)
    assert_eq(inst:is_actor_locked("npc_a"), true)
    inst.intro_card:finish(false)
    assert(inst:assert_no_locks("intro_card_preview"))

    -- 5. Cutscene locks participants (or player if omitted)
    assert(inst.cutscene:start({
      id = "cs_a",
      participants = { "npc_a", "npc_b" },
      steps = { { id = "s1", pause = 1.0 } },
    }, { inst = inst }))
    assert_eq(inst:is_actor_locked("hero"), false)
    assert_eq(inst:is_actor_locked("npc_a"), true)
    assert_eq(inst:is_actor_locked("npc_b"), true)
    inst.cutscene:skip()
    assert(inst:assert_no_locks("cutscene"))

    -- 6. Dock modal locks player only
    inst.dock:open_modal("settings", inst)
    assert_eq(inst:is_actor_locked("hero"), true)
    assert_eq(inst:is_actor_locked("npc_a"), false)
    inst.dock:close_modal()
    assert(inst:assert_no_locks("dock_modal"))

    -- 7. Inventory drawer locks player only (close + reset_ui)
    inst.inventory = { "key_a" }
    assert(inst.inventory_drawer:open(inst))
    assert_eq(inst:is_actor_locked("hero"), true)
    assert_eq(inst:is_actor_locked("npc_a"), false)
    inst.inventory_drawer:close(inst)
    assert(inst:assert_no_locks("inventory_close"))
    assert(inst.inventory_drawer:open(inst))
    assert_eq(inst:is_actor_locked("hero"), true)
    inst.inventory_drawer:reset_ui()
    assert(inst:assert_no_locks("inventory_reset"))

    -- 8. Ending screen locks everyone
    assert(inst.ending_screen:open(inst, { title = "End", buttons = {} }))
    assert_eq(inst:is_actor_locked("hero"), true)
    assert_eq(inst:is_actor_locked("npc_a"), true)
    assert_eq(inst:is_actor_locked("npc_b"), true)
    inst.ending_screen:close(inst)
    assert(inst:assert_no_locks("ending_screen"))

    -- 9. Room transition locks everyone and unlocks on completion
    assert(inst:begin_room_transition({ to = "room_b" }, { fade_out = 0.1, fade_in = 0.1 }))
    assert_eq(inst:is_actor_locked("hero"), true)
    assert_eq(inst:is_actor_locked("npc_a"), true)
    for _ = 1, 30 do
      inst:update(0.02, false)
      if not inst:is_transitioning() then break end
    end
    assert_eq(inst.room.id, "room_b")
    assert(inst:assert_no_locks("transition_done"))
  end)

  test("locks: player and NPC parity + unified idle_roam autonomy", function()
    local inst = make_inst(adm)
    local methods = {
      "lock_pop", "unlock_pop", "is_pop_locked",
      "lock_push", "unlock_push", "is_push_locked",
      "lock", "unlock", "is_locked", "locks_summary", "halt",
    }
    for _, m in ipairs(methods) do
      assert_eq(type(inst.actors.hero[m]), "function", "player missing " .. m)
      assert_eq(type(inst.actors.npc_a[m]), "function", "npc missing " .. m)
    end

    -- Unified idle_roam registers on both player and NPC with identical timeout behavior
    local hero_roams, npc_roams = 0, 0
    inst.autonomy:register_actor(inst.actors.hero, {
      mode = "idle_roam",
      idle_timeout_s = 1.0,
      walk_chance = 0.0,
      idle_pools = { plain = { front = { "idle_front_left" } } },
      on_roam = function() hero_roams = hero_roams + 1 end,
    })
    inst.autonomy:register_actor(inst.actors.npc_a, {
      mode = "idle_roam",
      idle_timeout_s = 1.0,
      walk_chance = 0.0,
      idle_pools = { plain = { front = { "idle_front_left" } } },
      on_roam = function() npc_roams = npc_roams + 1 end,
    })

    -- Lock only hero; npc_a must still roam after timeout while hero stays paused
    inst:lock_character("hero", "test_parity")
    for _ = 1, 15 do inst.autonomy:update(0.1) end
    assert_eq(hero_roams, 0, "locked player must not roam")
    assert(npc_roams >= 1, "unlocked NPC must continue idle_roam")

    -- Unlock hero; touch_input resets timer, then roaming fires for hero too
    inst:unlock_character("hero", "test_parity")
    inst.autonomy:touch_input("hero")
    inst.autonomy:update(0.5)
    assert_eq(hero_roams, 0, "touch_input must reset idle_roam timer")
    inst.autonomy:update(0.6)
    assert(hero_roams >= 1, "unlocked player must roam after idle timeout")
    assert(inst:assert_no_locks("parity"))
  end)

  test("locks: declarative halt/lock/unlock commands & F10 HUD readout", function()
    local inst = make_inst(adm)
    inst._puzzle_on_enter = {
      room_a = {
        {
          lock = { who = "npc_a", owner = "scene_1" },
          halt = { who = "npc_a", by = "scene_1" },
        },
      },
    }
    puzzle_mod.run_on_enter(inst, "room_a")
    assert_eq(inst:is_actor_locked("npc_a"), true)
    assert_eq(inst:is_actor_locked("npc_b"), false)

    -- F10 detail HUD shows active lock holders
    inst.layers.system_mode = "detail"
    local lines = {}
    local g_spy = {
      fill = function() end,
      rect = function() end,
      text = function(_, _, s) lines[#lines + 1] = tostring(s) end,
    }
    layers_mod.draw_system_stats(g_spy, 1280, 720, nil, inst)
    local joined = table.concat(lines, "\n")
    assert(joined:find("npc_a: pop=scene_1 push=scene_1", 1, true), "HUD must display active lock entry, got: " .. joined)

    -- Dialog step unlocks npc_a cleanly
    inst.scripts = inst.scripts or {}
    inst.scripts.unlock_test = {
      { unlock = { who = "npc_a", owner = "scene_1" } },
    }
    inst.dialog:play("unlock_test")
    assert_eq(inst:is_actor_locked("npc_a"), false)
    assert(inst:assert_no_locks("after_unlock_step"))

    -- HUD reports none when unlocked
    lines = {}
    layers_mod.draw_system_stats(g_spy, 1280, 720, nil, inst)
    assert(table.concat(lines, "\n"):find("locks: (none)", 1, true), "HUD must display locks: (none)")
  end)

  test("locks: dialog hold keeps participants pop+push locked across line chains and choices", function()
    local inst = make_inst(adm)
    inst.active_talk_npc = "npc_a"
    local function has_dialog_pop_push(actor)
      local s = actor.queue:locks_summary()
      local has_pop, has_push = false, false
      for _, v in ipairs(s.pop or {}) do if v == "dialog" then has_pop = true end end
      for _, v in ipairs(s.push or {}) do if v == "dialog" then has_push = true end end
      return has_pop and has_push
    end

    -- 1. Hold stays active across finish() -> ask(speaker=player) -> long wait
    inst.dialog:begin_hold({ "hero", "npc_a" })
    inst.dialog:say("npc_a", "Line 1", {
      keep_hold = true,
      on_done = function()
        -- Participants must remain locked during handoff before ask()
        assert_eq(has_dialog_pop_push(inst.actors.hero), true)
        assert_eq(has_dialog_pop_push(inst.actors.npc_a), true)
        assert_eq(inst:is_actor_locked("npc_b"), false)
        inst.dialog:ask({ { label = "Option 1" }, { label = "Bye" } }, function()
          inst.active_talk_npc = nil
          inst.dialog:finish({ release_hold = true })
        end, { speaker = "hero" })
      end,
    })
    assert_eq(has_dialog_pop_push(inst.actors.hero), true)
    assert_eq(has_dialog_pop_push(inst.actors.npc_a), true)
    assert_eq(inst:is_actor_locked("npc_b"), false)
    inst.dialog:advance() -- triggers finish() -> on_done -> ask()
    assert_eq(has_dialog_pop_push(inst.actors.hero), true)
    assert_eq(has_dialog_pop_push(inst.actors.npc_a), true)
    assert_eq(inst:is_actor_locked("npc_b"), false)
    -- Simulate waiting 300s at the choice list
    for _ = 1, 300 do
      inst.dialog:update(1)
    end
    assert_eq(has_dialog_pop_push(inst.actors.hero), true)
    assert_eq(has_dialog_pop_push(inst.actors.npc_a), true)
    inst.dialog:choose(2)
    assert(inst:assert_no_locks("after_hold_choice_end"))

    -- 2. active_talk_npc keeps NPC locked during ask() even without explicit begin_hold
    inst.active_talk_npc = "npc_a"
    inst.dialog:ask({ { label = "Stay" } }, nil, { speaker = "hero" })
    assert_eq(has_dialog_pop_push(inst.actors.hero), true)
    assert_eq(has_dialog_pop_push(inst.actors.npc_a), true)
    assert_eq(inst:is_actor_locked("npc_b"), false)
    inst.dialog:finish({ release_hold = true })
    inst.active_talk_npc = nil
    assert(inst:assert_no_locks("after_active_talk_npc_finish"))

    -- 3. load_state releases an active conversation hold cleanly
    local snap = inst:save_state()
    inst.active_talk_npc = "npc_a"
    inst.dialog:begin_hold({ "hero", "npc_a" })
    inst.dialog:ask({ { label = "Mid" } }, nil, { speaker = "hero" })
    assert_eq(has_dialog_pop_push(inst.actors.npc_a), true)
    local ok_load, err_load = inst:load_state(snap)
    assert(ok_load, tostring(err_load))
    assert(inst:assert_no_locks("after_load_state_mid_dialog"))
  end)
end
