# ADM 연출 방식 카탈로그 (Catalog)

ADM 은 백화점처럼 다양한 연출 기법을 안에 두고, 게임은 **이름으로 고르고 값(그림, 색, 글, 소리)만** 넘긴다.
원하는 연출이 없으면 게임에 직접 그리지 않고 **ADM 에 새 방식을 추가한다.**

## 역할별 방식 목록

### `speech` (대사 표시)
| 방식 이름 | 입력값 | 상태 | 비고 |
|---|---|---|---|
| `box_overhead` | `speaker`, `text`, `color`(배우 선언), `anchor_x`, `anchor_top_y`, `speech_opts`(`scale`, `margin`, `max_width`, `bg_color`, `outline_color`) | **있음** | `modern` 프리셋 기본. 머리 위 반투명 상자, UTF-8 줄바꿈, 화면 경계/겹침 회피, 자동 넘김 시간 계산 |
| `overhead` | `box_overhead` 와 동일 | **있음** | `box_overhead` 별칭 |
| `box_with_face` | `speaker`, `face_sprite`, `text`, `color` | 예정 | 얼굴 초상화 + 대화 상자 |
| `bottom_panel` | `speaker`, `text`, `color` | 예정 | `classic_scumm` 하단 패널용 |
| `presenter` | `ctx.presenter.say`, `ctx.presenter.clear_say` | 폐기 예정(호환) | **권장하지 않음.** 사용 시 경고 1회 |

### `choices` (대화 선택지)
| 방식 이름 | 입력값 | 상태 | 비고 |
|---|---|---|---|
| `near_speakers` | `choices` (`{ text }` 또는 `{ say }` / `{ label }` / 문자열), `anchor`, `hovered_index`, `choices_opts`(`scale`, `bg`, `hover_bg`, `border`, `hover_border`) | **있음** | `modern` 프리셋 기본. 화자 근처 배치, 마우스/숫자키 선택, 화면 경계 클램핑 |
| `bottom_panel` | `choices` | 예정 | `classic_scumm` 하단 패널용 |
| `presenter` | `ctx.presenter.choice` | 폐기 예정(호환) | **권장하지 않음.** 사용 시 경고 1회 |

### `actions` (대상 행동 선택)
| 방식 이름 | 입력값 | 상태 | 비고 |
|---|---|---|---|
| `pie` | `title`, `target`, `items` (`{ id, label, action, children }`), `open_at`(`x`, `y`) | **있음** | `modern` 프리셋 기본. 고정 4칸 + 더보기 옆 펼침, 외곽선/연결선 없음 (`docs/pie-menu.md`) |
| `verb_panel` | `verbs`, `items` | 예정 | `classic_scumm` 하단 동사 패널용 |

### `inventory` (소지품 표시)
| 방식 이름 | 입력값 | 상태 | 비고 |
|---|---|---|---|
| `popup` | `items` (`{ id, name, icon }`) | 예정 | `modern` 프리셋 기본 슬롯 |
| `bottom_panel` | `items` | 예정 | `classic_scumm` 하단 소지품 패널용 |

### `loop` (메인 루프)
| 방식 이름 | 입력값 | 상태 | 비고 |
|---|---|---|---|
| `realtime_fixed` | `fixed_dt`(기본 `1/60`), `dt_clamp`, `max_accum`, `tick_log_path`(선택), `stall_log_path`(선택) | **있음** | 기본값. 고정 1/60s 월드틱(반 틱 반올림) + 읽기 전용 그리기틱, 첫 턴 시계 시작(로딩 제외) |
| `step` | `fixed_dt`(기본 `1/60`), `inst:step(n_ticks, { draw = bool })` | **있음** | 헤드리스/검사/재생용. 호출할 때만 정해진 틱만큼 진행, 그리기는 요청 시 |
| `turn_based` | 턴 행동 큐 / 행동력 | 예정 | 턴제 진행 루프 |

## 프리셋 (`style` / `preset`)
| 프리셋 이름 | 구성 | 상태 |
|---|---|---|
| `modern` | `actions = "pie"`, `choices = "near_speakers"`, `speech = "box_overhead"`, `inventory = "popup"`, `loop = "realtime_fixed"` | **있음** (`inventory.popup` 은 예정) |
| `classic_scumm` | `actions = "verb_panel"`, `choices = "bottom_panel"`, `speech = "bottom_panel"`, `inventory = "bottom_panel"`, `loop = "realtime_fixed"` | 예정 (선택 시 `"미구현"` 오류) |

## 그리기 순서 (ADM 소유, 0.4.1+)
`배경` -> `midground_draw` -> `액터` -> `월드 라벨` -> `상단 동사 바 HUD` -> `대사 상자/선택지` -> `파이 메뉴` -> `컷씬`
- `inst.menu` 와 `inst.cutscene` 은 게임 훅 없이 ADM 이 맨 위에 그린다.
- 호환성: 게임이 예전처럼 `midground_draw` 안에서 `menu:draw` / `cutscene:draw` 를 불러도 ADM 이 억제하여 두 번 그리지 않는다.

## 글꼴 선언 (`font`, 0.4.1+)
```lua
inst.scene.setup({
  font = { path = "fonts/Galmuri11-Bold.ttf", size = 11, scale = 2 },
})
```
- 글꼴 파일(`.ttf`/`.otf`)은 게임 플러그인/팩이 가진다(ADM 에는 포함하지 않음).
- `pyro.game.load_font` / `pyro.game.set_font` API 를 사용하며, API 가 없거나 로드 실패 시 내장 비트맵 글꼴로 fail-open 하고 경고를 1회만 출력한다.
- 대사 상자/줄바꿈/선택지/메뉴/컷씬 폭과 높이는 실제 글꼴의 `text_width` 와 반환된 `line_h` 를 기준으로 계산한다.
- 선택 옵션: `threshold` (`true`/`false`), `aa` (`false`/`true`).

## 장면 선언 우선순위
`장면 선언 (scene.setup)` > `게임 기본 선언 (set_defaults)` > `ADM 프리셋 기본값 (modern)`

## say / ask arguments

One table (preferred, extensible):

```lua
inst:say({ who = "id", text = "...", face = "back" })
inst:ask({ who = "id", choices = list, on_pick = fn, face = "front" })
```

`face`: `front` | `back` (keeps left/right) or a full hub such as `back_left`. Overrides the automatic facing rule. The positional forms still work.

## Character Control API (`lock_pop`, `lock_push`, `halt`)

Every character (player and NPC alike) exposes identical queue-lock and halt controls:

| Method | Behavior |
|---|---|
| `lock_pop(owner)` / `unlock_pop(owner)` / `is_pop_locked()` | Finishes the currently running action, then pops nothing more until every owner unlocks. |
| `lock_push(owner)` / `unlock_push(owner)` / `is_push_locked(by)` | Refuses `push`, `push_front`, `replace_category`, `cancel_category`, `clear`, `halt`, and player clicks from non-owners (`false, "push_locked"` + one debug log line). Owners pass `by = <owner>`. |
| `lock(owner, opts)` / `unlock(owner, opts)` / `is_locked()` / `locks_summary()` | Convenience wrapper managing both `pop` and `push` locks (default both `true`). |
| `halt(ctx, opts)` | Immediately stops active action(s) and sets the actor to `idle`. Queued items remain unless `opts.clear == true`. `uninterruptible = true` actions require `opts.force == true`. Refused while push-locked unless `opts.by` is an owner. |

Declarative script fields (`dialog` steps and `puzzle` `on_enter`): `halt` / `halts`, `lock` / `locks`, `unlock` / `unlocks` (supporting `who = "*"` for all characters).

Overlay lock owners automatically managed by ADM: `dialog`, `menu`, `modal_play`, `intro_card`, `cutscene`, `dock_modal`, `inventory_drawer`, `transition`, `ending_screen`.

## Unified Restart & Click Dispatch

- `inst:restart_game(restart_opts)`: single reset entry point clearing transient UI/overlay state, dialog history and choices, flags, inventory, counters/logs, pending clicks/interactions, hover/idle/transition state, and locks, then resetting world state and entering `start_room_id` / `start_pos` / `start_dir` (overridable via `restart_opts`).
- `inst:configure_click_dispatch(cfg)` (`modules/click_dispatch.lua`): attaches generic `dispatch_click`, `execute_menu_item`, `open_context_menu`, `stop_player_for_menu`, and `cancel_pending_interact` using game-supplied data and optional hooks (`stand_near_px`, `hover_click_duration`, `two_step_turn_speed`, `default_event_id`, `door_clips`, `blocked_door_act_clip`, `dir_to_hub`, `pick_turn_steps`, `target_hub_from_pos`, `make_clip_action`, `log_door`, `close_all_open_doors`, `log_rare_idle`, `play_lines`).
