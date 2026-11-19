import SwiftUI

// Small shared pieces built from the tokens. Larger components keep their homes: SenderAvatar (avatar),
// UnreadDot, InboxTabs (tabs), ListToast (toast), QuietIconButton / ChromeIconButtonStyle (chrome icons),
// QuietTextButtonStyle (text actions), QuietCheck (on/off), AccountColorPicker (swatch row).

/// A tiny label in a capsule: "Demo" (neutral) or "Draft" (warm).
struct Tag: View {
    enum Tone { case neutral, warm }
    let text: String
    var tone: Tone = .neutral
    @Environment(\.palette) private var palette

    var body: some View {
        Text(text)
            .font(tone == .warm ? TypeScale.caption : TypeScale.tag)
            .foregroundStyle(tone == .warm ? palette.alert : palette.muted)
            .padding(.horizontal, Space.sm)
            .padding(.vertical, tone == .warm ? Space.hair : Space.xxs)
            .background(Capsule().fill(tone == .warm ? palette.alert.opacity(0.1) : palette.navTint))
    }
}

extension View {
    /// A settings group (each account): padding inside a faint 1px rounded outline, no fill, no shadow.
    func settingsGroup(_ palette: Palette) -> some View {
        padding(Theme.settingsGroupPadding)
            .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .strokeBorder(palette.outline.opacity(Line.groupOpacity), lineWidth: Line.hairline))
    }

    /// A centred popup's surface (Settings, Mark Spam, the Trash card): the page colour, popup radius, outline.
    func popupSurface(_ palette: Palette) -> some View {
        panelSurface(palette, radius: Radius.popup, fill: palette.bg)
    }
}
