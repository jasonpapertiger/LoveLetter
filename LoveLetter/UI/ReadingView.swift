import SwiftUI

/// The right-hand pane: a single centered column of the open conversation, with a quiet control bar.
struct ReadingPane: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let thread = model.openThread {
                ReadingColumn(thread: thread, bodySize: model.reader.bodySize)
                    .id(thread.key)
                    .transition(Motion.page(reduceMotion))
            } else {
                Text("No conversation selected")
                    .font(Theme.body)
                    .foregroundStyle(palette.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
            }
            ReaderControls()
                .padding(.top, 10)
                .padding(.trailing, 14)
        }
        .animation(Motion.gentle(reduceMotion), value: model.openThread?.key)
    }
}

struct ReadingColumn: View {
    let thread: OpenThread
    let bodySize: Double
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(thread.subject)
                    .font(Theme.readingSubject(bodySize))
                    .exactLineHeight(Theme.readingSubjectLineHeightPoints(bodySize))
                    .foregroundStyle(palette.fg)
                    .textSelection(.enabled)
                    .padding(.bottom, Theme.readingMessageSpacing)

                if thread.isLoading && thread.messages.isEmpty {
                    Text("Loading…")
                        .font(Theme.body)
                        .foregroundStyle(palette.muted)
                } else if thread.messages.isEmpty {
                    Text("This conversation couldn't be loaded.")
                        .font(Theme.body)
                        .foregroundStyle(palette.muted)
                }

                ForEach(Array(thread.messages.enumerated()), id: \.element.id) { index, message in
                    if index > 0 {
                        Hairline()
                            .padding(.vertical, Theme.readingMessageSpacing)
                    }
                    MessageView(message: message, bodySize: bodySize)
                        .id(message.id)
                }
            }
            .frame(maxWidth: Theme.readingColumnWidth, alignment: .leading)
            .padding(.horizontal, Theme.readingHorizontalMargin)
            .padding(.top, Theme.readingTopMargin)
            .padding(.bottom, Theme.readingBottomMargin)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.automatic)
        .animation(Motion.gentle(reduceMotion), value: thread.messages.count)
        .animation(Motion.flow(reduceMotion), value: bodySize)
        .task(id: thread.messages.count) { await scrollToLatest(proxy) }
        }
    }

    /// Opening a conversation glides to its newest message once the crossfade has settled.
    private func scrollToLatest(_ proxy: ScrollViewProxy) async {
        guard thread.messages.count > 1, let latest = thread.messages.last else { return }
        try? await Task.sleep(for: Motion.scrollSettle)
        guard !Task.isCancelled else { return }
        withAnimation(Motion.flow(reduceMotion)) {
            proxy.scrollTo(latest.id, anchor: .top)
        }
    }
}

struct MessageView: View {
    let message: ThreadMessage
    let bodySize: Double
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(message.from)
                    .font(Theme.readingSender)
                    .foregroundStyle(palette.fg)
                Text(MailDateText.reading(message.date))
                    .font(Theme.readingDate)
                    .foregroundStyle(palette.muted)
                Spacer(minLength: 0)
            }
            .padding(.bottom, Theme.readingParagraphSpacing(bodySize))

            VStack(alignment: .leading, spacing: Theme.readingParagraphSpacing(bodySize)) {
                ForEach(Array(message.paragraphs.enumerated()), id: \.offset) { _, paragraph in
                    Text(paragraph)
                        .font(Theme.readingBody(bodySize))
                        .lineSpacing(Theme.readingLineSpacing(bodySize))
                        .foregroundStyle(palette.fg)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .textSelection(.enabled)
        }
        .accessibilityElement(children: .contain)
    }
}

/// A quiet "Aa" button that opens the reading settings, laid out like a Kindle quick-settings panel.
struct ReaderControls: View {
    @Environment(AppModel.self) private var model
    @State private var showsSettings = false

    var body: some View {
        Button("Aa") { showsSettings.toggle() }
            .buttonStyle(ReaderControlButtonStyle())
            .help("Reading settings")
            .accessibilityLabel("Reading settings")
            .popover(isPresented: $showsSettings, arrowEdge: .bottom) {
                ReaderSettingsPanel()
                    .environment(\.palette, model.reader.palette)
                    .preferredColorScheme(model.reader.palette.colorScheme)
            }
    }
}

struct ReaderSettingsPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { model.toggleDarkMode() } label: {
                Label("Dark Mode", systemImage: "circle.lefthalf.filled")
            }
            .buttonStyle(RoundToggleButtonStyle(isOn: model.reader.darkMode))
            .accessibilityAddTraits(model.reader.darkMode ? .isSelected : [])
            .frame(maxWidth: .infinity)
            .padding(.bottom, 16)

            Hairline()
                .padding(.bottom, 16)

            Text("Warmth")
                .font(Theme.bodyStrong)
                .foregroundStyle(palette.fg)
            ReaderSlider(value: Binding(get: { model.reader.warmth }, set: { model.setWarmth($0) }),
                         range: ReaderSettings.warmthRange, label: "Warmth")
                .padding(.top, 14)
                .padding(.bottom, 12)

            Text("Text size")
                .font(Theme.bodyStrong)
                .foregroundStyle(palette.fg)
            ReaderSlider(value: Binding(get: { model.reader.bodySize }, set: { model.setTextSize($0) }),
                         range: ReaderSettings.bodySizeRange, label: "Text size")
                .padding(.top, 14)
        }
        .padding(20)
        .frame(width: 300)
        .background(palette.paper)
    }
}
