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

print("=== pyro-adm v0.3.0 tests (standalone, 8-dir + v0.3 common motions) ===")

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

test("actor: 8-direction clip IDs, dir_from_delta 8 octants, flip resolution & FLF linkage", function()
  -- 8 octants (screen coords: +x right, +y down=front, -y up=back)
  assert_eq(actor_mod.dir_from_delta(10, 0), "right")
  assert_eq(actor_mod.dir_from_delta(10, 10), "front_right")
  assert_eq(actor_mod.dir_from_delta(0, 10), "front")
  assert_eq(actor_mod.dir_from_delta(-10, 10), "front_left")
  assert_eq(actor_mod.dir_from_delta(-10, 0), "left")
  assert_eq(actor_mod.dir_from_delta(-10, -10), "back_left")
  assert_eq(actor_mod.dir_from_delta(0, -10), "back")
  assert_eq(actor_mod.dir_from_delta(10, -10), "back_right")
  -- tiny delta keeps fallback (normalized)
  assert_eq(actor_mod.dir_from_delta(0, 0, "UP"), "back")
  assert_eq(actor_mod.dir_from_delta(0, 0, "DOWN"), "front")
  assert_eq(actor_mod.dir_from_delta(0, 0, "L"), "left")
  assert_eq(actor_mod.dir_from_delta(0, 0, "R"), "right")

  -- clip IDs (all 8 dirs + legacy 4-dir aliases)
  assert_eq(actor_mod.clip_id("walk", "front"), "M_WALK_FRONT")
  assert_eq(actor_mod.clip_id("walk", "front_left"), "M_WALK_FRONT_LEFT")
  assert_eq(actor_mod.clip_id("walk", "left"), "M_WALK_LEFT")
  assert_eq(actor_mod.clip_id("walk", "back_left"), "M_WALK_BACK_LEFT")
  assert_eq(actor_mod.clip_id("walk", "back"), "M_WALK_BACK")
  assert_eq(actor_mod.clip_id("walk", "back_right"), "M_WALK_BACK_RIGHT")
  assert_eq(actor_mod.clip_id("walk", "right"), "M_WALK_RIGHT")
  assert_eq(actor_mod.clip_id("walk", "front_right"), "M_WALK_FRONT_RIGHT")
  assert_eq(actor_mod.clip_id("walk", "UP"), "M_WALK_BACK")
  assert_eq(actor_mod.clip_id("walk", "DOWN"), "M_WALK_FRONT")

  -- derived direction resolves to canonical clip + flip_x = true
  local a = actor_mod.new({
    id = "hero",
    sprite = "hero.png",
    motions = {
      M_TURN_BACK_LEFT = { path = "turn_bl.png", frames = 2, fps = 10, loop = false, link_to = "M_WALK_BACK_LEFT" },
      M_WALK_FRONT = { path = "walk_front.png", frames = 4, fps = 10, loop = true },
      M_WALK_FRONT_LEFT = { path = "walk_fl.png", frames = 4, fps = 10, loop = true, allow_flip = true, flip_gives = "front_right" },
      M_WALK_LEFT = { path = "walk_l.png", frames = 4, fps = 10, loop = true, allow_flip = false },
      M_WALK_BACK_LEFT = { path = "walk_bl.png", frames = 4, fps = 10, loop = true, allow_flip = true, flip_gives = "back_right" },
    },
  })

  local cid_fr, m_fr, fx_fr = a:resolve_motion("walk", "front_right")
  assert_eq(cid_fr, "M_WALK_FRONT_LEFT")
  assert_eq(m_fr.path, "walk_fl.png")
  assert_eq(fx_fr, true, "front_right must flip front_left")

  local cid_br, m_br, fx_br = a:resolve_motion("walk", "back_right")
  assert_eq(cid_br, "M_WALK_BACK_LEFT")
  assert_eq(m_br.path, "walk_bl.png")
  assert_eq(fx_br, true, "back_right must flip back_left")

  -- allow_flip = false prevents flipping and falls back to same-state front
  local cid_r, m_r, fx_r = a:resolve_motion("walk", "right")
  assert_eq(cid_r, "M_WALK_FRONT")
  assert_eq(m_r.path, "walk_front.png")
  assert_eq(fx_r, false, "allow_flip=false must not flip left clip")

  -- FLF link_to works with underscored 8-dir IDs
  a:set_state("turn", "back_left")
  a:update_anim(0.25)
  assert_eq(a.state, "walk", "FLF link_to must transition to walk")
  assert_eq(a.dir, "back_left", "FLF link_to must keep back_left dir")

  -- Legacy 4-dir static sprites table stays compatible
  local leg = actor_mod.new({
    id = "legacy",
    dir = "R",
    sprites = {
      L = "leg_l.png",
      R = "leg_r.png",
      UP = "leg_up.png",
      DOWN = "leg_down.png",
    },
  })
  assert_eq(leg.dir, "right")
  local _, ml, fxl = leg:resolve_motion("idle", "L")
  assert_eq(ml.path, "leg_l.png")
  assert_eq(fxl, false)
  local _, mu, fxu = leg:resolve_motion("idle", "UP")
  assert_eq(mu.path, "leg_up.png")
  assert_eq(fxu, false)
end)

test("actor v0.3: variants (random/sequence/first), rewind ping-pong, snap & clip_ids", function()
  -- v0.3 lowercase clip_id + parse_clip_id (including multi-word states)
  assert_eq(actor_mod.v03_clip_id("walk", "front_left"), "walk_front_left")
  assert_eq(actor_mod.v03_clip_id("talk", "back_left"), "talk_back_left")
  assert_eq(actor_mod.v03_clip_id("idle_bored", "front_left"), "idle_bored_front_left")
  assert_eq(actor_mod.v03_clip_id("idle_signature", "front_left"), "idle_signature_front_left")
  assert_eq(actor_mod.v03_clip_id("transition", "front_left"), "transition_front_left")
  local ps, pd = actor_mod.parse_clip_id("idle_bored_back_left")
  assert_eq(ps, "idle_bored")
  assert_eq(pd, "back_left")
  local ps2, pd2 = actor_mod.parse_clip_id("M_IDLE_SIGNATURE_FRONT_LEFT")
  assert_eq(ps2, "idle_signature")
  assert_eq(pd2, "front_left")

  -- 1) Variants: deterministic seeded random pick + locked during update_anim
  local seq = { 2, 1, 2 }
  local si = 0
  local hero = actor_mod.new({
    id = "bj",
    dir = "front_left",
    rng = function(n)
      si = si + 1
      local v = seq[((si - 1) % #seq) + 1]
      return ((v - 1) % n) + 1
    end,
    motions = {
      talk_front_left = {
        pick = "random",
        variants = {
          { path = "talk_fl_a.png", frames = 4, fps = 10, loop = true },
          { path = "talk_fl_b.png", frames = 4, fps = 10, loop = true },
        },
      },
      idle_front_left = {
        pick = "sequence",
        variants = {
          { path = "idle_breath.png", frames = 2, fps = 10, loop = true },
          { path = "idle_shift.png", frames = 2, fps = 10, loop = true },
        },
      },
      idle_bored_front_left = {
        pick = "first",
        variants = {
          { path = "bored_1.png", frames = 2, fps = 10, loop = true },
          { path = "bored_2.png", frames = 2, fps = 10, loop = true },
        },
      },
      transition_front_left = {
        path = "trans_fl_bl.png",
        frames = 4,
        fps = 10,
        loop = true,
        rewind = true,
      },
      talk_back_left = {
        path = "talk_bl.png",
        frames = 4,
        fps = 10,
        loop = false,
        rewind = true,
      },
    },
  })

  -- idle_front_left picked variant 1 during actor.new(); sequence advances to 2 on next repick
  local _, m_idle1 = hero:resolve_motion("idle", "front_left")
  assert_eq(m_idle1.path, "idle_breath.png")
  hero:set_state("idle", "front_left", { repick = true })
  local _, m_idle2 = hero:resolve_motion("idle", "front_left")
  assert_eq(m_idle2.path, "idle_shift.png")

  -- talk_front_left random pick follows deterministic seq {2, 1, 2}
  hero:set_state("talk", "front_left")
  local _, mt1, _, v1 = hero:resolve_motion("talk", "front_left")
  assert_eq(v1, 2)
  assert_eq(mt1.path, "talk_fl_b.png")
  -- update_anim keeps the chosen variant locked across frames
  hero:update_anim(0.15)
  local _, mt1b = hero:resolve_motion("talk", "front_left")
  assert_eq(mt1b.path, "talk_fl_b.png")
  -- explicit repick advances RNG to 1
  hero:set_state("talk", "front_left", { repick = true })
  local _, mt2, _, v2 = hero:resolve_motion("talk", "front_left")
  assert_eq(v2, 1)
  assert_eq(mt2.path, "talk_fl_a.png")

  -- pick = "first" always selects index 1
  hero:set_state("idle_bored", "front_left")
  local _, mb = hero:resolve_motion("idle_bored", "front_left")
  assert_eq(mb.path, "bored_1.png")

  -- derived direction flips v0.3 lowercase clip (talk_front_right -> talk_front_left + flip_x)
  local ck, _, cfx = hero:resolve_motion("talk", "front_right")
  assert_eq(ck, "talk_front_left")
  assert_eq(cfx, true)

  -- 2) Rewind (ping-pong) looping playback: 1, 2, 3, 4, 3, 2, 1
  hero:set_state("transition", "front_left")
  local expected_loop = { 1, 2, 3, 4, 3, 2, 1 }
  assert_eq(hero.frame_index, expected_loop[1])
  for i = 2, #expected_loop do
    hero:update_anim(0.1)
    assert_eq(hero.frame_index, expected_loop[i], "rewind loop frame " .. i)
  end

  -- Rewind non-looping playback plays forward+back (7 steps) then returns to idle frame 1
  hero:set_state("talk", "back_left")
  hero:update_anim(0.5) -- raw_idx=5 -> frame 2 reversing
  assert_eq(hero.frame_index, 2)
  assert_eq(hero.anim_reverse, true)
  hero:update_anim(0.25) -- raw_idx=7 >= total(7) -> finished -> idle
  assert_eq(hero.state, "idle")
  assert_eq(hero.frame_index, 1)

  -- 3) Snap-on-stop & direction/action separation
  assert_eq(actor_mod.snap_idle_dir("front"), "front_left")
  assert_eq(actor_mod.snap_idle_dir("left"), "front_left")
  assert_eq(actor_mod.snap_idle_dir("right"), "front_right")
  assert_eq(actor_mod.snap_idle_dir("back"), "back_left")
  assert_eq(actor_mod.snap_idle_dir("back_right"), "back_right")

  -- pick_facing_dir with target vs freelook (70:30 preference)
  hero.x, hero.y = 100, 100
  assert_eq(actor_mod.pick_facing_dir(hero, { x = 50, y = 150 }), "front_left")
  assert_eq(actor_mod.pick_facing_dir(hero, { x = 150, y = 150 }), "front_right")
  assert_eq(actor_mod.pick_facing_dir(hero, { x = 50, y = 50 }), "back_left")
  assert_eq(actor_mod.pick_facing_dir(hero, { x = 150, y = 50 }), "back_right")
  assert_eq(actor_mod.pick_facing_dir(hero, nil, { rng = function() return 0.5 end }), "front_left")
  assert_eq(actor_mod.pick_facing_dir(hero, nil, { rng = function() return 0.8 end }), "back_left")

  -- Walk action snaps cardinal stop direction to nearest half-side
  local actions_mod = require("modules.actions")
  hero.x, hero.y, hero.speed = 100, 100, 1000
  local wact = actions_mod.walk(hero, 150, 100) -- pure +x ("right")
  local ctx_stub = { room = { width = 640, height = 360 } }
  wact:start(ctx_stub)
  assert_eq(hero.dir, "right")
  local status = wact:update(0.1)
  assert_eq(status, "done")
  assert_eq(hero.state, "idle")
  assert_eq(hero.dir, "front_right", "walk stopping from right must snap to front_right")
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
