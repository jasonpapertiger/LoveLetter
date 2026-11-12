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
            ForEach(accounts) { account in
                AccountSettingsRow(account: account) { pendingRemoval = account.email }
            }
            Button("Add account\u{2026}") { model.addAccount() }
                .buttonStyle(QuietTextButtonStyle())
                .disabled(model.isSigningIn)
                .padding(.top, 16)
        }
        .confirmationDialog("Remove \(pendingRemoval ?? "")?",
                            isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } })) {
            Button("Remove", role: .destructive) {
                if let email = pendingRemoval { model.removeAccount(email) }
                pendingRemoval = nil
            }
            Button("Cancel", role: .cancel) { pendingRemoval = nil }
        } message: {
            Text("Its mail is removed from this Mac. Nothing is deleted from Gmail.")
        }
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
            ("\u{21E7}\u{2318}R", "Refresh"),
            ("?", "This list"),
            ("\u{2318},", "Settings"),
        ]),
        ("Triage", [
            ("E", "Archive"),
            ("#", "Delete"),
            ("S", "Star"),
            ("U", "Read / unread"),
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
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(account.email)
                    .font(Theme.font(13))
                    .foregroundStyle(palette.fg)
                    .lineLimit(1)
                if DemoData.isDemo(account.email) {
                    Text("Demo")
                        .font(Theme.font(10, .medium))
                        .foregroundStyle(palette.muted)
                        .padding(.horizontal, 6)
                        .frame(height: 16)
                        .background(Capsule().fill(palette.navTint))
                }
                Spacer(minLength: 8)
                Button("Remove", action: onRemove)
                    .buttonStyle(.plain)
                    .font(Theme.caption)
                    .foregroundStyle(palette.muted)
                    .opacity(hovering ? 1 : 0)
                    .accessibilityLabel("Remove \(account.email)")
            }
            PlainTextField(text: account.displayName, color: NSColor(palette.fg), autoFocus: false,
                           placeholder: "Your name", placeholderColor: NSColor(palette.muted)) {
                model.setDisplayName($0, for: account.email)
            }
            .accessibilityLabel("Name shown to recipients for \(account.email)")
            QuietCheck(title: DemoData.isDemo(account.email) ? "Include my signature" : "Include my Gmail signature",
                       isOn: account.includesSignature) {
                withAnimation(Motion.gentle()) { model.setIncludesSignature(!account.includesSignature, for: account.email) }
            }
            .padding(.top, 6)
            if account.includesSignature, !account.signature.isEmpty {
                Text(account.signature)
                    .font(Theme.caption)
                    .foregroundStyle(palette.muted)
                    .lineLimit(3)
                    .padding(.leading, Theme.quietCheckTextInset)
                    .transition(.opacity)
            }
        }
        .padding(.vertical, 6)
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
