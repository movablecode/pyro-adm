return {
  id = "room_01",
  title = "ADM Dummy Room 01",
  bg = "assets/bg_room1.png",
  width = 1280,
  height = 720,
  walk_area = {
    { 100, 400 },
    { 1180, 400 },
    { 1220, 680 },
    { 60, 680 },
  },
  scale = {
    y_far = 400,
    y_near = 680,
    s_far = 0.80,
    s_near = 1.00,
  },
  spawns = {
    { id = "player", x = 260, y = 560, dir = "R" },
    { id = "npc",    x = 760, y = 540, dir = "L" },
  },
  hotspots = {
    {
      id = "sign",
      label = "Sign (LOOK)",
      kind = "object",
      default_verb = "LOOK",
      rect = { x = 440, y = 260, w = 140, h = 110 },
      look_script = "look_sign",
    },
    {
      id = "door",
      label = "Exit Door (USE)",
      kind = "door",
      default_verb = "USE",
      rect = { x = 1020, y = 200, w = 150, h = 240 },
      walk_to = { 1040, 460 },
      look_script = "look_door",
      use_script = "use_door",
    },
  },
}
