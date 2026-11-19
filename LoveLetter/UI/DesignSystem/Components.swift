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

/// A small switch in the app's tones: a soft track that fills with ink when on, its knob gliding across.
struct QuietSwitch: View {
    let title: String
    let isOn: Bool
    let toggle: () -> Void
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: Space.s) {
                Capsule()
                    .fill(isOn ? palette.fg.opacity(Tone.marker) : palette.navTint)
                    .frame(width: Switch.width, height: Switch.height)
                    .overlay(alignment: isOn ? .trailing : .leading) {
                        Circle().fill(palette.bg)
                            .frame(width: Switch.knob, height: Switch.knob)
                            .padding(.horizontal, (Switch.height - Switch.knob) / 2)
                    }
                Text(title)
                    .font(TypeScale.ui)
                    .foregroundStyle(hovering || isOn ? palette.fg : palette.muted)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Motion.flow(reduceMotion), value: isOn)
        .animation(Motion.hover, value: hovering)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

/// A borderless form field: plain text at rest, a faint underline on hover, the warm line on focus (animating in).
struct FormField: View {
    let text: String
    let placeholder: String
    let onChange: (String) -> Void
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var focused = false

    var body: some View {
        PlainTextField(text: text, color: NSColor(palette.fg), autoFocus: false,
                       placeholder: placeholder, placeholderColor: NSColor(palette.muted),
                       onFocus: { focused = $0 }, onChange: onChange)
            // The field's text sits inset in its frame: pull the frame back so the text starts on the value edge.
            .padding(.leading, -Theme.fieldTextOffset)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(palette.muted)
                    .frame(height: Line.hairline)
                    .opacity(focused ? Form.focusLine : hovering ? Form.hoverLine : 0)
                    .scaleEffect(x: focused || hovering ? 1 : 0, anchor: .leading)
                    .offset(y: Space.xxs)
            }
            .onHover { hovering = $0 }
            .animation(Motion.gentle(reduceMotion), value: focused)
            .animation(Motion.hover, value: hovering)
    }
}


/// Lays its children out in rows, wrapping to the next row when one doesn't fit (recipient chips and the field
/// typed into after them). The last child takes what's left of its row, at least `minLastWidth`.
struct FlowLayout: Layout {
    var spacing: CGFloat = Space.xs
    var lineSpacing: CGFloat = Space.xs
    var minLastWidth: CGFloat = Width.recipientInput

    private func rows(_ width: CGFloat, _ subviews: Subviews) -> [[(index: Int, size: CGSize)]] {
        var rows: [[(index: Int, size: CGSize)]] = [[]]
        var x: CGFloat = 0
        for index in subviews.indices {
            let isLast = index == subviews.count - 1
            var size = subviews[index].sizeThatFits(.unspecified)
            if isLast { size.width = max(minLastWidth, size.width) }
            size.width = min(size.width, width)
            if x > 0, x + size.width > width {
                rows.append([]); x = 0
            }
            rows[rows.count - 1].append((index, size))
            x += size.width + spacing
        }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let laid = rows(width, subviews)
        let height = laid.map { $0.map(\.size.height).max() ?? 0 }.reduce(0, +) + lineSpacing * CGFloat(max(0, laid.count - 1))
        return CGSize(width: proposal.width ?? laid.map { $0.map(\.size.width).reduce(0, +) }.max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(bounds.width, subviews) {
            let height = row.map(\.size.height).max() ?? 0
            var x = bounds.minX
            for item in row {
                let isLast = item.index == subviews.count - 1
                // The field fills the rest of its row.
                let width = isLast ? max(item.size.width, bounds.maxX - x) : item.size.width
                subviews[item.index].place(at: CGPoint(x: x, y: y + height / 2), anchor: .leading,
                                           proposal: ProposedViewSize(width: width, height: item.size.height))
                x += width + spacing
            }
            y += height + lineSpacing
        }
    }
}
