-- core/profiles/sierra.lua — 시에라 4동사 프로파일 (예: The Colonel's Bequest)
-- Pure Lua 5.1 compatible.

return {
  id = "sierra",
  label = "시에라 4동사",
  resolution = { w = 1280, h = 720 },

  verbs = {
    { id = "walk", label = "걷기",   icon = "ui/ui_verb_walk.webp", prefix = "→ " },
    { id = "talk", label = "말하기", icon = "ui/ui_verb_talk.webp", prefix = "💬 " },
    { id = "hand", label = "만지기", icon = "ui/ui_verb_hand.webp", prefix = "✋ " },
    { id = "look", label = "보기",   icon = "ui/ui_verb_look.webp", prefix = "👁 " },
  },
  verb_bar = "always",
  cursor = "verb",
  inventory = {
    slots = 8,
    style = "grid",
    auto_hide = false,
    drag_combine = false,
  },

  dialogue = "topic_popup",
  closeup_panel = false,
  tooltip_names = false,

  schedule = "scripted",
  death = { enabled = true, resume = true },
  chapter_cards = false,
  default_scene_kind = "narration",
}
