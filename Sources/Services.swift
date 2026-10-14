import AppKit
import EventKit
import SwiftUI
import UserNotifications

// MARK: - 알림

/// 시간이 있는 일은 그 시각(또는 미리)에, 날짜만 있는 일은 아침 9시 요약으로 알린다.
/// 할 일이 바뀔 때마다 예약을 통째로 다시 건다. 알림에서 바로 완료하거나 10분 뒤로 미룰 수 있다.
@MainActor
final class Alerts: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Alerts()
    private let center = UNUserNotificationCenter.current()
    private let morningHour = 9
    /// "10분 뒤 다시"를 누른 일: 다시 알릴 시각
    private var snoozed: [UUID: Date] = [:]
    /// 시스템 설정에서 알림을 막았는지
    private(set) var denied = false

    func start() {
        center.delegate = self
        let done = UNNotificationAction(identifier: "done", title: "완료", options: [])
        let later = UNNotificationAction(identifier: "later", title: "10분 뒤 다시", options: [])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "todo", actions: [done, later], intentIdentifiers: [], options: []),
        ])
        update()
    }

    func update() {
        guard AppModel.shared.notify else {
            center.removeAllPendingNotificationRequests()
            return
        }
        if Sandbox.active { return Sandbox.note("알림 권한 요청 · 알림 예약") }
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in
            Task { @MainActor in Alerts.shared.schedule() }
        }
        center.getNotificationSettings { settings in
            let denied = settings.authorizationStatus == .denied
            Task { @MainActor in Alerts.shared.denied = denied }
        }
    }

    private func schedule() {
        center.removeAllPendingNotificationRequests()
        let model = AppModel.shared
        guard model.notify else { return }
        let now = Date()
        let lead = model.leadMinutes
        var requests: [UNNotificationRequest] = []
        snoozed = snoozed.filter { $0.value > now }

        // "10분 뒤 다시"는 시간 없는 일(전날 밤 알림)에도
        for todo in model.store.pending {
            guard let again = snoozed[todo.id] else { continue }
            let content = UNMutableNotificationContent()
            content.title = "⏰ \(todo.title)"
            content.body = todo.hasTime ? "\(todo.due.map { DueText.time($0, minutes: todo.minutes) } ?? "") · 다시 알려 드려요" : "다시 알려 드려요"
            content.sound = .default
            content.categoryIdentifier = "todo"
            content.userInfo = ["id": todo.id.uuidString]
            requests.append(request("again-\(todo.id)", content, again))
        }

        for todo in model.store.pending where todo.hasTime {
            guard let due = todo.due, due > now else { continue }
            let content = UNMutableNotificationContent()
            content.title = "⏰ \(todo.title)"
            content.sound = .default
            content.categoryIdentifier = "todo"
            content.userInfo = ["id": todo.id.uuidString]

            // 14:55에 "3시 회의"(10분 전 알림)를 적으면 미리 알릴 때가 지났으니 3시 정각에라도
            var fire = due.addingTimeInterval(-Double(lead * 60))
            if fire <= now { fire = due }
            switch fire == due ? 0 : lead {
            case 0: content.body = "\(DueText.time(due, minutes: todo.minutes)) · 지금 할 시간이에요"
            case 60...: content.body = "\(lead / 60)시간 뒤 · \(DueText.time(due, minutes: todo.minutes))"
            default: content.body = "\(lead)분 뒤 · \(DueText.time(due, minutes: todo.minutes))"
            }
            requests.append(request("todo-\(todo.id)", content, fire))
        }

        // 우선순위 높음: 전날 밤 9시에 "내일 마감"
        if model.highAlertEve {
            for todo in model.store.pending where todo.priority == .high {
                guard let due = todo.due,
                      let fire = cal.date(bySettingHour: 21, minute: 0, second: 0, of: due.dayStart.adding(days: -1)),
                      fire > now else { continue }
                let content = UNMutableNotificationContent()
                content.title = "🚩 내일: \(todo.title)"
                content.body = todo.hasTime ? "내일 \(DueText.time(due, minutes: todo.minutes))" : "내일까지 해야 해요"
                content.sound = .default
                content.categoryIdentifier = "todo"
                content.userInfo = ["id": todo.id.uuidString]
                requests.append(request("eve-\(todo.id)", content, fire))
            }
        }

        if model.morningSummary {
            for offset in 0..<7 {
                let day = now.dayStart.adding(days: offset)
                guard let fire = cal.date(bySettingHour: morningHour, minute: 0, second: 0, of: day), fire > now else { continue }
                let todos = model.store.ordered(model.store.pending.filter { ($0.dueDay ?? .distantFuture) <= day })
                let monday = day.mondayIndex == 0
                guard !todos.isEmpty || monday else { continue }
                let content = UNMutableNotificationContent()
                let names = todos.prefix(3).map(\.title).joined(separator: ", ")
                let list = todos.count > 3 ? "\(names) 외 \(todos.count - 3)개" : names
                if monday {
                    // 월요일엔 지난주 돌아보기를 겸한다.
                    let lastMonday = day.adding(days: -7)
                    let lastWeek = (0..<7).reduce(0) { $0 + (model.store.completions[dayKey(lastMonday.adding(days: $1))] ?? 0) }
                    let thisWeek = model.store.pending.filter { ($0.dueDay ?? .distantFuture) <= day.adding(days: 6) }.count
                    content.title = "🗓️ 새 한 주 · 할 일 \(thisWeek)개"
                    content.body = "지난주 \(lastWeek)개 끝냈어요" + (list.isEmpty ? "" : " · 오늘: \(list)")
                } else {
                    content.title = "☀️ 오늘 할 일 \(todos.count)개"
                    content.body = list
                }
                requests.append(request("morning-\(offset)", content, fire))
            }
        }

        // 시스템 한도(64개) 안에서 가까운 것부터 건다. 목록 순서로 자르면 새로 넣은 마감이 빠진다.
        requests.sort { fireDate($0) < fireDate($1) }
        for request in requests.prefix(60) {
            center.add(request, withCompletionHandler: nil)
        }
    }

    private func fireDate(_ request: UNNotificationRequest) -> Date {
        (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() ?? .distantFuture
    }

    private func request(_ id: String, _ content: UNNotificationContent, _ date: Date) -> UNNotificationRequest {
        let components = cal.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        return UNNotificationRequest(identifier: id, content: content, trigger: trigger)
    }

    private func handle(action: String, todoID: UUID?) {
        let store = AppModel.shared.store
        switch action {
        case "done":
            if let todoID, store.pending.contains(where: { $0.id == todoID }) { store.toggle(todoID) }
        case "later":
            if let todoID {
                snoozed[todoID] = Date().addingTimeInterval(10 * 60)
                update()
            }
        default:
            // 알림을 누르면 그 할 일로 가서 펼친다.
            if let todoID, store.pending.contains(where: { $0.id == todoID }) {
                AppModel.shared.reveal(todoID)
            }
            PanelController.shared.reveal()
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let action = response.actionIdentifier
        let id = (response.notification.request.content.userInfo["id"] as? String).flatMap(UUID.init(uuidString:))
        Task { @MainActor in Alerts.shared.handle(action: action, todoID: id) }
        completionHandler()
    }
}

// MARK: - 캘린더 일정 읽기

struct CalEvent: Identifiable, Equatable {
    let id: String
    let eventID: String
    let title: String
    let start: Date
    let end: Date
    let allDay: Bool
    let color: Color
}

/// 캘린더 앱의 일정을 읽는다. 이 앱이 등록한 '할 일' 캘린더는 빼고 보여 준다.
@MainActor
final class CalendarFeed: ObservableObject {
    static let shared = CalendarFeed()
    let eventStore = EKEventStore()
    @Published private(set) var events: [CalEvent] = []
    @Published private(set) var denied = false
    private var observer: NSObjectProtocol?

    private init() {
        observer = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: eventStore, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    var authorized: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    func update() {
        let model = AppModel.shared
        guard model.showCalendar || model.calendarSync else {
            events = []
            return
        }
        if Sandbox.active {
            Sandbox.note("캘린더 권한 요청")
            events = []
            return
        }
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess:
            denied = false
            reload()
        case .notDetermined:
            eventStore.requestFullAccessToEvents { granted, _ in
                Task { @MainActor in
                    CalendarFeed.shared.denied = !granted
                    CalendarFeed.shared.reload()
                    CalendarSync.shared.sync()
                }
            }
        default:
            denied = true
            events = []
        }
    }

    func reload() {
        guard AppModel.shared.showCalendar, authorized else {
            events = []
            return
        }
        let today = Date().dayStart
        let predicate = eventStore.predicateForEvents(withStart: today.adding(days: -7), end: today.adding(days: 70), calendars: nil)
        let own = CalendarSync.shared.calendarID
        // 공휴일 캘린더가 여러 개면 같은 날 같은 이름이 겹친다.
        var seen = Set<String>()
        events = eventStore.events(matching: predicate)
            .filter { $0.calendar.calendarIdentifier != own && $0.url?.scheme != CalendarSync.scheme }
            .filter { seen.insert("\($0.title ?? "")|\($0.startDate.timeIntervalSince1970)").inserted }
            .map { event in
                CalEvent(
                    id: "\(event.eventIdentifier ?? UUID().uuidString)-\(event.startDate.timeIntervalSince1970)",
                    eventID: event.eventIdentifier ?? "",
                    title: event.title ?? "",
                    start: event.startDate,
                    end: event.endDate,
                    allDay: event.isAllDay,
                    color: Color(nsColor: event.calendar.color)
                )
            }
            .sorted { ($0.allDay ? 0 : 1, $0.start) < ($1.allDay ? 0 : 1, $1.start) }
    }

    func events(on day: Date) -> [CalEvent] {
        let start = day.dayStart, end = start.adding(days: 1)
        return events.filter { $0.start < end && $0.end > start }
    }
}

// MARK: - 캘린더에 자동 등록

/// 날짜 있는 할 일을 캘린더 앱의 '할 일' 캘린더에 그대로 비춘다.
/// iCloud 캘린더에 만들어지므로 아이폰 캘린더에도 뜬다. 끝내거나 지우면 일정도 사라진다.
@MainActor
final class CalendarSync {
    static let shared = CalendarSync()
    static let scheme = "desktodo"
    private let calendarTitle = "할 일"
    private var pending: Task<Void, Never>?

    var calendarID: String? { UserDefaults.standard.string(forKey: "syncCalendarID") }

    /// 할 일이 바뀌면 잠깐 기다렸다가 한 번에 맞춘다.
    func syncSoon() {
        pending?.cancel()
        pending = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            self.sync()
        }
    }

    func sync() {
        let store = CalendarFeed.shared.eventStore
        guard AppModel.shared.calendarSync, CalendarFeed.shared.authorized, let calendar = ownCalendar(store) else { return }
        let today = Date().dayStart
        let existing = store.events(matching: store.predicateForEvents(
            withStart: today.adding(days: -400), end: today.adding(days: 1000), calendars: [calendar]
        ))

        var byTodo: [UUID: EKEvent] = [:]
        for event in existing {
            guard let id = Self.todoID(event) else { continue }  // 직접 만든 일정은 건드리지 않는다.
            if byTodo[id] == nil {
                byTodo[id] = event
            } else {
                try? store.remove(event, span: .thisEvent, commit: false)
            }
        }

        for todo in AppModel.shared.store.pending where todo.linkedEventID == nil {
            guard let due = todo.due else { continue }
            let event = byTodo.removeValue(forKey: todo.id) ?? EKEvent(eventStore: store)
            let start = todo.hasTime ? due : due.dayStart
            let end = todo.hasTime ? due.addingTimeInterval(Double((todo.minutes ?? 60) * 60)) : due.dayStart
            let notes = ([todo.note] + todo.subtasks.map { "\($0.done ? "☑" : "☐") \($0.title)" })
                .filter { !$0.isEmpty }.joined(separator: "\n")
            let title = (todo.priority == .high || todo.priority == .medium ? todo.priority.emoji + " " : "") + todo.title

            // 종일 일정은 저장하면 끝 시각이 하루 끝으로 바뀌므로 시작만 비교한다.
            let unchanged = event.calendar == calendar && event.title == title && event.startDate == start
                && (!todo.hasTime || event.endDate == end) && event.isAllDay == !todo.hasTime && (event.notes ?? "") == notes
            if unchanged { continue }
            event.calendar = calendar
            event.title = title
            event.isAllDay = !todo.hasTime
            event.startDate = start
            event.endDate = end
            event.notes = notes.isEmpty ? nil : notes
            event.url = URL(string: "\(Self.scheme)://todo/\(todo.id.uuidString)")
            try? store.save(event, span: .thisEvent, commit: false)
        }

        // 끝냈거나 지웠거나 날짜를 뺀 일
        for event in byTodo.values {
            try? store.remove(event, span: .thisEvent, commit: false)
        }
        try? store.commit()
    }

    /// 등록 끄기: 이 앱이 만든 일정(desktodo://)만 지운다. 직접 만든 일정은 두고.
    @discardableResult
    func removeAll() -> Int {
        let store = CalendarFeed.shared.eventStore
        guard CalendarFeed.shared.authorized, let id = calendarID, let calendar = store.calendar(withIdentifier: id) else { return 0 }
        let today = Date().dayStart
        let mine = store.events(matching: store.predicateForEvents(
            withStart: today.adding(days: -400), end: today.adding(days: 1000), calendars: [calendar]
        )).filter { Self.todoID($0) != nil }
        for event in mine { try? store.remove(event, span: .thisEvent, commit: false) }
        try? store.commit()
        return mine.count
    }

    private static func todoID(_ event: EKEvent) -> UUID? {
        guard let url = event.url, url.scheme == scheme else { return nil }
        return UUID(uuidString: url.lastPathComponent)
    }

    private func ownCalendar(_ store: EKEventStore) -> EKCalendar? {
        if let id = calendarID, let calendar = store.calendar(withIdentifier: id) { return calendar }
        if let found = store.calendars(for: .event).first(where: { $0.title == calendarTitle && $0.allowsContentModifications }) {
            UserDefaults.standard.set(found.calendarIdentifier, forKey: "syncCalendarID")
            return found
        }
        let calendar = EKCalendar(for: .event, eventStore: store)
        calendar.title = calendarTitle
        calendar.cgColor = NSColor(hex: 0x3182F6).cgColor
        guard let source = store.defaultCalendarForNewEvents?.source
            ?? store.sources.first(where: { $0.sourceType == .calDAV })
            ?? store.sources.first(where: { $0.sourceType == .local }) else { return nil }
        calendar.source = source
        do {
            try store.saveCalendar(calendar, commit: true)
        } catch {
            NSLog("DeskTodo calendar: \(error)")
            return nil
        }
        UserDefaults.standard.set(calendar.calendarIdentifier, forKey: "syncCalendarID")
        return calendar
    }
}

// MARK: - 복사한 일정 찾기

/// 다른 앱에서 복사한 글에 날짜가 적힌 줄이 있으면 할 일로 제안한다(설정하면 바로 등록).
/// 비밀번호 관리자가 '숨김'으로 표시한 복사는 읽지 않는다.
@MainActor
final class ClipboardWatcher {
    static let shared = ClipboardWatcher()
    private var lastChange = NSPasteboard.general.changeCount
    private var timer: Timer?

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated { ClipboardWatcher.shared.check() }
        }
    }

    func skipCurrent() {
        lastChange = NSPasteboard.general.changeCount
    }

    private func check() {
        let board = NSPasteboard.general
        guard board.changeCount != lastChange else { return }
        lastChange = board.changeCount

        let model = AppModel.shared
        let hidden = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"].map { NSPasteboard.PasteboardType($0) }
        guard model.clipboardFind,
              !(board.types ?? []).contains(where: hidden.contains),
              let text = board.string(forType: .string), text.count <= 3000 else { return }

        let found = TodoParser.parseLines(text).filter { $0.explicitDate && !$0.done }
        guard !found.isEmpty else { return }
        if model.clipboardAuto {
            model.store.addMany(found)
        } else {
            withAnimation(.snappy(duration: 0.2)) { model.clipSuggestion = found }
        }
    }
}

// MARK: - 백업

/// 하루에 한 번 todos.json을 Backups 폴더에 복사하고 14일치만 남긴다.
enum Backup {
    static func folder(for fileURL: URL) -> URL {
        fileURL.deletingLastPathComponent().appendingPathComponent("Backups", isDirectory: true)
    }

    static func run(fileURL: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return }
        let dir = folder(for: fileURL)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let target = dir.appendingPathComponent("todos-\(dayKey(Date())).json")
        if !fm.fileExists(atPath: target.path) { try? fm.copyItem(at: fileURL, to: target) }
        let files = ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        for old in files.dropFirst(14) { try? fm.removeItem(at: old) }
    }
}

// MARK: - 권한 안내

enum Permissions {
    static func openCalendar() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")
    }

    static func openNotifications() {
        open("x-apple.systempreferences:com.apple.Notifications-Settings.extension")
    }

    private static func open(_ link: String) {
        if let url = URL(string: link) { MainActor.assumeIsolated { openExternal(url) } }
    }
}
