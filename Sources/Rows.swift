import AppKit
import SwiftUI

struct TodoRow: View {
    @EnvironmentObject private var store: TodoStore
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var clock: Clock
    @Environment(\.palette) private var palette
    let todo: Todo
    var showsDate = true
    @State private var hovering = false
    /// 체크한 뒤 완료 묶음으로 내려가기 전, 잠깐 체크된 채로 보여 준다.
    @State private var checking = false
    @State private var rippling = false
    @State private var ripple: CGFloat = 0
    @State private var editingTitle = false
    /// 방금 추가한 줄은 잠깐 반짝인다
    @State private var flash = false

    private var expanded: Bool { model.expandedID == todo.id && !todo.done }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                CheckCircle(done: todo.done || checking, priority: todo.priority)
                    .scaleEffect(checking ? 1.18 : 1)
                    .animation(.spring(response: 0.25, dampingFraction: 0.45), value: checking)
                    // 끝내는 순간 동그라미에서 물결이 한 번 퍼진다
                    .background {
                        Circle()
                            .stroke(palette.accent, lineWidth: 2)
                            .frame(width: 20, height: 20)
                            .scaleEffect(1 + 1.3 * ripple)
                            .opacity(rippling ? 0.7 * (1 - ripple) : 0)
                    }
                    .onTapGesture(perform: complete)
                    .help(todo.done ? "완료 취소" : todo.priority == .none ? "눌러서 완료" : "우선순위 \(todo.priority.label) · 눌러서 완료")
                    .accessibilityLabel(todo.done ? "완료 취소" : todo.priority == .none ? "완료하기" : "우선순위 \(todo.priority.label), 완료하기")
                    .accessibilityAddTraits(.isButton)

                VStack(alignment: .leading, spacing: 4) {
                    title
                    MetaLine(todo: todo, showsDate: showsDate, now: clock.now, expanded: expanded)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(perform: toggleExpanded)
            }
            .cardMenu {
                TodoMenu.entries(todo: todo, store: store, model: model, onEdit: edit)
            }
            // 마우스를 올리면 나오는 버튼은 제목 자리를 차지하지 않고 위에 뜬다.
            .overlay(alignment: .topTrailing) {
                if hovering && !expanded && !checking && !todo.done {
                    HoverActions(todo: todo, onEdit: edit)
                        .offset(x: 4, y: -5)
                        .transition(.opacity.combined(with: .offset(y: 4)))
                }
            }

            if expanded {
                TodoDetail(todo: todo)
                    .padding(.leading, 32)
                    .transition(.opacity)
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(background))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(palette.accent.opacity(flash ? 0.14 : 0))
                .allowsHitTesting(false)
        }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .onHover { hovering = $0 }
        .onAppear { if model.scrollTarget == todo.id { flashOnce() } }
        .onChange(of: model.scrollTarget) { _, id in if id == todo.id { flashOnce() } }
        .itemProvider { NSItemProvider(object: todo.id.uuidString as NSString) }
    }

    private func flashOnce() {
        withAnimation(.easeOut(duration: 0.15)) { flash = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            withAnimation(.easeInOut(duration: 0.7)) { flash = false }
        }
    }

    /// 펼치고 제목 칸에 커서를 둔다(커서는 글 끝에)
    private func edit() {
        model.titleFocusID = todo.id
        if model.expandedID == todo.id {
            NotificationCenter.default.post(name: .focusTitleField, object: todo.id)
        } else {
            withAnimation(.snappy(duration: 0.2)) { model.expandedID = todo.id }
        }
    }

    private var background: Color {
        if model.cursorID == todo.id { return palette.soft }
        if expanded { return Grey.g50 }
        if hovering { return Grey.g100.opacity(0.7) }
        return .clear
    }

    @ViewBuilder private var title: some View {
        if expanded {
            // 펼치면 제목을 바로 고칠 수 있다. 날짜·시간·우선순위를 적으면 알아듣는다.
            InputField(
                text: todo.title,
                fontSize: 14.5,
                weight: todo.priority == .high ? .bold : .medium,
                focusOnAppear: model.titleFocusID == todo.id,
                focusTrigger: .focusTitleField,
                focusID: todo.id,
                syncText: true,
                onFocusChange: { editingTitle = $0 },
                onSubmit: { text in
                    store.rename(todo.id, to: text)
                    // Enter면 고치기를 끝낸다. 칸에는 날짜 말을 걷어 낸 제목이 다시 보인다.
                    DispatchQueue.main.async { PanelController.shared.window?.makeFirstResponder(nil) }
                    return false
                },
                onCancel: {
                    model.titleFocusID = nil
                    withAnimation(.snappy(duration: 0.2)) { model.expandedID = nil }
                },
                onEndEditing: { text in
                    model.titleFocusID = nil
                    store.rename(todo.id, to: text)
                }
            )
            // 고치는 중엔 입력칸처럼 보이게
            .padding(.horizontal, editingTitle ? 8 : 0)
            .padding(.vertical, editingTitle ? 4 : 0)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(editingTitle ? Color.white : Color.clear))
            .padding(.horizontal, editingTitle ? -8 : 0)
            .padding(.vertical, editingTitle ? -4 : 0)
            .help("제목을 고치고 Enter")
        } else {
            tossText(todo.title, size: 14.5)
                .font(.pd(14.5, todo.priority == .high && !todo.done ? .bold : .medium))
                .strikethrough(todo.done, color: Grey.g400)
                .foregroundStyle(todo.done ? Grey.g400 : Grey.g900)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func complete() {
        if todo.done {
            withAnimation(.snappy(duration: 0.25)) { store.toggle(todo.id) }
            return
        }
        guard !checking else { return }
        ripple = 0
        rippling = true
        checking = true
        DispatchQueue.main.async { withAnimation(.easeOut(duration: 0.55)) { ripple = 1 } }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            withAnimation(.snappy(duration: 0.3)) { store.toggle(todo.id) }
            rippling = false
            checking = false
        }
    }

    private func toggleExpanded() {
        guard !todo.done else { return }
        withAnimation(.snappy(duration: 0.2)) { model.expandedID = expanded ? nil : todo.id }
    }
}

/// 마우스를 올렸을 때 오른쪽 위에 뜨는 버튼
struct HoverActions: View {
    @EnvironmentObject private var store: TodoStore
    let todo: Todo
    let onEdit: () -> Void

    var body: some View {
        // 삭제 버튼은 여기 두지 않는다. 펼치려고 누르다 실수로 지우는 일이 생겨서
        // 편집창·오른쪽 클릭·⌘⌫으로만 지운다.
        HStack(spacing: 0) {
            IconButton("pencil", size: 11, label: "수정") { onEdit() }
            IconButton("moon.zzz", size: 11, label: "하루 미루기") { store.snooze(todo.id) }
        }
        .padding(.horizontal, 2)
        .background(Capsule().fill(Color.white).shadow(color: .black.opacity(0.1), radius: 4, y: 1))
    }
}

/// 제목 아래 한 줄: 우선순위·날짜·시간·D-day·반복·하위 할 일·태그·메모·링크
/// 자리가 모자라면 태그부터 줄인다.
struct MetaLine: View {
    @EnvironmentObject private var model: AppModel
    let todo: Todo
    let showsDate: Bool
    let now: Date
    let expanded: Bool

    var body: some View {
        if todo.done {
            if let doneAt = todo.doneAt {
                Text(cal.isDate(doneAt, inSameDayAs: now) ? "\(DueText.time(doneAt)) 완료" : "\(DueText.short(doneAt, now: now)) 완료")
                    .font(.pd(12, .medium))
                    .foregroundStyle(Grey.g400)
            }
        } else {
            content
        }
    }

    @ViewBuilder private var content: some View {
        let dateText = dateLabel
        let link = todo.link
        let hasNote = !todo.note.isEmpty && !expanded
        let subDone = todo.subtasks.filter(\.done).count
        let remaining = todo.hasTime ? todo.due.flatMap { DueText.remaining($0, now: now) } : nil
        let clash: [String] = {
            guard todo.hasTime, let due = todo.due, due >= now.dayStart else { return [] }
            return model.conflicts(start: due, minutes: todo.minutes, excluding: todo.id, linkedEventID: todo.linkedEventID)
        }()
        let pinned = model.pinnedID == todo.id

        if dateText != nil || todo.repeatRule != nil || !todo.tags.isEmpty || hasNote || link != nil
            || !todo.subtasks.isEmpty || remaining != nil || !clash.isEmpty || pinned {
            HStack(spacing: 8) {
                if pinned {
                    Emoji("📌", size: 10)
                        .help("요약 카드에 D-day로 고정함")
                }
                if let dateText {
                    Text(dateText.text)
                        .foregroundStyle(dateText.late ? Grey.red : Grey.g500)
                        .fixedSize()
                }
                if let remaining {
                    // 하루 안 마감: 1시간 안은 빨강, 그 밖은 주황
                    Text(remaining.text)
                        .font(.pd(12.5, .bold))
                        .foregroundStyle(remaining.urgent ? Grey.red : Color(hex: 0xFE9800))
                        .fixedSize()
                }
                if !clash.isEmpty {
                    HStack(spacing: 2) {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 8.5, weight: .bold))
                        Text("겹침")
                    }
                    .foregroundStyle(Color(hex: 0xFE9800))
                    .fixedSize()
                    .help("시간이 겹쳐요: " + clash.joined(separator: ", "))
                }
                if let label = todo.repeatLabel {
                    HStack(spacing: 3) {
                        Image(systemName: "repeat").font(.system(size: 9.5, weight: .bold))
                        Text(label)
                    }
                    .fixedSize()
                }
                if !todo.subtasks.isEmpty && !expanded {
                    HStack(spacing: 3) {
                        Image(systemName: "checklist").font(.system(size: 9.5, weight: .bold))
                        Text("\(subDone)/\(todo.subtasks.count)")
                    }
                    .foregroundStyle(subDone == todo.subtasks.count ? Grey.g400 : Grey.g500)
                    .fixedSize()
                }
                if hasNote {
                    Emoji("📝", size: 10)
                }
                if let link {
                    Button { openExternal(link) } label: { Emoji("🔗", size: 10) }
                        .buttonStyle(.plain)
                        .help(link.absoluteString)
                        .accessibilityLabel("링크 열기")
                }
                ForEach(todo.tags, id: \.self) { tag in
                    Button("#\(tag)") {
                        withAnimation(.snappy(duration: 0.2)) { model.tagFilter = tag }
                    }
                    .buttonStyle(.plain)
                    .help("#\(tag)만 보기")
                    .layoutPriority(-1)
                }
            }
            .font(.pd(12.5, .medium))
            .foregroundStyle(Grey.g500)
            .lineLimit(1)
        }
    }

    /// 오늘·내일 묶음 안에서는 날짜를 빼고 시간만 쓴다.
    private var dateLabel: (text: String, late: Bool)? {
        guard let due = todo.due else { return nil }
        let late = todo.hasTime ? due < now : due.dayStart < now.dayStart
        var parts: [String] = []
        if due.dayStart < now.dayStart {
            parts.append(DueText.dday(due, now: now) ?? DueText.short(due, now: now))
        } else if showsDate {
            parts.append(DueText.short(due, now: now))
        }
        if todo.hasTime { parts.append(DueText.time(due, minutes: todo.minutes)) }
        if due.dayStart >= now.dayStart, let dday = DueText.dday(due, now: now) { parts.append(dday) }
        return parts.isEmpty ? nil : (parts.joined(separator: " · "), late)
    }
}

/// 항목을 눌렀을 때 펼쳐지는 편집 칸
struct TodoDetail: View {
    @EnvironmentObject private var store: TodoStore
    @EnvironmentObject private var clock: Clock
    @Environment(\.palette) private var palette
    let todo: Todo
    @State private var note: String
    @FocusState private var noteFocused: Bool
    /// 메모는 잠깐 쉴 때 한 번에 저장한다(글자마다 저장·알림 재예약·캘린더 쓰기를 하지 않게).
    @State private var noteSave: Task<Void, Never>?
    @State private var pickingDate = false
    @State private var pickingTime = false

    init(todo: Todo) {
        self.todo = todo
        _note = State(initialValue: todo.note)
    }

    var body: some View {
        let today = clock.now.dayStart
        let nextMonday = today.adding(days: 7 - today.mondayIndex)

        VStack(alignment: .leading, spacing: 10) {
            TextField("메모를 남겨 보세요", text: $note, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.pd(13.5, .medium))
                .foregroundStyle(Grey.g600)
                .lineLimit(1...8)
                .focused($noteFocused)
                .onChange(of: note) { _, value in
                    noteSave?.cancel()
                    noteSave = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(500))
                        guard !Task.isCancelled else { return }
                        commitNote(value)
                    }
                }
                // 제목에 링크를 적어 메모로 옮겨지는 등 밖에서 바뀐 메모를 다시 받는다(적는 중이 아닐 때만).
                .onChange(of: todo.note) { _, value in
                    if !noteFocused && value != note { note = value }
                }
                .onDisappear {
                    noteSave?.cancel()
                    commitNote(note)
                }

            subtasks

            // 날짜 · 시간 · 반복 (빠른 날짜는 달력 팝업 안에)
            HStack(spacing: 6) {
                Button { pickingDate.toggle() } label: {
                    ChipLabel(emoji: "📅", text: todo.due.map { DueText.short($0, now: clock.now) } ?? "날짜")
                }
                .buttonStyle(.plain)
                .help("날짜 고르기")
                .accessibilityLabel("날짜 고르기")
                .popover(isPresented: $pickingDate, arrowEdge: .bottom) {
                    DatePopover(todo: todo, store: store, today: today, nextMonday: nextMonday, dismiss: { pickingDate = false })
                        .environment(\.palette, palette)
                }

                Button { pickingTime.toggle() } label: {
                    ChipLabel(
                        emoji: "⏰",
                        text: todo.hasTime ? todo.due.map { DueText.time($0, minutes: todo.minutes) } ?? "시간" : "시간"
                    )
                }
                .buttonStyle(.plain)
                .help("시간 고르기")
                .accessibilityLabel("시간 고르기")
                .popover(isPresented: $pickingTime, arrowEdge: .bottom) {
                    TimePopover(todo: todo, store: store, dismiss: { pickingTime = false })
                        .environment(\.palette, palette)
                }

                MenuButton(width: 220, help: "반복", entries: { TodoMenu.repeatEntries(todo: todo, store: store) }) {
                    ChipLabel(icon: "repeat", text: todo.repeatLabel ?? "반복", on: todo.repeatRule != nil)
                }
                .fixedSize()
            }

            // 우선순위 · 미루기 · 지우기
            HStack(spacing: 6) {
                MenuButton(width: 200, help: "우선순위 (1 · 2 · 3 · 0)", entries: {
                    Priority.ranked.map { level in
                        .item(MenuItem(title: level.label, emoji: level.emoji, detail: level.key, checked: todo.priority == level) {
                            withAnimation(.snappy(duration: 0.2)) { store.setPriority(todo.id, level) }
                        })
                    }
                }) {
                    PriorityChipLabel(level: todo.priority)
                }
                .fixedSize()

                Spacer(minLength: 4)
                IconButton("pencil", size: 11, label: "제목 수정") {
                    NotificationCenter.default.post(name: .focusTitleField, object: todo.id)
                }
                IconButton("moon.zzz", size: 11, label: "하루 미루기") { store.snooze(todo.id) }
                IconButton("trash", size: 11, label: "지우기 · 최근 삭제에 30일 보관") {
                    withAnimation(.snappy(duration: 0.25)) { store.remove(todo.id) }
                }
            }
        }
    }

    private func commitNote(_ value: String) {
        guard store.items.first(where: { $0.id == todo.id })?.note != value else { return }
        store.edit(todo.id, undoable: false) { $0.note = value }
    }

    private var subtasks: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(todo.subtasks) { sub in
                SubtaskRow(todoID: todo.id, subtask: sub)
            }
            HStack(spacing: 9) {
                Image(systemName: "plus")
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundStyle(Grey.g400)
                    .frame(width: 16)
                InputField(
                    placeholder: "하위 할 일 추가",
                    fontSize: 13,
                    onSubmit: { text in
                        store.addSubtask(todo.id, text)
                        return true
                    },
                    onCancel: { PanelController.shared.window?.makeFirstResponder(nil) },
                    onPasteLines: { text in
                        // 하위 할 일은 날짜를 따로 갖지 않으니 붙인 글 그대로("다음 주 계획"이 "계획"이 되지 않게)
                        let lines = TodoParser.plainLines(text)
                        guard lines.count > 1 else { return false }
                        lines.forEach { store.addSubtask(todo.id, $0) }
                        return true
                    }
                )
            }
        }
    }
}

/// 달력에서 날짜 고르기. 고르면 바로 닫힌다.
struct DatePopover: View {
    let todo: Todo
    let store: TodoStore
    let today: Date
    let nextMonday: Date
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                ForEach([("오늘", today), ("내일", today.adding(days: 1)), ("다음 주 월", nextMonday)], id: \.0) { item in
                    QuickChip(text: item.0, on: todo.dueDay == item.1) {
                        store.setDay(todo.id, item.1)
                        dismiss()
                    }
                }
            }
            DatePicker("", selection: Binding(
                get: { todo.due ?? today },
                set: { day in
                    store.setDay(todo.id, day)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { dismiss() }
                }
            ), displayedComponents: .date)
            .datePickerStyle(.graphical)
            .labelsHidden()
            .environment(\.locale, DueText.ko)

            HStack {
                if todo.due != nil {
                    Button("날짜 빼기") {
                        store.setDay(todo.id, nil)
                        dismiss()
                    }
                    .foregroundStyle(Grey.g500)
                }
                Spacer()
                Button("닫기", action: dismiss)
                    .foregroundStyle(Grey.g700)
            }
            .buttonStyle(.plain)
            .font(.pd(12.5, .semibold))
        }
        .padding(14)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }
}

/// 자주 쓰는 시각 칩 + 직접 고르기
struct TimePopover: View {
    let todo: Todo
    let store: TodoStore
    let dismiss: () -> Void
    private let presets: [(String, Int, Int)] = [
        ("오전 9시", 9, 0), ("오후 1시", 13, 0), ("오후 3시", 15, 0),
        ("오후 6시", 18, 0), ("오후 9시", 21, 0), ("23:59", 23, 59),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("시간")
                .font(.pd(13, .bold))
                .foregroundStyle(Grey.g800)
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 6) {
                    ForEach(presets[(row * 3)..<(row * 3 + 3)], id: \.0) { preset in
                        QuickChip(text: preset.0, on: isSet(preset.1, preset.2)) {
                            store.setTime(todo.id, cal.date(bySettingHour: preset.1, minute: preset.2, second: 0, of: Date()))
                            dismiss()
                        }
                    }
                }
            }
            HStack(spacing: 8) {
                DatePicker("", selection: Binding(
                    get: { todo.hasTime ? todo.due ?? Date() : Date() },
                    set: { store.setTime(todo.id, $0) }
                ), displayedComponents: .hourAndMinute)
                .labelsHidden()
                .datePickerStyle(.field)
                .environment(\.locale, DueText.ko)
                .fixedSize()
                Spacer()
                if todo.hasTime {
                    Button("시간 빼기") {
                        store.setTime(todo.id, nil)
                        dismiss()
                    }
                    .foregroundStyle(Grey.g500)
                }
                Button("닫기", action: dismiss)
                    .foregroundStyle(Grey.g700)
            }
            .buttonStyle(.plain)
            .font(.pd(12.5, .semibold))
        }
        .padding(14)
        .frame(width: 250)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }

    private func isSet(_ hour: Int, _ minute: Int) -> Bool {
        guard todo.hasTime, let due = todo.due else { return false }
        let c = cal.dateComponents([.hour, .minute], from: due)
        return c.hour == hour && c.minute == minute
    }
}

/// 작은 회색 칩. 고른 것만 강조색.
struct QuickChip: View {
    @Environment(\.palette) private var palette
    let text: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(.pd(12, .semibold))
                .foregroundStyle(on ? palette.onAccent : Grey.g600)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(on ? palette.accent : Grey.g100))
                .fixedSize()
        }
        .buttonStyle(.plain)
    }
}

/// 할 일 오른쪽 클릭 메뉴(토스식 카드)
enum TodoMenu {
    @MainActor
    static func entries(todo: Todo, store: TodoStore, model: AppModel, onEdit: @escaping () -> Void) -> [MenuEntry] {
        let today = Date().dayStart
        var list: [MenuEntry] = []
        if !todo.done {
            list.append(.item(MenuItem(title: "수정", emoji: "✏️") { onEdit() }))
        }
        list.append(.item(MenuItem(title: todo.done ? "완료 취소" : "완료", emoji: todo.done ? "↩️" : "✅") {
            withAnimation(.snappy(duration: 0.25)) { store.toggle(todo.id) }
        }))
        guard !todo.done else {
            list += [.divider, .item(MenuItem(title: "삭제", icon: "trash", destructive: true) { store.remove(todo.id) })]
            return list
        }
        // 미루기는 늘 지금 날짜보다 뒤로만(마감이 다음 주인 일을 '내일'로 당기지 않게). 지난 일은 오늘로도.
        let base = max(todo.dueDay ?? today, today)
        let nextMonday = base.adding(days: 7 - base.mondayIndex)
        if let due = todo.dueDay, due < today {
            list.append(.item(MenuItem(title: "오늘로", emoji: "☀️") { store.postpone(todo.id, to: today) }))
        }
        list.append(.page(MenuPage(title: "미루기", emoji: "💤") {
            [
                .item(MenuItem(title: "하루 뒤", detail: DueText.short(base.adding(days: 1), now: today)) { store.postpone(todo.id, to: base.adding(days: 1)) }),
                .item(MenuItem(title: "다음 주 월요일", detail: DueText.short(nextMonday, now: today)) { store.postpone(todo.id, to: nextMonday) }),
                .item(MenuItem(title: "일주일 뒤", detail: DueText.short(base.adding(days: 7), now: today)) { store.postpone(todo.id, to: base.adding(days: 7)) }),
            ]
        }))
        list.append(.chips("우선순위", Priority.ranked.map { level in
            MenuChip(label: level == .none ? "없음" : level.label, on: todo.priority == level) { store.setPriority(todo.id, level) }
        }))
        list.append(.page(MenuPage(title: "반복", emoji: "🔁", detail: todo.repeatLabel ?? "안 함") { repeatEntries(todo: todo, store: store) }))
        if todo.repeatRule != nil {
            list.append(.item(MenuItem(title: "이번만 건너뛰기", emoji: "⏭️") { withAnimation(.snappy(duration: 0.25)) { store.skipOccurrence(todo.id) } }))
        }
        if todo.due != nil {
            let pinned = model.pinnedID == todo.id
            list.append(.item(MenuItem(title: pinned ? "D-day 고정 풀기" : "요약 카드에 D-day로 고정", emoji: "📌") {
                model.pinnedID = pinned ? nil : todo.id
            }))
        }
        list.append(.divider)
        list.append(.item(MenuItem(title: "복제", emoji: "📄") { withAnimation(.snappy(duration: 0.25)) { store.duplicate(todo.id) } }))
        list.append(.item(MenuItem(title: "템플릿으로 저장", emoji: "📋") { store.saveAsTemplate(todo.id) }))
        list.append(.item(MenuItem(title: "제목 복사", emoji: "🔤") { copyToPasteboard(todo.title) }))
        list.append(.divider)
        list.append(.item(MenuItem(title: "삭제", icon: "trash", subtitle: "최근 삭제에 30일 보관", destructive: true) { store.remove(todo.id) }))
        return list
    }

    /// 반복 고르기. 지금 날짜에 맞춰 "매주 화"·"매월 25일"처럼 보여 준다.
    @MainActor
    static func repeatEntries(todo: Todo, store: TodoStore) -> [MenuEntry] {
        var preview = todo
        if preview.due == nil { preview.due = Date().dayStart }
        var list: [MenuEntry] = [.item(MenuItem(title: "안 함", checked: todo.repeatRule == nil) { store.setRepeat(todo.id, nil) })]
        for rule in RepeatRule.menuCases {
            preview.repeatRule = rule
            preview.repeatEvery = rule == .interval ? 2 : nil
            list.append(.item(MenuItem(title: preview.repeatLabel ?? rule.label, checked: todo.repeatRule == rule) { store.setRepeat(todo.id, rule) }))
        }
        return list
    }
}

struct SubtaskRow: View {
    @EnvironmentObject private var store: TodoStore
    @Environment(\.palette) private var palette
    let todoID: UUID
    let subtask: Subtask
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 9) {
            ZStack {
                if subtask.done {
                    Circle().fill(palette.accent)
                    Image(systemName: "checkmark")
                        .font(.system(size: 7.5, weight: .heavy))
                        .foregroundStyle(palette.onAccent)
                } else {
                    Circle().strokeBorder(Grey.g300, lineWidth: 1.5)
                }
            }
            .frame(width: 16, height: 16)
            .accessibilityLabel(subtask.done ? "하위 할 일 완료 취소" : "하위 할 일 완료")
            .accessibilityAddTraits(.isButton)

            tossText(subtask.title, size: 13)
                .font(.pd(13, .medium))
                .strikethrough(subtask.done, color: Grey.g400)
                .foregroundStyle(subtask.done ? Grey.g400 : Grey.g700)
                .frame(maxWidth: .infinity, alignment: .leading)
                // 동그라미만 누르기엔 작아서 글자까지 누르면 체크
                .contentShape(Rectangle())
            HStack(spacing: 0) {
                Button("꺼내기") { withAnimation(.snappy(duration: 0.25)) { store.promoteSubtask(todoID, subtask.id) } }
                    .buttonStyle(.plain)
                    .font(.pd(11.5, .semibold))
                    .foregroundStyle(Grey.g500)
                    .help("따로 떼어 할 일로 만들기")
                IconButton("xmark", size: 8, label: "하위 할 일 삭제") { store.removeSubtask(todoID, subtask.id) }
            }
            .frame(height: 16)
            .opacity(hovering ? 1 : 0)
            .allowsHitTesting(hovering)
        }
        .contentShape(Rectangle())
        .onTapGesture { store.toggleSubtask(todoID, subtask.id) }
        .onHover { hovering = $0 }
        // 하위 할 일 위에서는 그 하위 할 일만 다룬다(위 할 일 메뉴로 통째 지우거나 끝내지 않게)
        .cardMenu(width: 220) {
            [
                .item(MenuItem(title: subtask.done ? "완료 취소" : "완료", emoji: subtask.done ? "↩️" : "✅") { store.toggleSubtask(todoID, subtask.id) }),
                .item(MenuItem(title: "꺼내서 따로 할 일로", emoji: "📤") { withAnimation(.snappy(duration: 0.25)) { store.promoteSubtask(todoID, subtask.id) } }),
                .divider,
                .item(MenuItem(title: "하위 할 일 삭제", icon: "trash", destructive: true) { store.removeSubtask(todoID, subtask.id) }),
            ]
        }
    }
}

/// 편집창의 우선순위 칩: 깃발 색이 우선순위
struct PriorityChipLabel: View {
    let level: Priority

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: level == .none ? "flag" : "flag.fill")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(level == .none ? Grey.g500 : level.color)
            Text(level == .none ? "우선순위" : level.label)
        }
        .font(.pd(12, .semibold))
        .foregroundStyle(Grey.g700)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Capsule().fill(level == .none ? Grey.g100 : level.color.opacity(0.12)))
        .fixedSize()
    }
}

struct CheckCircle: View {
    @Environment(\.palette) private var palette
    let done: Bool
    var priority: Priority = .none

    var body: some View {
        ZStack {
            if done {
                Circle().fill(palette.accent)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
                Image(systemName: "checkmark")
                    .font(.system(size: 9.5, weight: .heavy))
                    .foregroundStyle(palette.onAccent)
                    .transition(.scale(scale: 0.2).combined(with: .opacity))
            } else {
                Circle().strokeBorder(priority == .none ? Grey.g300 : priority.color, lineWidth: 2)
                if priority != .none {
                    Circle().fill(priority.color.opacity(0.1)).padding(2)
                }
            }
        }
        .frame(width: 20, height: 20)
        .padding(.top, 0.5)
        .contentShape(Circle())
        .animation(.spring(response: 0.3, dampingFraction: 0.55), value: done)
    }
}
