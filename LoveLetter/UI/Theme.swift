import SwiftUI

/// Design tokens. Warm, muted, light. All styling lives here so it can be swapped later.
enum Theme {
    // Palette
    static let bg = Color(hex: 0xFAF9F7)
    static let panel = Color(hex: 0xFFFFFF)
    static let fg = Color(hex: 0x191917)
    static let muted = Color(hex: 0x8A8780)
    static let line = Color(hex: 0xEBE9E4)
    static let hover = Color(hex: 0x191917).opacity(0.055)
    static let alert = Color(hex: 0xC0392B)

    // Type (Geist if installed, system sans otherwise)
    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        Font.custom("Geist", size: size).weight(weight)
    }
    static let title = font(18, .medium)
    static let primary = font(14)
    static let primaryStrong = font(14, .medium)
    static let body = font(13)
    static let bodyStrong = font(13, .medium)
    static let caption = font(12)
    static let tiny = font(11, .medium)

    // Metrics
    static let hairline: CGFloat = 1
    static let radius: CGFloat = 9
    static let sidebarWidth: CGFloat = 210
    static let listWidth: CGFloat = 360
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

/// A 1px rule in the line color.
struct Hairline: View {
    var vertical = false
    var body: some View {
        Rectangle()
            .fill(Theme.line)
            .frame(width: vertical ? Theme.hairline : nil, height: vertical ? nil : Theme.hairline)
    }
}

/// Uppercase small label, used for section headers.
struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(Theme.tiny)
            .tracking(0.9)
            .foregroundStyle(Theme.muted)
    }
}

/// Plain text button with a soft fill on hover. No borders, no focus ring.
struct QuietButtonStyle: ButtonStyle {
    var prominent = false
    func makeBody(configuration: Configuration) -> some View {
        QuietButtonBody(configuration: configuration, prominent: prominent)
    }

    private struct QuietButtonBody: View {
        let configuration: Configuration
        let prominent: Bool
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(Theme.body)
                .foregroundStyle(prominent ? Theme.panel : Theme.fg)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(
                    RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                        .fill(prominent ? Theme.fg.opacity(configuration.isPressed ? 0.85 : 1)
                                        : (hovering || configuration.isPressed ? Theme.hover : .clear))
                )
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}
