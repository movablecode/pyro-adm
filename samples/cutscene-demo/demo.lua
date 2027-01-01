-- samples/cutscene-demo/demo.lua — Generic cutscene timeline sample data (zero game-specific values).
-- Can be loaded and stepped headlessly without any game pack or media files.

return {
  id = "cutscene-demo",
  title = "Sample Cutscene",
  steps = {
    {
      id = "panel_enter",
      bg_dim = "#00000088",
      panels = {
        {
          id = "p1",
          image = "sample_panel_1.png",
          x = 160,
          y = 120,
          w = 420,
          h = 280,
          enter = "slide",
          from = "left",
          duration = 0.25,
        },
        {
          id = "p2",
          image = "sample_panel_2.png",
          x = 700,
          y = 120,
          w = 420,
          h = 280,
          enter = "slam",
          delay = 0.1,
          duration = 0.2,
        },
      },
      duration = 0.5,
    },
    {
      id = "impact_and_line",
      sfx_text = {
        image = "sample_sfx.png",
        x = 640,
        y = 300,
        start_scale = 2.4,
        end_scale = 1.0,
        duration = 0.2,
        shake = { amp = 6, duration = 0.2 },
      },
      dialogue = {
        speaker = "Speaker A",
        text = "Sample cutscene dialogue line.",
        color = "#FFD166",
      },
      duration = 0.6,
    },
    {
      id = "freeze_and_clear",
      clear_sfx_text = true,
      pause = 0.15,
      dialogue = {
        speaker = "Speaker B",
        text = "Another sample line after pause.",
        color = "#9AD1FF",
      },
      duration = 0.4,
    },
  },
}
