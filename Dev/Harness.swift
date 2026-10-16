// 시험용 앱: 실제 앱과 같은 화면을 띄워 상태를 만들고 창만 찍는다. build.sh에는 들어가지 않는다.
// 사용: ./harness.sh <장면> <저장할 png>   (장면: main, trash, del, undo-restart, restore, expanded, compact)
import AppKit

@MainActor
final class Harness: NSObject, NSApplicationDelegate {
    let scenario = CommandLine.arguments.dropFirst().first ?? "main"
    let out = CommandLine.arguments.dropFirst(2).first ?? "/tmp/desktodo-shot.png"

    func applicationDidFinishLaunching(_ n: Notification) {
        Fonts.register()
        let model = AppModel.shared
        let store = model.store
        model.compact = scenario == "compact"
        model.viewMode = scenario == "timeline" ? .timeline : scenario == "priority" ? .priority : .date
        model.theme = scenario.contains("kakao") ? .kakao : .toss
        PanelController.shared.setUp()
        after(0.8) {
            switch self.scenario {
            case "size-small", "kakao-size-small", "empty-small": model.sizePreset = .small
            case "wide-search":
                model.sizePreset = .wide
                model.openSearch()
                model.tagFilter = "취업"
            case "kakao-size-wide", "empty-wide": model.sizePreset = .wide
            case "wide-timeline":
                model.viewMode = .timeline
                model.sizePreset = .wide
            case "wide-stats":
                model.showStats = true
                model.sizePreset = .wide
            case "size-tall": model.sizePreset = .tall
            case "size-wide": model.sizePreset = .wide
            case "size-large":
                model.monthView = true
                model.sizePreset = .large
            case "trash":
                model.showTrash = true
            case "settings":
                SettingsController.shared.show(activate: false)
            case "stats", "kakao-stats":
                model.showStats = true
            case "search":
                model.openSearch()
            case "template":
                let id = store.add(template: store.templates[0], on: nil)
                model.expandedID = id
                model.cursorID = id
            case "ops":
                let before = store.items.count
                if let t = store.items.first(where: { $0.title == "자소서 최종 검토" }) { store.duplicate(t.id) }
                if let t = store.items.first(where: { !$0.subtasks.isEmpty }), let sub = t.subtasks.first { store.promoteSubtask(t.id, sub.id) }
                if let t = store.items.first(where: { $0.repeatRule == .interval }) {
                    let d0 = t.due
                    store.skipOccurrence(t.id)
                    let d1 = store.items.first { $0.id == t.id }?.due
                    print("skip interval: \(d0.map { DueText.short($0, now: Date()) } ?? "-") → \(d1.map { DueText.short($0, now: Date()) } ?? "-") (\(t.repeatLabel ?? ""))")
                }
                print("ops: \(before) → \(store.items.count) items, history: \(store.recentHistory.prefix(3))")
                store.undo(steps: 3)
                print("undo 3 → \(store.items.count) items (기대 \(before))")
            case "fixes":
                func check(_ name: String, _ ok: Bool) { print(ok ? "✓" : "✗", name) }
                func md(_ d: Date) -> String { let c = cal.dateComponents([.month, .day], from: d); return "\(c.month!)/\(c.day!)" }
                let today = Date().dayStart
                // 1. 휴지통에서 복원 → 되돌리기
                store.add(TodoParser.parse("복원 시험"))
                let a = store.items.last!.id
                store.remove(a)
                if let e = store.trash.first(where: { $0.id == a }) { store.restore(e) }
                store.undo()
                check("복원을 되돌려도 휴지통에 남는다", !store.items.contains { $0.id == a } && store.trash.contains { $0.id == a && $0.reason == .undone })
                // 2. 되돌려도 메모 유지
                store.add(TodoParser.parse("메모 시험"))
                let b = store.items.last!.id
                store.setPriority(b, .high)
                store.edit(b, undoable: false) { $0.note = "공고 링크" }
                store.undo()
                let bt = store.items.first { $0.id == b }
                check("되돌려도 메모는 남고 우선순위만 되돌아간다", bt?.note == "공고 링크" && bt?.priority == Priority.none)
                // 3. 완료를 되돌리면 통계도
                let before = store.completions[dayKey(Date())] ?? 0
                store.toggle(b)
                store.undo()
                check("완료를 되돌리면 완료 수도 되돌아간다", (store.completions[dayKey(Date())] ?? 0) == before)
                // 4. 제목으로 반복 붙이기
                store.add(TodoParser.parse("스트레칭"))
                let c = store.items.last!.id
                store.rename(c, to: "스트레칭 3일마다")
                let ct = store.items.first { $0.id == c }
                check("제목에 '3일마다' → 3일 반복, 날짜 생김", ct?.repeatRule == .interval && ct?.repeatEvery == 3 && ct?.due != nil && ct?.title == "스트레칭")
                store.setRepeat(c, .interval)
                check("메뉴에서 '격일'을 고르면 2일", store.items.first { $0.id == c }?.repeatEvery == 2)
                // 5. 아침 자동 옮기기
                let y = today.adding(days: -1)
                store.add(TodoParser.parse("서류 마감 \(md(y)) 23:59"))
                let d1 = store.items.last!.id
                store.add(TodoParser.parse("날짜만 지난 일 \(md(y))"))
                let d2 = store.items.last!.id
                store.add(TodoParser.parse("월세"))
                let d3 = store.items.last!.id
                let twoAgo = today.adding(days: -2)
                store.edit(d3) { $0.due = twoAgo; $0.repeatRule = .monthly }
                store.moveOverdueToToday(automatic: true)
                let i1 = store.items.first { $0.id == d1 }!, i2 = store.items.first { $0.id == d2 }!, i3 = store.items.first { $0.id == d3 }!
                check("지난 23:59 마감은 그대로 둔다", i1.dueDay == y)
                check("날짜만 있는 지난 일은 오늘로", i2.dueDay == today)
                check("매월 반복은 같은 날짜로 다음 달", i3.dueDay == cal.date(byAdding: .month, value: 1, to: twoAgo))
                // 6. 겹침: 범위와 시각 양쪽
                store.add(TodoParser.parse("내일 오후 3시~5시 스터디"))
                let s1 = store.items.last!
                store.add(TodoParser.parse("내일 오후 4시 전화"))
                let s2 = store.items.last!
                let c1 = model.conflicts(start: s1.due!, minutes: s1.minutes, excluding: s1.id)
                let c2 = model.conflicts(start: s2.due!, minutes: s2.minutes, excluding: s2.id)
                check("겹침은 양쪽 모두 (\(c1) / \(c2))", c1.contains("전화") && c2.contains("스터디"))
                store.add(TodoParser.parse("내일 오후 4시 다른 마감"))
                let s3 = store.items.last!
                check("시각만 있는 두 일은 겹침 아님", !model.conflicts(start: s3.due!, minutes: nil, excluding: s3.id).contains("전화"))
                // 7. D-day 글자
                check("D-day 글자 (\(SummaryCard.dday(0)), \(SummaryCard.dday(-3)), \(SummaryCard.dday(5)))",
                      SummaryCard.dday(0) == "D-day" && SummaryCard.dday(-3) == "3일 지남" && SummaryCard.dday(5) == "D-5")
                // 8. 남은 시간: 가장 가까운 것
                check("지난 마감엔 남은 시간 없음", DueText.remaining(Date().addingTimeInterval(-20), now: Date()) == nil)
            case "fixes2":
                func check(_ name: String, _ ok: Bool) { print(ok ? "✓" : "✗", name) }
                let today = Date().dayStart
                // 반복은 한 번 미뤄도 원래 날짜로 이어진다
                store.add(TodoParser.parse("카드값"))
                let a = store.items.last!.id
                let first = today
                store.edit(a) { $0.due = first; $0.repeatRule = .monthly }
                store.snooze(a)
                store.toggle(a)
                let next = store.items.first { $0.id == a }?.due
                check("매월 반복을 하루 미루고 끝내도 다음 달 같은 날 (\(next.map { DueText.numeric($0) } ?? "-"))",
                      next?.dayStart == cal.date(byAdding: .month, value: 1, to: first))
                // 알림 띠의 되돌리기는 자기 동작만
                store.add(TodoParser.parse("지울 일"))
                let b = store.items.last!.id
                store.remove(b)
                let toastCount = store.toast?.historyCount ?? -1
                store.add(TodoParser.parse("다른 일"))
                check("다른 일을 하면 앞 알림 띠의 되돌리기는 숨김", toastCount != store.history.count)
                // 필터에 보이는 완료만 지우기
                store.add(TodoParser.parse("완료 A #취업"))
                let c1 = store.items.last!.id
                store.add(TodoParser.parse("완료 B #개인"))
                let c2 = store.items.last!.id
                store.toggle(c1)
                store.toggle(c2)
                store.clearFinished(ids: [c1])
                check("보이는 완료만 지운다", !store.items.contains { $0.id == c1 } && store.items.contains { $0.id == c2 })
                check("지워도 오늘 끝낸 수는 남는다 (\(store.doneToday(now: Date())))", store.doneToday(now: Date()) >= 2)
                // 보이는 지난 일만 옮기기
                store.add(TodoParser.parse("지난 일 1"))
                let o1 = store.items.last!.id
                store.add(TodoParser.parse("지난 일 2"))
                let o2 = store.items.last!.id
                store.edit(o1) { $0.due = today.adding(days: -2) }
                store.edit(o2) { $0.due = today.adding(days: -2) }
                store.moveOverdueToToday(only: [o1])
                check("보이는 지난 일만 오늘로", store.items.first { $0.id == o1 }?.dueDay == today && store.items.first { $0.id == o2 }?.dueDay != today)
                // 잇단 같은 고치기는 되돌리기 한 단계
                let before = store.history.count
                store.setTime(o1, cal.date(bySettingHour: 9, minute: 0, second: 0, of: Date()))
                store.setTime(o1, cal.date(bySettingHour: 9, minute: 5, second: 0, of: Date()))
                store.setTime(o1, cal.date(bySettingHour: 9, minute: 30, second: 0, of: Date()))
                check("시간을 잇달아 고쳐도 되돌리기는 한 단계 (\(store.history.count - before))", store.history.count - before == 1)
                // 배치 기준
                check("배치: 240×250 작게 · 330×700 세로 · 680×460 가로 · 400×300 작게",
                      WidgetLayout.of(CGSize(width: 240, height: 250)) == .small && WidgetLayout.of(CGSize(width: 330, height: 700)) == .tall
                      && WidgetLayout.of(CGSize(width: 680, height: 460)) == .wide && WidgetLayout.of(CGSize(width: 400, height: 300)) == .small)
            case "fixes3":
                // 10명 사용 시험(10-14)에서 고친 것
                func check(_ name: String, _ ok: Bool) { print(ok ? "✓" : "✗", name) }
                let today = Date().dayStart
                // 추가를 되돌리면 휴지통에 남지 않는다 / 복원을 되돌리면 휴지통으로
                let trashBefore = store.trash.count
                store.add(TodoParser.parse("되돌릴 추가"))
                store.undo()
                check("추가를 되돌려도 휴지통이 늘지 않는다", store.trash.count == trashBefore)
                store.add(TodoParser.parse("복원 시험 2"))
                let r = store.items.last!.id
                store.remove(r)
                if let e = store.trash.first(where: { $0.id == r }) { store.restore(e) }
                store.undo()
                check("복원을 되돌리면 휴지통으로 돌아간다", store.trash.contains { $0.id == r })
                // 다시 하기
                store.add(TodoParser.parse("다시 하기 시험"))
                let d = store.items.last!.id
                store.remove(d)
                store.undo()
                let back = store.items.contains { $0.id == d }
                store.redo()
                check("되돌린 삭제를 다시 하기", back && !store.items.contains { $0.id == d })
                // 끝낸 일은 끝낸 채로 복원
                store.add(TodoParser.parse("끝낸 일 복원"))
                let f = store.items.last!.id
                store.toggle(f)
                store.clearFinished(ids: [f])
                if let e = store.trash.first(where: { $0.id == f }) { store.restore(e) }
                check("끝낸 일은 끝낸 채로 복원", store.items.first { $0.id == f }?.done == true)
                // 반복 완료를 되돌려도 완료 기록이 휴지통에 쌓이지 않는다
                store.add(TodoParser.parse("비타민 매일 9시"))
                let v = store.items.last!.id
                let trash2 = store.trash.count
                store.toggle(v)
                store.undo()
                check("반복 완료를 되돌려도 휴지통이 늘지 않는다", store.trash.count == trash2)
                // 같은 날은 시간순이 우선순위보다 먼저
                // (새벽에 돌리면 '내일'이 오늘이 되니 날짜를 숫자로)
                let tomorrow = today.adding(days: 1)
                let md = "\(cal.component(.month, from: tomorrow))/\(cal.component(.day, from: tomorrow))"
                store.add(TodoParser.parse("\(md) 오후 2시30분 경영진 보고 !1"))
                store.add(TodoParser.parse("\(md) 오후 2시 채용 면접"))
                let order = store.ordered(store.pending.filter { $0.dueDay == tomorrow && $0.hasTime }).map(\.title)
                check("같은 날은 시간순 (\(order))", (order.firstIndex(of: "채용 면접") ?? 9) < (order.firstIndex(of: "경영진 보고") ?? 0))
                // 가장 가까운 높음 마감에 오늘 마감도
                store.edit(store.items.first { $0.title == "경영진 보고" }!.id, undoable: false) { $0.priority = .none }
                store.add(TodoParser.parse("오늘 23:59 자소서 !1"))
                check("요약 깃발에 오늘 마감도 (\(store.nextDeadline(now: Date())?.title ?? "-"))", store.nextDeadline(now: Date())?.dueDay == today)
                // 반복 회차가 겹침·고른 날에
                store.add(TodoParser.parse("격주 월 10시~11시 주간 회의"))
                let w = store.items.last!
                let second = w.due!.adding(days: 14)
                let clash = model.conflicts(start: second.addingTimeInterval(30 * 60), minutes: 30)
                check("격주 다음 회차와 겹침 (\(clash))", clash.contains("주간 회의"))
                check("고른 날에 반복 회차가 보인다", model.repeatEvents(on: second.dayStart).contains { $0.eventID == "repeat:\(w.id.uuidString)" })
                // 검색에 가려진 항목은 Space 대상이 아니다
                model.cursorID = w.id
                model.openSearch()
                model.query = "자소서"
                check("검색에 가려진 고른 항목은 건드리지 않는다", model.visibleCursor == nil)
                model.tagFilter = "취업"
                model.closeSearch()
                check("검색을 닫으면 태그도 풀린다", model.tagFilter == nil)
                // 직접 고른 크기는 '작게로 돌아가기'를 지운다
                model.returnToSmall = true
                model.sizePreset = .tall
                check("크기를 고르면 작게로 돌아가지 않는다", model.returnToSmall == false)
                // 반복 라벨에 날까지
                store.add(TodoParser.parse("법인카드 정산 매월 25일"))
                check("반복 라벨 (\(store.items.last!.repeatLabel ?? "-"))", store.items.last!.repeatLabel == "매월 25일")
            case "lossy":
                print("loaded \(store.items.count) items: \(store.items.map(\.title))")
            case "roundtrip":
                let md = store.markdown(now: Date())
                print(md)
                let lines = md.components(separatedBy: "\n").filter { $0.hasPrefix("- [") }.joined(separator: "\n")
                let back = TodoParser.parseLines(lines)
                var bad = 0
                for p in back {
                    guard let orig = store.items.first(where: { $0.title == p.title }) else { print("  ✗ 제목 불일치:", p.title); bad += 1; continue }
                    let sameDay = orig.dueDay == p.due?.dayStart
                    let sameTime = !orig.hasTime || (p.hasTime && orig.due == p.due)
                    let samePriority = orig.priority == p.priority
                    let sameRepeat = orig.repeatRule == p.repeatRule && orig.repeatEvery == p.repeatEvery
                    if !(sameDay && sameTime && samePriority && sameRepeat && orig.tags == p.tags && orig.done == p.done) {
                        bad += 1
                        print("  ✗", p.title, "day", sameDay, "time", sameTime, "prio", samePriority, "repeat", sameRepeat, "tags", orig.tags, p.tags, "done", orig.done, p.done)
                    }
                }
                print("roundtrip: \(back.count)줄 중 불일치 \(bad)")
            case "expanded":
                model.expandedID = store.pending.first?.id
            case "del":
                if let t = store.items.first(where: { $0.title == "운동" }) { store.remove(t.id) }
                print("del → items=\(store.items.count) trash=\(store.trash.count) undo=\(store.undoLabel ?? "-")")
            case "undo-restart":
                print("before → items=\(store.items.count) trash=\(store.trash.count) undo=\(store.undoLabel ?? "-")")
                store.undo()
                print("after  → items=\(store.items.count) 운동=\(store.items.contains { $0.title == "운동" }) trash=\(store.trash.count) undo=\(store.undoLabel ?? "-")")
            case "restore":
                if let e = store.trash.first(where: { $0.todo.title == "운동" }) { store.restore(e) }
                print("restore → items=\(store.items.count) 운동=\(store.items.contains { $0.title == "운동" }) trash=\(store.trash.count)")
            default:
                break
            }
            self.after(1.2) { self.capture() }
        }
    }

    func capture() {
        let target = scenario == "settings" ? NSApp.windows.first(where: { $0.title == "마이챙김 설정" }) : nil
        guard let panel = target ?? NSApp.windows.first(where: { $0 is FloatingPanel }) else { exit(1) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l\(panel.windowNumber)", out]
        try? p.run()
        p.waitUntilExit()
        exit(0)
    }

    func after(_ s: Double, _ block: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { block() } }
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = Harness()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
