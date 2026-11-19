import SwiftData
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \MailAccount.addedAt) private var accounts: [MailAccount]

    var body: some View {
        Group {
            if accounts.isEmpty {
                SignInView()
            } else {
                MailView()
            }
        }
        .frame(minWidth: PaneLayout.windowMin, minHeight: PaneLayout.windowMinHeight)
        .background(palette.bg)
        .foregroundStyle(palette.fg)
        .font(Theme.body)
        .environment(\.palette, palette)
        .windowChrome(palette)
        .preferredColorScheme(palette.colorScheme)
        // No system blue anywhere: accents, carets and focus follow the text color.
        .tint(palette.fg)
        .animation(Motion.palette(reduceMotion), value: model.reader.darkMode)
        .animation(Motion.palette(reduceMotion), value: model.reader.warmth)
        .task { model.start() }
    }

    private var palette: Palette { model.reader.palette }

}
