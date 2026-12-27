-- packs/_template/pack.lua — 최소 템플릿 팩 매니페스트
return {
  id = "template",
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
  start_room = "room_a",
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
