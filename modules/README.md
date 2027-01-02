# ADM 모듈 구성 (`plugins/local/adm/modules`)

한 모듈에 한 가지 책임만 두는 것을 원칙으로 한다. 아래 의존성(`require`)은 `modules/*.lua` 기준의 직접 호출 관계다.

## 런타임 / 부팅
| 모듈 | 책임 (한 줄) | 의존(`require`) |
| --- | --- | --- |
| `boot.lua` | Game PAK 로드, `adm.new`, 서브시스템 배선(`new_game`), start/stop 토글, `launch`/`run_game` | `presentation`, `game_loader`, `game_settings`, `json`, `motion`, `scene_builder`, `assets`, `behavior`, `input`, `room_builder`, `scene_setup`, `events` |
| `room_builder.lua` | 로드된 Game PAK으로부터 초기 룸 목록과 액터 정의 테이블 구성 | `motion` |
| `scene_setup.lua` | `inst.scene.setup` 호출(스타일, 독 라벨/엔트리, 폰트, 팔레트, `on_enter_room`/`on_event`/`every_tick`) | `motion`, `assets` |
| `events.lua` | 컷신/이벤트 재생(`play_event`) 및 엔딩 화면 continue 정리(`on_ending_continue`) 연결 | `motion` |
| `assets.lua` | 스프라이트/모션 프리로드, manifest·place·interact 적용, 핫리로드 감시 | `world`, `game_loader`, `game_settings`, `motion` |
| `behavior.lua` | 플레이어 idle 풀 구성, 자율 배회(roam) 연결, rare idle 조건 검사·재생 | `world`, `motion` |
| `input.lua` | 마우스·호버 이동·휠·키보드 입력을 활성 UI/대화/시스템 핫키로 라우팅 | 없음 (인스턴스 상태/메서드만 호출) |
| `runtime.lua` | 분리된 `boot` 모듈로의 호환 파사드 (`RELOAD_INTERVAL`, `new_game`, `launch`, `run_game`) | `boot` |
| `game_loader.lua` | `game.lua` 및 manifest/settings/places/scripts/text_db 등 Game PAK 데이터 로딩 | `text_db`, `game_settings`, `json` |
| `game_settings.lua` | `settings.json` 파싱·검증·기본값 병합·핫리로드 diff/적용 | `save` |
| `hot_reload.lua` | 파일 변경 감지 기반 핫리로드 유틸리티 | 없음 |
| `loop.lua` | 고정 dt 누적기 기반 메인 게임 루프 | 없음 |
| `debug_output.lua` | 디버그 로그/출력 버퍼 | 없음 |

## 월드 / 씬 / 액터 / 모션
| 모듈 | 책임 (한 줄) | 의존(`require`) |
| --- | --- | --- |
| `projection.lua` | 카메라 원근 투영(y↔z, 깊이 스케일) 계산 | 없음 |
| `world.lua` | 걷기 가능 영역(다각형)·장애물·경로 탐색·깊이 스케일 | `projection` |
| `world_state.lua` | 월드 상태 플래그·조건 평가·효과 적용 | `world` |
| `hotspot.lua` | 화면 좌표의 핫스팟/액터 히트 테스트(`pick`) | `world` |
| `scene_builder.lua` | 핫스팟/NPC 변환, 룸 파츠 생성, 커서/호버 라벨, midground/HUD 그리기 콜백 | `world`, `hotspot`, `presentation`, `motion`, `game_loader` |
| `motion.lua` | 모션 로드/서브샘플, 모션 맵 생성, 보행 속도 측정, 회전 스텝 선택, 클립 액션 | `game_loader` |
| `actor.lua` | 액터 상태(위치·방향·애니메이션·오버라이드·큐) 관리 | `action_queue` |
| `action_queue.lua` | 카테고리별 액션 큐, 락(pop/push), 취소·완료 생명주기 | 없음 |
| `actions.lua` | 걷기·회전·대기 등 기본 액터 액션 계획 및 생성 | `actor`, `projection`, `world` |
| `idle.lua` | 티어별(plain/bored/very_bored/signature) idle 클립 선택기 | 없음 |
| `autonomy.lua` | 액터 자율 배회·idle 타이머·rare idle 트리거 스케줄링 | `idle`, `actor`, `actions`, `projection`, `world` |
| `doors.lua` | 문 열림/닫힘/흔들림 프레임 상태 및 그리기·로그 | 없음 |

## 입력 / 상호작용 / 대화 / 연출
| 모듈 | 책임 (한 줄) | 의존(`require`) |
| --- | --- | --- |
| `click_dispatch.lua` | 월드 클릭·컨텍스트 메뉴 실행, 문/대화/빠른 걷기 시퀀스, 클릭 거부 로그 | `actions`, `actor`, `hotspot`, `presentation`, `projection`, `world` |
| `character_interact.lua` | NPC 상호작용 기본 메뉴·대화/보기 규칙·스탠드 오프셋 관리 | `state`, `world` |
| `dialog.lua` | 대사/선택지 활성 상태, 타이밍, 스킵, 히스토리 | `actor`, `presentation` |
| `dialog_chain.lua` | 노드 기반 대화 체인 실행, 선택지 앵커, 말하기 입/모션 연동 | `actor`, `autonomy`, `presentation`, `talk_mouth` |
| `talk_mouth.lua` | 대사 중 화자 입/표정 클립 재생 제어 | 없음 |
| `cutscene.lua` | 스텝 기반 컷신 재생(대사·연출·표정컷·스킵) | `presentation` |
| `expression_cut.lua` | 캐릭터 표정 컷인 진입/유지/퇴장 연출 | `world`, `theme` |
| `intro_card.lua` | 캐릭터 소개 카드 연출 및 입력 처리 | `state`, `presentation`, `theme` |
| `ending_screen.lua` | 엔딩 화면 표시 및 continue 입력 처리 | `theme` |
| `modal_play.lua` | 클로즈업/모달 인터랙티브 씬 실행 | `state`, `presentation`, `theme` |
| `puzzle.lua` | 퍼즐 스크립트 인덱스·로딩·핫리로드·`on_enter` 훅 실행 | `state` |

## UI / 렌더링 / 공통 유틸
| 모듈 | 책임 (한 줄) | 의존(`require`) |
| --- | --- | --- |
| `renderer.lua` | 스프라이트/애니메이션 캐시·프리로드·정렬 그리기 파이프라인 | `world`, `presentation`, `state`, `theme` |
| `layers.lua` | 렌더링 레이어 및 시스템 디버그 표시 모드 | `theme` |
| `presentation.lua` | 텍스트 폭 측정·줄바꿈·외곽선 텍스트·선택지 히트 테스트 | `theme` |
| `theme.lua` | UI 색상 테마 정의 및 조회 | 없음 |
| `styles.lua` | UI 스타일 프리셋 묶음(`menu`, `presentation`, `inventory`, `dock`) | `menu`, `presentation`, `inventory`, `dock` |
| `menu.lua` | 컨텍스트/파이 메뉴 레이아웃·호버·휠·키보드 제어 | `theme`, `presentation` |
| `inventory.lua` | 인벤토리 서랍 UI, 아이템 집기/사용 상태 및 커서 | `state`, `presentation`, `theme` |
| `dock.lua` | 코너 팬 독 UI, 세이브/로드·로그·설정·게임 메뉴 모달 | `presentation`, `save`, `slider`, `theme` |
| `slider.lua` | 설정 모달용 드래그 슬라이더 위젯 | 없음 |
| `state.lua` | 공유 UI/게임 상태 헬퍼 및 테마 참조 | `theme` |
| `save.lua` | 세이브 슬롯 직렬화·파일 입출력 | 없음 |
| `text_db.lua` | 문자열 ID 기반 로컬라이제이션 조회 및 트리 치환 | 없음 |
| `json.lua` | 순수 Lua JSON 인코더/디코더 | 없음 |

## 주요 호출 흐름 (요약)
- `init.lua` → `boot` (`runtime`은 `boot` 호환 파사드) → `room_builder` / `scene_setup` / `events` / `assets` / `behavior` / `input` / `scene_builder` / `motion` / `game_loader`
- `boot` → `inst:configure_click_dispatch` (`click_dispatch`), `inst:configure_dialog_chain` (`dialog_chain`), `inst.scene.setup`
- `input` → `dock` / `inventory` / `menu` / `modal_play` / `cutscene` / `intro_card` / `ending_screen` / `dialog`
- `click_dispatch` → `hotspot`, `actions`, `actor`, `world`, `projection`, `presentation`
- `autonomy` → `idle`, `actions`, `actor`, `world`, `projection` (플레이어 콜백은 `behavior`가 주입)
