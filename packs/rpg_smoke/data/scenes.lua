-- packs/rpg_smoke/data/scenes.lua
return {
  intro = {
    id = "intro",
    kind = "narration",
    frames = {
      { image = "assets/ill/dg_cell_1.webp", fade = 0.5, hold = 0, effect = "fade" },
    },
    lines = { "L_scene_intro_001" },
    text_style = { size = 22, band = true, align = "center", typewriter = 0 },
    skippable = true,
    on_end = { { action = "goto_room", room = "cell_1" } },
  },
}
