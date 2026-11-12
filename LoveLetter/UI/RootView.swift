import SwiftData
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \MailAccount.addedAt) private var accounts: [MailAccount]

    var body: some View {
        Group {
            if accounts.isEmpty {
                SignInView()
            } else {
                MailView()
            }
        }
        .frame(minWidth: 900, minHeight: 560)
        .background(Theme.bg)
        .foregroundStyle(Theme.fg)
        .font(Theme.body)
        .preferredColorScheme(.light)
        .alert("Something went wrong", isPresented: errorShown) {
            Button("OK") {}
        } message: {
            Text(model.lastError ?? "")
        }
        .task { model.start() }
    }

    private var errorShown: Binding<Bool> {
        Binding(get: { model.lastError != nil }, set: { if !$0 { model.lastError = nil } })
    }
}
