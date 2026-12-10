import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 펼칠 때 살짝 작은 데서 제자리로 커지며 나타난다
    @State private var settled = true

    var body: some View {
        if model.tucked {
            TuckedView()
                .environment(\.palette, model.theme.palette)
                .ignoresSafeArea()
        } else {
            layout
                .scaleEffect(settled ? 1 : 0.96, anchor: .top)
                .onAppear {
                    guard !reduceMotion else { return }
                    settled = false
                    DispatchQueue.main.async {
                        withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) { settled = true }
                    }
                }
        }
    }

    private var layout: some View {
        GeometryReader { geo in
            // 접어 두면 늘 한 줄. 그 밖에는 창 크기를 보고 작게 · 세로 · 가로(2단)
            switch model.compact ? WidgetLayout.tall : WidgetLayout.of(geo.size) {
            case .small:
                SmallWidgetView()
            case .wide:
                wide
            case .tall:
                tall(height: geo.size.height)
            }
        }
        .background(Color.white)
        .environment(\.palette, model.theme.palette)
        .ignoresSafeArea()
    }

    /// 세로: 머리 → 목록 → 입력칸
    private func tall(height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HeaderView(height: height)
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, model.compact ? 14 : 4)

            if !model.compact {
                MainColumn()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// 가로: 왼쪽에 머리·요약·달력, 오른쪽에 목록·입력칸
    private var wide: some View {
        HStack(alignment: .top, spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    HeaderView(extrasAlways: true)
                    if !model.compact { DayAgenda() }
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 16)
            }
            .frame(width: 310)
            .frame(maxHeight: .infinity)
            .background(Grey.g50)
            .environment(\.onTint, true)

            VStack(spacing: 0) {
                // 2단에선 검색·태그를 목록 바로 위에(왼쪽 칸 아래에 두면 월간 달력에 밀려 안 보인다)
                if model.searching || model.tagFilter != nil {
                    FilterBar()
                        .padding(.horizontal, 14)
                        .padding(.top, 14)
                }
                MainColumn()
                    .padding(.top, 6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .environment(\.isWide, true)
    }
}

/// 목록(또는 휴지통·기록) + 복사 제안 + 알림 띠 + 입력칸
struct MainColumn: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.showTrash || model.showStats {
                Group {
                    if model.showTrash { TrashView() } else { StatsView() }
                }
                .frame(maxHeight: .infinity)
                ToastView()
                    .padding(.bottom, 12)
            } else {
                TodoListView()
                    .frame(maxHeight: .infinity)
                ClipSuggestionBar()
                ToastView()
                AddBar()
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                    .padding(.bottom, 12)
            }
        }
    }
}

// MARK: - 머리

struct HeaderView: View {
    @EnvironmentObject private var store: TodoStore
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var clock: Clock
    @Environment(\.palette) private var palette
    /// 가로 배치에선 휴지통·기록을 오른쪽에 띄우므로 왼쪽 카드·달력은 늘 보인다.
    var extrasAlways = false

    /// 세로 배치의 창 높이. 낮으면 요약 카드·달력을 접어 목록 자리를 남긴다.
    var height: CGFloat = .infinity

    /// 요약 카드와 달력을 보일지. 검색 중이면 결과를 넓게 보도록 둘 다 접는다.
    /// 목록 자리를 240pt는 남기고, 모자라면 요약 카드부터 접는다(달력은 날짜 고르기에 써서 남긴다).
    private var extras: (summary: Bool, calendar: Bool) {
        if extrasAlways { return (model.showSummary, model.showWeek) }
        if model.searching { return (false, false) }
        let scale = max(1, Typo.scale)
        let budget = height - 130 * scale - 240
        let calendarHeight = (model.monthView ? 265 : 95) * scale
        let calendar = model.showWeek && budget >= calendarHeight
        let summary = model.showSummary && budget - (calendar ? calendarHeight : 0) >= 130 * scale
        return (summary, calendar)
    }

    var body: some View {
        let remaining = store.dueByToday(now: clock.now)
        let doneToday = store.doneToday(now: clock.now)

        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 2) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("할 일")
                        .font(.pd(20, .bold))
                        .foregroundStyle(Grey.g900)
                    if model.compact, let next = store.nextUp(now: clock.now) {
                        // 접어 두면 날짜 대신 다음 할 일
                        HStack(spacing: 5) {
                            Text("다음")
                                .font(.pd(12, .bold))
                                .foregroundStyle(next.priority == .none ? palette.strong : next.priority.color)
                            Text(next.title)
                                .lineLimit(1)
                            if let due = next.due {
                                if next.hasTime, let left = DueText.remaining(due, now: clock.now) {
                                    Text(left.text)
                                        .font(.pd(12.5, .bold))
                                        .foregroundStyle(left.urgent ? Grey.red : Color(hex: 0xFE9800))
                                        .fixedSize()
                                } else {
                                    Text(next.hasTime ? DueText.time(due) : DueText.short(due, now: clock.now))
                                        .foregroundStyle(Grey.g400)
                                        .fixedSize()
                                }
                            }
                        }
                        .font(.pd(13, .medium))
                        .foregroundStyle(Grey.g600)
                    } else {
                        Text(DueText.fullDay(clock.now))
                            .font(.pd(13, .medium))
                            .foregroundStyle(Grey.g500)
                    }
                }
                Spacer(minLength: 4)
                if model.compact && !remaining.isEmpty {
                    Text("\(remaining.count)")
                        .font(.pd(14, .bold))
                        .monospacedDigit()
                        .foregroundStyle(palette.onAccent)
                        .frame(minWidth: 26, minHeight: 24)
                        .padding(.horizontal, 3)
                        .background(Capsule().fill(palette.accent))
                        .padding(.trailing, 4)
                        .help("오늘 남은 일")
                }
                if !model.compact {
                    WindowControls()
                    IconButton("magnifyingglass", size: 13, label: "검색 ⌘F") {
                        model.searching ? model.closeSearch() : model.openSearch()
                    }
                }
                SettingsMenu()
            }
            .contentShape(Rectangle())
            .gesture(WindowDragGesture())
            // 머리를 두 번 누르면 작게 숨긴다
            .onTapGesture(count: 2) { PanelController.shared.tuck() }
            .help("두 번 눌러 작게 숨기기")

            // 휴지통을 볼 때는 목록 자리를 넓게
            if !model.compact && (extrasAlways || (!model.showTrash && !model.showStats)) {
                let room = extras
                if room.summary {
                    SummaryCard(remaining: remaining, doneToday: doneToday)
                }
                if room.calendar {
                    CalendarStrip()
                }
                if !extrasAlways {
                    FilterBar()
                }
            }
        }
    }
}

/// 검색칸과 태그 필터 칩
struct FilterBar: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.searching {
                SearchBar()
            }
            // 검색 중이면 태그 칩 줄에 이미 칠해져 보이니 따로 띄우지 않는다.
            if let tag = model.tagFilter, !model.searching {
                HStack(spacing: 6) {
                    Text("#\(tag)")
                    Button { model.tagFilter = nil } label: {
                        Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("태그 필터 풀기")
                }
                .font(.pd(12.5, .semibold))
                .foregroundStyle(palette.strong)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(Capsule().fill(palette.soft))
            }
        }
    }
}

/// 토스식 요약 카드: 오늘 남은 일을 큰 숫자로, 진행률은 막대로.
/// 누르면 오늘 할 일만 보고, 할 일이 없는 날은 얇게 줄인다.
struct SummaryCard: View {
    @EnvironmentObject private var store: TodoStore
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var clock: Clock
    @Environment(\.palette) private var palette
    @Environment(\.onTint) private var onTint
    let remaining: [Todo]
    let doneToday: Int

    var body: some View {
        let total = remaining.count + doneToday
        let hasOverdue = remaining.contains { ($0.dueDay ?? .distantFuture) < clock.now.dayStart }
        // 지난 일이 있어도 사이렌 대신 차분한 종(묶음 제목이 이미 빨갛다)
        let emoji = total == 0 ? "☕️" : remaining.isEmpty ? "🎉" : hasOverdue ? "🔔" : "📌"
        let today = clock.now.dayStart

        VStack(alignment: .leading, spacing: 10) {
            if total == 0 {
                HStack(spacing: 10) {
                    Emoji(emoji, size: 22)
                    Text("오늘은 여유로운 하루예요")
                        .font(.pd(15, .bold))
                        .foregroundStyle(palette.cardNumber)
                    Spacer(minLength: 0)
                }
            } else {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(remaining.isEmpty ? "오늘 할 일" : "오늘 남은 일")
                            .font(.pd(13, .medium))
                            .foregroundStyle(palette.cardLabel)
                        if remaining.isEmpty {
                            Text("다 끝냈어요")
                                .font(.pd(21, .bold))
                        } else {
                            HStack(alignment: .firstTextBaseline, spacing: 1) {
                                Text("\(remaining.count)")
                                    .font(.pd(26, .bold))
                                    .monospacedDigit()
                                    .contentTransition(.numericText())
                                Text("개")
                                    .font(.pd(17, .bold))
                            }
                        }
                    }
                    .foregroundStyle(palette.cardNumber)
                    Spacer(minLength: 8)
                    Emoji(emoji, size: 34)
                }
                HStack(spacing: 10) {
                    ProgressLine(value: Double(doneToday) / Double(total), track: palette.track, fill: palette.fill)
                    Text("\(doneToday)/\(total)")
                        .font(.pd(12, .semibold))
                        .monospacedDigit()
                        .foregroundStyle(palette.cardLabel)
                }
            }
            footer
        }
        .padding(.horizontal, 16)
        .padding(.vertical, total == 0 ? 12 : 14)
        // 회색 칸 위에선 토스처럼 흰 카드(카카오 노랑 카드는 그대로)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(onTint && palette.card == Grey.g100 ? Color.white : palette.card))
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onTapGesture {
            withAnimation(.snappy(duration: 0.2)) { model.selectedDay = model.selectedDay == today ? nil : today }
        }
        .help(model.selectedDay == today ? "눌러서 전체 보기" : "눌러서 오늘 할 일만 보기")
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
    }
}

extension SummaryCard {
    /// 고정한 D-day는 오늘이거나 지났을 수도 있다.
    static func dday(_ n: Int) -> String {
        switch n {
        case 0: "D-day"
        case 1: "내일"
        case ..<0: "\(-n)일 지남"
        default: "D-\(n)"
        }
    }

    @ViewBuilder var footer: some View {
        let pinned = model.pinnedTodo
        let deadline = pinned ?? store.nextDeadline(now: clock.now)
        let weekDone = store.weekDone(now: clock.now)
        let streak = store.streak(now: clock.now)

        if deadline != nil || weekDone > 0 || streak >= 2 {
            HStack(spacing: 5) {
                if let deadline, let due = deadline.due {
                    // 누르면 그 할 일로 가서 펼친다.
                    Button {
                        withAnimation(.snappy(duration: 0.25)) { model.reveal(deadline.id) }
                    } label: {
                        HStack(spacing: 5) {
                            Emoji(pinned != nil ? "📌" : "🚩", size: 11)
                            Text(deadline.title).lineLimit(1)
                            Text(Self.dday(clock.now.days(until: due)))
                                .font(.pd(12, .bold))
                                .fixedSize()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(pinned != nil ? "D-day로 고정한 일 · 눌러서 보기" : "우선순위 높음 중 가장 가까운 마감 · 눌러서 보기")
                } else if weekDone > 0 {
                    Text("이번 주 \(weekDone)개 끝냈어요")
                }
                Spacer(minLength: 6)
                if streak >= 2 {
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { model.showStats = true }
                    } label: {
                        HStack(spacing: 4) {
                            Emoji("🔥", size: 11)
                            Text("\(streak)일 연속")
                                .fixedSize()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("눌러서 기록 보기")
                }
            }
            .font(.pd(12, .semibold))
            .foregroundStyle(palette.cardLabel)
        }
    }
}

struct ProgressLine: View {
    let value: Double
    let track: Color
    let fill: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(fill)
                    .frame(width: max(geo.size.width * value, value > 0 ? 6 : 0))
            }
        }
        .frame(height: 6)
        .animation(.snappy(duration: 0.3), value: value)
    }
}

/// 주간(월~일)·월간 달력. 날짜를 누르면 그날만 본다. 목록의 '이번 주'·월간 달력과 같은 월요일 시작.
struct CalendarStrip: View {
    @Environment(\.isWide) private var isWide
    @EnvironmentObject private var store: TodoStore
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var clock: Clock
    @EnvironmentObject private var feed: CalendarFeed
    @Environment(\.palette) private var palette
    @State private var offset = 0

    var body: some View {
        let today = clock.now.dayStart
        let month = isWide ? model.monthViewWide : model.monthView
        let anchor = month
            ? cal.date(byAdding: .month, value: offset, to: today.monthStart)!
            : today.adding(days: offset * 7 - today.mondayIndex)
        let counts = dots(from: month ? anchor.adding(days: -anchor.mondayIndex) : anchor, days: month ? 42 : 7)

        VStack(spacing: 8) {
            HStack(spacing: 4) {
                // 주간: 이번 주면 오늘의 달, 다른 주면 그 주 목요일의 달(주에 더 많이 걸친 달)
                Text(monthTitle(month ? anchor : (offset == 0 ? today : anchor.adding(days: 3)), today: today))
                    .font(.pd(14, .bold))
                    .foregroundStyle(Grey.g800)
                if offset != 0 || (model.selectedDay != nil && model.selectedDay != today) {
                    Button("오늘") {
                        withAnimation(.snappy(duration: 0.2)) {
                            offset = 0
                            model.selectedDay = nil
                        }
                    }
                        .buttonStyle(.plain)
                        .font(.pd(11.5, .semibold))
                        .foregroundStyle(palette.strong)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(palette.soft))
                }
                Spacer()
                ModeSwitch(month: isWide ? $model.monthViewWide : $model.monthView)
                    .onChange(of: month) { _, _ in offset = 0 }
                IconButton("chevron.left", size: 10, label: month ? "이전 달" : "이전 주") { withAnimation(.snappy(duration: 0.2)) { offset -= 1 } }
                IconButton("chevron.right", size: 10, label: month ? "다음 달" : "다음 주") { withAnimation(.snappy(duration: 0.2)) { offset += 1 } }
            }

            if month {
                monthGrid(anchor, today: today, counts: counts)
            } else {
                HStack(spacing: 0) {
                    ForEach((0..<7).map { anchor.adding(days: $0) }, id: \.self) { day in
                        cell(day, today: today, counts: counts, size: 32)
                    }
                }
            }
        }
        .onChange(of: clock.today) { _, _ in offset = 0 }
    }

    /// 날짜별 점: 거른 태그·검색에 맞는 할 일만, 반복하는 일은 다음 회차들까지
    private func dots(from start: Date, days: Int) -> [Date: Priority] {
        var counts: [Date: Priority] = [:]
        for todo in store.pending where todo.due != nil && model.matches(todo) {
            counts[todo.dueDay!] = max(counts[todo.dueDay!] ?? .none, todo.priority)
        }
        for (todo, at) in model.repeatOccurrences(from: start, to: start.adding(days: days)) where model.matches(todo) {
            counts[at.dayStart] = max(counts[at.dayStart] ?? .none, todo.priority)
        }
        return counts
    }

    private func monthGrid(_ month: Date, today: Date, counts: [Date: Priority]) -> some View {
        let lead = month.mondayIndex
        let length = cal.range(of: .day, in: .month, for: month)?.count ?? 30
        let rows = Int((Double(lead + length) / 7).rounded(.up))

        return VStack(spacing: 2) {
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    Text(String(weekdayChars[i]))
                        .font(.pd(11, .medium))
                        .foregroundStyle(i == 6 ? Grey.red : Grey.g500)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 2)
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { column in
                        let n = row * 7 + column - lead
                        if n >= 0 && n < length {
                            cell(month.adding(days: n), today: today, counts: counts, size: 28, showsWeekday: false)
                        } else {
                            Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                        }
                    }
                }
            }
        }
    }

    private func cell(_ day: Date, today: Date, counts: [Date: Priority], size: CGFloat, showsWeekday: Bool = true) -> some View {
        DayCell(
            day: day,
            isToday: day == today,
            isSelected: model.selectedDay == day,
            topPriority: counts[day],
            hasEvents: model.showCalendar && !feed.events(on: day).isEmpty,
            size: size,
            showsWeekday: showsWeekday,
            onDropTodo: { id in withAnimation(.snappy(duration: 0.25)) { store.move(id, to: day) } }
        )
        .frame(maxWidth: .infinity)
        .onTapGesture {
            withAnimation(.snappy(duration: 0.2)) {
                model.selectedDay = model.selectedDay == day ? nil : day
            }
        }
    }

    private func monthTitle(_ date: Date, today: Date) -> String {
        let sameYear = cal.component(.year, from: date) == cal.component(.year, from: today)
        return date.formatted(sameYear ? .dateTime.month(.wide).locale(DueText.ko) : .dateTime.year().month(.wide).locale(DueText.ko))
    }
}

/// 토스식 둘 중 하나 고르기
struct ModeSwitch: View {
    @Binding var month: Bool

    var body: some View {
        HStack(spacing: 0) {
            segment("주", on: !month) { month = false }
            segment("월", on: month) { month = true }
        }
        .padding(2)
        .background(Capsule().fill(Grey.g100))
    }

    private func segment(_ text: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: { withAnimation(.snappy(duration: 0.2)) { action() } }) {
            Text(text)
                .font(.pd(11.5, .semibold))
                .foregroundStyle(on ? Grey.g900 : Grey.g500)
                .frame(width: 26, height: 20)
                .background(Capsule().fill(on ? Color.white : Color.clear).shadow(color: .black.opacity(on ? 0.08 : 0), radius: 2, y: 1))
        }
        .buttonStyle(.plain)
    }
}

struct DayCell: View {
    @Environment(\.palette) private var palette
    let day: Date
    let isToday: Bool
    let isSelected: Bool
    /// 그날 할 일 중 가장 높은 우선순위. 할 일이 없으면 nil
    let topPriority: Priority?
    let hasEvents: Bool
    var size: CGFloat = 32
    var showsWeekday = true
    /// 할 일을 끌어다 놓으면 그날로 옮긴다.
    var onDropTodo: ((UUID) -> Void)?
    @State private var dropping = false

    var body: some View {
        VStack(spacing: showsWeekday ? 4 : 2) {
            if showsWeekday {
                Text(day.formatted(.dateTime.weekday(.narrow).locale(DueText.ko)))
                    .font(.pd(11, .medium))
                    .foregroundStyle(day.mondayIndex == 6 ? Grey.red : Grey.g500)
            }
            Text("\(cal.component(.day, from: day))")
                .font(.pd(size > 30 ? 15 : 13, isToday || isSelected ? .bold : .semibold))
                .monospacedDigit()
                .foregroundStyle(isSelected ? palette.onAccent : isToday ? palette.strong : Grey.g800)
                .frame(width: size, height: size)
                .background(Circle().fill(isSelected ? palette.accent : dropping || isToday ? palette.soft : Color.clear))
                .scaleEffect(dropping ? 1.15 : 1)
                .animation(.snappy(duration: 0.15), value: dropping)
            Circle()
                .fill(dotColor)
                .frame(width: 4, height: 4)
                .opacity(topPriority != nil || hasEvents ? 1 : 0)
        }
        .contentShape(Rectangle())
        .onDrop(of: [.text], isTargeted: $dropping) { providers in
            guard let provider = providers.first, let onDropTodo else { return false }
            _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                guard let text = object as? String, let id = UUID(uuidString: text) else { return }
                Task { @MainActor in onDropTodo(id) }
            }
            return true
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(DueText.fullDay(day) + (topPriority != nil ? ", 할 일 있음" : "") + (isToday ? ", 오늘" : ""))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var dotColor: Color {
        switch topPriority {
        case .high?, .medium?: topPriority!.color
        case .some: palette.strong
        case nil: Grey.g300
        }
    }
}

struct SearchBar: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: TodoStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            field
            let tags = store.recentTags(limit: 8)
            if !tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(tags, id: \.self) { tag in
                            QuickChip(text: "#\(tag)", on: model.tagFilter == tag) {
                                withAnimation(.snappy(duration: 0.2)) { model.tagFilter = model.tagFilter == tag ? nil : tag }
                            }
                        }
                    }
                }
            }
        }
    }

    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Grey.g500)
            InputField(
                placeholder: "제목·메모·태그 검색",
                fontSize: 13.5,
                focusOnAppear: true,
                focusTrigger: .focusSearchField,
                onChange: { model.query = $0 },
                // Return·↓로 결과의 첫 줄로(키보드로 바로 끝내기·펼치기)
                onSubmit: { _ in
                    _ = model.enterList(1)
                    return false
                },
                onCancel: { model.closeSearch() },
                onMoveVertical: { model.enterList($0) }
            )
            .frame(maxWidth: .infinity)
            IconButton("xmark", size: 9, label: "검색 닫기") { model.closeSearch() }
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Grey.g100))
    }
}

struct SettingsMenu: View {
    @EnvironmentObject private var store: TodoStore
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var feed: CalendarFeed

    var body: some View {
        // 자주 쓰는 동작만. 한 번 정하면 끝나는 설정은 설정 창(⌘,)으로.
        MenuButton(width: 264, entries: entries) {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Grey.g500)
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .fixedSize()
        .accessibilityLabel("메뉴")
    }

    private func entries() -> [MenuEntry] {
        var list: [MenuEntry] = []
        if feed.denied && (model.showCalendar || model.calendarSync) || Alerts.shared.denied && model.notify {
            list.append(.item(MenuItem(title: "권한이 꺼져 있어요", emoji: "⚠️", subtitle: "설정에서 허용하기") { SettingsController.shared.show() }))
            list.append(.divider)
        }
        // 되돌릴 게 있을 때만(흐린 '되돌릴 일이 없어요'가 첫 줄이면 고장 난 것처럼 보인다)
        if let label = store.undoLabel {
            list.append(.item(MenuItem(title: "되돌리기", emoji: "↩️", subtitle: label, detail: "⌘Z") {
                withAnimation(.snappy(duration: 0.25)) { store.undo() }
            }))
        }
        if let redo = store.redoStack.last {
            list.append(.item(MenuItem(title: "다시 하기", emoji: "↪️", subtitle: redo.label, detail: "⌘⇧Z") {
                withAnimation(.snappy(duration: 0.25)) { store.redo() }
            }))
        }
        if store.recentHistory.count > 1 {
            list.append(.page(MenuPage(title: "되돌리기 기록", emoji: "🕘", detail: "\(store.recentHistory.count)단계") {
                store.recentHistory.enumerated().map { i, label in
                    .item(MenuItem(title: label, subtitle: i == 0 ? "방금" : "여기까지 \(i + 1)단계 되돌리기") {
                        withAnimation(.snappy(duration: 0.25)) { store.undo(steps: i + 1) }
                    })
                }
            }))
        }
        if store.undoLabel != nil || !store.redoStack.isEmpty { list.append(.divider) }

        list.append(.item(MenuItem(title: model.isInFront ? "뒤로 보내기" : "앞으로 가져오기",
                                   emoji: model.isInFront ? "⬇️" : "⬆️",
                                   subtitle: model.isInFront ? "바탕화면에 붙여 두기" : "다른 창 위에 띄우기") { model.toggleFront() }))
        list.append(.item(MenuItem(title: "지금 작게 숨기기", emoji: "🫥", subtitle: "누르면 다시 펼쳐져요") { PanelController.shared.tuck() }))
        list.append(.divider)

        list.append(.item(MenuItem(title: "최근 삭제한 항목", emoji: "🗑️", detail: store.trash.isEmpty ? nil : "\(store.trash.count)") {
            model.ensureListVisible()
            withAnimation(.snappy(duration: 0.2)) { model.showTrash = true }
        }))
        list.append(.divider)
        list.append(.chips("쉴 때 불투명도", OpacityLevel.all.map { level in
            MenuChip(label: level.label, on: abs(model.idleOpacity - level.value) < 0.01) { model.idleOpacity = level.value }
        }))
        list.append(.item(MenuItem(title: "안 쓸 때 작게 숨기기", emoji: "⏱️",
                                   subtitle: model.collapseDelay >= 60 ? "마우스가 떠나고 1분 뒤" : "마우스가 떠나고 \(Int(model.collapseDelay))초 뒤", checked: model.autoCollapse) { model.autoCollapse.toggle() }))
        list.append(.divider)
        list.append(.item(MenuItem(title: "설정", emoji: "⚙️", detail: "⌘,") { SettingsController.shared.show() }))
        list.append(.item(MenuItem(title: "완전히 감추기", emoji: "🙈", detail: "⌃⌥D") { PanelController.shared.hideWithHint() }))
        list.append(.item(MenuItem(title: "종료", icon: "power") { NSApp.terminate(nil) }))
        return list
    }
}

// MARK: - 목록

struct TodoListView: View {
    @EnvironmentObject private var store: TodoStore
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var clock: Clock
    @EnvironmentObject private var feed: CalendarFeed

    var body: some View {
        if model.viewMode == .timeline && !model.searching && model.tagFilter == nil {
            TimelineListView()
        } else {
            list
        }
    }

    @ViewBuilder private var list: some View {
        let (sections, done) = model.layout(now: clock.now)
        let topID = sections.first?.id

        if sections.isEmpty && done.isEmpty {
            EmptyStateView(kind: emptyKind)
        } else {
            ScrollViewReader { proxy in
                List {
                    ForEach(sections) { section in
                        if section.showsHeader {
                            SectionHeaderRow(
                                emoji: section.emoji,
                                title: section.title,
                                count: section.todos.count,
                                tint: section.tint,
                                actionTitle: actionTitle(section.id),
                                action: { action(section.id, visible: Set(section.todos.map(\.id))) }
                            )
                            .plainRow()
                        }
                        ForEach(section.events) { event in
                            EventRow(event: event).plainRow()
                        }
                        ForEach(section.todos) { todo in
                            TodoRow(todo: todo, showsDate: section.showsDates).plainRow()
                        }
                        .onMove { store.reorder(section.todos.map(\.id), from: $0, to: $1) }
                    }

                    if !done.isEmpty {
                        FinishedHeader(ids: Set(done.map(\.id)), expanded: $model.showFinished).plainRow()
                        if model.showFinished {
                            ForEach(done) { todo in
                                TodoRow(todo: todo).plainRow()
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .environment(\.defaultMinListRowHeight, 1)
                .onChange(of: model.cursorID) { _, id in
                    guard let id else { return }
                    // 펼친 항목은 길어서, 가운데에 두어야 끝까지 보인다.
                    withAnimation(.snappy(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) }
                }
                .onChange(of: model.expandedID) { _, id in
                    guard let id else { return }
                    // 아래쪽 항목을 펼치면 펼친 칸이 화면 밖으로 나가지 않게
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        withAnimation(.snappy(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) }
                    }
                }
                .onChange(of: model.scrollTarget) { _, id in
                    guard let id else { return }
                    // 방금 추가한 할 일이 화면 밖(아래 '날짜 없음' 등)에 들어가도 보이게
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        withAnimation(.snappy(duration: 0.25)) { proxy.scrollTo(id, anchor: .center) }
                        model.scrollTarget = nil
                    }
                }
                // 맨 위에 새 묶음이 끼어들면 목록이 보던 줄을 붙잡아 새 묶음이 화면 위로 밀린다.
                // 맨 위 묶음이 바뀔 때만 목록을 새로 그려서 늘 맨 위부터 보이게 한다.
                .id(topID ?? "none")
            }
        }
    }

    private func actionTitle(_ id: String) -> String? {
        switch id {
        case "day": "전체 보기"
        case "overdue": "오늘로 옮기기"
        default: nil
        }
    }

    private func action(_ id: String, visible: Set<UUID>) {
        withAnimation(.snappy(duration: 0.25)) {
            // 태그·검색 필터가 켜져 있으면 보이는 지난 일만 옮긴다.
            if id == "overdue" { store.moveOverdueToToday(only: visible) } else { model.selectedDay = nil }
        }
    }

    private var emptyKind: EmptyStateView.Kind {
        if model.searching && !model.query.isEmpty || model.tagFilter != nil { return .noMatch }
        if let day = model.selectedDay { return .emptyDay(day) }
        return store.items.isEmpty ? .welcome : .allDone
    }
}

struct SectionHeaderRow: View {
    let emoji: String
    let title: String
    let count: Int
    var tint: Color?
    var actionTitle: String?
    var action: () -> Void = {}

    var body: some View {
        HStack(spacing: 6) {
            Emoji(emoji, size: 14)
            Text(title)
                .font(.pd(14, .bold))
                .foregroundStyle(tint ?? Grey.g800)
            if count > 0 {
                Text("\(count)")
                    .font(.pd(14, .semibold))
                    .foregroundStyle(Grey.g400)
            }
            Spacer()
            if let actionTitle {
                Button(actionTitle, action: action)
                    .buttonStyle(.plain)
                    .font(.pd(12.5, .medium))
                    .foregroundStyle(Grey.g500)
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 16)
        .padding(.bottom, 4)
    }
}

struct FinishedHeader: View {
    @EnvironmentObject private var store: TodoStore
    /// 지금 보이는 완료 항목(필터가 켜져 있으면 그것만 지운다)
    let ids: Set<UUID>
    var count: Int { ids.count }
    @Binding var expanded: Bool

    var body: some View {
        HStack(spacing: 6) {
            Emoji("✅", size: 14)
            Text("완료")
                .font(.pd(14, .bold))
                .foregroundStyle(Grey.g800)
            Text("\(count)")
                .font(.pd(14, .semibold))
                .foregroundStyle(Grey.g400)
            Spacer()
            HStack(spacing: 12) {
                Button(expanded ? "접기" : "펼치기") {
                    withAnimation(.snappy(duration: 0.25)) { expanded.toggle() }
                }
                Button("지우기") { store.clearFinished(ids: ids) }
            }
            .buttonStyle(.plain)
            .font(.pd(12.5, .medium))
            .foregroundStyle(Grey.g500)
        }
        .padding(.horizontal, 10)
        .padding(.top, 16)
        .padding(.bottom, 4)
    }
}

struct EventRow: View {
    @EnvironmentObject private var store: TodoStore
    @EnvironmentObject private var model: AppModel
    let event: CalEvent

    /// 반복하는 일의 다음 회차로 만든 줄이면 그 할 일의 id
    private var repeatID: UUID? {
        event.eventID.hasPrefix("repeat:") ? UUID(uuidString: String(event.eventID.dropFirst(7))) : nil
    }
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            RoundedRectangle(cornerRadius: 2)
                .fill(event.color)
                .frame(width: 4, height: 16)
                .frame(width: 20)
            Text(event.title)
                .font(.pd(14, .medium))
                .foregroundStyle(Grey.g600)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(event.allDay ? "종일" : DueText.time(event.start))
                .font(.pd(12, .medium))
                .monospacedDigit()
                .foregroundStyle(Grey.g400)
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(hovering ? Grey.g100.opacity(0.7) : Color.clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: open)
        .help(repeatID != nil ? "반복 회차 · 눌러서 원래 할 일 보기" : "캘린더 일정 · 눌러서 캘린더에서 열기")
        .cardMenu(width: 220) {
            repeatID == nil ? [
                .item(MenuItem(title: "캘린더에서 열기", emoji: "📅", action: openInCalendar)),
                .item(MenuItem(title: "할 일로 만들기", emoji: "📋") { withAnimation(.snappy(duration: 0.25)) { store.add(event: event) } }),
            ] : [
                .item(MenuItem(title: "원래 할 일 보기", emoji: "🔁", action: open)),
            ]
        }
    }

    private func open() {
        if let repeatID { return withAnimation(.snappy(duration: 0.2)) { model.reveal(repeatID) } }
        openInCalendar()
    }

    private func openInCalendar() {
        let id = event.eventID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? event.eventID
        if Sandbox.active { return Sandbox.note("캘린더 앱에서 일정 열기") }
        if let url = URL(string: "ical://ekevent/\(id)?method=show&options=more"), NSWorkspace.shared.open(url) { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app"))
    }
}

struct EmptyStateView: View {
    enum Kind {
        case welcome, allDone, noMatch
        case emptyDay(Date)
    }

    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var clock: Clock
    @Environment(\.palette) private var palette
    let kind: Kind

    var body: some View {
        VStack(spacing: 8) {
            switch kind {
            case .welcome:
                Emoji("🌿", size: 40)
                Text("아직 할 일이 없어요")
                    .font(.pd(15, .bold))
                    .foregroundStyle(Grey.g800)
                Text("아래에 말하듯 적거나, 어디서든 ⌃⌥T")
                    .font(.pd(13, .medium))
                    .foregroundStyle(Grey.g500)
            case .allDone:
                Emoji("🎉", size: 44)
                Text("남은 할 일이 없어요")
                    .font(.pd(15, .bold))
                    .foregroundStyle(Grey.g800)
            case .noMatch:
                Emoji("🔍", size: 44)
                Text("찾는 할 일이 없어요")
                    .font(.pd(15, .bold))
                    .foregroundStyle(Grey.g800)
            case .emptyDay(let day):
                Emoji("🏖️", size: 44)
                Text("\(DueText.day(day, now: clock.now)) 할 일이 없어요")
                    .font(.pd(15, .bold))
                    .foregroundStyle(Grey.g800)
                Text("아래에 적으면 이 날짜로 들어가요")
                    .font(.pd(13, .medium))
                    .foregroundStyle(Grey.g500)
                Button("전체 보기") { withAnimation(.snappy(duration: 0.2)) { model.selectedDay = nil } }
                    .buttonStyle(.plain)
                    .font(.pd(13, .semibold))
                    .foregroundStyle(palette.onAccent)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(palette.accent))
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 18)
    }
}

// MARK: - 입력

struct AddBar: View {
    @EnvironmentObject private var store: TodoStore
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var clock: Clock
    @Environment(\.palette) private var palette
    @Environment(\.isWide) private var isWide
    @State private var focused = false
    @State private var preview: ParsedTodo?
    @State private var dropping = false
    /// 같은 할 일이 이미 있을 때 한 번 막은 글. 한 번 더 Enter면 그래도 추가한다.
    @State private var confirmedDuplicate: String?
    /// 여러 줄을 붙여넣었을 때 원문. 입력칸엔 한 줄로 이어 넣고, 원하면 '줄마다 따로'로 나눠 넣는다.
    @State private var pasted: String?

    var body: some View {
        let duplicate = preview.map { store.hasPending(title: $0.title) } ?? false
        let clash: [String] = {
            guard let preview, preview.hasTime, let due = preview.due else { return [] }
            return model.conflicts(start: due, minutes: preview.minutes)
        }()

        VStack(alignment: .leading, spacing: 10) {
            if let pasted, !model.draft.isEmpty, case let count = TodoParser.parseLines(pasted, defaultDay: model.selectedDay).count, count > 1 {
                HStack(spacing: 6) {
                    Text("여러 줄을 한 할 일로 이었어요")
                        .font(.pd(11.5, .semibold))
                        .foregroundStyle(Grey.g500)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button {
                        let list = TodoParser.parseLines(pasted, defaultDay: model.selectedDay)
                        withAnimation(.snappy(duration: 0.25)) { store.addMany(list) }
                        self.pasted = nil
                        NotificationCenter.default.post(name: .insertIntoAddField, object: nil, userInfo: ["text": "", "replace": true])
                    } label: {
                        Text("줄마다 따로 \(count)개")
                            .font(.pd(11.5, .bold))
                            .foregroundStyle(palette.strong)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(palette.soft))
                            .fixedSize()
                    }
                    .buttonStyle(.plain)
                    .help("붙여넣은 줄을 하나씩 따로 추가")
                }
            }
            if let preview, preview.hasExtras || duplicate || !clash.isEmpty {
                HStack(spacing: 6) {
                    if preview.hasExtras { PreviewChips(parsed: preview, now: clock.now) }
                    if duplicate {
                        Text(confirmedDuplicate == model.draft ? "이미 있어요 · Enter를 한 번 더 누르면 추가" : "이미 있는 할 일이에요")
                            .font(.pd(11.5, .semibold))
                            .foregroundStyle(Color(hex: 0xFE9800))
                            .fixedSize()
                    }
                    if let first = clash.first {
                        Text("⚠︎ 겹침: \(first)\(clash.count > 1 ? " 외 \(clash.count - 1)개" : "")")
                            .font(.pd(11.5, .semibold))
                            .foregroundStyle(Color(hex: 0xFE9800))
                            .lineLimit(1)
                            .help("시간이 겹쳐요: " + clash.joined(separator: ", "))
                    }
                }
            }
            if focused, let preview {
                SuggestionChips(parsed: preview, recentTags: store.recentTags())
            }
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(focused ? palette.accent : Grey.g300)
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(focused ? palette.onAccent : Color.white)
                }
                .frame(width: 20, height: 20)
                InputField(
                    text: model.draft,
                    placeholder: placeholder,
                    fontSize: 14.5,
                    focusTrigger: .focusAddField,
                    insertTrigger: .insertIntoAddField,
                    onFocusChange: { focused = $0 },
                    onChange: { text in
                        model.draft = text
                        if text.isEmpty { pasted = nil }
                        preview = text.trimmingCharacters(in: .whitespaces).isEmpty ? nil : parse(text)
                    },
                    onSubmit: { text in
                        let parsed = parse(text)
                        // 같은 일이 이미 있으면 첫 Enter는 알려 주기만(덜렁 두 번 적는 일이 많아서)
                        if store.hasPending(title: parsed.title) && confirmedDuplicate != text {
                            confirmedDuplicate = text
                            NSSound.beep()
                            return false
                        }
                        confirmedDuplicate = nil
                        pasted = nil
                        let hidden = !model.matches(Todo(parsed: parsed))
                        withAnimation(.snappy(duration: 0.25)) {
                            if let id = store.add(parsed, hidden: hidden), !hidden { model.scrollTarget = id }
                        }
                        model.draft = ""
                        preview = nil
                        return true
                    },
                    // Esc는 쓰던 글을 남기고 키보드만 돌려준다
                    onCancel: {
                        PanelController.shared.releaseFocus()
                    },
                    // 여러 줄은 한 줄로 이어 입력칸에(고쳐서 Enter면 할 일 하나). 나누려면 위의 '줄마다 따로'.
                    onPasteLines: { text in
                        guard takePasted(text) else { return false }
                        return true
                    },
                    clearOnCancel: false,
                    // ↑로 바로 위 목록의 마지막 줄, ↓로 첫 줄
                    onMoveVertical: { model.enterList($0) }
                )
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(dropping ? palette.soft : Grey.g100))
        .overlay {
            if dropping {
                Text("놓으면 할 일로 추가돼요")
                    .font(.pd(13, .bold))
                    .foregroundStyle(palette.strong)
            }
        }
        // 다른 앱에서 글이나 링크를 끌어다 놓으면 할 일로
        .onDrop(of: [.url, .text], isTargeted: $dropping) { providers in
            acceptDrop(providers)
        }
        .animation(.snappy(duration: 0.15), value: preview?.hasExtras)
        .animation(.snappy(duration: 0.15), value: focused && preview != nil)
    }

    private var placeholder: String {
        if let day = model.selectedDay { return "\(DueText.day(day, now: clock.now)) 할 일을 적어 보세요" }
        // 넓을 땐 적는 법도 함께
        return isWide ? "할 일을 적어 보세요 · 예) 금요일 3시 면접 !1 #취업" : "할 일을 적어 보세요"
    }

    private func parse(_ text: String) -> ParsedTodo {
        TodoParser.parse(text, now: Date(), defaultDay: model.selectedDay)
    }

    private func acceptDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        let store = self.store
        let day = model.selectedDay
        if provider.canLoadObject(ofClass: URL.self) {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.scheme?.hasPrefix("http") == true else { return }
                Task { @MainActor in
                    var parsed = TodoParser.parse("링크 확인 · \(url.host ?? "링크")", defaultDay: day)
                    parsed.note = url.absoluteString
                    withAnimation(.snappy(duration: 0.25)) { store.addMany([parsed]) }
                }
            }
            return true
        }
        if provider.canLoadObject(ofClass: NSString.self) {
            _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                guard let text = object as? String else { return }
                Task { @MainActor in
                    // 이 앱의 할 일을 끌어온 것(속 id)은 무시
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let id = UUID(uuidString: trimmed), store.items.contains(where: { $0.id == id }) { return }
                    // 끌어다 놓은 글도 붙여넣기처럼 입력칸에 한 줄로(바로 여러 개로 쪼개지 않게)
                    if !takePasted(text) {
                        NotificationCenter.default.post(name: .insertIntoAddField, object: nil, userInfo: ["text": trimmed])
                    }
                }
            }
            return true
        }
        return false
    }

    /// 여러 줄 글을 입력칸에 한 줄로 이어 넣는다. 한 줄이면 false.
    private func takePasted(_ text: String) -> Bool {
        let lines = TodoParser.plainLines(text)
        guard lines.count > 1 else { return false }
        pasted = text
        NotificationCenter.default.post(name: .insertIntoAddField, object: nil, userInfo: ["text": lines.joined(separator: " ")])
        return true
    }
}

/// 적는 중에 빠진 것(날짜·우선순위·자주 쓰는 태그)을 한 번에 붙이는 칩
struct SuggestionChips: View {
    let parsed: ParsedTodo
    let recentTags: [String]

    var body: some View {
        let items = suggestions
        if !items.isEmpty {
            // 칩이 많아도 위젯 폭을 밀어내지 않게 옆으로 넘긴다
            ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(items, id: \.token) { item in
                    Button {
                        NotificationCenter.default.post(name: .insertIntoAddField, object: nil, userInfo: ["text": item.token])
                    } label: {
                        HStack(spacing: 2) {
                            Image(systemName: "plus").font(.system(size: 8, weight: .heavy))
                            Text(item.label)
                        }
                        .font(.pd(11.5, .semibold))
                        .foregroundStyle(Grey.g500)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.white.opacity(0.7)))
                        .fixedSize()
                    }
                    .buttonStyle(.plain)
                    .help("'\(item.token)' 붙이기")
                }
            }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var suggestions: [(label: String, token: String)] {
        var list: [(label: String, token: String)] = []
        if parsed.due == nil {
            list += [("오늘", "오늘"), ("내일", "내일"), ("다음 주 월", "다음 주 월요일")]
        }
        if parsed.priority == .none {
            list.append(("높음", "!1"))
        }
        for tag in recentTags where !parsed.tags.contains(tag) {
            list.append(("#\(tag)", "#\(tag)"))
        }
        return Array(list.prefix(6))
    }
}

/// 입력하는 동안 무엇을 알아들었는지 칩으로 보여 준다.
struct PreviewChips: View {
    let parsed: ParsedTodo
    let now: Date

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 6) {
            if let due = parsed.due {
                // 오늘·내일도 실제 날짜를 같이(새벽에 '내일'이 언제인지 헷갈리지 않게)
                PreviewChip(emoji: "📅", text: DueText.dayWithDate(due, now: now))
                if parsed.hasTime { PreviewChip(emoji: "⏰", text: DueText.time(due, minutes: parsed.minutes)) }
            }
            if let label = parsed.repeatLabel { PreviewChip(icon: "repeat", text: label) }
            if parsed.priority != .none {
                PreviewChip(icon: "flag.fill", text: parsed.priority.label, tint: parsed.priority.color)
            }
            ForEach(parsed.tags, id: \.self) { PreviewChip(text: "#\($0)") }
        }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PreviewChip: View {
    var emoji: String?
    var icon: String?
    let text: String
    var tint: Color?

    var body: some View {
        HStack(spacing: 4) {
            if let emoji { Emoji(emoji, size: 11) }
            if let icon { Image(systemName: icon).font(.system(size: 10, weight: .bold)).foregroundStyle(tint ?? Grey.g700) }
            Text(text)
        }
        .font(.pd(12, .semibold))
        .foregroundStyle(Grey.g700)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Capsule().fill(Color.white))
        .fixedSize()
    }
}

/// 최근 삭제한 항목: 지우거나 정리한 일을 30일 동안 보관하고 복원한다.
struct TrashView: View {
    @EnvironmentObject private var store: TodoStore
    @EnvironmentObject private var model: AppModel
    @State private var confirmEmpty = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Emoji("🗑️", size: 14)
                Text("최근 삭제한 항목")
                    .font(.pd(14, .bold))
                    .foregroundStyle(Grey.g800)
                Text("\(store.trash.count)")
                    .font(.pd(14, .semibold))
                    .foregroundStyle(Grey.g400)
                Spacer()
                Button("닫기") { withAnimation(.snappy(duration: 0.2)) { model.showTrash = false } }
                    .buttonStyle(.plain)
                    .font(.pd(12.5, .medium))
                    .foregroundStyle(Grey.g500)
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            Text("지우거나 정리한 일을 30일 동안 보관해요. ‘복원’을 누르면 목록으로 돌아가요.")
                .font(.pd(12, .medium))
                .foregroundStyle(Grey.g500)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 18)
                .padding(.top, 4)
                .padding(.bottom, 4)

            if store.trash.isEmpty {
                VStack(spacing: 8) {
                    Emoji("✨", size: 40)
                    Text("비어 있어요")
                        .font(.pd(15, .bold))
                        .foregroundStyle(Grey.g800)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(groups, id: \.day) { group in
                            Text(dayTitle(group.day))
                                .font(.pd(12.5, .bold))
                                .foregroundStyle(Grey.g500)
                                .padding(.horizontal, 10)
                                .padding(.top, 12)
                                .padding(.bottom, 2)
                            ForEach(group.entries) { entry in
                                TrashRow(entry: entry)
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
                HStack {
                    Spacer()
                    Button(confirmEmpty ? "한 번 더 누르면 모두 지워요" : "비우기") {
                        if confirmEmpty {
                            withAnimation(.snappy(duration: 0.2)) { store.emptyTrash() }
                            confirmEmpty = false
                        } else {
                            confirmEmpty = true
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.pd(12.5, .semibold))
                    .foregroundStyle(Grey.red)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
            }
        }
        .onDisappear { confirmEmpty = false }
    }

    private var groups: [(day: Date, entries: [TrashedTodo])] {
        Dictionary(grouping: store.trash, by: { $0.removedAt.dayStart })
            .map { (day: $0.key, entries: $0.value.sorted { $0.removedAt > $1.removedAt }) }
            .sorted { $0.day > $1.day }
    }

    private func dayTitle(_ day: Date) -> String {
        DueText.short(day, now: Date()) + " 지움"
    }
}

struct TrashRow: View {
    @EnvironmentObject private var store: TodoStore
    @Environment(\.palette) private var palette
    let entry: TrashedTodo
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                tossText(entry.todo.title, size: 14)
                    .font(.pd(14, .medium))
                    .foregroundStyle(Grey.g700)
                    .lineLimit(2)
                Text(meta)
                    .font(.pd(12, .medium))
                    .foregroundStyle(Grey.g400)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button("복원") { withAnimation(.snappy(duration: 0.25)) { store.restore(entry) } }
                .buttonStyle(.plain)
                .font(.pd(12.5, .bold))
                .foregroundStyle(palette.onAccent)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(palette.accent))
                .fixedSize()
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(hovering ? Grey.g100.opacity(0.7) : Color.clear))
        .onHover { hovering = $0 }
    }

    private var meta: String {
        var parts = [entry.reason.label, DueText.time(entry.removedAt)]
        if let due = entry.todo.due {
            parts.append(DueText.short(due, now: Date()) + (entry.todo.hasTime ? " " + DueText.time(due) : "") + " 마감")
        }
        return parts.joined(separator: " · ")
    }
}

/// 다른 앱에서 날짜가 적힌 글을 복사하면 뜨는 제안
struct ClipSuggestionBar: View {
    @EnvironmentObject private var store: TodoStore
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var clock: Clock
    @Environment(\.palette) private var palette

    var body: some View {
        if let first = model.clipSuggestion.first {
            let count = model.clipSuggestion.count
            HStack(spacing: 10) {
                Emoji("📋", size: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(count == 1 ? "복사한 일정" : "복사한 일정 \(count)개")
                        .font(.pd(11.5, .medium))
                        .foregroundStyle(Grey.g600)
                        .lineLimit(1)
                    Text(summary(first) + (count > 1 ? " 외 \(count - 1)개" : ""))
                        .font(.pd(13, .bold))
                        .foregroundStyle(Grey.g900)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Button(count == 1 ? "추가" : "모두 추가") {
                    withAnimation(.snappy(duration: 0.25)) {
                        store.addMany(model.clipSuggestion)
                        model.clipSuggestion = []
                    }
                }
                .buttonStyle(.plain)
                .font(.pd(12.5, .bold))
                .foregroundStyle(palette.onAccent)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(palette.accent))
                .fixedSize()
                IconButton("xmark", size: 9) {
                    withAnimation(.snappy(duration: 0.2)) { model.clipSuggestion = [] }
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, 4)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(palette.soft))
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func summary(_ parsed: ParsedTodo) -> String {
        guard let due = parsed.due else { return parsed.title }
        let time = parsed.hasTime ? " " + DueText.time(due, minutes: parsed.minutes) : ""
        return "\(parsed.title) · \(DueText.day(due, now: clock.now))\(time)"
    }
}

struct ToastView: View {
    @EnvironmentObject private var store: TodoStore
    @Environment(\.palette) private var palette

    var body: some View {
        if let toast = store.toast {
            HStack(spacing: 8) {
                Emoji(toast.emoji, size: 15)
                Text(toast.message)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if toast.undoable && store.history.count == toast.historyCount {
                    Button("되돌리기") { store.undo() }
                        .buttonStyle(.plain)
                        .font(.pd(13, .bold))
                        .foregroundStyle(palette.toastAction)
                }
            }
            .font(.pd(13, .medium))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Grey.g900.opacity(0.94)))
            .contentShape(Rectangle())
            .onHover { store.toastHovering = $0 }
            .onTapGesture { store.dismissToast() }
            .help("누르면 닫혀요")
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

// MARK: - 작게 숨기

/// 안 쓸 때의 작은 네모: 오늘 남은 개수만. 누르면 펼치고, 끌면 옮긴다.
struct TuckedView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: TodoStore
    @EnvironmentObject private var clock: Clock
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    /// 마우스가 실제로 위에 있는지(펼치기는 잠깐 기다렸다가)
    @State private var pointerInside = false
    /// 숨을 때 아이콘이 톡 내려앉는 연출
    @State private var landed = false
    /// 숫자가 바뀌면 배지가 통 튄다
    @State private var bump = false
    /// 밀어서 완료하는 중인 카드와 민 거리
    @State private var swipeID: UUID?
    @State private var swipeX: CGFloat = 0

    static let cardWidth: CGFloat = 232
    static let cardHeight: CGFloat = 54
    static let gap: CGFloat = 6
    static let maxShown = 3
    static let iconSize: CGFloat = 62
    /// 펼친 카드 위 잡는 손잡이 높이(끌어서 창 옮기기)
    static let handleHeight: CGFloat = 18
    /// 마우스를 올리고 펼치기까지(그 전에 누르고 끌면 아이콘째 옮겨진다)
    static let openDelay: TimeInterval = 0.25

    /// 카드로 보일 할 일: 오늘(지난 일 포함) → 다가오는 일 → 날짜 없는 일
    static func items(_ store: TodoStore, now: Date) -> [Todo] {
        let today = store.ordered(store.dueByToday(now: now))
        let upcoming = store.ordered(store.pending.filter { ($0.dueDay ?? .distantPast) > now.dayStart })
        let undated = store.ordered(store.pending.filter { $0.dueDay == nil })
        return today + upcoming + undated
    }

    var body: some View {
        let items = Self.items(store, now: clock.now)
        let today = store.dueByToday(now: clock.now).count
        let open = hovering && !items.isEmpty
        let right = PanelController.shared.tuckedOnRight

        ZStack(alignment: right ? .topTrailing : .topLeading) {
            if open {
                cards(items)
                    .transition(.opacity)
            } else {
                icon(badge: today)
                    .transition(.scale(scale: 0.85, anchor: right ? .topTrailing : .topLeading).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: right ? .topTrailing : .topLeading)
        .animation(motion(.spring(response: 0.34, dampingFraction: 0.82)), value: open)
        .onAppear {
            landed = false
            DispatchQueue.main.async { landed = true }
        }
        .onChange(of: items.map(\.id)) { _, _ in PanelController.shared.refreshTucked() }
        .onChange(of: today) { _, _ in
            bump = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { bump = false }
        }
        .onHover { inside in
            pointerInside = inside
            if inside {
                openWhenSettled()
            } else {
                hovering = false
                PanelController.shared.setTuckedHover(false)
                model.tuckedUndo = nil
            }
        }
    }

    /// 잠깐 머무르면 펼친다. 마우스를 누르고 있으면(창을 끌어 옮기는 중) 놓을 때까지 기다린다.
    private func openWhenSettled() {
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.openDelay) {
            guard pointerInside, !hovering else { return }
            if NSEvent.pressedMouseButtons & 1 != 0 { return openWhenSettled() }
            hovering = true
            PanelController.shared.setTuckedHover(true)
        }
    }

    // MARK: 평소: 아이콘 + 오늘 할 일 수 배지

    private func icon(badge: Int) -> some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .interpolation(.high)
            .frame(width: 52, height: 52)
            .shadow(color: .black.opacity(0.14), radius: 3, y: 2)
            .overlay(alignment: .topTrailing) {
                if badge > 0 {
                    Text(badge > 99 ? "99+" : "\(badge)")
                        .font(.pd(12, .bold))
                        .monospacedDigit()
                        .contentTransition(.numericText(value: Double(badge)))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5.5)
                        .frame(minWidth: 21, minHeight: 21)
                        .background(Capsule().fill(Color(hex: 0xF04452)).shadow(color: .black.opacity(0.18), radius: 2, y: 1))
                        .overlay(Capsule().stroke(.white, lineWidth: 1.5))
                        .scaleEffect(bump ? 1.3 : 1)
                        .offset(x: 5, y: -5)
                        .transition(.scale(scale: 0.3).combined(with: .opacity))
                        .animation(motion(.spring(response: 0.25, dampingFraction: 0.45)), value: bump)
                }
            }
            .animation(motion(.spring(response: 0.3, dampingFraction: 0.6)), value: badge)
            .scaleEffect(landed ? 1 : 0.8)
            .opacity(landed ? 1 : 0)
            .animation(motion(.spring(response: 0.35, dampingFraction: 0.62)), value: landed)
            .frame(width: Self.iconSize, height: Self.iconSize)
            .contentShape(Rectangle())
            .gesture(WindowDragGesture())
            .onTapGesture {
                NSCursor.arrow.set()
                PanelController.shared.untuck()
            }
            .help(badge > 0 ? "오늘 할 일 \(badge)개 · 마우스를 올려 보기 · 눌러서 펼치기" : "마이챙김 · 눌러서 펼치기")
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(badge > 0 ? "마이챙김, 오늘 할 일 \(badge)개. 눌러서 펼치기" : "마이챙김. 눌러서 펼치기")
    }

    // MARK: 마우스를 올리면: 알림처럼 펼쳐지는 카드

    private func cards(_ items: [Todo]) -> some View {
        let shown = Array(items.prefix(Self.maxShown))
        let more = items.count - shown.count
        return VStack(spacing: Self.gap) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, todo in
                card(todo)
                    .transition(.asymmetric(
                        insertion: .move(edge: .top).combined(with: .opacity),
                        removal: .move(edge: .trailing).combined(with: .opacity)
                    ))
                    .modifier(DropIn(index: index, reduceMotion: reduceMotion))
            }
            if let done = model.tuckedUndo {
                undoPill(done)
            } else if more > 0 {
                Text("\(more)개 더 · 눌러서 모두 보기")
                    .font(.pd(11, .semibold))
                    .foregroundStyle(Grey.g500)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(.white.opacity(0.92)))
                    .onTapGesture { PanelController.shared.untuck() }
            }
        }
        .animation(motion(.spring(response: 0.4, dampingFraction: 0.78)), value: shown.map(\.id))
        .padding(.horizontal, 8)
        .safeAreaInset(edge: .top, spacing: 0) { handle }
    }

    /// 펼친 카드 위 손잡이: 끌어서 위젯을 옮긴다
    private var handle: some View {
        Capsule()
            .fill(.white.opacity(0.95))
            .frame(width: 36, height: 5)
            .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
            .frame(maxWidth: .infinity)
            .frame(height: Self.handleHeight)
            .contentShape(Rectangle())
            .gesture(WindowDragGesture())
            .onHover { inside in (inside ? NSCursor.openHand : NSCursor.arrow).set() }
            .help("끌어서 옮기기")
            .accessibilityHidden(true)
    }

    private func undoPill(_ done: String) -> some View {
        Button {
            withAnimation(motion(.spring(response: 0.4, dampingFraction: 0.75))) { store.undo() }
            model.tuckedUndo = nil
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(hex: 0x15C47E))
                Text(done).lineLimit(1).foregroundStyle(Grey.g700)
                Text("되돌리기").foregroundStyle(palette.strong)
            }
            .font(.pd(11.5, .semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(.white).shadow(color: .black.opacity(0.12), radius: 4, y: 1))
        }
        .buttonStyle(PressableStyle())
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    private func card(_ todo: Todo) -> some View {
        let sub = subtitle(todo)
        let swiping = swipeID == todo.id
        return HStack(spacing: 10) {
            Button { complete(todo.id) } label: {
                ZStack {
                    Circle().stroke(todo.priority == .none ? Grey.g300 : todo.priority.color, lineWidth: 1.8)
                    if swiping && swipeX > 40 {
                        Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(palette.accent)
                    }
                }
                .frame(width: 18, height: 18)
                .contentShape(Circle())
            }
            .buttonStyle(PressableStyle())
            .help("완료")

            VStack(alignment: .leading, spacing: 2) {
                Text(todo.title)
                    .font(.pd(13.5, .semibold))
                    .foregroundStyle(Grey.g900)
                    .lineLimit(1)
                if let sub {
                    Text(sub.text)
                        .font(.pd(11.5, .medium))
                        .foregroundStyle(sub.urgent ? Grey.red : Grey.g500)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(width: Self.cardWidth, height: Self.cardHeight)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.white.opacity(0.97))
                .overlay(alignment: .leading) {
                    if todo.priority != .none {
                        Capsule().fill(todo.priority.color).frame(width: 3, height: 22).padding(.leading, 4)
                    }
                }
                .shadow(color: .black.opacity(0.12), radius: 5, y: 2)
        )
        .background(alignment: .leading) {
            if swiping && swipeX > 0 {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(hex: 0x15C47E).opacity(min(Double(swipeX) / 80, 1)))
                    .overlay(alignment: .leading) {
                        Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.white).padding(.leading, 14)
                    }
            }
        }
        .offset(x: swiping ? swipeX : 0)
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .gesture(
            DragGesture(minimumDistance: 6)
                .onChanged { value in
                    guard abs(value.translation.width) > abs(value.translation.height) else { return }
                    swipeID = todo.id
                    swipeX = max(0, value.translation.width)
                }
                .onEnded { value in
                    if swipeID == todo.id && value.translation.width > 70 {
                        complete(todo.id)
                    } else {
                        withAnimation(motion(.spring(response: 0.3, dampingFraction: 0.7))) { swipeX = 0 }
                    }
                }
        )
        .onTapGesture { open(todo.id) }
        .help(todo.title + (sub.map { " · " + $0.text } ?? "") + " · 눌러서 열기 · 오른쪽으로 밀면 완료")
        .accessibilityElement(children: .combine)
        .accessibilityLabel(todo.title + (sub.map { ", " + $0.text } ?? ""))
        .accessibilityAction(named: "완료") { complete(todo.id) }
    }

    /// 남은 시간 · 날짜. 지났으면 빨갛게.
    private func subtitle(_ todo: Todo) -> (text: String, urgent: Bool)? {
        guard let due = todo.due else { return nil }
        let now = clock.now
        if todo.hasTime {
            if due < now { return ("\(DueText.short(due, now: now)) \(DueText.time(due)) · 지남", true) }
            if let left = DueText.remaining(due, now: now) { return ("\(DueText.time(due)) · \(left.text)", left.urgent) }
            return ("\(DueText.short(due, now: now)) \(DueText.time(due))", false)
        }
        if due.dayStart < now.dayStart { return ("\(DueText.short(due, now: now)) · 지남", true) }
        return (DueText.short(due, now: now), false)
    }

    private func complete(_ id: UUID) {
        NSCursor.arrow.set()
        let title = store.items.first { $0.id == id }?.title ?? ""
        withAnimation(motion(.spring(response: 0.4, dampingFraction: 0.8))) {
            swipeX = 0
            swipeID = nil
            store.toggle(id)
            model.tuckedUndo = "‘\(title.count > 10 ? String(title.prefix(10)) + "…" : title)’ 완료"
        }
        let marker = model.tuckedUndo
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            if AppModel.shared.tuckedUndo == marker {
                withAnimation(motion(.easeOut(duration: 0.2))) { AppModel.shared.tuckedUndo = nil }
            }
        }
    }

    private func open(_ id: UUID) {
        NSCursor.arrow.set()
        PanelController.shared.untuck()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            withAnimation(.snappy(duration: 0.2)) { AppModel.shared.cursorID = id }
        }
    }

    /// '동작 줄이기'를 켠 사람에게는 움직임 없이 바로
    private func motion(_ animation: Animation) -> Animation? {
        reduceMotion ? nil : animation
    }
}

/// 카드가 위에서 차례로 떨어지며 펼쳐진다(알림이 쌓이듯)
private struct DropIn: ViewModifier {
    let index: Int
    let reduceMotion: Bool
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .offset(y: shown || reduceMotion ? 0 : -CGFloat(index + 1) * 14)
            .opacity(shown || reduceMotion ? 1 : 0)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.spring(response: 0.38, dampingFraction: 0.74).delay(0.05 * Double(index))) { shown = true }
            }
    }
}

// MARK: - 창 조작

/// 머리 오른쪽의 크기 − + (뒤로 보내기는 ⋯ 메뉴에)
struct WindowControls: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 0) {
            stepButton("minus", enabled: model.canShrink, label: "작게 ⌘−") { model.stepSize(-1) }
            stepButton("plus", enabled: model.canGrow, label: "크게 ⌘+") { model.stepSize(1) }
        }
        .padding(.horizontal, 2)
        .background(Capsule().fill(Grey.g100))
        .fixedSize()
        .padding(.trailing, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("위젯 크기")
    }

    private func stepButton(_ symbol: String, enabled: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .foregroundStyle(enabled ? Grey.g600 : Grey.g300)
        .disabled(!enabled)
        .help(label)
        .accessibilityLabel(label)
    }
}

// MARK: - 작은 부품

/// 누르면 톡 들어갔다 나온다(마이크로 애니메이션)
struct PressableStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.86 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.55), value: configuration.isPressed)
    }
}

struct IconButton: View {
    let symbol: String
    var size: CGFloat = 12
    var tint: Color?
    let action: () -> Void

    var label: String?

    init(_ symbol: String, size: CGFloat = 12, tint: Color? = nil, label: String? = nil, action: @escaping () -> Void) {
        self.symbol = symbol
        self.size = size
        self.tint = tint
        self.label = label
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .bold))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .foregroundStyle(tint ?? Grey.g500)
        .help(label ?? "")
        .accessibilityLabel(label ?? symbol)
    }
}

struct ChipLabel: View {
    @Environment(\.palette) private var palette
    var emoji: String?
    var icon: String?
    let text: String
    var on = false

    var body: some View {
        HStack(spacing: 4) {
            if let emoji { Emoji(emoji, size: 11) }
            if let icon { Image(systemName: icon).font(.system(size: 10, weight: .bold)) }
            Text(text)
        }
        .font(.pd(12, .semibold))
        .foregroundStyle(on ? palette.onAccent : Grey.g700)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Capsule().fill(on ? palette.accent : Grey.g100))
        .fixedSize()
    }
}

extension View {
    func plainRow() -> some View {
        listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 1, leading: 8, bottom: 1, trailing: 8))
    }
}
