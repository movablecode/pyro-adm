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

## 장면 선언 우선순위
`장면 선언 (scene.setup)` > `게임 기본 선언 (set_defaults)` > `ADM 프리셋 기본값 (modern)`
