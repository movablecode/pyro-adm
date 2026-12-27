# pyro-adventure (`v0.1.0`)

Multi-style point-and-click adventure middleware plugin for **pyro** supporting **Sierra**, **LucasArts**, and **Revolution** style profiles over a shared declarative data format and fullscreen scene/narration model.

## Layout
- `pyro-plugin.moon` / `init.lua` — pyro plugin entry (`adv:play`)
- `core/` — pure Lua 5.1 / LuaJIT runtime (`conditions`, `profile`, `runtime`, `dialogue`, `inventory`, `scene`, `save`, `input`, `render`)
- `core/profiles/` — `sierra.lua`, `lucasarts.lua`, `revolution.lua`
- `packs/_template/` — minimal starter pack
- `packs/smoke/` — 2-room smoke test pack
- `tools/validate.lua` — pack validator
- `tools/sim.lua` — smoke simulation runner
- `tests/` — LuaJIT unit & cross-profile integration tests

## Run Validator & Tests
```bash
luajit tools/validate.lua packs/smoke
for t in tests/test_*.lua; do luajit "$t"; done
```
