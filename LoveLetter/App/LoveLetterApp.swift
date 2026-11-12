import SwiftData
import SwiftUI

@main
struct LoveLetterApp: App {
    private let container: ModelContainer
    @State private var model: AppModel

    init() {
        BodySerif.register()
        #if DEBUG
        LayoutProbe.runIfRequested()
        #endif
        do {
            container = try ModelContainer(for: MailAccount.self, MailLabel.self, MailThread.self, ReplyDraft.self)
        } catch {
            fatalError("Could not open the mail cache: \(error)")
        }
        _model = State(initialValue: AppModel(container: container))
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
            CommandGroup(replacing: .sidebar) {
                Button(model.isSidebarCollapsed ? "Show Sidebar" : "Hide Sidebar") {
                    withAnimation(Motion.flow(Motion.systemReduceMotion)) { model.toggleSidebar() }
                }
                .keyboardShortcut("s", modifiers: [.control, .command])
            }
            CommandGroup(after: .toolbar) {
                Button("Refresh") { Task { await model.refresh() } }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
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
