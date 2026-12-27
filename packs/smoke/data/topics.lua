-- packs/smoke/data/topics.lua (topic_popup 모드용)
return {
  {
    id = "t_guide_greet",
    npc = "guide",
    label = "L_topic_greet",
    cond = { not_seen_topic = "t_guide_greet" },
    lines = { "L_garden_002" },
    on_end = { { action = "set_flag", flag = "met_guide", value = true } },
  },
}
