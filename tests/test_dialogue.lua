-- tests/test_dialogue.lua — Tests for core/dialogue.lua (topic_popup & tree modes)
-- Run: luajit tests/test_dialogue.lua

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

local dlg = require("core.dialogue")

local function make_state(dialogue_mode)
  local st = {
    profile = { dialogue = dialogue_mode, closeup_panel = (dialogue_mode == "closeup_tree") },
    flags = {},
    vars = {},
    inventory = {},
    seen_topics = {},
    pack = {
      data = {
        topics = {
          {
            id = "t_alibi", npc = "lil", label = "L_topic_alibi",
            cond = { not_seen_topic = "t_alibi" },
            lines = { "L_a1", "L_a2" },
            on_end = { { action = "set_flag", flag = "asked_alibi", value = true } },
          },
          {
            id = "t_secret", npc = "lil", label = "L_topic_secret",
            cond = { flag = "knows_secret" },
            lines = { "L_a1" },
          },
        },
        dialogue_trees = {
          lil_1 = {
            id = "lil_1", npc = "lil", prompt = "L_tree_prompt",
            choices = {
              { label = "L_tree_a", ["goto"] = "lil_2", on_pick = { { action = "set_flag", flag = "picked_a", value = true } } },
              { label = "L_tree_b", ["goto"] = "end" },
            },
          },
          lil_2 = {
            id = "lil_2", npc = "lil", prompt = "L_tree_reply",
            choices = {
              { label = "L_tree_b", ["goto"] = "end" },
            },
          },
        },
      },
    },
    _exec_actions = function(s, actions)
      for _, a in ipairs(actions or {}) do
        if a.action == "set_flag" then s.flags[a.flag] = (a.value == nil) and true or a.value end
      end
    end,
  }
  return st
end

-- 1. topic_popup mode (Sierra)
local s1 = make_state("topic_popup")
local avail = dlg.available_topics(s1, "lil")
check("topic_popup filters out locked topic", #avail == 1 and avail[1].id == "t_alibi")
check("dialogue.start opens topic menu", dlg.start(s1, "lil") == true and s1.dialogue.mode == "topic_popup")
local _, wait_t = dlg.advance(s1)
check("advance while awaiting topic stays in menu", wait_t == "awaiting_topic")
check("pick_choice starts topic t_alibi", dlg.pick_choice(s1, 1) == true and s1.dialogue.topic_id == "t_alibi")
check("seen_topics records t_alibi", s1.seen_topics.t_alibi == true)
local _, step1 = dlg.advance(s1)
check("advance moves to line 2", step1 == "next_line" and s1.dialogue.line_index == 2)
local _, step2 = dlg.advance(s1)
check("advance ends topic & fires on_end", step2 == "ended" and s1.dialogue == nil and s1.flags.asked_alibi == true)
check("available_topics hides seen topic", #dlg.available_topics(s1, "lil") == 0)

-- 2. tree mode (LucasArts)
local s2 = make_state("tree")
check("tree start opens lil_1", dlg.start(s2, "lil", "lil_1") == true and s2.dialogue.mode == "tree")
local _, wait_c = dlg.advance(s2)
check("tree advance awaits choice", wait_c == "awaiting_choice")
check("tree pick choice 1 advances to lil_2", dlg.pick_choice(s2, 1) == true and s2.dialogue.node_id == "lil_2")
check("tree on_pick fired", s2.flags.picked_a == true)
local ok_end, end_state = dlg.pick_choice(s2, 1)
check("tree choice goto=end closes dialogue", ok_end == true and end_state == "ended" and s2.dialogue == nil)

-- 3. closeup_tree mode (Revolution)
local s3 = make_state("closeup_tree")
check("closeup_tree sets closeup=true", dlg.start_tree(s3, "lil_1") == true and s3.dialogue.closeup == true and s3.dialogue.mode == "closeup_tree")
check("dialogue.close clears state", dlg.close(s3) == true and s3.dialogue == nil)

print(string.format("ADV dialogue tests: %d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
