return {
  talk_npc = {
    { speaker = "player", text = "Hello! Is this the ADM test room?" },
    { speaker = "npc",    text = "Yes! Welcome to adm-dummy-quest." },
    { speaker = "npc",    text = "Try using the door on the right now!" },
    { set_flag = "met_npc", value = true },
  },
  look_npc = {
    { speaker = "player", text = "A friendly guide waiting to test dialog." },
  },
  look_sign = {
    { speaker = "player", text = "ADM Dummy Quest: walk, talk, look, use." },
  },
  look_door = {
    { speaker = "player", text = "The exit door. I should talk to Guide first." },
  },
  use_door = {
    { require_flag = "met_npc", else_text = "Talk to Guide before opening the door." },
    { speaker = "player", text = "The door unlocked! Test complete!" },
    { set_flag = "room_cleared", value = true },
  },
}
