-- packs/smoke/data/dialogue_trees.lua (tree / closeup_tree 모드용)
return {
  guide_1 = {
    id = "guide_1",
    npc = "guide",
    prompt = "L_tree_prompt",
    choices = {
      { label = "L_tree_choice_a", goto = "end", cond = { item = "smoke_key" } },
      { label = "L_tree_choice_b", goto = "end" },
    },
  },
}
