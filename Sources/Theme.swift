import AppKit
import CoreText
import SwiftUI

// 흰 바탕 + 토스 회색 단계. 강조색만 토스(파랑)·카카오(노랑) 테마로 바꾼다.

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

enum Grey {
    static let g900 = Color(hex: 0x191F28)
    static let g800 = Color(hex: 0x333D4B)
    static let g700 = Color(hex: 0x4E5968)
    static let g600 = Color(hex: 0x6B7684)
    static let g500 = Color(hex: 0x8B95A1)
    static let g400 = Color(hex: 0xB0B8C1)
    static let g300 = Color(hex: 0xD1D6DB)
    static let g200 = Color(hex: 0xE5E8EB)
    static let g100 = Color(hex: 0xF2F4F6)
    static let g50 = Color(hex: 0xF9FAFB)
    static let red = Color(hex: 0xF04452)
}

extension Priority {
    /// 높음 빨강 · 보통 주황 · 낮음 파랑 (테마와 상관없이 같다)
    var color: Color {
        switch self {
        case .high: Grey.red
        case .medium: Color(hex: 0xFE9800)
        case .low: Color(hex: 0x3182F6)
        case .none: Grey.g300
        }
    }

    var emoji: String {
        switch self {
        case .high: "🔴"
        case .medium: "🟠"
        case .low: "🔵"
        case .none: "⚪️"
        }
    }
}

enum ThemeKind: String, CaseIterable {
    case toss, kakao

    var label: String {
        switch self {
        case .toss: "블루"
        case .kakao: "옐로"
        }
    }

    var palette: Palette {
        switch self {
        case .toss: .toss
        case .kakao: .kakao
        }
    }
}

struct Palette {
    /// 채움(체크, 고른 날, 선택한 칩)
    let accent: Color
    /// 채움 위 글자
    let onAccent: Color
    /// 흰 바탕 위 강조 글자와 점
    let strong: Color
    /// 옅은 강조 바탕(오늘 동그라미, 태그 필터)
    let soft: Color
    let card: Color
    let cardNumber: Color
    let cardLabel: Color
    let track: Color
    let fill: Color
    let toastAction: Color

    static let toss = Palette(
        accent: Color(hex: 0x3182F6), onAccent: .white, strong: Color(hex: 0x3182F6), soft: Color(hex: 0xE8F3FF),
        card: Grey.g100, cardNumber: Color(hex: 0x3182F6), cardLabel: Grey.g600,
        track: Grey.g200, fill: Color(hex: 0x3182F6), toastAction: Color(hex: 0x64A8FF)
    )

    static let kakao = Palette(
        accent: Color(hex: 0xFEE500), onAccent: Color(hex: 0x191919), strong: Color(hex: 0x191919), soft: Color(hex: 0xFFF6B8),
        card: Color(hex: 0xFEE500), cardNumber: Color(hex: 0x191919), cardLabel: Color(hex: 0x191919, opacity: 0.6),
        track: Color(hex: 0x191919, opacity: 0.12), fill: Color(hex: 0x191919), toastAction: Color(hex: 0xFEE500)
    )
}

/// 회색 바탕(가로 배치 왼쪽 칸) 위에 있는지. 그 위의 카드는 흰색으로 띄운다.
private struct OnTintKey: EnvironmentKey {
    static let defaultValue = false
}

/// 가로(2단) 배치인지. 넓은 자리에서만 긴 안내 문구를 쓴다.
private struct WideKey: EnvironmentKey {
    static let defaultValue = false
}

private struct PaletteKey: EnvironmentKey {
    static let defaultValue = Palette.toss
}

extension EnvironmentValues {
    var isWide: Bool {
        get { self[WideKey.self] }
        set { self[WideKey.self] = newValue }
    }

    var onTint: Bool {
        get { self[OnTintKey.self] }
        set { self[OnTintKey.self] = newValue }
    }

    var palette: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

// MARK: - 글꼴

enum Fonts {
    static let emoji = "TossFaceFontMac"

    /// 앱 안에 넣은 토스페이스를 이 앱에서만 쓰도록 등록한다.
    static func register() {
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("Fonts"),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for url in files where ["ttf", "otf"].contains(url.pathExtension.lowercased()) {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    static func pretendardName(_ weight: Font.Weight) -> String {
        switch weight {
        case .medium: "Pretendard-Medium"
        case .semibold: "Pretendard-SemiBold"
        case .bold: "Pretendard-Bold"
        case .heavy, .black: "Pretendard-ExtraBold"
        default: "Pretendard-Regular"
        }
    }

    static func nsFont(_ size: CGFloat, _ weight: Font.Weight = .medium) -> NSFont {
        NSFont(name: pretendardName(weight), size: size * Typo.scale) ?? .systemFont(ofSize: size * Typo.scale)
    }
}

/// 글자 크기 설정. 모든 글꼴 크기에 곱한다.
enum Typo {
    nonisolated(unsafe) static var scale: CGFloat = 1
}

enum TextScale: String, CaseIterable {
    case small, normal, large

    var label: String {
        switch self {
        case .small: "작게"
        case .normal: "보통"
        case .large: "크게"
        }
    }

    var factor: CGFloat {
        switch self {
        case .small: 0.92
        case .normal: 1
        case .large: 1.12
        }
    }
}

extension Font {
    /// Pretendard. 없으면 시스템 글꼴로 대신한다.
    static func pd(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom(Fonts.pretendardName(weight), size: size * Typo.scale)
    }
}

struct Emoji: View {
    let symbol: String
    var size: CGFloat = 16

    init(_ symbol: String, size: CGFloat = 16) {
        self.symbol = symbol
        self.size = size
    }

    var body: some View {
        Text(symbol).font(.custom(Fonts.emoji, size: size * Typo.scale))
            .accessibilityHidden(true)
    }
}

extension Character {
    fileprivate var isEmojiGlyph: Bool {
        guard let first = unicodeScalars.first else { return false }
        return first.properties.isEmojiPresentation || (unicodeScalars.count > 1 && first.properties.isEmoji)
    }
}

/// 글 속 이모지만 토스페이스로 바꿔 그린다. 나머지 글꼴은 바깥에서 정한다.
func tossText(_ string: String, size: CGFloat) -> Text {
    var result = AttributedString()
    var buffer = ""
    for character in string {
        if character.isEmojiGlyph {
            if !buffer.isEmpty {
                result += AttributedString(buffer)
                buffer = ""
            }
            var emoji = AttributedString(String(character))
            emoji.font = .custom(Fonts.emoji, size: size * Typo.scale)
            result += emoji
        } else {
            buffer.append(character)
        }
    }
    if !buffer.isEmpty { result += AttributedString(buffer) }
    return Text(result)
}
