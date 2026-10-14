// 조작기: 사람이 쓰듯 위젯을 다룬다. build.sh에는 들어가지 않는다.
// Dev/persona.sh가 DRIVER_DIR/cmd-<n>.txt 로 명령을 넣으면, 실행하고 out-<n>.txt 와 shot-<n>.png 를 낸다.
// 창은 키보드를 받지 않고 진짜 마우스도 통과시킨다. 클릭·키는 창에 직접 넣는다(사용자 입력과 안 섞임).
import AppKit
import Carbon.HIToolbox
import SwiftUI
import Vision

@MainActor
final class Driver: NSObject, NSApplicationDelegate {
    let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["DRIVER_DIR"] ?? "/tmp/desktodo-driver")
    var step = 1
    var busy = false
    var log: [String] = []
    /// 마지막 화면의 왼쪽 위(화면 전역 좌표, 위가 0). 좌표 클릭은 이 기준.
    var origin = CGPoint.zero
    var menu: NSMenu?
    var menuItems: [(path: String, item: NSMenuItem)] = []
    var effectsSeen = 0
    var timer: Timer?

    var model: AppModel { AppModel.shared }
    var store: TodoStore { AppModel.shared.store }
    var panel: NSPanel { PanelController.shared.window! }

    func applicationDidFinishLaunching(_ n: Notification) {
        Fonts.register()
        // 시험 창은 키 창이 될 수 없어서(키보드를 뺏지 않으려고) 목록(NSTableView)이 첫 클릭을 버린다.
        // 실제 앱은 FloatingPanel.sendEvent가 누르는 순간 키 창으로 만들어 해결하니, 여기선 같은 결과가 되게 맞춘다.
        let original = class_getInstanceMethod(NSTableView.self, #selector(NSView.acceptsFirstMouse(for:)))!
        let yes: @convention(block) (AnyObject, NSEvent?) -> Bool = { _, _ in true }
        method_setImplementation(original, imp_implementationWithBlock(yes))
        // 실제 앱이 켤 때 하는 일(완료 자동 정리 · 지난 일 오늘로)
        if model.autoClearFinished { store.purgeFinished(before: Date().dayStart) }
        PanelController.shared.setUp()
        if model.rollOverdue { store.moveOverdueToToday(automatic: true) }
        NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { note in
            let menu = note.object as? NSMenu
            MainActor.assumeIsolated {
                // 하위 메뉴도 알려 오니 맨 처음 열린 메뉴만 붙잡는다
                if self.menu == nil, let menu { self.menu = menu; self.menuItems = Driver.flatten(menu, prefix: "") }
            }
        }
        NotificationCenter.default.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { note in
            let menu = note.object as? NSMenu
            MainActor.assumeIsolated { if menu === self.menu { self.menu = nil } }
        }
        let timer = Timer(timeInterval: 0.1, repeats: true) { _ in MainActor.assumeIsolated { self.poll() } }
        RunLoop.main.add(timer, forMode: .common)  // 메뉴가 열려 있는 동안에도 돈다
        self.timer = timer
        after(1.0) {
            try? "ready".write(to: self.dir.appendingPathComponent("ready"), atomically: true, encoding: .utf8)
        }
    }

    // MARK: 명령 받기

    func poll() {
        guard !busy else { return }
        let url = dir.appendingPathComponent("cmd-\(step).txt")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        busy = true
        log = []
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("//") }
        run(lines[...]) {
            self.finish()
        }
    }

    func run(_ lines: ArraySlice<String>, done: @escaping @MainActor () -> Void) {
        guard let line = lines.first else { return done() }
        log.append("> \(line)")
        let wait = perform(line)
        after(wait) { self.run(lines.dropFirst(), done: done) }
    }

    func finish() {
        let shot = dir.appendingPathComponent("shot-\(step).png")
        let windows = capture(to: shot)
        var out = log
        out.append("")
        out.append(contentsOf: summary())
        out.append("창: " + windows)
        out.append("화면: \(shot.path)")
        try? out.joined(separator: "\n").write(to: dir.appendingPathComponent("out-\(step).txt"), atomically: true, encoding: .utf8)
        step += 1
        busy = false
    }

    // MARK: 명령 실행. 돌려주는 값은 다음 명령까지 기다릴 시간(초).

    func perform(_ line: String) -> Double {
        let args = Driver.split(line)
        guard let name = args.first?.lowercased() else { return 0 }
        let rest = Array(args.dropFirst())
        switch name {
        case "look":
            return 0.1
        case "elements", "els":
            let list = elements()
            log.append(contentsOf: list.isEmpty ? ["(찾은 요소 없음)"] : list.enumerated().map { i, e in
                "[\(i)] \"\(e.label)\" @ \(Int(e.frame.midX)),\(Int(e.frame.midY)) (\(Int(e.frame.width))×\(Int(e.frame.height)))"
            })
            return 0.1
        case "click", "doubleclick", "rightclick", "hover":
            guard let point = target(rest) else { return 0.1 }
            switch name {
            case "hover": mouse(.mouseMoved, at: point)
            case "rightclick": click(at: point, right: true)
            default: click(at: point, count: name == "doubleclick" ? 2 : 1)
            }
            return 0.7
        case "type":
            guard let text = rest.first else { log.append("! type \"글\" 형태로 써 주세요"); return 0 }
            guard let editor = focusedEditor() else {
                log.append("! 커서가 있는 입력칸이 없어요. 키가 아무 데도 안 들어갔어요.")
                return 0.2
            }
            editor.insertText(text, replacementRange: editor.selectedRange())
            return 0.4
        case "paste":
            guard let text = rest.first else { log.append("! paste \"글\" 형태로 써 주세요"); return 0 }
            Sandbox.clipboard = text.replacingOccurrences(of: "\\n", with: "\n")
            press("cmd+v")
            return 0.6
        case "key":
            for combo in rest { press(combo) }
            return 0.6
        case "choose":
            choose(rest.first ?? "")
            return 0.8
        case "scroll":
            let dy = Double(rest.last ?? "") ?? 200
            guard let point = rest.count > 1 ? target(Array(rest.dropLast())) : CGPoint(x: 150, y: 300) else { return 0.1 }
            scroll(at: point, by: dy)
            return 0.5
        case "resize":
            guard rest.count == 2, let w = Double(rest[0]), let h = Double(rest[1]) else { log.append("! resize 너비 높이"); return 0 }
            var frame = panel.frame
            frame.origin.y += frame.height - h
            frame.size = CGSize(width: w, height: h)
            panel.setFrame(frame, display: true)
            log.append("창을 손으로 \(Int(w))×\(Int(h))로 늘였어요(왼쪽 위 고정)")
            return 0.6
        case "blur":
            // 다른 앱을 눌렀을 때
            PanelController.shared.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: panel))
            PanelController.shared.setHovering(false)
            log.append("다른 앱을 눌렀어요(위젯에서 마우스가 빠짐)")
            return 0.8
        case "enter":
            PanelController.shared.setHovering(true)
            return 0.4
        case "quickadd":
            PanelController.shared.toggleQuickAdd()
            log.append("⌃⌥T (어디서든 바로 적기)")
            return 0.8
        case "togglewidget":
            PanelController.shared.toggleShown()
            log.append("⌃⌥D (위젯 보이기/숨기기) → \(PanelController.shared.isVisible ? "보임" : "숨김")")
            return 0.6
        case "hit":
            // 그 자리를 누르면 어느 뷰가 받는지(진단용)
            guard let point = target(rest), let (window, local) = window(at: point) else { return 0 }
            var view = window.contentView?.hitTest(local)
            var chain: [String] = []
            while let v = view, chain.count < 8 { chain.append("\(type(of: v))".prefix(60) + " firstMouse=\(v.acceptsFirstMouse(for: nil))"); view = v.superview }
            log.append(contentsOf: chain)
            return 0
        case "state":
            log.append(contentsOf: dump())
            return 0
        case "wait":
            return Double(rest.first ?? "") ?? 1
        default:
            log.append("! 모르는 명령: \(name)")
            return 0
        }
    }

    // MARK: 마우스

    /// "글자" [n] 이면 그 글자가 붙은 요소의 가운데, 숫자 둘이면 마지막 화면 기준 좌표(포인트).
    func target(_ args: [String]) -> CGPoint? {
        if args.count >= 2, let x = Double(args[0]), let y = Double(args[1]) { return CGPoint(x: x, y: y) }
        guard let text = args.first else { log.append("! 어디를 누를지 써 주세요"); return nil }
        let index = args.count > 1 ? Int(args[1]) ?? 0 : 0
        let all = elements()
        let exact = all.filter { $0.label == text }
        let partial = all.filter { $0.label.localizedCaseInsensitiveContains(text) }
        let found = exact.isEmpty ? partial : exact
        guard index < found.count else {
            log.append("! \"\(text)\"\(index > 0 ? " \(index)번째" : "")를 화면에서 못 찾았어요")
            return nil
        }
        if found.count > 1 { log.append("(\"\(text)\" 후보 \(found.count)개 중 \(index)번째)") }
        let e = found[index]
        log.append("→ \"\(e.label)\" @ \(Int(e.frame.midX)),\(Int(e.frame.midY))")
        return CGPoint(x: e.frame.midX, y: e.frame.midY)
    }

    /// 화면 좌표(마지막 화면 기준) → 가장 앞에 있는 내 창과 그 창 안의 좌표(아래가 0)
    func window(at point: CGPoint) -> (NSWindow, NSPoint)? {
        let global = CGPoint(x: origin.x + point.x, y: origin.y + point.y)
        let screenHeight = NSScreen.screens.first?.frame.height ?? 0
        let flipped = NSPoint(x: global.x, y: screenHeight - global.y)
        let windows = frontToBack().filter { $0.frame.contains(flipped) }
        guard let window = windows.first else {
            log.append("! (\(Int(point.x)),\(Int(point.y)))에는 위젯 창이 없어요")
            return nil
        }
        return (window, NSPoint(x: flipped.x - window.frame.minX, y: flipped.y - window.frame.minY))
    }

    func mouse(_ type: NSEvent.EventType, at point: CGPoint, count: Int = 1) {
        guard let (window, local) = window(at: point) else { return }
        guard let event = NSEvent.mouseEvent(
            with: type, location: local, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: type == .mouseMoved ? 0 : 1
        ) else { return }
        // 앱의 이벤트 줄에 넣는다. 입력칸처럼 눌린 동안 스스로 이벤트를 기다리는 곳도 '떼기'를 받게.
        NSApp.postEvent(event, atStart: false)
    }

    func click(at point: CGPoint, count: Int = 1, right: Bool = false) {
        menu = nil
        // 메뉴가 열리면 sendEvent가 돌아오지 않으니 떼는 동작을 먼저 걸어 둔다.
        after(0.05) { self.mouse(right ? .rightMouseUp : .leftMouseUp, at: point, count: count) }
        mouse(right ? .rightMouseDown : .leftMouseDown, at: point, count: count)
        if count == 2 {
            after(0.1) {
                self.mouse(.leftMouseDown, at: point, count: 2)
                self.mouse(.leftMouseUp, at: point, count: 2)
            }
        }
        // 메뉴가 열렸으면 항목을 알려 준다
        after(0.5) {
            guard self.menu != nil else { return }
            self.log.append("메뉴가 열렸어요. 고르려면 choose \"항목\" (하위 메뉴는 \"크기 > 가로\"):")
            self.log.append(contentsOf: self.menuItems.map { "  · \($0.path)\($0.item.isEnabled ? "" : " (흐림)")\($0.item.state == .on ? " ✓" : "")" })
        }
    }

    func scroll(at point: CGPoint, by dy: Double) {
        guard let (window, local) = window(at: point) else { return }
        var view = window.contentView?.hitTest(local)
        while let v = view, !(v is NSScrollView) { view = v.superview }
        guard let scroll = view as? NSScrollView else { log.append("! 거기엔 스크롤할 곳이 없어요"); return }
        let clip = scroll.contentView
        var origin = clip.bounds.origin
        let maxY = max(0, (scroll.documentView?.frame.height ?? 0) - clip.bounds.height)
        origin.y = min(max(0, origin.y + (clip.isFlipped ? dy : -dy)), maxY)
        clip.scroll(to: origin)
        scroll.reflectScrolledClipView(clip)
        log.append("스크롤 \(Int(dy))")
    }

    // MARK: 메뉴

    static func flatten(_ menu: NSMenu, prefix: String) -> [(path: String, item: NSMenuItem)] {
        menu.items.flatMap { item -> [(path: String, item: NSMenuItem)] in
            if item.isSeparatorItem { return [] }
            let title = item.attributedTitle?.string ?? item.title
            let path = prefix.isEmpty ? title : "\(prefix) > \(title)"
            if let sub = item.submenu { return [(path, item)] + flatten(sub, prefix: path) }
            return [(path, item)]
        }
    }

    func choose(_ path: String) {
        guard let menu else { log.append("! 열린 메뉴가 없어요. 먼저 메뉴 버튼을 누르세요."); return }
        let found = menuItems.first { $0.path == path } ?? menuItems.first { $0.path.hasSuffix(path) } ?? menuItems.first { $0.path.contains(path) }
        guard let (fullPath, item) = found, let parent = item.menu, let index = parent.items.firstIndex(of: item) else {
            log.append("! 메뉴에 \"\(path)\" 항목이 없어요")
            return
        }
        guard item.isEnabled else { log.append("! \"\(fullPath)\"는 흐려서 고를 수 없어요"); return }
        log.append("→ 메뉴 \"\(fullPath)\"")
        parent.performActionForItem(at: index)
        menu.cancelTracking()
    }

    // MARK: 키보드

    func press(_ combo: String) {
        let parts = combo.lowercased().split(separator: "+").map(String.init)
        var flags: NSEvent.ModifierFlags = []
        for p in parts.dropLast() {
            switch p {
            case "cmd", "⌘": flags.insert(.command)
            case "shift", "⇧": flags.insert(.shift)
            case "opt", "alt", "⌥": flags.insert(.option)
            case "ctrl", "⌃": flags.insert(.control)
            default: break
            }
        }
        let key = parts.last ?? ""
        let named: [String: (Int, String)] = [
            "return": (kVK_Return, "\r"), "enter": (kVK_Return, "\r"), "esc": (kVK_Escape, "\u{1b}"), "tab": (kVK_Tab, "\t"),
            "space": (kVK_Space, " "), "backspace": (kVK_Delete, "\u{7f}"), "delete": (kVK_Delete, "\u{7f}"),
            "up": (kVK_UpArrow, "\u{F700}"), "down": (kVK_DownArrow, "\u{F701}"), "left": (kVK_LeftArrow, "\u{F702}"), "right": (kVK_RightArrow, "\u{F703}"),
            ",": (kVK_ANSI_Comma, ","), "0": (kVK_ANSI_0, "0"), "1": (kVK_ANSI_1, "1"), "2": (kVK_ANSI_2, "2"), "3": (kVK_ANSI_3, "3"), "4": (kVK_ANSI_4, "4"),
            "a": (kVK_ANSI_A, "a"), "c": (kVK_ANSI_C, "c"), "d": (kVK_ANSI_D, "d"), "f": (kVK_ANSI_F, "f"), "n": (kVK_ANSI_N, "n"),
            "t": (kVK_ANSI_T, "t"), "v": (kVK_ANSI_V, "v"), "w": (kVK_ANSI_W, "w"), "x": (kVK_ANSI_X, "x"), "z": (kVK_ANSI_Z, "z"),
        ]
        guard let (code, chars) = named[key] else { log.append("! 모르는 키: \(combo)"); return }
        if flags == [.control, .option] && key == "t" { PanelController.shared.toggleQuickAdd(); return }
        if flags == [.control, .option] && key == "d" { PanelController.shared.toggleShown(); return }
        let front = frontToBack().first { !($0 is NSPanel) || $0 is FloatingPanel } ?? panel
        guard let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: front.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars,
            isARepeat: false, keyCode: UInt16(code)
        ) else { return }
        // 설정 창: Esc·⌘W로 닫기(설정 창의 키 감시와 같은 규칙)
        if front is SettingsWindow {
            if code == kVK_Escape || (flags == .command && code == kVK_ANSI_W) { front.performClose(nil); return }
        }
        // 실제 앱의 순서: 키 감시(목록 이동) → ⌘ 단축키 → 입력칸
        if front === panel, PanelController.shared.handleNavigation(event) { return }
        if flags.contains(.command) {
            if front.performKeyEquivalent(with: event) { return }
            log.append("(⌘ 단축키 \(combo)에 반응 없음)")
            return
        }
        if let editor = front.firstResponder as? NSTextView {
            let commands: [Int: Selector] = [
                kVK_Return: #selector(NSResponder.insertNewline(_:)), kVK_Escape: #selector(NSResponder.cancelOperation(_:)),
                kVK_Tab: #selector(NSResponder.insertTab(_:)), kVK_Delete: #selector(NSResponder.deleteBackward(_:)),
                kVK_UpArrow: #selector(NSResponder.moveUp(_:)), kVK_DownArrow: #selector(NSResponder.moveDown(_:)),
                kVK_LeftArrow: #selector(NSResponder.moveLeft(_:)), kVK_RightArrow: #selector(NSResponder.moveRight(_:)),
            ]
            if let command = commands[code] { editor.doCommand(by: command) } else { editor.insertText(chars, replacementRange: editor.selectedRange()) }
            return
        }
        front.sendEvent(event)
        if front.firstResponder === front || front.firstResponder == nil { log.append("(키 \(combo): 받은 곳 없음일 수 있어요)") }
    }

    /// 화면에 보이는 내 창들, 앞에서 뒤 순서
    func frontToBack() -> [NSWindow] {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let numbers = info.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == getpid() }.compactMap { $0[kCGWindowNumber as String] as? Int }
        return numbers.compactMap { n in NSApp.windows.first { $0.windowNumber == n && $0.isVisible } }
    }

    func focusedEditor() -> NSTextView? {
        for window in frontToBack() {
            if let editor = window.firstResponder as? NSTextView, editor.isFieldEditor { return editor }
        }
        return nil
    }

    // MARK: 화면 읽기

    struct Element { var role: String; var label: String; var frame: CGRect }

    /// 지금 화면을 찍어 글자를 읽는다(OCR). 좌표는 그 화면 기준 포인트. 아이콘만 있는 버튼은 안 잡힌다.
    func elements() -> [Element] {
        _ = capture(to: dir.appendingPathComponent("ocr.png"))
        guard let image = lastImage else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["ko-KR", "en-US"]
        request.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: image).perform([request])
        let size = lastShotSize
        return (request.results ?? []).compactMap { obs -> Element? in
            guard let text = obs.topCandidates(1).first?.string else { return nil }
            let b = obs.boundingBox
            return Element(role: "글", label: text, frame: CGRect(x: b.minX * size.width, y: (1 - b.maxY) * size.height, width: b.width * size.width, height: b.height * size.height))
        }
        .sorted { abs($0.frame.minY - $1.frame.minY) < 4 ? $0.frame.minX < $1.frame.minX : $0.frame.minY < $1.frame.minY }
    }

    var lastImage: CGImage?
    var lastShotSize = CGSize.zero

    func summary() -> [String] {
        var out: [String] = []
        if let toast = store.toast {
            let undo = toast.undoable && store.history.count == toast.historyCount
            out.append("알림 띠: \(toast.emoji) \(toast.message)\(undo ? " [되돌리기]" : "")")
        }
        if let editor = focusedEditor() {
            let field = editor.delegate as? NSTextField
            let place = field?.placeholderAttributedString?.string ?? field?.placeholderString ?? ""
            out.append("커서: 입력칸(\(place.isEmpty ? "제목" : place)) 안 · 적힌 글 \"\(editor.string)\"")
        }
        let effects = Sandbox.sideEffects.dropFirst(effectsSeen)
        if !effects.isEmpty { out.append("바깥 동작(시험용이라 실제로는 안 함): " + effects.joined(separator: " · ")) }
        effectsSeen = Sandbox.sideEffects.count
        let pending = store.items.filter { !$0.done }.count
        var status = "할 일 \(store.items.count)개(남은 \(pending)) · 휴지통 \(store.trash.count)"
        status += " · 크기 \(model.sizePreset.rawValue) \(Int(panel.frame.width))×\(Int(panel.frame.height)) · 배치 \(PanelController.shared.currentLayout)"
        if model.compact { status += " · 한 줄로 접힘" }
        if model.searching { status += " · 검색 \"\(model.query)\"" }
        if let tag = model.tagFilter { status += " · 태그 #\(tag)" }
        if let day = model.selectedDay { status += " · 고른 날 \(DueText.short(day, now: Date()))" }
        if model.showTrash { status += " · 휴지통 화면" }
        if model.showStats { status += " · 기록 화면" }
        if !PanelController.shared.isVisible { status += " · 위젯 숨김" }
        out.append(status)
        return out
    }

    func dump() -> [String] {
        let now = Date()
        var out = ["지금 \(DueText.numeric(now)) \(DueText.time(now)) · 보기 \(model.viewMode.rawValue) · 테마 \(model.theme.rawValue)"]
        for t in store.items {
            var line = "  \(t.done ? "[x]" : "[ ]") \(t.title)"
            if let due = t.due { line += " · \(DueText.short(due, now: now))\(t.hasTime ? " " + DueText.time(due, minutes: t.minutes) : "")" }
            if t.priority != .none { line += " · 우선순위 \(t.priority)" }
            if let r = t.repeatLabel { line += " · 반복 \(r)" }
            if !t.tags.isEmpty { line += " · " + t.tags.map { "#\($0)" }.joined(separator: " ") }
            if !t.note.isEmpty { line += " · 메모 \"\(t.note.prefix(40))\"" }
            if !t.subtasks.isEmpty { line += " · 하위 \(t.subtasks.filter(\.done).count)/\(t.subtasks.count)" }
            if model.pinnedID == t.id { line += " · 📌고정" }
            out.append(line)
        }
        if !store.trash.isEmpty { out.append("  휴지통: " + store.trash.prefix(8).map { $0.todo.title }.joined(separator: ", ")) }
        if let label = store.undoLabel { out.append("  되돌리기 가능: \(label)") }
        return out
    }

    /// 내 창들(위젯·팝오버·메뉴·설정)을 한 장으로 찍는다. 돌려주는 값은 찍은 창 설명.
    func capture(to url: URL) -> String {
        let info = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [])
            .filter { ($0[kCGWindowOwnerPID as String] as? Int32) == getpid() && ($0[kCGWindowAlpha as String] as? Double ?? 1) > 0 }
        var shots: [(rect: CGRect, image: CGImage, name: String)] = []
        for w in info.reversed() {  // 뒤에서 앞으로
            guard let number = w[kCGWindowNumber as String] as? Int,
                  let b = w[kCGWindowBounds as String] as? [String: Double] else { continue }
            // 메뉴 창은 글 목록으로 대신 알려 준다(찍으면 뒤 화면이 섞여 나온다)
            guard NSApp.windows.contains(where: { $0.windowNumber == number }) else { continue }
            var rect = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
            guard rect.width > 4, rect.height > 4 else { continue }
            let tmp = dir.appendingPathComponent("w-\(number).png")
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            p.arguments = ["-x", "-o", "-l\(number)", tmp.path]
            try? p.run()
            p.waitUntilExit()
            // 바로 읽어 둔다(나중에 읽게 두면 파일을 지운 뒤라 빈 그림이 된다)
            guard let src = CGImageSourceCreateWithURL(tmp as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { continue }
            try? FileManager.default.removeItem(at: tmp)
            // 팝오버처럼 붙은 창은 부모 창과 한 장으로 찍힌다 → 그 그림은 둘을 합친 자리에 그린다
            let expected = rect.width * 2
            let grouped = abs(CGFloat(image.width) - expected) > 4
            if grouped, let window = NSApp.windows.first(where: { $0.windowNumber == number }), let parent = window.parent {
                let screenHeight = NSScreen.screens.first?.frame.height ?? 0
                let f = parent.frame
                rect = rect.union(CGRect(x: f.minX, y: screenHeight - f.maxY, width: f.width, height: f.height))
            }
            let name = NSApp.windows.first { $0.windowNumber == number }.map { $0 is FloatingPanel ? "위젯" : $0 is SettingsWindow ? "설정" : "팝업" } ?? "?"
            shots.append((rect, image, name))
        }
        guard !shots.isEmpty else { lastShotSize = .zero; return "(보이는 창 없음 — 위젯이 숨겨졌어요)" }
        let union = shots.map(\.rect).reduce(shots[0].rect) { $0.union($1) }.insetBy(dx: -8, dy: -8)
        origin = union.origin
        lastShotSize = union.size
        let scale: CGFloat = 2
        guard let ctx = CGContext(data: nil, width: Int(union.width * scale), height: Int(union.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return "" }
        ctx.setFillColor(CGColor(red: 0.84, green: 0.86, blue: 0.88, alpha: 1))  // 바탕화면 대신 회색
        ctx.fill(CGRect(x: 0, y: 0, width: union.width * scale, height: union.height * scale))
        for s in shots {
            let r = CGRect(x: (s.rect.minX - union.minX) * scale, y: (union.maxY - s.rect.maxY) * scale, width: s.rect.width * scale, height: s.rect.height * scale)
            ctx.draw(s.image, in: r)
        }
        lastImage = ctx.makeImage()
        if let image = lastImage, let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) {
            CGImageDestinationAddImage(dest, image, nil)
            CGImageDestinationFinalize(dest)
        }
        return shots.reversed().map { "\($0.name) \(Int($0.rect.minX - union.minX)),\(Int($0.rect.minY - union.minY)) \(Int($0.rect.width))×\(Int($0.rect.height))" }.joined(separator: " · ")
            + " (화면 \(Int(union.width))×\(Int(union.height))pt, 좌표는 이 기준)"
    }

    // MARK: 도우미

    static func split(_ line: String) -> [String] {
        var out: [String] = []
        var current = ""
        var quoted = false
        var started = false
        for ch in line {
            if ch == "\"" { quoted.toggle(); started = true; continue }
            if ch == " " && !quoted {
                if started || !current.isEmpty { out.append(current) }
                current = ""
                started = false
                continue
            }
            current.append(ch)
        }
        if started || !current.isEmpty { out.append(current) }
        return out
    }

    func after(_ s: Double, _ block: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { block() } }
    }
}

// Driver --seed-md 글.md todos.json : 적어 둔 할 일 목록(입력칸에 적듯이)을 시작 데이터로 바꾼다.
if CommandLine.arguments.count == 4, CommandLine.arguments[1] == "--seed-md" {
    let text = (try? String(contentsOfFile: CommandLine.arguments[2], encoding: .utf8)) ?? ""
    let todos = TodoParser.parseLines(text, limit: 1000).filter { !$0.title.isEmpty }.map(Todo.init(parsed:))
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted]
    encoder.dateEncodingStrategy = .iso8601
    try! encoder.encode(todos).write(to: URL(fileURLWithPath: CommandLine.arguments[3]))
    print("시작 데이터 \(todos.count)개")
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = Driver()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
