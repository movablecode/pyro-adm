-- Neutral ADM regression test: clicking during _pending_talk_turn while push-locked
-- by a dialog hold must flush the turn instead of refusing with push_locked, and
-- click refusal logs include session header, wall clock, hold participants, chain/session.
-- Zero game-specific IDs, paths, or localized strings.

local adm = require("init")
local click_dispatch = require("modules.click_dispatch")

local tmp_log = "/tmp/adm_test_turn_wait_" .. tostring(math.random(100000, 999999)) .. ".log"
os.remove(tmp_log)

local function make_inst(log_path)
  local inst = adm.new({ show_debug = false })
  inst.click_refusal_log_path = log_path
  inst:load_data({
    pack = { id = "t_turn", title = "Test", player_id = "hero", start_room = "r1" },
    rooms = {
      {
        id = "r1",
        width = 800,
        height = 600,
        walk_area = { { 50, 300 }, { 750, 300 }, { 750, 550 }, { 50, 550 } },
        hotspots = {},
        spawns = {
          { id = "hero", x = 300, y = 420, dir = "back_left" },
          { id = "npc1", x = 420, y = 420, dir = "front_left" },
        },
      },
    },
    actors = {
      hero = { id = "hero", name = "Hero", speed = 200 },
      npc1 = { id = "npc1", name = "NPC", speed = 150 },
    },
  })
  inst:configure_click_dispatch({ stand_near_px = 24 })
  return inst
end

-- 1. Click during _pending_talk_turn while dialog hold locks the player must flush turn.
do
  local inst = make_inst(tmp_log)
  local flushed = false
  inst.dialog:begin_hold({ "hero", "npc1" })
  inst.active_talk_npc = "npc1"
  inst._pending_talk_turn = { gen = 1 }
  inst.flush_pending_talk_turn = function(self)
    flushed = true
    self._pending_talk_turn = nil
    self:say("hero", "hello", { timeout = false, keep_hold = true })
    return true
  end

  local ok, r = inst:dispatch_click(500, 420)
  assert(ok and r == "talk_turn_flush", "expected talk_turn_flush, got " .. tostring(ok) .. " " .. tostring(r))
  assert(flushed, "expected flush_pending_talk_turn to be called")
  assert(inst.dialog.active, "expected dialog line to start after flush")
  inst.dialog:cancel()
end

-- 2. Refusal log format includes session header, wall clock, hold_by, chain, session, npc.
do
  local inst = make_inst(tmp_log)
  inst.dialog:begin_hold({ "hero", "npc1" })
  inst.active_talk_npc = "npc1"
  local ok, r = inst:dispatch_click(500, 420)
  assert(ok == false and r == "push_locked", "expected push_locked")
  local f = io.open(tmp_log, "r")
  assert(f, "log file should exist")
  local text = f:read("*a")
  f:close()
  assert(text:find("=== session start %d%d%d%d%-%d%d%-%d%d %d%d:%d%d:%d%d"), "missing session start header")
  assert(text:find("%[%d%d%d%d%-%d%d%-%d%d %d%d:%d%d:%d%d t="), "missing wall clock timestamp")
  assert(text:find("hold_by=%[hero,npc1%]"), "missing hold_by")
  assert(text:find("chain=%d+"), "missing chain")
  assert(text:find("session=%d+"), "missing session")
  assert(text:find("npc=npc1"), "missing npc")
  assert(text:find("turn_wait=false"), "missing turn_wait")
  inst.dialog:cancel()
end

-- 3. resolve_refusal_log_path returns nil when disabled or headless without explicit path.
do
  local inst = make_inst(false)
  assert(click_dispatch.resolve_refusal_log_path(inst) == nil, "false path should disable file logging")
  inst.click_refusal_log_path = nil
  assert(click_dispatch.resolve_refusal_log_path(inst) == nil, "headless without pyro.game should not log to cwd")
end

os.remove(tmp_log)
print("OK test_turn_wait_click")
