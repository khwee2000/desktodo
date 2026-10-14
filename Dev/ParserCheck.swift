// 날짜 해석 회귀 시험. 사용: Dev/parser_check.sh  (기준 시각 2026-10-13 화 14:00 고정)
import Foundation

let now = cal.date(from: DateComponents(year: 2026, month: 10, day: 13, hour: 14, minute: 0))!
let f = DateFormatter()
f.locale = Locale(identifier: "ko_KR")
f.dateFormat = "M/d HH:mm"
let fd = DateFormatter()
fd.locale = Locale(identifier: "ko_KR")
fd.dateFormat = "M/d"

func describe(_ p: ParsedTodo) -> String {
    var parts = ["「\(p.title)」"]
    if let d = p.due { parts.append(p.hasTime ? f.string(from: d) : fd.string(from: d)) }
    if let m = p.minutes { parts.append("+\(m)분") }
    if let r = p.repeatLabel { parts.append(r) }
    if p.priority != .none { parts.append("우선순위 \(p.priority.label)") }
    if p.done { parts.append("완료") }
    if !p.tags.isEmpty { parts.append(p.tags.map { "#" + $0 }.joined(separator: " ")) }
    if !p.note.isEmpty { parts.append("메모") }
    return parts.joined(separator: " · ")
}

let cases: [(String, String)] = [
    ("내일 오후 3시 면접 준비 #취업 !1", "「면접 준비」 · 10/14 15:00 · 우선순위 높음 · #취업"),
    ("금요일까지 서류 제출 !", "「서류 제출」 · 10/16 · 우선순위 높음"),
    ("- [ ] 가람은행 10.12(월) - 서류", "「가람은행 - 서류」 · 10/12"),
    ("- [x] 라온뱅크 10/5 서류 제출", "「라온뱅크 서류 제출」 · 10/5 · 완료"),
    ("23:59: 하늘상사, 한빛", "「하늘상사, 한빛」 · 10/13 23:59"),
    ("오후 3시~5시 스터디", "「스터디」 · 10/13 15:00 · +120분"),
    ("14:00-15:30 회의", "「회의」 · 10/14 14:00 · +90분"),
    ("매주 월수금 운동", "「운동」 · 10/14 · 매주 월·수·금"),
    ("격일 운동", "「운동」 · 10/13 · 격일"),
    ("격일로 운동", "「운동」 · 10/13 · 격일"),
    ("3일마다 물 주기", "「물 주기」 · 10/13 · 3일마다"),
    ("1일마다 일기", "「일기」 · 10/13 · 매일"),
    ("매일 오전 8시 운동", "「운동」 · 10/14 08:00 · 매일"),
    ("다음 달 5일 카드값", "「카드값」 · 11/5"),
    ("월말 정산", "「정산」 · 10/31"),
    ("내일로 미루기", "「미루기」 · 10/14"),
    ("SQLD 시험 2026.11.14(토)", "「SQLD 시험」 · 11/14"),
    ("보고서 !2 #회사", "「보고서」 · 우선순위 보통 · #회사"),
    ("별빛전자 10.11(일) - https://example.com/jobs/1", "「별빛전자」 · 10/11 · 메모"),
    ("운동 10/14 매주 월·수·금", "「운동」 · 10/14 · 매주 월·수·금"),
    ("- [ ] 면접 스터디 10/13 19:00-21:00", "「면접 스터디」 · 10/13 19:00 · +120분"),
    ("금요일로 미루기", "「미루기」 · 10/16"),
    // 날짜·시간으로 읽으면 안 되는 말 (QA에서 나온 것 포함)
    ("예산 1/2로 줄이기", "「예산 1/2로 줄이기」"),
    ("학점 3.5로 올리기", "「학점 3.5로 올리기」"),
    ("버전 2.0으로 업데이트", "「버전 2.0으로 업데이트」"),
    ("버전 2.0 업데이트", "「버전 2.0 업데이트」"),
    ("13/45 숫자", "「13/45 숫자」"),
    ("학점 3.5 확인", "「학점 3.5 확인」"),
    ("Swift 5.9 공부", "「Swift 5.9 공부」"),
    ("1일 1커밋", "「1일 1커밋」"),
    ("3.15 면접", "「면접」 · 3/15"),
    ("10.12(월) 가람 서류", "「가람 서류」 · 10/12"),
    ("11.3(화) 결과 발표", "「결과 발표」 · 11/3"),
    ("오늘의 시 읽기", "「오늘의 시 읽기」"),
    ("3시간 운동", "「3시간 운동」"),
    ("1.5배 늘리기", "「1.5배 늘리기」"),
    ("놀라워!", "「놀라워!」"),
    ("매주 목표 점검", "「목표 점검」 · 10/13 · 매주"),
    // 10명 사용 시험(10-14)에서 나온 것
    ("바른공단 자소서 10/22 밤 12시", "「바른공단 자소서」 · 10/22 23:59"),
    ("새솔공단 자소서 10/23 24시", "「새솔공단 자소서」 · 10/23 23:59"),
    ("마감 10/23 24:00", "「마감」 · 10/23 23:59"),
    ("25시 알람", "「25시 알람」"),
    ("목요일 오후 4시부터 5시까지 파트너 미팅", "「파트너 미팅」 · 10/15 16:00 · +60분"),
    ("10:00부터 10:30까지 스탠드업", "「스탠드업」 · 10/14 10:00 · +30분"),
    ("내일오후3시꽃배달", "「꽃배달」 · 10/14 15:00"),
    ("10월20일결혼식부케", "「결혼식부케」 · 10/20"),
    ("박여사님 꽃바구니 픽업 오늘5시", "「박여사님 꽃바구니 픽업」 · 10/13 17:00"),
    ("다음주월요일화환배송", "「화환배송」 · 10/19"),
    ("토요일 오전10시반 개업화분", "「개업화분」 · 10/17 10:30"),
    ("2월 30일 행사", "「2월 30일 행사」"),
    ("13월 1일 시무식", "「13월 1일 시무식」"),
    ("평일마다 7시 기상", "「기상」 · 10/14 07:00 · 평일마다"),
    ("담주 월 9시 퀴즈", "「퀴즈」 · 10/19 09:00"),
    ("헬스 월수금 7시", "「헬스」 · 10/14 19:00 · 매주 월·수·금"),
    ("수금 확인", "「수금 확인」"),
    ("금일 마감", "「마감」 · 10/13"),
    ("해야 할 일 월요일까지", "「해야 할 일」 · 10/19"),
]

// Markdown으로 내보낸 글을 다시 붙여넣기
let md = """
# 할 일 · 10월 13일 화요일

## 오늘 · 10월 13일 화요일
- [ ] 면접 스터디 10/13 19:00-21:00 #취업 !1
  - [x] 예상 질문
  - [ ] 모의 면접
  > 2층 스터디룸
- [x] 아침 운동 10/13
"""
let lines = TodoParser.parseLines(md, now: now)
var mdOK = lines.count == 2
    && lines[0].title == "면접 스터디" && lines[0].subtasks.map(\.title) == ["예상 질문", "모의 면접"]
    && lines[0].subtasks.map(\.done) == [true, false] && lines[0].note == "2층 스터디룸"
    && lines[0].minutes == 120 && lines[0].priority == .high && lines[1].done
print(mdOK ? "✓ Markdown 다시 붙여넣기" : "✗ Markdown 다시 붙여넣기: \(lines.map { describe($0) + " 하위\($0.subtasks.count) 메모[\($0.note)]" })")

// 남은 시간: 마감이 지나면 보이지 않는다
let due = now.addingTimeInterval(-30)
mdOK = mdOK && DueText.remaining(due, now: now) == nil && DueText.remaining(now.addingTimeInterval(90), now: now)?.text == "2분 남음"
print(DueText.remaining(due, now: now) == nil ? "✓ 지난 마감엔 남은 시간 없음" : "✗ 지난 마감에 남은 시간이 보임")

// 새벽(02:30)에 쓴 "내일"은 자고 일어난 오늘
let dawn = cal.date(from: DateComponents(year: 2026, month: 10, day: 14, hour: 2, minute: 30))!
let owl = describe(TodoParser.parse("내일 아침 9시 회의", now: dawn))
TodoParser.nightOwl = false
let plain = describe(TodoParser.parse("내일 아침 9시 회의", now: dawn))
TodoParser.nightOwl = true
let owlOK = owl == "「회의」 · 10/14 09:00" && plain == "「회의」 · 10/15 09:00"
print(owlOK ? "✓ 새벽의 내일" : "✗ 새벽의 내일: \(owl) / 끄면 \(plain)")
mdOK = mdOK && owlOK

// 표에서 복사한 줄, 끝낸 일 아래 들여 쓴 줄, 탭 들여쓰기, 하위 할 일 붙여넣기
let table = TodoParser.parseLines("시험명\t제63회 SQL 개발자(SQLD)\n구분\tSQLD 시험일 2026.11.14", now: now)
let tableOK = table.map(\.title) == ["제63회 SQL 개발자(SQLD)", "SQLD 시험일"] && table.last?.due.map { fd.string(from: $0) } == "11/14"
print(tableOK ? "✓ 표 붙여넣기" : "✗ 표 붙여넣기: \(table.map(describe))")
let nested = TodoParser.parseLines("- [ ] 가람 10.22(목) - 서류\n- [x] 소리카드 서류 완료\n  - [ ] 아람은행 자소서 10.28 18:00\n- [ ] 랩미팅\n\t- [ ] 실험 로그 정리", now: now)
let nestedOK = nested.count == 4 && nested[2].title == "아람은행 자소서" && nested[2].hasTime && nested[3].subtasks.map(\.title) == ["실험 로그 정리"]
print(nestedOK ? "✓ 들여 쓴 줄" : "✗ 들여 쓴 줄: \(nested.map { describe($0) + " 하위\($0.subtasks.count)" })")
let plainOK = TodoParser.plainLines("- [ ] 다음 주 계획\n• 초안\n\n2. 제출 10/20") == ["다음 주 계획", "초안", "제출 10/20"]
print(plainOK ? "✓ 하위 할 일 붙여넣기는 글 그대로" : "✗ 하위 할 일 붙여넣기: \(TodoParser.plainLines("- [ ] 다음 주 계획\n• 초안\n\n2. 제출 10/20"))")
// 채용 사이트에서 복사: 회사 / 공고 / 날짜가 줄마다
let careers = TodoParser.parseLines("온새미로\n전 직군 대규모 채용 >\n10.31.\n온새미로 AI·ML·Data\n전직군 대규모 채용 >\n10.25.", now: now)
let careersOK = careers.map(\.title) == ["온새미로 · 전 직군 대규모 채용", "온새미로 AI·ML·Data · 전직군 대규모 채용"]
    && careers.map { $0.due.map { fd.string(from: $0) } ?? "-" } == ["10/31", "10/25"]
print(careersOK ? "✓ 채용 사이트 붙여넣기" : "✗ 채용 사이트 붙여넣기: \(careers.map(describe))")
let plainList = TodoParser.parseLines("장보기\n운동\n빨래", now: now).map(\.title) == ["장보기", "운동", "빨래"]
let checked = TodoParser.parseLines("- [ ] A 서류\n- [ ] B 서류\n10.31.", now: now)
let checkedOK = checked.count == 2 && checked[0].due == nil && checked[1].due.map { fd.string(from: $0) } == "10/31"
print(plainList && checkedOK ? "✓ 날짜 줄은 위 줄에만" : "✗ 날짜 줄: \(checked.map(describe))")
mdOK = mdOK && tableOK && nestedOK && plainOK && careersOK && plainList && checkedOK

var failed = mdOK ? 0 : 1
for (input, expected) in cases {
    let got = describe(TodoParser.parse(input, now: now))
    if got == expected {
        print("✓", input)
    } else {
        failed += 1
        print("✗", input, "\n    기대:", expected, "\n    결과:", got)
    }
}
print(failed == 0 ? "\n모두 통과 (\(cases.count)개)" : "\n실패 \(failed)개 / \(cases.count)개")
exit(failed == 0 ? 0 : 1)
