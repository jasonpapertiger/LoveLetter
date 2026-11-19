import Foundation

/// Splits a conversational HTML email into what's new and what can fold away behind "…": the signature, quoted
/// replies (Gmail, Apple Mail, Outlook, Thunderbird; "On … wrote:", "-----Original Message-----", Outlook's
/// From/Sent block) and everything after the first of them. A forwarded message stays visible (that's the point of
/// a forward). Also tidies what's left: runs of empty lines become one gap, leading/trailing empties go, and bare
/// long links show as their domain and a path ellipsis (the link itself is kept).
enum MailSplitter {
    struct Split: Equatable {
        let main: String
        /// The signature, quoted history and anything after them; nil when there's nothing to fold.
        let folded: String?
    }

    /// Elements that start the foldable part.
    private static let markerXPaths = [
        "//*[contains(concat(' ', normalize-space(@class), ' '), ' gmail_quote ')]",
        "//*[contains(concat(' ', normalize-space(@class), ' '), ' gmail_quote_container ')]",
        "//*[contains(concat(' ', normalize-space(@class), ' '), ' gmail_signature ')]",
        "//*[@data-smartmail='gmail_signature']",
        "//blockquote[@type='cite']",
        "//*[@id='divRplyFwdMsg']",
        "//*[@id='appendonsend']",
        "//*[@id='Signature']",
        "//*[@id='stopSpelling']",
        "//*[contains(concat(' ', normalize-space(@class), ' '), ' moz-cite-prefix ')]",
        "//*[contains(concat(' ', normalize-space(@class), ' '), ' moz-signature ')]",
    ]

    /// How many text nodes after "From:" may hold "Sent:" in Outlook's header block.
    static let sentLookahead = 8

    static func split(_ html: String) -> Split {
        autoreleasepool { splitNow(html) }
    }

    private static func splitNow(_ html: String) -> Split {
        guard let document = try? XMLDocument(xmlString: "<html><body>\(html)</body></html>",
                                              options: [.documentTidyHTML]),
              let body = (try? document.nodes(forXPath: "//body"))?.first as? XMLElement
        else { return Split(main: html, folded: nil) }
        document.documentContentKind = .html

        // Document order, to find the earliest marker.
        var order: [ObjectIdentifier: Int] = [:]
        func number(_ node: XMLNode) {
            order[ObjectIdentifier(node)] = order.count
            node.children?.forEach(number)
        }
        number(body)

        var candidates: [XMLNode] = markerXPaths.flatMap { (try? body.nodes(forXPath: $0)) ?? [] }
            .filter { !isForward($0) }
        // Text markers: "On … wrote:", "-----Original Message-----", Outlook's "From: … Sent: …", the "-- " delimiter.
        let texts = (try? body.nodes(forXPath: ".//text()")) ?? []
        let lines = texts.map { ($0.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        for (i, text) in texts.enumerated() {
            let line = lines[i]
            if isQuoteIntro(line) || line == "--" || line == "-- " {
                candidates.append(text)
            } else if line.hasPrefix("From:"), let parent = text.parent,
                      // Outlook's header block: "Sent:" within the next few lines (checked line by line, not by
                      // reading the whole enclosing block, which made long threads quadratic).
                      line.contains("Sent:") || lines[(i + 1)..<min(i + 1 + Self.sentLookahead, lines.count)].contains(where: { $0.hasPrefix("Sent:") || $0.contains("Sent:") }) {
                candidates.append(parent)
            }
        }
        let start = candidates.min { (order[ObjectIdentifier($0)] ?? .max) < (order[ObjectIdentifier($1)] ?? .max) }

        var folded: String?
        if let start, start !== body {
            // The marker and everything after it, at every level up to <body>.
            var moving: [XMLNode] = []
            var current: XMLNode = start
            var first = true
            while let parent = current.parent, parent !== body.parent {
                var sibling: XMLNode? = first ? current : current.nextSibling
                while let node = sibling { moving.append(node); sibling = node.nextSibling }
                first = false
                if parent === body { break }
                current = parent
            }
            let foldedHTML = moving.map { $0.xmlString }.joined()
            moving.forEach { $0.detach() }
            if !foldedHTML.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { folded = clean(foldedHTML) }
        }
        tidyGaps(body)
        shortenBareLinks(body)
        let main = clean(body.children?.map { $0.xmlString }.joined() ?? "")
        // Nothing but a quote: show it all rather than folding everything away.
        if visibleText(main).isEmpty { return Split(main: html, folded: nil) }
        return Split(main: main, folded: folded)
    }

    // MARK: - Pieces

    private static func isForward(_ node: XMLNode) -> Bool {
        let head = String((node.stringValue ?? "").prefix(300))
        return head.range(of: "Forwarded message", options: .caseInsensitive) != nil
            || head.range(of: "Begin forwarded message", options: .caseInsensitive) != nil
    }

    private static func isQuoteIntro(_ line: String) -> Bool {
        (line.hasPrefix("On ") && line.hasSuffix("wrote:") && line.count < 300)
            || line.range(of: "^-{2,}\\s*Original Message\\s*-{2,}$", options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func isEmptyBlock(_ node: XMLNode) -> Bool {
        guard let element = node as? XMLElement, let name = element.name?.lowercased(), ["div", "p"].contains(name)
        else { return false }
        let text = (element.stringValue ?? "").replacingOccurrences(of: "\u{00A0}", with: " ")
        guard text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return ((try? element.nodes(forXPath: ".//img|.//table|.//hr")) ?? []).isEmpty
    }

    /// Runs of empty lines (Gmail's <div><br></div>) become a single gap; empty lines at the very start or end go.
    private static func tidyGaps(_ body: XMLElement) {
        let blocks = ((try? body.nodes(forXPath: ".//div|.//p")) ?? []).filter(isEmptyBlock)
        for block in blocks {
            var previous = block.previousSibling
            while let node = previous, node.kind == .text, (node.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                previous = node.previousSibling
            }
            if let previous, isEmptyBlock(previous) { block.detach() }
        }
        // Empty lines at the very start or end go, also inside wrappers (Gmail wraps everything in a <div dir="ltr">).
        func trimEdges(_ element: XMLElement, depth: Int, _ next: (XMLElement) -> XMLNode?) {
            while let node = next(element) {
                let blank = node.kind == .text && (node.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let br = (node as? XMLElement)?.name?.lowercased() == "br"
                if blank || br || isEmptyBlock(node) { node.detach(); continue }
                if depth < 4, let inner = node as? XMLElement, ["div", "p", "span"].contains(inner.name?.lowercased() ?? "") {
                    trimEdges(inner, depth: depth + 1, next)
                }
                break
            }
        }
        trimEdges(body, depth: 0) { $0.children?.first }
        trimEdges(body, depth: 0) { $0.children?.last }
    }

    /// A link whose text is its own long URL reads as "example.com/…".
    private static func shortenBareLinks(_ body: XMLElement) {
        for case let link as XMLElement in (try? body.nodes(forXPath: ".//a[@href]")) ?? [] {
            let text = (link.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.count > 40, text.hasPrefix("http"), let url = URL(string: text), let host = url.host else { continue }
            let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            link.stringValue = url.path.count > 1 ? bare + "/\u{2026}" : bare
        }
    }

    /// The HTML serializer writes void elements as <br></br>, which HTML reads as two line breaks.
    private static func clean(_ html: String) -> String {
        html.replacingOccurrences(of: "</(br|img|hr|wbr|col|source|area|meta|input)>", with: "",
                                  options: [.regularExpression, .caseInsensitive])
    }

    private static func visibleText(_ html: String) -> String {
        html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
