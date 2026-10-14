import Foundation

// 화면·알림과 상관없는 부분: 할 일 모델, 한국어 날짜 해석, 날짜 표기.

/// 시간대를 바꿔도 따라가도록(Calendar.current는 켤 때 시간대로 굳는다)
let cal = Calendar.autoupdatingCurrent

extension Date {
    var dayStart: Date { cal.startOfDay(for: self) }

    func adding(days: Int) -> Date { cal.date(byAdding: .day, value: days, to: self)! }

    /// 월요일 0 … 일요일 6
    var mondayIndex: Int { (cal.component(.weekday, from: self) + 5) % 7 }

    func days(until other: Date) -> Int {
        cal.dateComponents([.day], from: dayStart, to: other.dayStart).day ?? 0
    }

    /// 이번 달 1일
    var monthStart: Date { cal.date(from: cal.dateComponents([.year, .month], from: self))! }
}

/// "2026-10-06" — 하루 단위 기록의 열쇠
func dayKey(_ date: Date) -> String {
    let c = cal.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
}

let weekdayChars = Array("월화수목금토일")

// MARK: - Model

enum RepeatRule: String, Codable, CaseIterable {
    case daily, weekdays, weekly, biweekly, monthly, yearly, custom
    /// N일마다(격일 = 2)
    case interval

    /// 메뉴에서 고를 수 있는 것. 요일 지정(custom)은 "매주 월수금", N일마다는 "3일마다"처럼 적어서 만든다.
    static let menuCases: [RepeatRule] = [.daily, .interval, .weekdays, .weekly, .biweekly, .monthly, .yearly]

    var label: String {
        switch self {
        case .daily: "매일"
        case .weekdays: "평일마다"
        case .weekly: "매주"
        case .biweekly: "격주"
        case .monthly: "매월"
        case .yearly: "매년"
        case .custom: "요일 지정"
        case .interval: "격일"
        }
    }

    func label(days: [Int], every: Int? = nil) -> String {
        if self == .interval, let every, every != 2 { return "\(every)일마다" }
        guard self == .custom, !days.isEmpty else { return label }
        return "매주 " + days.sorted().map { String(weekdayChars[$0]) }.joined(separator: "·")
    }

    func next(after date: Date, days: [Int] = [], every: Int? = nil) -> Date {
        switch self {
        case .interval:
            return date.adding(days: max(every ?? 2, 1))
        case .daily:
            return date.adding(days: 1)
        case .weekdays:
            var next = date.adding(days: 1)
            while cal.isDateInWeekend(next) { next = next.adding(days: 1) }
            return next
        case .weekly:
            return date.adding(days: 7)
        case .biweekly:
            return date.adding(days: 14)
        case .monthly:
            return cal.date(byAdding: .month, value: 1, to: date)!
        case .yearly:
            return cal.date(byAdding: .year, value: 1, to: date)!
        case .custom:
            guard !days.isEmpty else { return date.adding(days: 7) }
            var next = date.adding(days: 1)
            while !days.contains(next.mondayIndex) { next = next.adding(days: 1) }
            return next
        }
    }
}

enum Priority: Int, Codable, CaseIterable, Comparable {
    case none = 0, low, medium, high

    /// 높음부터
    static let ranked: [Priority] = [.high, .medium, .low, .none]

    /// 목록에서 고른 뒤 누르는 키
    var key: String {
        switch self {
        case .none: "0"
        case .low: "3"
        case .medium: "2"
        case .high: "1"
        }
    }

    var label: String {
        switch self {
        case .none: "없음"
        case .low: "낮음"
        case .medium: "보통"
        case .high: "높음"
        }
    }

    static func < (a: Priority, b: Priority) -> Bool { a.rawValue < b.rawValue }
}

struct Subtask: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var done = false

    init(id: UUID = UUID(), title: String, done: Bool = false) {
        self.id = id
        self.title = title
        self.done = done
    }

    // 빠진 칸이 있어도 하위 할 일 하나 때문에 할 일 전체를 못 읽지 않게
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        done = (try? c.decodeIfPresent(Bool.self, forKey: .done)) ?? false
    }
}

struct Todo: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var done = false
    var doneAt: Date?
    var due: Date?
    var hasTime = false
    /// 시간 있는 일의 길이(분). "3시~5시"처럼 적으면 채워진다.
    var minutes: Int?
    var repeatRule: RepeatRule?
    var repeatDays: [Int] = []
    /// N일마다 반복할 때 N
    var repeatEvery: Int?
    var priority: Priority = .none
    var tags: [String] = []
    var note = ""
    var subtasks: [Subtask] = []
    /// 캘린더 일정에서 만든 할 일. 캘린더에 다시 등록하지 않는다.
    var linkedEventID: String?
    /// 반복하는 일을 이번만 미뤘을 때 원래 회차 날짜. 다음 회차는 여기서 센다("매월 25일"이 26일로 밀리지 않게).
    var repeatAnchor: Date?

    /// 1.1 이전에 저장한 '중요' 표시
    private enum LegacyKeys: String, CodingKey { case important }

    init(title: String) {
        self.title = title
    }

    init(parsed: ParsedTodo) {
        title = parsed.title
        done = parsed.done
        doneAt = parsed.done ? Date() : nil
        due = parsed.due
        hasTime = parsed.hasTime
        minutes = parsed.minutes
        repeatRule = parsed.repeatRule
        repeatDays = parsed.repeatDays
        repeatEvery = parsed.repeatEvery
        priority = parsed.priority
        tags = parsed.tags
        note = parsed.note
        subtasks = parsed.subtasks
    }

    // 예전 버전에서 저장한 파일엔 새 칸이 없으므로 하나씩 빈 값으로 채운다.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decode(String.self, forKey: .title)
        done = try c.decodeIfPresent(Bool.self, forKey: .done) ?? false
        doneAt = try c.decodeIfPresent(Date.self, forKey: .doneAt)
        due = try c.decodeIfPresent(Date.self, forKey: .due)
        hasTime = try c.decodeIfPresent(Bool.self, forKey: .hasTime) ?? false
        minutes = try c.decodeIfPresent(Int.self, forKey: .minutes)
        // 다른 버전에서 저장한 모르는 반복 값 하나 때문에 목록 전체를 못 읽지 않게
        repeatRule = (try? c.decodeIfPresent(RepeatRule.self, forKey: .repeatRule)) ?? nil
        repeatDays = try c.decodeIfPresent([Int].self, forKey: .repeatDays) ?? []
        repeatEvery = try c.decodeIfPresent(Int.self, forKey: .repeatEvery)
        let legacy = try decoder.container(keyedBy: LegacyKeys.self)
        let wasImportant = try legacy.decodeIfPresent(Bool.self, forKey: .important) ?? false
        priority = ((try? c.decodeIfPresent(Priority.self, forKey: .priority)) ?? nil) ?? (wasImportant ? .high : .none)
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        subtasks = try c.decodeIfPresent([Subtask].self, forKey: .subtasks) ?? []
        linkedEventID = try c.decodeIfPresent(String.self, forKey: .linkedEventID)
        repeatAnchor = try? c.decodeIfPresent(Date.self, forKey: .repeatAnchor)
    }

    var dueDay: Date? { due?.dayStart }

    /// "매월"만 쓰면 며칠인지 몰라서 날까지 붙인다: 매주 화 · 격주 목 · 매월 25일 · 매년 10월 25일
    /// (Markdown으로 내보냈다가 다시 붙여넣어도 같은 반복으로 읽힌다)
    var repeatLabel: String? {
        guard let rule = repeatRule else { return nil }
        guard let anchor = repeatAnchor ?? due else { return rule.label(days: repeatDays, every: repeatEvery) }
        switch rule {
        case .weekly, .biweekly:
            return rule.label + " " + String(weekdayChars[anchor.mondayIndex])
        case .monthly:
            return "매월 \(cal.component(.day, from: anchor))일"
        case .yearly:
            let c = cal.dateComponents([.month, .day], from: anchor)
            return "매년 \(c.month ?? 1)월 \(c.day ?? 1)일"
        default:
            return rule.label(days: repeatDays, every: repeatEvery)
        }
    }

    func nextOccurrence(after date: Date) -> Date? { repeatRule?.next(after: date, days: repeatDays, every: repeatEvery) }

    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    var link: URL? {
        let text = title + " " + note
        return Todo.linkDetector?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))?.url
    }
}

// MARK: - 한국어 날짜 해석

struct ParsedTodo: Equatable {
    var title = ""
    var due: Date?
    var hasTime = false
    var minutes: Int?
    var repeatRule: RepeatRule?
    var repeatDays: [Int] = []
    var repeatEvery: Int?
    var priority: Priority = .none
    var tags: [String] = []
    var note = ""
    var done = false
    /// 여러 줄 붙여넣기에서 들여 쓴 "  - [ ] …" 줄
    var subtasks: [Subtask] = []
    /// 날짜를 직접 적었는지(시간만 적은 것과 구별)
    var explicitDate = false
    /// 날짜·시간 말고는 아무것도 없는 줄("10.31."). 여러 줄 붙여넣기에서 위 줄의 마감으로 붙인다.
    var onlyDate = false

    var hasExtras: Bool { due != nil || repeatRule != nil || priority != .none || !tags.isEmpty }

    var repeatLabel: String? { repeatRule?.label(days: repeatDays, every: repeatEvery) }
}

/// "내일 오후 3시 면접 #취업 !" → 제목 "면접", 내일 15:00, 태그 취업, 중요.
enum TodoParser {
    private static let period = "(오전|오후|아침|낮|저녁|밤|새벽)?"

    /// 새벽(0~5시)에 쓴 "내일"은 자고 일어난 오늘로 읽는다(아직 안 잔 사람에게 내일은 해 뜬 뒤다). 설정에서 끈다.
    nonisolated(unsafe) static var nightOwl = true

    /// 새벽 모드가 켜져 있고 지금이 0~5시인가
    static func isNightOwlHour(_ now: Date) -> Bool {
        nightOwl && cal.component(.hour, from: now) < 5
    }

    /// 아침 일로 보이는 말이 있으면 오전·오후 없는 "7시"를 오전으로
    private static let morningWords = #"기상|일어나|출근|등교|조깅|모닝|아침\s?운동|첫차|아침밥|조식"#

    /// 앞은 문장 처음이거나 공백, 뒤는 조사 하나(까지·에·부터)와 쌍점·쉼표까지 허용하고 공백이나 끝.
    /// 그래서 "오늘의 시"나 "3시간"은 날짜·시간으로 읽지 않고, "23:59: 한빛"은 읽는다.
    /// "로·으로"는 낱말(내일로·금요일로·격일로)에만 붙인다. 숫자에 붙이면 "1/2로 줄이기"가 날짜가 된다.
    private static func token(_ body: String, ro: Bool = false) -> String {
        #"(?<![^\s])"# + body + (ro ? #"(?:까지|에는|에|부터|으로|로)?"# : #"(?:까지|에는|에|부터)?"#) + #"[:,]?(?![^\s])"#
    }

    /// 여러 줄을 한 줄씩 할 일로 읽는다.
    /// "# 제목" 줄은 건너뛰고, 들여 쓴 체크 줄은 위 할 일의 하위 할 일로, "> " 줄은 위 할 일의 메모로 붙인다.
    /// (Markdown으로 내보낸 파일을 그대로 붙여넣어도 되돌아오게)
    static func parseLines(_ text: String, now: Date = Date(), defaultDay: Date? = nil, limit: Int = 30) -> [ParsedTodo] {
        var result: [ParsedTodo] = []
        var checkbox: [Bool] = []
        // 날짜 없는 줄이 이어진 묶음의 시작. 채용 사이트처럼 "회사 / 공고 이름 / 10.31." 이 줄마다 나뉘어 붙으면
        // 날짜만 있는 줄을 만났을 때 이 묶음을 한 할 일로 합치고 그 날짜를 마감으로 붙인다.
        var blockStart = 0
        let subtaskLine = try? NSRegularExpression(pattern: #"^\s+[-*•]\s*\[([ xX✓v]?)\]\s*(.+)$"#)
        for original in text.components(separatedBy: .newlines) {
            let raw = untabbed(original)
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                blockStart = result.count
                continue
            }
            if line.range(of: #"^#{1,6}\s"#, options: .regularExpression) != nil { continue }
            let ns = raw as NSString
            if !result.isEmpty, let m = subtaskLine?.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)) {
                let mark = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                let title = ns.substring(with: m.range(at: 2))
                // 끝낸 일 아래거나 자기 날짜·시간이 있으면 하위 할 일이 아니라 따로 둔다(완료 아래 숨어 마감이 사라지지 않게)
                let own = parse(title, now: now)
                if !result[result.count - 1].done && !own.explicitDate && !own.hasTime {
                    result[result.count - 1].subtasks.append(Subtask(title: title, done: !mark.isEmpty))
                    continue
                }
            }
            if !result.isEmpty, line.hasPrefix(">") {
                let quote = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
                let note = result[result.count - 1].note
                result[result.count - 1].note = note.isEmpty ? quote : note + "\n" + quote
                continue
            }
            let parsed = parse(String(line.prefix(200)), now: now, defaultDay: defaultDay)
            if parsed.onlyDate, blockStart < result.count, result[blockStart...].allSatisfy({ !$0.explicitDate && !$0.hasTime }) {
                // 체크 표시 없는 줄 2~3개면 한 할 일로("온새미로 · 전 직군 대규모 채용"), 아니면 바로 위 줄에만 날짜
                var target = result.count - 1
                let group = result.count - blockStart
                if (2...3).contains(group) && !checkbox[blockStart...].contains(true) {
                    let title = result[blockStart...].map(\.title).joined(separator: " · ")
                    result.removeLast(group - 1)
                    checkbox.removeLast(group - 1)
                    target = blockStart
                    result[target].title = title
                }
                result[target].due = parsed.due
                result[target].hasTime = parsed.hasTime
                result[target].minutes = parsed.minutes
                result[target].explicitDate = true
                blockStart = result.count
                continue
            }
            guard result.count < limit else { break }
            if !parsed.title.isEmpty {
                result.append(parsed)
                checkbox.append(line.range(of: #"^[-*•]\s*\["#, options: .regularExpression) != nil)
                if parsed.explicitDate || parsed.hasTime { blockStart = result.count }
            }
        }
        return result
    }

    /// 하위 할 일로 여러 줄을 붙일 때: 날짜·태그를 해석하지 않고 머리 기호만 걷어 낸 글 그대로
    static func plainLines(_ text: String) -> [String] {
        text.components(separatedBy: .newlines).compactMap { line in
            var t = untabbed(line).trimmingCharacters(in: .whitespaces)
            t = t.replacingOccurrences(of: #"^(?:[-*•·▪◦]\s*)?(?:\[[ xX✓v]?\]\s*)?"#, with: "", options: .regularExpression)
            t = t.replacingOccurrences(of: #"^\d{1,2}[.)]\s+"#, with: "", options: .regularExpression)
            t = t.replacingOccurrences(of: #"\s*[>›»]+\s*$"#, with: "", options: .regularExpression)  // 웹 링크 화살표
            t = t.trimmingCharacters(in: .whitespaces)
            return t.isEmpty ? nil : t
        }
    }

    /// 표에서 복사한 줄("시험명⇥제63회 SQLD"): 짧은 머리 칸은 떼고 나머지 칸을 띄어 붙인다.
    private static func untabbed(_ line: String) -> String {
        // 앞쪽 탭은 들여쓰기(하위 할 일)라 공백으로만 바꾼다
        let leading = line.prefix { $0 == " " || $0 == "\t" }
        let indent = leading.replacingOccurrences(of: "\t", with: "    ")
        let body = String(line.dropFirst(leading.count))
        guard body.contains("\t") else { return indent + body }
        var cells = body.components(separatedBy: "\t").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if cells.count > 1, cells[0].count <= 6, cells[0].rangeOfCharacter(from: .decimalDigits) == nil { cells.removeFirst() }
        return indent + cells.joined(separator: " ")
    }

    /// 띄어 쓰지 않은 날짜·시간을 떼어 놓는다: "내일오후3시꽃배달" → "내일 오후3시 꽃배달",
    /// "10월20일결혼식" → "10월20일 결혼식", "4시부터 5시까지" → "4시~5시까지"
    private static func spaced(_ text: String) -> String {
        var t = text
        let periods = "오전|오후|아침|낮|저녁|밤|새벽"
        let rules: [(String, String)] = [
            // 범위: "부터·에서"를 물결로
            (#"(\d{1,2}시(?:\s?\d{1,2}분|반)?)\s?(?:부터|에서)\s?(?=(?:"# + periods + #")?\s?\d{1,2}시)"#, "$1~"),
            (#"(\d{1,2}:\d{2})\s?(?:부터|에서)\s?(?=\d{1,2}:\d{2})"#, "$1-"),
            // 오늘·내일 뒤에 바로 시간
            (#"(오늘|내일|낼|모레|글피)(?=(?:"# + periods + #"|자정|정오|\d))"#, "$1 "),
            // "다음주월요일" 처럼 붙여 쓴 주와 요일
            (#"(다음\s?주|담주|이번\s?주|다다음\s?주)(?=[월화수목금토일]요일)"#, "$1 "),
            // 시각 뒤에 바로 한글(조사·시간·경·쯤 빼고)
            (#"(\d{1,2}시(?:\s?\d{1,2}분|반)?)(?=[가-힣])(?!간|경|쯤|까지|에는|에|부터|으로|로|대|즈음)"#, "$1 "),
            // 월·일 뒤에 바로 한글
            (#"(\d{1,2}월\s?\d{1,2}일)(?=[가-힣])(?!까지|에는|에|부터|마다|째|간)"#, "$1 "),
            // 요일 뒤에 바로 한글
            (#"([월화수목금토일]요일)(?=[가-힣])(?!까지|에는|에|부터|마다|날|은|는|이|도|으로|로|엔)"#, "$1 "),
            // 한글 바로 뒤에 붙은 월일(결혼식10월20일 → 결혼식 10월20일)
            (#"(?<=[가-힣])(?=\d{1,2}월\s?\d{1,2}일)"#, " "),
        ]
        for (pattern, template) in rules {
            t = t.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return t
    }

    static func parse(_ input: String, now: Date = Date(), defaultDay: Date? = nil) -> ParsedTodo {
        var scan = Scan(text: spaced(input))
        let morning = input.range(of: morningWords, options: .regularExpression) != nil
        var result = ParsedTodo()
        let today = now.dayStart
        var day: Date?
        var time: (hour: Int, minute: Int)?

        // 메모장·노션에서 붙여넣은 "- [ ]", "- [x]", "•", "1." 같은 머리 기호
        if let g = scan.take(#"^\s*(?:[-*•·▪◦]\s*)?\[([ xX✓v]?)\]\s*"#) {
            result.done = !(g[1] ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        }
        _ = scan.take(#"^\s*(?:[-*•·▪◦]|\d{1,2}[.)])\s+"#)

        // 링크는 메모로 옮긴다.
        for groups in scan.takeAll(#"https?://\S+"#) {
            if let url = groups[0] { result.note += (result.note.isEmpty ? "" : "\n") + url }
        }

        // "(월)"처럼 날짜 뒤에 붙인 요일, 날짜 앞의 물결은 걷어 낸다.
        scan.replace(#"(?<![^\s])(\d{1,2}\.\s?\d{1,2})\.?\s?\(\s?[월화수목금토일](?:요일)?\s?\)"#, with: "$1. ")
        scan.replace(#"\(\s?[월화수목금토일](?:요일)?\s?\)"#, with: " ")
        scan.replace(#"(?<![^\s])~(?=\d)"#, with: " ")

        for groups in scan.takeAll(#"(?<![^\s])#([^\s#]+)"#) {
            if let tag = groups[1], !result.tags.contains(tag) { result.tags.append(tag) }
        }
        // 우선순위: !1·p1·!높음 = 높음, !2 = 보통, !3 = 낮음. 느낌표만 쓰면 높음.
        if let g = scan.take(#"(?<![^\s])(?:!([1-3])|[pP]([1-3])|!(높음|보통|낮음)|!{1,3})(?![^\s])"#) {
            let level = g[1] ?? g[2] ?? ["높음": "1", "보통": "2", "낮음": "3"][g[3] ?? ""] ?? "1"
            result.priority = ["1": .high, "2": .medium, "3": .low][level] ?? .high
        } else if scan.take(#"^\s*!+(?=\S)"#) != nil {
            result.priority = .high
        }

        // 반복. 요일·날을 정하는 반복도 뒤에 날짜를 직접 적었으면 그 날짜가 먼저다.
        if scan.take(token(#"격일(?:마다)?"#, ro: true)) != nil {
            result.repeatRule = .interval
            result.repeatEvery = 2
        } else if let g = scan.take(token(#"(\d{1,2})\s?일\s?(?:마다|간격으로|간격)"#)), let n = Int(g[1] ?? ""), n >= 1 {
            result.repeatRule = n == 1 ? .daily : .interval
            result.repeatEvery = n == 1 ? nil : n
        } else if scan.take(token("매일", ro: true)) != nil {
            result.repeatRule = .daily
        } else if scan.take(token(#"(?:평일마다|매\s?평일)"#, ro: true)) != nil {
            result.repeatRule = .weekdays
        } else if let g = scan.take(token(#"매주\s?([월화수목금토일](?:\s?[,·/]?\s?[월화수목금토일])*)(?:요일)?(?:마다)?"#, ro: true)) {
            var days: [Int] = []
            for ch in g[1] ?? "" {
                if let i = weekdayChars.firstIndex(of: ch), !days.contains(i) { days.append(i) }
            }
            if days.count > 1 {
                result.repeatRule = .custom
                result.repeatDays = days.sorted()
                day = days.map { upcoming(weekday: $0, from: today) }.min()
            } else {
                result.repeatRule = .weekly
                day = upcoming(weekday: days.first ?? 0, from: today)
            }
        } else if scan.take(token("매주", ro: true)) != nil {
            result.repeatRule = .weekly
        } else if let g = scan.take(token(#"격주\s?([월화수목금토일])(?:요일)?(?:마다)?"#, ro: true)) {
            result.repeatRule = .biweekly
            day = upcoming(weekday: index(g[1]), from: today)
        } else if scan.take(token("격주", ro: true)) != nil {
            result.repeatRule = .biweekly
        } else if let g = scan.take(token(#"매(?:월|달)\s?(\d{1,2})일(?:마다)?"#)) {
            result.repeatRule = .monthly
            day = upcoming(monthDay: Int(g[1] ?? "") ?? 1, from: today)
        } else if scan.take(token("매(?:월|달)", ro: true)) != nil {
            result.repeatRule = .monthly
        } else if let g = scan.take(token(#"매년\s?(\d{1,2})월\s?(\d{1,2})일"#)) {
            result.repeatRule = .yearly
            day = upcoming(month: Int(g[1] ?? ""), day: Int(g[2] ?? ""), from: today)
        } else if scan.take(token("매년", ro: true)) != nil {
            result.repeatRule = .yearly
        } else if let g = scan.take(token(#"([월화수목금토일](?:[,·/]?[월화수목금토일])+)(?:요일)?(?:마다)?"#), where: { g in
            !["금일", "수금", "일월"].contains(g[1] ?? "")  // 금일(오늘)·수금(돈 걷기)은 요일이 아니다
        }) {
            // "헬스 월수금 7시"처럼 요일을 두 개 넘게 붙여 쓰면 매주 그 요일
            var days: [Int] = []
            for ch in g[1] ?? "" {
                if let i = weekdayChars.firstIndex(of: ch), !days.contains(i) { days.append(i) }
            }
            if days.count > 1 {
                result.repeatRule = .custom
                result.repeatDays = days.sorted()
                day = days.map { upcoming(weekday: $0, from: today) }.min()
            }
        }
        let dayFromRepeat = day != nil
        if day != nil { result.explicitDate = true }

        // 시간: 범위 → 한 시각
        if let g = scan.take(token(period + #"\s?(\d{1,2})시\s?(?:(\d{1,2})분|(반))?\s?[~\-–]\s?"# + period + #"\s?(\d{1,2})시\s?(?:(\d{1,2})분|(반))?"#)),
           let h1 = Int(g[2] ?? ""), let h2 = Int(g[6] ?? ""),
           let start = hour24(h1, period: g[1], morning: morning), let end = hour24(h2, period: g[5] ?? g[1], morning: morning) {
            let m1 = g[4] != nil ? 30 : Int(g[3] ?? "") ?? 0
            let m2 = g[8] != nil ? 30 : Int(g[7] ?? "") ?? 0
            time = (start, m1)
            result.minutes = span(from: start * 60 + m1, to: end * 60 + m2)
        } else if let g = scan.take(token(#"([01]?\d|2[0-3]):([0-5]\d)\s?[~\-–]\s?([01]?\d|2[0-3]):([0-5]\d)"#)) {
            let start = (Int(g[1] ?? "") ?? 0, Int(g[2] ?? "") ?? 0)
            time = start
            result.minutes = span(from: start.0 * 60 + start.1, to: (Int(g[3] ?? "") ?? 0) * 60 + (Int(g[4] ?? "") ?? 0))
        } else if let g = scan.take(token(period + #"\s?(\d{1,2})시\s?(?:(\d{1,2})분|(반))?"#), where: { g in
            // 없는 시각("25시")은 떼지 않고 제목에 그대로 둔다
            let h = Int(g[2] ?? "") ?? -1, minute = g[4] != nil ? 30 : Int(g[3] ?? "") ?? 0
            return minute < 60 && (hour24(h, period: g[1], morning: morning) != nil || (h == 24 && minute == 0))
        }), let h = Int(g[2] ?? "") {
            let minute = g[4] != nil ? 30 : Int(g[3] ?? "") ?? 0
            if h == 24 || (h == 12 && minute == 0 && (g[1] == "밤" || g[1] == "저녁")) {
                time = (23, 59)  // "밤 12시"·"24시" 마감은 그날 자정 직전
            } else if let hour = hour24(h, period: g[1], morning: morning) {
                time = (hour, minute)
            }
        } else if scan.take(token("24:00")) != nil {
            time = (23, 59)
        } else if let g = scan.take(token(#"([01]?\d|2[0-3]):([0-5]\d)"#)) {
            time = (Int(g[1] ?? "") ?? 0, Int(g[2] ?? "") ?? 0)
        } else if scan.take(token("정오", ro: true)) != nil {
            time = (12, 0)
        } else if scan.take(token("자정", ro: true)) != nil {
            time = (23, 59)
        }

        // 날짜. 숫자 날짜는 실제로 있는 날일 때만 떼어 낸다("버전 2.0"은 제목에 그대로).
        if day == nil || dayFromRepeat {
            var found: Date?
            func valid(_ date: Date?) -> Bool {
                found = date
                return date != nil
            }
            if let g = scan.take(token(#"(오늘|금일|내일\s?모레|내일|낼|모레|글피)"#, ro: true)) {
                let word = (g[1] ?? "").replacingOccurrences(of: " ", with: "")
                let offsets = ["오늘": 0, "금일": 0, "내일": 1, "낼": 1, "모레": 2, "내일모레": 2, "글피": 3]
                let offset = offsets[word] ?? 0
                // 새벽에 쓴 "내일"은 자고 일어난 오늘
                found = today.adding(days: offset > 0 && isNightOwlHour(now) ? offset - 1 : offset)
            } else if let g = scan.take(token(#"(\d{1,3})\s?(일|주)\s?(?:뒤|후)"#)), let n = Int(g[1] ?? "") {
                found = today.adding(days: g[2] == "주" ? n * 7 : n)
            } else if let g = scan.take(token(#"(\d{1,2})\s?(?:개월|달)\s?(?:뒤|후)"#)), let n = Int(g[1] ?? "") {
                found = cal.date(byAdding: .month, value: n, to: today)
            } else if let g = scan.take(token(#"(이번\s?주|다음\s?주|담주|다다음\s?주)\s?([월화수목금토일])(?:요일)?"#, ro: true)) {
                let word = (g[1] ?? "").replacingOccurrences(of: " ", with: "")
                let week = word == "이번주" ? 0 : word == "다다음주" ? 2 : 1
                found = weekStart(today).adding(days: week * 7 + index(g[2]))
            } else if let g = scan.take(token(#"(이번|다음|담)?\s?주말"#, ro: true)) {
                let saturday = weekStart(today).adding(days: 5)
                found = (g[1] == "다음" || g[1] == "담") ? saturday.adding(days: 7) : max(saturday, today)
            } else if let g = scan.take(token(#"([월화수목금토일])요일"#, ro: true)) {
                found = upcoming(weekday: index(g[1]), from: today)
            } else if scan.take(token(#"(?:다음\s?주|담주)"#, ro: true)) != nil {
                found = weekStart(today).adding(days: 7)
            } else if scan.take(token(#"(다음|담|다다음)\s?달\s?(\d{1,2})일"#), where: { g in
                let month = cal.date(byAdding: .month, value: g[1] == "다다음" ? 2 : 1, to: today.monthStart)!
                let c = cal.dateComponents([.year, .month], from: month)
                return valid(makeDate(year: c.year, month: c.month, day: Int(g[2] ?? "")))
            }) != nil {
            } else if let g = scan.take(token(#"(?:(이번\s?달|이달)|(다음\s?달|담달))\s?(?:말|마지막\s?날)|(월말)"#, ro: true)) {
                let offset = g[2] != nil ? 1 : 0
                let next = cal.date(byAdding: .month, value: offset + 1, to: today.monthStart)!
                found = next.adding(days: -1)
            } else if scan.take(token(#"(\d{4})[-./](\d{1,2})[-./](\d{1,2})\.?"#), where: { g in
                valid(makeDate(year: Int(g[1] ?? ""), month: Int(g[2] ?? ""), day: Int(g[3] ?? "")))
            }) != nil {
            } else if scan.take(token(#"(\d{1,2})/(\d{1,2})"#), where: { g in
                valid(upcoming(month: Int(g[1] ?? ""), day: Int(g[2] ?? ""), from: today))
            }) != nil {
            } else if scan.take(token(#"(\d{1,2})\.\s?(\d{1,2})(\.)?"#), where: { g in
                // "학점 3.5"·"Swift 5.9"는 날짜가 아니다: 두 자리가 있거나("10.12", "3.15") 끝에 점·요일이 있을 때만
                let m = Int(g[1] ?? "") ?? 0, d = Int(g[2] ?? "") ?? 0
                guard m >= 10 || d >= 10 || g[3] != nil else { return false }
                return valid(upcoming(month: m, day: d, from: today))
            }) != nil {
            } else if scan.take(token(#"(\d{1,2})월\s?(\d{1,2})일"#), where: { g in
                valid(upcoming(month: Int(g[1] ?? ""), day: Int(g[2] ?? ""), from: today))
            }) != nil {
            } else if scan.take(token(#"(?<!월\s)(\d{1,2})일(?!\s*\d)"#), where: { g in  // "1일 1커밋"은 날짜 아님, "2월 30일"의 30일만 따로 읽지 않음
                valid(upcoming(monthDay: Int(g[1] ?? "") ?? 0, from: today))
            }) != nil {
            }
            if let found {
                day = found
                result.explicitDate = true
            }
        }

        // 날짜가 없으면: 달력에서 고른 날 → 반복이면 오늘
        var impliedToday = false
        if day == nil {
            if let defaultDay {
                day = defaultDay.dayStart
            } else if result.repeatRule != nil {
                day = today
                impliedToday = true
            }
        }
        if result.repeatRule == .weekdays, var d = day {
            while cal.isDateInWeekend(d) { d = d.adding(days: 1) }
            day = d
        }

        if let time {
            var due = cal.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: day ?? today)!
            // "3시 회의"를 4시에 적었다면 내일 3시로 읽는다.
            if (day == nil || impliedToday) && due <= now {
                due = result.repeatRule?.next(after: due, days: result.repeatDays, every: result.repeatEvery) ?? due.adding(days: 1)
            }
            result.due = due
            result.hasTime = true
        } else {
            result.due = day
            result.minutes = nil
        }

        let words = scan.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // 날짜를 빼고 남은 "가람 - 서류"의 끝 구분 기호, 웹에서 복사한 링크 화살표("채용 >") 정리
        let title = words.trimmingCharacters(in: CharacterSet(charactersIn: " -–—:|·,/>›»"))
        result.title = title.isEmpty ? input.trimmingCharacters(in: .whitespacesAndNewlines) : title
        result.onlyDate = title.isEmpty && (result.explicitDate || result.hasTime)
        return result
    }

    private static func hour24(_ h: Int, period: String?, morning: Bool = false) -> Int? {
        switch period {
        case "오전", "아침", "새벽":
            return h == 12 ? 0 : (h < 12 ? h : nil)
        case "오후", "저녁", "밤", "낮":
            return h < 12 ? h + 12 : (h < 24 ? h : nil)
        default:
            // 오전·오후 없이 "3시"라고 하면 대개 오후 3시다. "7시 기상"처럼 아침 일이면 오전.
            if (1...7).contains(h) && !morning { return h + 12 }
            return h < 24 ? h : nil
        }
    }

    /// 끝이 시작보다 이르면 12시간(그래도 이르면 하루)을 더한다. "11시~1시" → 2시간
    private static func span(from start: Int, to end: Int) -> Int? {
        var length = end - start
        if length <= 0 { length += 12 * 60 }
        if length <= 0 { length += 12 * 60 }
        return length > 0 && length < 24 * 60 ? length : nil
    }

    private static func index(_ char: String?) -> Int {
        guard let char, let first = char.first else { return 0 }
        return weekdayChars.firstIndex(of: first) ?? 0
    }

    private static func weekStart(_ today: Date) -> Date { today.adding(days: -today.mondayIndex) }

    private static func upcoming(weekday: Int, from today: Date) -> Date {
        today.adding(days: (weekday - today.mondayIndex + 7) % 7)
    }

    private static func makeDate(year: Int?, month: Int?, day: Int?) -> Date? {
        guard let year, let month, let day, (1...12).contains(month), (1...31).contains(day),
              let date = cal.date(from: DateComponents(year: year, month: month, day: day)),
              cal.component(.day, from: date) == day else { return nil }
        return date
    }

    private static func upcoming(month: Int?, day: Int?, from today: Date) -> Date? {
        let year = cal.component(.year, from: today)
        guard let date = makeDate(year: year, month: month, day: day) else { return nil }
        // 지나간 지 두 달이 안 된 날짜는 올해로 둔다(지난 일로 보이게). 그보다 오래면 내년.
        if date < today && today.days(until: date) < -60 {
            return makeDate(year: year + 1, month: month, day: day)
        }
        return date
    }

    private static func upcoming(monthDay: Int, from today: Date) -> Date? {
        for offset in 0..<12 {
            guard let month = cal.date(byAdding: .month, value: offset, to: today.monthStart) else { continue }
            let c = cal.dateComponents([.year, .month], from: month)
            if let date = makeDate(year: c.year, month: c.month, day: monthDay), date >= today { return date }
        }
        return nil
    }
}

/// 정규식으로 찾은 부분을 돌려주고 원문에서는 지운다.
private struct Scan {
    var text: String

    mutating func take(_ pattern: String) -> [String?]? {
        take(pattern, where: { _ in true })
    }

    /// 찾은 부분이 조건에 맞을 때만 떼어 낸다(없는 날짜면 제목에 그대로 둔다).
    /// 같은 패턴을 매번 컴파일하지 않게(한 줄에 30여 개, 여러 줄 붙여넣기면 수백 번)
    nonisolated(unsafe) private static var cache: [String: NSRegularExpression] = [:]

    private static func regex(_ pattern: String) -> NSRegularExpression? {
        if let hit = cache[pattern] { return hit }
        let made = try? NSRegularExpression(pattern: pattern)
        cache[pattern] = made
        return made
    }

    mutating func take(_ pattern: String, where accept: ([String?]) -> Bool) -> [String?]? {
        guard let regex = Self.regex(pattern) else { return nil }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let groups = (0..<match.numberOfRanges).map { i -> String? in
            let range = match.range(at: i)
            return range.location == NSNotFound ? nil : ns.substring(with: range)
        }
        guard accept(groups) else { return nil }
        text = ns.replacingCharacters(in: match.range, with: " ")
        return groups
    }

    mutating func takeAll(_ pattern: String) -> [[String?]] {
        var all: [[String?]] = []
        while let groups = take(pattern) { all.append(groups) }
        return all
    }

    mutating func replace(_ pattern: String, with replacement: String) {
        text = text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
    }
}

// MARK: - 날짜 표기

enum DueText {
    static let ko = Locale(identifier: "ko_KR")

    /// 오늘·내일·모레·어제, 그 밖에는 "10월 13일 (월)"
    static func day(_ date: Date, now: Date) -> String {
        switch now.days(until: date) {
        case 0: "오늘"
        case 1: "내일"
        case 2: "모레"
        case -1: "어제"
        default: date.formatted(.dateTime.month().day().weekday(.abbreviated).locale(ko))
        }
    }

    /// 미리보기·알림 띠용: "내일 10/15 (목)" — 오늘·내일·모레도 실제 날짜를 같이 보여 준다(새벽에 헷갈리지 않게)
    static func dayWithDate(_ date: Date, now: Date) -> String {
        let relative = day(date, now: now)
        let c = cal.dateComponents([.month, .day], from: date)
        let numeric = "\(c.month ?? 0)/\(c.day ?? 0) (\(weekdayChars[date.mondayIndex]))"
        return relative.contains("/") || relative.contains("월") ? numeric : "\(relative) \(numeric)"
    }

    /// 좁은 자리용: 오늘·내일·모레·어제, 그 밖에는 "10/11 (일)"
    static func short(_ date: Date, now: Date) -> String {
        switch now.days(until: date) {
        case 0: return "오늘"
        case 1: return "내일"
        case 2: return "모레"
        case -1: return "어제"
        default: return numeric(date)
        }
    }

    /// 늘 숫자로: "10/11 (일)"
    static func numeric(_ date: Date) -> String {
        let c = cal.dateComponents([.month, .day], from: date)
        return "\(c.month ?? 0)/\(c.day ?? 0) (\(weekdayChars[date.mondayIndex]))"
    }

    static func fullDay(_ date: Date) -> String {
        date.formatted(.dateTime.month(.wide).day().weekday(.wide).locale(ko))
    }

    static func time(_ date: Date) -> String {
        date.formatted(.dateTime.hour().minute().locale(ko))
    }

    /// "오후 3:00~5:00", 오전에서 오후로 넘어가면 "오전 11:00~오후 1:00"
    static func time(_ date: Date, minutes: Int?) -> String {
        guard let minutes else { return time(date) }
        let start = time(date)
        let end = time(date.addingTimeInterval(Double(minutes * 60)))
        let startPeriod = start.prefix(2), endPeriod = end.prefix(2)
        return start + "~" + (startPeriod == endPeriod ? String(end.dropFirst(3)) : end)
    }

    /// 6시간 안에 마감인 시간 있는 일: "45분 남음"·"5시간 남음". urgent는 1시간 안.
    /// (저녁 일정에 새벽부터 "16시간 남음"이 붙지 않게 6시간으로 끊는다.)
    static func remaining(_ due: Date, now: Date) -> (text: String, urgent: Bool)? {
        let seconds = due.timeIntervalSince(now)
        guard seconds > 0 else { return nil }
        let minutes = Int((seconds / 60).rounded(.up))
        guard minutes < 6 * 60 else { return nil }
        if minutes < 60 { return ("\(max(minutes, 1))분 남음", true) }
        return ("\(minutes / 60)시간 남음", false)
    }

    /// 사흘 이상 남으면 D-n, 지났으면 "n일 지남"
    static func dday(_ date: Date, now: Date) -> String? {
        let n = now.days(until: date)
        if n >= 3 { return "D-\(n)" }
        if n < 0 { return "\(-n)일 지남" }
        return nil
    }
}
