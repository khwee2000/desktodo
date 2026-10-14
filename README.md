# 할 일 (DeskTodo)

맥 바탕화면에 늘 떠 있는 한국어 할 일·일정 위젯이에요. 적는 대로 날짜·시간·반복을 알아듣습니다.

**[내려받기](https://github.com/khwee2000/desktodo/releases/latest)** · [소개 페이지](https://khwee2000.github.io/desktodo/) · macOS 15 이상 · Apple Silicon·Intel

<p>
  <img src="docs/images/tall.png" width="300" alt="세로 크기 위젯">
  <img src="docs/images/typing.png" width="300" alt="적는 동안 알아들은 날짜·시간을 칩으로 보여 줌">
</p>

## 적는 대로 알아들어요

| 이렇게 적으면 | 이렇게 들어가요 |
| --- | --- |
| `금요일 오후 3시 면접 !1 #취업` | 금요일 15:00 · 우선순위 높음 · #취업 |
| `10.30.(금) 서류 마감` | 10월 30일 (금) |
| `4시부터 5시까지 회의` | 16:00~17:00 |
| `매주 월수금 7시 운동` | 매주 월·수·금 19:00 반복 |
| `밤 12시 자소서 제출` | 그날 23:59 마감 |
| `내일오후3시꽃배달` | 띄어 쓰지 않아도 내일 15:00 |
| `- [ ] 할 일` 여러 줄 붙여넣기 | 한 할 일로 이어 넣기, 원하면 줄마다 따로 |

적는 동안 입력칸 위에 알아들은 날짜("내일 10/16 (금)")·시간·우선순위가 칩으로 보여요. 새벽(0~5시)에 쓴 "내일"은 자고 일어난 오늘로 넣어요(설정에서 끌 수 있어요).

## 기능

- **크기 4가지**: 작게 · 세로 · 가로(2단 + 오늘 시간표) · 크게, 한 줄로 접기. 창을 끌어 늘려도 알맞게 바뀌어요.
- **위치**: 자동(평소엔 위, 전체 화면 앱을 쓰면 뒤로) · 항상 위 · 바탕화면
- **묶어 보기**: 지난 일 · 오늘 · 내일 · 이번 주 · 다음 주 · 나중에, 우선순위별, 시간표
- **일정 관리**: D-day 고정, 겹치는 시간 경고, 반복 회차를 달력에 표시, 이번만 건너뛰기·미루기
- **실수해도 괜찮게**: 되돌리기(⌘Z)·다시 하기(⌘⇧Z), 지운 일은 30일 동안 '최근 삭제'에
- **알림**: 시간 있는 일 미리 알림, 아침 요약, 우선순위 높음은 전날 밤에도
- **캘린더(선택)**: 캘린더 일정 함께 보기, 날짜 있는 할 일을 캘린더에 등록
- **기타**: 하위 할 일 · 메모 · 링크, 템플릿, 기록(완료 통계), Markdown 내보내기, 블루·옐로 테마, 글자 크기

<p>
  <img src="docs/images/wide.png" width="520" alt="가로 크기: 왼쪽 오늘 시간표, 오른쪽 목록">
  <img src="docs/images/small.png" width="220" alt="작게: 오늘 남은 일과 가까운 일">
</p>

## 설치

1. [Releases](https://github.com/khwee2000/desktodo/releases/latest)에서 `DeskTodo-<버전>.zip`을 받아 압축을 풀고, `DeskTodo.app`을 '응용 프로그램' 폴더로 옮겨요.
2. 처음 열 때 macOS가 막아요(애플 개발자 공증을 받지 않은 앱이라서요).
   - 앱을 한 번 열어 경고 창을 닫고
   - **시스템 설정 › 개인정보 보호 및 보안**으로 가서 아래쪽 "'DeskTodo'이(가) 차단되었습니다" 옆 **그래도 열기**를 누르고 암호를 넣어요.
   - 또는 터미널에서: `xattr -dr com.apple.quarantine /Applications/DeskTodo.app`
3. 위젯이 화면 오른쪽 위에 떠요. 메뉴 막대의 체크 목록 아이콘으로도 열 수 있어요.

처음 켜면 로그인할 때 자동으로 켜지도록 등록돼요(설정에서 끌 수 있어요).

## 단축키

| 키 | 하는 일 |
| --- | --- |
| ⌃⌥T | 어디서든 바로 적기 |
| ⌃⌥D | 위젯 보이기 · 숨기기 |
| ⌘N · ⌘F | 입력칸 · 검색 |
| ⌘Z · ⌘⇧Z | 되돌리기 · 다시 하기 |
| ↑ ↓ · Return | 고르기 · 펼쳐서 고치기 |
| Space · 1 2 3 0 | 완료 · 우선순위 |
| ⌘D · ⌘⌫ | 하루 미루기 · 지우기 |
| ⌘1 ⌘2 ⌘3 ⌘4 | 작게 · 세로 · 가로 · 크게 |
| ⌘, | 설정 |

## 데이터와 개인정보

- 할 일은 이 맥 안(`~/Library/Application Support/DeskTodo`)에만 저장돼요. 어떤 서버로도 보내지 않아요. 매일 백업을 14일치 남겨요.
- 캘린더는 설정에서 켰을 때만 접근해요.
- '복사한 글에서 일정 찾기'는 클립보드를 이 맥 안에서만 읽고, 설정에서 끌 수 있어요.

## 직접 빌드하기

Xcode 프로젝트 없이 `swiftc`로 빌드해요(Xcode 16 이상 또는 그 Command Line Tools).

```sh
./build.sh               # 빌드해서 ~/Applications에 설치하고 실행
./build.sh --no-install  # 빌드만 (build/DeskTodo.app)
Scripts/release.sh       # 배포용 유니버설 zip (build/release/)
```

시험:

```sh
Dev/parser_check.sh                                   # 날짜 해석 회귀
HARNESS_SEED=Dev/seed-qa.json Dev/harness.sh fixes3 x.png   # 동작 회귀(fixes · fixes2 · fixes3)
Dev/persona.sh help                                   # 가상 사용자 조작기: 사람처럼 누르고 적으며 화면을 찍는다
```

시험용 앱은 따로 떨어진 데이터 폴더를 쓰고, 클립보드·다운로드 폴더·권한 요청·키보드 입력을 건드리지 않아요.

## 글꼴과 라이선스

- 코드: [MIT](LICENSE)
- [Pretendard](https://github.com/orioncactus/pretendard): SIL Open Font License 1.1
- [토스페이스](https://toss.im/tossface): 토스페이스 라이선스 ([저작권 안내](https://toss.im/tossface/copyright))

글꼴은 `Resources/Fonts`에 라이선스 전문과 함께 들어 있어요. 이 앱은 토스·카카오와 관계없는 개인 프로젝트예요.
