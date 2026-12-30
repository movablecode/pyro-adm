# pyro-adm

Standalone pure-Lua adventure middleware for `pyro.game` (`pyro >= 0.9.16`).
Independent sibling plugin to `pyro-acm` — **zero dependency on ACM**.

## Modules
- `modules/debug_output.lua` — Fail-open wrapper over Pyro core `pyro.debug_output`
- `modules/loop.lua` — SCUMM-style 9-slot scheduler with `dt_clamp` and room-transition input guard
- `modules/action_queue.lua` — Category-aware `ActionQueue` (`push`, `push_front`, `cancel_category`, `hold/release`)
- `modules/actions.lua` — Core actions (`walk`, `face`, `wait`, `look`, `talk`, `use`)
- `modules/world.lua` — Room loader, `walk_area` polygon containment/clamping, depth scale
- `modules/actor.lua` — Entity + 4-direction (`L/R/UP/DOWN`) `idle/walk/talk/oneshot` FSM + FLF `link_to` chaining
- `modules/hotspot.lua` — Pixel-coordinate hit-testing (shared single source of truth for ADMEX)
- `modules/dialog.lua` — Deterministic script/dialog runner (`set_flag`, `require_flag`/`else_text`)
- `modules/save.lua` — Pure-data snapshot save/load (no coroutine serialization)
- `modules/renderer.lua` — `pyro.game` renderer (bg, depth-sorted actors, debug outlines, verb bar, dialog box)

## Sample Pack: `adm-dummy-quest`
Minimal 1-room, 2-actor, 2-hotspot dummy game (`samples/adm-dummy-quest/`) verifying walk/talk/look/use, dialog flow, flags, and save/restore.
- Launch from Pyro Command Palette: **`ADM: Play adm-dummy-quest`** (`adm:dummy`)
- Controls: left-click (smart WALK/TALK/LOOK/USE), right-click (`USE`), `1-4` (select verb), `Space`/`Enter`/click (advance dialog), `F1` (toggle walk-area/hotspot debug overlay).

## Tests
```sh
luajit tests/run_all.lua
```
