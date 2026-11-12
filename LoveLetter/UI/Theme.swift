import AppKit
import CoreText
import OSLog
import SwiftUI

/// Design tokens. Warm paper tones made for reading. All styling lives here so it can be swapped later.
/// Colors come from the current `Palette` in the environment (`@Environment(\.palette)`); everything else is static.
enum Theme {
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

    // Thread list: sender matches the reading pane's sender size; subject in the body serif, 1pt larger.
    static let listSender = font(13)
    static let listSenderUnread = font(13, .medium)
    static let listSubject = bodySerif(size: 16, weight: 450)
    static let listSubjectUnread = bodySerif(size: 16, weight: 550)
    static let listSubjectBottomSpacing: CGFloat = 3

    // Reading pane
    /// Subject at the top of the reading pane: the body serif at weight 500, 1.5x the body size, 1.2x line height.
    static let readingSubjectScale: Double = 1.5
    static let readingSubjectWeight: Double = 500
    static let readingSubjectLineHeight: Double = 1.2
    static func readingSubject(_ bodySize: Double) -> Font {
        bodySerif(size: bodySize * readingSubjectScale, weight: readingSubjectWeight)
    }
    static func readingSubjectLineHeightPoints(_ bodySize: Double) -> CGFloat {
        bodySize * readingSubjectScale * readingSubjectLineHeight
    }
    static let readingSender = font(13, .medium)
    static let readingDate = font(12)
    /// Message bodies: Baskervville at weight 450 (variable axis), New York if it isn't available.
    static func readingBody(_ size: Double) -> Font { bodySerif(size: size) }
    /// Body line height as a multiple of the text size (baseline to baseline).
    static let readingLineHeight: Double = 1.4
    /// SwiftUI adds lineSpacing on top of the font's own line height, so subtract that to land on `readingLineHeight`.
    static func readingLineSpacing(_ size: Double) -> CGFloat {
        max(0, size * readingLineHeight - BodySerif.naturalLineHeight(size: size))
    }
    /// About one line of space between paragraphs.
    static func readingParagraphSpacing(_ size: Double) -> CGFloat { (size * readingLineHeight).rounded() }

    static func bodySerif(size: Double, weight: Double = BodySerif.weight) -> Font {
        if let font = BodySerif.nsFont(size: size, weight: weight) { return Font(font) }
        return .system(size: size, weight: weight > 480 ? .medium : .regular, design: .serif)
    }
    static let readingColumnWidth: CGFloat = 620
    static let readingHorizontalMargin: CGFloat = 56
    static let readingTopMargin: CGFloat = 12
    static let readingBottomMargin: CGFloat = 96
    static let readingMessageSpacing: CGFloat = 36

    // Window chrome: the top band of each column (traffic lights, refresh, "Aa"), draggable.
    static let chromeBarHeight: CGFloat = 38
    static let chromeTrailingInset: CGFloat = 14

    // Thread list cards
    static let cardRadius: CGFloat = 12
    static let cardInset: CGFloat = 14
    static let cardGap: CGFloat = 12
    static let liftShadowRadius: CGFloat = 14
    static let liftShadowY: CGFloat = 4
    static let restingScale: CGFloat = 0.99
    static let pillRadius: CGFloat = 8
    /// Space between the three panes, which have no dividing lines.
    static let paneGutter: CGFloat = 10

    // Metrics
    static let hairline: CGFloat = 1
    static let radius: CGFloat = 9
    static let sidebarWidth: CGFloat = 210
    static let listWidth: CGFloat = 360
}

// MARK: - Motion

/// Named animations. Everything that changes on screen moves with one of these, so the app feels of a piece.
/// Each takes `reduceMotion` and falls back to a short plain fade when Reduce Motion is on.
enum Motion {
    /// Springy, flowing: sidebar sections, scroll to newest, text size reflow.
    static func flow(_ reduceMotion: Bool = false) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.55, dampingFraction: 0.86)
    }
    /// Soft and even: switching threads and mailboxes, selection, read state, list changes.
    static func gentle(_ reduceMotion: Bool = false) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .smooth(duration: 0.45)
    }
    /// Colors blending when Dark Mode or Warmth changes.
    static func palette(_ reduceMotion: Bool = false) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .smooth(duration: 0.5)
    }
    /// Hover fills.
    static let hover: Animation = .easeOut(duration: 0.2)

    /// Opening/closing a sidebar section. One height change drives it: the section's clip grows with the
    /// flow spring and everything below is pushed by that same height, so nothing can overlap.
    static func reveal(_ reduceMotion: Bool = false) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.15) : flow()
    }
    /// Rows inside an opening section: fade and drop in, staggered ~25ms per row, last one starting by 200ms.
    /// Closing: all rows fade out together, quickly.
    static func rowReveal(index: Int, opening: Bool, reduceMotion: Bool) -> Animation {
        if reduceMotion { return .easeInOut(duration: 0.15) }
        guard opening else { return .easeOut(duration: 0.15) }
        return .smooth(duration: 0.4).delay(min(Double(index) * 0.025, 0.2))
    }
    static let rowRevealDrop: CGFloat = -6
    /// Reading pane content when switching threads: crossfade with a slight upward drift.
    static func page(_ reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(y: 8)),
                                              removal: .opacity.combined(with: .offset(y: -8)))
    }
    /// Thread list rows inserted or removed.
    static func listRow(_ reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top))
    }
}

// MARK: - Body serif

/// Bundled Baskervville (SIL OFL, Resources/Fonts). Registered for this process at launch.
enum BodySerif {
    static let family = "Baskervville"
    static let weight: Double = 450
    private static let wghtAxis = NSNumber(value: 0x77676874) // 'wght'
    private static let log = Logger(subsystem: "com.papertiger.loveletter", category: "Fonts")

    /// Registers every bundled .ttf for this process, then logs whether Baskervville and its wght variation took.
    static func register() {
        let urls = Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? []
        for url in urls {
            var error: Unmanaged<CFError>?
            if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
                let message = error?.takeRetainedValue().localizedDescription ?? "unknown error"
                log.error("Could not register \(url.lastPathComponent, privacy: .public): \(message, privacy: .public)")
            }
        }
        if let font = nsFont(size: 17) {
            let variation = (CTFontCopyVariation(font as CTFont) as? [NSNumber: NSNumber])?[wghtAxis]
            log.notice("Body serif loaded: \(font.fontName, privacy: .public) family=\(font.familyName ?? "?", privacy: .public) wght=\(variation?.doubleValue ?? -1)")
        } else {
            log.error("Body serif \(family, privacy: .public) unavailable (\(urls.count) fonts bundled); falling back to New York")
        }
    }

    /// The face's own line height (ascender + descender + line gap) at this size, for whichever font is in use.
    static func naturalLineHeight(size: Double, weight: Double = weight) -> Double {
        let font = nsFont(size: size, weight: weight)
            ?? NSFont.systemFont(ofSize: size).fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) }
            ?? NSFont.systemFont(ofSize: size)
        return Double(font.ascender - font.descender + font.leading)
    }

    static func nsFont(size: Double, weight: Double = weight) -> NSFont? {
        let descriptor = NSFontDescriptor(fontAttributes: [
            .family: family,
            .variation: [wghtAxis: NSNumber(value: weight)],
        ])
        guard let font = NSFont(descriptor: descriptor, size: size), font.familyName == family else { return nil }
        return font
    }
}

// MARK: - Palettes

/// The reading palette is computed from two settings: dark mode on/off and warmth (0–24).
/// Light: warmth 0 is soft cream paper, 24 is a deeper, warmer sepia.
/// Dark: warmth 0 is a neutral warm gray, 24 is a warmer brown-black with amber-tinted text.
struct Palette {
    /// Sidebar and thread list.
    let bg: Color
    /// Reading pane and popovers. Same as `bg`, kept separate so it can diverge later.
    let paper: Color
    let fg: Color
    let muted: Color
    let line: Color
    let hover: Color
    let alert: Color
    let colorScheme: ColorScheme
    /// Thread list cards: bg lifted just enough to read as a separate surface.
    let card: Color
    /// Hover tint over a card (fg, faint).
    let cardHover: Color
    /// The active card / sidebar pill: a lifted sheet, clearly lighter than the other cards.
    let cardSelected: Color
    /// Soft, warm shadow under the lifted card.
    let shadow: Color

    static let warmthRange: ClosedRange<Double> = 0...24

    static func make(darkMode: Bool, warmth: Double) -> Palette {
        let t = (min(max(warmth, warmthRange.lowerBound), warmthRange.upperBound) - warmthRange.lowerBound)
            / (warmthRange.upperBound - warmthRange.lowerBound)
        let (cool, warm) = darkMode ? (Stops.darkNeutral, Stops.darkWarm) : (Stops.lightCream, Stops.lightSepia)
        let fg = cool.fg.mix(warm.fg, t)
        let bgRGB = cool.bg.mix(warm.bg, t)
        let bg = bgRGB.color
        // The reading pane uses the same tone as the sidebar and list; only hairlines separate the panes.
        return Palette(bg: bg,
                       paper: bg,
                       fg: fg.color,
                       muted: cool.muted.mix(warm.muted, t).color,
                       line: cool.line.mix(warm.line, t).color,
                       hover: fg.color.opacity(darkMode ? 0.07 : 0.055 + 0.005 * t),
                       alert: Color(hex: darkMode ? 0xD9705F : 0xC0392B),
                       colorScheme: darkMode ? .dark : .light,
                       card: bgRGB.mix(RGB(0xFFFFFF), darkMode ? 0.04 : 0.25).color,
                       cardHover: fg.color.opacity(0.03),
                       cardSelected: bgRGB.mix(RGB(0xFFFFFF), darkMode ? 0.09 : 0.7).color,
                       shadow: darkMode ? Color.black.opacity(0.45) : RGB(0x3A2A18).mix(fg, 0.3).color.opacity(0.08))
    }

    private struct Stop { let bg, fg, muted, line: RGB }

    private enum Stops {
        static let lightCream = Stop(bg: RGB(0xF4EEE2), fg: RGB(0x2E2922),
                                     muted: RGB(0x8C8273), line: RGB(0xE4DACA))
        static let lightSepia = Stop(bg: RGB(0xE9DABF), fg: RGB(0x3A2E21),
                                     muted: RGB(0x85725A), line: RGB(0xD6C3A2))
        static let darkNeutral = Stop(bg: RGB(0x1C1B19), fg: RGB(0xDFDAD2),
                                      muted: RGB(0x8C8780), line: RGB(0x32302D))
        static let darkWarm = Stop(bg: RGB(0x1D1711), fg: RGB(0xEBD3AC),
                                   muted: RGB(0x957F63), line: RGB(0x3B2F23))
    }
}

/// sRGB triple that can be blended.
private struct RGB {
    let r, g, b: Double
    init(_ hex: UInt32) {
        r = Double((hex >> 16) & 0xFF) / 255
        g = Double((hex >> 8) & 0xFF) / 255
        b = Double(hex & 0xFF) / 255
    }
    init(r: Double, g: Double, b: Double) { self.r = r; self.g = g; self.b = b }
    func mix(_ other: RGB, _ t: Double) -> RGB {
        RGB(r: r + (other.r - r) * t, g: g + (other.g - g) * t, b: b + (other.b - b) * t)
    }
    var color: Color { Color(.sRGB, red: r, green: g, blue: b) }
}

extension EnvironmentValues {
    @Entry var palette: Palette = .make(darkMode: false, warmth: 8)
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

// MARK: - Small styled pieces

/// A 1px rule in the line color.
struct Hairline: View {
    var vertical = false
    @Environment(\.palette) private var palette
    var body: some View {
        Rectangle()
            .fill(palette.line)
            .frame(width: vertical ? Theme.hairline : nil, height: vertical ? nil : Theme.hairline)
    }
}

/// Uppercase small label, used for section headers.
struct SectionLabel: View {
    let text: String
    @Environment(\.palette) private var palette
    var body: some View {
        Text(text.uppercased())
            .font(Theme.tiny)
            .tracking(0.9)
            .foregroundStyle(palette.muted)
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
        @Environment(\.palette) private var palette
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(Theme.body)
                .foregroundStyle(prominent ? palette.paper : palette.fg)
                .opacity(isEnabled ? 1 : 0.35)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(
                    RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                        .fill(prominent ? palette.fg.opacity(configuration.isPressed ? 0.85 : 1)
                                        : (hovering || configuration.isPressed ? palette.hover : .clear))
                )
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .animation(Motion.hover, value: hovering)
        }
    }
}

/// Small muted text button for the reading pane's control bar.
struct ReaderControlButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ControlBody(configuration: configuration)
    }

    private struct ControlBody: View {
        let configuration: Configuration
        @State private var hovering = false
        @Environment(\.palette) private var palette
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(Theme.font(12, .medium))
                .foregroundStyle(hovering && isEnabled ? palette.fg : palette.muted)
                .opacity(isEnabled ? 1 : 0.4)
                .frame(minWidth: 26, minHeight: 22)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isEnabled && (hovering || configuration.isPressed) ? palette.hover : .clear)
                )
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .animation(Motion.hover, value: hovering)
        }
    }
}

/// Round outlined icon button with a caption underneath (the Dark Mode toggle).
struct RoundToggleButtonStyle: ButtonStyle {
    let isOn: Bool
    func makeBody(configuration: Configuration) -> some View {
        RoundBody(configuration: configuration, isOn: isOn)
    }

    private struct RoundBody: View {
        let configuration: Configuration
        let isOn: Bool
        @Environment(\.palette) private var palette

        var body: some View {
            configuration.label
                .labelStyle(RoundLabelStyle(isOn: isOn, pressed: configuration.isPressed))
                .contentShape(Rectangle())
        }
    }

    private struct RoundLabelStyle: LabelStyle {
        let isOn: Bool
        let pressed: Bool
        @Environment(\.palette) private var palette

        func makeBody(configuration: Configuration) -> some View {
            VStack(spacing: 6) {
                configuration.icon
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(palette.fg)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(isOn || pressed ? palette.hover : .clear))
                    .overlay(Circle().strokeBorder(palette.fg.opacity(isOn ? 0.8 : 0.45), lineWidth: 1))
                configuration.title
                    .font(Theme.caption)
                    .foregroundStyle(palette.fg)
            }
        }
    }
}

/// Kindle-style slider: "−" on the left, "+" on the right, the value shown small above the thumb.
/// Thin track in fg, thicker filled portion, round paper thumb with an fg outline.
struct ReaderSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    let label: String
    @Environment(\.palette) private var palette

    private let thumb: CGFloat = 16

    var body: some View {
        HStack(spacing: 10) {
            Button { set(value - step) } label: { Text("\u{2212}").font(Theme.font(15)) }
                .buttonStyle(ReaderControlButtonStyle())
                .accessibilityHidden(true)
            GeometryReader { geo in
                let width = geo.size.width - thumb
                let fraction = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
                let x = width * fraction
                ZStack(alignment: .leading) {
                    Capsule().fill(palette.fg.opacity(0.35)).frame(height: 1)
                        .padding(.horizontal, thumb / 2)
                    Capsule().fill(palette.fg).frame(width: x + thumb / 2, height: 3)
                    Circle()
                        .fill(palette.paper)
                        .overlay(Circle().strokeBorder(palette.fg, lineWidth: 1))
                        .frame(width: thumb, height: thumb)
                        .offset(x: x)
                    Text(String(Int(value.rounded())))
                        .font(Theme.font(11, .medium))
                        .foregroundStyle(palette.muted)
                        .monospacedDigit()
                        .fixedSize()
                        .frame(width: thumb)
                        .offset(x: x, y: -18)
                }
                .frame(height: geo.size.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    let f = Double((drag.location.x - thumb / 2) / max(width, 1))
                    set(range.lowerBound + f * (range.upperBound - range.lowerBound))
                })
            }
            .frame(height: 40)
            Button { set(value + step) } label: { Text("+").font(Theme.font(15)) }
                .buttonStyle(ReaderControlButtonStyle())
                .accessibilityHidden(true)
        }
        .accessibilityRepresentation {
            Slider(value: $value, in: range, step: step) { Text(label) }
        }
    }

    private func set(_ newValue: Double) {
        let stepped = (newValue / step).rounded() * step
        let clamped = min(max(stepped, range.lowerBound), range.upperBound)
        if clamped != value { value = clamped }
    }
}

extension View {
    /// Exact baseline-to-baseline line height. Baskervville's own line height (~1.3x) is taller than tight
    /// display settings, so lineSpacing can't reach them; macOS 26+ sets it exactly, older systems keep the natural height.
    @ViewBuilder
    func exactLineHeight(_ points: CGFloat) -> some View {
        if #available(macOS 26.0, *) {
            lineHeight(.exact(points: points))
        } else {
            self
        }
    }
}

extension View {
    /// Paints the window container with the palette background (content runs under the hidden title bar).
    @ViewBuilder
    func windowChrome(_ palette: Palette) -> some View {
        if #available(macOS 15.0, *) {
            containerBackground(palette.bg, for: .window)
        } else {
            self
        }
    }
}

/// Small muted chevron for collapsible sidebar sections: points right when collapsed, down when expanded.
struct DisclosureChevron: View {
    let isExpanded: Bool
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 8, weight: .semibold))
            .foregroundStyle(palette.muted.opacity(0.8))
            .rotationEffect(.degrees(isExpanded ? 90 : 0))
            .animation(Motion.reveal(reduceMotion), value: isExpanded)
    }
}

/// Content that unrolls open and rolls closed: its height animates between 0 and its natural height,
/// clipped at the bottom, so it never overlaps what follows and everything below moves in step.
struct Collapsible<Content: View>: View {
    let isExpanded: Bool
    @ViewBuilder let content: Content
    @State private var naturalHeight: CGFloat = 0

    var body: some View {
        content
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { naturalHeight = $0 }
            .frame(height: isExpanded ? naturalHeight : 0, alignment: .top)
            .clipped()
            .environment(\.sectionExpanded, isExpanded)
            .allowsHitTesting(isExpanded)
            .accessibilityHidden(!isExpanded)
    }
}

extension EnvironmentValues {
    /// Whether the enclosing `Collapsible` is open; rows use it to fade and drop in.
    @Entry var sectionExpanded: Bool = true
}

extension View {
    /// Staggered fade-and-drop for the `index`th row of a collapsible section.
    func revealRow(index: Int) -> some View { modifier(RevealRow(index: index)) }
}

private struct RevealRow: ViewModifier {
    let index: Int
    @Environment(\.sectionExpanded) private var expanded
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(expanded ? 1 : 0)
            .offset(y: expanded || reduceMotion ? 0 : Motion.rowRevealDrop)
            .animation(Motion.rowReveal(index: index, opening: expanded, reduceMotion: reduceMotion), value: expanded)
    }
}

// MARK: - Window chrome

/// The top band of a column: same background as the column, drags the window, trailing controls centered
/// vertically with the traffic lights.
struct ChromeBar<Trailing: View>: View {
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            trailing
        }
        .padding(.trailing, Theme.chromeTrailingInset)
        .padding(.top, 2)
        .frame(height: Theme.chromeBarHeight)
        .background(WindowDragArea())
    }
}

/// Transparent area that moves the window when dragged (and zooms on double-click, like a title bar).
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                window?.performZoom(nil)
            } else {
                window?.performDrag(with: event)
            }
        }
    }
}

/// An SF Symbol that turns continuously (linear, one turn per second) while `isSpinning`,
/// and eases to rest at the next full turn when it stops.
struct SpinningGlyph: View {
    let systemName: String
    let isSpinning: Bool
    @State private var angle: Double = 0
    @State private var spin: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 12, weight: .regular))
            .rotationEffect(.degrees(angle))
            .opacity(reduceMotion && isSpinning ? 0.5 : 1)
            .animation(Motion.hover, value: isSpinning)
            .onAppear { if isSpinning { start() } }
            .onChange(of: isSpinning) { _, spinning in spinning ? start() : stop() }
    }

    private func start() {
        guard !reduceMotion, spin == nil else { return }
        spin = Task { @MainActor in
            while !Task.isCancelled {
                withAnimation(.linear(duration: 1)) { angle += 360 }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func stop() {
        spin?.cancel()
        spin = nil
        let rest = (angle / 360).rounded(.up) * 360
        withAnimation(.easeOut(duration: 0.5)) { angle = rest == angle ? angle : rest }
    }
}

extension View {
    /// The active-state "lifted sheet": lighter fill with a soft warm shadow, settling back when inactive.
    /// `strength` scales the shadow (1 for thread cards, 0.5 for sidebar pills).
    func liftedSurface(isLifted: Bool, isHovered: Bool, restingFill: Color, cornerRadius: CGFloat,
                       palette: Palette, strength: Double = 1, scales: Bool = true) -> some View {
        background(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(isLifted ? palette.cardSelected : restingFill)
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(!isLifted && isHovered ? palette.cardHover : .clear)
                )
                .shadow(color: isLifted ? palette.shadow.opacity(strength) : .clear,
                        radius: Theme.liftShadowRadius * strength,
                        y: Theme.liftShadowY * strength)
        )
        .scaleEffect(scales && !isLifted ? Theme.restingScale : 1)
    }
}
