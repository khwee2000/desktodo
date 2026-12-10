import AppKit
import SwiftUI

/// '작게'(정사각) 위젯: 오늘 남은 개수와 가까운 할 일 몇 개. 동그라미로 바로 끝내고,
/// 제목을 누르면 세로로 펼쳐 그 항목을 연다.
struct SmallWidgetView: View {
    @EnvironmentObject private var store: TodoStore
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var clock: Clock
    @Environment(\.palette) private var palette

    var body: some View {
        let today = store.ordered(store.dueByToday(now: clock.now))

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 2) {
                Text("할 일")
                    .font(.pd(15, .bold))
                    .foregroundStyle(Grey.g900)
                Text(DueText.numeric(clock.now))
                    .font(.pd(12, .medium))
                    .foregroundStyle(Grey.g400)
                    .padding(.leading, 4)
                Spacer(minLength: 0)
                WindowControls()
                IconButton("square.and.pencil", size: 12, label: "적기 · 잠깐 펼쳤다가 다시 작게") {
                    PanelController.shared.focusAddField()
                }
                SettingsMenu()
            }
            .contentShape(Rectangle())
            .gesture(WindowDragGesture())

            // 오늘 할 일이 적으면 다가오는 일로 빈자리를 채운다(모두 4줄). 날짜순, 같은 날은 시간 있는 일 먼저.
            let flagged = model.pinnedTodo ?? store.nextDeadline(now: clock.now)
            let upcoming = Array(store.ordered(store.pending.filter { ($0.dueDay ?? .distantPast) > clock.now.dayStart && $0.id != flagged?.id })
                .prefix(max(0, 4 - today.count)))

            if today.isEmpty {
                HStack(spacing: 8) {
                    Emoji("☕️", size: 26)
                    Text("오늘은 여유로워요")
                        .font(.pd(15, .bold))
                        .foregroundStyle(palette.strong)
                }
                .padding(.vertical, 4)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text("\(today.count)")
                        .font(.pd(34, .bold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text("개")
                        .font(.pd(20, .bold))
                    Text(" 남음")
                        .font(.pd(13, .semibold))
                        .foregroundStyle(Grey.g600)
                }
                .foregroundStyle(palette.strong)
            }

            // 깃발 줄은 아래 줄에 이미 보이면 생략(4줄 중 한 줄을 같은 일로 쓰지 않게)
            if let pinned = flagged, let due = pinned.due, !today.prefix(4).contains(where: { $0.id == pinned.id }) {
                HStack(spacing: 5) {
                    Emoji(model.pinnedTodo != nil ? "📌" : "🚩", size: 11)
                    Text(pinned.title).lineLimit(1)
                    Text(SummaryCard.dday(clock.now.days(until: due)))
                        .font(.pd(12, .bold))
                        .fixedSize()
                }
                .font(.pd(12, .semibold))
                .foregroundStyle(Grey.g600)
            }

            VStack(alignment: .leading, spacing: 7) {
                ForEach(today.prefix(4)) { todo in
                    MiniRow(todo: todo)
                }
                if today.count > 4 {
                    Button("외 \(today.count - 4)개 더 보기") { model.ensureListVisible() }
                        .buttonStyle(.plain)
                        .font(.pd(12, .semibold))
                        .foregroundStyle(Grey.g500)
                        .padding(.leading, 26)
                }
                if !upcoming.isEmpty {
                    Text("다가오는 일")
                        .font(.pd(11, .bold))
                        .foregroundStyle(Grey.g400)
                        .padding(.top, today.isEmpty ? 0 : 4)
                    ForEach(upcoming) { todo in
                        MiniRow(todo: todo, showsDay: true)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct MiniRow: View {
    @EnvironmentObject private var store: TodoStore
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var clock: Clock
    let todo: Todo
    /// 오늘 이후 일: 시각 대신 "내일"·"D-3" 같은 날짜를
    var showsDay = false
    @State private var checking = false

    var body: some View {
        HStack(spacing: 8) {
            CheckCircle(done: checking, priority: todo.priority)
                .scaleEffect(0.85)
                .frame(width: 18, height: 18)
                .onTapGesture(perform: complete)
                .help("눌러서 완료")
                .accessibilityLabel("완료하기")
                .accessibilityAddTraits(.isButton)
            Button {
                model.reveal(todo.id)
            } label: {
                HStack(spacing: 6) {
                    tossText(todo.title, size: 13)
                        .font(.pd(13, todo.priority == .high ? .bold : .medium))
                        .foregroundStyle(checking ? Grey.g400 : Grey.g900)
                        .strikethrough(checking, color: Grey.g400)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    trailing
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("세로로 펼쳐서 보기")
        }
    }

    /// 지난 일은 빨간 "지남", 곧 마감이면 남은 시간, 그 밖엔 시각
    @ViewBuilder private var trailing: some View {
        if showsDay, let due = todo.due {
            Text(DueText.dday(due, now: clock.now) ?? DueText.short(due, now: clock.now))
                .font(.pd(11.5, .medium))
                .foregroundStyle(Grey.g500)
        } else if let due = todo.due, due.dayStart < clock.now.dayStart {
            Text("지남").font(.pd(11.5, .bold)).foregroundStyle(Grey.red)
        } else if todo.hasTime, let due = todo.due {
            if let left = DueText.remaining(due, now: clock.now) {
                Text(left.text.replacingOccurrences(of: " 남음", with: ""))
                    .font(.pd(11.5, .bold))
                    .foregroundStyle(left.urgent ? Grey.red : Color(hex: 0xFE9800))
            } else {
                Text(DueText.time(due)).font(.pd(11.5, .medium)).foregroundStyle(Grey.g500)
            }
        }
    }

    private func complete() {
        guard !checking else { return }
        checking = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            withAnimation(.snappy(duration: 0.3)) { store.toggle(todo.id) }
            checking = false
        }
    }
}

/// 가로 배치 왼쪽 칸 아래: 고른 날(없으면 오늘)의 시간표. 오른쪽 목록과 겹치지 않게
/// 시간 있는 일·일정·반복 회차만 시간순으로, 길이와 겹침까지. 누르면 그 항목으로.
struct DayAgenda: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var clock: Clock
    @EnvironmentObject private var feed: CalendarFeed

    var body: some View {
        let t = model.timeline(now: clock.now)
        let today = clock.now.dayStart
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Emoji("⏰", size: 13)
                Text(t.day == today ? "오늘 시간표" : "\(DueText.dayWithDate(t.day, now: clock.now)) 시간표")
                    .font(.pd(13.5, .bold))
                    .foregroundStyle(Grey.g800)
                Spacer(minLength: 4)
                if !t.untimed.isEmpty {
                    Text("시간 없는 일 \(t.untimed.count)")
                        .font(.pd(11.5, .semibold))
                        .foregroundStyle(Grey.g400)
                }
            }
            .padding(.bottom, 4)
            if t.timed.isEmpty {
                Text("시간이 정해진 일이 없어요")
                    .font(.pd(12.5, .medium))
                    .foregroundStyle(Grey.g400)
                    .padding(.vertical, 4)
            }
            ForEach(t.timed) { entry in
                row(entry)
            }
        }
    }

    @ViewBuilder private func row(_ entry: TimelineEntry) -> some View {
        let past = entry.end < clock.now
        let (title, minutes, tint, clash): (String, Int?, Color, Bool) = {
            switch entry {
            case .todo(let todo):
                let clash = !model.conflicts(start: todo.due ?? clock.now, minutes: todo.minutes, excluding: todo.id, linkedEventID: todo.linkedEventID).isEmpty
                return (todo.title, todo.minutes, todo.priority == .none ? Grey.g300 : todo.priority.color, clash)
            case .event(let event):
                return (event.title, Int(event.end.timeIntervalSince(event.start) / 60), event.color, false)
            }
        }()
        Button {
            switch entry {
            case .todo(let todo): withAnimation(.snappy(duration: 0.25)) { model.reveal(todo.id) }
            case .event(let event):
                if event.eventID.hasPrefix("repeat:"), let id = UUID(uuidString: String(event.eventID.dropFirst(7))) {
                    withAnimation(.snappy(duration: 0.25)) { model.reveal(id) }
                }
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(DueText.time(entry.start, minutes: minutes.flatMap { $0 > 0 ? $0 : nil }))
                    .font(.pd(12, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(past ? Grey.g400 : Grey.g700)
                    .frame(width: 92, alignment: .leading)
                RoundedRectangle(cornerRadius: 1.5).fill(tint).frame(width: 3, height: 12)
                tossText(title, size: 13)
                    .font(.pd(13, .medium))
                    .foregroundStyle(past ? Grey.g400 : Grey.g800)
                    .lineLimit(1)
                Spacer(minLength: 2)
                if clash {
                    Text("겹침").font(.pd(11, .bold)).foregroundStyle(Color(hex: 0xFE9800)).fixedSize()
                }
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
