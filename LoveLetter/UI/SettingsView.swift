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
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(AppModel.SettingsSection.allCases) { section in
                    SidebarRow(title: section.title, count: 0, isSelected: model.settingsSection == section) {
                        withAnimation(Motion.flow(reduceMotion)) { model.settingsSection = section }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.settingsNavInset)
            .padding(.top, Theme.settingsContentInset - 2)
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
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: Theme.settingsFadeHeight)
                }
            )
        }
        .frame(width: size.width, height: size.height)
        .overlay(alignment: .topTrailing) {
            Button(action: close) { Image(systemName: "xmark").font(.system(size: 11, weight: .medium)) }
                .buttonStyle(ReaderControlButtonStyle())
                .help("Close (Esc)")
                .accessibilityLabel("Close settings")
                .padding(16 - 7)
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
            .padding(.bottom, 20)
    }
}

/// Accounts: each signed-in account (muted "Demo" tag for demo ones), Remove on hover with confirmation, Add account.
struct AccountsSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Query(sort: \MailAccount.addedAt) private var accounts: [MailAccount]
    @State private var pendingRemoval: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsHeading(text: "Accounts")
            Text("Your name is what people see when you write to them.")
                .font(Theme.font(13))
                .foregroundStyle(palette.muted)
                .padding(.top, -8)
                .padding(.bottom, 16)
            VStack(alignment: .leading, spacing: Theme.accountGroupSpacing) {
                ForEach(accounts) { account in
                    AccountSettingsRow(account: account) { pendingRemoval = account.email }
                }
            }
            Button { model.addAccount() } label: {
                HStack(spacing: 0) {
                    Image(systemName: "plus").font(.system(size: 11, weight: .medium))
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
            .padding(.top, 32)
            SyncLimitPicker()
                .padding(.top, 28)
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

/// Every shortcut, key in a small muted capsule beside what it does.
struct ShortcutsLegend: View {
    @Environment(\.palette) private var palette

    static let groups: [(String, [(String, String)])] = [
        ("Moving around", [
            ("J  \u{2193}", "Next"),
            ("K  \u{2191}", "Previous"),
            ("\u{21A9}  O", "Open"),
            ("\u{2303}\u{2318}S", "Sidebar"),
            ("\u{2318}R", "Refresh"),
            ("?", "This list"),
            ("\u{2318},", "Settings"),
        ]),
        ("Triage", [
            ("E", "Archive"),
            ("#", "Delete"),
            ("S", "Star"),
            ("U", "Read / unread"),
            ("\u{2318}!", "Mark spam"),
            ("\u{21E7}P", "Pitch, or not a pitch"),
            ("\u{2318}Z", "Undo"),
        ]),
        ("Writing", [
            ("R  A  F", "Reply · all · forward"),
            ("C  \u{2318}N", "New message"),
            ("\u{2318}\u{21A9}", "Send"),
            ("\u{2318}B  \u{2318}I", "Bold, italic"),
            ("\u{2318}K", "Link"),
            ("Esc", "Close, keep draft"),
        ]),
        ("Conversation", [
            ("N  P", "Next, previous"),
            ("\u{21A9}  Space", "Open or close it"),
            ("\u{21E7}E", "Open or close all"),
            ("\u{2325}-click", "Open all"),
            ("Esc", "Close the email"),
        ]),
        ("Reading", [
            ("\u{2318}+  \u{2318}\u{2212}", "Text size"),
            ("\u{21E7}\u{2318}D", "Dark mode"),
            ("/  \u{2318}F", "Search"),
        ]),
    ]

    /// Moving around + Writing on the left; Triage, Conversation and Reading on the right.
    private static var columns: ([(String, [(String, String)])], [(String, [(String, String)])]) {
        (groups.filter { ["Moving around", "Writing"].contains($0.0) },
         groups.filter { !["Moving around", "Writing"].contains($0.0) })
    }

    private func column(_ groups: [(String, [(String, String)])]) -> some View {
        VStack(alignment: .leading, spacing: Theme.shortcutGroupGap) {
            ForEach(groups, id: \.0) { group in
                VStack(alignment: .leading, spacing: 0) {
                    SectionLabel(text: group.0)
                        .padding(.bottom, 6)
                    ForEach(group.1, id: \.1) { key, description in
                        HStack(spacing: 12) {
                            Text(key)
                                .font(Theme.font(12))
                                .foregroundStyle(palette.muted)
                                .lineLimit(1)
                                .frame(width: Theme.keyCapWidth, height: Theme.keyCapHeight)
                                .background(Capsule().fill(palette.card))
                            Text(description)
                                .font(Theme.font(13))
                                .foregroundStyle(palette.fg)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .frame(height: Theme.shortcutRowHeight)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsHeading(text: "Keyboard shortcuts")
            Text("Swipe right on a conversation to archive it, left to delete.")
                .font(Theme.font(13))
                .foregroundStyle(palette.muted)
                .padding(.top, -8)
                .padding(.bottom, 20)
            // Two balanced columns of groups; every key pill is the same width, so every label starts on one line.
            HStack(alignment: .top, spacing: Theme.shortcutColumnGap) {
                column(Self.columns.0)
                column(Self.columns.1)
            }

        }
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
        VStack(alignment: .leading, spacing: 8) {
            Text("LoveLetter")
                .font(Theme.settingsTitle)
                .foregroundStyle(palette.fg)
            Text(version)
                .font(Theme.font(13))
                .foregroundStyle(palette.muted)
            Text("Mail, made for reading.")
                .font(Theme.font(13))
                .foregroundStyle(palette.muted)
                .padding(.top, 8)
        }
    }
}

/// One account: an inline, boxless name field ("Your name"), the address muted, a Demo tag, Remove on hover.
struct AccountSettingsRow: View {
    let account: MailAccount
    let onRemove: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @State private var hovering = false

    var body: some View {
        // The account's colour dot leads its address; everything under it shares the address's left edge.
        VStack(alignment: .leading, spacing: Theme.accountRowSpacing) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Circle()
                    .fill(Theme.accountColor(model.accountColorIndex(account.email), dark: palette.colorScheme == .dark))
                    .frame(width: Theme.accountDotSize, height: Theme.accountDotSize)
                    .alignmentGuide(.firstTextBaseline) { $0.height / 2 + SenderAvatar.nameOpticalMiddle }
                    .frame(width: Theme.accountContentIndent, alignment: .leading)
                Text(account.nickname.isEmpty ? account.email : account.nickname)
                    .font(Theme.font(13))
                    .foregroundStyle(palette.fg)
                    .lineLimit(1)
                    .opacity(account.isHidden ? Theme.hiddenAccountOpacity : 1)
                if !account.nickname.isEmpty {
                    Text(account.email)
                        .font(Theme.font(12))
                        .foregroundStyle(palette.muted)
                        .lineLimit(1)
                        .padding(.leading, 8)
                }
                if DemoData.isDemo(account.email) {
                    Text("Demo")
                        .font(Theme.font(10, .medium))
                        .foregroundStyle(palette.muted)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(palette.navTint))
                        .padding(.leading, 8)
                }
                Spacer(minLength: 8)
                // Hide (keeps it signed in, out of sight) and remove, at the card's top right.
                HStack(spacing: Space.xs) {
                    Button { withAnimation(Motion.flow()) { model.setHidden(!account.isHidden, for: account.email) } } label: {
                        ChromeIcon(systemName: account.isHidden ? "eye.slash" : "eye")
                    }
                    .buttonStyle(ChromeIconButtonStyle())
                    .help(account.isHidden ? "Show this account" : "Hide this account (it stays signed in)")
                    .accessibilityLabel(account.isHidden ? "Show \(account.email)" : "Hide \(account.email)")
                    Button(action: onRemove) { ChromeIcon(systemName: "trash") }
                        .buttonStyle(ChromeIconButtonStyle())
                        .help("Remove this account")
                        .accessibilityLabel("Remove \(account.email)")
                }
                .alignmentGuide(.firstTextBaseline) { $0.height / 2 + SenderAvatar.nameOpticalMiddle }
            }
            VStack(alignment: .leading, spacing: Theme.accountRowSpacing) {
                PlainTextField(text: account.nickname, color: NSColor(palette.fg), autoFocus: false,
                               placeholder: "Account name, e.g. Work email", placeholderColor: NSColor(palette.muted)) {
                    model.setNickname($0, for: account.email)
                }
                .padding(.leading, Theme.nameFieldEdgeCorrection)
                .accessibilityLabel("Account name for \(account.email)")
                PlainTextField(text: account.displayName, color: NSColor(palette.fg), autoFocus: false,
                               placeholder: "Your name (shown to recipients)", placeholderColor: NSColor(palette.muted)) {
                    model.setDisplayName($0, for: account.email)
                }
                // Measured: the field draws its text left of its frame's edge; this lands it on the address's.
                .padding(.leading, Theme.nameFieldEdgeCorrection)
                .accessibilityLabel("Name shown to recipients for \(account.email)")
                AccountColorPicker(email: account.email)
                QuietCheck(title: DemoData.isDemo(account.email) ? "Include my signature" : "Include my Gmail signature",
                           isOn: account.includesSignature) {
                    withAnimation(Motion.gentle()) { model.setIncludesSignature(!account.includesSignature, for: account.email) }
                }
                if account.includesSignature, !account.signature.isEmpty {
                    Text(account.signature)
                        .font(Theme.caption)
                        .foregroundStyle(palette.muted)
                        .lineLimit(3)
                        .padding(.leading, Theme.quietCheckTextInset)
                        .transition(.opacity)
                }
            }
            .padding(.leading, Theme.accountContentIndent)
            .opacity(account.isHidden ? Theme.hiddenAccountOpacity : 1)
            .allowsHitTesting(!account.isHidden)
        }
        // A faint rounded outline around each account; no fill, no shadow.
        .padding(Theme.settingsGroupPadding)
        .overlay(RoundedRectangle(cornerRadius: Theme.settingsGroupRadius, style: .continuous)
            .strokeBorder(palette.outline.opacity(Theme.settingsGroupLineOpacity), lineWidth: 1))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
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
            HStack(spacing: 7) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 12))
                    .foregroundStyle(isOn ? palette.fg : palette.muted)
                Text(title)
                    .font(Theme.font(13))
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
        VStack(alignment: .leading, spacing: 0) {
            SettingsHeading(text: "Layout")
            Text("How the list and your email share the window.")
                .font(Theme.font(13))
                .foregroundStyle(palette.muted)
                .padding(.top, -8)
                .padding(.bottom, 24)
            HStack(alignment: .top, spacing: Theme.layoutTileGap) {
                tile(.sideBySide, title: "Side by side", caption: "The list beside the email.")
                tile(.list, title: "List", caption: "A stacked list; emails open full width.")
            }
            QuietCheck(title: "Show sender avatars", isOn: model.showsAvatars) {
                withAnimation(Motion.gentle(reduceMotion)) { model.setShowsAvatars(!model.showsAvatars) }
            }
            .padding(.top, 28)
            QuietCheck(title: "Show unread count on the Dock icon", isOn: model.showsDockBadge) {
                withAnimation(Motion.gentle(reduceMotion)) { model.setShowsDockBadge(!model.showsDockBadge) }
            }
            .padding(.top, 10)
        }
    }

    private func tile(_ layout: AppModel.Layout, title: String, caption: String) -> some View {
        let selected = model.layout == layout
        return Button {
            withAnimation(Motion.flow(reduceMotion)) { model.layout = layout }
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                LayoutIllustration(layout: layout, selected: selected)
                    .frame(width: Theme.layoutTileSize.width, height: Theme.layoutTileSize.height)
                HStack(spacing: 6) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 12))
                        .foregroundStyle(selected ? palette.fg : palette.muted)
                    Text(title).font(Theme.font(13, .medium)).foregroundStyle(palette.fg)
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
            let inset: CGFloat = 8, sidebar = w * 0.16
            let bar = palette.fg.opacity(0.14)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? palette.cardSelected : palette.card)
                // Sidebar lines
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(0..<4, id: \.self) { _ in Capsule().fill(bar).frame(width: sidebar - 8, height: 3) }
                }
                .padding(.leading, inset).padding(.top, inset + 6)
                switch layout {
                case .sideBySide:
                    let list = w * 0.3
                    VStack(spacing: 4) {
                        ForEach(0..<4, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 3).fill(palette.bg).frame(width: list, height: (h - 2 * inset - 12) / 4)
                        }
                    }
                    .padding(.leading, inset + sidebar).padding(.top, inset)
                    VStack(alignment: .leading, spacing: 5) {
                        Capsule().fill(palette.fg.opacity(0.28)).frame(width: w * 0.24, height: 4)
                        ForEach(0..<5, id: \.self) { i in
                            Capsule().fill(bar).frame(width: w * (i == 4 ? 0.2 : 0.34), height: 3)
                        }
                    }
                    .padding(.leading, inset + sidebar + list + 10).padding(.top, inset + 6)
                case .list:
                    let list = w - sidebar - 2 * inset - 10
                    VStack(spacing: 4) {
                        ForEach(0..<5, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 3).fill(palette.bg).frame(width: list * 0.8, height: (h - 2 * inset - 16) / 5)
                        }
                    }
                    .frame(width: list)
                    .padding(.leading, inset + sidebar + 5).padding(.top, inset)
                }
            }
        }
    }
}

/// How much mail to pull from real Gmail accounts: 10 / 25 / 100 / Everything per mailbox.
struct SyncLimitPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Sync limit").font(Theme.font(13, .medium)).foregroundStyle(palette.fg)
            HStack(spacing: 6) {
                ForEach(AppModel.syncLimitChoices, id: \.self) { choice in
                    let selected = model.syncLimit == choice
                    Button(choice.map(String.init) ?? "Everything") {
                        withAnimation(Motion.gentle(reduceMotion)) { model.setSyncLimit(choice) }
                    }
                    .buttonStyle(.plain)
                    .font(Theme.font(13))
                    .foregroundStyle(selected ? palette.fg : palette.muted)
                    .padding(.horizontal, 10)
                    .frame(height: 24)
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
        VStack(alignment: .leading, spacing: 0) {
            SettingsHeading(text: "Privacy")
            QuietCheck(title: "Sort cold pitches into Pitches", isOn: model.sortsPitches) {
                withAnimation(Motion.gentle(reduceMotion)) { model.setSortsPitches(!model.sortsPitches) }
            }
            Text(PitchClassifier.modelAvailable
                 ? "Decided on this Mac with Apple Intelligence. Nothing is sent anywhere, and nothing changes in Gmail."
                 : "Decided on this Mac from common sales phrases. Nothing is sent anywhere, and nothing changes in Gmail.")
                .font(Theme.font(12))
                .foregroundStyle(palette.muted)
                .padding(.top, 4)
                .padding(.bottom, 24)
            Text("Remote images can tell a sender that you opened their email, and when.")
                .font(Theme.font(13))
                .foregroundStyle(palette.muted)
                .padding(.top, -8)
                .padding(.bottom, 20)
            Text("Load remote images").font(Theme.font(13, .medium)).foregroundStyle(palette.fg)
                .padding(.bottom, 8)
            HStack(spacing: 6) {
                ForEach(AppModel.ImagePolicy.allCases, id: \.self) { policy in
                    let selected = model.imagePolicy == policy
                    Button(policy.title) { withAnimation(Motion.gentle(reduceMotion)) { model.setImagePolicy(policy) } }
                        .buttonStyle(.plain)
                        .font(Theme.font(13))
                        .foregroundStyle(selected ? palette.fg : palette.muted)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background(Capsule().fill(selected ? palette.cardSelected : .clear))
                        .contentShape(Capsule())
                        .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            if model.imagePolicy == .ask {
                Text("Always load images from").font(Theme.font(13, .medium)).foregroundStyle(palette.fg)
                    .padding(.top, 24).padding(.bottom, 6)
                if model.alwaysImageDomains.isEmpty {
                    Text("No senders yet. Choose \u{201C}Always for\u{2026}\u{201D} on an email that\u{2019}s mostly images.")
                        .font(Theme.caption).foregroundStyle(palette.muted)
                } else {
                    ForEach(model.alwaysImageDomains.sorted(), id: \.self) { domain in
                        HStack {
                            Text(domain).font(Theme.font(13)).foregroundStyle(palette.fg)
                            Spacer(minLength: 8)
                            Button("Remove") {
                                withAnimation(Motion.gentle(reduceMotion)) { model.stopAlwaysLoadingImages(from: domain) }
                            }
                            .buttonStyle(QuietTextButtonStyle())
                        }
                        .frame(height: 26)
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
        HStack(spacing: Theme.swatchGap) {
            ForEach(Theme.accountColors.indices, id: \.self) { index in
                let selected = index == chosen
                Button { withAnimation(Motion.gentle(reduceMotion)) { model.setAccountColor(index, for: email) } } label: {
                    // The ring lives inside a fixed box, so choosing a colour never shifts the row.
                    ZStack {
                        Circle()
                            .strokeBorder(palette.fg.opacity(selected ? 0.5 : 0), lineWidth: 1.25)
                        Circle()
                            .fill(Theme.accountColor(index, dark: palette.colorScheme == .dark))
                            .padding(3.5)
                    }
                    .frame(width: Theme.swatchBox, height: Theme.swatchBox)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(Theme.accountColors[index].name)
                .accessibilityLabel("Color: \(Theme.accountColors[index].name)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        // Measured: the first swatch's colour lands on the shared edge (its ring sits in the margin).
        .padding(.leading, -2.5)
    }
}

/// "Remove Work email? You can add it again later." Centred over Settings, on the popup surface.
struct RemoveAccountCard: View {
    let title: String
    let confirm: () -> Void
    let cancel: () -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text("Remove \(title)?")
                .font(Theme.bodySerif(size: 17))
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
        .padding(.horizontal, 22)
        .padding(.vertical, Space.xl)
        .frame(width: 340, alignment: .leading)
        .popupSurface(palette)
        .background(PanelEscapeCatcher(close: cancel))
    }
}
