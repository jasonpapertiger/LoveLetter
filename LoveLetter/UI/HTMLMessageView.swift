import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// One HTML message's viewing choices, shared by its header (Load images, Reader view) and its body.
@Observable
@MainActor
final class HTMLMessageState {
    /// nil: follow the email (designed -> as designed on a sheet, mostly text -> reader view).
    var readerOverride: Bool?
    var loadImages: Bool
    /// The signature and quoted history behind "…".
    var foldOpen = false
    /// Measured after layout: how much of the sheet is blocked images, and how much text the reader view kept.
    var imageShare: Double = 0
    var readerTextLength: Int?
    /// "See original": this email's sheet without the warm tint (when warming is on).
    var showsOriginalColors = false

    init(loadImages: Bool) { self.loadImages = loadImages }
}

/// An HTML email, read in the app's typography: sanitized, JavaScript off, no network loads (remote images
/// only after "Load images"), links open in the browser. Sized to its content so it flows in the thread.
struct HTMLMessageView: View {
    #if DEBUG
    /// Layout probe: render designed mail in reader view (`-ForceReaderHTML YES`).
    static let forceReader = UserDefaults.standard.bool(forKey: "ForceReaderHTML")
    #else
    static let forceReader = false
    #endif
    let html: String
    let bodySize: Double
    /// Mailing-list mail (it has List-Unsubscribe): shown as designed on less evidence.
    var bulk = false
    /// The sender's domain, for "Always load images from …".
    var senderDomain: String?
    /// The message's attachments: pictures the HTML places by cid: come from here.
    var attachments: [MessageAttachment] = []
    let state: HTMLMessageState
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var height: CGFloat = 0
    @State private var foldedHeight: CGFloat = 0

    static func isReader(_ html: String, bulk: Bool, state: HTMLMessageState) -> Bool {
        state.readerOverride ?? (forceReader || !HTMLSanitizer.prepared(html).isDesigned(bulk: bulk))
    }

    var body: some View {
        let prepared = HTMLSanitizer.prepared(html)
        let reader = Self.isReader(html, bulk: bulk, state: state)
        // Reader view shows what's new; the signature and earlier replies fold away behind "…".
        let split = reader ? HTMLSanitizer.split(prepared.html) : nil
        let source = AttachmentLayout.rewritingContentIds(split?.main ?? prepared.html)
        let resolve: (String) async -> URL? = { [attachments, model] cid in
            guard let attachment = attachments.first(where: { ($0.contentId ?? "").caseInsensitiveCompare(cid) == .orderedSame })
            else { return nil }
            return try? await model.attachmentFile(attachment, threadKey: model.openThread?.key ?? "")
        }
        let warm = !reader && model.warmsNewsletters && !state.showsOriginalColors
        let variables = Theme.htmlVariables(palette: palette, size: bodySize, warmth: warm ? model.reader.warmth : nil)
        let littleText = reader && (state.readerTextLength ?? .max) < Theme.readerMinimumText
        VStack(alignment: .leading, spacing: Space.m) {
            // Mostly pictures, not loaded: say so, with the way to load them.
            if !reader, !state.loadImages, prepared.hasRemoteImages, state.imageShare > Theme.mostlyImagesShare,
               model.imagePolicy != .never {
                MostlyImagesBanner(senderDomain: senderDomain) { always in
                    if always, let senderDomain { model.alwaysLoadImages(from: senderDomain) }
                    withAnimation(Motion.gentle(reduceMotion)) { state.loadImages = true }
                }
                .transition(.opacity)
            }
            if littleText {
                // A designed email with little text: nothing to read in reader view.
                HStack(spacing: Space.sm) {
                    Text("There isn\u{2019}t much text in this email").foregroundStyle(palette.muted)
                    Text("\u{00B7}").foregroundStyle(palette.muted)
                    Button("Show original") { withAnimation(Motion.gentle(reduceMotion)) { state.readerOverride = false } }
                        .buttonStyle(QuietTextButtonStyle(emphasized: true))
                }
                .font(TypeScale.ui)
                .transition(.opacity)
            }
            HTMLWebView(source: source, reader: reader, imagesAllowed: state.loadImages, variables: variables,
                        attachmentFile: resolve, height: $height) { imageShare, textLength in
                state.imageShare = imageShare
                state.readerTextLength = reader ? textLength : nil
            }
                .frame(height: littleText ? 0 : max(height, 1))
                // A sheet keeps the email's natural width (scaled down only when the column is narrower).
                .frame(maxWidth: reader ? .infinity : Theme.htmlSheetMaxWidth)
                .background((warm ? Theme.htmlWarmTint(warmth: model.reader.warmth) : Theme.htmlSheetColor)
                                .brightness(palette.colorScheme == .dark ? Theme.htmlSheetDarkBrightness - 1 : 0)
                                .opacity(!reader && height > 0 ? 1 : 0))
                .animation(Motion.gentle(reduceMotion), value: warm)
                .clipShape(RoundedRectangle(cornerRadius: reader ? 0 : Theme.htmlSheetRadius, style: .continuous))
                // Appears once its height is known (no jump), growing into place with the standard motion.
                .opacity(height > 0 && !littleText ? 1 : 0)
                .animation(Motion.gentle(reduceMotion), value: height)
                .animation(Motion.gentle(reduceMotion), value: reader)
                .frame(maxWidth: .infinity)
                #if DEBUG
                .modifier(LayoutProbe.FrameLogger(name: "html-\(html.hashValue)"))
                #endif

            // "…" under the message; open, the signature and earlier messages follow it (muted), with a matching
            // pill at their end so a long history closes without scrolling back up.
            if let folded = split?.folded, !littleText {
                FoldPill(expanded: state.foldOpen) { withAnimation(Motion.reveal(reduceMotion)) { state.foldOpen.toggle() } }
                if state.foldOpen {
                    HTMLWebView(source: "<div id=\"ll-folded\">\(AttachmentLayout.rewritingContentIds(folded))</div>", reader: true,
                                imagesAllowed: state.loadImages, variables: variables, foldedOpen: true,
                                attachmentFile: resolve, height: $foldedHeight)
                        .frame(height: max(foldedHeight, 1))
                        .opacity(foldedHeight > 0 ? 1 : 0)
                        .animation(Motion.gentle(reduceMotion), value: foldedHeight)
                        .transition(.opacity)
                    FoldPill(expanded: true) { withAnimation(Motion.reveal(reduceMotion)) { state.foldOpen = false } }
                        .transition(.opacity)
                }
            }
        }
        .animation(Motion.gentle(reduceMotion), value: littleText)
    }
}

/// On a message's sender line: "Load images" (when it has blocked ones), the warm/original eye, and Reader view /
/// View original (off for now: `offersReaderToggle`).
struct HTMLHeaderControls: View {
    /// The Reader view / View original switch on HTML mail. Hidden for now; each email keeps its default rendering.
    static let offersReaderToggle = false

    let html: String
    let bulk: Bool
    let state: HTMLMessageState
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let reader = HTMLMessageView.isReader(html, bulk: bulk, state: state)
        HStack(spacing: Theme.headerControlsGap) {
            if HTMLSanitizer.prepared(html).hasRemoteImages, !state.loadImages, model.imagePolicy != .never {
                Button("Load images") { withAnimation(Motion.gentle(reduceMotion)) { state.loadImages = true } }
                    .buttonStyle(QuietTextButtonStyle())
                    .help("Remote images can tell the sender you opened this")
            }
            // A warmed sheet: see the email's own colours (and back).
            if !reader, model.warmsNewsletters {
                QuietIconButton(systemName: state.showsOriginalColors ? "sun.min" : "eye",
                                label: state.showsOriginalColors ? "Warm it up" : "See original") {
                    withAnimation(Motion.gentle(reduceMotion)) { state.showsOriginalColors.toggle() }
                }
            }
            if Self.offersReaderToggle {
                Button(reader ? "View original" : "Reader view") {
                    withAnimation(Motion.gentle(reduceMotion)) { state.readerOverride = !reader }
                }
                .buttonStyle(QuietTextButtonStyle())
            }
        }
        .focusable(false)
    }
}

/// "This email is mostly images", with Load images and Always for <domain>.
struct MostlyImagesBanner: View {
    let senderDomain: String?
    /// true: always, for this sender's domain.
    let load: (Bool) -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: "photo").font(.system(size: Glyph.compact)).foregroundStyle(palette.muted)
            Text("This email is mostly images").foregroundStyle(palette.muted)
            Text("\u{00B7}").foregroundStyle(palette.muted)
            Button("Load images") { load(false) }.buttonStyle(QuietTextButtonStyle(emphasized: true))
            if let senderDomain {
                Text("\u{00B7}").foregroundStyle(palette.muted)
                Button("Always for \(senderDomain)") { load(true) }.buttonStyle(QuietTextButtonStyle())
            }
            Spacer(minLength: 0)
        }
        .font(TypeScale.ui)
        .lineLimit(1)
    }
}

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
    /// Pictures the email places with cid: (served by the app, fetched on demand and cached).
    var attachmentFile: ((String) async -> URL?)? = nil
    @Binding var height: CGFloat
    /// After layout: the share of the page that is blocked images, and the visible text length.
    var onAnalysis: ((Double, Int) -> Void)? = nil

    /// Serves ll-cid:<content id> from the message's attachments (the email's own placed pictures).
    final class AttachmentScheme: NSObject, WKURLSchemeHandler {
        var resolve: ((String) async -> URL?)?
        private var stopped: Set<ObjectIdentifier> = []

        func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
            let id = (task.request.url?.absoluteString ?? "").dropFirst(AttachmentLayout.scheme.count + 1)
            let cid = String(id).removingPercentEncoding ?? String(id)
            let key = ObjectIdentifier(task)
            Task { @MainActor in
                let file = await self.resolve?(cid)
                guard !self.stopped.contains(key) else { self.stopped.remove(key); return }
                guard let file, let data = try? Data(contentsOf: file), let url = task.request.url else {
                    task.didFailWithError(URLError(.fileDoesNotExist)); return
                }
                let type = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                task.didReceive(URLResponse(url: url, mimeType: type, expectedContentLength: data.count, textEncodingName: nil))
                task.didReceive(data)
                task.didFinish()
            }
        }

        func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) { stopped.insert(ObjectIdentifier(task)) }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let attachments = AttachmentScheme()
        var onAnalysis: ((Double, Int) -> Void)?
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
            let reader = loaded?.reader ?? true, images = loaded?.images ?? false
            // Sheet: the sender's outer backdrop goes, and blocked images become quiet boxes at their size.
            // Reader: the layout's backgrounds, borders, widths, spacers and empty cells go; images read as alt text.
            let script = (reader ? HTMLWebView.readerCleanScript(imagesAllowed: images)
                                 : HTMLWebView.dropBackdropScript + ";" + HTMLWebView.placeholderScript(imagesAllowed: images))
            webView.evaluateJavaScript(script) { [weak self, weak webView] value, _ in
                guard let self, let webView else { return }
                if let values = value as? [NSNumber], values.count == 2 {
                    self.onAnalysis?(values[0].doubleValue, values[1].intValue)
                }
                self.measure(webView)
            }
            measure(webView)
            // Allowed images arrive after the document: keep measuring until every image has finished (or 20s),
            // so a sheet doesn't stay at its image-less height with the pictures clipped away.
            for delay in [0.3, 1.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak webView] in
                    guard let self, let webView else { return }
                    self.measure(webView)
                }
            }
            if images { followImages(webView, generation: generation, attempts: 40) }
        }

        /// Re-measures every half second while images are still loading (stops when all are complete, the view
        /// reloads, or after `attempts`).
        func followImages(_ webView: WKWebView, generation: Int, attempts: Int) {
            guard attempts > 0 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self, weak webView] in
                guard let self, let webView, self.generation == generation else { return }
                self.measure(webView)
                webView.evaluateJavaScript("Array.prototype.every.call(document.images, function(i){ return i.complete; })") {
                    [weak self, weak webView] value, _ in
                    guard let self, let webView, (value as? Bool) != true else {
                        if let self, let webView { self.measure(webView) }
                        return
                    }
                    self.followImages(webView, generation: generation, attempts: attempts - 1)
                }
            }
        }

        /// Height of the content; a designed email wider than the column (fixed 600-700 px tables) is scaled
        /// down to fit, so there's never a sideways scroll.
        func measure(_ webView: WKWebView) {
            // The body's full width (overflow included) plus the sheet's padding, against the visible width.
            // Height: the largest of the page's measures (an email that sets height:100% would otherwise measure as
            // the view's own, initially 1pt, height).
            let script = "(function(){var d=document.documentElement,s=getComputedStyle(d),b=document.body;"
                + "return [(b?b.scrollWidth:0)+parseFloat(s.paddingLeft)+parseFloat(s.paddingRight),"
                + "d.clientWidth,Math.ceil(Math.max(d.getBoundingClientRect().height,d.scrollHeight,"
                + "b?b.scrollHeight+parseFloat(s.paddingTop)+parseFloat(s.paddingBottom):0))];})()"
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
    @MainActor static let dataStore = WKWebsiteDataStore.nonPersistent()

    #if DEBUG
    /// How many web views have been made (the thread probe reports it).
    @MainActor static var made = 0
    #endif

    func makeNSView(context: Context) -> WKWebView {
        #if DEBUG
        Self.made += 1
        #endif
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(context.coordinator.attachments, forURLScheme: AttachmentLayout.scheme)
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
        coordinator.attachments.resolve = attachmentFile
        coordinator.height = $height
        coordinator.onAnalysis = onAnalysis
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
    /// Sheet, images not loaded: each blocked image becomes a quiet box at its declared size with its alt text, so
    /// the layout still reads; 1×1 trackers just go. Returns [share of the page that is boxes, text length].
    static func placeholderScript(imagesAllowed: Bool) -> String {
        """
        (function(){
          var b = document.body; if (!b) return [0, 0];
          function remote(i){ return /^(https?:)?\\/\\//i.test(i.getAttribute('src') || ''); }
          Array.prototype.slice.call(b.querySelectorAll('img')).forEach(function(i){
            var w = parseInt(i.getAttribute('width')) || 0, h = parseInt(i.getAttribute('height')) || 0;
            if (w && w <= 2 && h && h <= 2) { i.remove(); return; }
            if (\(imagesAllowed ? "true" : "false") || !remote(i)) return;
            var d = document.createElement('div'); d.className = 'll-img';
            if (w) d.style.width = w + 'px';
            d.style.height = (h || (w ? Math.round(w * 0.5) : 80)) + 'px';
            var alt = (i.getAttribute('alt') || '').trim();
            if (alt) { var t = document.createElement('span'); t.textContent = alt; d.appendChild(t); }
            i.parentNode.replaceChild(d, i);
          });
          var page = b.getBoundingClientRect(), area = Math.max(1, page.width * page.height), boxes = 0;
          b.querySelectorAll('.ll-img').forEach(function(d){ var r = d.getBoundingClientRect(); boxes += r.width * r.height; });
          return [Math.min(1, boxes / area), (b.innerText || '').replace(/\\s+/g, ' ').trim().length];
        })()
        """
    }

    /// Reader view of a laid-out email: backgrounds, borders, fixed sizes, spacer images and empty rows/cells go;
    /// blocked images read as their alt text (or nothing). Returns [0, the text length that's left].
    static func readerCleanScript(imagesAllowed: Bool) -> String {
        """
        (function(){
          var b = document.body; if (!b) return [0, 0];
          var props = ['background','background-color','background-image','border','border-top','border-bottom',
                       'border-left','border-right','width','min-width','max-width','height','min-height'];
          Array.prototype.slice.call(b.querySelectorAll('*')).forEach(function(e){
            props.forEach(function(p){ e.style.removeProperty(p); });
            ['bgcolor','background','border'].forEach(function(a){ e.removeAttribute(a); });
            if (e.tagName !== 'IMG') { e.removeAttribute('width'); e.removeAttribute('height'); }
          });
          Array.prototype.slice.call(b.querySelectorAll('img')).forEach(function(i){
            var w = parseInt(i.getAttribute('width')) || 0, h = parseInt(i.getAttribute('height')) || 0;
            var remote = /^(https?:)?\\/\\//i.test(i.getAttribute('src') || '');
            var spacer = (w && w <= 4) || (h && h <= 4);
            if (!spacer && (\(imagesAllowed ? "true" : "false") || !remote)) return;
            var alt = (i.getAttribute('alt') || '').trim();
            if (alt && !spacer) { var s = document.createElement('span'); s.className = 'll-alt'; s.textContent = alt;
                                  i.parentNode.replaceChild(s, i); }
            else { i.remove(); }
          });
          var changed = true, rounds = 0;
          while (changed && rounds++ < 8) {
            changed = false;
            Array.prototype.slice.call(b.querySelectorAll('td,th,tr,tbody,table,div,p,center,span,a,font')).forEach(function(e){
              if (!(e.textContent || '').trim() && !e.querySelector('img,hr,br') && e.parentNode) { e.remove(); changed = true; }
            });
          }
          return [0, (b.innerText || '').replace(/\\s+/g, ' ').trim().length];
        })()
        """
    }

    /// Many designed emails wrap a white card in a full-width colored backdrop with padding, which would show as
    /// bands (a second frame) inside the sheet. Finds the backdrop (the first background on the way in) and the card
    /// (the first 300-720 wide box with its own, different background), then clears every backdrop-colored element
    /// outside the card, and drops the padding, margins and empty spacer rows around it. Footers on the backdrop stay,
    /// on clear ground. An email that is one background throughout is untouched.
    static let dropBackdropScript = """
    (function(){
      var body = document.body; if (!body) return 0;
      function bg(e){ var c = getComputedStyle(e).backgroundColor; return (c && c !== 'rgba(0, 0, 0, 0)' && c !== 'transparent') ? c : null; }
      // The card: the first box 300-720 wide with its own background, sitting inside an ancestor painted a
      // different colour (the backdrop). Found from the card outwards, so a hidden preheader or a logo on the
      // backdrop before it doesn't matter.
      function backdropOf(e){
        var own = bg(e);
        // Up to <body> only: the page around it is ours, not the email's.
        for (var a = e.parentElement; a && a !== body.parentElement; a = a.parentElement) { var c = bg(a); if (c && c !== own) return c; }
        return null;
      }
      var total = (body.innerText || '').length;
      var card = null, backdrop = null, all = body.querySelectorAll('table,td,div,center');
      for (var i = 0; i < all.length && !card; i++) {
        var e = all[i], w = e.getBoundingClientRect().width;
        if (!bg(e) || w < 300 || w > 720) continue;
        // It holds most of the email (not a callout box inside a plain one).
        if ((e.innerText || '').length < 0.5 * total) continue;
        var b = backdropOf(e);
        if (b) { card = e; backdrop = b; }
      }
      if (!card) return 0;
      function clear(e){
        e.style.setProperty('background', 'transparent', 'important');
        e.removeAttribute('bgcolor'); e.removeAttribute('background');
      }
      // Everything outside the card painted the backdrop colour (bands, side cells, the footer's ground) goes clear.
      if (bg(body) === backdrop) clear(body);
      Array.prototype.forEach.call(body.querySelectorAll('*'), function(e){
        if (!card.contains(e) && !e.contains(card) && bg(e) === backdrop) clear(e);
      });
      // The card's ancestors: clear, and no padding/margins or spacing that made bands around it.
      for (var a = card.parentElement; a && a !== body.parentElement; a = a.parentElement) {
        if (bg(a) === backdrop || bg(a) === null || a === body) clear(a);
        ['padding-top','padding-bottom','margin-top','margin-bottom'].forEach(function(p){ a.style.setProperty(p, '0', 'important'); });
        if (a.tagName === 'TABLE') { a.setAttribute('cellpadding', '0'); a.setAttribute('cellspacing', '0'); }
      }
      // Spacer rows/cells before and after the card's row (empty, just height).
      var row = card.closest('tr');
      while (row) {
        [row.previousElementSibling, row.nextElementSibling].forEach(function(r){
          if (r && !(r.textContent || '').trim() && !r.querySelector('img')) r.style.setProperty('display', 'none', 'important');
        });
        row = row.parentElement ? row.parentElement.closest('tr') : null;
      }
      card.style.setProperty('margin-top', '0', 'important'); card.style.setProperty('margin-bottom', '0', 'important');
      return 1;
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
