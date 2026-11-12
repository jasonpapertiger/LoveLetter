import SwiftUI

struct SignInView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 14) {
            Text("LoveLetter").font(Theme.title)

            if !model.isConfigured {
                Text("Add your Google client ID and secret to Config/Secrets.xcconfig, then rebuild.")
                    .font(Theme.body)
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 300)
            } else if model.isSigningIn {
                Text("Finish signing in in your browser.")
                    .foregroundStyle(Theme.muted)
                Button("Cancel") { model.cancelSignIn() }
                    .buttonStyle(QuietButtonStyle())
            } else {
                Button("Sign in with Google") { model.addAccount() }
                    .buttonStyle(QuietButtonStyle(prominent: true))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
