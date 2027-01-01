# M0 → ADM 이전 후보 목록 (Migration Plan)

원칙: 코드, 코딩, 메커니즘은 가급적 ADM 엔진에 넣어 다른 각본에서 반복 개발을 최소화한다. 게임에는 데이터와 각본만 남긴다.

분석 대상 (읽기 전용):
- game pack `plugins/local/m0/init.lua` (3072줄)
- game pack `plugins/local/m0/interact.lua` (329줄)

*(본 문서는 이전 후보 목록 및 설계 계획이며, ADM 0.4.0 코드 변경은 포함하지 않음.)*

| 순서 | 항목 | 현재 위치 (함수/줄) | ADM 에 둘 API 모양 | 게임에 남길 데이터 | 위험 |
|---:|---|---|---|---|---|
| 1 | **UTF-8 폭 계산 / 줄바꿈 / 말풍선 레이아웃** | `m0/interact.lua`: `utf8_chars`(17), `utf8_len`(45), `text_width`(53), `line_height`(74), `line_duration`(80), `wrap_text`(86), `compute_speech_layout`(147), `draw_outlined_text`(191), `choice_layout`(277), `hit_choice`(316) | `modules/text.lua` (`text_width`, `wrap_text`, `outlined_text`) 및 `modules/speech_bubble.lua` (`compute_layout`, `line_duration`, `choice_layout`, `hit_choice`). `cutscene.lua` / `menu.lua` 의 중복 `utf8_chars` / `wrap_text` 도 통합 | 글꼴 스케일, 말풍선 최대 폭/마진, 외곽선 색, 대사 속도 계수, 선택지 앵커 오프셋 | 낮음 — 순수 함수, 기존 `cutscene`/`menu` 중복 제거 효과 큼 |
| 2 | **클립 액션 생성기 & 말하기 큐(입모양 풀/비반복/길이 맞춤/2x 종료)** | `m0/init.lua`: `make_clip_action`(309), `cancel_pending_category`(287), `talk_rand`(994), `talk_clip_pool`(999), `pick_talk_clip`(1030), `get_active_mouth`(1070), `make_mouth_action`(1081), `finish_talk_mouth`(1192), `start_talk_mouth`(1227) | `actions.play_clip(actor, clip_id, opts)` + `modules/mouth.lua` 또는 `dialog` 확장 (`mouth.start(actor, remaining_s)`, `mouth.finish(actor, speed_mult)`). `ActionQueue:cancel_category` 와 통합 | 클립 ID 풀(또는 prefix/state), `talk_seed`, 길이 적합 임계값(예: 2.55s), 2배속 마무리 여부 | 중간 — `dialog.lua` 와 `manages_speaker_state` 상호작용 및 `override_clip` 우선순위 충돌 주의 |
| 3 | **사전 로딩 / 지연 로딩 (preload & lazy_load)** | `m0/init.lua`: `inst:preload_motion`(1390), `inst:preload_sprites`(1412) | `renderer:preload_motion(actor, clip_id)`, `renderer:preload_all(inst, opts)` (bg, midground, actors; `m.lazy_load == true` 제외) + 로딩 직후 `inst:reset_world_clock()` 자동 호출 옵션 | 클립별 `lazy_load = true/false`, 방별 preload 대상 목록 | 낮음 — GPU 텍스처 메모리 사용량 및 첫 사용 프레임 스터터(로딩 시간) 확인 필요 |
| 4 | **호버 커서 & 호버 라벨** | `m0/init.lua`: `apply_cursor`(1259), `inst:update_hover_cursor`(1267), `inst:hover_label_at`(1918), `inst:on_mouse_move`(1940) | `modules/cursor.lua` 또는 `inst:update_hover_cursor(opts)` (`cursor_map` 기반: `actor`, `hotspot`, `door`, `dialog`, `choice`, `menu`, `default`). `on_mouse_move` 미지원 구버전 fallback 포함 | 커서 이미지 경로(`eye.png`, `talk.png`, `next.png`, hotspot), 라벨 포맷(`"대화: %s"`, `"열기: %s"`, `"보기: %s"`) | 낮음 — `pyro.game.set_cursor` 가드 필수 (헤드리스/구버전) |
| 5 | **클릭 링 (바닥 마커)** | `m0/init.lua`: `self.click_mark` 설정(2039, 2457, 2544, 2678, 2722), 감쇠 타이머(2870), 그리기(`presenter_draw`, 2939–2952) | `renderer:set_click_mark(x, y)` / `renderer:draw_click_mark(g, room, mark, opts)` (월드틱에서 수명 갱신, `draw_tick` 은 읽기만 수행) | 색상, 기본 반경(rx, ry), 지속 시간(0.8s), 축소 곡선 | 낮음 — 월드/그리기 분리 규칙 준수 필요 (`mark.t` 갱신은 `world_tick` 에서만) |
| 6 | **출발/멈춤(turn) 계획 & 매니페스트 빌더** | `m0/init.lua`: `subsample_frame_paths`(63), `build_motion`(81), `build_walk_transitions`(180), `dir_to_hub`(193), `pick_turn_steps`(221), `pick_turn_clip`(271), `get_active_turn`(279), `append_turn_actions`(1714), `M.validate_walk_directions`(401) | `modules/manifest.lua` (`build_motion`, `validate_walk_directions`) + `modules/turn.lua` (`dir_to_hub`, `pick_turn_steps`, `append_turn_actions`). `actions.lua` 는 이미 `start/loop/stop`, `walk_pairs`, `turn_to_walk` 보유 | `turn` 클립 매핑, `picks`/`first`/`last` 구간, `max_frames`, `TURN_FPS`, `TWO_STEP_TURN_SPEED`, `max_loop_scale`, `enable_click_turns` | 중간 — `actor.hubs` 와 2-step turn 방향 매핑, `start/stop` 과 turn 전환 타이밍 검증 필요 |
| 7 | **LOOK 단계(원거리/근거리/반복) & NPC 대화 트리** | `m0/init.lua`: `inst:play_talk_node`(1863), `inst:choose_dialog_option`(1897), `inst:dispatch_click` §6–§7 (2441–2705), `m0/interact.lua`: `convert_hotspot`(203), `npc_obstacle`(233), `target_hub_from_pos`(249) | `modules/interact_flow.lua` (`convert_hotspot`, `resolve_look_lines(hs, count)`, `talk_node_runner`, `choice_state`) 또는 `hotspot.lua` / `dialog.lua` 확장 | `interact.json` 전체 (`far`, `near`, `stand`, `use`, `talk`, `choices`, `colors`, `menu`) | 중간 — 문/대화/컨텍스트 메뉴 간 클릭 우선순위(-1 ~ 8번) 규칙 보존 중요 |
| 8 | **자율 배회(roam) & 드문 idle (rare_idle)** | `m0/init.lua`: `roam_rand`(1655), `pick_non_repeating`(1660), `random_walkable_point`(1672), `inst:roam_step`(1804), `inst:is_rare_idle_active`(1734), `inst:can_play_rare_idle`(1750), `inst:play_rare_idle`(1798) | `modules/idle_behavior.lua` (`roam.step(actor, room, cfg)`, `rare_idle.can_play/play(actor, cfg)`), `timers` 슬롯에서 구동, 클릭 시 즉시 취소 | `roam` 설정(`enabled`, `idle_timeout_s`, 행동 풀, 클립 목록), `rare_idle` 설정(`clip`, `direction`, `min_uptime_s`, `min_idle_s`, `cooldown_s`) | 중간 — UI/대화/문/컷씬 busy 판정 통일 필요, `roam_seed` 결정론 유지 |
| 9 | **문(door) 애니메이션 & 2배속 취소** | `m0/init.lua`: `door_frame_path`(814), `set_door_frame`(828), `close_all_open_doors`(837), `get_active_door_action`(846), `make_door_motion_action`(856), `inst.midground_draw`(964), `dispatch_click` 문 분기(2299–2417, 2500–2615) | `modules/door.lua` (`new`, `use`, `cancel_2x`, `force_close_all`, `draw_midground`). 문 프레임과 캐릭터 클립 프레임을 데이터 테이블로 동기화 | `doors.json` (프레임 이미지 경로, x/y), `DOOR_OPEN_START/END_FRAME`, `DOOR_CLOSE_START/END_FRAME`, 문별 `stand`/`facing`/`door_side`/`use` 대사 | 높음 — 열기→대사→닫기 중 재클릭/다른 문 클릭/바닥 클릭/메뉴 열기/대화 스킵 등 상태 전이 케이스가 많음 |
| 10 | **핫 리로드 & 프레임/이동 속도 진단** | `m0/init.lua`: `inst:check_hot_reload`(1614), `inst:apply_manifest`(1468), `inst:apply_interact`(1519), `inst:apply_place`(1578), `inst.measure_move`(2912), `inst:set_diag_anim_speed`/`adjust_diag_anim_speed`(1353), `presenter_draw` 디버그 패널(2953–2973, 3022–3054) | `modules/hot_reload.lua` (파일 폴링 감지 + 콜백), `modules/diagnostics.lua` (실측 px/s 계산, 애니메이션 배속 조절, `draw_cap` 표시, `F1` 팩 정보 오버레이) | 감시 파일 목록, 리로드 간격(1.0s), 배속 조절 클립 목록, 진단 HUD ON/OFF | 낮음 — 개발 전용 도구, 배포 빌드에서 비활성화 가능해야 함 |
| 11 | **컨텍스트 메뉴 액션 디스패처** | `m0/init.lua`: `inst:stop_player_for_menu`(1974), `inst:execute_menu_item`(1992), `inst:open_context_menu`(2142) | `menu.lua` 는 이미 ADM 에 있음. 추가로 `inst:bind_context_menu(resolver, executor)` 훅 또는 표준 `look`/`open`/`talk`/`say`/`event` 핸들러 제공 | 아이템별 `menu` 배열 (`label`, `action`, `lines`, `motion`, `event_id`, `children`) | 낮음 — 이미 `menu.lua` 가 ADM 에 있어 얇은 어댑터만 필요 |

## 권장 이전 순서 및 이유
1. **1단계 (기반, 저위험)**: UTF-8 텍스트/말풍선(`#1`), 사전 로딩(`#3`), 호버 커서(`#4`), 클릭 링(`#5`). 순수 함수/작은 모듈로 다른 게임에서 즉시 재사용 가능하며 `cutscene`/`menu` 의 중복 코드도 정리됨.
2. **2단계 (애니메이션/상호작용 핵심, 중위험)**: 클립 액션 & 말하기 큐(`#2`), 출발/멈춤/turn(`#6`), LOOK 단계 & 대화 트리(`#7`), 컨텍스트 메뉴 디스패처(`#11`).
3. **3단계 (자율/복합 상태, 중~고위험)**: 자율 배회/드문 idle(`#8`), 문 애니메이션(`#9`). 헤드리스 상태 전이 회귀 테스트를 먼저 고정한 뒤 이전 권장.
4. **4단계 (개발 도구, 저위험)**: 핫 리로드 & 진단 오버레이(`#10`).

## 4차에서 ADM 으로 이전 완료한 루프 메커니즘
- **메인 루프 소유 & 선택 (`modules/loop.lua`, `modules/styles.lua`, `init.lua`)**: `inst:run()` 이 창, 입력, 월드틱, 그리기틱, 시계(로딩 제외), 창 닫기, FPS 계산, 프레임/멈춤 진단(`tick_log_path` / `stall_log_path` 옵션)을 모두 소유. `loop` 역할로 `realtime_fixed`(기본) / `step`(헤드리스·검사·재생용) 선택 가능.
- **선언·이벤트 훅 (`init.lua`, `modules/dialog.lua`)**: `scene.setup` / `set_defaults` 에서 `on_ready`, `on_enter_room`, `on_event`(`room_entered`/`actor`/`hotspot`/`choice`/`dialog_done`), `every_tick`(월드 상태 전용) 등록. 그리기 훅은 추가하지 않음(`presenter_draw` 는 deprecated 호환).
- **핫 리로드 (`modules/hot_reload.lua`)**: 파일 목록·주기(`interval`)·콜백(`on_change`) 기반 폴링 감시(기본 비활성, 옵션으로 활성화).
- **호버 커서 & 호버 라벨 타이머 (`init.lua`)**: `cursor_cfg` 설정 시 `on_mouse_move` / `update_hover_cursor` 자동 처리(`pyro.game.set_cursor` 가드), `hover_label_timer` 는 ADM `timers` 슬롯에서 감쇠.

## 이번에 옮기지 않은 항목과 이유/순서
| 순서 | 항목 | 이번에 옮기지 않은 이유 |
|---:|---|---|
| 1 | **클릭 링 (`click_mark`) & 실측 이동 속도 진단 (`measure_move`)** | `click_mark` 는 그리기(`presenter_draw`)와 짝지어져 있고 `measure_move` 는 M0 속도 테스트 패널 전용 HUD 성격이 강함. 다음 차수에서 `diagnostics`/바닥 마커 옵션으로 분리 이전 권장 |
| 2 | **자율 배회 (`roam`) & 드문 idle (`rare_idle`)** | M0 의 `M_IDLE_*` 클립 풀, `turn_steps`, `active_door`, `rare_idle_loaded` 지연 로딩과 강하게 결합되어 있음. 배회 행동 풀과 busy 판정 인터페이스를 일반화한 뒤 `timers` 슬롯으로 이전 권장 |
| 3 | **입모양 큐 (`mouth`) / 출발·멈춤(turn) 계획** | `dialog.lua` 의 `manages_speaker_state` 및 `actor.hubs`/2-step turn 방향 매핑 회귀 테스트를 먼저 고정한 뒤 이전 권장 |
| 4 | **문 애니메이션 (`door`)** | 열기→대사→닫기 중 재클릭/취소/2배속 닫기 등 복합 상태 전이가 많아 별도 헤드리스 상태 머신 테스트가 선행되어야 함 |

## 게임(`m0`) 에 끝까지 남길 것
- 데이터: `place.json`, `interact.json`, `doors.json`, `events.json`, `assets/manifest.lua`, 모든 스프라이트/배경/커서/오디오 에셋.
- 각본/규칙: 캐릭터 ID/이름/색상, 문/핫스팟/NPC 배치와 대사 트리, 컷씬 이벤트 ID(`bottle_cap_revolt` 등), 키 바인딩(`F1`~`F6`, `,`/`.`), `tick_log_path` 같은 로컬 테스트 설정.

## 연출 방식(Styles) 미이전 항목 & `classic_scumm` 설계

### ADM 에 아직 없는 `modern` 방식 (게임 코드에만 있음 — 억지로 옮기지 않음)
| 역할 | 방식 이름 | 현재 위치 | 비고 |
|---|---|---|---|
| `choices` | `near_speakers` | `m0/interact.lua` (`choice_layout`, `hit_choice`) | 화자 근처 선택지 배치 계산. 위 표 #1과 함께 `modules/speech_bubble.lua` 로 이전 예정 |
| `speech` | `overhead` | `m0/interact.lua` (`compute_speech_layout`, `draw_outlined_text`) | 머리 위 말풍선 레이아웃/그리기. 위 표 #1과 함께 이전 예정 |
| `inventory` | `popup` | 미구현 | 소지품 "쓰기" 항목과 연결 예정 |

### `classic_scumm` (하단 패널) — **설계만 (미구현)**
> `styles:select_preset("classic_scumm")` 또는 미구현 방식(`verb_panel`, `bottom_panel`)을 선택하면 `"미구현"` 오류를 명시적으로 반환한다.

- **화면 구성 (예: 1280×720 기준 하단 160~180px 고정 영역)**
  1. `actions = "verb_panel"`: 좌측 동사 그리드 (예: 보기 / 말하기 / 열기 / 쓰기 / 줍기 / 밀기 등 공통 action id 기반).
  2. `inventory = "bottom_panel"`: 우측 소지품 슬롯 그리드 (아이콘 + 이름, 클릭으로 대상 결합).
  3. `choices = "bottom_panel"`: 하단 패널 전체를 일시 점유하는 번호/줄 선택지 리스트 (선택 후 원래 동사+소지품 복귀).
  4. `speech = "bottom_panel"`: 하단 상단 바 또는 대화 줄 영역에 대사 출력(선택 시 `box_with_face` 등으로 역할별 덮어쓰기 가능).
- **공통 데이터 계약**: `pie` / `verb_panel` / 테스트용 가짜 방식은 모두 동일한 행동 항목 배열(`{ id, label, action, children }`)을 입력받아 선택된 `id` 를 반환한다. 게임 데이터를 수정하지 않고 `styles:select_preset(...)` 또는 역할별 `styles:select(role, name)` 만으로 교체 가능해야 한다.

