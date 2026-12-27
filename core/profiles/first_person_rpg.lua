-- core/profiles/first_person_rpg.lua — 1인칭 던전 RPG 프로파일 (Elvira / Wizardry 형식)
-- Pure Lua 5.1 compatible. 설계: 06-first-person-rpg.md §6.4

return {
  id = "first_person_rpg",
  label = "1인칭 던전 RPG",
  resolution = { w = 1280, h = 720 },

  verbs = {},
  verb_bar = "none",
  cursor = "fp_nav",
  movement = "grid",

  inventory = {
    slots = 0,
    style = "panel",
    auto_hide = false,
    drag_combine = false,
  },

  dialogue = "tree",
  closeup_panel = false,
  tooltip_names = false,

  schedule = "scripted",
  combat = "turn_based",
  rpg = true,

  death = { enabled = true, resume = true },
  chapter_cards = false,
  default_scene_kind = "narration",
}
