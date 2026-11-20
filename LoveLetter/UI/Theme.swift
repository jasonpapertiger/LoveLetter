import AppKit
import CoreText
import OSLog
import SwiftUI

/// Design tokens. Warm paper tones made for reading. All styling lives here so it can be swapped later.
/// Colors come from the current `Palette` in the environment (`@Environment(\.palette)`); everything else is static.
enum Theme {
    // Type: SF Pro (the system font) for the interface; Source Serif 4 for reading
    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        Font.system(size: size, weight: weight)
    }
    static let title = font(18, .medium)
    static let primary = font(14)
    static let body = font(13)
    static let bodyStrong = font(13, .medium)
    static let caption = font(12)
    static let tiny = font(11, .medium)

    // Thread list: sender matches the reading pane's sender size; subject in the body serif, 1pt larger.
    static let listSender = font(13)
    /// Email titles in the list: one size, the reading text size doesn't change it.
    static let listSubjectSize: Double = 15
    static func listSubject(unread: Bool) -> Font {
        bodySerif(size: listSubjectSize, weight: unread ? BodySerif.unreadHeadingWeight : BodySerif.headingWeight)
    }
    static let listSubjectBottomSpacing: CGFloat = 3

    // Reading pane
    /// Subject at the top of the reading pane: the body serif at weight 500, 1.5x the body size, 1.2x line height.
    static let readingSubjectScale: Double = 1.5
    static let readingSubjectWeight: Double = BodySerif.headingWeight
    /// How far the subject's capitals sit above the middle of its line box, as a fraction of its size (measured:
    /// 2.25pt at 25.5pt). Icons on the subject line centre on the capitals.
    static let subjectCapCentreLift: CGFloat = 0.088
    /// Display line height (the open email's subject, which can wrap): tighter than the body's 1.4.
    static let readingSubjectLineHeight: Double = 1.14

    /// Display tracking: large serif type set a touch tighter, in proportion to its size. None at list titles
    /// (15pt) and body sizes, -0.5% at the 19pt headings, -1.2% at the ~40pt subject (and no tighter beyond).
    static let displayTrackingStart: Double = 15
    static let displayTrackingHeading: (size: Double, amount: Double) = (19, -0.005)
    static let displayTrackingLarge: (size: Double, amount: Double) = (40, -0.012)

    /// The tracking (in points) for serif type at this size.
    // MARK: The Assistant (a contents page)

    /// Spaced small caps: letter spacing as a share of the size.
    static let smallCapsTracking: Double = 0.16
    /// ASSISTANT, the section headings (TODAY, TOMORROW, UPCOMING) and the chapter lead-ins, against the body size.
    static let assistantTitleScale: Double = 1.25
    static let assistantSectionScale: Double = 1.0
    static let assistantChapterScale: Double = 0.78
    /// The short rule under ASSISTANT.
    static let assistantRuleWidth: CGFloat = 48
    static let assistantTopMargin: CGFloat = 72
    static let assistantSectionTop: CGFloat = 48
    static let assistantChapterTop: CGFloat = Space.xxl
    /// The question field under the title: as wide as the text, a comfortable height.
    static let assistantAskHeight: CGFloat = 48
    static let assistantAskTop: CGFloat = Space.xxl
    /// A little hyphenation keeps justified lines even.
    static let assistantHyphenation: Float = 0.3
    /// Leader dots: size, spacing, the gap before the number, and the least run worth drawing.
    static let leaderDotSize: CGFloat = 1.5
    static let leaderDotSpacing: CGFloat = 6
    static let leaderGap: CGFloat = Space.s
    static let leaderMinWidth: CGFloat = 24

    /// The reading serif with its small capitals (capitals set as small caps), for contents headings.
    static func smallCapsSerif(size: Double) -> Font {
        guard let base = BodySerif.nsFont(size: size, weight: BodySerif.headingWeight) else {
            return .system(size: size, design: .serif).smallCaps()
        }
        let features: [[NSFontDescriptor.FeatureKey: Int]] = [
            [.typeIdentifier: kUpperCaseType, .selectorIdentifier: kUpperCaseSmallCapsSelector],
            [.typeIdentifier: kLowerCaseType, .selectorIdentifier: kLowerCaseSmallCapsSelector],
        ]
        let descriptor = base.fontDescriptor.addingAttributes([.featureSettings: features])
        return Font(NSFont(descriptor: descriptor, size: size) ?? base)
    }

    static func displayTracking(_ size: Double) -> CGFloat {
        let (s1, a1) = displayTrackingHeading, (s2, a2) = displayTrackingLarge
        let amount: Double
        if size <= displayTrackingStart { amount = 0 }
        else if size <= s1 { amount = a1 * (size - displayTrackingStart) / (s1 - displayTrackingStart) }
        else if size <= s2 { amount = a1 + (a2 - a1) * (size - s1) / (s2 - s1) }
        else { amount = a2 }
        return CGFloat(size * amount)
    }
    static let readingSender = font(13, .medium)
    static let readingDate = font(12)
    /// Message bodies: Source Serif 4 at weight 375 (variable axis), New York if it isn't available.
    /// Body line height as a multiple of the text size (baseline to baseline).
    static let readingLineHeight: Double = 1.4
    /// SwiftUI adds lineSpacing on top of the font's own line height, so subtract that to land on `readingLineHeight`.
    static func readingLineSpacing(_ size: Double) -> CGFloat {
        max(0, size * readingLineHeight - BodySerif.naturalLineHeight(size: size))
    }
    /// About one line of space between paragraphs.
    static func readingParagraphSpacing(_ size: Double) -> CGFloat { (size * readingLineHeight).rounded() }

    /// A message body for the selectable text view: Source Serif 4 375, exact 1.4x line height, paragraph spacing.
    static func readingBodyText(_ paragraphs: [String], size: Double, palette: Palette) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = readingLineSpacing(size)
        style.paragraphSpacing = readingParagraphSpacing(size)
        // Paragraphs end in "\n" (paragraph spacing); a kept line break inside one is a line separator (no spacing).
        let text = paragraphs.map { $0.replacingOccurrences(of: "\n", with: "\u{2028}") }.joined(separator: "\n")
        return NSAttributedString(string: text, attributes: [
            .font: readingBodyNSFont(size),
            .foregroundColor: NSColor(palette.fg),
            .paragraphStyle: style,
        ])
    }

    /// Quoted history / forwarded originals: the body serif a little smaller, in muted.
    static func readingQuotedText(_ text: String, size: Double, palette: Palette) -> NSAttributedString {
        let quotedSize = (size * 0.9).rounded()
        let style = NSMutableParagraphStyle()
        style.lineSpacing = readingLineSpacing(quotedSize)
        return NSAttributedString(string: text, attributes: [
            .font: readingBodyNSFont(quotedSize),
            .foregroundColor: NSColor(palette.muted),
            .paragraphStyle: style,
        ])
    }
    static let foldPillWidth: CGFloat = 30
    static let foldPillHeight: CGFloat = 14

    /// Where the subject's first baseline sits below its top, as the reading text view lays it out (TextKit 1, no
    /// insets): the shared header line every column's first heading aligns to.
    static func subjectFirstBaseline(bodySize: Double) -> CGFloat {
        if let cached = SubjectMetrics.baselines[bodySize] { return cached }
        let value = measureSubjectFirstBaseline(bodySize: bodySize)
        SubjectMetrics.baselines[bodySize] = value
        return value
    }

    private enum SubjectMetrics { nonisolated(unsafe) static var baselines: [Double: CGFloat] = [:] }

    // MARK: The columns' shared grid

    /// Every column has the same header band under its icon row: the sidebar's account picker, the list's tabs or
    /// mailbox name, and the email's subject all sit on one baseline in it, and each column's content (the first
    /// mailbox, card or message) starts where the band ends. Both follow the text size, from the subject's metrics.
    static func headerBaselineInBand(bodySize: Double) -> CGFloat {
        readingTopMargin + subjectFirstBaseline(bodySize: bodySize)
    }

    /// From the icon row's bottom to where content starts: the subject's top margin, one subject line, and the
    /// space to the first message (its avatar's top).
    static func headerBandHeight(bodySize: Double) -> CGFloat {
        readingTopMargin + ceil(bodySize * readingSubjectScale * readingSubjectLineHeight) + readingMessageSpacing
    }

    /// The account picker's menu opens just under the picker (its box sits on the band's baseline).
    static func pickerMenuTop(bodySize: Double) -> CGFloat {
        headerBaselineInBand(bodySize: bodySize) + Control.rowHeight / 2 + Space.s
    }

    private static func measureSubjectFirstBaseline(bodySize: Double) -> CGFloat {
        let storage = NSTextStorage(attributedString: readingSubjectText("Hg", bodySize: bodySize, palette: .make(darkMode: false, warmth: 0)))
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 1000, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        let fragment = layout.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
        return fragment.minY + layout.location(forGlyphAt: 0).y
    }

    /// The subject at the top of the reading pane: Source Serif 4 400 at 1.5x the body size, exact 1.2x line height.
    static func readingSubjectText(_ subject: String, bodySize: Double, palette: Palette) -> NSAttributedString {
        let size = bodySize * readingSubjectScale
        let font = BodySerif.nsFont(size: size, weight: readingSubjectWeight) ?? readingBodyNSFont(size)
        let lineHeight = size * readingSubjectLineHeight
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = lineHeight
        style.maximumLineHeight = lineHeight
        return NSAttributedString(string: subject, attributes: [
            .font: font,
            .foregroundColor: NSColor(palette.fg),
            .paragraphStyle: style,
            .kern: displayTracking(size),
        ])
    }

    // Empty thread list
    static let emptyListText = "\u{00AF}\\_(\u{30C4})_/\u{00AF}"
    static let emptyListFont = font(15)

    // MARK: HTML mail

    /// The body serif as a data URL, so the (separate) web content process can use it.
    static let htmlFontFace: String = {
        func face(_ file: String, style: String) -> String {
            guard let url = Bundle.main.url(forResource: file, withExtension: "ttf"),
                  let data = try? Data(contentsOf: url) else { return "" }
            return "@font-face { font-family: 'LLSerif'; src: url(data:font/ttf;base64,\(data.base64EncodedString())) "
                + "format('truetype'); font-weight: 200 900; font-style: \(style); }"
        }
        return face("SourceSerif4-Variable", style: "normal") + face("SourceSerif4-Italic-Variable", style: "italic")
    }()

    /// A full HTML document for a sanitized email. Reader view sets it in the app's typography and colors
    /// (overriding the email's own); original keeps the email's styling on its own white page.
    // Designed emails sit on a white sheet: rounded, padded, no outline or shadow.
    static let htmlSheetRadius: CGFloat = 22
    static let htmlSheetPadding: CGFloat = 14
    /// The email's own corners, concentric with the sheet's.
    static var htmlSheetInnerRadius: CGFloat { htmlSheetRadius - htmlSheetPadding }
    /// 600-700 px designs plus the padding on both sides.
    static let htmlSheetMaxWidth: CGFloat = 720
    static let htmlSheetDarkBrightness = 0.9
    static let htmlSheetColor = Color.white

    /// Shows or hides the folded part of a reader-view email in place.
    static func htmlFoldScript(open: Bool) -> String {
        "(function(){var f=document.getElementById('ll-folded'); if(f){f.style.display='\(open ? "block" : "none")';}})()"
    }

    /// Shown instead of an email if the network-blocking rules couldn't be prepared.
    static let htmlUnavailableDocument = "<!doctype html><html><body style='font: 13px -apple-system; color: #8C8273'>"
        + "This email couldn't be shown safely.</body></html>"

    /// The palette- and size-dependent values the HTML stylesheet reads as CSS variables. Changing Warmth, Dark
    /// Mode or Text size updates these in place (no reload).
    /// `warmth`: warm a designed email's sheet toward the paper at this Warmth (nil: the email's own white).
    static func htmlVariables(palette: Palette, size: Double, warmth: Double? = nil) -> [String: String] {
        ["--ll-fg": palette.fg.cssHex, "--ll-muted": palette.muted.cssHex, "--ll-line": palette.line.cssHex,
         "--ll-hl": palette.highlight.cssHex, "--ll-paper": palette.bg.cssHex, "--ll-size": "\(size)px",
         "--ll-para": "\(readingParagraphSpacing(size))px", "--ll-lh": "\(readingLineHeight)",
         // A designed email's white sheet is dimmed a little in Dark Mode (never inverted).
         "--ll-dim": palette.colorScheme == .dark ? "\(htmlSheetDarkBrightness)" : "1",
         "--ll-warm": htmlWarmTint(warmth: warmth ?? Palette.warmthRange.lowerBound).cssHex,
         "--ll-warm-on": warmth == nil ? "0" : "1"].merging(htmlWarmFilter(warmth: warmth)) { $1 }
    }

    /// The warming filter on a designed email's sheet: a little sepia, less saturation (blues go quiet), softer
    /// contrast. Stronger as Warmth goes up; neutral when not warming ("See original").
    static func htmlWarmFilter(warmth: Double?) -> [String: String] {
        guard let warmth else { return ["--ll-sepia": "0", "--ll-sat": "1", "--ll-contrast": "1", "--ll-bright": "1"] }
        let range = Palette.warmthRange
        let t = max(0, min(1, (warmth - range.lowerBound) / (range.upperBound - range.lowerBound)))
        func f(_ x: Double) -> String { String(format: "%.3f", x) }
        return ["--ll-sepia": f(htmlWarmSepia.lowerBound + (htmlWarmSepia.upperBound - htmlWarmSepia.lowerBound) * t),
                "--ll-sat": f(htmlWarmSaturation.upperBound - (htmlWarmSaturation.upperBound - htmlWarmSaturation.lowerBound) * t),
                "--ll-contrast": f(htmlWarmContrast), "--ll-bright": f(htmlWarmBrightness)]
    }

    /// Warming, from the least Warmth to the most.
    static let htmlWarmSepia = 0.14...0.26
    static let htmlWarmSaturation = 0.72...0.82
    static let htmlWarmContrast = 0.93
    static let htmlWarmBrightness = 1.01

    /// How far a warmed sheet's white moves toward the (light) paper's card tone: a little lighter than the card.
    static let htmlWarmStrength = 0.8

    /// The tint a warmed sheet is multiplied by: white becomes it, colours keep their hue. Always from the light
    /// paper (in Dark Mode the sheet stays a dimmed light page), at the reader's Warmth.
    static func htmlWarmTint(warmth: Double) -> Color {
        let card = NSColor(Palette.make(darkMode: false, warmth: warmth).card).usingColorSpace(.sRGB) ?? .white
        func toward(_ value: CGFloat) -> Double { 1 + (Double(value) - 1) * htmlWarmStrength }
        return Color(.sRGB, red: toward(card.redComponent), green: toward(card.greenComponent), blue: toward(card.blueComponent))
    }

    static func htmlVariablesCSS(_ variables: [String: String]) -> String {
        variables.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value);" }.joined(separator: " ")
    }

    /// Script the app (not the page) runs to apply new variables to a loaded document.
    static func htmlVariablesScript(_ variables: [String: String]) -> String {
        let assignments = variables.sorted { $0.key < $1.key }
            .map { "s.setProperty('\($0.key)', '\($0.value)');" }.joined()
        return "(function(){var s=document.documentElement.style;\(assignments)})();"
    }

    /// A full HTML document for a sanitized email. Reader view sets it in the app's typography and colors
    /// (overriding the email's own); original keeps the email's styling on its own white page. Colors and size
    /// come from CSS variables (`htmlVariables`), so the document itself doesn't change with them.
    static func htmlDocument(_ body: String, reader: Bool, imagesAllowed: Bool, variables: [String: String],
                             foldedOpen: Bool = false) -> String {
        let hideRemote = imagesAllowed ? "" : "img[src^='http'], img[src^='//'] { display: none !important; }"
        let css: String
        if reader {
            css = """
            \(htmlFontFace)
            :root { \(htmlVariablesCSS(variables)) }
            html, body { margin: 0; padding: 0; background: transparent !important; overflow: hidden;
                         height: auto !important; min-height: 0 !important; }
            html body { color: var(--ll-fg) !important; font-family: 'LLSerif', 'New York', Georgia, serif !important;
                   font-size: var(--ll-size) !important; line-height: var(--ll-lh) !important; font-weight: \(Int(BodySerif.weight)) !important;
                   font-optical-sizing: auto;
                   -webkit-font-smoothing: antialiased; word-wrap: break-word; margin: 0 !important; padding: 0 !important; }
            body * { background: transparent !important; background-color: transparent !important; color: inherit !important;
                     font-family: inherit !important; box-shadow: none !important; text-shadow: none !important;
                     border-color: var(--ll-line) !important; max-width: 100% !important; }
            p, li, div, span, td { font-size: inherit !important; line-height: var(--ll-lh) !important; }
            p { margin: 0 0 var(--ll-para); }
            h1 { font-size: 1.5em !important; font-weight: \(Int(BodySerif.headingWeight)) !important; line-height: 1.2 !important; margin: 0 0 0.5em; }
            h2 { font-size: 1.25em !important; font-weight: \(Int(BodySerif.headingWeight)) !important; line-height: 1.25 !important; margin: 1.2em 0 0.4em; }
            h3, h4 { font-size: 1.1em !important; font-weight: \(Int(BodySerif.headingWeight)) !important; margin: 1em 0 0.3em; }
            a { color: var(--ll-fg) !important; text-decoration: underline !important; text-decoration-color: var(--ll-muted) !important;
                text-underline-offset: 0.18em; padding: 0 !important; border-radius: 0 !important;
                overflow-wrap: anywhere; word-break: break-word; }
            /* The signature and earlier replies, behind "…": muted, a step down. */
            #ll-folded { display: \(foldedOpen ? "block" : "none"); margin-top: var(--ll-para); color: var(--ll-muted) !important; }
            #ll-folded blockquote { margin: 0 0 0 0.9em !important; padding-left: 0.9em !important;
                border-left: 1px solid var(--ll-line) !important; }
            img { max-width: 100% !important; height: auto !important; border-radius: \(Int(Radius.image))px;
                  filter: brightness(var(--ll-dim)); }
            img[width="1"], img[height="1"] { display: none !important; }
            table { width: auto !important; border: 0 !important; border-collapse: collapse !important; font-size: 0.92em !important;
                    margin-left: auto !important; margin-right: auto !important; }
            /* A designed email's layout, narrower than the column, sits centred in it. */
            body > div, body > center { margin-left: auto !important; margin-right: auto !important; }
            /* Blocks that were only a picture (a background image or colour) are empty here: no gaps for them. */
            div:empty, p:empty, span:empty, a:empty { display: none !important; }
            table table { width: 100% !important; }
            td, th { padding: 6px 12px 6px 0 !important; border: 0 !important; vertical-align: top; }
            /* Rules between rows only, so single-row layout tables stay invisible. */
            /* Rules between rows only in data tables (with headers), not in an email's layout tables. */
            table:has(th) tr:not(:last-child) > td, table:has(th) tr:not(:last-child) > th { border-bottom: 1px solid var(--ll-line) !important; }
            .ll-alt { color: var(--ll-muted) !important; font-style: italic; }
            /* A signature (tagged by the mail client or recognised: a short trailing table with a phone, logo or
               address) keeps its own compact lines, a step smaller in the interface face, muted. */
            html body .gmail_signature, html body .ll-sig, html body #Signature {
                font-family: -apple-system, 'SF Pro Text', sans-serif !important; font-size: 0.78em !important;
                color: var(--ll-muted) !important; line-height: 1.4 !important; }
            html body .gmail_signature *, html body .ll-sig *, html body #Signature * {
                font-size: inherit !important; line-height: 1.4 !important; margin-top: 0 !important; margin-bottom: 0 !important;
                font-weight: inherit; }
            html body .ll-sig td { padding: 0 12px 2px 0 !important; }
            html body .ll-sig b, html body .ll-sig strong { font-weight: 600 !important; color: var(--ll-fg) !important; }
            /* Logos and pictures in a signature sit on the paper: white grounds multiply into it, no rounded box. */
            html body .ll-sig, html body .gmail_signature, html body #Signature { background: var(--ll-paper) !important; isolation: isolate; }
            html body .ll-sig img, html body .gmail_signature img, html body #Signature img {
                border-radius: 0 !important; mix-blend-mode: multiply; }
            /* Legal and confidentiality notices: small, muted, regular weight. */
            html body .ll-legal, html body .ll-legal * {
                font-family: -apple-system, 'SF Pro Text', sans-serif !important; font-size: 0.72em !important;
                font-weight: 400 !important; font-style: normal !important; color: var(--ll-muted) !important;
                line-height: 1.45 !important; margin-top: 0 !important; }
            html body .ll-legal * { font-size: inherit !important; }
            th { font-weight: 500 !important; color: var(--ll-muted) !important; }
            small, .footer, [style*="font-size:11px"], [style*="font-size:12px"] { color: var(--ll-muted) !important; }
            hr { border: 0; border-top: 1px solid var(--ll-line); }
            ::selection { background: var(--ll-hl); }
            \(hideRemote)
            """
        } else {
            css = """
            :root { \(htmlVariablesCSS(variables)) }
            /* An email that sets height:100% shouldn't take the view's (initially tiny) height. */
            html, body { height: auto !important; min-height: 0 !important; }
            /* A blocked image: a quiet box at its size, its alt text in the middle. */
            .ll-img { display: inline-flex; align-items: center; justify-content: center; max-width: 100%;
                      box-sizing: border-box; padding: 6px; vertical-align: middle; overflow: hidden;
                      background: #efe9df; color: #8c8273; font: 12px -apple-system, sans-serif; text-align: center; }
            html { background: #ffffff; overflow: hidden;
                   filter: brightness(calc(var(--ll-dim) * var(--ll-bright))) sepia(var(--ll-sepia))
                           saturate(var(--ll-sat)) contrast(var(--ll-contrast));
                   transition: filter 0.35s ease;
                   padding: \(Int(htmlSheetPadding))px !important; }
            body { margin: 0 !important; overflow: hidden; border-radius: \(Int(htmlSheetInnerRadius))px;
                   clip-path: inset(0 round \(Int(htmlSheetInnerRadius))px); }
            img { max-width: 100%; height: auto; }
            /* Warmed: the whole sheet multiplied by the paper tint (one composited layer; white becomes the tint,
               colours keep their hue). "See original" fades it out. */
            html::after { content: ""; position: fixed; inset: 0; background: var(--ll-warm); opacity: var(--ll-warm-on);
                          mix-blend-mode: multiply; pointer-events: none; z-index: 2147483647;
                          transition: opacity 0.35s ease; }
            ::selection { background: var(--ll-hl); }
            \(hideRemote)
            """
        }
        return "<!doctype html><html><head><meta charset=\"utf-8\"><style>\(css)</style></head><body>\(body)</body></html>"
    }

    // MARK: Composer

    static let composerPlaceholder = "Start writing\u{2026}"
    static let composerBoldWeight: Double = 650
    static let composerBulletIndent: CGFloat = 18
    static let composerActionsTopSpacing: CGFloat = 28
    /// Room kept below the composer's action row when the pane scrolls to it, and while typing.
    static let composerScrollMargin: CGFloat = 96
    /// Roughly the space from the editor's last line to the bottom of the action row.
    static let composerFooterAllowance: CGFloat = 64
    static let composerFieldFont = font(13)
    static var searchNSFont: NSFont { .systemFont(ofSize: 14) }
    static var composerFieldNSFont: NSFont { .systemFont(ofSize: 13) }
    /// The one rule left in the thread: above the composer, with room on both sides.
    static let composerRuleTopSpacing: CGFloat = 40
    static let composerRuleBottomSpacing: CGFloat = 28
    static let composerFooterSpacing: CGFloat = 16
    /// Between the composer's tool icons (their hover squares nearly touch).
    static let composerToolSpacing: CGFloat = Space.xs
    /// How far a tool icon's ink sits inside its hover square (the box is wider than the glyph): the composer's
    /// tools are pulled out by it, so the first icon's ink lines up with the text and the divider sits evenly.
    static let composerToolInkInset: CGFloat = 8
    /// The pale rule between the composer's tools and Discard / Send.
    static let composerDividerHeight: CGFloat = 12
    static let formatBarHeight: CGFloat = 30
    static let undoLineFont = font(12)

    /// New message subject: Source Serif 4 400 at 1.5x the body size, like a thread's title.
    static func composerSubjectNSFont(_ bodySize: Double) -> NSFont {
        let size = bodySize * readingSubjectScale
        return BodySerif.nsFont(size: size, weight: readingSubjectWeight) ?? readingBodyNSFont(size)
    }

    static func composerFont(_ size: Double, bold: Bool, italic: Bool) -> NSFont {
        BodySerif.nsFont(size: size, weight: bold ? composerBoldWeight : BodySerif.weight, italic: italic)
            ?? NSFontManager.shared.convert(readingBodyNSFont(size),
                                            toHaveTrait: [bold ? .boldFontMask : [], italic ? .italicFontMask : []])
    }

    /// Attributes for a run in the composer: the body serif, bold/italic tracked by our own keys so they
    /// survive resizing, links underlined in fg, bullet lines indented.
    static func composerAttributes(size: Double, palette: Palette, bold: Bool = false, italic: Bool = false,
                                   link: String? = nil, bullet: Bool = false,
                                   quiet: Bool = false) -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = readingLineSpacing(size)
        style.paragraphSpacing = readingLineSpacing(size)
        if bullet {
            style.headIndent = composerBulletIndent
            style.tabStops = [NSTextTab(textAlignment: .left, location: composerBulletIndent)]
        }
        var attributes: [NSAttributedString.Key: Any] = [
            .font: composerFont(size, bold: bold, italic: italic),
            .foregroundColor: NSColor(quiet ? palette.muted : palette.fg),
            .paragraphStyle: style,
            .llBold: bold,
            .llItalic: italic,
        ]
        if quiet { attributes[.llQuiet] = true }
        if let link {
            attributes[.link] = link
            attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        return attributes
    }

    static func composerText(_ rich: RichText, size: Double, palette: Palette) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for run in rich.runs {
            if let image = run.image {
                result.append(composerImage(image, size: size, palette: palette))
                continue
            }
            result.append(NSAttributedString(string: run.text,
                                             attributes: composerAttributes(size: size, palette: palette, bold: run.bold,
                                                                            italic: run.italic, link: run.link,
                                                                            quiet: run.quiet)))
        }
        restyleParagraphs(result, size: size, palette: palette)
        return result
    }

    /// Re-applies fonts and paragraph styles (after a size or palette change, or bullet edits) keeping bold/italic/link.
    static func restyleParagraphs(_ text: NSMutableAttributedString, size: Double, palette: Palette) {
        let string = text.string as NSString
        var location = 0
        while location < string.length {
            let paragraph = string.paragraphRange(for: NSRange(location: location, length: 0))
            let isBullet = string.substring(with: paragraph).hasPrefix(RichText.bulletPrefix)
            text.enumerateAttributes(in: paragraph) { attributes, range, _ in
                var restyled = composerAttributes(size: size, palette: palette,
                                                  bold: attributes[.llBold] as? Bool ?? false,
                                                  italic: attributes[.llItalic] as? Bool ?? false,
                                                  link: attributes[.link].map { "\($0)" },
                                                  bullet: isBullet,
                                                  quiet: attributes[.llQuiet] as? Bool ?? false)
                // Inline pictures keep their attachment.
                if let attachment = attributes[.attachment] { restyled[.attachment] = attachment }
                if let image = attributes[.llImage] { restyled[.llImage] = image }
                text.setAttributes(restyled, range: range)
            }
            location = NSMaxRange(paragraph)
        }
    }

    /// An inline picture in the editor: at its own size, or the reading width if it's wider, with soft corners.
    static func composerImage(_ path: String, size: Double, palette: Palette, maxWidth: CGFloat = readingColumnWidth) -> NSAttributedString {
        let attachment = NSTextAttachment()
        if let source = NSImage(contentsOfFile: path), source.size.width > 0 {
            let scale = min(1, maxWidth / source.size.width)
            let shown = NSSize(width: (source.size.width * scale).rounded(), height: (source.size.height * scale).rounded())
            let rounded = NSImage(size: shown, flipped: false) { rect in
                NSBezierPath(roundedRect: rect, xRadius: Radius.image, yRadius: Radius.image).addClip()
                source.draw(in: rect)
                return true
            }
            attachment.image = rounded
            attachment.bounds = CGRect(origin: .zero, size: shown)
        }
        let text = NSMutableAttributedString(attachment: attachment)
        let range = NSRange(location: 0, length: text.length)
        text.addAttributes(composerAttributes(size: size, palette: palette), range: range)
        text.addAttributes([.attachment: attachment, .llImage: path], range: range)
        return text
    }

    static func richText(from text: NSAttributedString) -> RichText {
        var runs: [RichText.Run] = []
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
            if let image = attributes[.llImage] as? String {
                // One run per picture (never merged with text or another picture).
                for _ in 0..<range.length { runs.append(RichText.Run(text: RichText.imageCharacter, image: image)) }
                return
            }
            let run = RichText.Run(text: (text.string as NSString).substring(with: range),
                                   bold: attributes[.llBold] as? Bool ?? false,
                                   italic: attributes[.llItalic] as? Bool ?? false,
                                   link: attributes[.link].map { "\($0)" },
                                   quiet: attributes[.llQuiet] as? Bool ?? false)
            if var last = runs.last, last.image == nil, last.bold == run.bold, last.italic == run.italic, last.link == run.link,
               last.quiet == run.quiet {
                last.text += run.text
                runs[runs.count - 1] = last
            } else {
                runs.append(run)
            }
        }
        return RichText(runs: runs)
    }

    static func readingBodyNSFont(_ size: Double) -> NSFont {
        BodySerif.nsFont(size: size) ?? serifFallback(size)
    }

    private static func serifFallback(_ size: Double) -> NSFont {
        NSFont.systemFont(ofSize: size).fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) }
            ?? NSFont.systemFont(ofSize: size)
    }

    static func bodySerif(size: Double, weight: Double = BodySerif.weight) -> Font {
        if let font = BodySerif.nsFont(size: size, weight: weight) { return Font(font) }
        return .system(size: size, weight: weight > 480 ? .medium : .regular, design: .serif)
    }
    static let readingColumnWidth: CGFloat = 620
    static let readingHorizontalMargin: CGFloat = 56
    static let readingTopMargin: CGFloat = 12
    /// A sheet that's more than this share blocked images says "This email is mostly images".
    static let mostlyImagesShare = 0.7
    /// Reader view with less text than this: "There isn't much text in this email".
    static let readerMinimumText = 40
    /// Shown quietly in Trash.
    static let trashNote = "Gmail empties Trash after 30 days."
    static let headingCountGap: CGFloat = 8
    static let headingCountOpacity: Double = 0.75
    /// List row hover: inset from the row's edges, softly rounded.
    static let flatRowHoverInset: CGFloat = 2
    static let flatRowHoverRadius: CGFloat = 8
    /// List rows: hover and the brief return glow are a soft fill (the resting card tone), not the bright one.
    static let flatRowHoverOpacity = 0.85
    static let readingBottomMargin: CGFloat = 96
    static let readingMessageSpacing: CGFloat = 36
    // Conversation: closed messages as single lines
    static let collapsedSender = font(13, .medium)
    static let collapsedSnippet = font(13)
    static let collapsedDate = font(12)
    static let conversationLineHeight: CGFloat = 34
    static let conversationLineGap: CGFloat = 4
    static let conversationLineInset: CGFloat = 12
    /// Between an open message and its neighbours: room for the faint rule centred in it.
    static let conversationRuledGap: CGFloat = 56
    /// The thread rules are the palette's line color, mostly faded out: there, but barely.
    static let messageRuleOpacity = 0.55
    /// Between icons in a row (reply actions, a message's own actions): the chrome's spacing.
    static let messageActionSpacing: CGFloat = chromeIconSpacing
    /// From a message's icons to "Unsubscribe".
    static let messageActionTextGap: CGFloat = 8
    /// The sender's name rests a touch lighter than full ink and darkens under the pointer (it opens the details).
    static let senderNameRestOpacity = 0.86
    /// Where a message's Reply / Forward / View original group sits (from the header's top) so its middle lines up
    /// with the left side's: the avatar's centre (the header's tallest thing), or without avatars the sender name's
    /// optical middle (the name's ascent less its optical middle above the baseline).
    @MainActor static func messageHeaderControlsTop(avatar: Bool) -> CGFloat {
        let middle = avatar ? readingAvatarSize / 2
            : composerFieldNSFont.ascender - SenderAvatar.nameOpticalMiddle
        return middle - chromeControlHeight / 2
    }
    /// Space between messages (no rules between them; the sender line starts each one).
    static let readingMessageGap: CGFloat = 48

    // Window chrome: the top band of each column (traffic lights, refresh, "Aa"), draggable.
    static let chromeBarHeight: CGFloat = 38
    /// The window-corner icons sit evenly in their corners: each glyph's ink is the same distance from both edges.
    /// Aa's top is set by the traffic lights' line (its box centred 16pt down), so that distance comes from Aa's ink
    /// top and is shared by Aa's right edge and the gear's left and bottom. Ink offsets inside the 28pt box are
    /// measured (Aa: 9 from the box's top, 7 from its right; the gear: 7.5 on every side).
    static let aaInkTopInBox: CGFloat = 10   // SF Pro "Aa": 8.5pt of ink centred in the 28pt box
    static let aaInkSideInBox: CGFloat = 7.25   // 13.5pt wide
    static let gearInkInBox: CGFloat = 7.5
    static let trafficLightLine: CGFloat = 16
    static let cornerInkInset: CGFloat = trafficLightLine - chromeIconBox / 2 + aaInkTopInBox
    /// Aa's box from the window's right edge.
    static let chromeTrailingInset: CGFloat = cornerInkInset - aaInkSideInBox
    /// The gear's box from the window's left and bottom edges.
    static let gearCornerInset: CGFloat = cornerInkInset - gearInkInBox
    /// Sidebar's refresh glyph: its right edge lines up with the thread cards' right inset (14pt; button frame adds 7).
    static let chromeSidebarTrailingInset: CGFloat = 7
    /// Side by side, the email's paper starts at the cards' right edge (cardInset in from the list's): the list's
    /// icons end just short of it, so a hover shape never runs under the paper.
    static let listChromeTrailingInset: CGFloat = cardInset + 4
    static let chromeControlHeight: CGFloat = 28
    static let chromeIconSize: CGFloat = 12
    /// Every chrome icon's hit box, and the visual size (sqrt of ink width × height) its glyph is tuned to.
    static let chromeIconBox: CGFloat = 28
    static let chromeGlyphVisualSize: CGFloat = 12
    /// "Aa": SF Pro 12 regular, its original size, not bold.
    static let chromeAaFont = font(12)
    /// Boxes touch; the glyphs end up ~15pt apart.
    static let chromeIconSpacing: CGFloat = 0
    /// Trash's ink is 11pt wide in its 28pt box (measured at 2x): it ends this far inside the box.
    static let chromeTrashInkWidth: CGFloat = 11
    /// chevron.left's ink starts this far inside its box (so the ink sits on the column's left edge).
    static let backChevronInkInset: CGFloat = 10
    /// The back arrow hangs this far left of the subject (ink to text).
    static let backArrowGap: CGFloat = 38
    /// The pinned subject: room under it, and the fade the messages scroll into.
    static let subjectHeaderBottomSpacing: CGFloat = 12
    static let subjectHeaderFade: CGFloat = 18

    /// Scrolling to a message stops this far above it: past the subject's fade and the avatar's overhang, plus air.
    static func messageScrollClearance(avatars: Bool) -> CGFloat {
        subjectHeaderFade + (avatars ? readingAvatarOverhang : 0) + 8
    }
    static func messageScrollAnchor(_ id: String) -> String { "above-" + id }
    /// List layout: the stacked cards' width, and how far the list recedes while an email is open over it.
    static let stackedListWidth: CGFloat = .infinity
    /// Flat rows (List layout): ~40pt from the area's edges to the text, one line each.
    static let flatListInset: CGFloat = 26
    static let flatRowInset: CGFloat = 14
    static let flatRowHeight: CGFloat = 48
    static let flatSenderWidth: CGFloat = 200
    /// Sender avatars: round initials left of the name. 24pt in the list, 20pt on cards, 35pt on an open email (centred on the name).
    static let avatarSize: CGFloat = 24
    static let cardAvatarSize: CGFloat = 20
    static let readingAvatarSize: CGFloat = 35
    static let avatarGap: CGFloat = 10
    static let readingAvatarGap: CGFloat = 12
    /// How far the open email's avatar rises above the sender's name line (it centres on the name). The conversation
    /// starts this much lower, so the avatar stays clear of the fade under the subject.
    static let readingAvatarOverhang: CGFloat = 10
    static let listStarColumn: CGFloat = 12
    static let listStarSize: CGFloat = 10
    /// A star being toggled grows this much, then settles.
    static let starPopScale: CGFloat = 1.35
    static let stackedListRecede: CGFloat = 0.985
    /// Archive + trash on the subject line, and a little air before them.
    static let subjectTriageReserve: CGFloat = 3 * chromeIconBox + 12
    /// The subject's gap before the top-right actions, and how far the actions hang past the column's edge (the
    /// trash's ink sits on the edge, its box beyond it).
    static let subjectTriageGap: CGFloat = 12
    /// A sidebar row's hanging glyph (the Assistant's sparkle) sits this far left of its title.
    static let sidebarGlyphGap: CGFloat = Space.xxs
    static let sidebarGlyphWidth: CGFloat = Glyph.tiny
    static let triageOverhang: CGFloat = (chromeIconBox - chromeTrashInkWidth) / 2
    /// Icon rows in the reading column start this far left, so the first glyph sits on the text edge.
    static let iconRowLeadingInset: CGFloat = -7
    // In-window panels
    static let panelRadius: CGFloat = 14
    static let panelGap: CGFloat = 6
    static let panelEdgeInset: CGFloat = 14
    // Settings window
    static let settingsSize = CGSize(width: 760, height: 640)
    /// Keyboard shortcuts: one key-pill width for all, roomy rows, space between groups and columns.
    static let shortcutRowHeight: CGFloat = 26
    static let shortcutGroupGap: CGFloat = 22
    static let shortcutColumnGap: CGFloat = 28
    static let settingsFadeHeight: CGFloat = 24
    static let layoutTileSize = CGSize(width: 200, height: 124)
    static let layoutTileGap: CGFloat = 24
    static let settingsBlur: CGFloat = 10
    static let settingsTitle = bodySerif(size: 22, weight: BodySerif.headingWeight)
    static let settingsMinMargin: CGFloat = 40
    static let settingsRadius: CGFloat = 16
    static let settingsNavWidth: CGFloat = 170
    static let settingsNavInset: CGFloat = 12
    static let settingsContentInset: CGFloat = 32
    /// Gap between the traffic lights and the sidebar toggle.
    static let sidebarToggleGap: CGFloat = 10

    // Thread list cards
    static let cardRadius: CGFloat = 12
    static let cardInset: CGFloat = 14
    // MARK: Accounts and new mail

    /// Account colours (the new-mail dot, the sidebar): warm, in the app's family. Light and dark variants.
    /// Spread around the wheel and in lightness so any two read apart at dot size: the closest pair is ΔE2000
    /// 22 in light (sage/teal) and 21 in dark (honey/ink), all at least 27 from the page. Same order as before
    /// (olive became teal), so saved choices keep their meaning.
    static let accountColors: [(name: String, light: UInt32, dark: UInt32)] = [
        ("Honey", 0xC99A2E, 0xDDB04A),
        ("Terracotta", 0xB4473A, 0xD06455),
        ("Sage", 0x6E9459, 0x8CB077),
        ("Blue", 0x3B6FC4, 0x6C98E4),
        ("Plum", 0x8B4A8F, 0xB574B8),
        ("Rose", 0xDE9DB0, 0xECB4C4),
        ("Teal", 0x2B8C8C, 0x4AABAA),
        ("Ink", 0x3B3936, 0xD4CCBF),
    ]

    static func accountColor(_ index: Int, dark: Bool) -> Color {
        let entry = accountColors[((index % accountColors.count) + accountColors.count) % accountColors.count]
        return Color(rgb: dark ? entry.dark : entry.light)
    }

    /// Every initials avatar: one soft oat that sits gently on the cream, with white initials (bold, since a lighter
    /// fill gives them less contrast: 2.7:1 in light, 5.2:1 in dark).
    static func avatarTan(dark: Bool) -> Color { Color(rgb: dark ? 0x7A6A59 : 0xAE9A84) }

    /// The new-mail dot.
    static let unreadDotSize: CGFloat = 7
    // Named sums: each is one place's measure, built from the tokens it rests on.
    /// The search line above the list, the Trash line, the Inbox / Pitches tabs: their side inset.
    static let searchLineInset: CGFloat = cardInset + Space.xs
    static let trashLineInset: CGFloat = cardInset + Space.xxs
    static let tabsLineInset: CGFloat = cardInset + Space.sm
    /// Reply actions under an email, and the empty reading pane's top.
    static let replyActionsTopSpacing: CGFloat = composerActionsTopSpacing + Space.s
    static let emptyReadingTopMargin: CGFloat = readingTopMargin + Space.s
    /// Settings: the content's top inset, and the close button's inset in its corner.
    static let settingsTopInset: CGFloat = settingsContentInset - Space.xxs
    static let settingsCloseInset: CGFloat = 9   // 16 from the corner, less the close button's own 7pt box margin
    /// A card's avatar to its name (the HStack's 8 already counts).
    static let cardAvatarTrailing: CGFloat = avatarGap - Space.s
    /// The star's hit box in the list: its column plus a little room, and 20 high.
    static let listStarHitWidth: CGFloat = listStarColumn + Space.s
    static let listStarHitHeight: CGFloat = Space.xl
    /// Header controls (Load images, Reader view) sit a little further apart than message actions.
    static let headerControlsGap: CGFloat = messageActionTextGap + Space.xs
    /// The format bar floats this far above the selection.
    static let formatBarGap: CGFloat = Space.s
    /// The n/p focus dot sits this far left of the message header.
    static let focusDotInset: CGFloat = 13
    /// The swatch row: each colour's size, the gap between them, and how far the selected ring sits outside it.
    static let swatchSize: CGFloat = 12
    static let swatchSpacing: CGFloat = 10
    static let swatchRingOutset: CGFloat = 3.5
    /// A badge (the blocked envelope's cross) sits this far out past its glyph's corner.
    static let badgeOutset: CGFloat = 3
    /// The drop-target fill reaches this far past the composer.
    static let dropTargetOutset: CGFloat = Space.ms
    /// The rule for its place: centred halfway between the card's (or row's) left edge and the avatar's left
    /// edge, which sits `contentInset` in. As an offset from the content's leading edge, for the dot's leading.
    /// Where the new-mail dot goes, from the content's leading edge: centred between the row's edge and the
    /// content (the avatar, or the sender when avatars are off).
    static func unreadDotOffset(contentInset: CGFloat) -> CGFloat {
        -(contentInset / 2) - unreadDotSize / 2
    }
    static let accountContentIndent: CGFloat = 18
    static let accountGroupSpacing: CGFloat = 16
    /// A settings group (each account): a faint 1px rounded outline, no fill or shadow.
    static let settingsGroupPadding: CGFloat = 16
    static let settingsGroupLineOpacity: Double = 0.7
    /// A hidden account's card, dimmed.
    static let hiddenAccountOpacity: Double = 0.45
    static let textFieldTextInset: CGFloat = 2   // the text container's own padding
    /// A form field's text sits this far in from its frame (measured; the Accounts test holds it).
    static let fieldTextOffset: CGFloat = 0.5
    /// An account card's title: its size, its colour dot's drop to sit on the title's middle, and how far the
    /// hover icons rise so their glyphs share the title's line.
    static let accountTitleSize: Double = 17
    static let accountTitleDotTop: CGFloat = 7
    static let accountIconsLift: CGFloat = 4
    /// A card's content inset from its edges.
    static let cardContentInset: CGFloat = 18

    /// Small centred popups (Mark Spam, the Trash card): their width.
    static let popupWidth: CGFloat = 420
    /// Inbox / Pitches tabs: the space between them, the dimmed tab, and their size above the cards.
    static let inboxTabGap: CGFloat = Space.x4l + Space.xs   // two tabs, clearly apart
    static let inactiveTabOpacity: Double = 0.38
    static let inboxTabsCardSize: Double = 19
    /// The tab that isn't open, a step smaller than the open one.
    static let inactiveTabScale: Double = 0.7
    /// The gap between a To / Cc field and its suggestions.
    static let suggestionsGap: CGFloat = Space.xs
    /// A draft's words read a little quieter than sent mail.
    static let draftBodyOpacity: Double = 0.72
    /// Cards layout without cards: rows a little apart, a hairline centred in the gap (even space above and below).
    static let ruledRowGap: CGFloat = Space.s
    /// Rows' text sits on the heading's text edge ("Inbox"): the row's own padding (its hover bleed) hangs out
    /// into the list's margin. `ruledInkCorrection` evens out the serif heading's and the sans rows' side bearings
    /// (measured by the layout test).
    static let ruledInkCorrection: CGFloat = 0
    static let ruledListLeading: CGFloat = tabsLineInset - cardContentInset + ruledInkCorrection
    /// The right mirrors the left: the list stops as far from the column's edge, and the row keeps the same padding
    /// inside, so the hover fill bleeds evenly (rounded at both ends, never cut by the column) and the date, star
    /// and truncated text end on one right edge.
    static let ruledListTrailing: CGFloat = ruledListLeading
    static let ruledRowTrailing: CGFloat = cardContentInset
    /// Swipe a card past this fraction of its width (or flick it) to archive / delete.
    /// Paper grain: strength 0...10 to layer opacity. Light multiplies a warm brown at ~1% per step; dark soft-lights
    /// a warm tone a little stronger, since grain reads less on dark paper.
    static func paperGrainOpacity(strength: Double, dark: Bool) -> Float {
        guard strength.isFinite, strength > 0 else { return 0 }
        return Float(min(strength, 10) * (dark ? 0.0133 : 0.01))
    }

    static let swipeCommitFraction: CGFloat = 0.45
    /// Trackpad swipes move the card at half the finger's speed, so a light swipe stays a nudge.
    static let swipeTrackpadGain: CGFloat = 0.7
    /// Resistance curve scale (x card width): the card approaches this distance but never quite reaches it.
    static let swipeResistance: CGFloat = 1.0
    /// A flick only counts once the card is at least this far across.
    static let swipeFlickMinFraction: CGFloat = 0.25
    /// Points per scroll event that count as a flick.
    static let swipeFlickSpeed: CGFloat = 40
    static let toastHeight: CGFloat = 30
    /// Threads loaded per page in the list.
    static let listPageSize = 300
    static let attachmentChipMinWidth: CGFloat = 200
    /// Space below the last card / the sidebar's "Add account" row, so the two columns end on the same line.
    static let columnBottomInset: CGFloat = 16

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
    /// A recipient chip grows in from a little smaller.
    static let chipScale: CGFloat = 0.9
    /// After a recipient field loses focus, its suggestions wait this long (a click on one still lands).
    static let suggestionsLinger: Double = 0.2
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
    /// Sidebar content fading: on close it fades ahead of the width spring; on open it fades in just behind.
    static func sidebarContent(opening: Bool, reduceMotion: Bool) -> Animation {
        if reduceMotion { return .easeInOut(duration: 0.15) }
        return opening ? .smooth(duration: 0.35).delay(0.12) : .easeOut(duration: 0.18)
    }
    /// Reduce Motion as the system reports it, for places without a SwiftUI environment (menu commands).
    @MainActor static var systemReduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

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
    /// List layout: the row you came back from loses its highlight slowly.
    static let listCueFade = Animation.easeOut(duration: 1.2)
    /// List layout: an email opening over the list grows in slightly from where the list was; back reverses it.
    static func stackedReader(_ reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97))
    }
    /// Content appearing in a column (a new message, the composer): fade in with a slight drop.
    /// Switching Inbox ⇄ Pitches: the new list fades in from the side of its tab, the old one fades out the other way.
    static func tabSwitch(_ direction: Int, _ reduceMotion: Bool) -> AnyTransition {
        guard direction != 0, !reduceMotion else { return .opacity }
        let shift = CGFloat(direction) * 28
        return .asymmetric(insertion: .opacity.combined(with: .offset(x: shift)),
                           removal: .opacity.combined(with: .offset(x: -shift)))
    }

    /// An undone swipe comes back from this far off its side; a toast rises this far as it appears.
    static let swipeReturnDistance: CGFloat = 140
    static let toastRise: CGFloat = 8
    /// A soft pulse (the drafting sparkle): one way, in seconds.
    static let pulseDuration: Double = 0.9

    static func insertion(_ reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -8))
    }
    /// In-window panels ("Aa", accounts): grow from their anchor corner and fade.
    static func panel(_ reduceMotion: Bool, anchor: UnitPoint) -> AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: anchor == .center ? 0.98 : 0.96, anchor: anchor))
    }
    /// Thread list rows inserted or removed.
    static func listRow(_ reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top))
    }
}

// MARK: - Body serif

/// Bundled Source Serif 4 (SIL OFL, Resources/Fonts; roman and italic variable fonts). Registered at launch.
/// Weight comes from the wght axis; optical size (opsz) follows the point size, so titles get the display cut and
/// body text the text cut.
enum BodySerif {
    static let family = "Source Serif 4"
    /// Email bodies (and reader-view HTML).
    static let weight: Double = 375
    /// Subject titles, card and list titles, the List heading, the icon's "Aa".
    static let headingWeight: Double = 400
    /// An unread thread's title in the list.
    static let unreadHeadingWeight: Double = 600
    private static let wghtAxis = NSNumber(value: 0x77676874) // 'wght'
    private static let opszAxis = NSNumber(value: 0x6F70737A) // 'opsz'
    private static let opticalSizes: ClosedRange<Double> = 8...60
    private static let log = Logger(subsystem: "com.papertiger.loveletter", category: "Fonts")

    /// Registers every bundled .ttf for this process, then logs whether the serif and its wght variation took.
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
            for dark in [false, true] {
                let hexes = [0.0, 12, 24].map { "\(Int($0)):\(Palette.outlineHex(darkMode: dark, warmth: $0))" }.joined(separator: " ")
                log.notice("Outline \(dark ? "dark" : "light", privacy: .public) \(hexes, privacy: .public)")
                let surfaces = [0.0, 12, 24].map { w -> String in
                    let h = Palette.surfaceHexes(darkMode: dark, warmth: w)
                    return "\(Int(w)): card \(h.card) hover \(h.lifted) selected \(h.selected)"
                }.joined(separator: " | ")
                log.notice("Surfaces \(dark ? "dark" : "light", privacy: .public) \(surfaces, privacy: .public)")
            }
            log.notice("Body serif loaded: \(font.fontName, privacy: .public) family=\(font.familyName ?? "?", privacy: .public) wght=\(variation?.doubleValue ?? -1)")
        } else {
            log.error("Body serif \(family, privacy: .public) unavailable (\(urls.count) fonts bundled); falling back to New York")
        }
    }

    /// The face's own line height (ascender + descender + line gap) at this size, for whichever font is in use.
    static func naturalLineHeight(size: Double, weight: Double = weight) -> Double {
        let key = "\(size)|\(weight)"
        if let cached = FontCache.lineHeights[key] { return cached }
        let font = nsFont(size: size, weight: weight)
            ?? NSFont.systemFont(ofSize: size).fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) }
            ?? NSFont.systemFont(ofSize: size)
        let height = Double(font.ascender - font.descender + font.leading)
        FontCache.lineHeights[key] = height
        return height
    }

    /// Resolving a variable-font descriptor is slow; fonts are looked up once per (size, weight, italic).
    private enum FontCache {
        nonisolated(unsafe) static var fonts: [String: NSFont?] = [:]
        nonisolated(unsafe) static var lineHeights: [String: Double] = [:]
        static let lock = NSLock()
    }

    static func nsFont(size: Double, weight: Double = weight, italic: Bool = false) -> NSFont? {
        let key = "\(size)|\(weight)|\(italic)"
        FontCache.lock.lock()
        defer { FontCache.lock.unlock() }
        if let cached = FontCache.fonts[key] { return cached }
        let font = makeFont(size: size, weight: weight, italic: italic)
        FontCache.fonts[key] = .some(font)
        return font
    }

    private static func makeFont(size: Double, weight: Double, italic: Bool) -> NSFont? {
        var attributes: [NSFontDescriptor.AttributeName: Any] = [
            .family: family,
            .variation: [wghtAxis: NSNumber(value: weight),
                         opszAxis: NSNumber(value: min(max(size, opticalSizes.lowerBound), opticalSizes.upperBound))],
        ]
        if italic { attributes[.traits] = [NSFontDescriptor.TraitKey.symbolic: NSFontDescriptor.SymbolicTraits.italic.rawValue] }
        guard let font = NSFont(descriptor: NSFontDescriptor(fontAttributes: attributes), size: size),
              font.familyName == family else { return nil }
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
    /// Secondary text (read threads, unselected sidebar items): fg softened toward bg, opaque so it stays warm.
    let fgSoft: Color
    /// Faint strokes and tracks (slider track, toggle ring): fg mostly blended into bg.
    let fgFaint: Color
    /// Hover fill for quiet buttons: bg deepened toward the warm shade.
    let hover: Color
    let alert: Color
    /// Starred threads: a warm honey yellow, softer in Dark Mode.
    let star: Color
    let colorScheme: ColorScheme
    /// Thread list cards: bg lifted just enough to read as a separate surface.
    let card: Color
    /// Hovered card / sidebar pill: a little lighter than a resting card.
    let cardHover: Color
    /// Selected card / sidebar pill: one step lighter than hover (paired with `outline`).
    let cardSelected: Color
    /// Hairline outline around the selected card or pill: bg pushed toward the warm shade, so it warms with Warmth.
    let outline: Color
    /// Text selection: a yellow highlighter (warmer at high Warmth); muted amber in dark mode.
    let highlight: Color
    /// Light warm tint over the (blurred) window behind the settings panel.
    let scrim: Color
    /// Settings' section list: the page tone, a touch deeper.
    let navTint: Color
    /// Paper grain tint: a warm brown in light, a warm tan in dark.
    let grainTint: NSColor
    /// Sender avatars: earthy inks that sit on the paper (terracotta, honey, sage, slate blue, plum, clay), warming
    /// with Warmth and dimmed in Dark Mode. Each sender keeps the same one.
    let avatarFills: [Color]
    /// Initials on an avatar: the paper tone in light, the reading text in dark.
    let avatarText: Color

    static let warmthRange: ClosedRange<Double> = 0...24

    /// Warmth as 0...1, clamped; anything not a number counts as the coolest setting.
    static func warmthFraction(_ warmth: Double) -> Double {
        guard warmth.isFinite else { return 0 }
        return (min(max(warmth, warmthRange.lowerBound), warmthRange.upperBound) - warmthRange.lowerBound)
            / (warmthRange.upperBound - warmthRange.lowerBound)
    }

    static func make(darkMode: Bool, warmth: Double) -> Palette {
        let t = warmthFraction(warmth)
        let (cool, warm) = darkMode ? (Stops.darkNeutral, Stops.darkWarm) : (Stops.lightCream, Stops.lightSepia)
        let fg = cool.fg.mix(warm.fg, t)
        let bg = cool.bg.mix(warm.bg, t)
        let tones = Tones(darkMode: darkMode, t: t)
        // Every tint is an opaque blend of bg/fg with a warm tone that itself follows warmth.
        // (Low-alpha fg or pure white over sepia reads gray.) The reading pane shares bg with the other panes.
        let lifted = bg.mix(tones.lift, darkMode ? liftedLiftDark : liftedLiftLight)
        return Palette(bg: bg.color,
                       paper: bg.color,
                       fg: fg.color,
                       muted: cool.muted.mix(warm.muted, t).color,
                       line: cool.line.mix(warm.line, t).color,
                       fgSoft: fg.mix(bg, 0.3).color,
                       fgFaint: fg.mix(bg, 0.6).color,
                       hover: bg.mix(tones.shade, darkMode ? 0.08 : 0.10).color,
                       alert: Color(hex: darkMode ? 0xD9705F : 0xC0392B),
                       // Honey yellow, a little deeper as Warmth rises; a dimmer amber in Dark Mode so it doesn't glow.
                       star: (darkMode ? RGB(0xC9963A).mix(RGB(0xB8842E), t) : RGB(0xD9A43A).mix(RGB(0xC98F2A), t)).color,
                       colorScheme: darkMode ? .dark : .light,
                       card: bg.mix(tones.lift, darkMode ? cardLiftDark : cardLiftLight).color,
                       cardHover: lifted.color,
                       cardSelected: bg.mix(tones.lift, darkMode ? selectedLiftDark : selectedLiftLight).color,
                       outline: outlineRGB(darkMode: darkMode, warmth: warmth).color,
                       highlight: (darkMode ? RGB(0x6E5A1F).mix(RGB(0x765617), t)
                                            : RGB(0xF6E38A).mix(RGB(0xF2D774), t)).color,
                       scrim: darkMode ? bg.mix(RGB(0x000000), 0.5).color.opacity(0.52)
                                       : bg.mix(tones.shade, 0.75).color.opacity(0.3),
                       navTint: darkMode ? bg.mix(RGB(0x000000), 0.18).color : bg.mix(tones.shade, 0.12).color,
                       grainTint: darkMode ? tones.lift.nsColor : RGB(0x6B4E2E).mix(tones.shade, 0.3).nsColor,
                       avatarFills: avatarInks.map { ink in
                           // Warmth pulls each ink a little toward the warm shade; Dark Mode sinks it into the page.
                           let warmed = ink.mix(tones.shade, 0.18 * t)
                           return (darkMode ? warmed.mix(bg, 0.42) : warmed.mix(bg, 0.12)).color
                       },
                       avatarText: darkMode ? fg.color : bg.color)
    }

    /// Sender avatar inks, in the same family as the alert red and the star's honey.
    private static let avatarInks: [RGB] = [
        RGB(0xB8654A), // terracotta
        RGB(0xC08F3A), // honey
        RGB(0x7D8F63), // sage
        RGB(0x667F96), // slate blue
        RGB(0x8E6681), // plum
        RGB(0x9C7656), // clay
    ]

    /// How far surfaces lift toward the warm-white (light) / warm-tan (dark) tone. Resting cards, then hover and
    /// selected (cards and sidebar pills) one step lighter. Light: +4% and +6.5% lightness; dark scaled to match.
    private static let cardLiftLight = 0.30
    private static let liftedLiftLight = 0.50
    private static let cardLiftDark = 0.052
    private static let liftedLiftDark = 0.082
    /// Selected sits one more step above hover (about +1% lightness).
    private static let selectedLiftLight = 0.62
    private static let selectedLiftDark = 0.10

    /// "#RRGGBB" of the resting card and the hover/selected fill, for logging.
    static func surfaceHexes(darkMode: Bool, warmth: Double) -> (card: String, lifted: String, selected: String) {
        let t = warmthFraction(warmth)
        let (cool, warm) = darkMode ? (Stops.darkNeutral, Stops.darkWarm) : (Stops.lightCream, Stops.lightSepia)
        let bg = cool.bg.mix(warm.bg, t)
        let tones = Tones(darkMode: darkMode, t: t)
        return (bg.mix(tones.lift, darkMode ? cardLiftDark : cardLiftLight).hex,
                bg.mix(tones.lift, darkMode ? liftedLiftDark : liftedLiftLight).hex,
                bg.mix(tones.lift, darkMode ? selectedLiftDark : selectedLiftLight).hex)
    }

    /// The selected-card outline, exposed as RGB so it can be logged.
    fileprivate static func outlineRGB(darkMode: Bool, warmth: Double) -> RGB {
        let t = warmthFraction(warmth)
        let (cool, warm) = darkMode ? (Stops.darkNeutral, Stops.darkWarm) : (Stops.lightCream, Stops.lightSepia)
        let bg = cool.bg.mix(warm.bg, t)
        let tones = Tones(darkMode: darkMode, t: t)
        return darkMode ? bg.mix(tones.shade, 0.14) : bg.mix(tones.shade, 0.22)
    }

    /// "#RRGGBB" of the outline, for checking that it warms with Warmth.
    static func outlineHex(darkMode: Bool, warmth: Double) -> String { outlineRGB(darkMode: darkMode, warmth: warmth).hex }

    /// Warm reference tones that move with warmth.
    /// shade: the color tints deepen toward (light: warm gray-brown -> amber brown; dark: warm tan -> amber tan).
    /// lift: what surfaces lighten toward (light: warm white -> cream; dark: the same tan, so lifted cards stay warm).
    private struct Tones {
        let shade: RGB
        let lift: RGB
        init(darkMode: Bool, t: Double) {
            if darkMode {
                shade = RGB(0x8C8275).mix(RGB(0xB08C5E), t)
                lift = shade
            } else {
                shade = RGB(0xA89A86).mix(RGB(0x9C7A4E), t)
                lift = RGB(0xFFFBF3).mix(RGB(0xFFF4DF), t)
            }
        }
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
    var nsColor: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }
    var hex: String {
        String(format: "#%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
    }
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
                        .fill(prominent ? (configuration.isPressed ? palette.fgSoft : palette.fg)
                                        : (hovering || configuration.isPressed ? palette.hover : .clear))
                )
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .animation(Motion.hover, value: hovering)
        }
    }
}

/// Small muted text button for the reading pane's control bar.
/// One chrome glyph. SF Symbols at the same point size don't look the same size (trash is tall, archivebox
/// squat, square.and.pencil sits low), so each gets its own point size and nudge, measured from its rendered ink:
/// every glyph's ink box has the same area (sqrt(w×h) ≈ `chromeGlyphVisualSize`) and its centre on the box centre.
enum ChromeGlyph {
    /// Measured at 14pt regular: ink width, height, and how far the ink centre sits below the box centre.
    private static let ink: [String: (w: CGFloat, h: CGFloat, dy: CGFloat)] = [
        "sidebar.left": (16, 13, 0),
        "arrow.clockwise": (12.75, 15, 0),
        "square.and.pencil": (14.75, 13.75, 0.62),
        // Its lid makes the box read high when centred: sit it ~0.5pt lower (bottom level with trash and star,
        // centres within 0.5pt).
        "archivebox": (13, 13, -0.55),
        "trash": (14, 16, 0),
        "arrowshape.turn.up.left": (15, 12.75, 0.12),
        // Two arrows: as wide as it needs, sized like its single sibling.
        "arrowshape.turn.up.left.2": (15, 12.75, 0.12),
        "arrowshape.turn.up.right": (15, 12.75, 0.12),
        "clock": (14, 14, 0),
        "star": (16.75, 15, 0),
        "star.fill": (16.75, 15, 0),
        "paperclip": (13, 15.25, -0.12),
    ]

    /// Rendered in the app at 2x, the first pass still came out 11.5-12.5: these are corrected from that measurement.
    private static let measuredTrim: [String: CGFloat] = [
        "archivebox": 12 / 12.49, "trash": 12 / 11.46, "square.and.pencil": 12 / 11.5, "arrow.clockwise": 12 / 11.68,
        "star": 12 / 11.25, "star.fill": 12 / 11.25,
    ]

    static func pointSize(_ name: String) -> CGFloat {
        guard let m = ink[name] else { return Theme.chromeGlyphVisualSize }
        let size = 14 * Theme.chromeGlyphVisualSize / (m.w * m.h).squareRoot() * (measuredTrim[name] ?? 1)
        return (size * 4).rounded() / 4
    }

    static func offsetY(_ name: String) -> CGFloat {
        guard let m = ink[name] else { return 0 }
        return -m.dy * pointSize(name) / 14
    }
}

struct ChromeIcon: View {
    let systemName: String
    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: ChromeGlyph.pointSize(systemName), weight: .regular))
            .offset(y: ChromeGlyph.offsetY(systemName))
    }
}

/// The chrome's square hit box: muted glyph, darker with a soft fill on hover.
struct ChromeIconButtonStyle: ButtonStyle {
    /// A fixed glyph colour (a filled star), instead of muted → ink on hover.
    var tint: Color? = nil
    func makeBody(configuration: Configuration) -> some View { IconBody(configuration: configuration, tint: tint) }

    private struct IconBody: View {
        let configuration: Configuration
        let tint: Color?
        @State private var hovering = false
        @Environment(\.palette) private var palette
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .foregroundStyle(tint ?? (hovering && isEnabled ? palette.fg : palette.muted))
                .opacity(isEnabled ? 1 : 0.4)
                .frame(width: Theme.chromeIconBox, height: Theme.chromeIconBox)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isEnabled && (hovering || configuration.isPressed) ? palette.hover : .clear)
                )
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .animation(Motion.hover, value: hovering)
        }
    }
}

/// A quiet SF Symbol button in the chrome style (refresh, compose, archive, reply…), with its tooltip.
struct QuietIconButton: View {
    let systemName: String
    let label: String
    var shortcut: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) { ChromeIcon(systemName: systemName) }
        .buttonStyle(ChromeIconButtonStyle())
        .focusable(false)
        .help(shortcut.map { "\(label) (\($0))" } ?? label)
        .accessibilityLabel(label)
    }
}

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
                    .overlay(Circle().strokeBorder(isOn ? palette.fgSoft : palette.fgFaint, lineWidth: 1))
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
                    Capsule().fill(palette.fgFaint).frame(height: 1)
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

/// A clip that only bites at the bottom: it reaches `bleed` beyond the top and sides.
struct BottomClip: Shape {
    let bleed: CGFloat
    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX - bleed, y: rect.minY - bleed, width: rect.width + bleed * 2, height: rect.height + bleed))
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
            // Clipped at the bottom only (that's what the reveal needs): hover squares and the like that reach a
            // little above or beside the content (a message's header icons) aren't cut off.
            .clipShape(BottomClip(bleed: Theme.chromeIconBox))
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
    var trailingInset: CGFloat = Theme.chromeTrailingInset
    /// Fixed vertical center for the controls; nil centers them on the traffic lights.
    var centerY: CGFloat? = nil
    @ViewBuilder let trailing: Trailing
    @Environment(\.trafficLightCenterY) private var trafficLightCenterY

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            trailing
                .frame(height: Theme.chromeControlHeight)
        }
        .padding(.trailing, trailingInset)
        .frame(height: Theme.chromeBarHeight, alignment: .top)
        // Center the controls on the traffic lights' measured center.
        .offset(y: (centerY ?? trafficLightCenterY) - Theme.chromeControlHeight / 2)
        .frame(height: Theme.chromeBarHeight, alignment: .top)
        .background(WindowDragArea())
    }
}

extension EnvironmentValues {
    /// The reading column's side margins (narrower in a small window).
    @Entry var readingMargin: CGFloat = Theme.readingHorizontalMargin
    /// Vertical center of the window's traffic lights, measured from the top of the content (points).
    @Entry var trafficLightCenterY: CGFloat = 20
    /// Right edge of the traffic lights (zoom button), from the window's left edge (points).
    @Entry var trafficLightMaxX: CGFloat = 62
}

/// Reads the close button's position once the view is in a window and reports its center (from the top).
struct TrafficLightReader: NSViewRepresentable {
    /// (center of the buttons from the top, right edge of the zoom button from the left)
    let onChange: (CGFloat, CGFloat) -> Void
    private static let log = Logger(subsystem: "com.papertiger.loveletter", category: "Chrome")

    func makeNSView(context: Context) -> NSView {
        let view = ReaderView()
        view.onWindow = { window in
            // In full screen the buttons hide (and move): keep the windowed position so the icon line stays put.
            guard !window.styleMask.contains(.fullScreen),
                  let button = window.standardWindowButton(.closeButton),
                  let content = window.contentView else { return }
            let rect = button.convert(button.bounds, to: nil)
            let fromTop = (content.bounds.height - rect.midY).rounded()
            let zoom = window.standardWindowButton(.zoomButton).map { $0.convert($0.bounds, to: nil) } ?? rect
            Self.log.notice("Traffic lights midY from top: \(fromTop), right edge \(zoom.maxX) (close button \(NSStringFromRect(rect), privacy: .public))")
            onChange(fromTop, zoom.maxX)
        }
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class ReaderView: NSView {
        var onWindow: ((NSWindow) -> Void)?
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            // The title bar buttons settle after the first layout pass; read now, shortly after, and on resize.
            DispatchQueue.main.async { [weak self] in self?.onWindow?(window) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.onWindow?(window) }
            for name in [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    self?.onWindow?(window)
                })
            }
        }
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
        ChromeIcon(systemName: systemName)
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
    /// Card / pill states: resting fill, a slightly lighter fill on hover, a lighter one still when selected.
    /// No outlines, no shadows.
    func cardSurface(isSelected: Bool, isHovered: Bool, restingFill: Color, cornerRadius: CGFloat,
                     palette: Palette) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return background(
            shape
                .fill(isSelected ? palette.cardSelected : isHovered ? palette.cardHover : restingFill)
        )
    }
}

extension View {
    /// In-window panel surface: the selected-card fill and warm outline, rounded, no shadow.
    func panelSurface(_ palette: Palette, radius: CGFloat = Theme.panelRadius, fill: Color? = nil) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(shape.fill(fill ?? palette.cardSelected))
            .overlay(shape.strokeBorder(palette.outline, lineWidth: 1))
    }
}

/// A chrome glyph that turns into an X while its panel is open: crossfade with a slight rotation.
struct MorphingGlyph<Closed: View>: View {
    let isOpen: Bool
    @ViewBuilder let closed: Closed
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            closed
                .opacity(isOpen ? 0 : 1)
                .rotationEffect(.degrees(isOpen || reduceMotion ? 0 : 0) + .degrees(isOpen && !reduceMotion ? 45 : 0))
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .medium))
                .opacity(isOpen ? 1 : 0)
                .rotationEffect(.degrees(isOpen || reduceMotion ? 0 : -45))
        }
        .animation(Motion.flow(reduceMotion), value: isOpen)
    }
}

/// Invisible button that closes the open panel on Esc.
struct PanelEscapeCatcher: View {
    let close: () -> Void
    var body: some View {
        Button("Close", action: close)
            .keyboardShortcut(.cancelAction)
            .frame(width: 0, height: 0)
            .opacity(0)
            .accessibilityHidden(true)
    }
}

extension NSAttributedString.Key {
    /// Composer styling flags, kept alongside the font so bold/italic survive text size changes.
    static let llBold = NSAttributedString.Key("LLBold")
    static let llItalic = NSAttributedString.Key("LLItalic")
    /// The signature: muted, and not counted as written text.
    static let llQuiet = NSAttributedString.Key("LLQuiet")
    /// An inline picture's file (on its attachment character).
    static let llImage = NSAttributedString.Key("LLImage")
}

extension Color {
    /// "#RRGGBB" for CSS.
    var cssHex: String {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return "#000000" }
        return String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()),
                      Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }
}

extension AppModel.TriageAction {
    /// Its icon (swipes, the subject line).
    var symbol: String {
        switch self {
        case .archive: "archivebox"
        case .moveToInbox: "tray.and.arrow.down"
        case .trash, .deleteForever: "trash"
        case .restore: "arrow.uturn.backward"
        case .spam: "nosign"
        case .notSpam: "tray.and.arrow.down"
        }
    }
}

/// How the window's width is shared out (Side by side): the email keeps at least `readingMin` plus margins; the card
/// list gives up width first (down to `listMin`), then the sidebar steps aside. The reading pane reaches back under
/// the cards' right inset and the gutter so the email sits centred between the cards and the window edge.
struct PaneLayout: Equatable {
    static let readingMin: CGFloat = 450
    static let marginMin: CGFloat = 32
    static let marginMax: CGFloat = Theme.readingHorizontalMargin
    static let listMin: CGFloat = 280
    static let listMax: CGFloat = Theme.listWidth
    /// The list's right inset and the gutter: empty space the reading pane may use (never over a row's hover fill).
    static let overlap: CGFloat = Theme.ruledListTrailing + Theme.paneGutter
    static let sidebarSpace: CGFloat = Theme.sidebarWidth + Theme.paneGutter
    /// The narrowest pane that still fits the minimum email width with its margins.
    static let paneMin: CGFloat = readingMin + 2 * marginMin - overlap
    /// Sidebar hidden, list at its narrowest, email at its narrowest.
    static let windowMin: CGFloat = listMin + Theme.paneGutter + paneMin
    /// The window's shortest height.
    static let windowMinHeight: CGFloat = 560

    var sidebarAutoHidden: Bool
    var listWidth: CGFloat
    /// The reading pane's width, including the space it reaches back into.
    var paneWidth: CGFloat
    var readingMargin: CGFloat

    static func compute(width: CGFloat, sidebarWanted: Bool) -> PaneLayout {
        let autoHide = sidebarWanted && width - sidebarSpace - Theme.paneGutter - listMin < paneMin
        let available = width - (sidebarWanted && !autoHide ? sidebarSpace : 0)
        let list = min(max(available - Theme.paneGutter - paneMin, listMin), listMax)
        let pane = available - list - Theme.paneGutter + overlap
        let margin = min(max((pane - readingMin) / 2, marginMin), marginMax)
        return PaneLayout(sidebarAutoHidden: autoHide, listWidth: list.rounded(), paneWidth: pane, readingMargin: margin.rounded())
    }

    /// List layout: just the margins (the email has the whole area).
    static func margin(forArea width: CGFloat) -> CGFloat {
        min(max((width - readingMin) / 2, marginMin), marginMax).rounded()
    }
}

extension Color {
    /// 0xRRGGBB, sRGB.
    init(rgb: UInt32) {
        self.init(.sRGB, red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255,
                  blue: Double(rgb & 0xFF) / 255, opacity: 1)
    }
}

extension View {
    /// Places a column's heading in the shared header band: its first baseline on the band's baseline, the band's
    /// height fixed, so the column's content starts on the shared content line.
    func headerBand(bodySize: Double) -> some View {
        alignmentGuide(.top) { $0[.firstTextBaseline] - Theme.headerBaselineInBand(bodySize: bodySize) }
            .frame(maxWidth: .infinity, minHeight: Theme.headerBandHeight(bodySize: bodySize),
                   maxHeight: Theme.headerBandHeight(bodySize: bodySize), alignment: .topLeading)
    }
}
