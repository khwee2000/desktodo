import AppKit
import Carbon.HIToolbox
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var hotKeys: [HotKey] = []
    private var subscriptions: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let model = AppModel.shared
        if model.autoClearFinished { model.store.purgeFinished(before: Date().dayStart) }

        Fonts.register()
        PanelController.shared.setUp()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "checklist", accessibilityDescription: "마이챙김")
        statusItem.button?.imagePosition = .imageLeading
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        statusItem.menu = menu

        // ⌃⌥T 바로 적기 · ⌃⌥D 위젯 보이기/숨기기(⌃⌥Space는 입력 소스 전환과 겹쳐서 피함)
        hotKeys = [
            HotKey(id: 1, keyCode: kVK_ANSI_T, modifiers: controlKey | optionKey) {
                PanelController.shared.toggleQuickAdd()
            },
            HotKey(id: 2, keyCode: kVK_ANSI_D, modifiers: controlKey | optionKey) {
                PanelController.shared.toggleShown()
            },
        ]
        if model.rollOverdue { model.store.moveOverdueToToday(automatic: true) }

        Alerts.shared.start()
        CalendarFeed.shared.update()
        CalendarSync.shared.sync()
        RemindersSync.shared.start()
        ClipboardWatcher.shared.start()
        Backup.run(fileURL: model.store.fileURL)

        // @Published는 값이 바뀌기 직전에 알리므로 다음 차례에 읽는다.
        model.store.$items
            .dropFirst()
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { _ in
                Alerts.shared.update()
                CalendarSync.shared.syncSoon()
                RemindersSync.shared.syncSoon()
            }
            .store(in: &subscriptions)

        Publishers.CombineLatest3(model.store.$items, model.clock.$now, model.$menuBarCount)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateStatusTitle() }
            .store(in: &subscriptions)

        model.clock.$today
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { day in
                if model.autoClearFinished { model.store.purgeFinished(before: day) }
                if model.rollOverdue { model.store.moveOverdueToToday(automatic: true) }
                if let selected = model.selectedDay, selected < day { model.selectedDay = nil }
                CalendarFeed.shared.reload()
                CalendarSync.shared.sync()
                Alerts.shared.update()
                Backup.run(fileURL: model.store.fileURL)
            }
            .store(in: &subscriptions)

        // 처음 한 번만 로그인 항목으로 등록한다. 이후엔 메뉴에서 끄고 켠다.
        if !UserDefaults.standard.bool(forKey: "didSetUpLoginItem") {
            UserDefaults.standard.set(true, forKey: "didSetUpLoginItem")
            model.setLaunchAtLogin(true)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        PanelController.shared.show()
        return false
    }

    /// 오늘 남은 개수, 1시간 안에 마감이 있으면 남은 분도 함께
    private func updateStatusTitle() {
        let model = AppModel.shared
        let now = Date()
        let count = model.store.dueByToday(now: now).count
        let soonest = model.store.pending
            .filter { $0.hasTime && ($0.due ?? .distantPast) > now }
            .min { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
            .flatMap { $0.due.flatMap { DueText.remaining($0, now: now) } }
            .flatMap { $0.urgent ? $0.text : nil }
        var title = model.menuBarCount && count > 0 ? " \(count)" : ""
        if let soonest { title += " · \(soonest.replacingOccurrences(of: " 남음", with: ""))" }
        statusItem.button?.title = title
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let model = AppModel.shared
        menu.removeAllItems()

        // 바탕화면 모드에서 위젯이 창 뒤에 있어도 여기서 오늘 할 일을 보고 끝낼 수 있다.
        let today = model.store.ordered(model.store.dueByToday(now: Date()))
        if !today.isEmpty {
            menu.addItem(NSMenuItem.sectionHeader(title: "오늘 할 일 \(today.count)"))
            for todo in today.prefix(12) {
                var title = todo.title.count > 34 ? String(todo.title.prefix(33)) + "…" : todo.title
                if todo.hasTime, let due = todo.due { title += "   " + DueText.time(due) }
                let entry = NSMenuItem(title: title, action: #selector(completeTodo(_:)), keyEquivalent: "")
                entry.target = self
                entry.representedObject = todo.id.uuidString
                entry.image = NSImage(systemSymbolName: todo.priority == .high ? "exclamationmark.circle" : "circle", accessibilityDescription: "완료하기")
                entry.toolTip = "눌러서 완료"
                menu.addItem(entry)
            }
            menu.addItem(.separator())
        }
        if CalendarFeed.shared.denied && (model.showCalendar || model.calendarSync) || Alerts.shared.denied && model.notify {
            menu.addItem(item("⚠️ 권한이 꺼져 있어요 · 설정 보기", #selector(openSettings)))
            menu.addItem(.separator())
        }
        menu.addItem(item("바로 적기", #selector(quickAdd), key: "t", modifiers: [.control, .option]))
        menu.addItem(item(PanelController.shared.isVisible ? "위젯 숨기기" : "위젯 보이기", #selector(toggleShown), key: "d", modifiers: [.control, .option]))
        let undo = item(model.store.undoLabel.map { "되돌리기 · \($0)" } ?? "되돌릴 일이 없어요", #selector(undoLast))
        undo.isEnabled = model.store.undoLabel != nil
        menu.addItem(undo)
        menu.addItem(.separator())
        menu.addItem(item("설정…", #selector(openSettings), key: ","))
        menu.addItem(item("종료", #selector(quit), key: "q"))
    }

    private func item(
        _ title: String, _ action: Selector, key: String = "",
        modifiers: NSEvent.ModifierFlags = [.command], on: Bool? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.keyEquivalentModifierMask = modifiers
        if let on { item.state = on ? .on : .off }
        return item
    }

    @objc private func toggleShown() { PanelController.shared.toggleShown() }
    @objc private func openSettings() { SettingsController.shared.show() }
    @objc private func undoLast() { AppModel.shared.store.undo() }



    @objc private func completeTodo(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let id = UUID(uuidString: raw) else { return }
        AppModel.shared.store.toggle(id)
    }
    @objc private func quickAdd() { PanelController.shared.toggleQuickAdd() }
    @objc private func quit() { NSApp.terminate(nil) }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
