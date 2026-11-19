import SwiftUI

// LoveLetter's design tokens: the named values every view uses. Colours, motion and the larger layout measures
// live in Theme.swift (Palette, Motion, PaneLayout and the reading measures); this file names the small,
// everywhere values: spacing, radii, lines, type and glyph sizes. See DESIGN.md for the rules.

/// Spacing. The rhythm is 4pt, with 2pt half-steps for tight optical spacing (the app's real values).
enum Space {
    static let none: CGFloat = 0
    static let hair: CGFloat = 1
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let sm: CGFloat = 6
    static let s: CGFloat = 8
    static let ms: CGFloat = 10
    static let m: CGFloat = 12
    static let ml: CGFloat = 14
    static let l: CGFloat = 16
    static let lx: CGFloat = 18
    static let xl: CGFloat = 20
    static let xxl: CGFloat = 24
    static let x3l: CGFloat = 28
    static let x4l: CGFloat = 32
}

/// Corner radii (continuous corners everywhere).
enum Radius {
    /// List-row hover fill, sidebar pills.
    static let pill: CGFloat = Theme.pillRadius
    /// Thread cards, settings groups.
    static let card: CGFloat = Theme.cardRadius
    /// Small in-window panels ("Aa").
    static let panel: CGFloat = Theme.panelRadius
    /// A card inside a card (an open message's surface, its collapsed line).
    static let cardInner: CGFloat = Theme.cardRadius - Space.xxs
    /// Miniatures (the Settings layout preview's cards).
    static let thumb: CGFloat = 3
    /// Keycaps in the shortcuts list.
    static let key: CGFloat = 5
    /// Centred popups: Settings, Mark Spam, the Trash card.
    static let popup: CGFloat = Theme.settingsRadius
}

/// Lines. The app avoids rules; where one is needed it is a single hairline in the warm outline colour.
enum Line {
    static let hairline: CGFloat = 1
    /// A settings group's outline, over the palette's outline colour.
    static let groupOpacity: Double = Theme.settingsGroupLineOpacity
    /// A selected swatch's ring.
    static let ring: CGFloat = 1.25
    /// The ⌘R refresh shimmer.
    static let shimmer: CGFloat = 1.5
    /// The knock-out ring behind a badge on a glyph.
    static let badgeKnockout: CGFloat = 1
    /// A read row's account ring (All accounts).
    static let accountRing: CGFloat = 1.25
}

/// Interface type: SF Pro (the system font). Reading text is Source Serif 4 (Theme.bodySerif). Two families, no more.
enum TypeScale {
    /// Controls, settings, most chrome text: 13.
    static let ui = Theme.font(13)
    static let uiMedium = Theme.font(13, .medium)
    /// Dates, counts, secondary lines: 12.
    static let caption = Theme.font(12)
    /// Fine print: 11.
    static let small = Theme.font(11)
    /// Tags ("Demo"): 10 medium.
    static let tag = Theme.font(10, .medium)
    /// A keycap's label in the shortcuts list.
    static let key = Theme.font(11, .medium)
    /// The composer's "B" (bold) button.
    static let captionBold = Theme.font(12, .bold)
}

/// SF Symbol sizes for small inline glyphs (chrome icons use ChromeIcon, sized optically by ChromeGlyph).
enum Glyph {
    static let tiny: CGFloat = 8
    static let mini: CGFloat = 9
    static let small: CGFloat = 10
    static let compact: CGFloat = 11
    static let regular: CGFloat = 12
}

/// Dots: the n/p focus mark, the sidebar's account mark and a collapsed message's unread mark (small); the new-mail
/// dot and Settings' account dot (mark).
enum Dot {
    static let small: CGFloat = 6
    static let mark: CGFloat = Theme.unreadDotSize
    /// How small the new-mail dot shrinks as it fades out.
    static let collapsedScale: CGFloat = 0.3
}

/// Control sizes: segmented choices and chips (24), the Sync limit row (26), menu rows and attachment pills (32),
/// and the chrome's icon box (28).
enum Control {
    static let height: CGFloat = 24
    static let segmentRow: CGFloat = 26
    static let iconBox: CGFloat = Theme.chromeIconBox
    static let rowHeight: CGFloat = 32
    /// A keycap in the shortcuts list (its height, and its narrowest width).
    static let keycap: CGFloat = 20
    /// A recipient chip in To / Cc.
    static let chip: CGFloat = 22
    /// The small avatar in a recipient suggestion.
    static let suggestionAvatar: CGFloat = 20
}

/// Named opacities (colours themselves live in Palette).
enum Tone {
    /// Draft markers in the list.
    static let marker: Double = 0.9
    /// List rows: the sender a step below full ink, the preview and message count well below the muted tone.
    static let sender: Double = 0.85
    static let preview: Double = 0.78
    static let count: Double = 0.7
    /// A tinted text button at rest (it goes full strength on hover).
    static let tintRest: Double = 0.85
    /// A collapsed message line at rest, over its card tone.
    static let hoverFill: Double = 0.6
    /// The refresh shimmer's light.
    static let shimmer: Double = 0.45
    /// Disabled controls; pressed controls.
    static let disabled: Double = 0.45
    /// The main action when it can't be used yet (Send with no recipient): dimmed, still readable.
    static let dimmed: Double = 0.55
    /// A read row's account ring: the account colour, quieter than an unread dot.
    static let accountRing: Double = 0.55
    static let pressed: Double = 0.7
    /// A selected swatch's ring.
    static let ring: Double = 0.5
    /// The Settings layout preview's bars.
    static let previewBar: Double = 0.14
    static let previewBarStrong: Double = 0.28
    /// Not visual: keeps a transparent area clickable (SwiftUI ignores fully clear fills for hit testing).
    static let invisibleHitArea: Double = 0.001
}

/// Settings forms: a fixed column of small labels, values on one edge to their right.
enum Form {
    static let labelWidth: CGFloat = 104
    static let rowSpacing: CGFloat = Space.m
    /// A field's underline: none at rest, faint on hover, the warm line on focus.
    static let hoverLine: Double = 0.45
    static let focusLine: Double = 1
}

/// The small on/off switch: track and knob.
enum Switch {
    static let width: CGFloat = 26
    static let height: CGFloat = 15
    static let knob: CGFloat = 11
}

/// Fixed widths that aren't part of the pane layout.
enum Width {
    /// Centred popups: Mark Spam, the Trash card (Theme.popupWidth); Remove account (compact).
    static let popupCompact: CGFloat = 340
    /// The sign-in column and the floating reading-settings panel.
    static let column: CGFloat = 300
    /// The composer's link field.
    static let linkField: CGFloat = 180
    /// The composer's "To" / "Cc" label column.
    static let fieldLabel: CGFloat = 22
    /// A Mark Spam row's icon column.
    static let menuIcon: CGFloat = 20
    /// The recipient suggestions panel under a To / Cc field.
    static let suggestions: CGFloat = 340
    /// The narrowest the typing area beside recipient chips gets before it wraps to its own line.
    static let recipientInput: CGFloat = 120
}

/// Elevation: there is none. Surfaces separate by tone (Palette.card, cardHover, cardSelected) and by space,
/// never by shadow. Popups soften the window behind them instead (Palette.scrim plus a blur).
enum Elevation {}
