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

    private var sanitized: String { HTMLSanitizer.sanitize(html) }
    private var hasRemoteImages: Bool { HTMLSanitizer.hasRemoteImages(html) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HTMLWebView(document: Theme.htmlDocument(sanitized, reader: !original, palette: palette, size: bodySize,
                                                     imagesAllowed: loadImages),
                        imagesAllowed: loadImages,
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
    let document: String
    let imagesAllowed: Bool
    @Binding var height: CGFloat

    final class Coordinator: NSObject, WKNavigationDelegate {
        var loaded: String?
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

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        configuration.suppressesIncrementalRendering = true
        let view = ReadingWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.setValue(false, forKey: "drawsBackground")
        view.allowsMagnification = false
        view.allowsBackForwardNavigationGestures = false
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.height = $height
        let key = "\(imagesAllowed)|\(document)"
        guard context.coordinator.loaded != key else { return }
        context.coordinator.loaded = key
        let document = document
        let imagesAllowed = imagesAllowed
        Task { @MainActor in
            let rules = await HTMLRules.shared.lists(imagesAllowed: imagesAllowed)
            let controller = view.configuration.userContentController
            controller.removeAllContentRuleLists()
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
