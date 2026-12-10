import AppKit
import Carbon.HIToolbox
import SwiftUI

final class FloatingPanel: NSPanel {
    var keyHandler: ((NSEvent) -> Bool)?

    // 시험용 앱은 키보드를 받지 않는다(조작기가 키를 직접 넣는다).
    override var canBecomeKey: Bool { !Sandbox.active }
    override var canBecomeMain: Bool { false }

    // 머리 부분을 더블클릭해도 창이 커지지 않게
    override func zoom(_ sender: Any?) {}

    /// 바탕화면에 둔 위젯은 대개 초점이 없다. 그 상태의 첫 클릭을 AppKit은 '창 깨우기'로만 쓰고 버려서
    /// 목록 줄처럼 AppKit 표가 받는 곳은 두 번씩 눌러야 했다. 누르는 순간 먼저 키 창으로 만든다.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .rightMouseDown, !isKeyWindow, canBecomeKey { makeKey() }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if keyHandler?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
}

/// 초점이 없는 창의 첫 클릭도 그대로 받는 SwiftUI 화면.
/// 기본 NSHostingView는 버튼만 첫 클릭을 받고, 날짜 칸·요약 카드·체크처럼 탭으로 받는 곳은 첫 클릭을 버린다.
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// 흰 바탕. 마우스가 창 위에 있는지도 알려 준다.
final class HoverBackdrop: NSView {
    var onHover: (Bool) -> Void = { _ in }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.cgColor
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self
        ))
    }

    override func mouseEntered(with event: NSEvent) { onHover(true) }
    override func mouseExited(with event: NSEvent) { onHover(false) }
}

@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    static let shared = PanelController()
    private var panel: FloatingPanel!
    private var backdrop: HoverBackdrop?
    private var keyMonitor: Any?
    private var raised = false
    private var hovering = Sandbox.active
    private var compactHeight: CGFloat { 78 * max(1, Typo.scale) }
    private let frameName = "DeskTodo.panel"

    func setUp() {
        let model = AppModel.shared
        let size = NSSize(width: 330, height: 700)
        panel = FloatingPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .fullSizeContentView, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        for kind: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(kind)?.isHidden = true
        }
        panel.isMovableByWindowBackground = !Sandbox.active
        // 시험용 창은 진짜 마우스를 그냥 통과시킨다(조작기는 창에 직접 이벤트를 넣는다).
        panel.ignoresMouseEvents = Sandbox.active
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.appearance = NSAppearance(named: .aqua)
        panel.delegate = self
        panel.keyHandler = { [weak self] event in self?.handleKey(event) ?? false }

        let backdrop = HoverBackdrop()
        self.backdrop = backdrop
        backdrop.onHover = { [weak self] inside in
            self?.hovering = inside
            self?.updateFade()
            self?.scheduleAutoCollapse()
        }

        let root = ContentView()
            .environmentObject(model)
            .environmentObject(model.store)
            .environmentObject(model.clock)
            .environmentObject(CalendarFeed.shared)
        let host = FirstClickHostingView(rootView: root)
        host.sizingOptions = []
        host.translatesAutoresizingMaskIntoConstraints = false
        backdrop.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
            host.topAnchor.constraint(equalTo: backdrop.topAnchor),
            host.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor),
        ])
        panel.contentView = backdrop

        applySizeLimits()
        if !panel.setFrameUsingName(frameName), let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: screen.maxX - size.width - 24, y: screen.maxY - size.height - 24))
        }
        panel.setFrameAutosaveName(frameName)
        if model.tucked {
            // 숨은 채로 꺼졌으면 작은 네모 그대로
            var frame = panel.frame
            let size = tuckedSize
            frame.origin.x += frame.width - size.width
            frame.origin.y += frame.height - size.height
            frame.size = size
            panel.setFrame(frame, display: false)
        }
        // 작은 네모 크기로 저장돼 있는데 숨김 상태가 아니면(숨은 채 설정이 바뀐 경우) 숨기 전 크기로
        if !model.tucked && panel.frame.height < 200 && panel.frame.width < 260 {
            let from = NSRectFromString(UserDefaults.standard.string(forKey: "tuckedFrom") ?? "")
            var frame = panel.frame
            let size = from.width >= 100 ? from.size : model.sizePreset.size
            frame.origin.x = frame.maxX - size.width
            frame.origin.y = frame.maxY - size.height
            frame.size = size
            panel.setFrame(frame, display: false)
        }
        // 접어 둔 채로 켜면 높이도 접는다.
        if !model.tucked && model.compact && panel.frame.height > compactHeight + 1 {
            var frame = panel.frame
            UserDefaults.standard.set(frame.height, forKey: "expandedHeight")
            frame.origin.y += frame.height - compactHeight
            frame.size.height = compactHeight
            panel.setFrame(frame, display: false)
        }
        // '작게'인데 잠깐 펼친 채로 꺼졌으면(입력하다 끈 경우) 켤 때 작게로 돌아간다.
        if !model.tucked && !model.compact && model.sizePreset == .small && WidgetLayout.of(panel.frame.size) != .small {
            var frame = panel.frame
            frame.origin.y += frame.height - SizePreset.small.size.height
            frame.size = SizePreset.small.size
            panel.setFrame(frame, display: false)
        }
        // 접은 채로 저장된 크기가 남아 있으면 펼친 높이로 되돌린다('작게'는 원래 낮으니 그대로).
        if !model.tucked && !model.compact && model.sizePreset != .small && panel.frame.height < 300 {
            var frame = panel.frame
            let height = max(UserDefaults.standard.double(forKey: "expandedHeight"), 320)
            frame.origin.y -= height - frame.height
            frame.size.height = height
            panel.setFrame(frame, display: false)
        }

        keepOnScreen(animate: false)
        // 모니터를 빼거나 해상도를 바꾸면 화면 안으로 다시 들인다
        spaceObservers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.keepOnScreen(animate: true) }
        })

        applyTuckedChrome()
        applyLevel()
        watchFullScreen()
        updateFade()
        scheduleAutoCollapse()
        panel.orderFrontRegardless()

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated { self?.handleNavigation(event) ?? false }
            return handled ? nil : event
        }
    }

    var isVisible: Bool { panel?.isVisible ?? false }

    func show() { panel?.orderFrontRegardless() }

    func hide() { panel?.orderOut(nil) }

    /// 메뉴의 '숨기기': 처음 한 번은 다시 꺼내는 길을 알려 준다(Dock 아이콘이 없어서 숨기면 찾을 곳이 없다).
    func hideWithHint() {
        let key = "didExplainHide"
        if !UserDefaults.standard.bool(forKey: key) {
            if Sandbox.active {
                Sandbox.note("숨기기 안내 창: 메뉴 막대 ☑︎ 아이콘 · Control+Option+D")
            } else {
                let alert = NSAlert()
                alert.messageText = "위젯을 숨길게요"
                alert.informativeText = "다시 보려면 화면 맨 위 메뉴 막대의 체크 목록 아이콘을 누르거나, Control + Option + D를 누르세요."
                alert.addButton(withTitle: "숨기기")
                alert.addButton(withTitle: "취소")
                NSApp.activate()
                guard alert.runModal() == .alertFirstButtonReturn else { return }
            }
            UserDefaults.standard.set(true, forKey: key)
        }
        hide()
    }

    func toggleVisible() { isVisible ? hide() : show() }

    func applyLevel() {
        guard let panel else { return }
        switch AppModel.shared.pinMode {
        case .auto:
            // 전체 화면 공간에는 따라가지 않고(fullScreenAuxiliary 없음), 같은 공간에서 화면을 꽉 채운 앱이 앞에 있으면 뒤로
            panel.level = raised || !fullScreenAppInFront
                ? .floating
                : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
            // ⌃⌥D·⌃⌥T로 잠깐 꺼낼 땐 전체 화면 위에도 보이게
            panel.collectionBehavior = raised ? [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle] : [.canJoinAllSpaces, .ignoresCycle]
        case .floating:
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        case .desktop:
            panel.level = raised
                ? .floating
                : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        }
    }

    // MARK: 자동 위치

    /// 앞에 있는 다른 앱의 창이 위젯이 있는 화면을 통째로 덮고 있는지(전체 화면 · 발표 모드)
    private var fullScreenAppInFront = false
    private var spaceObservers: [NSObjectProtocol] = []
    private var fullScreenTimer: Timer?

    /// '자동'일 때만 앞 앱이 바뀌거나 공간을 옮길 때, 그리고 2초마다(같은 공간에서 전체 화면으로 바꾸는 앱) 살핀다.
    func watchFullScreen() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            spaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkFullScreen() }
            })
        }
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkFullScreen() }
        }
        RunLoop.main.add(timer, forMode: .common)
        fullScreenTimer = timer
    }

    private func checkFullScreen() {
        guard let panel, AppModel.shared.pinMode == .auto else { return }
        let covered = Self.frontAppCovers(panel.screen ?? NSScreen.main)
        guard covered != fullScreenAppInFront else { return }
        fullScreenAppInFront = covered
        applyLevel()
    }

    private static func frontAppCovers(_ screen: NSScreen?) -> Bool {
        guard let screen, let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != getpid(), front.bundleIdentifier != "com.apple.finder" else { return false }
        // 창 위치는 화면 왼쪽 위가 0인 좌표로 온다
        let top = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let full = CGRect(x: screen.frame.minX, y: top - screen.frame.maxY, width: screen.frame.width, height: screen.frame.height)
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return info.contains { window in
            guard (window[kCGWindowOwnerPID as String] as? Int32) == front.processIdentifier,
                  (window[kCGWindowLayer as String] as? Int) == 0,
                  let b = window[kCGWindowBounds as String] as? [String: Double] else { return false }
            let rect = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
            return rect.insetBy(dx: -1, dy: -1).contains(full)
        }
    }

    // MARK: 접어두기

    private func applySizeLimits(_ override: NSSize? = nil) {
        if AppModel.shared.tucked {
            let size = override ?? tuckedSize
            panel.minSize = size
            panel.maxSize = size
        } else if AppModel.shared.compact {
            panel.minSize = NSSize(width: 260, height: compactHeight)
            panel.maxSize = NSSize(width: 2000, height: compactHeight)
        } else {
            panel.minSize = NSSize(width: 240, height: 240)  // '작게'(240×250)가 잘리지 않는 만큼
            panel.maxSize = NSSize(width: 2000, height: 4000)
        }
    }

    /// 크기 바꾸기: 위젯이 주로 오른쪽 위에 있으니 오른쪽 위 모서리를 붙잡고 바꾼다. 화면 밖으로는 안 나가게.
    /// 지금 창 크기로 정해지는 배치
    var currentLayout: WidgetLayout {
        guard let panel else { return .tall }
        return AppModel.shared.compact ? .tall : WidgetLayout.of(panel.frame.size)
    }

    /// 지금 창 크기에 가장 가까운 크기 단계
    var currentPreset: SizePreset {
        guard let panel else { return AppModel.shared.sizePreset }
        switch currentLayout {
        case .small: return .small
        case .tall: return .tall
        case .wide: return panel.frame.width >= 740 && panel.frame.height >= 700 ? .large : .wide
        }
    }

    /// 크기 바꾸기: 위젯이 놓인 화면 모서리(가까운 쪽)를 붙잡고 바꾼다. 왼쪽 아래에 두었으면 왼쪽 아래 기준.
    /// 화면보다 크면 화면에 맞게 줄인다(작은 노트북 화면에서 '크게'가 입력칸을 밀어내지 않게).
    func apply(_ preset: SizePreset) {
        guard let panel else { return }
        if AppModel.shared.tucked {
            AppModel.shared.tucked = false
            applyTuckedChrome()
            applySizeLimits()
        }
        if AppModel.shared.compact { AppModel.shared.compact = false }
        var frame = panel.frame
        let screen = (panel.screen ?? NSScreen.main)?.visibleFrame ?? frame
        let size = NSSize(width: min(preset.size.width, screen.width - 16), height: min(preset.size.height, screen.height - 16))
        let anchorRight = frame.midX >= screen.midX
        let anchorTop = frame.midY >= screen.midY
        frame.origin.x = anchorRight ? frame.maxX - size.width : frame.minX
        frame.origin.y = anchorTop ? frame.maxY - size.height : frame.minY
        frame.size = size
        frame.origin.x = min(max(frame.origin.x, screen.minX), screen.maxX - size.width)
        frame.origin.y = min(max(frame.origin.y, screen.minY), screen.maxY - size.height)
        UserDefaults.standard.set(size.height, forKey: "expandedHeight")
        panel.setFrame(frame, display: true, animate: true)
    }

    /// 위쪽 가장자리는 그대로 두고 높이만 접었다 편다.
    func applyCompact() {
        guard let panel else { return }
        if AppModel.shared.tucked { untuck() }
        var frame = panel.frame
        let target: CGFloat
        if AppModel.shared.compact {
            UserDefaults.standard.set(frame.height, forKey: "expandedHeight")
            target = compactHeight
        } else {
            target = max(UserDefaults.standard.double(forKey: "expandedHeight"), AppModel.shared.sizePreset == .small ? 250 : 320)
        }
        frame.origin.y += frame.height - target
        frame.size.height = target
        applySizeLimits()
        panel.setFrame(frame, display: true, animate: true)
        scheduleAutoCollapse()
    }

    // MARK: 흐리게

    /// 시험용: 마우스를 창 위에 올리거나 뺀 것처럼
    func setHovering(_ inside: Bool) {
        hovering = inside
        updateFade()
    }

    var window: NSPanel? { panel }

    func updateFade() {
        guard let panel, !transitioning else { return }
        let model = AppModel.shared
        // 마우스를 올리거나 입력하는 동안은 늘 또렷하게. 쉬는 동안만 정한 불투명도로.
        let active = hovering || panel.isKeyWindow
        let idle = min(max(model.idleOpacity, 0.3), 1)
        let alpha = active ? 1 : (model.fadeWhenIdle ? min(0.3, idle) : idle)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            panel.animator().alphaValue = alpha
        }
    }

    // MARK: 뒤로 보내기

    /// 바탕화면 높이로 내리고 키보드를 원래 앱으로 돌려준다.
    func sendBack() {
        guard let panel else { return }
        raised = false
        if panel.isKeyWindow { releaseFocus() }
        applyLevel()
        updateFade()
    }

    // MARK: 안 쓸 때 접기

    private var collapseTimer: Timer?
    private var collapseDelay: TimeInterval { AppModel.shared.collapseDelay }

    /// 마우스가 떠나고 입력도 하지 않으면 잠시 뒤 한 줄로 접는다. 다시 누르면 펼쳐진다.
    func scheduleAutoCollapse() {
        collapseTimer?.invalidate()
        collapseTimer = nil
        guard let panel, AppModel.shared.autoCollapse, !AppModel.shared.tucked, !idleBlocked(panel) else { return }
        let timer = Timer(timeInterval: collapseDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let panel = self.panel, AppModel.shared.autoCollapse,
                      !AppModel.shared.tucked, !self.idleBlocked(panel) else { return }
                AppModel.shared.returnToSmall = false
                self.tuck()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        collapseTimer = timer
    }

    /// 숨은 창 크기: 할 일이 없으면 아이콘만, 있으면 카드 더미(마우스를 올리면 펼친 만큼)
    private var tuckHover = false
    var tuckedSize: NSSize {
        let icon = NSSize(width: TuckedView.iconSize, height: TuckedView.iconSize)
        let count = TuckedView.items(AppModel.shared.store, now: Date()).count
        guard tuckHover, count > 0 else { return icon }
        let shown = min(count, TuckedView.maxShown)
        let undo = AppModel.shared.tuckedUndo != nil
        let footer: CGFloat = undo ? 34 : (count > shown ? 28 : 0)
        let cards = CGFloat(shown) * TuckedView.cardHeight + CGFloat(shown - 1) * TuckedView.gap
        return NSSize(width: TuckedView.cardWidth + 16, height: TuckedView.handleHeight + cards + footer + 14)
    }

    /// 숨은 창이 화면 오른쪽에 붙어 있는지(펼친 카드를 그쪽에 맞춘다)
    var tuckedOnRight: Bool {
        guard let panel else { return true }
        let screen = (panel.screen ?? NSScreen.main)?.visibleFrame ?? panel.frame
        return panel.frame.midX >= screen.midX
    }

    func setTuckedHover(_ inside: Bool) {
        guard AppModel.shared.tucked, inside != tuckHover else { return }
        tuckHover = inside
        if inside {
            refreshTucked()  // 펼칠 자리를 먼저 만들고 카드가 그 안으로 펼쳐진다
        } else {
            // 카드가 다 접힌 뒤에 줄인다(먼저 줄이면 접히는 카드가 잘린다)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.34) { [weak self] in
                guard let self, !self.tuckHover else { return }
                self.refreshTucked()
            }
        }
    }

    /// 숨은 창을 지금 내용에 맞는 크기로. 윗변과 화면 쪽 모서리를 붙잡는다.
    func refreshTucked() {
        guard let panel, AppModel.shared.tucked else { return }
        let size = tuckedSize
        var frame = panel.frame
        guard frame.size != size else { return }
        let screen = (panel.screen ?? NSScreen.main)?.visibleFrame ?? frame
        if frame.midX >= screen.midX { frame.origin.x = frame.maxX - size.width }
        frame.origin.y = frame.maxY - size.height
        frame.size = size
        applySizeLimits(size)
        panel.setFrame(frame, display: true, animate: false)
    }

    /// 창이 화면 밖으로 삐져나가 있으면(저장된 위치가 다른 모니터 기준이었거나, 화면보다 크면) 안으로 들인다.
    func keepOnScreen(animate: Bool) {
        guard let panel else { return }
        var frame = panel.frame
        let screens = NSScreen.screens
        let best = screens.max { a, b in
            let ia = a.visibleFrame.intersection(frame), ib = b.visibleFrame.intersection(frame)
            return ia.width * ia.height < ib.width * ib.height
        }
        guard let screen = (best ?? NSScreen.main)?.visibleFrame else { return }
        let margin: CGFloat = 8
        frame.size.width = min(frame.width, screen.width - margin * 2)
        frame.size.height = min(frame.height, screen.height - margin * 2)
        frame.origin.x = min(max(frame.origin.x, screen.minX + margin), screen.maxX - margin - frame.width)
        frame.origin.y = min(max(frame.origin.y, screen.minY + margin), screen.maxY - margin - frame.height)
        guard frame != panel.frame else { return }
        panel.setFrame(frame, display: true, animate: animate)
    }

    /// 작은 네모로 숨기기: 지금 크기를 기억해 두고, 가까운 화면 모서리 쪽으로 줄인다.
    func tuck() {
        guard let panel, !AppModel.shared.tucked else { return }
        collapseTimer?.invalidate()
        let from = panel.frame
        UserDefaults.standard.set(NSStringFromRect(from), forKey: "tuckedFrom")
        let screen = (panel.screen ?? NSScreen.main)?.visibleFrame ?? from
        tuckHover = false
        let size = tuckedSize
        var frame = from
        frame.origin.x = from.midX >= screen.midX ? from.maxX - size.width : from.minX
        frame.origin.y = from.maxY - size.height  // 윗변을 붙잡고(머리가 있던 자리에 남는다)
        frame.size = size
        if panel.isKeyWindow { releaseFocus() }
        AppModel.shared.returnToSmall = false
        crossfade(out: 0.22, in: 0.28) { [self] in
            AppModel.shared.tucked = true
            applyTuckedChrome()
            applySizeLimits()
            panel.setFrame(frame, display: true, animate: false)
        }
    }

    // MARK: 부드럽게 바꾸기

    /// 바꾸는 동안엔 흐리게 하기(updateFade)가 끼어들지 않게
    private var transitioning = false

    private var targetAlpha: CGFloat {
        guard let panel else { return 1 }
        let model = AppModel.shared
        let active = hovering || panel.isKeyWindow
        let idle = min(max(model.idleOpacity, 0.3), 1)
        return active ? 1 : (model.fadeWhenIdle ? min(0.3, idle) : idle)
    }

    /// 스르륵 사라진 뒤 바꾸고 다시 나타난다(창 크기가 바뀌며 내용이 덜컥 다시 그려지는 걸 감춘다).
    /// '동작 줄이기'를 켰으면 바로 바꾼다.
    private func crossfade(out: TimeInterval, in fadeIn: TimeInterval, _ swap: @escaping () -> Void) {
        guard let panel else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || Sandbox.active {
            swap()
            updateFade()
            return
        }
        transitioning = true
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = out
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                swap()
                // 내용이 새로 그려질 틈을 한 번 주고 나타난다
                DispatchQueue.main.async {
                    NSAnimationContext.runAnimationGroup({ context in
                        context.duration = fadeIn
                        context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                        panel.animator().alphaValue = self.targetAlpha
                    }, completionHandler: {
                        MainActor.assumeIsolated { self.transitioning = false }
                    })
                }
            }
        })
    }

    /// 숨은 동안은 창 배경·그림자 없이 아이콘만(흰 네모 테두리가 바탕화면에 남지 않게)
    private func applyTuckedChrome() {
        let tucked = AppModel.shared.tucked
        backdrop?.layer?.backgroundColor = tucked ? NSColor.clear.cgColor : NSColor.white.cgColor
        panel?.hasShadow = !tucked
        panel?.invalidateShadow()
    }

    /// 처음 펼칠 때 한 번만: 왜 작아졌는지, 어디서 끄는지
    private func explainTuckOnce() {
        let key = "didExplainTuck"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            AppModel.shared.store.show("안 쓸 때는 작게 숨어요 · ⋯ 메뉴에서 끌 수 있어요", emoji: "🫥")
        }
    }

    /// 다시 펼치기: 숨기 전 크기로. 작은 네모를 옮겼으면 그 자리를 기준으로.
    func untuck() {
        guard let panel, AppModel.shared.tucked else { return }
        AppModel.shared.tuckedUndo = nil
        let small = panel.frame
        var frame = NSRectFromString(UserDefaults.standard.string(forKey: "tuckedFrom") ?? "")
        if frame.width < 100 { frame.size = AppModel.shared.sizePreset.size }
        let screen = (panel.screen ?? NSScreen.main)?.visibleFrame ?? frame
        frame.origin.x = small.midX >= screen.midX ? small.maxX - frame.width : small.minX
        frame.origin.y = small.maxY - frame.height
        frame.origin.x = min(max(frame.origin.x, screen.minX), screen.maxX - frame.width)
        frame.origin.y = min(max(frame.origin.y, screen.minY), screen.maxY - frame.height)
        crossfade(out: 0.14, in: 0.26) { [self] in
            AppModel.shared.tucked = false
            applyTuckedChrome()
            applySizeLimits()
            panel.setFrame(frame, display: true, animate: false)
            keepOnScreen(animate: false)
        }
        explainTuckOnce()
        scheduleAutoCollapse()
    }

    /// 쓰는 중이면 접지 않는다: 마우스가 위에 있거나, 글을 적는 중이거나(커서가 입력칸에), 메뉴가 열려 있거나, 적던 글이 있으면.
    /// 눌러서 펼치기만 했을 때(창이 앞에 왔을 뿐)는 마우스가 떠나면 접는다.
    private func idleBlocked(_ panel: NSPanel) -> Bool {
        let typing = panel.isKeyWindow && (panel.firstResponder is NSTextView || panel.firstResponder is NSTextField)
        return hovering || typing || !(panel.childWindows ?? []).isEmpty || !AppModel.shared.draft.isEmpty
    }

    // MARK: 입력

    func focusAddField() {
        untuck()
        let wasHidden = currentLayout == .small || AppModel.shared.showTrash || AppModel.shared.showStats || AppModel.shared.compact
        AppModel.shared.ensureListVisible()
        // 입력칸이 새로 그려진 뒤에 커서를 둔다. 펼치는 중이면 금방 한 번, 다 그린 뒤 한 번 더
        // ('작게'에서 +를 누르자마자 친 글자가 사라지지 않게).
        for delay in wasHidden ? [0.08, 0.35] : [0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                NotificationCenter.default.post(name: .focusAddField, object: nil)
            }
        }
    }

    /// ⌃⌥D: 보이면 숨기고, 숨어 있거나 창 뒤에 있으면 앞으로 꺼낸다.
    func toggleShown() {
        let onTop = AppModel.shared.pinMode == .floating || (AppModel.shared.pinMode == .auto && !fullScreenAppInFront)
        if panel.isVisible && (panel.isKeyWindow || onTop) {
            hide()
            // 숨기고 나면 키보드를 원래 쓰던 앱으로
            if NSApp.isActive { NSApp.deactivate() }
        } else {
            if !panel.isVisible { show() }
            reveal()
        }
    }

    /// 바탕화면 모드에서도 잠깐 앞으로 꺼내 보여 준다. 다른 곳을 누르면 원래 자리로.
    func reveal() {
        untuck()
        raised = true
        applyLevel()
        panel.makeKeyAndOrderFront(nil)
    }

    /// ⌃⌥T: 어디서든 입력칸으로. 바탕화면 모드면 입력하는 동안만 앞으로 올라온다.
    func toggleQuickAdd() {
        if panel.isKeyWindow && panel.isVisible {
            releaseFocus()
            return
        }
        untuck()
        raised = true
        applyLevel()
        panel.makeKeyAndOrderFront(nil)
        focusAddField()
    }

    /// 입력을 마치고 원래 쓰던 앱으로 키보드를 돌려준다.
    func releaseFocus() {
        guard panel.isKeyWindow || Sandbox.active else { return }
        panel.makeFirstResponder(nil)
        if Sandbox.active {
            Sandbox.note("키보드를 원래 앱으로 돌려줌")
        } else if NSApp.isActive {
            NSApp.deactivate()
        } else {
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
    }

    /// 메뉴 막대가 없는 앱이라 편집 단축키를 직접 이어 준다.
    func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.command), !flags.contains(.control), !flags.contains(.option) else { return false }
        let shift = flags.contains(.shift)
        let editor = panel.firstResponder as? NSTextView

        switch Int(event.keyCode) {
        case kVK_ANSI_X: return NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: panel)
        case kVK_ANSI_C: return NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: panel)
        case kVK_ANSI_V:
            // 여러 줄이면 줄마다 할 일로
            if let field = editor?.delegate as? FocusAwareTextField, let handler = field.onPasteLines,
               let text = Sandbox.active ? Sandbox.clipboard : NSPasteboard.general.string(forType: .string),
               text.contains(where: \.isNewline), handler(text) {
                return true
            }
            if Sandbox.active {
                editor?.insertText(Sandbox.clipboard, replacementRange: editor?.selectedRange() ?? NSRange(location: NSNotFound, length: 0))
                return true
            }
            return NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: panel)
        case kVK_ANSI_A: return NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: panel)
        case kVK_ANSI_Z:
            // 칸에 글이 있고 글자 되돌리기가 있으면 글자부터, 빈 칸이면 목록 되돌리기(추가 직후 ⌘Z로 추가 취소)
            if let editor, !editor.string.isEmpty, let undoManager = editor.undoManager,
               shift ? undoManager.canRedo : undoManager.canUndo {
                shift ? undoManager.redo() : undoManager.undo()
            } else if shift {
                AppModel.shared.store.redo()
            } else {
                AppModel.shared.store.undo()
            }
            return true
        case kVK_ANSI_N where !shift:
            focusAddField()
            return true
        case kVK_ANSI_F where !shift:
            AppModel.shared.openSearch()
            return true
        case kVK_ANSI_D where shift == false && AppModel.shared.visibleCursor != nil && editor == nil:
            // ⌘D: 고른 할 일 하루 미루기
            if let id = AppModel.shared.visibleCursor { AppModel.shared.store.snooze(id) }
            return true
        case kVK_ANSI_W where !shift:
            hide()
            return true
        case kVK_ANSI_Comma where !shift:
            SettingsController.shared.show()
            return true
        case kVK_ANSI_Equal:
            // ⌘+ (⌘=) 크게 · ⌘- 작게
            AppModel.shared.stepSize(1)
            return true
        case kVK_ANSI_Minus where !shift:
            AppModel.shared.stepSize(-1)
            return true
        case kVK_ANSI_1 where !shift, kVK_ANSI_2 where !shift, kVK_ANSI_3 where !shift, kVK_ANSI_4 where !shift:
            // ⌘1 작게 · ⌘2 세로 · ⌘3 가로 · ⌘4 크게
            let presets: [Int: SizePreset] = [kVK_ANSI_1: .small, kVK_ANSI_2: .tall, kVK_ANSI_3: .wide, kVK_ANSI_4: .large]
            if let preset = presets[Int(event.keyCode)] { AppModel.shared.sizePreset = preset }
            return true
        case kVK_Delete where !shift:
            // 키보드로 고른 항목 지우기. 실수로 지우지 않게 ⌫ 하나로는 지우지 않는다.
            let model = AppModel.shared
            guard editor == nil, let id = model.visibleCursor, !model.showTrash, !model.showStats, currentLayout != .small else { return false }
            model.moveCursor(1)
            if model.cursorID == id { model.cursorID = nil }
            model.store.remove(id)
            return true
        default:
            return false
        }
    }

    /// 입력칸 밖에서: ↑↓ 고르기, Space 완료, Return 펼치기, 1·2·3·0 우선순위, Esc 풀기 (삭제는 ⌘⌫)
    func handleNavigation(_ event: NSEvent) -> Bool {
        guard panel.isKeyWindow || Sandbox.active else { return false }
        // 목록이 보일 때만(작게·휴지통·기록에선 보이지 않는 항목을 끝내거나 지우지 않게)
        let model = AppModel.shared
        let responder = panel.firstResponder
        let typing = responder is NSTextView || responder is NSTextField || responder is NSDatePicker
        // 휴지통·기록 화면은 Esc로 닫는다
        if (model.showTrash || model.showStats) && Int(event.keyCode) == kVK_Escape && !typing {
            withAnimation(.snappy(duration: 0.2)) { _ = model.escape() }
            return true
        }
        guard !model.compact, !model.showTrash, !model.showStats, currentLayout != .small else { return false }
        if typing { return false }
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }

        switch Int(event.keyCode) {
        case kVK_DownArrow:
            model.moveCursor(1)
        case kVK_UpArrow:
            model.moveCursor(-1)
        case kVK_Space:
            guard let id = model.visibleCursor else { return false }
            withAnimation(.snappy(duration: 0.25)) { model.store.toggle(id) }
        case kVK_Return:
            guard let id = model.visibleCursor else { return false }
            let opening = model.expandedID != id
            // 펼치면 바로 제목을 고칠 수 있게 커서를 둔다
            if opening { model.titleFocusID = id }
            withAnimation(.snappy(duration: 0.2)) { model.expandedID = opening ? id : nil }
        case kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_0:
            guard let id = model.visibleCursor else { return false }
            let level: [Int: Priority] = [kVK_ANSI_1: .high, kVK_ANSI_2: .medium, kVK_ANSI_3: .low, kVK_ANSI_0: .none]
            withAnimation(.snappy(duration: 0.25)) { model.store.setPriority(id, level[Int(event.keyCode)] ?? .none) }
        case kVK_Escape:
            return withAnimation(.snappy(duration: 0.2)) { model.escape() }
        default:
            return false
        }
        return true
    }

    func windowDidBecomeKey(_ notification: Notification) {
        // 앱이 활성화되지 않은 채로 입력을 받으면 한글이 "ㅅㅡㅌ"처럼 낱자로 들어간다.
        if !NSApp.isActive { NSApp.activate() }
        updateFade()
        scheduleAutoCollapse()
    }

    func windowDidResignKey(_ notification: Notification) {
        if raised {
            raised = false
            applyLevel()
        }
        // '작게'에서 잠깐 펼쳤으면 다른 곳을 누르면 돌아간다.
        if AppModel.shared.returnToSmall {
            AppModel.shared.returnToSmall = false
            apply(.small)
        }
        updateFade()
        scheduleAutoCollapse()
    }
}

// MARK: - Global hot key

/// 전역 단축키 하나. 여러 개를 등록해도 눌린 키의 id를 보고 자기 것만 처리하고,
/// 나머지는 다음 처리기로 넘긴다.
final class HotKey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let id: UInt32
    private let action: () -> Void

    init(id: UInt32, keyCode: Int, modifiers: Int, action: @escaping () -> Void) {
        self.id = id
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var pressed = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &pressed)
            let me = Unmanaged<HotKey>.fromOpaque(userData).takeUnretainedValue()
            guard pressed.id == me.id else { return OSStatus(eventNotHandledErr) }
            me.action()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)

        let hotKeyID = EventHotKeyID(signature: OSType(0x4454_4F44), id: id)  // 'DTOD'
        RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), hotKeyID, GetApplicationEventTarget(), 0, &ref)
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
    }
}
