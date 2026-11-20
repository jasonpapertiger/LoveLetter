import SwiftData
import SwiftUI

@main
struct LoveLetterApp: App {
    private let container: ModelContainer
    @State private var model: AppModel
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        #if PERF
        _ = PerfProbe.launchStart
        #endif
        BodySerif.register()
        #if DEBUG
        LayoutProbe.runIfRequested()
        #endif
        let launch = LaunchMode.current
        do {
            container = try ModelContainer(for: MailAccount.self, MailLabel.self, MailThread.self, ReplyDraft.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: launch.inMemory))
        } catch {
            fatalError("Could not open the mail cache: \(error)")
        }
        if case .stress(let count) = launch { DemoData.seedStress(container.mainContext, threads: count) }
        let model = AppModel(container: container)
        _model = State(initialValue: model)
        AppDelegate.model = model
        #if DEBUG
        model.runThreadProbeIfRequested()
        model.runClaudeProbeIfRequested()
        #endif
        #if PERF
        PerfProbe.runIfRequested(container: container, model: model)
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
        .modelContainer(container)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Message") {
                    withAnimation(Motion.flow(Motion.systemReduceMotion)) { model.startNewMessage() }
                }
                .keyboardShortcut("n", modifiers: .command)
                Button("Add Account…") { model.addAccount() }
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings\u{2026}") {
                    withAnimation(Motion.flow(Motion.systemReduceMotion)) { model.openSettings() }
                }
                .keyboardShortcut(",", modifiers: .command)
            }
            // ⌘1 to ⌘9: each account (the sidebar's picker).
            CommandMenu("Accounts") {
                ForEach(Array(model.visibleAccountEmails.prefix(9).enumerated()), id: \.element) { index, email in
                    Button(model.accountTitle(email)) {
                        withAnimation(Motion.flow(Motion.systemReduceMotion)) { model.chooseSidebarAccount(email) }
                    }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                }
            }
            CommandGroup(replacing: .sidebar) {
                Button(model.isSidebarCollapsed ? "Show Sidebar" : "Hide Sidebar") {
                    withAnimation(Motion.flow(Motion.systemReduceMotion)) { model.toggleSidebar() }
                }
                .keyboardShortcut("s", modifiers: [.control, .command])
            }
            CommandMenu("Message") {
                Button("Mark Spam\u{2026}") {
                    withAnimation(Motion.flow(Motion.systemReduceMotion)) { model.openSpamMenu() }
                }
                // "!" with ⌘: macOS reports ⇧1 as "!", so a "1"+⇧ shortcut never matches.
                .keyboardShortcut("!", modifiers: .command)
                .disabled(model.openThread == nil && model.selectedThreadKey == nil)
                if model.sortsPitches, let key = model.openThread?.key ?? model.selectedThreadKey {
                    Button(model.isPitch(key) ? "Not a Pitch" : "Move to Pitches") {
                        withAnimation(Motion.flow(Motion.systemReduceMotion)) { model.togglePitch(key) }
                    }
                }
            }
            CommandGroup(after: .toolbar) {
                Button("Empty Trash\u{2026}") { model.requestEmptyTrash() }
                Button("Empty Spam\u{2026}") { model.requestEmptySpam() }
                Button("Refresh") { model.refreshFromShortcut() }
                    .keyboardShortcut("r", modifiers: .command)
                Divider()
                Button("Bigger Text") { model.increaseTextSize() }
                    .keyboardShortcut("+", modifiers: .command)
                    .disabled(!model.reader.canIncreaseSize)
                Button("Smaller Text") { model.decreaseTextSize() }
                    .keyboardShortcut("-", modifiers: .command)
                    .disabled(!model.reader.canDecreaseSize)
                Divider()
                Toggle("Dark Mode", isOn: Binding(get: { model.reader.darkMode },
                                                  set: { _ in model.toggleDarkMode() }))
                    .keyboardShortcut("d", modifiers: [.command, .shift])
            }
        }
    }
}

/// How the app was launched: normally, as the host for unit tests (in-memory store, nothing written to disk),
/// or with `-StressDemo N` (an in-memory store filled with N demo threads, for profiling).
enum LaunchMode {
    case normal, testing, stress(Int)

    static var current: LaunchMode {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return .testing }
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-StressDemo") {
            let count = arguments.indices.contains(index + 1) ? Int(arguments[index + 1]) : nil
            return .stress(count ?? 5000)
        }
        return .normal
    }

    var inMemory: Bool {
        if case .normal = self { return false }
        return true
    }
}

/// Where the app keeps its settings. Tests, demo and stress runs get a scratch suite of their own (emptied each
/// launch), so they never read or change your real settings (text size, layout, sidebar…). Launch arguments
/// (-PerfProbe, -ThreadProbe…) are still read from the standard defaults.
enum AppDefaults {
    static let store: UserDefaults = {
        guard LaunchMode.current.inMemory else { return .standard }
        let name = "com.papertiger.loveletter.scratch"
        let scratch = UserDefaults(suiteName: name) ?? .standard
        scratch.removePersistentDomain(forName: name)
        return scratch
    }()
}

/// Quitting inside a send's undo window sends it first (a few seconds at most), so nothing written is lost.
final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static weak var model: AppModel?

    @MainActor
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model = Self.model, model.hasPendingSend else { return .terminateNow }
        Task { @MainActor in
            let send = Task { await model.sendPendingNow() }
            let limit = Task { try? await Task.sleep(for: .seconds(15)) }
            // Whichever comes first: the send finishing, or the limit.
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await send.value }
                group.addTask { await limit.value }
                await group.next()
                group.cancelAll()
            }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
