-- packs/rpg_smoke/data/dungeon.lua — 3셀 격자 던전 (CONTRACT.md 준수)
return {
  grid = { w = 4, h = 4 },
  start_cell = 1,
  start_facing = "e",
  cells = {
    [1] = {
      x = 0,
      y = 0,
      image = "assets/ill/dg_cell_1.webp",
      desc = "L_cell_1_desc",
      walls = { n = true, e = false, s = true, w = true },
      exits = {
        e = { cell = 2 },
      },
    },
    [2] = {
      x = 1,
      y = 0,
      image = "assets/ill/dg_cell_2.webp",
      desc = "L_cell_2_desc",
      walls = { n = true, e = false, s = true, w = false },
      exits = {
        w = { cell = 1 },
        e = { cell = 3, locked = "iron_key" },
      },
    },
    [3] = {
      x = 2,
      y = 0,
      image = "assets/ill/dg_cell_3.webp",
      desc = "L_cell_3_desc",
      walls = { n = true, e = true, s = true, w = false },
      exits = {
        w = { cell = 2 },
      },
    },
  },
}
