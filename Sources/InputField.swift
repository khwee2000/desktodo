import AppKit
import SwiftUI

extension Notification.Name {
    static let focusAddField = Notification.Name("DeskTodo.focusAddField")
    /// userInfo: "text" 붙일 글, "replace" true면 통째로 바꾼다
    static let insertIntoAddField = Notification.Name("DeskTodo.insertIntoAddField")
    static let focusSearchField = Notification.Name("DeskTodo.focusSearchField")
    /// object: 할 일 id. 펼친 할 일의 제목 칸으로 커서를 옮긴다.
    static let focusTitleField = Notification.Name("DeskTodo.focusTitleField")
}

final class FocusAwareTextField: NSTextField {
    var onFocus: () -> Void = {}
    /// 여러 줄을 붙여넣을 때. true를 돌려주면 처리한 것으로 본다.
    var onPasteLines: ((String) -> Bool)?

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocus() }
        return accepted
    }
}

/// 한글 조합 중에 Enter를 눌러도 마지막 글자가 남거나 빠지지 않는 입력칸.
struct InputField: NSViewRepresentable {
    var text = ""
    var placeholder = ""
    var fontSize: CGFloat = 13.5
    var weight: Font.Weight = .medium
    var focusOnAppear = false
    var focusTrigger: Notification.Name?
    /// focusTrigger 알림의 object가 이 id일 때만(여러 칸이 같은 알림을 들을 때)
    var focusID: UUID?
    var insertTrigger: Notification.Name?
    /// 편집 중이 아닐 때 text가 바뀌면 칸에도 반영한다(제목 칸).
    var syncText = false
    var onFocusChange: (Bool) -> Void = { _ in }
    var onChange: (String) -> Void = { _ in }
    /// true를 돌려주면 칸을 비우고 계속 입력한다.
    var onSubmit: (String) -> Bool
    var onCancel: () -> Void = {}
    var onEndEditing: (String) -> Void = { _ in }
    var onPasteLines: ((String) -> Bool)?
    /// Esc에 쓰던 글을 지울지. 할 일 입력칸은 초안을 남긴다(잠깐 다른 데 보려고 Esc를 누르는 일이 많아서).
    var clearOnCancel = true
    /// ↑·↓로 칸을 빠져나가 목록으로. true를 돌려주면 처리한 것으로 본다.
    var onMoveVertical: ((Int) -> Bool)?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> FocusAwareTextField {
        let field = FocusAwareTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = Fonts.nsFont(fontSize, weight)
        field.textColor = NSColor(hex: 0x191F28)
        field.placeholderAttributedString = placeholderText
        field.stringValue = text
        field.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator

        let coordinator = context.coordinator
        field.onFocus = { [weak coordinator] in coordinator?.didFocus() }
        field.onPasteLines = onPasteLines

        if let focusTrigger {
            coordinator.focusObserver = NotificationCenter.default.addObserver(
                forName: focusTrigger, object: nil, queue: .main
            ) { [weak field, weak coordinator] note in
                let target = note.object as? UUID
                MainActor.assumeIsolated {
                    guard let field, let coordinator else { return }
                    if let target, target != coordinator.parent.focusID { return }
                    Coordinator.focus(field)
                }
            }
        }
        if let insertTrigger {
            coordinator.insertObserver = NotificationCenter.default.addObserver(
                forName: insertTrigger, object: nil, queue: .main
            ) { [weak field, weak coordinator] note in
                let text = note.userInfo?["text"] as? String ?? ""
                let replace = note.userInfo?["replace"] as? Bool ?? false
                MainActor.assumeIsolated {
                    guard let field, let coordinator else { return }
                    coordinator.insert(text, replace: replace, into: field)
                }
            }
        }
        if focusOnAppear {
            DispatchQueue.main.async { [weak field] in
                MainActor.assumeIsolated {
                    guard let field else { return }
                    Coordinator.focus(field)
                }
            }
        }
        return field
    }

    func updateNSView(_ field: FocusAwareTextField, context: Context) {
        context.coordinator.parent = self
        field.onPasteLines = onPasteLines
        let font = Fonts.nsFont(fontSize, weight)
        if field.font != font {
            field.font = font
            field.placeholderAttributedString = placeholderText
        }
        if syncText && field.currentEditor() == nil && field.stringValue != text {
            field.stringValue = text
        }
        if field.placeholderAttributedString?.string != placeholder {
            field.placeholderAttributedString = placeholderText
        }
    }

    private var placeholderText: NSAttributedString {
        NSAttributedString(string: placeholder, attributes: [
            .foregroundColor: NSColor(hex: 0xB0B8C1),
            .font: Fonts.nsFont(fontSize, weight),
        ])
    }

    static func dismantleNSView(_ field: FocusAwareTextField, coordinator: Coordinator) {
        for observer in [coordinator.focusObserver, coordinator.insertObserver].compactMap({ $0 }) {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: InputField
        var focusObserver: NSObjectProtocol?
        var insertObserver: NSObjectProtocol?
        private var finished = false

        /// 칩을 눌러 "내일", "!1" 같은 말을 끝에 붙이거나 예시로 통째로 바꾼다.
        func insert(_ text: String, replace: Bool, into field: NSTextField) {
            field.window?.makeFirstResponder(field)
            guard let editor = field.currentEditor() as? NSTextView else { return }
            if editor.hasMarkedText() { editor.unmarkText() }
            let current = replace ? "" : editor.string.trimmingCharacters(in: .whitespaces)
            editor.string = current.isEmpty ? text : current + " " + text
            editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
            Self.forgetTyping(editor)
            parent.onChange(editor.string)
        }

        /// 글을 코드로 바꾼 뒤엔 칸의 글자 되돌리기 기록을 비운다.
        /// 남겨 두면 ⌘Z가 이미 없는 글자 범위를 되돌리려다 아무 일도 못 한다(추가 직후 ⌘Z가 안 먹던 원인).
        static func forgetTyping(_ editor: NSTextView) {
            editor.undoManager?.removeAllActions(withTarget: editor)
            editor.breakUndoCoalescing()
        }

        init(_ parent: InputField) { self.parent = parent }

        /// 칸에 커서를 두되 글 전체를 고르지 않고 끝에 둔다(고치려다 통째로 덮어쓰지 않게)
        @MainActor
        static func focus(_ field: NSTextField) {
            guard field.window?.makeFirstResponder(field) == true, let editor = field.currentEditor() else { return }
            editor.selectedRange = NSRange(location: (editor.string as NSString).length, length: 0)
        }

        func didFocus() {
            finished = false
            parent.onFocusChange(true)
        }

        func controlTextDidChange(_ notification: Notification) {
            // Enter로 한 번 고친 뒤 다시 고치는 중이면, 다른 곳을 눌러 끝낼 때도 반영해야 한다.
            finished = false
            guard let editor = notification.userInfo?["NSFieldEditor"] as? NSTextView else { return }
            parent.onChange(editor.string)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                if textView.hasMarkedText() {
                    textView.unmarkText()
                    textView.inputContext?.discardMarkedText()
                }
                if parent.onSubmit(textView.string) {
                    textView.string = ""
                    Self.forgetTyping(textView)
                    parent.onChange("")
                } else {
                    finished = true
                }
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                finished = true
                textView.inputContext?.discardMarkedText()
                if parent.clearOnCancel {
                    textView.string = ""
                    Self.forgetTyping(textView)
                    parent.onChange("")
                }
                parent.onCancel()
                return true
            case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
                guard !textView.hasMarkedText(), let move = parent.onMoveVertical else { return false }
                return move(selector == #selector(NSResponder.moveDown(_:)) ? 1 : -1)
            default:
                return false
            }
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            parent.onFocusChange(false)
            guard !finished, let field = notification.object as? NSTextField else { return }
            finished = true
            parent.onEndEditing(field.stringValue)
        }
    }
}
