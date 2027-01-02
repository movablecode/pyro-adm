-- tests_for_repo/check_talk_turn.lua
-- Neutral ADM-only unit/integration check for turn-before-talk default behavior.
-- Zero game-specific IDs, paths, or localized strings.
package.path = "plugins/local/adm/?.lua;plugins/local/adm/?/init.lua;?.lua;?/init.lua;" .. package.path
local ADM = require("init")
local dialog_chain = require("modules.dialog_chain")

local function make_actor(id, x, y, dir, with_turns)
  local motions = {
    M_IDLE_FRONT_LEFT = { frames = 4, fps = 10, loop = true, allow_flip = true },
    M_IDLE_BACK_LEFT  = { frames = 4, fps = 10, loop = true, allow_flip = true },
  }
  if with_turns then
    motions.M_TURN_FL_TO_BL = { frames = 6, fps = 30, loop = false, allow_flip = true }
    motions.M_TURN_BL_TO_FL = { frames = 6, fps = 30, loop = false, allow_flip = true }
    motions.M_TURN_BL_TO_BR = { frames = 6, fps = 30, loop = false, allow_flip = true }
    motions.M_TURN_FL_TO_FR = { frames = 6, fps = 30, loop = false, allow_flip = true }
  end
  return {
    id = id,
    name = id,
    x = x,
    y = y,
    dir = dir,
    motions = motions,
  }
end

local function make_game(with_turns)
  local inst = ADM.new({ show_debug = false })
  inst:load_data({
    pack = { id = "neutral_test", title = "Test", player_id = "hero", start_room = "r1" },
    rooms = {
      {
        id = "r1",
        width = 1280,
        height = 720,
        walk_area = { { 100, 300 }, { 1180, 300 }, { 1180, 680 }, { 100, 680 } },
        spawns = {
          { id = "hero", x = 300, y = 500, dir = "back_left" },
          { id = "npc", x = 500, y = 500, dir = "back_right" },
        },
      },
    },
    actors = {
      hero = make_actor("hero", 300, 500, "back_left", with_turns),
      npc  = make_actor("npc", 500, 500, "back_right", with_turns),
    },
    scripts = {
      greet = {
        { speaker = "npc", text = "Hello." },
        { speaker = "hero", text = "Hi." },
      },
      explicit = {
        { speaker = "npc", text = "Looking away.", face = "back_right" },
        { speaker = "hero", text = "Okay." },
      },
    },
  })
  inst:configure_dialog_chain({})
  inst:start_room("r1")
  return inst
end

local function tick(inst, n)
  for _ = 1, n do inst:world_tick(1 / 60) end
end

-- 1. With turn clips: dialog:play waits for turn before line 1
do
  local inst = make_game(true)
  local hero, npc = inst.actors.hero, inst.actors.npc
  inst.dialog:play("greet")
  assert(not inst.dialog.active, "line 1 must wait for turn clips")
  for _ = 1, 120 do
    tick(inst, 1)
    if inst.dialog.active then break end
  end
  assert(inst.dialog.active, "dialog must start after turns finish")
  assert(hero.dir == "front_right", "hero should face front_right, got " .. tostring(hero.dir))
  assert(npc.dir == "front_left", "npc should face front_left, got " .. tostring(npc.dir))
  inst:skip_dialog()
  local ok, msg = inst:assert_no_locks("after greet")
  assert(ok, tostring(msg))
  print("[OK] turn clips play before line 1 and leave no stuck locks")
end

-- 2. Without turn clips: snap cleanly with zero deadlock
do
  local inst = make_game(false)
  local hero, npc = inst.actors.hero, inst.actors.npc
  inst.dialog:play("greet")
  assert(inst.dialog.active, "actors without turn clips must snap and start immediately")
  assert(hero.dir == "front_right", "hero should snap to front_right")
  assert(npc.dir == "front_left", "npc should snap to front_left")
  inst:skip_dialog()
  local ok, msg = inst:assert_no_locks("after no-turn greet")
  assert(ok, tostring(msg))
  print("[OK] missing turn clips snap cleanly")
end

-- 3. Explicit face wins
do
  local inst = make_game(true)
  local npc = inst.actors.npc
  inst.dialog:play("explicit")
  for _ = 1, 120 do
    tick(inst, 1)
    if inst.dialog.active then break end
  end
  assert(inst.dialog.active, "explicit dialog did not start")
  assert(npc.dir == "back_right", "explicit face must win, got " .. tostring(npc.dir))
  inst:skip_dialog()
  local ok, msg = inst:assert_no_locks("after explicit")
  assert(ok, tostring(msg))
  print("[OK] explicit script face wins")
end

-- 4. Skip during turn wait releases locks
do
  local inst = make_game(true)
  inst.dialog:play("greet")
  assert(inst._pending_talk_turn ~= nil, "expected pending turn barrier")
  inst:skip_dialog()
  assert(inst._pending_talk_turn == nil, "skip must clear pending turn barrier")
  local ok, msg = inst:assert_no_locks("after skip during turn")
  assert(ok, tostring(msg))
  print("[OK] skip during turn wait leaves no stuck locks")
end

-- 5. Front/back depth rule
do
  local a = { x = 500, y = 500, dir = "front_right" }
  local b = { x = 300, y = 420, dir = "front_left" }
  assert(dialog_chain.compute_target_hub(a, b) == "back_left")
  assert(dialog_chain.compute_target_hub(b, a) == "front_right")
  print("[OK] front/back depth rule preserved")
end

print("ALL REPO CHECK_TALK_TURN PASSED")
