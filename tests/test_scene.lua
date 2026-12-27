-- tests/test_scene.lua — Tests for core/scene.lua (frames, narration, typewriter, choices, on_end)
-- Run: luajit tests/test_scene.lua

package.path = "./?.lua;./?/init.lua;" .. package.path

local pass, fail = 0, 0
local function check(name, cond, detail)
  if cond then
    pass = pass + 1
  else
    fail = fail + 1
    io.stderr:write("FAIL: " .. name .. (detail and (" — " .. tostring(detail)) or "") .. "\n")
  end
end

local scene_mod = require("core.scene")

local text_db = {
  L_1 = "첫 번째 나레이션 문장입니다.",
  L_2 = "두 번째 나레이션 문장입니다.",
  L_prompt = "어느 쪽을 선택할까?",
  L_ca = "잠긴 선택지",
  L_cb = "열린 선택지",
}

local function make_state()
  return {
    room_id = "room_a",
    mode = "room",
    flags = {},
    vars = {},
    inventory = {},
    seen_topics = {},
    pack = {
      data = {
        scenes = {
          intro = {
            id = "intro",
            kind = "narration",
            frames = {
              { image = "assets/ill/f1.webp", fade = 0.5, hold = 0 },
              { image = "assets/ill/f2.webp", fade = 0.5, hold = 0 },
            },
            lines = { "L_1", "L_2" },
            text_style = { size = 22, band = true, align = "center", typewriter = 0 },
            on_end = { { action = "set_flag", flag = "intro_done", value = true } },
            skippable = true,
          },
          typed = {
            id = "typed",
            kind = "narration",
            frames = { { image = "assets/ill/f1.webp", fade = 0.4, hold = 0 } },
            lines = { "L_1" },
            text_style = { typewriter = 20 },
            skippable = false,
          },
          pick = {
            id = "pick",
            kind = "choice",
            frames = { { image = "assets/ill/c1.webp" } },
            prompt = "L_prompt",
            choices = {
              { label = "L_ca", cond = { flag = "locked" }, on_pick = { { action = "set_flag", flag = "a", value = true } } },
              { label = "L_cb", on_pick = { { action = "set_flag", flag = "b", value = true } } },
            },
          },
        },
      },
    },
    _get_text = function(_, lid) return text_db[lid] or "" end,
    _exec_actions = function(s, actions)
      for _, a in ipairs(actions or {}) do
        if a.action == "set_flag" then s.flags[a.flag] = (a.value == nil) and true or a.value end
      end
    end,
  }
end

-- 1. Narration frames/lines/on_end
local st = make_state()
check("scene.start succeeds", scene_mod.start(st, "intro") == true and scene_mod.is_active(st) and st.mode == "scene")
check("starts at frame 1 line 1", st.scene.frame_index == 1 and st.scene.line_index == 1)
local ok1, r1 = scene_mod.advance(st)
check("first advance -> next_line & frame 2", ok1 and r1 == "next_line" and st.scene.line_index == 2 and st.scene.frame_index == 2)
local ok2, r2 = scene_mod.advance(st)
check("second advance -> ended & on_end fired", ok2 and r2 == "ended" and not scene_mod.is_active(st) and st.mode == "room" and st.flags.intro_done == true)

-- 2. Typewriter & non-skippable
local s2 = make_state()
check("typed scene starts", scene_mod.start(s2, "typed") == true)
check("typewriter starts incomplete", s2.scene.typewriter_done == false)
local _, tw_res = scene_mod.advance(s2)
check("advance completes typewriter first", tw_res == "typewriter_completed" and s2.scene.typewriter_done == true)
local sk_ok, sk_err = scene_mod.skip(s2)
check("non-skippable rejects skip", sk_ok == false and sk_err == "not_skippable")

-- 3. Choice filtering & on_pick
local s3 = make_state()
check("choice scene starts", scene_mod.start(s3, "pick") == true)
check("choice filters locked option", #s3.scene.choices == 1 and s3.scene.choices[1].label == "L_cb")
local _, aw = scene_mod.advance(s3)
check("choice scene awaits choice", aw == "awaiting_choice")
local pk_ok = scene_mod.pick_choice(s3, 1)
check("pick_choice fires on_pick & closes scene", pk_ok == true and s3.flags.b == true and not scene_mod.is_active(s3))

-- 4. Skip allowed
local s4 = make_state()
scene_mod.start(s4, "intro")
local ok_sk = scene_mod.skip(s4)
check("skippable scene skips cleanly", ok_sk == true and not scene_mod.is_active(s4))

print(string.format("ADV scene tests: %d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
