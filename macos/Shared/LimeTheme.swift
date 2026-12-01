import SwiftUI

/// Дизайн-система «Lime» (docs/UX.md): тёмный графит + кислотный лайм.
enum Lime {
    static let ink = Color(hex: 0x111310)
    static let panel = Color(hex: 0x1A1D18)
    static let line = Color(hex: 0x30352C)
    static let acid = Color(hex: 0xD4F58A)
    static let acidDim = Color(hex: 0xA9C96A)
    static let acidDeep = Color(hex: 0x243313)
    static let amb = Color(hex: 0xE9C17C)
    static let lav = Color(hex: 0xC8B9ED)
    static let text = Color(hex: 0xEFF1E9)
    static let textMuted = Color(hex: 0x8E9588)
    static let textFaint = Color(hex: 0x77816C)
    static let chipBg = Color(hex: 0x293323)
    static let chipBorder = Color(hex: 0x3A482E)
    static let chipText = Color(hex: 0xAEBE9C)
    static let toastBg = Color(hex: 0x303F25)
    static let toastBorder = Color(hex: 0x627E47)
    static let segmentBg = Color(hex: 0x151812)

    /// Заливка активной главной кнопки (design-prototype ConnectButton, состояние on).
    static let acidGradient = LinearGradient(
        colors: [Color(hex: 0xE0FFA2), Color(hex: 0xD4F58A), Color(hex: 0xA9CF5E)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    /// Семантика пинга: <40 acid, <80 салатовый, <130 amber, выше — красноватый.
    static func pingColor(_ ms: Int?) -> Color {
        guard let ms else { return textFaint }
        switch ms {
        case ..<40: return acid
        case 40..<80: return Color(hex: 0xC9E29B)
        case 80..<130: return amb
        default: return Color(hex: 0xF0B2A9)
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
