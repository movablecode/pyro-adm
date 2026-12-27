-- core/profiles/revolution.lua — 레볼루션 2버튼 스마트 커서 프로파일 (예: 브로큰 소드)
-- Pure Lua 5.1 compatible.

return {
  id = "revolution",
  label = "레볼루션 2버튼 스마트",
  resolution = { w = 1280, h = 720 },

  verbs = {},
  verb_bar = "none",
  cursor = "smart2",
  inventory = {
    slots = 0,
    style = "bar",
    auto_hide = true,
    drag_combine = true,
  },

  dialogue = "closeup_tree",
  closeup_panel = true,
  tooltip_names = true,

  schedule = "autonomous",
  death = { enabled = true, resume = true },
  chapter_cards = true,
  default_scene_kind = "closeup",
}
