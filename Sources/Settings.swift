import AppKit
import SwiftUI

// 설정 창(⌘,). 한 번 정하면 끝나는 설정, 입력 규칙·단축키 안내, 권한 상태를 한곳에 모은다.
// 위젯의 ··· 메뉴에는 자주 쓰는 동작만 남긴다.

/// 시험용 앱에서는 키보드를 받지 않는다(사용자의 키 입력을 가로채지 않게).
final class SettingsWindow: NSWindow {
    override var canBecomeKey: Bool { !Sandbox.active }
}

@MainActor
final class SettingsController: NSObject, NSWindowDelegate {
    static let shared = SettingsController()
    private var window: NSWindow?
    private var keyMonitor: Any?

    /// activate: 시험용 앱에서는 false로 불러 다른 앱의 포커스를 뺏지 않는다.
    func show(activate: Bool = true) {
        if window == nil {
            let model = AppModel.shared
            let root = SettingsView()
                .environmentObject(model)
                .environmentObject(model.store)
                .environmentObject(CalendarFeed.shared)
            let window = SettingsWindow(
                contentRect: NSRect(x: 0, y: 0, width: 440, height: 640),
                // 제목줄 아래부터 그린다(스크롤한 글이 제목·창 단추 밑으로 비치지 않게)
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "마이챙김 설정"
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .aqua)
            window.backgroundColor = .white
            window.contentView = FirstClickHostingView(rootView: root)
            window.delegate = self
            // 위젯을 '항상 위'로 두어도 설정 창이 그 아래에 깔리지 않게
            window.level = .floating
            window.center()
            if Sandbox.active {
                // 시험용: 사용자 화면을 가리지 않게 바탕화면 쪽에 두고, 진짜 마우스는 통과시킨다. 위젯 왼쪽에 붙인다.
                window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
                window.ignoresMouseEvents = true
                if let panel = PanelController.shared.window {
                    window.setFrameTopLeftPoint(NSPoint(x: panel.frame.minX - window.frame.width - 12, y: panel.frame.maxY))
                }
            }
            self.window = window
            // 메뉴 막대 없는 앱이라 Esc·⌘W를 직접 받는다.
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak window] event in
                let close = MainActor.assumeIsolated { () -> Bool in
                    guard let window, window.isKeyWindow else { return false }
                    let cmd = event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command
                    if event.keyCode == 53 || (cmd && event.keyCode == 13) {  // Esc · ⌘W
                        window.performClose(nil)
                        return true
                    }
                    return false
                }
                return close ? nil : event
            }
        }
        if activate && !Sandbox.active { NSApp.activate() }
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: TodoStore
    @EnvironmentObject private var feed: CalendarFeed

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("설정")
                    .font(.pd(22, .bold))
                    .foregroundStyle(Grey.g900)
                    .padding(.top, 8)

                section("화면") {
                    SegmentRow(title: "위치", selection: $model.pinMode,
                               options: [(.auto, "자동"), (.floating, "항상 위"), (.desktop, "바탕화면")],
                               caption: model.pinMode.caption)
                    SegmentRow(title: "글자 크기", selection: $model.textScale,
                               options: TextScale.allCases.map { ($0, $0.label) })
                    ToggleRow(title: "요약 카드", isOn: $model.showSummary)
                    ToggleRow(title: "주간 달력", isOn: $model.showWeek)
                    ToggleRow(title: "캘린더 일정 함께 보기", isOn: $model.showCalendar,
                              caption: calendarCaption)
                    SegmentRow(title: "쉴 때 불투명도",
                               selection: Binding(get: { OpacityLevel.all.min { abs($0.value - model.idleOpacity) < abs($1.value - model.idleOpacity) } ?? OpacityLevel.all[0] },
                                                  set: { model.idleOpacity = $0.value }),
                               options: OpacityLevel.all.map { ($0, $0.label) },
                               caption: "마우스를 올리거나 적는 동안은 늘 또렷해요.")
                    ToggleRow(title: "마우스를 올릴 때만 선명하게", isOn: $model.fadeWhenIdle)
                    ToggleRow(title: "안 쓸 때 작게 숨기기", isOn: $model.autoCollapse,
                              caption: "오늘 할 일 개수만 보이는 작은 네모가 돼요. 누르면 다시 펼쳐져요.")
                    SegmentRow(title: "숨기까지", selection: $model.collapseDelay,
                               options: [(5.0, "5초"), (10.0, "10초"), (30.0, "30초"), (60.0, "1분")])
                        .disabled(!model.autoCollapse)
                        .opacity(model.autoCollapse ? 1 : 0.45)
                    ToggleRow(title: "메뉴 막대에 남은 개수", isOn: $model.menuBarCount)
                }

                section("알림") {
                    ToggleRow(title: "알림 받기", isOn: $model.notify,
                              caption: Alerts.shared.denied ? "시스템 설정에서 꺼져 있어요" : nil,
                              action: Alerts.shared.denied ? ("허용하기", Permissions.openNotifications) : nil)
                    SegmentRow(title: "알림 시각", selection: $model.leadMinutes,
                               options: [(0, "정시"), (10, "10분 전"), (30, "30분 전"), (60, "1시간 전")],
                               caption: "시간이 있는 할 일을 미리 알려 줘요.")
                        .disabled(!model.notify)
                        .opacity(model.notify ? 1 : 0.45)
                    ToggleRow(title: "아침 9시에 오늘 할 일 요약", isOn: $model.morningSummary,
                              caption: "월요일엔 지난주 완료 수도 함께")
                        .disabled(!model.notify)
                    ToggleRow(title: "우선순위 높음은 전날 밤 9시에도", isOn: $model.highAlertEve)
                        .disabled(!model.notify)
                }

                section("자동으로") {
                    ToggleRow(title: "iCloud Drive에 저장 (맥 여러 대)",
                              isOn: Binding(get: { DataLocation.usesCloud }, set: { AppModel.shared.switchStorage(toCloud: $0) }),
                              caption: DataLocation.cloudAvailable
                                ? "‘iCloud Drive/마이챙김’ 폴더에 저장해요. 같은 Apple ID의 다른 맥에서도 켜면 같은 할 일을 봐요. 두 맥에서 동시에 고치면 나중 것이 남아요."
                                : "이 맥에서 iCloud Drive가 꺼져 있어요. 시스템 설정 › Apple ID › iCloud에서 켜 주세요.")
                        .disabled(!DataLocation.cloudAvailable && !DataLocation.usesCloud)
                    ToggleRow(title: "미리 알림과 연동 (아이폰)", isOn: $model.remindersSync,
                              caption: "미리 알림의 ‘마이챙김’ 목록과 맞춰요. 아이폰에서 완료하거나 새로 적으면 여기에도 들어와요.")
                    ToggleRow(title: "날짜 있는 일은 캘린더 앱에도 등록", isOn: $model.calendarSync,
                              caption: "‘할 일’ 캘린더에 들어가요. iCloud면 아이폰에도 보여요.")
                    ToggleRow(title: "복사한 글에서 일정 찾기", isOn: $model.clipboardFind,
                              caption: "날짜가 적힌 글을 복사하면 아래에 ‘추가’ 띠가 떠요.")
                    ToggleRow(title: "찾으면 묻지 않고 바로 등록", isOn: $model.clipboardAuto)
                        .disabled(!model.clipboardFind)
                    ToggleRow(title: "완료한 일은 다음 날 정리", isOn: $model.autoClearFinished,
                              caption: "정리한 일은 ‘최근 삭제’에 30일 남아요.")
                    ToggleRow(title: "새벽에 쓴 ‘내일’은 오늘로", isOn: $model.nightOwl,
                              caption: "0~5시에 ‘내일 9시’라고 쓰면 자고 일어난 오늘 9시로 넣어요. 입력칸 위에 실제 날짜가 함께 보여요.")
                    ToggleRow(title: "지난 일은 아침에 오늘로 옮기기", isOn: $model.rollOverdue,
                              caption: "반복하는 일은 다음 회차로, 이미 지난 시간 마감은 그대로 둬요.")
                    ToggleRow(title: "로그인하면 자동으로 켜기", isOn: Binding(
                        get: { model.launchAtLogin },
                        set: { model.setLaunchAtLogin($0) }
                    ))
                }

                section("데이터") {
                    LinkRow(title: "최근 삭제한 항목", value: "\(store.trash.count)개") {
                        model.compact = false
                        model.showTrash = true
                        PanelController.shared.reveal()
                    }
                    LinkRow(title: "Markdown으로 내보내기", value: "다운로드 폴더") { store.exportMarkdown() }
                    LinkRow(title: "백업 폴더 열기", value: "매일 · 14일치") {
                        let folder = Backup.folder(for: store.fileURL)
                        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                        openExternal(folder)
                    }
                }

                section("이렇게 적으면 알아들어요") {
                    GuideRow(example: "내일 오후 3시 면접", meaning: "날짜·시간")
                    GuideRow(example: "10.12(월) · 10/12 · 다음 주 화요일 · 3일 뒤 · 월말", meaning: "여러 날짜 표현")
                    GuideRow(example: "3시~5시 스터디 · 4시부터 5시까지", meaning: "시간 범위")
                    GuideRow(example: "밤 12시 · 24시 · 자정", meaning: "그날 23:59 마감")
                    GuideRow(example: "!1 · !2 · !3", meaning: "우선순위 높음 · 보통 · 낮음")
                    GuideRow(example: "#취업", meaning: "태그")
                    GuideRow(example: "매일 · 평일마다 · 매주 월수금 · 격일 · 3일마다 · 매월 25일", meaning: "반복")
                    GuideRow(example: "여러 줄 붙여넣기 · 끌어다 놓기", meaning: "한 줄에 하나씩")
                    Text("동그라미 테두리 색이 우선순위예요. 빨강 높음 · 주황 보통 · 파랑 낮음")
                        .font(.pd(12, .medium))
                        .foregroundStyle(Grey.g500)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                }

                section("단축키") {
                    KeyRow(keys: "⌃⌥T", meaning: "어디서든 바로 적기")
                    KeyRow(keys: "⌃⌥D", meaning: "위젯 보이기 · 숨기기")
                    KeyRow(keys: "⌘N · ⌘F", meaning: "입력칸 · 검색")
                    KeyRow(keys: "⌘Z · ⌘⇧Z", meaning: "되돌리기 · 다시 하기")
                    KeyRow(keys: "↑ ↓ · Return", meaning: "고르기(입력칸에서도) · 펼쳐서 제목 고치기")
                    KeyRow(keys: "Space · 1 2 3 0", meaning: "완료 · 우선순위")
                    KeyRow(keys: "⌘D · ⌘⌫", meaning: "하루 미루기 · 지우기")
                    KeyRow(keys: "Esc", meaning: "하나씩 풀기")
                    KeyRow(keys: "⌘1 ⌘2 ⌘3 ⌘4", meaning: "작게 · 세로 · 가로 · 크게")
                    KeyRow(keys: "⌘W · ⌘,", meaning: "숨기기 · 이 설정 창")
                }

                Text("할 일 \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
                    .font(.pd(11.5, .medium))
                    .foregroundStyle(Grey.g400)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 10)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
        }
        .background(Color.white)
        .environment(\.palette, model.theme.palette)
        .frame(width: 440, height: 640)
    }

    private var calendarCaption: String? {
        guard model.showCalendar || model.calendarSync else { return nil }
        return feed.denied ? "캘린더 권한이 꺼져 있어요" : nil
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.pd(13, .semibold))
                .foregroundStyle(Grey.g500)
                .padding(.leading, 4)
            VStack(alignment: .leading, spacing: 0) { content() }
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Grey.g50))
        }
    }
}

// MARK: - 줄

private struct RowLabel: View {
    let title: String
    var caption: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.pd(14, .medium))
                .foregroundStyle(Grey.g900)
            if let caption {
                Text(caption)
                    .font(.pd(12, .medium))
                    .foregroundStyle(Grey.g500)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ToggleRow: View {
    @Environment(\.palette) private var palette
    @Environment(\.isEnabled) private var enabled
    let title: String
    @Binding var isOn: Bool
    var caption: String?
    var action: (String, () -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            RowLabel(title: title, caption: caption)
            if let action {
                Button(action.0, action: action.1)
                    .buttonStyle(.plain)
                    .font(.pd(12.5, .semibold))
                    .foregroundStyle(palette.strong)
            }
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(palette.fill)
                .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .opacity(enabled ? 1 : 0.45)
    }
}

private struct SegmentRow<Value: Hashable>: View {
    @Environment(\.palette) private var palette
    let title: String
    @Binding var selection: Value
    let options: [(Value, String)]
    var caption: String?

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            RowLabel(title: title, caption: caption)
            HStack(spacing: 0) {
                ForEach(options, id: \.0) { option in
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { selection = option.0 }
                    } label: {
                        Text(option.1)
                            .font(.pd(12, .semibold))
                            .foregroundStyle(selection == option.0 ? Grey.g900 : Grey.g500)
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                            .background(Capsule().fill(selection == option.0 ? Color.white : Color.clear)
                                .shadow(color: .black.opacity(selection == option.0 ? 0.08 : 0), radius: 2, y: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(Capsule().fill(Grey.g200))
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

private struct LinkRow: View {
    let title: String
    let value: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                RowLabel(title: title)
                Text(value)
                    .font(.pd(12.5, .medium))
                    .foregroundStyle(Grey.g400)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(hovering ? Grey.g100 : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct GuideRow: View {
    let example: String
    let meaning: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(example)
                .font(.pd(13.5, .semibold))
                .foregroundStyle(Grey.g800)
            Text(meaning)
                .font(.pd(12, .medium))
                .foregroundStyle(Grey.g500)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct KeyRow: View {
    let keys: String
    let meaning: String

    var body: some View {
        HStack(spacing: 10) {
            Text(keys)
                .font(.pd(13, .bold))
                .foregroundStyle(Grey.g800)
                .monospacedDigit()
                .frame(width: 130, alignment: .leading)
            Text(meaning)
                .font(.pd(13, .medium))
                .foregroundStyle(Grey.g600)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }
}
