-- packs/smoke/data/scenes.lua (풀스크린 씬/나레이션)
return {
  intro = {
    id = "intro",
    kind = "narration",
    frames = {
      { image = "assets/ill/sc_intro_1.webp", fade = 0.6, hold = 0, effect = "fade" },
      { image = "assets/ill/sc_intro_2.webp", fade = 0.6, hold = 0, effect = "fade" },
    },
    lines = { "L_scene_intro_001", "L_scene_intro_002" },
    text_style = { size = 22, band = true, align = "center", typewriter = 0 },
    skippable = true,
    on_end = { { action = "goto_room", room = "hall" } },
  },
}
