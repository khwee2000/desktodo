import AppKit
import SwiftUI

// 보기 방식 메뉴 · 오늘 시간표 · 기록(완료 통계)

/// 머리의 보기 버튼: 날짜별 · 우선순위별 · 시간표
struct ViewModeMenu: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var palette

    var body: some View {
        MenuButton(width: 200, help: "보기: \(model.viewMode.label)", entries: {
            ViewMode.allCases.map { mode in
                .item(MenuItem(title: mode.label, emoji: mode.emoji, checked: model.viewMode == mode) {
                    withAnimation(.snappy(duration: 0.2)) { model.viewMode = mode }
                })
            }
        }) {
            Image(systemName: model.viewMode == .date ? "list.bullet" : model.viewMode.symbol + ".fill")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(model.viewMode == .date ? Grey.g500 : palette.strong)
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .fixedSize()
        .accessibilityLabel("보기 방식, 지금 \(model.viewMode.label)")
    }
}

// MARK: - 시간표

/// 고른 날(없으면 오늘)을 시간순으로: 지난 일 · 시간 없는 일 · 시간순 칸, 지금 선, 빈 시간
struct TimelineListView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var clock: Clock
    @EnvironmentObject private var store: TodoStore
    @EnvironmentObject private var feed: CalendarFeed

    private enum Slot: Identifiable {
        case entry(TimelineEntry, past: Bool)
        case now
        case gap(minutes: Int, before: String)

        var id: String {
            switch self {
            case .entry(let e, _): e.id
            case .now: "now"
            case .gap(_, let before): "gap-\(before)"
            }
        }
    }

    var body: some View {
        let t = model.timeline(now: clock.now)
        let isToday = t.day == clock.now.dayStart
        let slots = makeSlots(t.timed, isToday: isToday)

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Emoji("🕘", size: 14)
                    Text(isToday ? "오늘 시간표" : "\(DueText.short(t.day, now: clock.now)) 시간표")
                        .font(.pd(14, .bold))
                        .foregroundStyle(Grey.g800)
                    Spacer()
                    if !isToday {
                        Button("오늘") { withAnimation(.snappy(duration: 0.2)) { model.selectedDay = nil } }
                            .buttonStyle(.plain)
                            .font(.pd(12.5, .medium))
                            .foregroundStyle(Grey.g500)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 12)
                .padding(.bottom, 4)

                if !t.overdue.isEmpty {
                    SectionHeaderRow(emoji: "🚨", title: "지난 일", count: t.overdue.count, tint: Grey.red,
                                     actionTitle: "오늘로 옮기기",
                                     action: { withAnimation(.snappy(duration: 0.25)) { store.moveOverdueToToday(only: Set(t.overdue.map(\.id))) } })
                    ForEach(t.overdue) { TodoRow(todo: $0) }
                }
                if !t.untimed.isEmpty || !t.allDay.isEmpty {
                    SectionHeaderRow(emoji: "📝", title: "시간 없음", count: t.untimed.count)
                    ForEach(t.allDay) { EventRow(event: $0) }
                    ForEach(t.untimed) { TodoRow(todo: $0, showsDate: false) }
                }

                SectionHeaderRow(emoji: "🕘", title: "시간순", count: t.timed.count)
                if t.timed.isEmpty {
                    Text("시간이 정해진 일이 없어요. \"3시~5시 스터디\"처럼 적어 보세요.")
                        .font(.pd(12.5, .medium))
                        .foregroundStyle(Grey.g400)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                }
                ForEach(slots) { slot in
                    switch slot {
                    case .entry(let entry, let past):
                        TimelineRow(entry: entry, past: past)
                    case .now:
                        if isToday && !t.timed.isEmpty { NowLine(now: clock.now) }
                    case .gap(let minutes, _):
                        GapRow(minutes: minutes)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
        }
    }

    /// 지금 선은 아직 시작하지 않은 첫 칸 앞에, 90분 넘게 비는 미래 시간은 따로 알려 준다.
    private func makeSlots(_ timed: [TimelineEntry], isToday: Bool) -> [Slot] {
        let now = clock.now
        var slots: [Slot] = []
        var placedNow = !isToday
        var lastEnd: Date?
        for entry in timed {
            if !placedNow && entry.start > now {
                slots.append(.now)
                placedNow = true
                lastEnd = max(lastEnd ?? now, now)
            }
            if let lastEnd, entry.start > now, entry.start.timeIntervalSince(lastEnd) >= 90 * 60 {
                slots.append(.gap(minutes: Int(entry.start.timeIntervalSince(lastEnd) / 60), before: entry.id))
            }
            slots.append(.entry(entry, past: isToday && max(entry.end, entry.start) < now))
            lastEnd = max(lastEnd ?? entry.start, max(entry.end, entry.start))
        }
        if !placedNow { slots.append(.now) }
        return slots
    }
}

private struct TimelineRow: View {
    let entry: TimelineEntry
    let past: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Text(DueText.time(entry.start))
                .font(.pd(11.5, .semibold))
                .monospacedDigit()
                .foregroundStyle(past ? Grey.g400 : Grey.g600)
                .frame(width: 58, alignment: .trailing)
                .padding(.top, 13)
            Rectangle()
                .fill(Grey.g200)
                .frame(width: 2)
            Group {
                switch entry {
                case .todo(let todo): TodoRow(todo: todo, showsDate: false)
                case .event(let event): EventRow(event: event)
                }
            }
            .opacity(past ? 0.6 : 1)
        }
    }
}

private struct NowLine: View {
    let now: Date

    var body: some View {
        HStack(spacing: 6) {
            Text("지금")
                .font(.pd(11, .bold))
                .monospacedDigit()
                .foregroundStyle(Grey.red)
                .frame(width: 58, alignment: .trailing)
                .fixedSize()
            Circle().fill(Grey.red).frame(width: 7, height: 7)
            Rectangle().fill(Grey.red).frame(height: 1.5)
        }
        .padding(.vertical, 4)
        .accessibilityLabel("지금 \(DueText.time(now))")
    }
}

private struct GapRow: View {
    let minutes: Int

    var body: some View {
        HStack(spacing: 6) {
            Color.clear.frame(width: 58, height: 1)
            Rectangle().fill(Grey.g200).frame(width: 2, height: 26)
            Text("⏳ \(minutes >= 60 ? "\(minutes / 60)시간 \(minutes % 60 == 0 ? "" : "\(minutes % 60)분 ")" : "\(minutes)분 ")비어 있어요")
                .font(.pd(12, .medium))
                .foregroundStyle(Grey.g400)
                .padding(.leading, 10)
        }
    }
}

// MARK: - 기록

/// 완료 기록: 이번 주 · 연속 · 14일 막대 · 많이 쓴 태그 · 남은 일
struct StatsView: View {
    @EnvironmentObject private var store: TodoStore
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var clock: Clock
    @Environment(\.palette) private var palette

    var body: some View {
        let now = clock.now
        let today = now.dayStart
        let days = (0..<14).map { today.adding(days: $0 - 13) }
        let counts = days.map { store.completions[dayKey($0)] ?? 0 }
        let pending = store.pending
        let overdue = pending.filter { ($0.dueDay ?? .distantFuture) < today }.count
        let todayCount = pending.filter { $0.dueDay == today }.count
        let weekEnd = today.adding(days: 6 - today.mondayIndex)
        let thisWeek = pending.filter { ($0.dueDay ?? .distantFuture) > today && ($0.dueDay ?? .distantFuture) <= weekEnd }.count
        let later = pending.filter { ($0.dueDay ?? .distantPast) > weekEnd }.count

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Emoji("📊", size: 14)
                Text("기록")
                    .font(.pd(14, .bold))
                    .foregroundStyle(Grey.g800)
                Spacer()
                Button("닫기") { withAnimation(.snappy(duration: 0.2)) { model.showStats = false } }
                    .buttonStyle(.plain)
                    .font(.pd(12.5, .medium))
                    .foregroundStyle(Grey.g500)
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        StatTile(label: "이번 주 끝낸 일", value: "\(store.weekDone(now: now))개")
                        StatTile(label: "연속", value: "\(store.streak(now: now))일", emoji: "🔥")
                        StatTile(label: "최근 2주", value: "\(counts.reduce(0, +))개")
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("최근 14일 끝낸 일")
                            .font(.pd(13, .bold))
                            .foregroundStyle(Grey.g800)
                        CompletionBars(days: days, counts: counts, today: today, fill: palette.fill)
                            .frame(height: 120)
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Grey.g50))

                    VStack(alignment: .leading, spacing: 10) {
                        Text("남은 일")
                            .font(.pd(13, .bold))
                            .foregroundStyle(Grey.g800)
                        // 다섯 칸을 더하면 남은 일 전체(목록의 묶음과 같은 기준)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 6)], alignment: .leading, spacing: 8) {
                            CountPill(label: "지난 일", value: overdue, tint: overdue > 0 ? Grey.red : nil)
                            CountPill(label: "오늘", value: todayCount)
                            CountPill(label: "이번 주", value: thisWeek)
                            CountPill(label: "그 뒤", value: later)
                            CountPill(label: "날짜 없음", value: pending.filter { $0.due == nil }.count)
                        }
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Grey.g50))

                    let tags = tagCounts()
                    if !tags.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("많이 쓴 태그")
                                .font(.pd(13, .bold))
                                .foregroundStyle(Grey.g800)
                            // 좁은 창에서도 넘치지 않게 줄을 바꿔 놓는다
                            FlowLayout(spacing: 6) {
                                ForEach(tags.prefix(6), id: \.tag) { item in
                                    QuickChip(text: "#\(item.tag) \(item.count)", on: false) {
                                        withAnimation(.snappy(duration: 0.2)) {
                                            model.showStats = false
                                            model.tagFilter = item.tag
                                        }
                                    }
                                }
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Grey.g50))
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
            }
        }
    }

    private func tagCounts() -> [(tag: String, count: Int)] {
        var count: [String: Int] = [:]
        for todo in store.items { for tag in todo.tags { count[tag, default: 0] += 1 } }
        return count.map { (tag: $0.key, count: $0.value) }.sorted { $0.count != $1.count ? $0.count > $1.count : $0.tag < $1.tag }
    }
}

private struct StatTile: View {
    let label: String
    let value: String
    var emoji: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.pd(11.5, .medium))
                .foregroundStyle(Grey.g600)
                .lineLimit(1)
            HStack(spacing: 4) {
                Text(value)
                    .font(.pd(19, .bold))
                    .foregroundStyle(Grey.g900)
                    .monospacedDigit()
                if let emoji { Emoji(emoji, size: 14) }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Grey.g100))
        .accessibilityElement(children: .combine)
    }
}

private struct CountPill: View {
    let label: String
    let value: Int
    var tint: Color?

    var body: some View {
        VStack(spacing: 2) {
            Text("\(value)")
                .font(.pd(16, .bold))
                .monospacedDigit()
                .foregroundStyle(tint ?? Grey.g900)
            Text(label)
                .font(.pd(11, .medium))
                .foregroundStyle(Grey.g500)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// 한 계열 막대: 위쪽만 4px 둥글게, 바닥에서 자라고, 숫자는 오늘·최댓값에만.
/// 나머지 값은 마우스를 올리면 보인다. 0인 날은 바닥에 얇은 자리만.
private struct CompletionBars: View {
    let days: [Date]
    let counts: [Int]
    let today: Date
    let fill: Color

    var body: some View {
        let peak = max(counts.max() ?? 0, 1)
        let peakIndex = counts.firstIndex(of: counts.max() ?? 0)

        GeometryReader { geo in
            let slot = geo.size.width / CGFloat(max(days.count, 1))
            let barWidth = min(14, slot - 4)
            let plotHeight = geo.size.height - 32

            ZStack(alignment: .bottomLeading) {
                Rectangle()
                    .fill(Grey.g200)
                    .frame(height: 1)
                    .offset(y: -18)
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(Array(days.enumerated()), id: \.offset) { i, day in
                        let value = counts[i]
                        let isToday = day == today
                        VStack(spacing: 3) {
                            if value > 0 && (isToday || i == peakIndex) {
                                Text("\(value)")
                                    .font(.pd(10.5, .bold))
                                    .foregroundStyle(Grey.g700)
                                    .fixedSize()
                            }
                            if value > 0 {
                                UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4, style: .continuous)
                                    .fill(fill)
                                    .frame(width: barWidth, height: max(plotHeight * CGFloat(value) / CGFloat(peak), 4))
                            } else {
                                Rectangle()
                                    .fill(Grey.g200)
                                    .frame(width: barWidth, height: 2)
                            }
                            Text(isToday ? "오늘" : "\(cal.component(.day, from: day))")
                                .font(.pd(9.5, isToday ? .bold : .medium))
                                .foregroundStyle(isToday ? Grey.g800 : Grey.g400)
                                .fixedSize()
                                .frame(height: 14)
                        }
                        .frame(width: slot)
                        .contentShape(Rectangle())
                        .help("\(DueText.short(day, now: today)) · \(value)개 끝냄")
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("최근 14일 끝낸 일: " + zip(days, counts).map { "\(DueText.short($0, now: today)) \($1)개" }.joined(separator: ", "))
    }
}

/// 칩을 폭에 맞춰 줄바꿈해 놓는다(좁은 창에서 한 줄로 늘어서 창을 밀어내지 않게).
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                x = 0
                y += row + spacing
                row = 0
            }
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, width), height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += row + spacing
                row = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}
