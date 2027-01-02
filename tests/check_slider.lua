-- check_slider.lua — Neutral unit test for modules/slider.lua (no game-specific data).
-- Run: LUA_PATH="plugins/local/adm/?.lua;plugins/local/adm/?/init.lua;;" luajit check_slider.lua

local slider_mod = require("modules.slider")

local function approx(a, b, eps)
  return math.abs(a - b) <= (eps or 1e-6)
end

-- 1. Init, clamp, snap
local calls = {}
local s = slider_mod.new({
  min = 1.6,
  max = 3.0,
  step = 0.1,
  value = 1.6,
  on_change = function(v)
    calls[#calls + 1] = v
  end,
})

assert(approx(s:get_value(), 1.6), "initial value")
assert(approx(s:clamp_snap(0.2), 1.6), "clamp below min")
assert(approx(s:clamp_snap(9.9), 3.0), "clamp above max")
assert(approx(s:clamp_snap(2.24), 2.2), "snap down")
assert(approx(s:clamp_snap(2.26), 2.3), "snap up")
assert(approx(s:ratio(), 0.0), "ratio at min")

-- 2. Programmatic set_value callback behavior
s:set_value(2.0, false)
assert(approx(s:get_value(), 2.0), "silent set")
assert(#calls == 0, "silent set must not fire callback")

s:set_value(2.0, true)
assert(#calls == 0, "same value must not fire callback")

s:set_value(2.5, true)
assert(approx(s:get_value(), 2.5), "updated value")
assert(#calls == 1 and approx(calls[1], 2.5), "callback fired with 2.5")

-- 3. Draw sets rect and mouse press/drag/release works
local draw_calls = 0
local g = {
  fill = function() draw_calls = draw_calls + 1 end,
  rect = function() draw_calls = draw_calls + 1 end,
}
s:draw(g, 100, 50, 200, 32)
assert(draw_calls > 0, "draw issued primitives")

local tx, tw = s:track_bounds()
local cy = 50 + 16

local c1, r1 = s:on_mouse(tx, cy, "left", true)
assert(c1 and r1 == "slider_press", "press on track start")
assert(s.dragging == true, "dragging active")
assert(approx(s:get_value(), 1.6), "value at track start")

-- Drag past right edge -> clamps to 3.0
assert(s:on_mouse_move(tx + tw + 50, cy, true) == true, "drag consumed")
assert(approx(s:get_value(), 3.0), "drag clamped to max")

-- Right click while dragging is blocked
local cb, rb = s:on_mouse(0, 0, "right", true)
assert(cb and rb == "slider_drag_block", "right click blocked while dragging")

-- Release ends dragging
local cr, rr = s:on_mouse(0, 0, "left", false)
assert(cr and rr == "slider_release", "release handled")
assert(s.dragging == false, "dragging ended")

-- 4. set_range re-clamps current value
s:set_range(2.0, 2.5, 0.5)
assert(approx(s:get_value(), 2.5), "re-clamped to new max")
s:set_value(2.26, false)
assert(approx(s:get_value(), 2.5), "snapped to 0.5 step")

print("ALL CHECK_SLIDER PASSED")
