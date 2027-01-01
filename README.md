# pyro-adm

Standalone pure-Lua adventure middleware for `pyro.game` (`pyro >= 0.9.16`).
Independent sibling plugin to `pyro-acm` — **zero dependency on ACM**.

## Modules
- `modules/debug_output.lua` — Fail-open wrapper over Pyro core `pyro.debug_output`
- `modules/loop.lua` — SCUMM-style 9-slot scheduler with fixed `1/60s` ticks, half-tick rounding, `max_accum`, and room-transition input guard
- `modules/projection.lua` — Flat-floor pinhole camera projection (`z_to_y`, `y_to_z`, `height_px`, `scale`)
- `modules/action_queue.lua` — Category-aware `ActionQueue` (`push`, `push_front`, `cancel_category`, `hold/release`)
- `modules/actions.lua` — Core actions (`walk` with path smoothing / measured `move_px_per_frame` / `start-loop-stop` / `walk_pairs`, `face`, `wait`, `look`, `talk`, `use`)
- `modules/world.lua` — Room loader, `walk_area` polygon containment/clamping, obstacle push-out, depth/camera scale
- `modules/actor.lua` — Entity + 8-dir (`5 canonical + 3 flip`) v0.3 common motions, variants, rewind, hubs, overrides, `frame_steps`, anchor-flipped bounds
- `modules/hotspot.lua` — Pixel-coordinate hit-testing (shared single source of truth for ADMEX)
- `modules/dialog.lua` — Intent-only script/dialog runner (`say`, `ask`, `choose`, `set_flag`, `require_flag`/`else_text`, `target` facing, `voice_anims`, `manages_speaker_state`)
- `modules/presentation.lua` — Built-in ADM presentation styles (`box_overhead` speech box, `near_speakers` choices, UTF-8 wrapping & auto-advance timing)
- `modules/menu.lua` — Generic radial + expandable vertical list context menu
- `modules/cutscene.lua` — Data-driven cutscene timeline player (panels, SFX text slam, shake, pause, dialogue, `pyro.sound`)
- `modules/styles.lua` — Presentation style registry (`register` / `select` / presets `modern` & `classic_scumm` stub / per-role overrides)
- `modules/save.lua` — Pure-data snapshot save/load (no coroutine serialization)
- `modules/renderer.lua` — `pyro.game` renderer with read-only `capture_snapshot` / `draw_snapshot`, built-in speech/choice drawing, `preload`, `clear_sprites`, soft shadows, `midground_draw`

## Docs
- `docs/direction.md` — Direction library model, "department store" rule, and "selection over replacement" architecture
- `docs/catalog.md` — Selectable presentation styles by role, inputs, and status
- `docs/pie-menu.md` — Radial pie menu operating rules and appearance constraints
- `docs/core-loop.md` — World-tick / draw-tick separation, half-tick rounding, and loading-time clock rule
- `docs/migration-plan.md` — Candidates for migrating reusable mechanisms from game scripts (`m0`) into ADM, plus `classic_scumm` design
- `design/8dir-direction-model.md` — 8-direction motion model
- `design/v0.3-common-motions.md` — v0.3 common motions design

## Presentation Standard
ADM owns all presentation styles inside the library. Games select styles declaratively via `inst.scene.setup { style = "modern", speech = "box_overhead", choices = "near_speakers", actors = { ... } }` and send intent only (`say(actor, text)`, `ask(options, callback)`).
- 원하는 연출이 없으면 게임에 직접 그리지 않고 **ADM 에 새 방식을 추가한다.**
- `set_presenter` / `presenter_draw` 는 옛 게임 호환용 **폐기 예정(deprecated)** 기능이며 권장하지 않는다 (사용 시 경고 1회 출력).

## Changelog
- **0.4.0**
  - Merged game-verified ADM from a test game build while preserving all v0.3.0 features (`variants`, `rewind`, `snap_idle_dir`, v0.3 lowercase `clip_ids`, `design/v0.3-common-motions.md`).
  - Fixed-tick world loop (`1/60s`, half-tick rounding) decoupled from read-only `draw_tick()` snapshots (`capture_snapshot`, `draw_snapshot`, `set_draw_cap`).
  - Loading-time rule: world clock starts on the first `on_frame` turn, plus `inst:reset_world_clock([now])` / `loop:reset_clock()` for room transitions and heavy loads.
  - Added `modules/projection.lua`, `modules/menu.lua`, `modules/cutscene.lua`.
  - Extended `actor.lua` (`hubs`, `set_override`/`clear_override`, `frame_steps`, `override_speed`, anchor-flipped `bounds`), `actions.lua` (path smoothing, measured `move_px_per_frame`, `start`/`loop`/`stop` phases, `walk_pairs`, camera depth walk), `world.lua` (camera scale + obstacle push-out), `dialog.lua` (`manages_speaker_state`), `renderer.lua` (`preload`, `clear_sprites`, shadows, `midground_draw`).
  - Added `docs/core-loop.md` and `docs/migration-plan.md`.
- **0.3.0** — v0.3 common motions (`variants`, `rewind`, `snap_idle_dir`, v0.3 `clip_ids`).
- **0.2.0** — 8-direction motion model (5 canonical + 3 flip).
- **0.1.0** — Initial standalone pure-Lua ADM.

## Sample Pack: `adm-dummy-quest`
Minimal 1-room, 2-actor, 2-hotspot dummy game (`samples/adm-dummy-quest/`) verifying walk/talk/look/use, dialog flow, flags, and save/restore.
- Launch from Pyro Command Palette: **`ADM: Play adm-dummy-quest`** (`adm:dummy`)
- Controls: left-click (smart WALK/TALK/LOOK/USE), right-click (`USE`), `1-4` (select verb), `Space`/`Enter`/click (advance dialog), `F1` (toggle walk-area/hotspot debug overlay).

## Tests
```sh
luajit tests/run_all.lua
```
