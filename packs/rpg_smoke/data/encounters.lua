-- packs/rpg_smoke/data/encounters.lua — 턴제 전투 인카운터 (CONTRACT.md 준수)
return {
  {
    id = "enc_skeleton",
    cell = 2,
    chance = 1.0,
    image = "assets/ill/enc_skeleton.webp",
    enemies = {
      {
        id = "skeleton",
        name = "L_enemy_skeleton",
        hp = 12,
        max_hp = 12,
        atk = 4,
        def = 1,
        xp = 10,
      },
    },
    on_win = {
      { action = "give", item = "iron_key" },
      { action = "set_flag", flag = "won_skeleton" },
      { action = "say", line = "L_enc_skeleton_win" },
    },
    on_lose = {
      { action = "set_flag", flag = "party_wiped" },
      { action = "say", line = "L_enc_skeleton_lose" },
    },
  },
}
