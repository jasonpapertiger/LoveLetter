import AppKit
import SwiftUI
import WebKit

/// An HTML email, read in the app's typography: sanitized, JavaScript off, no network loads (remote images
/// only after "Load images"), links open in the browser. Sized to its content so it flows in the thread.
struct HTMLMessageView: View {
    /// Mailing-list mail (it has List-Unsubscribe): shown as designed on less evidence.
    var bulk = false
    #if DEBUG
    /// Layout probe: render designed mail in reader view (`-ForceReaderHTML YES`).
    static let forceReader = UserDefaults.standard.bool(forKey: "ForceReaderHTML")
    #else
    static let forceReader = false
    #endif
    let html: String
    let bodySize: Double
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var height: CGFloat = 0
    @State private var loadImages = false
    /// nil: follow the email (designed -> as designed on a sheet, mostly text -> reader view).
    @State private var readerOverride: Bool?
    /// The signature and quoted history behind "…".
    @State private var foldOpen = false
    @State private var foldedHeight: CGFloat = 0

    var body: some View {
        let prepared = HTMLSanitizer.prepared(html)
        let hasRemoteImages = prepared.hasRemoteImages
        let reader = readerOverride ?? (Self.forceReader || !prepared.isDesigned(bulk: bulk))
        // Reader view shows what's new; the signature and earlier replies fold away behind "…".
        let split = reader ? HTMLSanitizer.split(prepared.html) : nil
        let source = split?.main ?? prepared.html
        let variables = Theme.htmlVariables(palette: palette, size: bodySize)
        VStack(alignment: .leading, spacing: 12) {
            HTMLWebView(source: source, reader: reader, imagesAllowed: loadImages, variables: variables,
                        height: $height)
                .frame(height: max(height, 1))
                // A sheet keeps the email's natural width (scaled down only when the column is narrower).
                .frame(maxWidth: reader ? .infinity : Theme.htmlSheetMaxWidth)
                .background(reader ? Color.clear : Theme.htmlSheetColor.opacity(height > 0 ? 1 : 0))
                .clipShape(RoundedRectangle(cornerRadius: reader ? 0 : Theme.htmlSheetRadius, style: .continuous))
                // Appears once its height is known (no jump), growing into place with the standard motion.
                .opacity(height > 0 ? 1 : 0)
                .animation(Motion.gentle(reduceMotion), value: height)
                .animation(Motion.gentle(reduceMotion), value: reader)
                .frame(maxWidth: .infinity)
                #if DEBUG
                .modifier(LayoutProbe.FrameLogger(name: "html-\(html.hashValue)"))
                #endif

            // "…" under the message; open, the signature and earlier messages follow it (muted), with a matching
            // pill at their end so a long history closes without scrolling back up.
            if let folded = split?.folded {
                FoldPill(expanded: foldOpen) { withAnimation(Motion.reveal(reduceMotion)) { foldOpen.toggle() } }
                if foldOpen {
                    HTMLWebView(source: "<div id=\"ll-folded\">\(folded)</div>", reader: true, imagesAllowed: loadImages,
                                variables: variables, foldedOpen: true, height: $foldedHeight)
                        .frame(height: max(foldedHeight, 1))
                        .opacity(foldedHeight > 0 ? 1 : 0)
                        .animation(Motion.gentle(reduceMotion), value: foldedHeight)
                        .transition(.opacity)
                    FoldPill(expanded: true) { withAnimation(Motion.reveal(reduceMotion)) { foldOpen = false } }
                        .transition(.opacity)
                }
            }

            HStack(spacing: Theme.composerFooterSpacing) {
                if hasRemoteImages && !loadImages {
                    Button("Load images") { withAnimation(Motion.gentle(reduceMotion)) { loadImages = true } }
                        .buttonStyle(QuietTextButtonStyle())
                        .help("Remote images can tell the sender you opened this")
                }
                Button(reader ? "View original" : "Reader view") {
                    withAnimation(Motion.gentle(reduceMotion)) { readerOverride = !reader }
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
    /// Reader view: whether the folded part (#ll-folded) shows; toggled without reloading.
    var foldedOpen = false
    @Binding var height: CGFloat

    final class Coordinator: NSObject, WKNavigationDelegate {
        /// What's loaded: the document identity (source, mode, images), not the whole string.
        var loaded: (source: Int, reader: Bool, images: Bool)?
        var appliedVariables: [String: String] = [:]
        var appliedFoldedOpen = false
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
            if loaded?.reader == false {
                // On the sheet, the sender's outer backdrop (a colored band around their card) goes.
                webView.evaluateJavaScript(HTMLWebView.dropBackdropScript) { [weak self, weak webView] _, _ in
                    guard let self, let webView else { return }
                    self.measure(webView)
                }
            }
            measure(webView)
            // Allowed images arrive after the document; measure again once they've had a moment.
            for delay in [0.3, 1.0, 2.5] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak webView] in
                    guard let self, let webView else { return }
                    self.measure(webView)
                }
            }
        }

        /// Height of the content; a designed email wider than the column (fixed 600-700 px tables) is scaled
        /// down to fit, so there's never a sideways scroll.
        func measure(_ webView: WKWebView) {
            // The body's full width (overflow included) plus the sheet's padding, against the visible width.
            let script = "(function(){var d=document.documentElement,s=getComputedStyle(d),b=document.body;"
                + "return [(b?b.scrollWidth:0)+parseFloat(s.paddingLeft)+parseFloat(s.paddingRight),"
                + "d.clientWidth,Math.ceil(d.getBoundingClientRect().height)];})()"
            webView.evaluateJavaScript(script) { [weak self, weak webView] value, _ in
                guard let self, let webView, let values = value as? [NSNumber], values.count == 3 else { return }
                let contentWidth = CGFloat(truncating: values[0]), viewWidth = CGFloat(truncating: values[1])
                let cssHeight = CGFloat(truncating: values[2])
                if contentWidth > viewWidth + 1, viewWidth > 0 {
                    let zoom = max(0.5, webView.pageZoom * viewWidth / contentWidth)
                    if abs(zoom - webView.pageZoom) > 0.01 {
                        webView.pageZoom = zoom
                        DispatchQueue.main.async { [weak self, weak webView] in
                            guard let self, let webView else { return }
                            self.measure(webView)
                        }
                        return
                    }
                }
                let measured = ceil(cssHeight * webView.pageZoom)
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
            // Same document: only colors, size or the fold changed. Update in place and re-measure.
            guard coordinator.isLoaded,
                  coordinator.appliedVariables != variables || coordinator.appliedFoldedOpen != foldedOpen else { return }
            coordinator.appliedVariables = variables
            coordinator.appliedFoldedOpen = foldedOpen
            let script = Theme.htmlVariablesScript(variables) + ";" + Theme.htmlFoldScript(open: foldedOpen)
            view.evaluateJavaScript(script) { [weak coordinator, weak view] _, _ in
                guard let coordinator, let view else { return }
                coordinator.measure(view)
            }
            return
        }
        coordinator.loaded = identity
        coordinator.appliedVariables = variables
        coordinator.appliedFoldedOpen = foldedOpen
        coordinator.isLoaded = false
        view.pageZoom = 1
        let document = Theme.htmlDocument(source, reader: reader, imagesAllowed: imagesAllowed, variables: variables,
                                          foldedOpen: foldedOpen)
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

extension HTMLWebView {
    /// Many designed emails wrap a white card in a full-width colored backdrop with padding, which would show as
    /// bands inside the sheet. Walks the single-child chain from <body>; if a wrapper with a background holds a
    /// deeper element with a different background (the card), the wrappers become transparent and lose their
    /// vertical padding/margins and empty spacer rows. An email that is one background throughout is untouched.
    static let dropBackdropScript = """
    (function(){
      var body = document.body; if (!body) return 0;
      function bg(e){ var c = getComputedStyle(e).backgroundColor; return (c && c !== 'rgba(0, 0, 0, 0)' && c !== 'transparent') ? c : null; }
      function empty(e){ return !(e.innerText || '').trim() && !e.querySelector('img,svg,video,hr') && e.offsetHeight < 60; }
      function visible(e){ return e.offsetHeight > 0 && ['STYLE','SCRIPT','META','TITLE'].indexOf(e.tagName) < 0; }
      var chain = [body], e = body;
      for (var i = 0; i < 16; i++) {
        var kids = Array.prototype.filter.call(e.children, visible);
        var spacers = [];
        while (kids.length > 1 && empty(kids[0])) spacers.push(kids.shift());
        while (kids.length > 1 && empty(kids[kids.length - 1])) spacers.push(kids.pop());
        if (kids.length !== 1) break;
        e.__spacers = spacers; e = kids[0]; chain.push(e);
      }
      var backdrop = null, card = -1;
      for (var j = 0; j < chain.length; j++) {
        var c = bg(chain[j]);
        if (!c) continue;
        if (backdrop === null) backdrop = c;
        else if (c !== backdrop) { card = j; break; }
      }
      if (card < 0) return 0;
      for (var k = 0; k < card; k++) {
        var w = chain[k], st = w.style;
        st.setProperty('background', 'transparent', 'important');
        w.removeAttribute('bgcolor');
        ['padding-top','padding-bottom','margin-top','margin-bottom'].forEach(function(p){ st.setProperty(p, '0', 'important'); });
        if (w.tagName === 'TABLE') { w.setAttribute('cellpadding', '0'); w.setAttribute('cellspacing', '0'); }
        (w.__spacers || []).forEach(function(s){ s.style.setProperty('display', 'none', 'important'); });
      }
      ['margin-top','margin-bottom'].forEach(function(p){ chain[card].style.setProperty(p, '0', 'important'); });
      return card;
    })()
    """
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
            [{"trigger":{"url-filter":"^https?:"},"action":{"type":"block"}},
             {"trigger":{"url-filter":"^ftp:"},"action":{"type":"block"}},
             {"trigger":{"url-filter":"^wss?:"},"action":{"type":"block"}}]
            """)
        }
        return blockAll.map { [$0] } ?? []
    }

    private func compile(_ identifier: String, _ json: String) async -> WKContentRuleList? {
        await withCheckedContinuation { continuation in
            WKContentRuleListStore.default().compileContentRuleList(forIdentifier: identifier,
                                                                    encodedContentRuleList: json) { list, error in
                if let error { NSLog("Content rules %@ failed to compile: %@", identifier, String(describing: error)) }
                continuation.resume(returning: list)
            }
        }
    }
}
