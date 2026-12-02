import AppKit
import ServiceManagement
import SwiftUI

struct Toast: Equatable {
    let id = UUID()
    let emoji: String
    let message: String
    let undoable: Bool
    /// 띄울 때의 되돌리기 기록 수. 그 뒤로 다른 일을 하면 '되돌리기'를 숨긴다(엉뚱한 걸 되돌리지 않게).
    var historyCount = 0
}

/// 시험용 앱(DESKTODO_HARNESS)은 바깥에 흔적을 남기지 않는다: 클립보드·다운로드 폴더·권한 요청·로그인 항목·다른 앱 열기.
/// 대신 무엇을 했을지 적어 둔다.
@MainActor
enum Sandbox {
    static let active = ProcessInfo.processInfo.environment["DESKTODO_HARNESS"] != nil
    static var clipboard = ""
    static var sideEffects: [String] = []
    static func note(_ text: String) { sideEffects.append(text) }
}

/// 링크·폴더·다른 앱 열기
@MainActor
func openExternal(_ url: URL) {
    if Sandbox.active { return Sandbox.note("열기: \(url.absoluteString)") }
    NSWorkspace.shared.open(url)
}

/// 클립보드에 쓰고, 이 앱이 쓴 글은 '복사한 일정 찾기'에서 건너뛴다.
@MainActor
func copyToPasteboard(_ text: String) {
    if Sandbox.active {
        Sandbox.clipboard = text
        return Sandbox.note("클립보드에 복사: \(text.prefix(120))")
    }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    ClipboardWatcher.shared.skipCurrent()
}

/// 지우거나 정리한 할 일. 30일 동안 남겨 두고 언제든 복원할 수 있다.
struct TrashedTodo: Identifiable, Codable, Equatable {
    enum Reason: String, Codable {
        case deleted, cleared, autoCleared, undone

        var label: String {
            switch self {
            case .deleted: "삭제"
            case .cleared: "완료한 일 지우기"
            case .autoCleared: "완료 후 자동 정리"
            case .undone: "되돌리기로 빠짐"
            }
        }
    }

    var todo: Todo
    var removedAt: Date
    var reason: Reason

    var id: UUID { todo.id }
}

/// 자주 만드는 할 일의 틀(하위 할 일까지)
struct TodoTemplate: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var subtasks: [String] = []
    var tags: [String] = []
    var priority: Priority = .none
    var note = ""

    static let starter = TodoTemplate(
        title: "지원 준비",
        subtasks: ["공고·직무 분석", "자소서 작성", "인적성·코딩테스트 준비", "면접 준비"],
        tags: ["취업"]
    )
}

/// 되돌리기 한 단계: 무엇을 했는지와 그 직전 목록
struct UndoStep: Codable {
    let label: String
    let items: [Todo]
    /// 그때의 날짜별 완료 수. 되돌리면 통계도 함께 되돌린다(옛 기록엔 없음).
    var completions: [String: Int]?
    /// 이 단계에서 휴지통에서 되살린 일. 되돌려서 목록에서 빠지면 휴지통으로 돌려보낸다.
    var restored: [UUID]?
}

/// 배열 중 읽을 수 없는 항목 하나 때문에 전체를 버리지 않도록 하나씩 읽는다.
private struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

/// 데이터를 어디에 두는지: 이 맥(기본) 또는 iCloud Drive(맥 여러 대에서 같이 쓰기)
@MainActor
enum DataLocation {
    static let files = ["todos.json", "history.json", "trash.json", "templates.json"]

    nonisolated static var localDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DeskTodo", isDirectory: true)
    }

    static var cloudRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
    }

    static var cloudDir: URL { cloudRoot.appendingPathComponent("마이챙김", isDirectory: true) }

    /// iCloud Drive가 켜져 있는지
    static var cloudAvailable: Bool { FileManager.default.fileExists(atPath: cloudRoot.path) }

    static var usesCloud: Bool {
        ProcessInfo.processInfo.environment["DESKTODO_DATA_DIR"] == nil
            && UserDefaults.standard.bool(forKey: "iCloudDrive") && cloudAvailable
    }

    static var current: URL {
        if let dir = ProcessInfo.processInfo.environment["DESKTODO_DATA_DIR"] { return URL(fileURLWithPath: dir, isDirectory: true) }
        return usesCloud ? cloudDir : localDir
    }

    /// iCloud에만 있고 이 맥에 아직 안 내려온 파일(".todos.json.icloud")이면 받아 온다. 다 받으면 true.
    static func ensureDownloaded(_ url: URL, timeout: TimeInterval = 15) -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) { return true }
        let placeholder = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).icloud")
        guard fm.fileExists(atPath: placeholder.path) else { return true }  // 원래 없는 파일
        try? fm.startDownloadingUbiquitousItem(at: url)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if fm.fileExists(atPath: url.path) { return true }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return false
    }

    /// 켜기: 이 맥의 데이터를 iCloud 폴더로. 이미 있으면(다른 맥에서 먼저 켰으면) 할 일을 합친다.
    static func moveToCloud() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: cloudDir, withIntermediateDirectories: true)
        for name in files {
            let local = localDir.appendingPathComponent(name), cloud = cloudDir.appendingPathComponent(name)
            _ = ensureDownloaded(cloud)
            guard fm.fileExists(atPath: local.path) else { continue }
            if !fm.fileExists(atPath: cloud.path) {
                try fm.copyItem(at: local, to: cloud)
            } else if name == "todos.json" {
                try TodoStore.mergeTodos(from: local, into: cloud)
            }
        }
    }

    /// 끄기: iCloud 폴더의 최신 데이터를 이 맥으로 가져온다(이 맥의 예전 파일은 백업에 남긴다).
    static func moveToLocal() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: localDir, withIntermediateDirectories: true)
        let keep = localDir.appendingPathComponent("Backups/before-icloud-off-\(Int(Date().timeIntervalSince1970))", isDirectory: true)
        try fm.createDirectory(at: keep, withIntermediateDirectories: true)
        for name in files {
            let local = localDir.appendingPathComponent(name), cloud = cloudDir.appendingPathComponent(name)
            guard ensureDownloaded(cloud), fm.fileExists(atPath: cloud.path) else { continue }
            if fm.fileExists(atPath: local.path) { try? fm.moveItem(at: local, to: keep.appendingPathComponent(name)) }
            try fm.copyItem(at: cloud, to: local)
        }
    }
}

@MainActor
final class TodoStore: ObservableObject {
    @Published private(set) var items: [Todo] = []
    @Published private(set) var toast: Toast?
    var toastHovering = false
    /// 날짜별 완료 개수. 완료 항목을 정리해도 기록은 남는다.
    @Published private(set) var completions: [String: Int] =
        UserDefaults.standard.dictionary(forKey: "completions") as? [String: Int] ?? [:]
    /// 앱을 다시 켜도 남도록 파일에 둔다.
    @Published private(set) var history: [UndoStep] = []
    @Published private(set) var trash: [TrashedTodo] = []
    @Published private(set) var templates: [TodoTemplate] = []
    let fileURL: URL
    private let historyURL: URL
    private let trashURL: URL
    private let templatesURL: URL
    private static let trashDays = 30

    init() {
        // 시험용 앱은 DESKTODO_DATA_DIR로 따로 떨어진 폴더를 쓴다(실제 데이터와 섞이지 않게).
        // iCloud Drive를 쓰면 그 폴더, 아니면 이 맥(~/Library/Application Support/DeskTodo)
        let dir = DataLocation.current
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if DataLocation.usesCloud {
            // 아직 안 내려온 파일을 빈 목록으로 읽고 덮어쓰면 다른 맥의 할 일이 사라진다 → 다 받기 전엔 저장하지 않는다
            let ready = DataLocation.files.allSatisfy { DataLocation.ensureDownloaded(dir.appendingPathComponent($0)) }
            writable = ready
        }
        fileURL = dir.appendingPathComponent("todos.json")
        historyURL = dir.appendingPathComponent("history.json")
        trashURL = dir.appendingPathComponent("trash.json")
        templatesURL = dir.appendingPathComponent("templates.json")

        items = Self.load([Todo].self, from: fileURL) ?? []
        history = Self.load([UndoStep].self, from: historyURL) ?? []
        let oldest = Date().adding(days: -Self.trashDays)
        trash = (Self.load([TrashedTodo].self, from: trashURL) ?? []).filter { $0.removedAt >= oldest }
        templates = Self.load([TodoTemplate].self, from: templatesURL) ?? [.starter]
        lastSeen = Self.modified(fileURL)
        if !writable {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.show("iCloud에서 할 일을 아직 못 받아 왔어요 · 받을 때까지 저장을 멈춰요", emoji: "☁️")
            }
        }
        if DataLocation.usesCloud { watchCloud() }
    }

    // MARK: iCloud Drive

    /// 다 받아 오기 전엔 파일에 쓰지 않는다
    private var writable = true
    /// 마지막으로 읽거나 쓴 todos.json 수정 시각
    private var lastSeen: Date?
    private var cloudTimer: Timer?

    private static func modified(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// 다른 맥에서 고친 내용을 3초마다 살펴 다시 읽는다.
    private func watchCloud() {
        let timer = Timer(timeInterval: 3, repeats: true) { _ in
            MainActor.assumeIsolated { AppModel.shared.store.reloadIfChanged() }
        }
        RunLoop.main.add(timer, forMode: .common)
        cloudTimer = timer
    }

    func reloadIfChanged() {
        if !writable {
            // 그사이 다 내려왔으면 그때부터 읽고 쓴다
            guard FileManager.default.fileExists(atPath: fileURL.path) else {
                try? FileManager.default.startDownloadingUbiquitousItem(at: fileURL)
                return
            }
            writable = true
        }
        guard let date = Self.modified(fileURL), date != lastSeen else { return }
        lastSeen = date
        guard let fresh = Self.load([Todo].self, from: fileURL), fresh != items else { return }
        withAnimation(.snappy(duration: 0.25)) { items = fresh }
        if let trash = Self.load([TrashedTodo].self, from: trashURL) { self.trash = trash }
    }

    /// 두 맥의 할 일을 합친다. 같은 할 일(id)이면 iCloud 쪽을 남긴다.
    static func mergeTodos(from local: URL, into cloud: URL) throws {
        let mine = load([Todo].self, from: local) ?? []
        let theirs = load([Todo].self, from: cloud) ?? []
        let known = Set(theirs.map(\.id))
        let merged = theirs + mine.filter { !known.contains($0.id) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(merged).write(to: cloud, options: .atomic)
    }

    /// 배열 파일을 하나씩 읽는다. 못 읽은 항목이 있으면 덮어쓰기 전에 원본을 "*.unreadable-날짜.json"으로 남긴다.
    private static func load<T: Decodable>(_ type: [T].Type, from url: URL) -> [T]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let rows = try? decoder.decode([Lossy<T>].self, from: data)
        let values = rows?.compactMap(\.value)
        if rows == nil || values?.count != rows?.count {
            let keep = url.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: url, to: keep)
            NSLog("DeskTodo: \(url.lastPathComponent) 일부를 읽지 못해 \(keep.lastPathComponent)로 보관")
        }
        return values
    }

    /// 메뉴에 보여 줄 마지막 되돌리기 이름
    var undoLabel: String? { history.last?.label }

    var pending: [Todo] { items.filter { !$0.done } }

    var finished: [Todo] {
        items.filter(\.done).sorted { ($0.doneAt ?? .distantPast) > ($1.doneAt ?? .distantPast) }
    }

    /// 오늘까지 해야 하는데 아직 안 한 일(지난 일 포함)
    func dueByToday(now: Date) -> [Todo] {
        pending.filter { ($0.dueDay ?? .distantFuture) <= now.dayStart }
    }

    /// 오늘 끝낸 수. '지우기'로 목록에서 빠져도 완료 기록으로 센다.
    func doneToday(now: Date) -> Int {
        max(completions[dayKey(now)] ?? 0, doneTodayInList(now: now))
    }

    private func doneTodayInList(now: Date) -> Int {
        items.filter { $0.done && ($0.doneAt.map { cal.isDate($0, inSameDayAs: now) } ?? false) }.count
    }

    /// 우선순위 높음 중 아직 지나지 않은 가장 가까운 마감(오늘 23:59 마감도 포함)
    func nextDeadline(now: Date) -> Todo? {
        pending
            .filter { todo in
                guard todo.priority == .high, let due = todo.due else { return false }
                return todo.hasTime ? due >= now : due.dayStart >= now.dayStart
            }
            .min { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
    }

    func weekDone(now: Date) -> Int {
        let monday = now.dayStart.adding(days: -now.mondayIndex)
        return (0...now.mondayIndex).reduce(0) { $0 + (completions[dayKey(monday.adding(days: $1))] ?? 0) }
    }

    /// 하루도 빠짐없이 하나 이상 끝낸 날이 며칠째인지. 오늘 아직 안 했으면 어제까지 센다.
    func streak(now: Date) -> Int {
        var day = now.dayStart
        if (completions[dayKey(day)] ?? 0) == 0 { day = day.adding(days: -1) }
        var count = 0
        while (completions[dayKey(day)] ?? 0) > 0 {
            count += 1
            day = day.adding(days: -1)
        }
        return count
    }

    /// 날짜 → 시간 있는 일(시간순) → 우선순위 → 손으로 정한 순서.
    /// 일정은 날짜·시간 순으로 읽혀야 해서(10명 사용 시험) 우선순위는 같은 날 안에서만 앞세운다.
    func ordered(_ todos: [Todo]) -> [Todo] {
        let position = Dictionary(uniqueKeysWithValues: items.enumerated().map { ($1.id, $0) })
        return todos.sorted { a, b in
            let da = a.dueDay ?? .distantFuture, db = b.dueDay ?? .distantFuture
            if da != db { return da < db }
            if a.hasTime != b.hasTime { return a.hasTime }
            if a.hasTime, let ta = a.due, let tb = b.due, ta != tb { return ta < tb }
            if a.priority != b.priority { return a.priority > b.priority }
            return (position[a.id] ?? 0) < (position[b.id] ?? 0)
        }
    }

    /// 접어둔 머리에 보여 줄 다음 할 일: 오늘 남은 시간 있는 일 → 오늘 할 일 → 가장 가까운 일
    func nextUp(now: Date) -> Todo? {
        let today = ordered(dueByToday(now: now))
        if let timed = today.filter({ $0.hasTime && ($0.due ?? .distantPast) >= now }).min(by: { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }) {
            return timed
        }
        return today.first ?? pending.filter { $0.due != nil }.min { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
    }

    /// 많이 쓴 태그부터
    func recentTags(limit: Int = 3) -> [String] {
        var count: [String: Int] = [:]
        for todo in items { for tag in todo.tags { count[tag, default: 0] += 1 } }
        return count.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(limit).map(\.key)
    }

    func hasPending(title: String) -> Bool {
        let key = title.trimmingCharacters(in: .whitespaces).lowercased()
        return !key.isEmpty && pending.contains { $0.title.lowercased() == key }
    }

    // MARK: 추가

    /// 캘린더 일정을 할 일로. 같은 일정이 캘린더에 두 번 생기지 않게 연결해 둔다.
    func add(event: CalEvent) {
        var parsed = ParsedTodo()
        parsed.title = event.title
        parsed.due = event.allDay ? event.start.dayStart : event.start
        parsed.hasTime = !event.allDay
        let length = Int(event.end.timeIntervalSince(event.start) / 60)
        parsed.minutes = event.allDay || length <= 0 || length >= 24 * 60 ? nil : length
        var todo = Todo(parsed: parsed)
        todo.linkedEventID = event.eventID
        record("일정을 할 일로")
        update { items in items.append(todo) }
        show("할 일로 만들었어요", emoji: "📅", undoable: true)
    }

    /// 추가하고 어디로 들어갔는지 알려 준다(목록 밖·검색에 가려진 곳에 들어가도 알 수 있게).
    @discardableResult
    func add(_ parsed: ParsedTodo, hidden: Bool = false) -> UUID? {
        guard !parsed.title.isEmpty else { return nil }
        let todo = Todo(parsed: parsed)
        record("‘\(Self.short(parsed.title))’ 추가")
        update { items in items.append(todo) }
        // 날짜·시간 덩어리 안에서는 줄을 바꾸지 않게(좁은 띠에서 "오후 / 3:00"으로 끊기지 않게)
        let keep = { (text: String) in text.replacingOccurrences(of: " ", with: "\u{00A0}") }
        let place = todo.due.map { keep(DueText.dayWithDate($0, now: Date())) + (todo.hasTime ? " " + keep(DueText.time($0, minutes: todo.minutes)) : "") } ?? "날짜 없음"
        show("추가했어요 · \(place)\(hidden ? " · 지금 검색에 가려져 있어요" : "")", emoji: "📋", undoable: true)
        return todo.id
    }

    /// 미리 알림(아이폰)에서 들어온 일. 되돌리기 기록·안내 띠 없이 조용히 넣는다.
    func insertSynced(_ todo: Todo) {
        update { items in items.append(todo) }
    }

    /// 여러 줄 붙여넣기·복사한 일정을 한 번에 넣는다. 되돌리기도 한 번에.
    func addMany(_ list: [ParsedTodo]) {
        let todos = list.filter { !$0.title.isEmpty }.map(Todo.init(parsed:))
        guard !todos.isEmpty else { return }
        record("\(todos.count)개 추가")
        update { items in items.append(contentsOf: todos) }
        if todos.count == 1, let due = todos[0].due {
            show("추가했어요 · \(DueText.day(due, now: Date()))", emoji: "📋", undoable: true)
        } else {
            show("\(todos.count)개 추가했어요", emoji: "📋", undoable: true)
        }
    }

    // MARK: 편집

    func toggle(_ id: UUID) {
        guard let i = index(of: id) else { return }
        record("‘\(Self.short(items[i].title))’ \(items[i].done ? "완료 취소" : "완료")")
        let item = items[i]
        if !item.done, item.repeatRule != nil, let due = item.due, var next = item.nextOccurrence(after: item.repeatAnchor ?? due) {
            // 반복하는 일은 이번 회차를 완료 기록으로 남기고 다음 날짜로 넘긴다(이번만 미뤘으면 원래 회차 기준).
            while next.dayStart <= max(Date(), due).dayStart { next = item.nextOccurrence(after: next) ?? next.adding(days: 1) }
            var log = item
            log.id = UUID()
            log.done = true
            log.doneAt = Date()
            log.repeatRule = nil
            log.subtasks = []
            update { items in
                items[i].due = next
                items[i].repeatAnchor = nil
                items[i].subtasks = items[i].subtasks.map { sub in Subtask(id: sub.id, title: sub.title) }
                items.append(log)
            }
            count(+1, on: Date())
            show("다음은 \(DueText.day(next, now: Date()))", emoji: "🔁", undoable: true)
        } else {
            update { items in
                items[i].done.toggle()
                items[i].doneAt = items[i].done ? Date() : nil
            }
            count(item.done ? -1 : 1, on: item.doneAt ?? Date())
            // 완료한 일은 목록에서 내려가니 무엇을 끝냈는지 띠로 남긴다(잘못 눌렀으면 바로 되돌리게)
            if !item.done { show("‘\(Self.short(item.title))’ 끝냈어요", emoji: "✅", undoable: true) }
        }
    }

    /// 제목을 고칠 때도 날짜·시간·우선순위·태그를 알아듣는다. 시간만 적으면 날짜는 그대로 둔다.
    func rename(_ id: UUID, to text: String) {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return remove(id) }
        guard let i = index(of: id), items[i].title != raw else { return }
        let parsed = TodoParser.parse(raw)
        edit(id, what: "제목 고치기") { todo in
            todo.title = parsed.title
            if parsed.explicitDate, let day = parsed.due {
                todo.due = parsed.hasTime ? day : Self.moved(todo, to: day)
                if parsed.hasTime { todo.hasTime = true; todo.minutes = parsed.minutes }
            } else if parsed.hasTime, let time = parsed.due {
                let t = cal.dateComponents([.hour, .minute], from: time)
                todo.due = cal.date(bySettingHour: t.hour ?? 9, minute: t.minute ?? 0, second: 0, of: (todo.due ?? time).dayStart)
                todo.hasTime = true
                todo.minutes = parsed.minutes
            }
            if parsed.repeatRule != nil {
                todo.repeatRule = parsed.repeatRule
                todo.repeatDays = parsed.repeatDays
                todo.repeatEvery = parsed.repeatEvery
                // 날짜 없는 일에 반복을 붙이면 오늘부터(날짜가 없으면 완료해도 다음 회차로 못 넘어간다)
                if todo.due == nil { todo.due = parsed.due ?? Date().dayStart }
            }
            if parsed.priority != .none { todo.priority = parsed.priority }
            for tag in parsed.tags where !todo.tags.contains(tag) { todo.tags.append(tag) }
            if !parsed.note.isEmpty { todo.note = [todo.note, parsed.note].filter { !$0.isEmpty }.joined(separator: "\n") }
        }
    }

    func setPriority(_ id: UUID, _ priority: Priority) {
        edit(id, what: "우선순위") { todo in todo.priority = priority }
    }

    func remove(_ id: UUID) {
        guard let todo = items.first(where: { $0.id == id }) else { return }
        record("‘\(Self.short(todo.title))’ 삭제")
        update { items in items.removeAll { $0.id == id } }
        throwAway([todo], reason: .deleted)
        show("‘\(Self.short(todo.title))’ 지웠어요 · 30일 보관", emoji: "🗑️", undoable: true)
    }

    /// ids를 주면 그것만(태그·검색·날짜 필터로 보이는 완료만) 지운다.
    func clearFinished(ids: Set<UUID>? = nil) {
        let done = items.filter { $0.done && (ids?.contains($0.id) ?? true) }
        guard !done.isEmpty else { return }
        record("완료한 일 \(done.count)개 지우기")
        let gone = Set(done.map(\.id))
        update { items in items.removeAll { gone.contains($0.id) } }
        throwAway(done, reason: .cleared)
        show("완료한 일 \(done.count)개를 지웠어요", emoji: "🧹", undoable: true)
    }

    /// 어제까지 끝낸 일은 정리한다. 지워지는 게 아니라 '최근 삭제'로 간다.
    func purgeFinished(before day: Date) {
        let old = items.filter { $0.done && ($0.doneAt ?? .distantPast) < day }
        guard !old.isEmpty else { return }
        update { items in items.removeAll { $0.done && ($0.doneAt ?? .distantPast) < day } }
        throwAway(old, reason: .autoCleared)
    }

    // MARK: 최근 삭제

    /// 복원하면 목록 끝에 다시 넣는다. 끝낸 일은 끝낸 채로(완료 칸으로) 되살린다.
    /// 다음 날 자동 정리에 바로 다시 걸리지 않게 끝낸 시각은 지금으로.
    func restore(_ entry: TrashedTodo) {
        guard !items.contains(where: { $0.id == entry.id }) else {
            dropFromTrash([entry.id])
            return
        }
        var todo = entry.todo
        if todo.done { todo.doneAt = Date() }
        record("‘\(Self.short(todo.title))’ 복원", restored: [todo.id])
        update { items in items.append(todo) }
        dropFromTrash([entry.id])
        show(todo.done ? "‘\(Self.short(todo.title))’ 복원 · 완료 칸에 있어요" : "‘\(Self.short(todo.title))’ 복원했어요", emoji: "♻️", undoable: true)
    }

    func emptyTrash() {
        trash = []
        saveTrash()
    }

    private func throwAway(_ todos: [Todo], reason: TrashedTodo.Reason) {
        let ids = Set(todos.map(\.id))
        let now = Date()
        trash = trash.filter { !ids.contains($0.id) } + todos.map { TrashedTodo(todo: $0, removedAt: now, reason: reason) }
        saveTrash()
    }

    private func dropFromTrash(_ ids: Set<UUID>) {
        trash.removeAll { ids.contains($0.id) }
        saveTrash()
    }

    private func saveTrash() {
        let oldest = Date().adding(days: -Self.trashDays)
        trash = trash.filter { $0.removedAt >= oldest }.sorted { $0.removedAt > $1.removedAt }
        write(trash, to: trashURL)
    }

    private static func short(_ title: String) -> String {
        title.count > 14 ? String(title.prefix(13)) + "…" : title
    }

    /// what: 되돌리기 기록에 남길 말("날짜 바꾸기"). 비우면 "고치기".
    func edit(_ id: UUID, undoable: Bool = true, what: String = "고치기", _ change: (inout Todo) -> Void) {
        guard let i = index(of: id) else { return }
        if undoable { record("‘\(Self.short(items[i].title))’ \(what)") }
        update { items in change(&items[i]) }
    }

    /// 시간은 그대로 두고 날짜만 바꾼다. nil이면 날짜·시간·반복을 모두 뺀다.
    /// oneOff(미루기·끌어다 놓기): 반복하는 일이면 원래 회차를 기억해 다음 회차가 밀리지 않게 한다.
    /// 달력에서 직접 고른 날짜는 반복 자체를 옮기는 것으로 본다.
    func setDay(_ id: UUID, _ day: Date?, oneOff: Bool = false) {
        edit(id, what: day == nil ? "날짜 빼기" : "날짜 바꾸기") { todo in
            guard let day else {
                todo.due = nil
                todo.hasTime = false
                todo.minutes = nil
                todo.repeatRule = nil
                todo.repeatAnchor = nil
                return
            }
            if oneOff && todo.repeatRule != nil {
                if todo.repeatAnchor == nil { todo.repeatAnchor = todo.due }
            } else {
                todo.repeatAnchor = nil
            }
            todo.due = Self.moved(todo, to: day)
        }
    }

    func setTime(_ id: UUID, _ time: Date?) {
        edit(id) { todo in
            guard let time else {
                todo.hasTime = false
                todo.minutes = nil
                todo.due = todo.due?.dayStart
                return
            }
            let t = cal.dateComponents([.hour, .minute], from: time)
            todo.due = cal.date(bySettingHour: t.hour ?? 9, minute: t.minute ?? 0, second: 0, of: (todo.due ?? Date()).dayStart)
            todo.hasTime = true
        }
    }

    func setRepeat(_ id: UUID, _ rule: RepeatRule?, every: Int? = nil) {
        edit(id) { todo in
            todo.repeatRule = rule
            todo.repeatEvery = rule == .interval ? (every ?? 2) : nil
            if rule != .custom { todo.repeatDays = [] }
            if rule != nil && todo.due == nil { todo.due = Date().dayStart }
        }
    }

    /// 내일로 미루기. 이미 미래 날짜면 그다음 날로.
    func snooze(_ id: UUID) {
        guard let todo = items.first(where: { $0.id == id }) else { return }
        let target = max(todo.dueDay ?? .distantPast, Date().dayStart).adding(days: 1)
        setDay(id, target, oneOff: true)
        show("미뤘어요 · \(DueText.day(target, now: Date()))", emoji: "💤", undoable: true)
    }

    /// 달력에 끌어다 놓았을 때
    func move(_ id: UUID, to day: Date) {
        guard let todo = items.first(where: { $0.id == id }), todo.dueDay != day.dayStart else { return }
        setDay(id, day, oneOff: true)
        show("옮겼어요 · \(DueText.short(day, now: Date()))", emoji: "📅", undoable: true)
    }

    func postpone(_ id: UUID, to day: Date) {
        setDay(id, day, oneOff: true)
        show("미뤘어요 · \(DueText.day(day, now: Date()))", emoji: "💤", undoable: true)
    }

    /// 지난 일을 오늘로. 시간은 그대로 두고, 반복하는 일은 오늘 이후 다음 회차로 넘긴다
    /// (그냥 오늘로 옮기면 "매월 25일"이 27일 반복이 된다).
    /// automatic(아침 자동 옮기기)일 땐 이미 지난 "23:59 마감" 같은 시간 있는 일은 두고 날짜만 있는 일만 옮긴다.
    func moveOverdueToToday(automatic: Bool = false, only visible: Set<UUID>? = nil) {
        let today = Date().dayStart
        let ids = Set(pending.filter {
            ($0.dueDay ?? .distantFuture) < today && !(automatic && $0.hasTime && $0.repeatRule == nil)
                && (visible?.contains($0.id) ?? true)
        }.map(\.id))
        guard !ids.isEmpty else { return }
        record("지난 일 \(ids.count)개 오늘로")
        update { items in
            for i in items.indices where ids.contains(items[i].id) {
                if items[i].repeatRule != nil, let due = items[i].due {
                    var next = items[i].repeatAnchor ?? due
                    while next.dayStart < today { next = items[i].nextOccurrence(after: next) ?? next.adding(days: 1) }
                    items[i].due = next
                    items[i].repeatAnchor = nil
                } else {
                    items[i].due = Self.moved(items[i], to: today)
                }
            }
        }
        show("\(ids.count)개를 오늘로 옮겼어요", emoji: "☀️", undoable: true)
    }

    /// 반복하는 일의 이번 회차만 건너뛴다(완료 기록 없이 다음 날짜로).
    func skipOccurrence(_ id: UUID) {
        guard let todo = items.first(where: { $0.id == id }), todo.repeatRule != nil,
              let due = todo.due, var next = todo.nextOccurrence(after: todo.repeatAnchor ?? due) else { return }
        while next.dayStart < Date().dayStart || next.dayStart <= due.dayStart {
            next = todo.nextOccurrence(after: next) ?? next.adding(days: 1)
        }
        record("‘\(Self.short(todo.title))’ 이번만 건너뛰기")
        edit(id, undoable: false) { item in
            item.due = next
            item.repeatAnchor = nil
        }
        show("이번만 건너뛰었어요 · 다음은 \(DueText.short(next, now: Date()))", emoji: "⏭️", undoable: true)
    }

    /// 바로 아래에 같은 일을 하나 더 만든다.
    func duplicate(_ id: UUID) {
        guard let i = index(of: id) else { return }
        var copy = items[i]
        copy.id = UUID()
        copy.done = false
        copy.doneAt = nil
        copy.linkedEventID = nil
        copy.subtasks = copy.subtasks.map { Subtask(title: $0.title) }
        record("‘\(Self.short(copy.title))’ 복제")
        update { items in items.insert(copy, at: i + 1) }
        show("복제했어요", emoji: "📄", undoable: true)
    }

    // MARK: 템플릿

    func saveAsTemplate(_ id: UUID) {
        guard let todo = items.first(where: { $0.id == id }) else { return }
        let template = TodoTemplate(
            title: todo.title, subtasks: todo.subtasks.map(\.title),
            tags: todo.tags, priority: todo.priority, note: todo.note
        )
        templates.removeAll { $0.title == template.title }
        templates.append(template)
        write(templates, to: templatesURL)
        show("템플릿으로 저장했어요 · \(Self.short(todo.title))", emoji: "🧩")
    }

    func removeTemplate(_ id: UUID) {
        templates.removeAll { $0.id == id }
        write(templates, to: templatesURL)
    }

    /// 템플릿으로 할 일을 만든다. 고른 날이 있으면 그날로.
    @discardableResult
    func add(template: TodoTemplate, on day: Date?) -> UUID {
        var todo = Todo(title: template.title)
        todo.subtasks = template.subtasks.map { Subtask(title: $0) }
        todo.tags = template.tags
        todo.priority = template.priority
        todo.note = template.note
        todo.due = day?.dayStart
        record("템플릿 ‘\(Self.short(template.title))’ 추가")
        update { items in items.append(todo) }
        show("템플릿으로 만들었어요", emoji: "🧩", undoable: true)
        return todo.id
    }

    // MARK: 하위 할 일

    /// 하위 할 일을 따로 떼어 같은 날짜의 할 일로 만든다.
    func promoteSubtask(_ id: UUID, _ subID: UUID) {
        guard let i = index(of: id), let sub = items[i].subtasks.first(where: { $0.id == subID }) else { return }
        let parent = items[i]
        var todo = Todo(title: sub.title)
        todo.due = parent.due
        todo.hasTime = parent.hasTime
        todo.tags = parent.tags
        record("‘\(Self.short(sub.title))’ 할 일로 꺼내기")
        update { items in
            items[i].subtasks.removeAll { $0.id == subID }
            items.insert(todo, at: i + 1)
        }
        show("할 일로 꺼냈어요", emoji: "📤", undoable: true)
    }

    func addSubtask(_ id: UUID, _ text: String) {
        let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        edit(id) { todo in todo.subtasks.append(Subtask(title: title)) }
    }

    func toggleSubtask(_ id: UUID, _ subID: UUID) {
        edit(id) { todo in
            if let k = todo.subtasks.firstIndex(where: { sub in sub.id == subID }) { todo.subtasks[k].done.toggle() }
        }
    }

    func removeSubtask(_ id: UUID, _ subID: UUID) {
        edit(id) { todo in todo.subtasks.removeAll { sub in sub.id == subID } }
    }

    /// 보이는 순서대로 다시 끼워 넣는다. 다른 묶음의 자리는 건드리지 않는다.
    func reorder(_ visible: [UUID], from source: IndexSet, to destination: Int) {
        var ids = visible
        ids.move(fromOffsets: source, toOffset: destination)
        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let slots = items.indices.filter { visible.contains(items[$0].id) }
        record("순서 바꾸기")
        update { items in
            for (slot, id) in zip(slots, ids) {
                if let todo = byID[id] { items[slot] = todo }
            }
        }
    }

    func undo() { undo(steps: 1) }

    /// 되돌린 것을 다시 하기(⌘⇧Z). 앱을 다시 켜면 비운다. 새로 무언가 하면 비운다.
    @Published private(set) var redoStack: [UndoStep] = []

    func redo() {
        guard let step = redoStack.popLast() else {
            show("다시 할 일이 없어요", emoji: "↪️")
            return
        }
        let keep = redoStack
        record(step.label)
        redoStack = keep
        lastRecord = nil
        let current = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let targetIDs = Set(step.items.map(\.id))
        let restored = step.items.map { old -> Todo in
            var todo = old
            if let now = current[old.id] { todo.note = now.note }
            return todo
        }
        let leaving = items.filter { !targetIDs.contains($0.id) && !$0.done }
        update { items in items = restored }
        if let counts = step.completions {
            completions = counts
            UserDefaults.standard.set(completions, forKey: "completions")
        }
        dropFromTrash(targetIDs.intersection(trash.map(\.id)))
        if !leaving.isEmpty { throwAway(leaving, reason: .deleted) }
        show("다시 했어요 · \(step.label)", emoji: "↪️")
    }

    /// 되돌리기 기록에서 고른 지점까지 한 번에 되돌린다.
    func undo(steps: Int) {
        guard steps >= 1, steps <= history.count else { return }
        lastRecord = nil
        let target = history[history.count - steps]
        let undone = history.suffix(steps)
        let label = history.last?.label ?? ""
        redoStack.append(UndoStep(label: steps == 1 ? label : "\(steps)단계", items: items, completions: completions))
        history.removeLast(steps)
        saveHistory()
        let current = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let targetIDs = Set(target.items.map(\.id))
        // 메모는 되돌리기 기록을 남기지 않고 고치므로, 되돌려도 지금 적힌 메모를 지킨다.
        let restored = target.items.map { old -> Todo in
            var todo = old
            if let now = current[old.id] { todo.note = now.note }
            return todo
        }
        // 되돌리면서 목록에서 빠지는 일 중 휴지통에서 되살렸던 일, 메모·하위 할 일을 붙여 둔 일만 휴지통으로.
        // 방금 추가한 일·반복 완료 기록까지 넣으면 휴지통이 지운 적 없는 것으로 차고, 복원하면 같은 일이 둘이 된다.
        let restoredIDs = Set(undone.flatMap { $0.restored ?? [] })
        let leaving = items.filter {
            !targetIDs.contains($0.id) && (restoredIDs.contains($0.id) || (!$0.done && (!$0.note.isEmpty || !$0.subtasks.isEmpty)))
        }
        update { items in items = restored }
        if let counts = target.completions {
            completions = counts
            UserDefaults.standard.set(completions, forKey: "completions")
        }
        // 되돌려서 다시 목록에 생긴 일은 '최근 삭제'에서 뺀다.
        dropFromTrash(targetIDs.intersection(trash.map(\.id)))
        if !leaving.isEmpty { throwAway(leaving, reason: .undone) }
        show(steps == 1 ? "되돌렸어요 · \(label)" : "\(steps)단계 되돌렸어요 · \(target.label) 전으로", emoji: "↩️")
    }

    /// 메뉴에 보여 줄 최근 기록(최근 것부터)
    var recentHistory: [String] { history.suffix(8).reversed().map(\.label) }

    // MARK: 복사

    func todayText(now: Date) -> String {
        var lines = ["\(DueText.fullDay(now)) 할 일"]
        for todo in ordered(dueByToday(now: now)) {
            lines.append("☐ \(todo.title)\(timeSuffix(todo))")
        }
        for todo in finished where todo.doneAt.map({ cal.isDate($0, inSameDayAs: now) }) ?? false {
            lines.append("☑ \(todo.title)")
        }
        return lines.joined(separator: "\n")
    }

    /// 오늘부터 7일, 날짜별로
    func weekText(now: Date) -> String {
        var lines = ["이번 주 일정"]
        let today = now.dayStart
        let overdue = ordered(pending.filter { ($0.dueDay ?? .distantFuture) < today })
        if !overdue.isEmpty {
            lines.append("\n지난 일")
            lines += overdue.map { "☐ \($0.title)" }
        }
        for offset in 0..<7 {
            let day = today.adding(days: offset)
            let todos = ordered(pending.filter { $0.dueDay == day })
            guard !todos.isEmpty else { continue }
            lines.append("\n\(DueText.day(day, now: now)) · \(day.formatted(.dateTime.month().day().weekday(.abbreviated).locale(DueText.ko)))")
            lines += todos.map { "☐ \($0.title)\(timeSuffix($0))" }
        }
        return lines.joined(separator: "\n")
    }

    /// 다시 붙여넣으면 그대로 읽히는 "- [ ] 제목 10/13 23:59 #태그 !1" 형식
    func markdown(now: Date) -> String {
        func line(_ todo: Todo, withDate: Bool) -> [String] {
            var parts = ["- [\(todo.done ? "x" : " ")]", todo.title]
            if withDate, let due = todo.due {
                let c = cal.dateComponents([.month, .day], from: due)
                parts.append("\(c.month ?? 0)/\(c.day ?? 0)")
            }
            if todo.hasTime, let due = todo.due {
                func hm(_ d: Date) -> String {
                    let c = cal.dateComponents([.hour, .minute], from: d)
                    return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
                }
                // "19:00-21:00"처럼 범위로 써야 다시 붙여넣을 때 길이도 살아난다.
                parts.append(todo.minutes.map { hm(due) + "-" + hm(due.addingTimeInterval(Double($0 * 60))) } ?? hm(due))
            }
            parts += todo.tags.map { "#\($0)" }
            if todo.priority != .none { parts.append("!\(4 - todo.priority.rawValue)") }
            if let rule = todo.repeatLabel { parts.append(rule) }
            var lines = [parts.joined(separator: " ")]
            lines += todo.subtasks.map { "  - [\($0.done ? "x" : " ")] \($0.title)" }
            if !todo.note.isEmpty { lines += todo.note.components(separatedBy: .newlines).map { "  > \($0)" } }
            return lines
        }
        var out = ["# 할 일 · \(DueText.fullDay(now))", ""]
        let today = now.dayStart
        let pending = ordered(self.pending)
        let overdue = pending.filter { ($0.dueDay ?? .distantFuture) < today }
        if !overdue.isEmpty {
            out += ["## 지난 일"] + overdue.flatMap { line($0, withDate: true) } + [""]
        }
        let days = Set(pending.compactMap(\.dueDay).filter { $0 >= today }).sorted()
        for day in days {
            out.append("## \(DueText.short(day, now: now)) · \(DueText.fullDay(day))")
            out += pending.filter { $0.dueDay == day }.flatMap { line($0, withDate: true) }
            out.append("")
        }
        let someday = pending.filter { $0.due == nil }
        if !someday.isEmpty {
            out += ["## 날짜 없음"] + someday.flatMap { line($0, withDate: false) } + [""]
        }
        let doneToday = finished.filter { $0.doneAt.map { cal.isDate($0, inSameDayAs: now) } ?? false }
        if !doneToday.isEmpty {
            out += ["## 오늘 끝낸 일"] + doneToday.flatMap { line($0, withDate: true) }
        }
        return out.joined(separator: "\n")
    }

    /// 다운로드 폴더에 .md로 저장하고 Finder에서 보여 준다.
    func exportMarkdown() {
        let folder = Sandbox.active ? fileURL.deletingLastPathComponent()
            : FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        var url = folder.appendingPathComponent("할일-\(dayKey(Date())).md")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("할일-\(dayKey(Date()))-\(n).md")
            n += 1
        }
        do {
            try markdown(now: Date()).write(to: url, atomically: true, encoding: .utf8)
            if Sandbox.active { Sandbox.note("Finder에서 보여 주기: \(url.lastPathComponent)") } else { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            show("다운로드 폴더에 저장했어요 · \(url.lastPathComponent)", emoji: "📝")
        } catch {
            show("저장하지 못했어요", emoji: "⚠️")
        }
    }

    func copyToday() {
        copyToPasteboard(todayText(now: Date()))
        show("오늘 할 일을 복사했어요", emoji: "📋")
    }

    func copyWeek() {
        copyToPasteboard(weekText(now: Date()))
        show("이번 주 일정을 복사했어요", emoji: "🗓️")
    }

    // MARK: 내부

    func show(_ message: String, emoji: String, undoable: Bool = false) {
        let toast = Toast(emoji: emoji, message: message, undoable: undoable, historyCount: history.count)
        withAnimation(.snappy(duration: 0.2)) { self.toast = toast }
        Task { @MainActor [weak self] in
            // 되돌릴 수 있는 띠는 누를 시간을 넉넉히
            try? await Task.sleep(for: .seconds(undoable ? 7 : 4))
            while let self, self.toastHovering, self.toast == toast {
                try? await Task.sleep(for: .seconds(1))
            }
            guard let self, self.toast == toast else { return }
            withAnimation(.snappy(duration: 0.2)) { self.toast = nil }
        }
    }

    func dismissToast() {
        withAnimation(.snappy(duration: 0.2)) { toast = nil }
    }

    private func timeSuffix(_ todo: Todo) -> String {
        guard todo.hasTime, let due = todo.due else { return "" }
        return " (\(DueText.time(due, minutes: todo.minutes)))"
    }

    private static func moved(_ todo: Todo, to day: Date) -> Date {
        guard todo.hasTime, let due = todo.due else { return day.dayStart }
        let t = cal.dateComponents([.hour, .minute], from: due)
        return cal.date(bySettingHour: t.hour ?? 9, minute: t.minute ?? 0, second: 0, of: day.dayStart) ?? day.dayStart
    }

    private func count(_ delta: Int, on date: Date) {
        let key = dayKey(date)
        completions[key] = max(0, (completions[key] ?? 0) + delta)
        let oldest = dayKey(Date().adding(days: -90))
        completions = completions.filter { $0.key >= oldest && $0.value > 0 }
        UserDefaults.standard.set(completions, forKey: "completions")
    }

    private func index(of id: UUID) -> Int? { items.firstIndex { $0.id == id } }

    private var lastRecord: (label: String, at: Date)?

    private func record(_ label: String = "변경", restored: [UUID]? = nil) {
        redoStack.removeAll()
        // 같은 일을 1.5초 안에 잇달아 하면 첫 단계 하나로 묶는다(되돌리면 묶음 전으로).
        if let last = lastRecord, last.label == label, Date().timeIntervalSince(last.at) < 1.5, !history.isEmpty, restored == nil {
            lastRecord = (label, Date())
            return
        }
        lastRecord = (label, Date())
        history.append(UndoStep(label: label, items: items, completions: completions, restored: restored))
        if history.count > 30 { history.removeFirst() }
        saveHistory()
    }

    /// 되돌리기 기록은 30개 목록 통째라 무거워서, 잇단 변경은 0.8초 모아 한 번 쓴다.
    private var historySave: Task<Void, Never>?
    private func saveHistory() {
        historySave?.cancel()
        historySave = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard let self, !Task.isCancelled else { return }
            self.write(self.history, to: self.historyURL, pretty: false)
        }
    }

    private func update(_ change: (inout [Todo]) -> Void) {
        change(&items)
        write(items, to: fileURL)
    }

    private func write<T: Encodable>(_ value: T, to url: URL, pretty: Bool = true) {
        guard writable else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = pretty ? [.prettyPrinted] : []
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(value) {
            try? data.write(to: url, options: .atomic)
            if url == fileURL { lastSeen = Self.modified(url) }
        }
    }
}

// MARK: - 시계

/// 30초마다 now를, 날짜가 바뀌면 today를 새로 알린다.
@MainActor
final class Clock: ObservableObject {
    @Published private(set) var now = Date()
    @Published private(set) var today = Date().dayStart
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []

    init() {
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        observers.append(NotificationCenter.default.addObserver(
            forName: .NSCalendarDayChanged, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        })
    }

    func tick() {
        now = Date()
        if now.dayStart != today { today = now.dayStart }
    }
}

// MARK: - 앱 상태·설정

enum PinMode: String {
    case auto      // 평소엔 다른 창보다 위, 전체 화면 앱을 쓰면 뒤로
    case floating  // 늘 다른 창보다 위(전체 화면 위에도)
    case desktop   // 창들 뒤, 바탕화면 아이콘 위

    var caption: String {
        switch self {
        case .auto: "평소엔 다른 창 위에 있고, 전체 화면 앱을 쓰는 동안엔 뒤로 비켜요."
        case .floating: "전체 화면 앱 위에도 늘 떠 있어요."
        case .desktop: "창들 뒤에 있어요. ⌃⌥D로 잠깐 꺼내 볼 수 있어요."
        }
    }
}

private enum Pref {
    /// 예전부터 쓰던 사람인지(처음 켤 때 로그인 항목 설정을 마쳤으면). 새로 받은 사람은 캘린더 권한을
    /// 처음부터 묻지 않도록 캘린더 보기·등록을 꺼 둔 채 시작한다(설정에서 켠다). 쓰던 사람은 그대로.
    static let existingUser: Bool = {
        let defaults = UserDefaults.standard
        let existing = defaults.object(forKey: "didSetUpLoginItem") != nil
        if !existing {
            for key in ["showCalendar", "calendarSync"] where defaults.object(forKey: key) == nil {
                defaults.set(false, forKey: key)
            }
        }
        return existing
    }()

    static func bool(_ key: String, _ fallback: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? fallback
    }

    static func int(_ key: String, _ fallback: Int) -> Int {
        UserDefaults.standard.object(forKey: key) as? Int ?? fallback
    }

    static func set(_ value: Any, _ key: String) {
        UserDefaults.standard.set(value, forKey: key)
    }
}

/// 쉴 때(마우스가 없고 입력하지 않을 때) 위젯 불투명도 단계
struct OpacityLevel: Hashable {
    let value: Double
    var label: String { "\(Int((value * 100).rounded()))%" }
    static let all = [1.0, 0.85, 0.7, 0.5].map(OpacityLevel.init)
}

/// 위젯 크기. 고르면 창 크기가 바뀌고, 배치는 창 크기를 보고 정한다(손으로 늘려도 같다).
enum SizePreset: String, CaseIterable {
    case small, tall, wide, large

    var label: String {
        switch self {
        case .small: "작게"
        case .tall: "세로"
        case .wide: "가로"
        case .large: "크게"
        }
    }

    var size: NSSize {
        switch self {
        case .small: NSSize(width: 240, height: 250)
        case .tall: NSSize(width: 330, height: 700)
        case .wide: NSSize(width: 680, height: 460)
        case .large: NSSize(width: 760, height: 760)
        }
    }

    /// ⌘1 … ⌘4
    var shortcut: String {
        switch self {
        case .small: "⌘1"
        case .tall: "⌘2"
        case .wide: "⌘3"
        case .large: "⌘4"
        }
    }
}

/// 창 크기에 따른 배치
enum WidgetLayout {
    case small, tall, wide

    /// 세로 배치는 머리·카드·달력·입력칸만 해도 380pt라, 그보다 낮으면 목록 없는 화면이 된다 → 요약만.
    static func of(_ size: CGSize) -> WidgetLayout {
        if size.height < 380 { return .small }
        if size.width >= 560 { return .wide }
        return .tall
    }
}

enum ViewMode: String, CaseIterable {
    case date, priority, timeline

    var emoji: String {
        switch self {
        case .date: "🗓️"
        case .priority: "🚩"
        case .timeline: "⏰"
        }
    }

    var label: String {
        switch self {
        case .date: "날짜별"
        case .priority: "우선순위별"
        case .timeline: "시간표"
        }
    }

    var symbol: String {
        switch self {
        case .date: "list.bullet"
        case .priority: "flag"
        case .timeline: "clock"
        }
    }
}

/// 시간표 한 칸: 시간 있는 할 일 또는 캘린더 일정
enum TimelineEntry: Identifiable {
    case todo(Todo)
    case event(CalEvent)

    var id: String {
        switch self {
        case .todo(let t): "todo-\(t.id)"
        case .event(let e): "event-\(e.id)"
        }
    }

    var start: Date {
        switch self {
        case .todo(let t): t.due ?? .distantFuture
        case .event(let e): e.start
        }
    }

    var end: Date {
        switch self {
        case .todo(let t): (t.due ?? .distantFuture).addingTimeInterval(Double((t.minutes ?? 0) * 60))
        case .event(let e): e.end
        }
    }
}

struct TodoSection: Identifiable {
    let id: String
    let emoji: String
    let title: String
    var tint: Color?
    var todos: [Todo]
    var events: [CalEvent] = []
    var showsHeader = true
    var showsDates = true
}

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()
    let store = TodoStore()
    let clock = Clock()

    // 화면 상태
    @Published var selectedDay: Date?
    @Published var expandedID: UUID?
    @Published var cursorID: UUID?
    @Published var searching = false
    @Published var query = ""
    @Published var tagFilter: String?
    @Published var clipSuggestion: [ParsedTodo] = []
    /// '제목 수정'을 눌러 펼친 항목. 제목 칸에 바로 커서를 둔다.
    @Published var titleFocusID: UUID?
    /// 목록 대신 '최근 삭제한 항목'을 보여 준다.
    @Published var showTrash = false
    /// 목록 대신 '기록'(완료 통계)을 보여 준다.
    @Published var showStats = false

    // 설정
    @Published var pinMode = PinMode(rawValue: UserDefaults.standard.string(forKey: "pinMode") ?? "") ?? .auto {
        didSet {
            Pref.set(pinMode.rawValue, "pinMode")
            PanelController.shared.applyLevel()
        }
    }

    @Published var theme = ThemeKind(rawValue: UserDefaults.standard.string(forKey: "theme") ?? "") ?? .toss {
        didSet { Pref.set(theme.rawValue, "theme") }
    }

    /// 예전 '한 줄로 접기'. 지금은 '작게 숨기'가 대신해서 늘 펼친 채로 시작한다(예전에 접어 둔 사람도).
    @Published var compact = false {
        didSet {
            Pref.set(compact, "compact")
            PanelController.shared.applyCompact()
        }
    }

    @Published var showWeek = Pref.bool("showWeek", true) {
        didSet { Pref.set(showWeek, "showWeek") }
    }

    @Published var showSummary = Pref.bool("showSummary", true) {
        didSet { Pref.set(showSummary, "showSummary") }
    }

    @Published var textScale = TextScale(rawValue: UserDefaults.standard.string(forKey: "textScale") ?? "") ?? .normal {
        didSet {
            Pref.set(textScale.rawValue, "textScale")
            Typo.scale = textScale.factor
        }
    }

    @Published var monthView = Pref.bool("monthView", false) {
        didSet { Pref.set(monthView, "monthView") }
    }

    /// 2단(가로·크게) 배치의 월간 달력
    @Published var monthViewWide = Pref.bool("monthViewWide", false) {
        didSet { Pref.set(monthViewWide, "monthViewWide") }
    }

    /// '작게'에서 적거나 보려고 잠깐 세로로 펼쳤는지. 다른 곳을 누르면 다시 작게.
    var returnToSmall = false

    /// 입력칸에 적던 글. 크기를 바꿔 입력칸이 새로 그려져도 남게.
    var draft = ""

    /// 마지막으로 고른 크기(손으로 바꾸면 그 크기가 남는다)
    @Published var sizePreset = SizePreset(rawValue: UserDefaults.standard.string(forKey: "sizePreset") ?? "") ?? .tall {
        didSet {
            // 직접 고른 크기는 '작게로 돌아가기'보다 먼저다
            returnToSmall = false
            Pref.set(sizePreset.rawValue, "sizePreset")
            // 크게는 왼쪽 칸이 넉넉하니 2단의 달력만 월간으로(세로로 돌아오면 원래 보던 대로)
            if sizePreset == .large { monthViewWide = true }
            if sizePreset == .wide { monthViewWide = false }
            PanelController.shared.apply(sizePreset)
        }
    }

    /// 날짜별 · 우선순위별 · 시간표
    @Published var viewMode = ViewMode(rawValue: UserDefaults.standard.string(forKey: "viewMode") ?? "")
        ?? (Pref.bool("groupByPriority", false) ? .priority : .date) {
        didSet { Pref.set(viewMode.rawValue, "viewMode") }
    }

    /// 요약 카드에 D-day로 고정한 할 일
    @Published var pinnedID = UUID(uuidString: UserDefaults.standard.string(forKey: "pinnedID") ?? "") {
        didSet { Pref.set(pinnedID?.uuidString ?? "", "pinnedID") }
    }

    /// 지난 일을 아침마다 오늘로 옮긴다.
    /// 새벽(0~5시)에 쓴 "내일"은 자고 일어난 오늘로
    @Published var nightOwl = Pref.bool("nightOwl", true) {
        didSet {
            Pref.set(nightOwl, "nightOwl")
            TodoParser.nightOwl = nightOwl
        }
    }

    @Published var rollOverdue = Pref.bool("rollOverdue", false) {
        didSet {
            Pref.set(rollOverdue, "rollOverdue")
            if rollOverdue { store.moveOverdueToToday(automatic: true) }
        }
    }

    @Published var showFinished = Pref.bool("showFinished", true) {
        didSet { Pref.set(showFinished, "showFinished") }
    }

    @Published var showCalendar = Pref.bool("showCalendar", Pref.existingUser) {
        didSet {
            Pref.set(showCalendar, "showCalendar")
            CalendarFeed.shared.update()
        }
    }

    /// 날짜 있는 할 일을 캘린더 앱의 '할 일' 캘린더에 등록
    @Published var calendarSync = Pref.bool("calendarSync", Pref.existingUser) {
        didSet {
            Pref.set(calendarSync, "calendarSync")
            CalendarFeed.shared.update()
            if calendarSync {
                CalendarSync.shared.sync()
            } else {
                // 끄면 등록해 둔 일정을 거둔다(그대로 두면 끝낸 일도 캘린더에 계속 남는다).
                let removed = CalendarSync.shared.removeAll()
                if removed > 0 { store.show("캘린더에 등록한 일정 \(removed)개를 거뒀어요", emoji: "📅") }
            }
        }
    }

    /// 복사한 글에서 날짜가 있는 줄을 찾아 제안
    @Published var clipboardFind = Pref.bool("clipboardFind", true) {
        didSet {
            Pref.set(clipboardFind, "clipboardFind")
            if !clipboardFind { clipSuggestion = [] }
        }
    }

    /// 찾으면 묻지 않고 바로 등록
    @Published var clipboardAuto = Pref.bool("clipboardAuto", false) {
        didSet { Pref.set(clipboardAuto, "clipboardAuto") }
    }

    @Published var fadeWhenIdle = Pref.bool("fadeWhenIdle", false) {
        didSet {
            Pref.set(fadeWhenIdle, "fadeWhenIdle")
            PanelController.shared.updateFade()
        }
    }

    /// 쓰지 않을 때의 불투명도(0.3…1). 마우스를 올리거나 입력하는 동안은 늘 또렷하게.
    @Published var idleOpacity = UserDefaults.standard.object(forKey: "idleOpacity") as? Double ?? 1 {
        didSet {
            Pref.set(idleOpacity, "idleOpacity")
            PanelController.shared.updateFade()
        }
    }

    /// 마우스가 떠나고 몇 초 뒤에 숨을지
    @Published var collapseDelay = UserDefaults.standard.object(forKey: "collapseDelay") as? Double ?? 10 {
        didSet {
            Pref.set(collapseDelay, "collapseDelay")
            PanelController.shared.scheduleAutoCollapse()
        }
    }

    /// 숨은 카드에서 방금 끝낸 일(잠깐 '되돌리기'를 띄운다)
    @Published var tuckedUndo: String? {
        didSet { PanelController.shared.refreshTucked() }
    }

    /// 작은 네모로 숨어 있는지. 누르면 원래 크기로.
    @Published var tucked = Pref.bool("tucked", false) {
        didSet { Pref.set(tucked, "tucked") }
    }

    /// 안 쓸 때 작은 네모로 숨기고, 누르면 펼친다.
    @Published var autoCollapse = Pref.bool("autoCollapse", false) {
        didSet {
            Pref.set(autoCollapse, "autoCollapse")
            PanelController.shared.scheduleAutoCollapse()
        }
    }

    /// −/+ : 숨기 → 작게 → 세로 → 가로 → 크게 순서로 한 단계씩.
    func stepSize(_ delta: Int) {
        let order = SizePreset.allCases
        if tucked {
            if delta > 0 { PanelController.shared.untuck() }
            return
        }
        if compact {
            if delta > 0 { compact = false } else { PanelController.shared.tuck() }
            return
        }
        // 손으로 늘리거나 화면에 맞춰 줄었을 수 있으니 마지막에 고른 크기가 아니라 지금 창 크기로 센다
        let index = order.firstIndex(of: PanelController.shared.currentPreset) ?? 1
        let next = index + delta
        if next < 0 {
            // 가장 작은 다음은 작은 아이콘으로 숨기
            PanelController.shared.tuck()
            return
        }
        guard next < order.count else {
            store.show("가장 큰 크기예요", emoji: "↔️")
            return
        }
        sizePreset = order[next]
    }

    var canGrow: Bool { tucked || compact || PanelController.shared.currentPreset != SizePreset.allCases.last }
    var canShrink: Bool { !tucked }

    /// 앞에 있는지(바탕화면 모드가 아니면 앞)
    var isInFront: Bool { pinMode != .desktop }

    /// 뒤로 보내기 ↔ 앞으로 가져오기. 앞으로 가져올 땐 바탕화면 모드 전에 쓰던 방식으로.
    func toggleFront() {
        if pinMode == .desktop {
            pinMode = PinMode(rawValue: UserDefaults.standard.string(forKey: "frontPinMode") ?? "") ?? .auto
            PanelController.shared.reveal()
        } else {
            Pref.set(pinMode.rawValue, "frontPinMode")
            pinMode = .desktop
            PanelController.shared.sendBack()
        }
    }

    /// 저장 위치 바꾸기: 데이터를 옮기고(합치고) 앱을 다시 켠다.
    func switchStorage(toCloud: Bool) {
        guard toCloud != DataLocation.usesCloud else { return }
        let alert = NSAlert()
        alert.messageText = toCloud ? "iCloud Drive에 저장할까요?" : "이 맥에만 저장할까요?"
        alert.informativeText = toCloud
            ? "할 일을 ‘iCloud Drive/마이챙김’ 폴더로 옮기고 앱을 다시 켜요. 다른 맥에서 먼저 켰다면 두 쪽 할 일을 합쳐요."
            : "iCloud의 최신 할 일을 이 맥으로 가져오고 앱을 다시 켜요. iCloud 폴더의 파일은 지우지 않아요."
        alert.addButton(withTitle: toCloud ? "옮기기" : "가져오기")
        alert.addButton(withTitle: "취소")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            if toCloud { try DataLocation.moveToCloud() } else { try DataLocation.moveToLocal() }
        } catch {
            let fail = NSAlert()
            fail.messageText = "옮기지 못했어요"
            fail.informativeText = error.localizedDescription
            fail.runModal()
            return
        }
        UserDefaults.standard.set(toCloud, forKey: "iCloudDrive")
        Self.relaunch()
    }

    static func relaunch() {
        let path = Bundle.main.bundlePath
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", path]
        try? task.run()
        NSApp.terminate(nil)
    }

    /// 미리 알림 앱과 연동(아이폰에서 보고 완료하고 적기)
    @Published var remindersSync = Pref.bool("remindersSync", false) {
        didSet {
            Pref.set(remindersSync, "remindersSync")
            if remindersSync { RemindersSync.shared.enable() }
        }
    }

    @Published var menuBarCount = Pref.bool("menuBarCount", true) {
        didSet { Pref.set(menuBarCount, "menuBarCount") }
    }

    @Published var notify = Pref.bool("notify", true) {
        didSet {
            Pref.set(notify, "notify")
            Alerts.shared.update()
        }
    }

    @Published var morningSummary = Pref.bool("morningSummary", true) {
        didSet {
            Pref.set(morningSummary, "morningSummary")
            Alerts.shared.update()
        }
    }

    /// 우선순위 높음은 전날 밤 9시에도 알림
    @Published var highAlertEve = Pref.bool("highAlertEve", true) {
        didSet {
            Pref.set(highAlertEve, "highAlertEve")
            Alerts.shared.update()
        }
    }

    @Published var leadMinutes = Pref.int("leadMinutes", 10) {
        didSet {
            Pref.set(leadMinutes, "leadMinutes")
            Alerts.shared.update()
        }
    }

    @Published var autoClearFinished = Pref.bool("autoClearFinished", true) {
        didSet {
            Pref.set(autoClearFinished, "autoClearFinished")
            if autoClearFinished { store.purgeFinished(before: Date().dayStart) }
        }
    }

    @Published private(set) var launchAtLogin = !Sandbox.active && SMAppService.mainApp.status == .enabled

    private init() {
        Typo.scale = textScale.factor
        TodoParser.nightOwl = nightOwl
    }

    /// Esc: 펼침·선택 → 고른 날 → 태그 → 검색 순서로 하나씩 푼다.
    @discardableResult
    func escape() -> Bool {
        if showTrash || showStats {
            showTrash = false
            showStats = false
        } else if expandedID != nil {
            // 펼친 것만 접고 고른 자리는 남긴다(이어서 ⌘⌫·↑↓를 쓰게)
            if cursorID == nil { cursorID = expandedID }
            expandedID = nil
        } else if cursorID != nil {
            cursorID = nil
        } else if selectedDay != nil {
            selectedDay = nil
        } else if tagFilter != nil {
            tagFilter = nil
        } else if searching {
            closeSearch()
        } else {
            return false
        }
        return true
    }

    func setLaunchAtLogin(_ on: Bool) {
        if Sandbox.active {
            Sandbox.note("로그인 항목 \(on ? "등록" : "해제")")
            launchAtLogin = on
            return
        }
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("DeskTodo login item: \(error)")
        }
        if on && SMAppService.mainApp.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func openSearch() {
        ensureListVisible()
        let wasOpen = searching
        searching = true
        // 이미 열려 있으면 검색칸으로 커서만 다시
        if wasOpen { NotificationCenter.default.post(name: .focusSearchField, object: nil) }
    }

    /// 검색을 닫으면 함께 건 태그도 푼다(×를 두 번 누르지 않게).
    func closeSearch() {
        searching = false
        query = ""
        tagFilter = nil
    }

    func matches(_ todo: Todo) -> Bool {
        if let tagFilter, !todo.tags.contains(tagFilter) { return false }
        let q = query.trimmingCharacters(in: .whitespaces)
        guard searching, !q.isEmpty else { return true }
        return todo.title.localizedCaseInsensitiveContains(q)
            || todo.note.localizedCaseInsensitiveContains(q)
            || todo.tags.contains { $0.localizedCaseInsensitiveContains(q) }
            || todo.subtasks.contains { $0.title.localizedCaseInsensitiveContains(q) }
    }

    // MARK: 목록 배치

    /// 화면에 보이는 묶음과 완료 목록. 키보드 이동도 같은 순서를 쓴다.
    func layout(now: Date) -> (sections: [TodoSection], done: [Todo]) {
        let today = now.dayStart
        let tomorrow = today.adding(days: 1)
        let weekEnd = today.adding(days: 6 - today.mondayIndex)
        let pending = store.ordered(store.pending.filter(matches))
        let overdue = pending.filter { ($0.dueDay ?? .distantFuture) < today }

        var done = store.finished.filter(matches)
        if let selected = selectedDay {
            done = done.filter { $0.dueDay == selected || ($0.doneAt.map { cal.isDate($0, inSameDayAs: selected) } ?? false) }

            var result: [TodoSection] = []
            if selected == today && !overdue.isEmpty {
                result.append(TodoSection(id: "overdue", emoji: "🚨", title: "지난 일", tint: Grey.red, todos: overdue))
            }
            let section = TodoSection(
                id: "day", emoji: "📅", title: DueText.fullDay(selected),
                todos: pending.filter { $0.dueDay == selected },
                events: events(on: selected) + repeatEvents(on: selected), showsDates: false
            )
            if !section.todos.isEmpty || !section.events.isEmpty { result.append(section) }
            return (result, done)
        }

        if viewMode == .priority {
            var result = Priority.ranked.map { level in
                TodoSection(
                    id: "priority-\(level.rawValue)", emoji: level.emoji,
                    title: level == .none ? "우선순위 없음" : "우선순위 \(level.label)",
                    tint: level == .none ? nil : level.color,
                    todos: pending.filter { $0.priority == level }
                )
            }
            .filter { !$0.todos.isEmpty }
            if result.count == 1 && result[0].id == "priority-0" { result[0].showsHeader = false }
            return (result, done)
        }

        var result = [
            TodoSection(id: "overdue", emoji: "🚨", title: "지난 일", tint: Grey.red, todos: overdue),
            TodoSection(id: "today", emoji: "☀️", title: "오늘", todos: pending.filter { $0.dueDay == today },
                        events: events(on: today), showsDates: false),
            TodoSection(id: "tomorrow", emoji: "🌙", title: "내일", todos: pending.filter { $0.dueDay == tomorrow },
                        events: events(on: tomorrow), showsDates: false),
            TodoSection(id: "week", emoji: "🗓️", title: "이번 주", todos: pending.filter {
                guard let d = $0.dueDay else { return false }
                return d > tomorrow && d <= weekEnd
            }),
            TodoSection(id: "nextweek", emoji: "📅", title: "다음 주", todos: pending.filter {
                guard let d = $0.dueDay else { return false }
                return d > tomorrow && d > weekEnd && d <= weekEnd.adding(days: 7)
            }),
            TodoSection(id: "later", emoji: "📦", title: "나중에", todos: pending.filter {
                guard let d = $0.dueDay else { return false }
                return d > tomorrow && d > weekEnd.adding(days: 7)
            }),
            TodoSection(id: "someday", emoji: "📝", title: "날짜 없음", todos: pending.filter { $0.due == nil }),
        ]
        .filter { !$0.todos.isEmpty || !$0.events.isEmpty }

        // 날짜를 전혀 쓰지 않으면 묶음 이름도 숨긴다.
        if result.count == 1 && result[0].id == "someday" { result[0].showsHeader = false }
        return (result, done)
    }

    private func events(on day: Date) -> [CalEvent] {
        guard showCalendar, !searching, tagFilter == nil else { return [] }
        return CalendarFeed.shared.events(on: day)
    }

    /// 반복하는 일의 앞으로 올 회차(지금 날짜 말고 그 뒤). 달력 점·고른 날·시간표·겹침에 쓴다.
    func repeatOccurrences(from start: Date, to end: Date) -> [(todo: Todo, at: Date)] {
        var out: [(todo: Todo, at: Date)] = []
        for todo in store.pending where todo.repeatRule != nil {
            guard let due = todo.due, due < end else { continue }
            var next = todo.nextOccurrence(after: todo.repeatAnchor ?? due)
            var guardCount = 0
            while let d = next, d < end, guardCount < 400 {
                if d >= start && d.dayStart != due.dayStart { out.append((todo, d)) }
                next = todo.nextOccurrence(after: d)
                guardCount += 1
            }
        }
        return out
    }

    /// 고른 날에 오는 반복 회차를 일정 줄로(누르면 원래 할 일로 간다)
    func repeatEvents(on day: Date) -> [CalEvent] {
        repeatOccurrences(from: day, to: day.adding(days: 1)).filter { matches($0.todo) }.map { todo, at in
            CalEvent(
                id: "repeat-\(todo.id)-\(dayKey(at))", eventID: "repeat:\(todo.id.uuidString)",
                title: "\(todo.title) · \(todo.repeatLabel ?? "반복")", start: at,
                end: at.addingTimeInterval(Double((todo.minutes ?? 0) * 60)), allDay: !todo.hasTime, color: Grey.g300
            )
        }
    }

    // MARK: 시간표

    /// 고른 날(없으면 오늘)의 시간표: 지난 일 · 시간 없는 일 · 종일 일정 · 시간순 칸
    func timeline(now: Date) -> (day: Date, overdue: [Todo], untimed: [Todo], allDay: [CalEvent], timed: [TimelineEntry]) {
        let today = now.dayStart
        let day = selectedDay ?? today
        let pending = store.ordered(store.pending.filter(matches))
        let overdue = day == today ? pending.filter { ($0.dueDay ?? .distantFuture) < today } : []
        let mine = pending.filter { $0.dueDay == day }
        let dayEvents = events(on: day) + repeatEvents(on: day)
        let timed = (mine.filter(\.hasTime).map(TimelineEntry.todo) + dayEvents.filter { !$0.allDay }.map(TimelineEntry.event))
            .sorted { $0.start < $1.start }
        return (day, overdue, mine.filter { !$0.hasTime }, dayEvents.filter(\.allDay), timed)
    }

    /// 시간이 겹치는 일정·할 일 이름. 시간 범위가 있는 것(일정, "3시~5시")끼리만 본다.
    /// 마감 시각만 있는 할 일(23:59 마감 여러 개)은 서로 겹친다고 보지 않는다.
    /// 범위끼리는 겹치면, 범위와 시각 하나는 그 시각이 범위 안이면 겹친다고 본다(양쪽 모두에 같은 경고).
    /// 일정에서 만든 할 일은 원래 일정과 겹친다고 하지 않는다.
    func conflicts(start: Date, minutes: Int?, excluding id: UUID? = nil, linkedEventID: String? = nil) -> [String] {
        let end = start.addingTimeInterval(Double((minutes ?? 0) * 60))
        func clash(_ s: Date, _ length: Int?) -> Bool {
            let e = s.addingTimeInterval(Double((length ?? 0) * 60))
            switch (minutes, length) {
            case (nil, nil): return false
            case (nil, _): return s <= start && start < e
            case (_, nil): return start <= s && s < end
            default: return s < end && e > start
            }
        }
        var names: [String] = []
        for todo in store.pending where todo.id != id && todo.hasTime {
            guard let s = todo.due else { continue }
            if clash(s, todo.minutes) { names.append(todo.title) }
        }
        // 반복하는 일의 다음 회차들도(격주 회의가 2주 뒤 같은 시간에 있으면 겹침)
        for (todo, at) in repeatOccurrences(from: start.dayStart, to: start.dayStart.adding(days: 1))
        where todo.id != id && todo.hasTime && !names.contains(todo.title) {
            if clash(at, todo.minutes) { names.append(todo.title) }
        }
        if showCalendar {
            for event in CalendarFeed.shared.events(on: start) where !event.allDay && event.eventID != linkedEventID {
                let length = Int(event.end.timeIntervalSince(event.start) / 60)
                if clash(event.start, max(length, 1)) { names.append(event.title) }
            }
        }
        return names
    }

    /// 입력칸·목록이 필요한 동작 앞에서 부른다. 접혀 있거나, 휴지통·기록을 보고 있거나,
    /// '작게'라 목록이 없으면 목록이 보이게 바꾼다('작게'는 잠깐 세로로 펼쳤다가 다른 곳을 누르면 돌아간다).
    func ensureListVisible() {
        if compact { compact = false }
        showTrash = false
        showStats = false
        if PanelController.shared.currentLayout == .small {
            returnToSmall = true
            PanelController.shared.apply(.tall)
        }
    }

    /// 알림·D-day에서 그 할 일로 가서 펼친다. 가려질 만한 필터와 화면은 걷어 낸다.
    func reveal(_ id: UUID) {
        guard let todo = store.items.first(where: { $0.id == id }) else { return }
        ensureListVisible()
        selectedDay = nil
        tagFilter = nil
        if searching { closeSearch() }
        // 시간표는 오늘 것만 보이므로 다른 날이면 날짜별로
        if viewMode == .timeline && todo.dueDay != clock.now.dayStart { viewMode = .date }
        expandedID = id
        cursorID = id
    }

    /// 요약 카드에 고정한 D-day 할 일(아직 남아 있을 때만)
    var pinnedTodo: Todo? {
        guard let pinnedID else { return nil }
        return store.pending.first { $0.id == pinnedID && $0.due != nil }
    }

    /// 방금 추가한 할 일. 목록이 그 자리로 스크롤한다.
    @Published var scrollTarget: UUID?

    /// 입력칸·검색칸에서 ↑↓(검색은 Return도)로 목록에 들어간다
    func enterList(_ delta: Int) -> Bool {
        let order = visibleOrder()
        guard !order.isEmpty else { return false }
        PanelController.shared.window?.makeFirstResponder(nil)
        cursorID = delta > 0 ? order.first : order.last
        return true
    }

    /// 고른 항목이 지금 화면 목록에 있을 때만. 검색·필터로 가려진 항목을 Space·⌘⌫로 건드리지 않게.
    var visibleCursor: UUID? {
        guard let cursorID, visibleOrder().contains(cursorID) else { return nil }
        return cursorID
    }

    /// ↑↓로 고른 항목을 옮긴다.
    func moveCursor(_ delta: Int) {
        let order = visibleOrder()
        guard !order.isEmpty else { return }
        if let cursorID, let i = order.firstIndex(of: cursorID) {
            self.cursorID = order[min(max(i + delta, 0), order.count - 1)]
        } else {
            cursorID = delta > 0 ? order.first : order.last
        }
    }

    /// 화면에 보이는 순서(키보드 이동과 같은 순서)
    func visibleOrder() -> [UUID] {
        let order: [UUID]
        if viewMode == .timeline && !searching && tagFilter == nil {
            let t = timeline(now: clock.now)
            order = t.overdue.map(\.id) + t.untimed.map(\.id) + t.timed.compactMap { entry in
                if case .todo(let todo) = entry { return todo.id } else { return nil }
            }
        } else {
            let (sections, done) = layout(now: clock.now)
            order = sections.flatMap { $0.todos.map(\.id) } + (showFinished ? done.map(\.id) : [])
        }
        return order
    }
}
