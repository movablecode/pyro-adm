-- packs/_template/data/scenes.lua
return {
  intro = {
    id = "intro",
    kind = "narration",
    frames = {
      { image = "assets/ill/sc_intro.png", fade = 0.5, hold = 0, effect = "fade" },
    },
    lines = { "L_scene_intro_001" },
    text_style = { size = 22, band = true, align = "center", typewriter = 0 },
    skippable = true,
    on_end = { { action = "goto_room", room = "room_a" } },
  },
}
