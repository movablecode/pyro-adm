-- test_dock_quit.lua
-- Neutral ADM unit test for dock system quit behaviour.
-- Verifies that dock:perform_quit() calls pyro.game.close() (not only stop()),
-- and that dock:can_system_quit() reflects whether closing the window is possible.

local dock_mod = require("modules.dock")
local saved_pyro = _G.pyro

local function mock_pyro(has_stop, has_close)
  local calls = {}
  local game_tbl = {}
  if has_stop then
    game_tbl.stop = function() calls[#calls + 1] = "stop" end
  end
  if has_close then
    game_tbl.close = function() calls[#calls + 1] = "close" end
  end
  _G.pyro = { game = game_tbl }
  return calls
end

local function has_call(calls, name)
  for _, c in ipairs(calls) do
    if c == name then return true end
  end
  return false
end

-- 1. When both stop() and close() exist, quit must call close()
do
  local calls = mock_pyro(true, true)
  local d = dock_mod.new({})
  assert(d:can_system_quit() == true, "can_system_quit must be true when close exists")
  assert(d:perform_quit({}) == true, "perform_quit must return true when close exists")
  assert(has_call(calls, "close"), "perform_quit must call pyro.game.close()")
end

-- 2. When only stop() exists (no close, no on_quit), system quit is unavailable
do
  local calls = mock_pyro(true, false)
  local d = dock_mod.new({})
  assert(d:can_system_quit() == false, "can_system_quit must be false without close()")
  assert(d:perform_quit({}) == false, "perform_quit must return false without close()")
  assert(#calls == 0, "stop() must not be called as a substitute for close()")
end

-- 3. When only close() exists, quit works and calls close()
do
  local calls = mock_pyro(false, true)
  local d = dock_mod.new({})
  assert(d:can_system_quit() == true)
  assert(d:perform_quit({}) == true)
  assert(has_call(calls, "close"))
end

-- 4. Custom on_quit overrides pyro.game.close()
do
  local calls = mock_pyro(true, true)
  local hit = false
  local d = dock_mod.new({ on_quit = function() hit = true; return true end })
  assert(d:can_system_quit() == true)
  assert(d:perform_quit({}) == true)
  assert(hit, "custom on_quit must run")
  assert(not has_call(calls, "close") and not has_call(calls, "stop"))
end

_G.pyro = saved_pyro
print("PASS: test_dock_quit")
