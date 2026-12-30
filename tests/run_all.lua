-- tests/run_all.lua — Headless luajit unit & end-to-end tests for pyro-adm + adm-dummy-quest

local function script_dir()
  local info = debug and debug.getinfo and debug.getinfo(1, "S")
  local src = info and info.source or ""
  if src:sub(1, 1) == "@" then src = src:sub(2) end
  return src:match("^(.*)[/\\][^/\\]+$") or "."
end

local ROOT = script_dir() .. "/.."
package.path = ROOT .. "/?.lua;" .. ROOT .. "/?/init.lua;" .. package.path

local passed, failed = 0, 0
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    passed = passed + 1
    print("  [PASS] " .. name)
  else
    failed = failed + 1
    print("  [FAIL] " .. name .. ": " .. tostring(err))
  end
end

local function assert_eq(a, b, msg)
  if a ~= b then
    error((msg or "assert_eq") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2)
  end
end

print("=== pyro-adm v0.1.0 tests (standalone, zero ACM dependency) ===")

local adm = require("init")
local world = require("modules.world")
local actor_mod = require("modules.actor")
local hotspot = require("modules.hotspot")
local ActionQueue = require("modules.action_queue")

test("independence: zero acm require/dependency", function()
  local f = assert(io.open(ROOT .. "/pyro-plugin.moon", "r"))
  local src = f:read("*a")
  f:close()
  assert(not src:find("acm", 1, true), "pyro-plugin.moon must not reference acm")
end)

test("world: point_in_polygon & clamp_to_polygon", function()
  local poly = { { 100, 400 }, { 1000, 400 }, { 1000, 680 }, { 100, 680 } }
  assert_eq(world.point_in_polygon(500, 500, poly), true)
  assert_eq(world.point_in_polygon(50, 500, poly), false)
  local cx, cy = world.clamp_to_polygon(50, 200, poly)
  assert_eq(cx, 100)
  assert_eq(cy, 400)
  assert(world.depth_scale(400, { y_far = 400, y_near = 680, s_far = 0.8, s_near = 1.0 }) < 0.81)
  assert(world.depth_scale(680, { y_far = 400, y_near = 680, s_far = 0.8, s_near = 1.0 }) > 0.99)
end)

test("actor: 4-direction clip IDs, single-sprite fallback & FLF linkage", function()
  assert_eq(actor_mod.dir_from_delta(-10, 2), "L")
  assert_eq(actor_mod.dir_from_delta(10, 2), "R")
  assert_eq(actor_mod.dir_from_delta(1, -10), "UP")
  assert_eq(actor_mod.dir_from_delta(1, 10), "DOWN")
  assert_eq(actor_mod.clip_id("walk", "UP"), "M_WALK_UP")

  local a = actor_mod.new({
    id = "hero",
    sprite = "hero.png",
    motions = {
      M_TURN_UP = { path = "turn.png", frames = 2, fps = 10, loop = false, link_to = "M_WALK_UP" },
      M_WALK_UP = { path = "walk.png", frames = 4, fps = 10, loop = true },
    },
  })
  a:set_state("turn", "UP")
  a:update_anim(0.25)
  assert_eq(a.state, "walk", "FLF link_to must transition to walk")
  assert_eq(a.dir, "UP", "FLF link_to must keep UP dir")
end)

test("action_queue: push, push_front, cancel_category, hold/release", function()
  local q = ActionQueue.new()
  local log = {}
  q:push({
    kind = "walk",
    category = "body",
    update = function(self)
      log[#log + 1] = "walk"
      return (self.elapsed >= 0.2) and "done" or "running"
    end,
  })
  q:hold("cutscene")
  assert_eq(q:update(0.1, {}), "held")
  q:release("cutscene")
  assert_eq(q:update(0.1, {}), "running")
  q:push_front({
    kind = "react",
    category = "eyes",
    update = function()
      log[#log + 1] = "react"
      return "done"
    end,
  }, {})
  q:update(0.05, {})
  assert_eq(log[2], "react", "push_front must execute before resumed walk")
  q:cancel_category("body", {})
  assert_eq(q:is_idle(), true)
end)

test("e2e adm-dummy-quest: walk -> talk NPC -> look sign -> use door -> save/restore", function()
  local inst = adm.new({ debug_output_title = "Debug Output: adm-dummy-quest" })
  local ok, err = inst:load_pack(ROOT .. "/samples/adm-dummy-quest")
  assert(ok, err)
  assert_eq(inst.room.id, "room_01")
  local player = inst:player()
  assert(player and inst.actors.npc, "both actors must be spawned")

  -- 1) Attempt to use door BEFORE talking to NPC -> blocked by require_flag
  local ok_d1, kind_d1 = inst:dispatch_click(1060, 300, "USE")
  assert(ok_d1 and kind_d1 == "use:door")
  for _ = 1, 200 do inst:update(0.05, false) end
  assert(inst.dialog.active, "door else_text dialog must open")
  assert(inst.dialog.current_line.text:find("Guide"), "expected else_text prompting Guide")
  inst.dialog:advance()
  assert_eq(inst.flags.room_cleared, nil, "door must stay locked before meeting NPC")

  -- 2) Click empty floor -> walk toward (500, 560)
  local start_x = player.x
  local ok_w, kind_w = inst:dispatch_click(500, 560, "WALK")
  assert(ok_w and kind_w == "walk")
  for _ = 1, 40 do inst:update(0.05, false) end
  assert(player.x ~= start_x, "player must move on walk click")

  -- 3) Click NPC -> auto-approach -> talk -> advance 3 lines -> met_npc = true
  local ok_t, kind_t = inst:dispatch_click(760, 480)
  assert(ok_t and kind_t == "talk:npc")
  for _ = 1, 80 do inst:update(0.05, false) end
  assert(inst.dialog.active, "NPC dialog must be active after approaching")
  assert_eq(inst.actors.player.state, "talk", "speaking actor should enter talk state")
  inst.dialog:advance() -- line 2 (npc)
  assert_eq(inst.actors.npc.state, "talk")
  inst.dialog:advance() -- line 3 (npc)
  inst.dialog:advance() -- set_flag met_npc & finish
  assert_eq(inst.flags.met_npc, true, "met_npc flag must be set after dialog")
  assert_eq(inst.dialog.active, false)

  -- 4) Click sign -> look
  local ok_l, kind_l = inst:dispatch_click(490, 310)
  assert(ok_l and kind_l == "look:sign")
  inst:update(0.05, false)
  assert(inst.dialog.active)
  assert(inst.dialog.current_line.text:find("ADM Dummy Quest"))
  inst.dialog:advance()

  -- 5) Click door (USE) again -> unlocked & room_cleared = true
  inst:dispatch_click(1060, 300, "USE")
  for _ = 1, 100 do inst:update(0.05, false) end
  assert(inst.dialog.active)
  assert(inst.dialog.current_line.text:find("unlocked"))
  inst.dialog:advance()
  assert_eq(inst.flags.room_cleared, true)

  -- 6) Pure-data save/restore roundtrip
  local snap = inst:save_state()
  local saved_x = player.x
  player.x = 123
  inst.flags.room_cleared = false
  inst:load_state(snap)
  assert_eq(inst:player().x, saved_x)
  assert_eq(inst.flags.met_npc, true)
  assert_eq(inst.flags.room_cleared, true)
end)

test("presenter contract: style hints, timeout auto-advance, fallback", function()
  local inst = adm.new({ debug_output_title = "Debug Output: presenter-test" })
  inst.scripts = {
    demo = {
      { speaker = "player", text = "bubble line", style = "bubble", timeout = 0.2 },
      { speaker = "player", text = "cutscene line", style = "cutscene" },
    },
  }
  inst.actors = {
    player = actor_mod.new({ id = "player", name = "Alex", x = 100, y = 200 }),
  }
  inst.player_id = "player"

  local calls = {}
  local cleared = 0
  inst:set_presenter({
    say = function(speaker, text, opts)
      calls[#calls + 1] = { speaker = speaker, text = text, style = opts.style, pos = opts.speaker_pos }
    end,
    clear_say = function() cleared = cleared + 1 end,
  })

  inst.dialogue:play("demo")
  assert_eq(#calls, 1)
  assert_eq(calls[1].style, "bubble")
  assert_eq(calls[1].pos.x, 100)

  -- Auto-advance after timeout
  for _ = 1, 6 do inst:update(0.05, false) end
  assert_eq(#calls, 2, "timeout should auto-advance to second line")
  assert_eq(calls[2].style, "cutscene")

  -- Manual advance finishes and calls clear_say
  inst.dialogue:advance()
  assert_eq(cleared, 1)
  assert_eq(inst.dialogue.active, false)

  -- Missing presenter falls back cleanly to dbg log (no crash)
  inst:set_presenter({})
  inst.dialogue:play("demo")
  assert_eq(inst.dialogue.active, true)
  inst.dialogue:finish()
end)

print(string.format("=== Result: %d passed, %d failed ===", passed, failed))
if failed > 0 then os.exit(1) end
