import AppKit
import SwiftUI
import WebKit

/// An HTML email, read in the app's typography: sanitized, JavaScript off, no network loads (remote images
/// only after "Load images"), links open in the browser. Sized to its content so it flows in the thread.
struct HTMLMessageView: View {
    let html: String
    let bodySize: Double
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var height: CGFloat = 120
    @State private var loadImages = false
    @State private var original = false

    var body: some View {
        let prepared = HTMLSanitizer.prepared(html)
        let hasRemoteImages = prepared.hasRemoteImages
        let variables = Theme.htmlVariables(palette: palette, size: bodySize)
        VStack(alignment: .leading, spacing: 12) {
            HTMLWebView(source: prepared.html, reader: !original, imagesAllowed: loadImages, variables: variables,
                        height: $height)
                .frame(height: height)
                .clipShape(RoundedRectangle(cornerRadius: original ? Theme.cardRadius : 0, style: .continuous))
                .animation(Motion.gentle(reduceMotion), value: height)
                #if DEBUG
                .modifier(LayoutProbe.FrameLogger(name: "html-\(html.hashValue)"))
                #endif

            HStack(spacing: Theme.composerFooterSpacing) {
                if hasRemoteImages && !loadImages {
                    Button("Load images") { withAnimation(Motion.gentle(reduceMotion)) { loadImages = true } }
                        .buttonStyle(QuietTextButtonStyle())
                        .help("Remote images can tell the sender you opened this")
                }
                Button(original ? "Reader view" : "View original") {
                    withAnimation(Motion.gentle(reduceMotion)) { original.toggle() }
                }
                .buttonStyle(QuietTextButtonStyle())
                Spacer(minLength: 0)
            }
            .font(Theme.caption)
        }
    }
}

/// The WKWebView behind HTMLMessageView. Transparent, never scrolls itself (wheel events go to the thread),
/// reports its content height.
struct HTMLWebView: NSViewRepresentable {
    /// Sanitized email HTML.
    let source: String
    let reader: Bool
    let imagesAllowed: Bool
    /// Colors and size, applied as CSS variables without reloading.
    let variables: [String: String]
    @Binding var height: CGFloat

    final class Coordinator: NSObject, WKNavigationDelegate {
        /// What's loaded: the document identity (source, mode, images), not the whole string.
        var loaded: (source: Int, reader: Bool, images: Bool)?
        var appliedVariables: [String: String] = [:]
        var isLoaded = false
        /// Bumped per load, so a slow rule compile for an older load can't overwrite a newer one.
        var generation = 0
        var height: Binding<CGFloat>

        init(height: Binding<CGFloat>) { self.height = height }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url else { return decisionHandler(.cancel) }
            if action.navigationType == .linkActivated {
                if ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(url) }
                return decisionHandler(.cancel)
            }
            // Only our own document loads in the view itself.
            decisionHandler(url.scheme == "about" ? .allow : .cancel)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoaded = true
            measure(webView)
            // Allowed images arrive after the document; measure again once they've had a moment.
            for delay in [0.3, 1.0, 2.5] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak webView] in
                    guard let self, let webView else { return }
                    self.measure(webView)
                }
            }
        }

        func measure(_ webView: WKWebView) {
            webView.evaluateJavaScript("Math.ceil(document.documentElement.getBoundingClientRect().height)") { [weak self] value, _ in
                guard let self, let number = value as? NSNumber else { return }
                let measured = CGFloat(truncating: number)
                if measured > 0, abs(measured - self.height.wrappedValue) > 1 {
                    self.height.wrappedValue = measured
                }
            }
        }
    }

    final class ReadingWebView: WKWebView {
        /// Let the thread scroll; this view is always as tall as its content.
        override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }
    }

    func makeCoordinator() -> Coordinator { Coordinator(height: $height) }

    /// One ephemeral data store for every message, so the web views can share a web content process.
    @MainActor private static let dataStore = WKWebsiteDataStore.nonPersistent()

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = Self.dataStore
        configuration.suppressesIncrementalRendering = true
        let view = ReadingWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.setValue(false, forKey: "drawsBackground")
        view.allowsMagnification = false
        view.allowsBackForwardNavigationGestures = false
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.height = $height
        let identity = (source: source.hashValue, reader: reader, images: imagesAllowed)
        if let loaded = coordinator.loaded, loaded == identity {
            // Same document: only colors or size changed. Update the variables in place and re-measure.
            guard coordinator.appliedVariables != variables, coordinator.isLoaded else { return }
            coordinator.appliedVariables = variables
            view.evaluateJavaScript(Theme.htmlVariablesScript(variables)) { [weak coordinator, weak view] _, _ in
                guard let coordinator, let view else { return }
                coordinator.measure(view)
            }
            return
        }
        coordinator.loaded = identity
        coordinator.appliedVariables = variables
        coordinator.isLoaded = false
        let document = Theme.htmlDocument(source, reader: reader, imagesAllowed: imagesAllowed, variables: variables)
        let imagesAllowed = imagesAllowed
        coordinator.generation += 1
        let generation = coordinator.generation
        Task { @MainActor in
            let rules = await HTMLRules.shared.lists(imagesAllowed: imagesAllowed)
            guard generation == coordinator.generation else { return }
            let controller = view.configuration.userContentController
            controller.removeAllContentRuleLists()
            guard !rules.isEmpty else {
                // Without the blocking rules the email could load trackers: show nothing rather than fail open.
                view.loadHTMLString(Theme.htmlUnavailableDocument, baseURL: nil)
                return
            }
            rules.forEach(controller.add)
            view.loadHTMLString(document, baseURL: nil)
        }
    }
}

/// Compiled WebKit content rules: block every network load, or everything but images.
@MainActor
final class HTMLRules {
    static let shared = HTMLRules()
    private var blockAll: WKContentRuleList?
    private var blockAllButImages: WKContentRuleList?

    func lists(imagesAllowed: Bool) async -> [WKContentRuleList] {
        if imagesAllowed {
            if blockAllButImages == nil {
                blockAllButImages = await compile("LLBlockAllButImages", """
                [{"trigger":{"url-filter":"^https?:","resource-type":["document","style-sheet","script","font","raw",
                  "svg-document","media","popup","ping","fetch","websocket","other"]},"action":{"type":"block"}}]
                """)
            }
            return blockAllButImages.map { [$0] } ?? []
        }
        if blockAll == nil {
            blockAll = await compile("LLBlockAll", """
            [{"trigger":{"url-filter":"^(https?|ftp|wss?):"},"action":{"type":"block"}}]
            """)
        }
        return blockAll.map { [$0] } ?? []
    }

    private func compile(_ identifier: String, _ json: String) async -> WKContentRuleList? {
        await withCheckedContinuation { continuation in
            WKContentRuleListStore.default().compileContentRuleList(forIdentifier: identifier,
                                                                    encodedContentRuleList: json) { list, _ in
                continuation.resume(returning: list)
            }
        }
    }
}
