# ADM 방향: 연출 라이브러리 (Direction)


## 핵심 방향
인게임 메커닉, 확대씬, 이벤트씬 연출 방법 등 **방법적인 메커니즘은 모두 ADM 에 넣는다.**
하나의 연출 방식을 한 번 만들면 ADM 라이브러리에 누적되고, 게임은 시나리오·각본·고해상도 아트웍·모션·소리 등 리소스 중심의 팩(pack)이 된다.

## 규칙
1. 새 연출이나 메커니즘은 **게임 코드에 직접 짜지 않는다.** ADM 에 이름 있는 연출로 만들고 게임은 데이터로 호출한다.
2. ADM 에는 게임 고유 값(캐릭터 이름, 대사, 파일 경로, 클립 이름)을 넣지 않는다.
3. 게임 팩 = 시나리오, 각본, 대사, 배경, 인물 모션, 컷 그림, 소리, 그리고 "어느 장면에 어느 연출"을 지정하는 데이터.
4. **연출 하나 = 이름 + 입력(자리, 그림, 대사, 소리, 길이) + 기본값 + 예시 데이터 + 검사.**
   - 예시는 게임 없이 독립 재생/검사 가능해야 한다.
5. 게임을 하나 만들 때마다 ADM 라이브러리에 재사용 가능한 연출이 남아야 한다.
6. **호환**: 이미 있는 연출의 입력을 바꿀 때는 옛 데이터가 계속 동작하도록 유지한다.

## 연출은 "교체 개발"이 아니라 "선택"
같은 역할에 대해 여러 방식을 ADM 에 등록해 두고, 게임 데이터에서 선택한다.
교체 개발이 아니라 **프리셋 선택 + 항목별 덮어쓰기**로 화면 구성을 바꿀 수 있어야 한다.

### 역할(roles)
전체 목록 및 입력값은 [catalog.md](catalog.md) 참고.

| 역할 | 설명 | 방식 예시 |
|---|---|---|
| `actions` | 대상에게 할 행동 선택 | `pie` (원형 4칸 + 더보기, 있음), `verb_panel` (SCUMM 하단 동사 패널, 예정) |
| `choices` | 대화 선택지 배치/표시 | `near_speakers` (화자 근처 배치, 있음), `bottom_panel` (하단 패널, 예정) |
| `speech` | 대사 표시 방식 | `box_overhead` / `overhead` (머리 위 반투명 상자, 있음), `box_with_face` (얼굴 박스, 예정), `bottom_panel` (하단 패널, 예정) |
| `inventory` | 소지품 표시 방식 | `popup` (예정), `bottom_panel` (예정) |

### 프리셋(presets)
- **`modern`**: 파이 메뉴(`pie`) + 화자 근처 선택지(`near_speakers`) + 머리 위 반투명 상자 대사(`box_overhead`) + 팝업 소지품(`popup`, 예정).
- **`classic_scumm`**: 하단 패널 기반(`verb_panel` + `bottom_panel` + `bottom_panel` + `bottom_panel`). 현재 **미구현**이며 설계만 [migration-plan.md](migration-plan.md) 에 기록한다. 선택 시 `"미구현"` 오류를 반환한다.
- 항목별 덮어쓰기(override): 프리셋을 고른 뒤 특정 역할만 다른 방식으로 덮어쓸 수 있다.
- **우선순위**: `장면 선언 (scene.setup)` > `게임 기본 선언 (set_defaults)` > `ADM 프리셋 기본값`.
- **데이터 독립성**: 행동 목록, 선택지, 대사 데이터는 방식과 무관한 공통 형식을 사용한다. 같은 데이터를 다른 방식에 넘겨도 같은 결과(예: 선택된 action id, 대사 순서, 상태)가 나와야 한다.

## 게임은 "무엇을"만, ADM 이 "어떻게"를 정한다
- 각본 명령은 의도만 담는다: `say(actor, text)`, `ask(options, callback)`.
- 각본/게임 코드에는 좌표, 색, 상자, 글꼴, 타이밍, 커서, 애니메이션 선택이 없다.
- 표현은 장면 초기화에서 선언한다:
  ```lua
  adm.scene.setup {
    style = "modern",
    speech = "box_overhead",
    choices = "near_speakers",
    actors = { player = { name = "Alex", color = "#9AD1FF", voice_anims = "talk_*" } },
  }
  ```

## 백화점 방식 (표준 원칙)

- **연출 기법은 전부 ADM 안에 있다.** 게임은 이름으로 고르고 값(그림, 색, 글, 소리)만 준다.
- 게임이 자기 그리기 코드를 꽂는 통로(`set_presenter` / `presenter_draw`)는 **확장 방법이 아니다.** 원하는 연출이 없으면 **ADM 에 새 방식을 추가한다.**
- `set_presenter` / `presenter_draw` 는 옛 게임이 깨지지 않게 하는 **폐기 예정(deprecated) 호환**으로만 남긴다 (사용 시 경고 1회 출력).

## 첫 목록 (현재 상태)
| 연출 | 상태 | 위치 / 비고 |
|---|---|---|
| 컷씬 타임라인 (패널 slam/slide, 효과 글자, 흔들림, 정지, 말풍선+얼굴, 소리 끊기) | 시험판 있음 | `modules/cutscene.lua`, 예시 `samples/cutscene-demo/` |
| 원형 파이 메뉴 + 더보기 | 있음 | `modules/menu.lua`, 규칙 [pie-menu.md](pie-menu.md), 예시 `samples/menu-demo/` |
| 방식 선택 구조 (`styles`) | 있음 (기본) | `modules/styles.lua` (`register` / `select` / 프리셋 / 덮어쓰기) |
| LOOK 단계(멀리→가까이), 문 여닫기, 드문 idle, 말하기 큐, 단계별 반복 행동 | 게임 코드에서 이전 필요 | [migration-plan.md](migration-plan.md) |
| 확대 대화(클로즈업), FMV 재생, 2D 컷, 수집 기록(본 장면 n/N) | 예정 | — |
| NPC 구분: 배경(벽지) NPC / 자율 NPC(할 일표 + 기분) | 예정 | — |
| `classic_scumm` 하단 패널 (동사 + 소지품 + 대화) | 설계만 | [migration-plan.md](migration-plan.md) |
