-- packs/rpg_smoke/data/progression.lua — 레벨업 임계값·성장표 (CONTRACT.md 준수)
return {
  thresholds = { [1] = 0, [2] = 10, [3] = 25, [4] = 50 },
  growth = { max_hp = 6, max_mp = 3, str = 2, dex = 1, def = 1 },
}
