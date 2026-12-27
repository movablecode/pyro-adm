-- core/dialogue.lua — Dual-mode dialogue engine: topic_popup (Sierra) + tree/closeup_tree (LucasArts/Revolution)

local conditions = require("core.conditions")

local M = {}

local function get_topics(st)
  return (st.pack and st.pack.data and st.pack.data.topics) or {}
end

local function get_trees(st)
  return (st.pack and st.pack.data and st.pack.data.dialogue_trees) or {}
end

local function exec_list(st, actions)
  if not actions or not st._exec_actions then return end
  st._exec_actions(st, actions)
end

function M.mode(st)
  if st and st.profile and st.profile.dialogue then
    return st.profile.dialogue
  end
  return "topic_popup"
end

function M.available_topics(st, npc)
  local out = {}
  local topics = get_topics(st)
  for _, t in ipairs(topics) do
    if (not npc or t.npc == npc) and conditions.eval(t.cond, st) then
      out[#out + 1] = t
    end
  end
  return out
end

function M.start_topic(st, topic_id)
  local topics = get_topics(st)
  local found = nil
  for _, t in ipairs(topics) do
    if t.id == topic_id then
      found = t
      break
    end
  end
  if not found then
    return false, "unknown_topic:" .. tostring(topic_id)
  end
  if not conditions.eval(found.cond, st) then
    return false, "condition_failed:" .. tostring(topic_id)
  end
  st.seen_topics = st.seen_topics or {}
  st.seen_topics[found.id] = true
  st.dialogue = {
    mode = "topic_popup",
    npc = found.npc,
    topic_id = found.id,
    lines = found.lines or {},
    line_index = 1,
    on_end = found.on_end,
    choices = nil,
    closeup = st.profile and st.profile.closeup_panel or false,
  }
  return true
end

local function build_tree_state(st, node)
  local visible_choices = {}
  for _, ch in ipairs(node.choices or {}) do
    if conditions.eval(ch.cond, st) then
      visible_choices[#visible_choices + 1] = ch
    end
  end
  local dmode = M.mode(st)
  if dmode == "topic_popup" then dmode = "tree" end
  st.dialogue = {
    mode = dmode,
    npc = node.npc,
    node_id = node.id,
    prompt = node.prompt,
    lines = node.prompt and { node.prompt } or {},
    line_index = 1,
    choices = visible_choices,
    on_end = node.on_end,
    closeup = st.profile and st.profile.closeup_panel or false,
  }
end

function M.start_tree(st, node_id)
  local trees = get_trees(st)
  local node = trees[node_id]
  if not node then
    return false, "unknown_dialogue_node:" .. tostring(node_id)
  end
  build_tree_state(st, node)
  return true
end

function M.start(st, npc, start_node)
  local dmode = M.mode(st)
  if dmode == "tree" or dmode == "closeup_tree" then
    local trees = get_trees(st)
    if start_node and trees[start_node] then
      return M.start_tree(st, start_node)
    end
    for id, node in pairs(trees) do
      if node.npc == npc then
        return M.start_tree(st, id)
      end
    end
    -- Fallback to topic_popup if pack only defined topics for this NPC
    local topics = M.available_topics(st, npc)
    if #topics > 0 then
      st.dialogue = {
        mode = "topic_popup",
        npc = npc,
        topic_id = nil,
        lines = {},
        line_index = 1,
        topics = topics,
        closeup = st.profile and st.profile.closeup_panel or false,
      }
      return true
    end
    return false, "no_dialogue_for_npc:" .. tostring(npc)
  end

  local topics = M.available_topics(st, npc)
  if #topics == 0 then
    return false, "no_topics_for_npc:" .. tostring(npc)
  end
  st.dialogue = {
    mode = "topic_popup",
    npc = npc,
    topic_id = nil,
    lines = {},
    line_index = 1,
    topics = topics,
    closeup = st.profile and st.profile.closeup_panel or false,
  }
  return true
end

function M.advance(st)
  local d = st and st.dialogue
  if not d then return false, "no_dialogue" end
  if d.choices and #d.choices > 0 then
    return true, "awaiting_choice"
  end
  if d.topics and not d.topic_id then
    return true, "awaiting_topic"
  end
  if d.line_index < #d.lines then
    d.line_index = d.line_index + 1
    return true, "next_line"
  end
  local on_end = d.on_end
  st.dialogue = nil
  exec_list(st, on_end)
  return true, "ended"
end

function M.pick_choice(st, idx)
  local d = st and st.dialogue
  if not d then return false, "no_dialogue" end
  if d.topics and not d.topic_id then
    local t = d.topics[idx]
    if not t then return false, "invalid_topic_index" end
    return M.start_topic(st, t.id)
  end
  if not d.choices then return false, "not_choice_state" end
  local ch = d.choices[idx]
  if not ch then return false, "invalid_choice_index" end
  local next_id = ch["goto"]
  local on_pick = ch.on_pick
  exec_list(st, on_pick)
  if not next_id or next_id == "end" then
    local on_end = d.on_end
    st.dialogue = nil
    exec_list(st, on_end)
    return true, "ended"
  end
  return M.start_tree(st, next_id)
end

function M.close(st)
  if st then st.dialogue = nil end
  return true
end

return M
