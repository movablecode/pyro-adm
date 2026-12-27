-- core/profiles/lucasarts.lua — 루카스아츠 동사 문장 프로파일 (예: 원숭이 섬 / 인디아나 존스)
-- Pure Lua 5.1 compatible.

return {
  id = "lucasarts",
  label = "루카스아츠 동사 문장",
  resolution = { w = 1280, h = 720 },

  verbs = {
    { id = "open",    label = "열기",   icon = "ui/ui_verb_open.webp",    prefix = "열기: " },
    { id = "close",   label = "닫기",   icon = "ui/ui_verb_close.webp",   prefix = "닫기: " },
    { id = "push",    label = "밀기",   icon = "ui/ui_verb_push.webp",    prefix = "밀기: " },
    { id = "pull",    label = "당기기", icon = "ui/ui_verb_pull.webp",    prefix = "당기기: " },
    { id = "give",    label = "주기",   icon = "ui/ui_verb_give.webp",    prefix = "주기: " },
    { id = "pick_up", label = "줍기",   icon = "ui/ui_verb_pick_up.webp", prefix = "줍기: " },
    { id = "look",    label = "보기",   icon = "ui/ui_verb_look.webp",    prefix = "보기: " },
    { id = "talk",    label = "말하기", icon = "ui/ui_verb_talk.webp",    prefix = "말하기: " },
    { id = "hand",    label = "사용",   icon = "ui/ui_verb_hand.webp",    prefix = "사용: " },
  },
  verb_bar = "always",
  cursor = "sentence",
  inventory = {
    slots = 0,
    style = "bar",
    auto_hide = false,
    drag_combine = true,
  },

  dialogue = "tree",
  closeup_panel = false,
  tooltip_names = false,

  schedule = "scripted",
  death = { enabled = false, resume = true },
  chapter_cards = false,
  default_scene_kind = "cutscene",
}
