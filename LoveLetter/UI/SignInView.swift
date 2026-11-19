import SwiftUI

struct SignInView: View {
    @Environment(\.palette) private var palette
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: Space.ml) {
            Text("LoveLetter").font(Theme.title)

            if !model.isConfigured {
                Text("Add your Google client ID and secret to Config/Secrets.xcconfig, then rebuild.")
                    .font(Theme.body)
                    .foregroundStyle(palette.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: Width.column)
            } else if model.isSigningIn {
                Text("Finish signing in in your browser.")
                    .foregroundStyle(palette.muted)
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
