import SwiftData
import SwiftUI

/// Settings, centered over a dimmed window: quiet section list on the left, the section on the right.
struct SettingsPanel: View {
    let close: () -> Void
    /// Room the window leaves for the panel.
    let available: CGSize
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Fixed size for every section; shrinks only when the window is too small.
    private var size: CGSize {
        let scale = min(1, available.width / Theme.settingsSize.width, available.height / Theme.settingsSize.height)
        return CGSize(width: Theme.settingsSize.width * scale, height: Theme.settingsSize.height * scale)
    }

    var body: some View {
        // Two tones, no rule: the section list on a slightly deeper tint, the content on the page tone.
        HStack(alignment: .top, spacing: Space.none) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                ForEach(AppModel.SettingsSection.allCases) { section in
                    SidebarRow(title: section.title, count: 0, isSelected: model.settingsSection == section) {
                        withAnimation(Motion.flow(reduceMotion)) { model.settingsSection = section }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.settingsNavInset)
            .padding(.top, Theme.settingsTopInset)
            .frame(width: Theme.settingsNavWidth)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(palette.navTint)

            ScrollView {
                Group {
                    switch model.settingsSection {
                    case .accounts: AccountsSettings()
                    case .layout: LayoutSettings()
                    case .privacy: PrivacySettings()
                    case .shortcuts: ShortcutsLegend()
                    case .about: AboutSettings()
                    }
                }
                .id(model.settingsSection)
                .transition(.opacity)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.settingsContentInset)
                #if DEBUG
                .modifier(LayoutProbe.FrameLogger(name: "settingsContent"))
                #endif
            }
            .scrollIndicators(.never)
            // If a small window still can't fit a section, it fades out at the bottom instead of being cut.
            .mask(
                VStack(spacing: Space.none) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: Theme.settingsFadeHeight)
                }
            )
        }
        .frame(width: size.width, height: size.height)
        .overlay(alignment: .topTrailing) {
            Button(action: close) { Image(systemName: "xmark").font(.system(size: Glyph.compact, weight: .medium)) }
                .buttonStyle(ReaderControlButtonStyle())
                .help("Close (Esc)")
                .accessibilityLabel("Close settings")
                .padding(Theme.settingsCloseInset)
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.settingsRadius, style: .continuous))
        .animation(Motion.gentle(reduceMotion), value: model.settingsSection)
    }
}

struct SettingsHeading: View {
    let text: String
    @Environment(\.palette) private var palette
    var body: some View {
        Text(text)
            .font(Theme.settingsTitle)
            .foregroundStyle(palette.fg)
            // The caption under it sits close (12): headings carry their own gap, so nothing pulls up.
            .padding(.bottom, Space.m)
    }
}

/// Accounts: each signed-in account (muted "Demo" tag for demo ones), Remove on hover with confirmation, Add account.
struct AccountsSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Query(sort: \MailAccount.addedAt) private var accounts: [MailAccount]
    @State private var pendingRemoval: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.none) {
            SettingsHeading(text: "Accounts")
            Text("Your name is what people see when you write to them.")
                .font(TypeScale.ui)
                .foregroundStyle(palette.muted)
                .padding(.bottom, Space.l)
            VStack(alignment: .leading, spacing: Theme.accountGroupSpacing) {
                ForEach(accounts) { account in
                    AccountSettingsRow(account: account) { pendingRemoval = account.email }
                }
            }
            Button { model.addAccount() } label: {
                HStack(spacing: Space.none) {
                    Image(systemName: "plus").font(.system(size: Glyph.compact, weight: .medium))
                        .frame(width: Theme.accountContentIndent, alignment: .leading)
                    Text("Add account")
                }
            }
            .buttonStyle(QuietTextButtonStyle())
            .disabled(model.isSigningIn)
            .padding(.top, Theme.accountGroupSpacing)
            QuietCheck(title: "Show demo accounts", isOn: model.showsDemoAccounts) {
                withAnimation(Motion.gentle()) { model.setShowsDemoAccounts(!model.showsDemoAccounts) }
            }
            .padding(.top, Space.x4l)
            SyncLimitPicker()
                .padding(.top, Space.x3l)
        }
        .overlay {
            if let email = pendingRemoval {
                RemoveAccountCard(title: model.accountTitle(email)) {
                    withAnimation(Motion.flow()) { model.removeAccount(email); pendingRemoval = nil }
                } cancel: {
                    withAnimation(Motion.flow()) { pendingRemoval = nil }
                }
                .transition(Motion.panel(false, anchor: .center))
            }
        }
        .animation(Motion.flow(), value: pendingRemoval)
    }
}

/// Every shortcut: what it does on the left, its keys at the row's end, each key its own small keycap (a combo is
/// one cap; alternatives read "J or ↓"). Two balanced columns; the swipe gestures in a quiet line at the foot.
struct ShortcutsLegend: View {
    @Environment(\.palette) private var palette

    struct Row {
        let action: String
        /// Each entry is one keycap; more than one are alternatives.
        let keys: [String]
    }

    static let groups: [(String, [Row])] = [
        ("Moving around", [
            Row(action: "Next", keys: ["J", "\u{2193}"]),
            Row(action: "Previous", keys: ["K", "\u{2191}"]),
            Row(action: "Open", keys: ["\u{21A9}", "O"]),
            Row(action: "Inbox or Pitches", keys: ["Tab"]),
            Row(action: "Account", keys: ["\u{2318}0\u{2013}9"]),
            Row(action: "Sidebar", keys: ["\u{2303}\u{2318}S"]),
            Row(action: "Refresh", keys: ["\u{2318}R"]),
            Row(action: "Settings", keys: ["\u{2318},"]),
            Row(action: "This list", keys: ["?"]),
        ]),
        ("Writing", [
            Row(action: "New message", keys: ["C", "\u{2318}N"]),
            Row(action: "Reply", keys: ["R"]),
            Row(action: "Reply all", keys: ["A"]),
            Row(action: "Forward", keys: ["F"]),
            Row(action: "Send", keys: ["\u{2318}\u{21A9}"]),
            Row(action: "Bold", keys: ["\u{2318}B"]),
            Row(action: "Italic", keys: ["\u{2318}I"]),
            Row(action: "Link", keys: ["\u{2318}K"]),
            Row(action: "Close, keep the draft", keys: ["Esc"]),
        ]),
        ("Triage", [
            Row(action: "Archive", keys: ["E"]),
            Row(action: "Delete", keys: ["#"]),
            Row(action: "Star", keys: ["S"]),
            Row(action: "Read or unread", keys: ["U"]),
            Row(action: "Mark spam", keys: ["\u{2318}!", "!"]),
            Row(action: "Pitch, or not", keys: ["\u{21E7}P"]),
            Row(action: "Undo", keys: ["\u{2318}Z"]),
        ]),
        ("Conversation", [
            Row(action: "Next message", keys: ["N"]),
            Row(action: "Previous message", keys: ["P"]),
            Row(action: "Open or close it", keys: ["\u{21A9}", "Space"]),
            Row(action: "Open or close all", keys: ["\u{21E7}E"]),
            Row(action: "Close the email", keys: ["Esc"]),
        ]),
        ("Reading", [
            Row(action: "Bigger text", keys: ["\u{2318}+"]),
            Row(action: "Smaller text", keys: ["\u{2318}\u{2212}"]),
            Row(action: "Dark mode", keys: ["\u{21E7}\u{2318}D"]),
            Row(action: "Search", keys: ["/", "\u{2318}F"]),
        ]),
    ]

    /// Moving around and Writing on the left (18 rows); Triage, Conversation and Reading on the right (16 rows and
    /// one more heading): about the same height.
    private static let leftGroups: Set<String> = ["Moving around", "Writing"]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.none) {
            SettingsHeading(text: "Keyboard shortcuts")
            HStack(alignment: .top, spacing: Theme.shortcutColumnGap) {
                column(Self.groups.filter { Self.leftGroups.contains($0.0) })
                column(Self.groups.filter { !Self.leftGroups.contains($0.0) })
            }
            Text("Swipe a conversation right to archive it, left to delete it. \u{2325}-click a message to open them all.")
                .font(TypeScale.caption)
                .foregroundStyle(palette.muted)
                .padding(.top, Space.xxl)
        }
    }

    private func column(_ groups: [(String, [Row])]) -> some View {
        VStack(alignment: .leading, spacing: Theme.shortcutGroupGap) {
            ForEach(groups, id: \.0) { group in
                VStack(alignment: .leading, spacing: Space.none) {
                    Text(group.0)
                        .font(TypeScale.caption)
                        .foregroundStyle(palette.muted)
                        .padding(.bottom, Space.xs)
                    ForEach(group.1, id: \.action) { row in
                        HStack(spacing: Space.s) {
                            Text(row.action).font(TypeScale.ui).foregroundStyle(palette.fg).lineLimit(1)
                            Spacer(minLength: Space.s)
                            ForEach(Array(row.keys.enumerated()), id: \.offset) { index, key in
                                if index > 0 { Text("or").font(TypeScale.small).foregroundStyle(palette.muted) }
                                KeyCap(text: key)
                            }
                        }
                        .frame(height: Theme.shortcutRowHeight)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One key (or one combo, "⌘N"): a small cap with a faint warm outline, no fill.
struct KeyCap: View {
    let text: String
    @Environment(\.palette) private var palette

    var body: some View {
        Text(text)
            .font(TypeScale.key)
            .monospacedDigit()
            .foregroundStyle(palette.fg)
            .padding(.horizontal, Space.sm)
            .frame(minWidth: Control.keycap, minHeight: Control.keycap, maxHeight: Control.keycap)
            .overlay(RoundedRectangle(cornerRadius: Radius.key, style: .continuous)
                .strokeBorder(palette.outline, lineWidth: Line.hairline))
    }
}

struct AboutSettings: View {
    @Environment(\.palette) private var palette

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "Version \(short) (\(build))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("LoveLetter")
                .font(Theme.settingsTitle)
                .foregroundStyle(palette.fg)
            Text(version)
                .font(TypeScale.ui)
                .foregroundStyle(palette.muted)
            Text("Mail, made for reading.")
                .font(TypeScale.ui)
                .foregroundStyle(palette.muted)
                .padding(.top, Space.s)
        }
    }
}

/// One account: an inline, boxless name field ("Your name"), the address muted, a Demo tag, Remove on hover.
struct AccountSettingsRow: View {
    let account: MailAccount
    let onRemove: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var title: String { account.nickname.isEmpty ? account.email : account.nickname }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            header
            // A quiet form: small labels in a fixed column, every value on one edge.
            VStack(alignment: .leading, spacing: Form.rowSpacing) {
                row("Account name") {
                    FormField(text: account.nickname, placeholder: "Work email") { model.setNickname($0, for: account.email) }
                        .accessibilityLabel("Account name for \(account.email)")
                }
                row("Your name") {
                    FormField(text: account.displayName, placeholder: "Shown to recipients") {
                        model.setDisplayName($0, for: account.email)
                    }
                    .accessibilityLabel("Name shown to recipients for \(account.email)")
                }
                row("Color") { AccountColorPicker(email: account.email) }
                row("Signature") {
                    VStack(alignment: .leading, spacing: Space.s) {
                        QuietSwitch(title: DemoData.isDemo(account.email) ? "Include signature" : "Include Gmail signature",
                                    isOn: account.includesSignature) {
                            withAnimation(Motion.gentle(reduceMotion)) {
                                model.setIncludesSignature(!account.includesSignature, for: account.email)
                            }
                        }
                        if account.includesSignature, !account.signature.isEmpty {
                            Text(account.signature)
                                .font(TypeScale.caption)
                                .foregroundStyle(palette.muted)
                                .lineLimit(3)
                                .transition(.opacity)
                        }
                    }
                }
            }
            .opacity(account.isHidden ? Theme.hiddenAccountOpacity : 1)
            .allowsHitTesting(!account.isHidden)
        }
        .settingsGroup(palette)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .animation(Motion.gentle(reduceMotion), value: account.isHidden)
    }

    /// The account's colour, its name in the heading serif, its address muted beneath; hide and remove on hover.
    private var header: some View {
        HStack(alignment: .top, spacing: Space.none) {
            Circle()
                .fill(Theme.accountColor(model.accountColorIndex(account.email), dark: palette.colorScheme == .dark))
                .frame(width: Dot.mark, height: Dot.mark)
                .padding(.top, Theme.accountTitleDotTop)
                .frame(width: Theme.accountContentIndent, alignment: .leading)
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    Text(title)
                        .font(Theme.bodySerif(size: Theme.accountTitleSize, weight: BodySerif.headingWeight))
                        .foregroundStyle(palette.fg)
                        .lineLimit(1)
                    if DemoData.isDemo(account.email) { Tag(text: "Demo") }
                }
                if !account.nickname.isEmpty {
                    Text(account.email).font(TypeScale.small).foregroundStyle(palette.muted).lineLimit(1)
                }
            }
            .opacity(account.isHidden ? Theme.hiddenAccountOpacity : 1)
            Spacer(minLength: Space.s)
            // Revealed on hover (always reachable from the keyboard); a hidden account keeps its eye showing.
            HStack(spacing: Space.none) {
                Button { withAnimation(Motion.flow(reduceMotion)) { model.setHidden(!account.isHidden, for: account.email) } } label: {
                    ChromeIcon(systemName: account.isHidden ? "eye.slash" : "eye")
                }
                .buttonStyle(ChromeIconButtonStyle())
                .opacity(hovering || account.isHidden ? 1 : 0)
                .help(account.isHidden ? "Show this account" : "Hide this account (it stays signed in)")
                .accessibilityLabel(account.isHidden ? "Show \(account.email)" : "Hide \(account.email)")
                Button(action: onRemove) { ChromeIcon(systemName: "trash") }
                    .buttonStyle(ChromeIconButtonStyle())
                    .opacity(hovering ? 1 : 0)
                    .help("Remove this account")
                    .accessibilityLabel("Remove \(account.email)")
            }
            .padding(.top, -Theme.accountIconsLift)
        }
    }

    private func row<Value: View>(_ label: String, @ViewBuilder value: () -> Value) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.none) {
            Text(label)
                .font(TypeScale.caption)
                .foregroundStyle(palette.muted)
                .frame(width: Form.labelWidth, alignment: .leading)
            value()
        }
        .padding(.leading, Theme.accountContentIndent)
    }
}

/// A quiet on/off line: a small circle that fills when on, and its label.
struct QuietCheck: View {
    let title: String
    let isOn: Bool
    let toggle: () -> Void
    @Environment(\.palette) private var palette
    @State private var hovering = false

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: Space.sm) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: Glyph.regular))
                    .foregroundStyle(isOn ? palette.fg : palette.muted)
                Text(title)
                    .font(TypeScale.ui)
                    .foregroundStyle(hovering ? palette.fg : palette.muted)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Layout: side by side (list beside the email) or a stacked list that opens emails over it.
struct LayoutSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Space.none) {
            SettingsHeading(text: "Layout")
            Text("How the list and your email share the window.")
                .font(TypeScale.ui)
                .foregroundStyle(palette.muted)
                .padding(.bottom, Space.xxl)
            HStack(alignment: .top, spacing: Theme.layoutTileGap) {
                tile(.sideBySide, title: "Side by side", caption: "The list beside the email.")
                tile(.list, title: "List", caption: "A stacked list; emails open full width.")
            }
            QuietCheck(title: "Warm up newsletters", isOn: model.warmsNewsletters) {
                withAnimation(Motion.gentle(reduceMotion)) { model.setWarmsNewsletters(!model.warmsNewsletters) }
            }
            .padding(.top, Space.x3l)
            QuietCheck(title: "Show sender avatars", isOn: model.showsAvatars) {
                withAnimation(Motion.gentle(reduceMotion)) { model.setShowsAvatars(!model.showsAvatars) }
            }
            .padding(.top, Space.ms)
            QuietCheck(title: "Show unread count on the Dock icon", isOn: model.showsDockBadge) {
                withAnimation(Motion.gentle(reduceMotion)) { model.setShowsDockBadge(!model.showsDockBadge) }
            }
            .padding(.top, Space.ms)
            Text("Account counts").font(TypeScale.uiMedium).foregroundStyle(palette.fg)
                .padding(.top, Space.x3l)
                .padding(.bottom, Space.s)
            HStack(spacing: Space.sm) {
                ForEach(AppModel.AccountCountStyle.allCases, id: \.self) { style in
                    let selected = model.accountCountStyle == style
                    Button(style == .unread ? "Unread" : "Inbox total") {
                        withAnimation(Motion.gentle(reduceMotion)) { model.setAccountCountStyle(style) }
                    }
                    .buttonStyle(.plain)
                    .font(TypeScale.ui)
                    .foregroundStyle(selected ? palette.fg : palette.muted)
                    .padding(.horizontal, Space.ms)
                    .frame(height: Control.height)
                    .background(Capsule().fill(selected ? palette.cardSelected : .clear))
                    .contentShape(Capsule())
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            Text("The number beside each account in the picker. Pitches aren\u{2019}t counted.")
                .font(TypeScale.caption)
                .foregroundStyle(palette.muted)
                .padding(.top, Space.xs)
        }
    }

    private func tile(_ layout: AppModel.Layout, title: String, caption: String) -> some View {
        let selected = model.layout == layout
        return Button {
            withAnimation(Motion.flow(reduceMotion)) { model.layout = layout }
        } label: {
            VStack(alignment: .leading, spacing: Space.ms) {
                LayoutIllustration(layout: layout, selected: selected)
                    .frame(width: Theme.layoutTileSize.width, height: Theme.layoutTileSize.height)
                HStack(spacing: Space.sm) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: Glyph.regular))
                        .foregroundStyle(selected ? palette.fg : palette.muted)
                    Text(title).font(TypeScale.uiMedium).foregroundStyle(palette.fg)
                }
                Text(caption).font(Theme.caption).foregroundStyle(palette.muted)
            }
            .frame(width: Theme.layoutTileSize.width, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A small drawing of a layout: the sidebar, the cards and (side by side) the reading page.
struct LayoutIllustration: View {
    let layout: AppModel.Layout
    let selected: Bool
    @Environment(\.palette) private var palette

    var body: some View {
        GeometryReader { geometry in
            let w = geometry.size.width, h = geometry.size.height
            let P = LayoutPreview.self
            let inset = P.inset, sidebar = w * P.sidebarShare
            let bar = palette.fg.opacity(Tone.previewBar)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .fill(selected ? palette.cardSelected : palette.card)
                // Sidebar lines
                VStack(alignment: .leading, spacing: P.lineGap) {
                    ForEach(0..<P.sidebarLines, id: \.self) { _ in
                        Capsule().fill(bar).frame(width: sidebar - inset, height: P.lineHeight)
                    }
                }
                .padding(.leading, inset).padding(.top, inset + P.textTop)
                switch layout {
                case .sideBySide:
                    let list = w * P.listShare
                    VStack(spacing: Space.xs) {
                        ForEach(0..<P.sideCards, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: Radius.thumb).fill(palette.bg)
                                .frame(width: list, height: (h - 2 * inset - P.cardGaps(P.sideCards)) / CGFloat(P.sideCards))
                        }
                    }
                    .padding(.leading, inset + sidebar).padding(.top, inset)
                    VStack(alignment: .leading, spacing: P.lineGap) {
                        Capsule().fill(palette.fg.opacity(Tone.previewBarStrong)).frame(width: w * P.titleShare, height: P.titleHeight)
                        ForEach(0..<P.bodyLines, id: \.self) { i in
                            Capsule().fill(bar).frame(width: w * (i == P.bodyLines - 1 ? P.lastLineShare : P.lineShare),
                                                      height: P.lineHeight)
                        }
                    }
                    .padding(.leading, inset + sidebar + list + P.gutter).padding(.top, inset + P.textTop)
                case .list:
                    let list = w - sidebar - 2 * inset - P.gutter
                    VStack(spacing: Space.xs) {
                        ForEach(0..<P.listCards, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: Radius.thumb).fill(palette.bg)
                                .frame(width: list * P.listCardShare,
                                       height: (h - 2 * inset - P.cardGaps(P.listCards)) / CGFloat(P.listCards))
                        }
                    }
                    .frame(width: list)
                    .padding(.leading, inset + sidebar + Space.xs).padding(.top, inset)
                }
            }
        }
    }
}

/// The Settings › Layout tiles draw a miniature window: its insets and the shares of the width each part takes.
enum LayoutPreview {
    static let inset: CGFloat = Space.s
    static let gutter: CGFloat = Space.ms
    static let textTop: CGFloat = Space.sm
    static let lineGap: CGFloat = Space.xs
    static let lineHeight: CGFloat = 3
    static let titleHeight: CGFloat = 4
    static let sidebarLines = 4
    static let sideCards = 4
    static let listCards = 5
    static let bodyLines = 5
    static let sidebarShare: CGFloat = 0.16
    static let listShare: CGFloat = 0.3
    static let titleShare: CGFloat = 0.24
    static let lineShare: CGFloat = 0.34
    static let lastLineShare: CGFloat = 0.2
    static let listCardShare: CGFloat = 0.8
    /// The gaps between n stacked cards.
    static func cardGaps(_ n: Int) -> CGFloat { CGFloat(n - 1) * Space.xs }
}

/// How much mail to pull from real Gmail accounts: 10 / 25 / 100 / Everything per mailbox.
struct SyncLimitPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("Sync limit").font(TypeScale.uiMedium).foregroundStyle(palette.fg)
            HStack(spacing: Space.sm) {
                ForEach(AppModel.syncLimitChoices, id: \.self) { choice in
                    let selected = model.syncLimit == choice
                    Button(choice.map(String.init) ?? "Everything") {
                        withAnimation(Motion.gentle(reduceMotion)) { model.setSyncLimit(choice) }
                    }
                    .buttonStyle(.plain)
                    .font(TypeScale.ui)
                    .foregroundStyle(selected ? palette.fg : palette.muted)
                    .padding(.horizontal, Space.ms)
                    .frame(height: Control.height)
                    .background(Capsule().fill(selected ? palette.cardSelected : .clear))
                    .contentShape(Capsule())
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            Text("The newest emails per mailbox to bring in from Gmail. Lowering it only clears them from this Mac; "
                 + "nothing is deleted in Gmail. Demo mail isn't affected.")
                .font(Theme.caption)
                .foregroundStyle(palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Privacy: when emails may load remote images (which can tell the sender you opened them), and the senders that
/// always may.
struct PrivacySettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Space.none) {
            SettingsHeading(text: "Privacy")
            QuietCheck(title: "Sort cold pitches into Pitches", isOn: model.sortsPitches) {
                withAnimation(Motion.gentle(reduceMotion)) { model.setSortsPitches(!model.sortsPitches) }
            }
            .padding(.top, Space.s)   // a switch, not a caption, follows the heading: the heading's full 20
            Text(PitchClassifier.modelAvailable
                 ? "Decided on this Mac with Apple Intelligence. Nothing is sent anywhere, and nothing changes in Gmail."
                 : "Decided on this Mac from common sales phrases. Nothing is sent anywhere, and nothing changes in Gmail.")
                .font(TypeScale.caption)
                .foregroundStyle(palette.muted)
                .padding(.top, Space.xs)
                .padding(.bottom, Space.l)
            Text("Assistant AI").font(TypeScale.uiMedium).foregroundStyle(palette.fg)
                .padding(.bottom, Space.s)
            HStack(spacing: Space.sm) {
                ForEach([AppModel.AssistantEngine.apple, .claude], id: \.self) { engine in
                    let selected = model.assistantEngine == engine
                    Button(engine == .apple ? "Apple (on device)" : "Claude") {
                        withAnimation(Motion.gentle(reduceMotion)) { model.setAssistantEngine(engine) }
                    }
                    .buttonStyle(.plain)
                    .font(TypeScale.ui)
                    .foregroundStyle(selected ? palette.fg : palette.muted)
                    .padding(.horizontal, Space.ms)
                    .frame(height: Control.height)
                    .background(Capsule().fill(selected ? palette.cardSelected : .clear))
                    .contentShape(Capsule())
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            Text(model.assistantEngine == .apple ? "Runs privately on this Mac."
                 : "Sends each email\u{2019}s text to Claude using your subscription.")
                .font(TypeScale.caption)
                .foregroundStyle(palette.muted)
                .padding(.top, Space.xs)
                .padding(.bottom, Space.l)
                .contentTransition(.opacity)
            QuietCheck(title: "Suggest people from Contacts on this Mac", isOn: model.suggestsMacContacts) {
                withAnimation(Motion.gentle(reduceMotion)) { model.setSuggestsMacContacts(!model.suggestsMacContacts) }
            }
            Text("Addresses are always suggested from your mail. Everything stays on this Mac.")
                .font(TypeScale.caption)
                .foregroundStyle(palette.muted)
                .padding(.top, Space.xs)
                .padding(.bottom, Space.l)
            Text("Remote images can tell a sender that you opened their email, and when.")
                .font(TypeScale.ui)
                .foregroundStyle(palette.muted)
                .padding(.bottom, Space.xl)
            Text("Load remote images").font(TypeScale.uiMedium).foregroundStyle(palette.fg)
                .padding(.bottom, Space.s)
            HStack(spacing: Space.sm) {
                ForEach(AppModel.ImagePolicy.allCases, id: \.self) { policy in
                    let selected = model.imagePolicy == policy
                    Button(policy.title) { withAnimation(Motion.gentle(reduceMotion)) { model.setImagePolicy(policy) } }
                        .buttonStyle(.plain)
                        .font(TypeScale.ui)
                        .foregroundStyle(selected ? palette.fg : palette.muted)
                        .padding(.horizontal, Space.ms)
                        .frame(height: Control.height)
                        .background(Capsule().fill(selected ? palette.cardSelected : .clear))
                        .contentShape(Capsule())
                        .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            if model.imagePolicy == .ask {
                Text("Always load images from").font(TypeScale.uiMedium).foregroundStyle(palette.fg)
                    .padding(.top, Space.xxl).padding(.bottom, Space.sm)
                if model.alwaysImageDomains.isEmpty {
                    Text("No senders yet. Choose \u{201C}Always for\u{2026}\u{201D} on an email that\u{2019}s mostly images.")
                        .font(Theme.caption).foregroundStyle(palette.muted)
                } else {
                    ForEach(model.alwaysImageDomains.sorted(), id: \.self) { domain in
                        HStack {
                            Text(domain).font(TypeScale.ui).foregroundStyle(palette.fg)
                            Spacer(minLength: 8)
                            Button("Remove") {
                                withAnimation(Motion.gentle(reduceMotion)) { model.stopAlwaysLoadingImages(from: domain) }
                            }
                            .buttonStyle(QuietTextButtonStyle())
                        }
                        .frame(height: Control.segmentRow)
                    }
                }
            }
        }
    }
}

extension AppModel.ImagePolicy {
    var title: String {
        switch self {
        case .ask: "Ask"
        case .always: "Always"
        case .never: "Never"
        }
    }
}

/// An account's colour (its new-mail dot): a row of swatches from the app's warm palette.
struct AccountColorPicker: View {
    let email: String
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let chosen = model.accountColorIndex(email)
        HStack(spacing: Theme.swatchSpacing) {
            ForEach(Theme.accountColors.indices, id: \.self) { index in
                let selected = index == chosen
                Button { withAnimation(Motion.gentle(reduceMotion)) { model.setAccountColor(index, for: email) } } label: {
                    // The colour starts at its frame's edge; the selected ring sits outside it, so it never shifts
                    // the row or the shared left edge.
                    Circle()
                        .fill(Theme.accountColor(index, dark: palette.colorScheme == .dark))
                        .frame(width: Theme.swatchSize, height: Theme.swatchSize)
                        .overlay(Circle().inset(by: -Theme.swatchRingOutset)
                            .strokeBorder(palette.fg.opacity(selected ? Tone.ring : 0), lineWidth: Line.ring))
                        .contentShape(Circle().inset(by: -Theme.swatchRingOutset))
                }
                .buttonStyle(.plain)
                .help(Theme.accountColors[index].name)
                .accessibilityLabel("Color: \(Theme.accountColors[index].name)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

/// "Remove Work email? You can add it again later." Centred over Settings, on the popup surface.
struct RemoveAccountCard: View {
    let title: String
    let confirm: () -> Void
    let cancel: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text("Remove \(title)?")
                .font(Theme.bodySerif(size: model.reader.bodySize))
                .foregroundStyle(palette.fg)
                .fixedSize(horizontal: false, vertical: true)
            Text("You can add it again later. Its mail leaves this Mac; nothing is deleted from Gmail.")
                .font(TypeScale.caption)
                .foregroundStyle(palette.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Space.l) {
                Spacer(minLength: 0)
                Button("Remove", action: confirm).buttonStyle(QuietTextButtonStyle(tint: palette.alert))
                Button("Cancel", action: cancel).buttonStyle(QuietTextButtonStyle())
            }
            .padding(.top, Space.s)
        }
        .padding(.horizontal, Space.xxl)
        .padding(.vertical, Space.xl)
        .frame(width: Width.popupCompact, alignment: .leading)
        .popupSurface(palette)
        .background(PanelEscapeCatcher(close: cancel))
    }
}
