-- tests_for_repo/test_lock_lifetime.lua — Neutral ADM structural lock lifetime test.
-- Run with:
--   LUA_PATH="plugins/local/adm/?.lua;plugins/local/adm/?/init.lua;;" luajit tests_for_repo/test_lock_lifetime.lua

local adm = require("init")

local function assert_clean(inst, label)
  local ok_l, msg_l = inst:assert_no_locks(label)
  assert(ok_l, tostring(msg_l))
  local ok_w, msg_w = inst:assert_no_watchdog_releases(label)
  assert(ok_w, tostring(msg_w))
end

local function make_inst()
  local inst = adm.new({ show_debug = false })
  inst.click_refusal_log_path = "/tmp/adm_test_lock_lifetime_" .. tostring(math.random(100000, 999999)) .. ".log"
  inst:load_data({
    pack = { id = "t_lock_lifetime", title = "Test", player_id = "hero", start_room = "r1" },
    rooms = {
      {
        id = "r1",
        width = 800,
        height = 600,
        walk_area = { { 50, 300 }, { 750, 300 }, { 750, 550 }, { 50, 550 } },
        spawns = {
          { id = "hero", x = 300, y = 420, dir = "front_right" },
          { id = "npc",  x = 500, y = 420, dir = "front_left" },
        },
      },
      {
        id = "r2",
        width = 800,
        height = 600,
        walk_area = { { 50, 300 }, { 750, 300 }, { 750, 550 }, { 50, 550 } },
        spawns = {
          { id = "hero", x = 200, y = 420, dir = "front_right" },
        },
      },
    },
    actors = {
      hero = { id = "hero", name = "Hero", speed = 200 },
      npc  = { id = "npc",  name = "NPC",  speed = 200 },
    },
  })
  return inst
end

local function step_s(inst, s)
  local n = math.max(1, math.floor(s * 60 + 0.5))
  for _ = 1, n do inst:world_tick(1 / 60) end
end

-- 1. Default finish() releases locks
do
  local inst = make_inst()
  inst.dialog:begin_hold({ "hero", "npc" })
  inst:say("hero", "hello", { timeout = false })
  assert(inst:is_actor_locked("hero") and inst:is_actor_locked("npc"))
  inst.dialog:finish()
  assert_clean(inst, "default_finish")
  print("[OK] 1. default finish releases locks")
end

-- 2. cancel() suppresses stale on_done and releases locks
do
  local inst = make_inst()
  local fired = false
  inst.dialog:begin_hold({ "hero", "npc" })
  inst:say("hero", "hi", { timeout = false, keep_hold = true, on_done = function() fired = true end })
  inst.dialog:cancel()
  assert(not fired, "stale on_done must not fire on cancel")
  assert_clean(inst, "cancel")
  print("[OK] 2. cancel releases locks and skips stale callback")
end

-- 3. keep_hold callback error and dropped continuation auto-release
do
  local inst = make_inst()
  inst.dialog:begin_hold({ "hero", "npc" })
  inst:say("hero", "err", { timeout = false, keep_hold = true, on_done = function() error("boom") end })
  inst.dialog:finish()
  assert_clean(inst, "on_done_error")

  inst.dialog:begin_hold({ "hero", "npc" })
  inst:say("hero", "drop", { timeout = false, keep_hold = true, on_done = function() end })
  inst.dialog:finish()
  assert_clean(inst, "on_done_drop")

  inst.dialog:begin_hold({ "hero", "npc" })
  inst:ask({ { text = "a" } }, function() error("choice boom") end, { keep_hold = true })
  inst.dialog:choose(1)
  assert_clean(inst, "choice_error")

  inst.dialog:begin_hold({ "hero", "npc" })
  inst:ask({ { text = "a" } }, function() end, { keep_hold = true })
  inst.dialog:choose(1)
  assert_clean(inst, "choice_drop")
  print("[OK] 3. keep_hold error & dropped continuation auto-release")
end

-- 4. Stale session cannot release newer session locks
do
  local inst = make_inst()
  local t1 = inst.dialog:begin_chain()
  inst.dialog:begin_hold({ "hero", "npc" })
  local s1 = inst.dialog.session.id
  inst:say("hero", "s1", { timeout = false, keep_hold = true, session_token = t1 })

  local t2 = inst.dialog:begin_chain()
  inst.dialog:begin_hold({ "hero", "npc" })
  inst:say("hero", "s2", { timeout = false, keep_hold = true, session_token = t2 })

  assert(inst.dialog:end_chain(t1) == false)
  assert(inst.dialog:end_hold(s1) == false or inst:is_actor_locked("hero"))
  assert(inst:is_actor_locked("hero") and inst:is_actor_locked("npc"))
  inst.dialog:cancel()
  assert_clean(inst, "stale_session")
  print("[OK] 4. stale session isolation")
end

-- 5. Transition start_room error releases transition lock
do
  local inst = make_inst()
  local orig = inst.start_room
  inst:begin_room_transition({ to = "r2" })
  inst.start_room = function() error("start_room boom") end
  step_s(inst, 0.5)
  inst.start_room = orig
  assert(not inst:is_transitioning())
  assert_clean(inst, "transition_error")
  print("[OK] 5. transition start_room error releases lock")
end

-- 6. Custom script locks survive dialog cancel
do
  local inst = make_inst()
  inst:apply_lock_spec({ who = "hero", owner = "custom_owner", pop = true, push = true })
  inst:say("hero", "custom", { timeout = false })
  inst.dialog:cancel()
  assert(inst:is_actor_locked("hero"))
  inst:apply_unlock_spec({ who = "hero", owner = "custom_owner", pop = true, push = true })
  assert_clean(inst, "custom_lock")
  print("[OK] 6. custom script locks preserved")
end

-- 7. Watchdog alarm helper catches orphaned lock release
do
  local inst = make_inst()
  inst.stuck_lock_release_s = 0.2
  inst:player():lock("dialog")
  step_s(inst, 0.4)
  assert(#inst:get_watchdog_releases() == 1)
  local ok_w = inst:assert_no_watchdog_releases("orphan")
  assert(not ok_w)
  print("[OK] 7. watchdog alarm assertion helper")
end

print("TEST_LOCK_LIFETIME_OK")
