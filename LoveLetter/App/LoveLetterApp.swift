import SwiftData
import SwiftUI

@main
struct LoveLetterApp: App {
    private let container: ModelContainer
    @State private var model: AppModel

    init() {
        do {
            container = try ModelContainer(for: MailAccount.self, MailLabel.self, MailThread.self)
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
        .windowToolbarStyle(.unifiedCompact(showsTitle: false))
        .commands {
            CommandGroup(after: .newItem) {
                Button("Add Account…") { model.addAccount() }
            }
            CommandGroup(after: .toolbar) {
                Button("Refresh") { Task { await model.refresh() } }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }
    }
}
