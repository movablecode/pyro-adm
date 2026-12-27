-- packs/smoke/pack.lua — 스모크 테스트 팩 (방 2, 출구 1, 히트스팟 2, 아이템 1, 씬 1)
return {
  id = "smoke",
  title = "L_ui_title",
  version = "0.1.0",
  profile = "sierra",
  resolution = { w = 1280, h = 720 },
  modules = {
    schedule = false,
    deduction = false,
    endings = false,
    grades = false,
    journal = false,
  },
  start_room = "hall",
  start_clock = { day = 1, hour = 19, minute = 0 },
  data = {
    rooms = "data.rooms",
    exits = "data.exits",
    hotspots = "data.hotspots",
    items = "data.items",
    topics = "data.topics",
    dialogue_trees = "data.dialogue_trees",
    scenes = "data.scenes",
  },
  lines = "text.ko.lines",
  assets = "assets/",
}
