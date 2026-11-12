import SwiftData
import SwiftUI

/// Settings, centered over a dimmed window: quiet section list on the left, the section on the right.
struct SettingsPanel: View {
    let close: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: Theme.settingsPadding) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(AppModel.SettingsSection.allCases) { section in
                    SidebarRow(title: section.title, count: 0, isSelected: model.settingsSection == section) {
                        withAnimation(Motion.gentle(reduceMotion)) { model.settingsSection = section }
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(width: Theme.settingsNavWidth)

            ScrollView {
                Group {
                    switch model.settingsSection {
                    case .accounts: AccountsSettings()
                    case .reading: ReadingControls().frame(maxWidth: 340, alignment: .leading)
                    case .shortcuts: ShortcutsLegend()
                    case .about: AboutSettings()
                    }
                }
                .id(model.settingsSection)
                .transition(.opacity)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 8)
                #if DEBUG
                .modifier(LayoutProbe.FrameLogger(name: "settingsContent"))
                #endif
            }
            .scrollIndicators(.never)
        }
        .padding(Theme.settingsPadding)
        .padding(.top, 8)
        .overlay(alignment: .topTrailing) {
            Button(action: close) { Image(systemName: "xmark").font(.system(size: 11, weight: .medium)) }
                .buttonStyle(ReaderControlButtonStyle())
                .help("Close (Esc)")
                .accessibilityLabel("Close settings")
                .padding(12)
        }
        .animation(Motion.gentle(reduceMotion), value: model.settingsSection)
    }
}

struct SettingsHeading: View {
    let text: String
    @Environment(\.palette) private var palette
    var body: some View {
        Text(text)
            .font(Theme.settingsHeading)
            .foregroundStyle(palette.fg)
            .padding(.bottom, 16)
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
            ForEach(accounts) { account in
                AccountRow(email: account.email, isDemo: DemoData.isDemo(account.email)) { pendingRemoval = account.email }
            }
            Button("Add account\u{2026}") { model.addAccount() }
                .buttonStyle(QuietTextButtonStyle())
                .disabled(model.isSigningIn)
                .padding(.horizontal, 12)
                .padding(.top, 14)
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
            ("J  \u{2193}", "Next conversation"),
            ("K  \u{2191}", "Previous conversation"),
            ("\u{21A9}  O", "Open"),
            ("\u{2303}\u{2318}S", "Show or hide the sidebar"),
            ("\u{21E7}\u{2318}R", "Refresh"),
        ]),
        ("Triage", [
            ("E", "Archive"),
            ("#", "Delete"),
            ("S", "Star"),
            ("U", "Mark read or unread"),
            ("\u{2318}Z", "Undo archive or delete"),
        ]),
        ("Writing", [
            ("R", "Reply"),
            ("A", "Reply all"),
            ("F", "Forward"),
            ("C", "New message (soon)"),
            ("\u{2318}\u{21A9}", "Send"),
            ("\u{2318}B  \u{2318}I", "Bold, italic"),
            ("\u{2318}K", "Link"),
            ("Esc", "Close reply, keep draft"),
        ]),
        ("Reading", [
            ("\u{2318}+  \u{2318}\u{2212}", "Bigger or smaller text"),
            ("\u{21E7}\u{2318}D", "Dark mode"),
            ("/", "Search (soon)"),
            ("?", "These shortcuts"),
            ("\u{2318},", "Settings"),
        ]),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsHeading(text: "Keyboard shortcuts")
            // Two columns of groups so the whole legend fits without scrolling at the usual window sizes.
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .topLeading), GridItem(.flexible(), alignment: .topLeading)],
                      alignment: .leading, spacing: 18) {
                ForEach(Self.groups, id: \.0) { group in
                    VStack(alignment: .leading, spacing: 0) {
                        SectionLabel(text: group.0)
                            .padding(.bottom, 8)
                        ForEach(group.1, id: \.1) { key, description in
                            HStack(spacing: 10) {
                                Text(key)
                                    .font(Theme.font(12))
                                    .foregroundStyle(palette.muted)
                                    .padding(.horizontal, 7)
                                    .frame(minWidth: Theme.keyCapMinWidth, minHeight: 20)
                                    .background(Capsule().fill(palette.card))
                                Text(description)
                                    .font(Theme.font(13))
                                    .foregroundStyle(palette.fg)
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
            .padding(.bottom, 18)
            HStack(spacing: 8) {
                Image(systemName: "hand.draw").font(.system(size: 12))
                Text("Swipe right on a conversation to archive, left to delete.")
                    .font(Theme.font(13))
            }
            .foregroundStyle(palette.muted)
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
                .font(Theme.bodySerif(size: 30, weight: 500))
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
