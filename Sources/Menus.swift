import AppKit
import SwiftUI

// 시스템 드롭다운 대신 쓰는 토스식 메뉴 카드.
// 흰 바탕 · 큰 글씨 · 토스페이스 이모지 · 오른쪽 회색 설명 · 테마색 체크.
// 하위 메뉴는 옆으로 튀어나오지 않고 같은 카드 안에서 다음 쪽으로 넘긴다.

struct MenuItem {
    var title: String
    var emoji: String?
    var icon: String?
    /// 제목 아래 작은 회색 줄(되돌릴 내용 등)
    var subtitle: String?
    /// 오른쪽 회색 글(단축키·개수·날짜)
    var detail: String?
    var checked = false
    var destructive = false
    var enabled = true
    let action: () -> Void
}

struct MenuChip {
    let label: String
    var on = false
    let action: () -> Void
}

struct MenuPage {
    let title: String
    var emoji: String?
    var icon: String?
    var detail: String?
    let entries: () -> [MenuEntry]
}

enum MenuEntry {
    case item(MenuItem)
    case page(MenuPage)
    /// 한 줄에 고르는 칩(크기 · 우선순위)
    case chips(String, [MenuChip])
    case header(String)
    case note(String)
    case divider
}

/// 메뉴 카드 본체. 팝오버 안에 넣는다.
struct MenuCard: View {
    let entries: [MenuEntry]
    let dismiss: () -> Void
    var width: CGFloat = 248
    @State private var page: MenuPage?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let page {
                HStack(spacing: 6) {
                    Text(page.title)
                        .font(.pd(13, .bold))
                        .foregroundStyle(Grey.g800)
                    Spacer(minLength: 4)
                    Button("뒤로") { withAnimation(.snappy(duration: 0.15)) { self.page = nil } }
                        .buttonStyle(.plain)
                        .font(.pd(12, .semibold))
                        .foregroundStyle(Grey.g500)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Grey.g100))
                }
                .padding(.horizontal, 10)
                .padding(.top, 4)
                .padding(.bottom, 6)
                list(page.entries())
            } else {
                list(entries)
            }
        }
        .padding(6)
        .frame(width: width)
        .background(Color.white)
    }

    @ViewBuilder private func list(_ entries: [MenuEntry]) -> some View {
        ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
            switch entry {
            case .item(let item):
                MenuRowButton(item: item) { run(item) }
            case .page(let next):
                MenuRowButton(item: MenuItem(title: next.title, emoji: next.emoji, icon: next.icon, detail: next.detail) {}) {
                    withAnimation(.snappy(duration: 0.15)) { page = next }
                }
            case .chips(let title, let chips):
                VStack(alignment: .leading, spacing: 6) {
                    if !title.isEmpty {
                        Text(title)
                            .font(.pd(11.5, .bold))
                            .foregroundStyle(Grey.g400)
                    }
                    HStack(spacing: 4) {
                        ForEach(Array(chips.enumerated()), id: \.offset) { _, chip in
                            MenuChipButton(chip: chip) {
                                dismiss()
                                DispatchQueue.main.async { chip.action() }
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            case .header(let text):
                Text(text)
                    .font(.pd(11.5, .bold))
                    .foregroundStyle(Grey.g400)
                    .padding(.horizontal, 10)
                    .padding(.top, 8)
                    .padding(.bottom, 2)
            case .note(let text):
                Text(text)
                    .font(.pd(11.5, .medium))
                    .foregroundStyle(Grey.g400)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            case .divider:
                Rectangle()
                    .fill(Grey.g100)
                    .frame(height: 1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
            }
        }
    }

    /// 팝오버를 먼저 닫고 동작한다(창을 바꾸는 동작이 팝오버와 엉키지 않게).
    private func run(_ item: MenuItem) {
        guard item.enabled else { return }
        dismiss()
        DispatchQueue.main.async { item.action() }
    }
}

private struct MenuRowButton: View {
    @Environment(\.palette) private var palette
    let item: MenuItem
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Group {
                    if let emoji = item.emoji {
                        Emoji(emoji, size: 15)
                    } else if let icon = item.icon {
                        Image(systemName: icon)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(item.destructive ? Grey.red : Grey.g500)
                    }
                }
                .frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .font(.pd(13.5, .semibold))
                        .foregroundStyle(item.destructive ? Grey.red : Grey.g900)
                    if let subtitle = item.subtitle {
                        Text(subtitle)
                            .font(.pd(11.5, .medium))
                            .foregroundStyle(Grey.g400)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                if let detail = item.detail {
                    Text(detail)
                        .font(.pd(12, .medium))
                        .monospacedDigit()
                        .foregroundStyle(Grey.g400)
                        .fixedSize()
                }
                if item.checked {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(palette.strong)
                }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: item.subtitle == nil ? 34 : 42)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(hovering && item.enabled ? Grey.g100 : Color.clear))
            .contentShape(Rectangle())
            .opacity(item.enabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct MenuChipButton: View {
    @Environment(\.palette) private var palette
    let chip: MenuChip
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(chip.label)
                .font(.pd(12, .semibold))
                .foregroundStyle(chip.on ? palette.onAccent : Grey.g700)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(Capsule().fill(chip.on ? palette.accent : Grey.g100))
                .fixedSize()
        }
        .buttonStyle(.plain)
    }
}

/// 누르면 메뉴 카드가 뜨는 버튼(시스템 드롭다운 대신)
struct MenuButton<Label: View>: View {
    @Environment(\.palette) private var palette
    var width: CGFloat = 248
    var help: String?
    let entries: () -> [MenuEntry]
    @ViewBuilder let label: () -> Label
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: { label() }
            .buttonStyle(.plain)
            .help(help ?? "")
            .popover(isPresented: $open, arrowEdge: .bottom) {
                MenuCard(entries: entries(), dismiss: { open = false }, width: width)
                    .environment(\.palette, palette)
            }
    }
}

/// 오른쪽 클릭(또는 Control 클릭)한 자리를 알려 준다. 왼쪽 클릭·끌기·마우스 올리기는 그대로 아래로 통과.
struct RightClickCatcher: NSViewRepresentable {
    let onRightClick: (CGPoint) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.onRightClick = onRightClick
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.onRightClick = onRightClick
    }

    final class CatcherView: NSView {
        var onRightClick: (CGPoint) -> Void = { _ in }
        override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent else { return nil }
            let right = event.type == .rightMouseDown
                || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
            return right ? super.hitTest(point) : nil
        }

        override func rightMouseDown(with event: NSEvent) {
            onRightClick(convert(event.locationInWindow, from: nil))
        }

        override func mouseDown(with event: NSEvent) {
            onRightClick(convert(event.locationInWindow, from: nil))
        }
    }
}

extension View {
    /// 오른쪽 클릭하면 그 자리에 메뉴 카드를 띄운다(.contextMenu의 시스템 메뉴 대신).
    func cardMenu(width: CGFloat = 248, entries: @escaping () -> [MenuEntry]) -> some View {
        modifier(CardMenuModifier(width: width, entries: entries))
    }
}

private struct CardMenuModifier: ViewModifier {
    @Environment(\.palette) private var palette
    let width: CGFloat
    let entries: () -> [MenuEntry]
    @State private var point: CGPoint?

    func body(content: Content) -> some View {
        content
            .overlay(RightClickCatcher { point = $0 })
            .popover(
                isPresented: Binding(get: { point != nil }, set: { if !$0 { point = nil } }),
                attachmentAnchor: .rect(.rect(CGRect(origin: point ?? .zero, size: CGSize(width: 1, height: 1)))),
                arrowEdge: .bottom
            ) {
                MenuCard(entries: entries(), dismiss: { point = nil }, width: width)
                    .environment(\.palette, palette)
            }
    }
}
