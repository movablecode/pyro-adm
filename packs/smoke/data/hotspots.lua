-- packs/smoke/data/hotspots.lua
return {
  {
    id = "hs_hall_table",
    room = "hall",
    rect = { x = 420, y = 320, w = 220, h = 180 },
    name = "L_hs_table_name",
    verbs = {
      look = "L_hall_001",
      hand = "L_hall_002",
      pick_up = "L_hall_002",
      talk = { npc = "guide" },
    },
    once = false,
    ["then"] = {
      { action = "give", item = "smoke_key" },
    },
  },
  {
    id = "hs_garden_gate",
    room = "garden",
    rect = { x = 520, y = 200, w = 240, h = 340 },
    name = "L_hs_gate_name",
    verbs = {
      look = "L_garden_001",
      hand = { scene = "intro" },
      use = { scene = "intro" },
      open = { scene = "intro" },
      talk = { npc = "guide" },
    },
    cond = { flag = nil },
    once = false,
  },
}
