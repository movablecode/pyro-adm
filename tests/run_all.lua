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

print("=== pyro-adm v0.4.1 tests (standalone, 8-dir + v0.3 common motions + core loop + top-draw + font) ===")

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
    id = "hero",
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
  for _ = 1, 200 do
    inst:update(0.05, false)
    if inst.dialog.active then break end
  end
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
  for _ = 1, 80 do
    inst:update(0.05, false)
    if inst.dialog.active then break end
  end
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
  for _ = 1, 100 do
    inst:update(0.05, false)
    if inst.dialog.active then break end
  end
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

test("core loop: world/draw separation (60/20/0Hz/irregular + read-only draw_tick)", function()
  local function run_profile(frame_dts, draw_every)
    local inst = adm.new({ debug_output_title = "Debug Output: loop-sep" })
    local ok, err = inst:load_pack(ROOT .. "/samples/adm-dummy-quest")
    assert(ok, "load_pack failed: " .. tostring(err))
    inst:dispatch_click(500, 560, "WALK")
    local state_by_tick = {}
    local orig_walk = inst.loop.handlers.walkActors
    inst.loop:set_handler("walkActors", function(dt)
      orig_walk(dt)
      local p = inst:player()
      state_by_tick[inst.loop.tick] = string.format("%.6f,%.6f,%s,%s", p.x, p.y, p.state, p.dir)
    end)
    for i, fdt in ipairs(frame_dts) do
      inst:world_tick(fdt)
      if draw_every > 0 and (i % draw_every == 0) then
        local before_x, before_y = inst:player().x, inst:player().y
        local before_tick = inst.loop.tick
        inst:draw_tick()
        assert_eq(inst:player().x, before_x, "draw_tick must not mutate player.x")
        assert_eq(inst:player().y, before_y, "draw_tick must not mutate player.y")
        assert_eq(inst.loop.tick, before_tick, "draw_tick must not mutate tick")
      end
    end
    return state_by_tick, inst.loop.tick
  end

  local f60 = {}
  for i = 1, 60 do f60[i] = 1 / 60 end
  local f20 = {}
  for i = 1, 20 do f20[i] = 1 / 20 end
  local firreg = { 0.017, 0.016, 0.033, 0.008, 0.026, 0.050, 0.010, 0.040, 0.100, 0.200, 0.200, 0.200, 0.100 }

  local s60, t60 = run_profile(f60, 1)
  local s20, t20 = run_profile(f20, 1)
  local s0,  t0  = run_profile(f60, 0)
  local sir, tir = run_profile(firreg, 2)

  assert_eq(t60, 60, "60Hz 1s should execute 60 ticks")
  assert_eq(t20, 60, "20Hz 1s should execute 60 ticks")
  assert_eq(t0,  60, "0Hz 1s should execute 60 ticks")
  assert_eq(tir, 60, "irregular 1s should execute 60 ticks")

  for tk = 1, 60 do
    assert_eq(s20[tk], s60[tk], "20Hz tick " .. tk .. " state mismatch")
    assert_eq(s0[tk],  s60[tk], "0Hz tick " .. tk .. " state mismatch")
    assert_eq(sir[tk], s60[tk], "irregular tick " .. tk .. " state mismatch")
  end
end)

test("core loop: half-tick rounding avoids 0/2-tick stutter", function()
  local inst = adm.new({ debug_output_title = "Debug Output: half-tick" })
  local dt = 1 / 60
  -- Simulate slight screen interval jitter (+/- 0.5 ms around 16.67 ms)
  local zero_cnt, multi_cnt = 0, 0
  for i = 1, 120 do
    local jitter = (i % 2 == 0) and 0.0005 or -0.0005
    inst:world_tick(dt + jitter)
    if inst.loop.last_ticks == 0 then zero_cnt = zero_cnt + 1 end
    if inst.loop.last_ticks >= 2 then multi_cnt = multi_cnt + 1 end
  end
  assert_eq(zero_cnt, 0, "half-tick rounding must produce 0 zero-tick frames under small jitter")
  assert_eq(multi_cnt, 0, "half-tick rounding must produce 0 multi-tick frames under small jitter")
  assert_eq(inst.loop.tick, 120, "total ticks must match 120 frames")
end)

test("core loop: first-turn clock start & reset_world_clock exclude loading time", function()
  local saved_pyro = _G.pyro
  local captured_opts = nil
  local now = 100.0 -- simulate time spent loading before window opens
  _G.pyro = {
    game = {
      start = function(opts)
        captured_opts = opts
        return true
      end,
      clear = function() end,
      fill = function() end,
      rect = function() end,
      line = function() end,
      text = function() end,
      sprite = function() end,
    },
  }
  local inst = adm.new({ debug_output_title = "Debug Output: clock-load" })
  local ok = inst:run({
    clock = function() return now end,
  })
  assert(ok and captured_opts and captured_opts.on_frame, "run must register on_frame")

  -- Window opening + asset loading takes 12.5 seconds before the first on_frame
  now = 112.5
  captured_opts.on_frame(12.5)
  assert_eq(inst.loop.tick, 0, "first frame after loading must not advance world clock")
  assert_eq(inst.loop.time, 0, "world time must stay 0 on first screen turn")

  -- Normal 1/60s frame advances exactly 1 tick
  now = 112.5 + (1 / 60)
  captured_opts.on_frame(1 / 60)
  assert_eq(inst.loop.tick, 1, "second frame should advance 1 tick")

  -- Big room transition load takes 8.0 seconds; reset_world_clock excludes it
  inst:reset_world_clock()
  now = 120.5
  captured_opts.on_frame(8.0)
  assert_eq(inst.loop.tick, 1, "reset_world_clock must exclude loading duration")

  now = 120.5 + (1 / 60)
  captured_opts.on_frame(1 / 60)
  assert_eq(inst.loop.tick, 2, "frame after reset should resume at 1 tick")

  _G.pyro = saved_pyro
end)

test("v0.4 modules: projection, menu, cutscene, actor hubs & set_override", function()
  local proj = adm.modules.projection
  local cam = { width = 1280, height = 720, fov_deg = 60, pitch_deg = 12, height_cm = 140 }
  local hy = proj.horizon_y(cam)
  assert(hy and hy < 360, "horizon_y should be above screen center for downward pitch")
  local y_mid = proj.z_to_y(300, cam)
  local z_rt = proj.y_to_z(y_mid, cam)
  assert(math.abs(z_rt - 300) < 0.01, "z_to_y / y_to_z must roundtrip")

  local menu = adm.modules.menu.new({ screen_w = 1280, screen_h = 720 })
  assert(menu:open({ x = 640, y = 360, title = "Test", items = { { label = "Look" }, { label = "Use" } } }))
  assert(menu:is_open())
  assert(menu:close())

  local cs = adm.modules.cutscene.new({})
  assert(cs:start({ id = "t", steps = { { id = "s1", dialogue = { speaker = "A", text = "hi" } } } }))
  assert(cs:is_active())
  assert(cs:skip())
  assert_eq(cs:is_active(), false)

  local hub_actor = actor_mod.new({
    id = "hero",
    dir = "front_left",
    hubs = { "front_left", "front_right", "back_left", "back_right" },
    motions = {
      M_IDLE_FRONT_LEFT = { frames = 4, fps = 12, loop = true },
      M_ONE_SHOT = { frames = 3, fps = 12, loop = false },
    },
  })
  hub_actor:set_state("idle", "left")
  assert_eq(hub_actor.dir, "front_left", "hub actor should snap stationary dir to nearest hub")
  assert(hub_actor:set_override("M_ONE_SHOT", true, 1, true))
  for _ = 1, 10 do hub_actor:update_anim(0.05) end
  assert_eq(hub_actor.override_done, true, "hold_end override should flag override_done")
  hub_actor:clear_override()
  -- v0.3 opts table still supported on set_state
  hub_actor:set_state("idle", "front_right", { repick = true, start_frame = 2 })
  assert_eq(hub_actor.dir, "front_right")
  assert_eq(hub_actor.frame_index, 2)
end)

test("styles: register/select, modern preset, overrides, classic_scumm 미구현 error", function()
  local styles_mod = adm.modules.styles
  local reg = styles_mod.new()

  -- Built-in roles registered
  assert_eq(reg:get_name("actions"), "pie")
  assert_eq(reg:get_name("choices"), "near_speakers")
  assert_eq(reg:get_name("speech"), "box_overhead")
  assert_eq(reg:get_name("inventory"), "popup")

  -- Per-role override works for implemented styles
  local ok_ov, all_ov, pending = reg:select_preset("modern", {
    choices = "presenter",
    speech = "presenter",
  })
  assert(ok_ov, "modern preset with overrides must succeed")
  assert_eq(all_ov.actions, "pie")
  assert_eq(all_ov.choices, "presenter")
  assert_eq(all_ov.speech, "presenter")
  assert_eq(all_ov.inventory, "popup")
  assert_eq(#pending, 1, "only inventory.popup remains unimplemented")

  -- classic_scumm preset must clearly error with 미구현
  local ok_scumm, err_scumm = reg:select_preset("classic_scumm")
  assert_eq(ok_scumm, false, "classic_scumm must fail")
  assert(err_scumm and err_scumm:find("미구현", 1, true), "error must say 미구현, got: " .. tostring(err_scumm))

  -- Direct select of unimplemented styles must clearly error with 미구현
  for _, pair in ipairs({
    { "actions", "verb_panel" },
    { "choices", "bottom_panel" },
    { "speech", "box_with_face" },
    { "speech", "bottom_panel" },
    { "inventory", "popup" },
    { "inventory", "bottom_panel" },
  }) do
    local ok_s, err_s = reg:select(pair[1], pair[2])
    assert_eq(ok_s, false, pair[1] .. "." .. pair[2] .. " must fail")
    assert(err_s and err_s:find("미구현", 1, true), "error must say 미구현, got: " .. tostring(err_s))
  end

  -- Data independence: same menu-demo data gives identical selected action id across pie & fake style
  local demo_data = dofile(ROOT .. "/samples/menu-demo/demo.lua")
  local fake_selected = nil
  local pie_selected = nil

  assert(reg:register("actions", "fake_list", {
    implemented = true,
    create = function() return {} end,
    open = function(_handle, data, on_select)
      local picked = data.items[2] -- "use"
      on_select(picked.id or picked.action or picked.label, picked, data.target)
      return true
    end,
  }))

  local ok_pie, pie_style = reg:select("actions", "pie")
  assert(ok_pie)
  local pie_handle = pie_style.create({ screen_w = demo_data.screen_w, screen_h = demo_data.screen_h })
  pie_style.open(pie_handle, demo_data, function(action_id)
    pie_selected = action_id
  end, { x = demo_data.open_at.x, y = demo_data.open_at.y })
  local slot2 = pie_handle.last_layout.radial.slots[2] -- "use"
  pie_handle:on_mouse(slot2.x + 10, slot2.y + 10, "left", true)

  local ok_fake, fake_style = reg:select("actions", "fake_list")
  assert(ok_fake)
  fake_style.open(fake_style.create(), demo_data, function(action_id)
    fake_selected = action_id
  end)

  assert_eq(pie_selected, "use", "pie style must select action id 'use'")
  assert_eq(fake_selected, pie_selected, "switching action style on same data must yield same action id")
end)

test("pie menu: 4 fixed slots, more beside button, no outline/line draws, Esc layer, world click block", function()
  local demo = dofile(ROOT .. "/samples/menu-demo/demo.lua")
  local menu = adm.modules.menu.new({ screen_w = demo.screen_w, screen_h = demo.screen_h })

  assert(menu:open({
    x = demo.open_at.x,
    y = demo.open_at.y,
    title = demo.title,
    items = demo.items,
  }))

  -- 1) Fixed 4 slots: top, right, left, bottom
  local slots = menu.last_layout.radial.slots
  assert_eq(#slots, 4, "radial stage 1 must have exactly 4 fixed slots")
  assert_eq(slots[1].dir, "top")
  assert_eq(slots[2].dir, "right")
  assert_eq(slots[3].dir, "left")
  assert_eq(slots[4].dir, "bottom")
  assert_eq(slots[4].expandable, true, "slot 4 must be expandable '더보기'")

  -- 2) Expand '더보기': panel must open directly next to slot 4 button (NOT radial center/bounds)
  local s4 = slots[4]
  local ok_exp, reason_exp = menu:on_mouse(s4.x + 10, s4.y + 10, "left", true)
  assert(ok_exp and reason_exp:find("^expand:"))
  assert_eq(#menu.panels, 1, "stage 2 panel must be open")
  local p1 = menu.panels[1]
  assert_eq(p1.parent_slot, 4, "panel must anchor to clicked slot 4")
  assert_eq(p1.x, s4.x + s4.w + menu.panel_gap, "panel must appear immediately beside slot 4 button")
  assert_eq(p1.y, s4.y, "panel top must align with slot 4 button")

  -- 3) Draw check: zero outline (rect) and zero connector line (line) calls (including open panel)
  local rect_calls, line_calls, fill_calls, text_calls = 0, 0, 0, 0
  local g_spy = {
    fill = function() fill_calls = fill_calls + 1 end,
    rect = function() rect_calls = rect_calls + 1 end,
    line = function() line_calls = line_calls + 1 end,
    text = function() text_calls = text_calls + 1 end,
  }
  menu:draw(g_spy, demo.screen_w, demo.screen_h)
  assert(fill_calls > 0 and text_calls > 0, "menu draw must render fills and text")
  assert_eq(rect_calls, 0, "pie menu must not draw outlines (g.rect)")
  assert_eq(line_calls, 0, "pie menu must not draw connector/outline lines (g.line)")

  -- Also verify scrollable panel emits zero g.rect / g.line calls
  local many_items = {}
  for i = 1, 40 do many_items[i] = { id = "i" .. i, label = "Item " .. i } end
  menu:open({ x = 640, y = 360, title = "Scroll", items = many_items })
  local ms4 = menu.last_layout.radial.slots[4]
  menu:on_mouse(ms4.x + 10, ms4.y + 10, "left", true)
  assert_eq(menu.panels[1].scrollable, true, "40 items must enable scroll")
  rect_calls, line_calls = 0, 0
  menu:draw(g_spy, 1280, 720)
  assert_eq(rect_calls, 0, "scrollable pie menu must not call g.rect")
  assert_eq(line_calls, 0, "scrollable pie menu must not call g.line")

  -- 4) Esc closes one layer at a time
  local ok_e1, r_e1 = menu:on_key("escape", nil, true)
  assert_eq(ok_e1, true)
  assert_eq(r_e1, "pop_panel", "first Esc must pop only stage 2 panel")
  assert_eq(menu:is_open(), true, "menu must remain open after first Esc")
  assert_eq(#menu.panels, 0)
  local ok_e2, r_e2 = menu:on_key("escape", nil, true)
  assert_eq(ok_e2, true)
  assert_eq(r_e2, "close", "second Esc must close radial menu")
  assert_eq(menu:is_open(), false)

  -- 5) When open on ADM instance, world clicks and movement are blocked
  local inst = adm.new({ debug_output_title = "Debug Output: menu-block" })
  local ok_lp, err_lp = inst:load_pack(ROOT .. "/samples/adm-dummy-quest")
  assert(ok_lp, err_lp)
  inst.menu = menu
  local px0, py0 = inst:player().x, inst:player().y
  menu:open({ x = 640, y = 360, title = "Block", items = demo.items })
  local ok_dc, reason_dc = inst:dispatch_click(500, 560, "WALK")
  assert_eq(ok_dc, true)
  assert_eq(reason_dc, "close_all", "dispatch_click outside open menu must close menu instead of walking")
  for _ = 1, 10 do inst:update(1 / 60, false) end
  assert_eq(inst:player().x, px0, "player must not move while menu is open")
  assert_eq(inst:player().y, py0, "player must not move while menu is open")
  -- Outside click via on_mouse closes menu without queuing a walk click
  menu:open({ x = 640, y = 360, title = "Block", items = demo.items })
  inst:on_mouse(10, 10, "left", true)
  assert_eq(menu:is_open(), false, "outside click should close menu")
  assert_eq(#inst.pending_clicks, 0, "closing click must not leak into pending world clicks")
end)

test("cutscene demo: generic sample runs headlessly to completion", function()
  local spec = dofile(ROOT .. "/samples/cutscene-demo/demo.lua")
  local finished = false
  local cs = adm.modules.cutscene.new({
    on_finish = function(skipped, id)
      finished = (not skipped) and (id == spec.id)
    end,
  })
  assert(cs:start(spec))
  assert_eq(cs:is_active(), true)
  for _ = 1, 120 do
    if not cs:is_active() then break end
    cs:update(1 / 60)
  end
  assert_eq(cs:is_active(), false, "cutscene demo should finish within 2 seconds")
  assert_eq(finished, true, "on_finish should fire with skipped=false and demo id")
end)

test("say/ask built-in draw: box_overhead & near_speakers render without presenter", function()
  local saved_pyro = _G.pyro
  local calls = { fill = {}, text = {}, rect = {} }
  _G.pyro = {
    game = {
      clear = function() end,
      fill = function(x, y, w, h, c) calls.fill[#calls.fill + 1] = { x = x, y = y, w = w, h = h, c = c } end,
      rect = function(x, y, w, h, c) calls.rect[#calls.rect + 1] = { x = x, y = y, w = w, h = h, c = c } end,
      line = function() end,
      text = function(x, y, s, c) calls.text[#calls.text + 1] = { x = x, y = y, s = s, c = c } end,
      sprite = function() end,
    },
  }

  local inst = adm.new({ debug_output_title = "Debug Output: say-draw" })
  local ok_lp, err_lp = inst:load_pack(ROOT .. "/samples/adm-dummy-quest")
  assert(ok_lp, err_lp)
  inst.scene.setup({
    style = "modern",
    speech = "box_overhead",
    choices = "near_speakers",
    actors = {
      player = { color = "#FFB0D0" },
    },
  })

  -- Intent-only say() with zero presenter registered
  inst:say("player", "아, 이거 뭐야!")
  assert(inst.dialog.current_line.timeout and inst.dialog.current_line.timeout >= 1.5, "auto-advance timeout must be set")
  assert_eq(inst.dialog.current_line.color, "#FFB0D0", "actor color must come from scene declaration")
  inst:render()

  local found_box, found_text = false, false
  for _, f in ipairs(calls.fill) do
    if f.c == "#0B0D1473" then found_box = true; break end
  end
  for _, t in ipairs(calls.text) do
    if t.s == "아, 이거 뭐야!" and t.c == "#FFB0D0" then found_text = true; break end
  end
  assert(found_box, "box_overhead must draw semi-transparent box fill")
  assert(found_text, "say() alone must draw speaker text in declared color")

  -- ask() draws near_speakers choices without presenter
  calls.fill, calls.text, calls.rect = {}, {}, {}
  local picked_id = nil
  inst:ask({
    { id = "a", text = "첫 번째" },
    { id = "b", text = "두 번째" },
  }, function(_idx, ch)
    picked_id = ch and ch.id
  end, { speaker = "player" })
  inst:render()
  local found_choice = false
  for _, t in ipairs(calls.text) do
    if t.s == "1. 첫 번째" then found_choice = true; break end
  end
  assert(found_choice, "near_speakers must draw choice rows")
  assert(inst.dialog:choose(2))
  assert_eq(picked_id, "b", "choose(2) must invoke callback with second option")

  _G.pyro = saved_pyro
end)

test("scene declaration priority & identical progression across styles", function()
  local function run_with_speech_style(speech_style_name)
    local inst = adm.new({ debug_output_title = "Debug Output: decl-same" })
    inst.styles:register("speech", "alt_box", {
      implemented = true,
      draw = function() end,
    })
    -- Game default uses alt_box
    assert(inst:set_defaults({
      style = "modern",
      speech = "alt_box",
      actors = { player = { name = "DefName", color = "#112233" } },
    }))
    assert_eq(inst.styles:get_name("speech"), "alt_box", "game default overrides preset default")

    -- Scene declaration overrides game default
    assert(inst.scene.setup({
      speech = speech_style_name,
      actors = { player = { color = "#AABBCC" } },
    }))
    assert_eq(inst.styles:get_name("speech"), speech_style_name, "scene declaration overrides game default")

    local ok_lp, err_lp = inst:load_pack(ROOT .. "/samples/adm-dummy-quest")
    assert(ok_lp, err_lp)
    assert_eq(inst:player().color, "#AABBCC", "actor color from scene overrides game default")
    assert_eq(inst:player().name, "DefName", "unset actor field inherits from game default")

    local lines = {}
    inst.dialog:play("talk_npc")
    while inst.dialog.active do
      if inst.dialog.current_line then
        lines[#lines + 1] = inst.dialog.current_line.speaker .. ":" .. inst.dialog.current_line.text
      end
      inst.dialog:advance()
    end
    return lines, inst.flags.met_npc
  end

  local l1, f1 = run_with_speech_style("box_overhead")
  local l2, f2 = run_with_speech_style("alt_box")
  assert_eq(f1, true)
  assert_eq(f2, f1, "flags must match across speech styles")
  assert_eq(#l1, #l2, "line count must match across speech styles")
  for i = 1, #l1 do
    assert_eq(l1[i], l2[i], "line " .. i .. " must match across speech styles")
  end
end)

test("deprecated presenter disables ADM default draw and warns once", function()
  local saved_pyro = _G.pyro
  local drawn_texts = {}
  _G.pyro = {
    game = {
      clear = function() end,
      fill = function() end,
      rect = function() end,
      line = function() end,
      text = function(_x, _y, s) drawn_texts[#drawn_texts + 1] = s end,
      sprite = function() end,
    },
  }

  local warns = {}
  local inst = adm.new({ debug_output_title = "Debug Output: dep-presenter" })
  local orig_warn = inst.dbg.warn
  inst.dbg.warn = function(self, msg)
    warns[#warns + 1] = msg
    return orig_warn(self, msg)
  end

  inst:set_presenter({ say = function() end })
  inst:set_presenter({ say = function() end }) -- second call must NOT warn again
  assert_eq(#warns, 1, "set_presenter must warn exactly once")
  assert(warns[1]:find("deprecated", 1, true), "warning must mention deprecated")

  inst:say("player", "should_not_draw_adm_default")
  inst:render()
  local leaked = false
  for _, s in ipairs(drawn_texts) do
    if s == "should_not_draw_adm_default" then leaked = true; break end
  end
  assert_eq(leaked, false, "ADM default speech draw must be disabled when presenter.say is registered")

  local pd_called = 0
  inst.presenter_draw = function() pd_called = pd_called + 1 end
  inst:render()
  inst:render()
  assert_eq(pd_called, 2, "presenter_draw must still execute for compatibility")
  assert_eq(#warns, 2, "presenter_draw deprecation warning must emit once")

  _G.pyro = saved_pyro
end)

test("say-demo: intent-only sample runs headlessly", function()
  local demo = dofile(ROOT .. "/samples/say-demo/demo.lua")
  local inst = adm.new({ debug_output_title = "Debug Output: say-demo" })
  assert(inst.scene.setup(demo.scene))
  demo.run(inst)
  assert(inst.dialog.active, "say-demo must start dialog")
  assert(inst.dialog.active_choices and #inst.dialog.active_choices == 2, "say-demo must open 2 choices")
  assert(inst.dialog:choose(2))
  assert_eq(inst.flags.last_choice, "style")
  assert(inst.dialog.current_line and inst.dialog.current_line.text:find("ADM", 1, true))
end)

test("ADM-owned loop: declarative sample runs 10s with lifecycle/events & hot_reload/cursor", function()
  -- Verify adm-dummy-quest data files define NO loop functions
  for _, fname in ipairs({ "pack.lua", "room_01.lua", "actors.lua", "script.lua" }) do
    local f = assert(io.open(ROOT .. "/samples/adm-dummy-quest/" .. fname, "r"))
    local src = f:read("*a")
    f:close()
    assert(not src:find("function%s+[%w_%.]*run%s*%("), fname .. " must not define run()")
    assert(not src:find("function%s+[%w_%.]*update%s*%("), fname .. " must not define update()")
    assert(not src:find("world_tick", 1, true), fname .. " must not reference world_tick")
    assert(not src:find("draw_tick", 1, true), fname .. " must not reference draw_tick")
  end

  local saved_pyro = _G.pyro
  local captured = nil
  local last_cursor = nil
  local now = 50.0
  _G.pyro = {
    game = {
      start = function(opts) captured = opts; return true end,
      clear = function() end,
      fill = function() end,
      rect = function() end,
      line = function() end,
      text = function() end,
      sprite = function() end,
      set_cursor = function(spec) last_cursor = spec end,
    },
  }

  local events = {}
  local ready_count, enter_count, every_count = 0, 0, 0
  local inst = adm.new({
    debug_output_title = "Debug Output: owned-loop",
    cursors = { default = "arrow", actor = "talk_cur", hotspot = "eye_cur", door = "door_cur" },
  })
  assert(inst.scene.setup({
    style = "modern",
    on_ready = function() ready_count = ready_count + 1 end,
    on_enter_room = function(_i, room_id) enter_count = enter_count + 1; events[#events + 1] = "enter:" .. room_id end,
    on_event = function(_i, ev, p) events[#events + 1] = ev .. ":" .. tostring(p and (p.id or p.room_id or p.index) or "") end,
    every_tick = function() every_count = every_count + 1 end,
  }))
  local ok_lp, err_lp = inst:load_pack(ROOT .. "/samples/adm-dummy-quest")
  assert(ok_lp, err_lp)
  assert_eq(enter_count, 1, "on_enter_room must fire on start_room")

  assert(inst:run({ clock = function() return now end }))
  assert_eq(ready_count, 1, "on_ready must fire once in run()")

  -- First turn after 5s startup delay must NOT jump world clock
  now = 55.0
  captured.on_frame(5.0)
  assert_eq(inst.loop.tick, 0, "first frame must not jump after startup delay")

  -- Run 10 seconds (600 frames @ 60Hz)
  for _ = 1, 600 do
    now = now + (1 / 60)
    captured.on_frame(1 / 60)
  end
  assert_eq(inst.loop.tick, 600, "10s at 60Hz must execute 600 ticks")
  assert(math.abs(inst.loop.time - 10.0) < 0.001, "world time must be ~10.0s")
  assert_eq(every_count, 600, "every_tick must run once per world tick")

  -- draw_tick alone must NOT call every_tick
  inst:draw_tick()
  assert_eq(every_count, 600, "draw_tick must not invoke every_tick")

  -- Hover cursor & label timer
  inst:on_mouse_move(760, 480, true) -- NPC
  assert_eq(last_cursor, "talk_cur", "hovering NPC must switch cursor")
  inst:on_mouse_move(1060, 300, true) -- door hotspot
  assert_eq(last_cursor, "door_cur", "hovering door must switch cursor")
  inst.hover_label = "temp"
  inst.hover_label_timer = 0.05
  inst:world_tick(0.1)
  assert_eq(inst.hover_label, nil, "hover_label_timer must clear hover_label in timers slot")

  -- Hot reload polling mechanism
  local hr_path = ROOT .. "/tests/_tmp_hr_check.txt"
  local f = assert(io.open(hr_path, "w")); f:write("v1"); f:close()
  local hr_seen = nil
  inst.hot_reload:set_enabled(true)
  inst.hot_reload:add(hr_path, function(_p, text) hr_seen = text end)
  local f2 = assert(io.open(hr_path, "w")); f2:write("v2"); f2:close()
  for _ = 1, 66 do inst:world_tick(1 / 60) end
  os.remove(hr_path)
  assert_eq(hr_seen, "v2", "hot_reload must detect changed file inside timers slot")

  -- Event emission check on click
  inst:dispatch_click(490, 310) -- sign hotspot
  local saw_hs = false
  for _, e in ipairs(events) do
    if e == "hotspot:sign" then saw_hs = true; break end
  end
  assert(saw_hs, "on_event must receive hotspot:sign")

  _G.pyro = saved_pyro
end)

test("loop style: realtime_fixed vs step produce identical world state", function()
  local default_inst = adm.new({ debug_output_title = "Debug Output: loop-default" })
  assert_eq(default_inst.styles:get_name("loop"), "realtime_fixed", "default loop must be realtime_fixed")
  local ok_tb, err_tb = default_inst.styles:select("loop", "turn_based")
  assert_eq(ok_tb, false, "turn_based loop must not be implemented yet")
  assert(err_tb and err_tb:find("미구현", 1, true), "turn_based error must say 미구현")

  local saved_pyro = _G.pyro
  local draw_calls = 0
  _G.pyro = {
    game = {
      start = function(opts) _G._last_opts = opts; return true end,
      clear = function() draw_calls = draw_calls + 1 end,
      fill = function() end,
      rect = function() end,
      line = function() end,
      text = function() end,
      sprite = function() end,
    },
  }

  local function run_scenario(loop_name)
    local now = 10.0
    local inst = adm.new({ debug_output_title = "Debug Output: loop-" .. loop_name })
    assert(inst.scene.setup({ style = "modern", loop = loop_name }))
    local ok_lp, err_lp = inst:load_pack(ROOT .. "/samples/adm-dummy-quest")
    assert(ok_lp, err_lp)
    draw_calls = 0
    assert(inst:run({ clock = function() return now end }))

    if loop_name == "realtime_fixed" then
      local on_frame = _G._last_opts.on_frame
      now = 10.0; on_frame(0) -- first turn
      inst:dispatch_click(500, 560, "WALK")
      for _ = 1, 60 do now = now + (1 / 60); on_frame(1 / 60) end
      inst:dispatch_click(760, 480) -- talk NPC
      for _ = 1, 120 do now = now + (1 / 60); on_frame(1 / 60) end
      if inst.dialog.active then
        while inst.dialog.active do inst.dialog:advance() end
      end
      inst:dispatch_click(1060, 300, "USE")
      for _ = 1, 60 do now = now + (1 / 60); on_frame(1 / 60) end
    else
      local on_frame = _G._last_opts.on_frame
      now = 10.0; on_frame(0)
      -- Calling on_frame with elapsed wall clock MUST NOT advance "step" loop or draw
      now = 15.0; on_frame(5.0)
      assert_eq(inst.loop.tick, 0, "step loop must not auto-advance on wall clock")
      assert_eq(draw_calls, 0, "step loop must not draw unless requested")

      inst:dispatch_click(500, 560, "WALK")
      inst:step(60)
      inst:dispatch_click(760, 480)
      inst:step(120)
      if inst.dialog.active then
        while inst.dialog.active do inst.dialog:advance() end
      end
      inst:dispatch_click(1060, 300, "USE")
      inst:step(60)
      -- Explicit draw request renders once
      inst:step(0, { draw = true })
      assert_eq(draw_calls, 1, "step loop with draw=true must draw once")
    end

    local p = inst:player()
    return {
      tick = inst.loop.tick,
      x = p.x,
      y = p.y,
      state = p.state,
      dir = p.dir,
      met_npc = inst.flags.met_npc,
      room_cleared = inst.flags.room_cleared,
    }
  end

  local r_rt = run_scenario("realtime_fixed")
  local r_st = run_scenario("step")
  _G._last_opts = nil
  _G.pyro = saved_pyro

  assert_eq(r_st.tick, r_rt.tick, "tick must match between realtime_fixed and step")
  assert_eq(r_st.x, r_rt.x, "player.x must match")
  assert_eq(r_st.y, r_rt.y, "player.y must match")
  assert_eq(r_st.state, r_rt.state, "player.state must match")
  assert_eq(r_st.dir, r_rt.dir, "player.dir must match")
  assert_eq(r_st.met_npc, r_rt.met_npc, "met_npc flag must match")
  assert_eq(r_st.room_cleared, r_rt.room_cleared, "room_cleared flag must match")
end)

test("draw order: bg -> midground -> actor -> world label -> dialog/choices -> menu -> cutscene (no double draw)", function()
  local saved_pyro = _G.pyro
  local log = {}
  local sprites = {
    bg = { id = "bg" },
    actor = { id = "actor" },
  }
  _G.pyro = {
    game = {
      clear = function() end,
      load_sprite = function(p)
        if tostring(p):find("bg", 1, true) then return sprites.bg, 1280, 720 end
        return sprites.actor, 64, 128
      end,
      sprite = function(sp)
        if sp == sprites.bg then log[#log + 1] = "bg"
        elseif sp == sprites.actor then log[#log + 1] = "actor" end
      end,
      fill = function() end,
      rect = function() end,
      line = function() end,
      text = function(_x, _y, s)
        local t = tostring(s or "")
        if t:find("%[idle/", 1) then
          log[#log + 1] = "world_label"
        elseif t == "hello_dialog" then
          log[#log + 1] = "dialog"
        elseif t == "1. opt_a" then
          log[#log + 1] = "choices"
        elseif t == "PIE_BTN" then
          log[#log + 1] = "menu"
        elseif t == "CS_TEXT" then
          log[#log + 1] = "cutscene"
        end
      end,
    },
  }

  local inst = adm.new({ debug_output_title = "Debug Output: draw-order", show_debug = false })
  assert_eq(adm.VERSION, "0.5.0")
  local ok_lp, err_lp = inst:load_pack(ROOT .. "/samples/adm-dummy-quest")
  assert(ok_lp, err_lp)
  inst.menu = adm.modules.menu.new({ screen_w = 1280, screen_h = 720 })
  inst.cutscene = adm.modules.cutscene.new({})

  -- Legacy game calls menu:draw and cutscene:draw inside midground_draw; ADM must suppress duplicates.
  inst.midground_draw = function(g, W, H)
    log[#log + 1] = "midground"
    inst.menu:draw(g, W, H)
    inst.cutscene:draw(g, W, H)
  end

  inst:say("player", "hello_dialog")
  inst:ask({ { id = "a", text = "opt_a" } }, function() end, { speaker = "player" })
  assert(inst.menu:open({ x = 640, y = 360, title = "M", items = { { id = "p", label = "PIE_BTN" } } }))
  assert(inst.cutscene:start({ id = "c", steps = { { id = "s1", dialogue = { speaker = "S", text = "CS_TEXT" } } } }))

  inst:render()

  local function first_idx(tag)
    for i, v in ipairs(log) do if v == tag then return i end end
    return nil
  end
  local function count_tag(tag)
    local n = 0
    for _, v in ipairs(log) do if v == tag then n = n + 1 end end
    return n
  end

  local i_bg = first_idx("bg")
  local i_mid = first_idx("midground")
  local i_act = first_idx("actor")
  local i_lbl = first_idx("world_label")
  local i_dlg = first_idx("dialog")
  local i_ch = first_idx("choices")
  local i_menu = first_idx("menu")
  local i_cs = first_idx("cutscene")

  assert(i_bg and i_mid and i_act and i_lbl and i_dlg and i_ch and i_menu and i_cs,
    "all layers must be drawn: " .. table.concat(log, ","))
  assert(i_bg < i_mid, "bg before midground")
  assert(i_mid < i_act, "midground before actor")
  assert(i_act < i_lbl, "actor before world label")
  assert(i_lbl < i_dlg, "world label before dialog")
  assert(i_dlg < i_ch, "dialog before choices")
  assert(i_ch < i_menu, "choices before menu")
  assert(i_menu < i_cs, "menu before cutscene")

  -- Menu and cutscene must NOT be drawn twice despite midground_draw calling them
  assert_eq(count_tag("menu"), 1, "menu button must be drawn exactly once")
  assert_eq(count_tag("cutscene"), 1, "cutscene text must be drawn exactly once")

  _G.pyro = saved_pyro
end)

test("font declaration: API present uses load_font/set_font, text_width & line_h", function()
  local saved_pyro = _G.pyro
  local loaded = {}
  local active_font = nil
  local tw_calls = 0
  _G.pyro = {
    game = {
      clear = function() end,
      fill = function() end,
      rect = function() end,
      line = function() end,
      text = function() end,
      sprite = function() end,
      load_font = function(path, size, opts)
        loaded[#loaded + 1] = { path = path, size = size, opts = opts }
        return "FONT_H1", 14 -- custom line_h = 14
      end,
      set_font = function(h)
        active_font = h
        return true
      end,
      text_width = function(str, opts)
        tw_calls = tw_calls + 1
        local sc = (opts and opts.scale) or 1
        return #tostring(str or "") * 10 * sc
      end,
    },
  }

  local inst = adm.new({ debug_output_title = "Debug Output: font-on" })
  inst.menu = adm.modules.menu.new({ screen_w = 1280, screen_h = 720 })
  local ok_sc = inst.scene.setup({
    style = "modern",
    font = { path = "fonts/Test.ttf", size = 11, scale = 2 },
  })
  assert(ok_sc, "scene.setup with font must succeed")
  assert_eq(#loaded, 1)
  assert_eq(loaded[1].path, "fonts/Test.ttf")
  assert_eq(loaded[1].size, 11)
  assert_eq(active_font, "FONT_H1")
  assert_eq(inst._font.active, true)
  assert_eq(inst._font.line_h, 14)
  assert_eq(inst._font.scale, 2)

  -- Presentation layout uses custom line_h (14 * 2 = 28) & g.text_width (10 * len * scale)
  local pres = adm.modules.presentation
  local lay = pres.compute_box_overhead_layout("ABCD", 640, 360, 1280, 720, {
    scale = inst._font.scale,
    line_h = inst._font.line_h,
  }, _G.pyro.game)
  assert_eq(lay.line_h, 28, "box_overhead line_h must be font line_h * scale")
  assert_eq(lay.w, 80, "box_overhead width must come from g.text_width (4 * 10 * 2)")
  assert(tw_calls > 0, "g.text_width must be called")

  -- Menu layout uses font line_h & text_width
  assert(inst.menu:open({ x = 640, y = 360, title = "TT", items = { { id = "a", label = "WXYZ" } } }))
  local slot1 = inst.menu.last_layout.radial.slots[1]
  assert_eq(slot1.h, 28 + 12, "menu button height must expand for custom font line_h")
  assert_eq(slot1.w, 80 + inst.menu.btn_pad_x * 2, "menu button width must come from g.text_width")

  _G.pyro = saved_pyro
end)

test("font declaration: API missing or failing fails open and warns once", function()
  local saved_pyro = _G.pyro
  -- Case 1: API missing
  _G.pyro = { game = { clear = function() end, fill = function() end, rect = function() end, line = function() end, text = function() end, sprite = function() end } }
  local warns1 = {}
  local inst1 = adm.new({ debug_output_title = "Debug Output: font-missing" })
  inst1.dbg.warn = function(_self, msg) warns1[#warns1 + 1] = msg end
  assert(inst1.scene.setup({ font = { path = "fonts/Missing.ttf", size = 11, scale = 2 } }))
  assert(inst1.scene.setup({ font = { path = "fonts/Missing.ttf", size = 11, scale = 2 } }))
  assert_eq(inst1._font.active, false, "missing API must fail open to built-in font")
  assert_eq(#warns1, 1, "missing font API must warn exactly once")

  -- Case 2: load_font fails
  _G.pyro = {
    game = {
      load_font = function() return nil, "file not found" end,
      set_font = function() return true end,
    },
  }
  local warns2 = {}
  local inst2 = adm.new({ debug_output_title = "Debug Output: font-fail" })
  inst2.dbg.warn = function(_self, msg) warns2[#warns2 + 1] = msg end
  assert(inst2.scene.setup({ font = { path = "fonts/Bad.ttf", size = 11, scale = 2 } }))
  assert(inst2.scene.setup({ font = { path = "fonts/Bad.ttf", size = 11, scale = 2 } }))
  assert_eq(inst2._font.active, false, "failed load_font must fail open to built-in font")
  assert_eq(#warns2, 1, "failed load_font must warn exactly once")

  _G.pyro = saved_pyro
end)

-- say/ask take one table; face = script override of the facing rule
do
  local dialog_mod = require("modules.dialog")
  local function actor(dir)
    return { x = 100, y = 500, dir = dir, state = "idle",
      set_state = function(self, s, d) self.state = s; if d then self.dir = d end end }
  end
  local function run(name, fn)
    local ok, err = pcall(fn)
    if ok then passed = passed + 1; print("  [PASS] " .. name)
    else failed = failed + 1; print("  [FAIL] " .. name .. ": " .. tostring(err)) end
  end
  run("say face: back keeps the side, full hub is used as is, handler can take over", function()
    local a = actor("front_right")
    local d = dialog_mod.new({ actors = { a = a }, player_id = "a" })
    d:say("a", "x", { face = "back" })
    assert(a.dir == "back_right", a.dir)
    d:say("a", "x", { face = "front_left" })
    assert(a.dir == "front_left", a.dir)
    local asked
    d.ctx.on_face = function(_, dir) asked = dir; return true end
    d:say("a", "x", { face = "back" })
    assert(asked == "back_left" and a.dir == "front_left", tostring(asked) .. " " .. a.dir)
  end)
  run("say/ask accept one table", function()
    local a = adm.new({ debug_output_title = "Debug Output: say-table" })
    local got = {}
    a.dialog.say = function(_, who, text, o) got.say = { who, text, o.face } end
    a.dialog.ask = function(_, list, cb, o) got.ask = { #list, type(cb), o.speaker, o.face } end
    a:say({ who = "hero", text = "hi", face = "back" })
    a:ask({ choices = { "a", "b" }, on_pick = function() end, who = "hero", face = "front" })
    assert(got.say[1] == "hero" and got.say[2] == "hi" and got.say[3] == "back")
    assert(got.ask[1] == 2 and got.ask[2] == "function" and got.ask[3] == "hero" and got.ask[4] == "front")
  end)
end

do
  local idle = require("modules.idle")
  local ok, err = pcall(function()
    local s = idle.new({ plain = { front = { "p" }, back = { "q" } }, bored = { front = { "b" } },
      very_bored = { front = { "v" } }, signature = { front = { "s" } } })
    local function r() return 0 end
    local function at(sec) s:update(sec); local _, tier = s:pick("front", r); return tier end
    assert(at(10) == "plain")
    assert(at(35) == "bored")          -- quiet 45 s
    assert(at(5) == "plain")           -- minimum spacing
    assert(at(55) == "very_bored")     -- quiet 105 s
    assert(at(80) == "signature")      -- quiet 185 s
    s:touch(); assert(at(10) == "plain")
  end)
  if ok then passed = passed + 1; print("  [PASS] idle tiers get rarer")
  else failed = failed + 1; print("  [FAIL] idle tiers: " .. tostring(err)) end
end
do
  local mech_tests = require("tests.test_mechanisms")
  mech_tests(adm, test, assert_eq, assert_near)
end
do
  local lock_tests = require("tests.test_locks")
  lock_tests(adm, test, assert_eq)
end
do
  local rc_tests = require("tests.test_restart_and_click_dispatch")
  rc_tests(adm, test, assert_eq)
end

test("radial menu: UTF-8 wrap, outward push, screen clamp, and taller-box hit test", function()
  local menu_mod = require("modules.menu")
  local gs_mod = require("modules.game_settings")
  local defs = gs_mod.defaults()
  assert(defs.ui and type(defs.ui.menu_btn_max_w_px) == "number", "ui.menu_btn_max_w_px default missing")

  local function overlap(a, b)
    return a.x < b.x + b.w and a.x + a.w > b.x and a.y < b.y + b.h and a.y + a.h > b.y
  end
  local function valid_utf8(s)
    local i, len = 1, #s
    while i <= len do
      local b1 = s:byte(i)
      if b1 < 0x80 then
        i = i + 1
      elseif b1 >= 0xC2 and b1 <= 0xDF then
        if i + 1 > len then return false end
        local b2 = s:byte(i + 1)
        if b2 < 0x80 or b2 > 0xBF then return false end
        i = i + 2
      elseif b1 >= 0xE0 and b1 <= 0xEF then
        if i + 2 > len then return false end
        local b2, b3 = s:byte(i + 1, i + 2)
        if b2 < 0x80 or b2 > 0xBF or b3 < 0x80 or b3 > 0xBF then return false end
        i = i + 3
      elseif b1 >= 0xF0 and b1 <= 0xF4 then
        if i + 3 > len then return false end
        local b2, b3, b4 = s:byte(i + 1, i + 3)
        if b2 < 0x80 or b2 > 0xBF or b3 < 0x80 or b3 > 0xBF or b4 < 0x80 or b4 > 0xBF then return false end
        i = i + 4
      else
        return false
      end
    end
    return true
  end

  local cases = {
    { title = "Long Object Label", items = {
      { label = "Inspect" },
      { label = "Open Gently" },
      { label = "Supercalifragilistic" },
      { label = "More Options" },
    }},
    { title = "긴 이름표 테스트", items = {
      { label = "보기" },
      { label = "열어 보기" },
      { label = "띄어쓰기없는아주긴단어" },
      { label = "더보기" },
    }},
  }
  local positions = {
    { 640, 360 }, { 0, 0 }, { 1280, 0 }, { 0, 720 }, { 1280, 720 },
  }

  for _, c in ipairs(cases) do
    for _, pos in ipairs(positions) do
      local m = menu_mod.new({
        screen_w = 1280,
        screen_h = 720,
        radius = defs.ui.menu_radius_px,
        margin = defs.ui.menu_margin_px,
        btn_min_w = defs.ui.menu_btn_min_w_px,
        btn_max_w = defs.ui.menu_btn_max_w_px,
        btn_h = defs.ui.menu_btn_h_px,
      })
      local picked = nil
      m:open({ x = pos[1], y = pos[2], title = c.title, items = c.items, on_select = function(it) picked = it.label end })
      local lay = m:relayout()
      local boxes = { lay.radial.title_rect }
      for _, sl in ipairs(lay.radial.slots) do boxes[#boxes + 1] = sl end
      for _, r in ipairs(boxes) do
        assert(r.x >= 0 and r.y >= 0 and r.x + r.w <= 1280 and r.y + r.h <= 720, "box left screen")
        assert(r.w <= defs.ui.menu_btn_max_w_px, "box exceeded max width")
        for _, ln in ipairs(r.lines or {}) do assert(valid_utf8(ln), "invalid utf8 line") end
      end
      for i = 1, #boxes do
        for j = i + 1, #boxes do
          assert(not overlap(boxes[i], boxes[j]), "radial boxes must not overlap")
        end
      end
      assert(#lay.radial.title_rect.lines >= 2, "long title should wrap")
      -- Hit test at bottom edge of wrapped slot 2
      local s2 = lay.radial.slots[2]
      assert(#s2.lines >= 1)
      m:on_mouse_move(s2.x + math.floor(s2.w / 2), s2.y + s2.h - 1, true)
      assert_eq(m.hovered_slot, 2, "hover bottom edge of wrapped slot 2")
      m:on_mouse(s2.x + math.floor(s2.w / 2), s2.y + s2.h - 1, "left", true)
      assert_eq(picked, s2.label, "click bottom edge of wrapped slot 2")
    end
  end
end)

test("dialog_auto_advance: default true, game-level false, load_data pack, per-step wins", function()
  -- 1) Default: auto-advance ON
  local inst_on = adm.new({})
  assert_eq(inst_on.dialog_auto_advance, true, "default dialog_auto_advance should be true")
  inst_on.dialog:say("hero", "Hello world")
  assert(type(inst_on.dialog.current_line.timeout) == "number" and inst_on.dialog.current_line.timeout >= 1.5,
    "default should assign auto-advance timeout")
  inst_on.dialog:update(10.0)
  assert_eq(inst_on.dialog.active, false, "default dialog should auto-advance after timeout")

  -- Per-step auto_advance=false and timeout=false override default true
  inst_on.dialog:say("hero", "Stay here", { auto_advance = false })
  assert_eq(inst_on.dialog.current_line.timeout, nil, "step auto_advance=false overrides game default")
  inst_on.dialog:update(10.0)
  assert_eq(inst_on.dialog.active, true, "line with step auto_advance=false stays open")
  inst_on.dialog:advance()
  assert_eq(inst_on.dialog.active, false, "manual advance closes line")

  inst_on.dialog:say("hero", "Stay here too", { timeout = false })
  assert_eq(inst_on.dialog.current_line.timeout, nil, "step timeout=false overrides game default")

  -- 2) Game-level false via adm.new({ dialog_auto_advance = false })
  local inst_off = adm.new({ dialog_auto_advance = false })
  assert_eq(inst_off.dialog_auto_advance, false, "dialog_auto_advance=false should be stored")
  inst_off.dialog:say("hero", "Wait for click")
  assert_eq(inst_off.dialog.current_line.timeout, nil, "dialog_auto_advance=false sets timeout=nil")
  inst_off.dialog:update(10.0)
  assert_eq(inst_off.dialog.active, true, "line must stay open until player advances")
  inst_off.dialog:advance()
  assert_eq(inst_off.dialog.active, false, "manual advance closes line")

  -- Per-step auto_advance=true and explicit timeout win over game-level false
  inst_off.dialog:say("hero", "Auto this one", { auto_advance = true })
  assert(type(inst_off.dialog.current_line.timeout) == "number" and inst_off.dialog.current_line.timeout >= 1.5,
    "step auto_advance=true overrides game-level false")
  inst_off.dialog:update(10.0)
  assert_eq(inst_off.dialog.active, false, "line with step auto_advance=true auto-advances")

  inst_off.dialog:say("hero", "Timed line", { timeout = 0.5 })
  assert_eq(inst_off.dialog.current_line.timeout, 0.5, "step timeout overrides game-level false")
  inst_off.dialog:update(0.6)
  assert_eq(inst_off.dialog.active, false, "line with explicit step timeout auto-advances")

  -- 3) Game-level false via load_data({ pack = { dialog_auto_advance = false } })
  local inst_pack = adm.new({})
  assert_eq(inst_pack.dialog_auto_advance, true)
  local ok_ld = inst_pack:load_data({
    pack = { id = "t", player_id = "hero", start_room = "r1", dialog_auto_advance = false },
    rooms = { id = "r1", width = 640, height = 360 },
    actors = { hero = { id = "hero", x = 100, y = 200 } },
    scripts = {},
  })
  assert_eq(ok_ld, true, "load_data succeeds")
  assert_eq(inst_pack.dialog_auto_advance, false, "pack.dialog_auto_advance=false applied")
  inst_pack.dialog:say("hero", "Wait from pack")
  assert_eq(inst_pack.dialog.current_line.timeout, nil, "pack option sets timeout=nil")
end)

for _, extra in ipairs({
  "tests/test_slider.lua",
  "tests/test_talk_turn.lua",
  "tests/test_click_stuck.lua",
  "tests/test_lock_lifetime.lua",
  "tests/test_dock_quit.lua",
  "tests/test_turn_wait_click.lua",
}) do
  test("suite: " .. extra, function()
    dofile(ROOT .. "/" .. extra)
  end)
end

print(string.format("=== Result: %d passed, %d failed ===", passed, failed))
if failed > 0 then os.exit(1) end
