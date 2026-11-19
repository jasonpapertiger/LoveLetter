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
    /// Centred popups: Settings, Mark Spam, the Trash card.
    static let popup: CGFloat = Theme.settingsRadius
}

/// Lines. The app avoids rules; where one is needed it is a single hairline in the warm outline colour.
enum Line {
    static let hairline: CGFloat = 1
    /// A settings group's outline, over the palette's outline colour.
    static let groupOpacity: Double = Theme.settingsGroupLineOpacity
}

/// Interface type (Geist; system sans without it). Reading text is Source Serif 4 (Theme.bodySerif).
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
}

/// SF Symbol sizes for small inline glyphs (chrome icons use ChromeIcon, sized optically by ChromeGlyph).
enum Glyph {
    static let tiny: CGFloat = 8
    static let mini: CGFloat = 9
    static let small: CGFloat = 10
    static let compact: CGFloat = 11
    static let regular: CGFloat = 12
}

/// Elevation: there is none. Surfaces separate by tone (Palette.card, cardHover, cardSelected) and by space,
/// never by shadow. Popups soften the window behind them instead (Palette.scrim plus a blur).
enum Elevation {}
