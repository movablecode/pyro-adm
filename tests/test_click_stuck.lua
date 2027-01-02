-- Neutral ADM regression test for click refusal logging, dialog hold release,
-- premature click_mark prevention, and orphaned lock watchdog.
-- Zero game-specific IDs, paths, or localized strings.

local adm = require("init")
local game_settings = require("modules.game_settings")
local click_dispatch = require("modules.click_dispatch")

local tmp_log = "/tmp/adm_test_click_refusals_" .. tostring(math.random(100000, 999999)) .. ".log"
os.remove(tmp_log)

local function make_inst()
  local inst = adm.new({ show_debug = false })
  inst.click_refusal_log_path = tmp_log
  inst:load_data({
    pack = { id = "t_stuck", title = "Test", player_id = "hero", start_room = "r1" },
    rooms = {
      {
        id = "r1",
        width = 800,
        height = 600,
        walk_area = { { 50, 300 }, { 750, 300 }, { 750, 550 }, { 50, 550 } },
        hotspots = {
          {
            id = "prop",
            rect = { x = 100, y = 320, w = 80, h = 80 },
            stand = { 220, 420 },
            menu = {
              { label = "Open", action = "modal", modal_id = "m1", walk = true },
            },
          },
        },
        spawns = { { id = "hero", x = 400, y = 420, dir = "front_left" } },
      },
    },
    actors = {
      hero = { id = "hero", name = "Hero", speed = 200 },
    },
  })
  inst:configure_click_dispatch({ stand_near_px = 24 })
  return inst
end

-- 1. game_settings exposes safety.stuck_lock_release_s
do
  local defs = game_settings.defaults()
  assert(defs.safety and defs.safety.stuck_lock_release_s == 4.0, "default safety.stuck_lock_release_s should be 4.0")
  local inst = make_inst()
  game_settings.apply(inst, defs, adm.modules)
  assert(inst.stuck_lock_release_s == 4.0, "apply should set inst.stuck_lock_release_s")
end

-- 2. push_locked refuses menu walk WITHOUT setting click_mark and logs with rate limit
do
  local inst = make_inst()
  local p = inst:player()
  p:lock("test_owner")
  inst.click_mark = nil
  local hs = inst.room.hotspots[1]
  local ok, r = inst:execute_menu_item(hs.menu[1], { kind = "hotspot", target = hs })
  assert(ok == false and r == "push_locked", "expected push_locked")
  assert(inst.click_mark == nil, "click_mark must stay nil on refused menu walk")
  assert(#(inst.click_refusal_log or {}) == 1, "expected 1 refusal log entry")
  inst:dispatch_click(500, 420)
  assert(#(inst.click_refusal_log or {}) == 1, "duplicate push_locked should be rate-limited")
end

-- 3. Orphaned overlay lock watchdog releases lock after timeout and writes log file
do
  local inst = make_inst()
  inst.stuck_lock_release_s = 0.5
  local p = inst:player()
  p:lock("dialog")
  for _ = 1, 20 do inst:world_tick(1 / 60) end
  assert(p:is_locked(), "watchdog must not release before timeout")
  for _ = 1, 20 do inst:world_tick(1 / 60) end
  assert(not p:is_locked(), "watchdog must release orphaned lock")
  local f = io.open(tmp_log, "r")
  assert(f, "log file should exist")
  local text = f:read("*a")
  f:close()
  assert(text:find("watchdog_release", 1, true), "log should contain watchdog_release")
end

-- 4. Watchdog keeps lock while dialog is active
do
  local inst = make_inst()
  inst.stuck_lock_release_s = 0.2
  local p = inst:player()
  inst.dialog:begin_hold({ "hero" })
  inst.dialog:say("hero", "hello", { timeout = false })
  for _ = 1, 30 do inst:world_tick(1 / 60) end
  assert(p:is_locked(), "watchdog must respect active dialog")
  inst.dialog:finish({ release_hold = true })
  assert(not p:is_locked(), "finish(release_hold=true) must unlock")
end

os.remove(tmp_log)
print("TEST_CLICK_STUCK_OK")
