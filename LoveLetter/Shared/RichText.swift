import Foundation

/// The composer's body as plain data: styled runs over text whose lines are paragraphs.
/// Lines starting with "• " are bullet items. Codable so drafts can be saved as-is.
struct RichText: Codable, Equatable, Sendable {
    struct Run: Codable, Equatable, Sendable {
        var text: String
        var bold = false
        var italic = false
        var link: String? = nil
        /// Shown muted (the signature); doesn't count as something written.
        var quiet = false
        /// An inline picture (a file kept on this Mac): its text is the one object-replacement character.
        var image: String? = nil
    }

    /// The character an inline picture stands on in the text.
    static let imageCharacter = "\u{FFFC}"

    /// The pictures in the body, in order (each once).
    var inlineImages: [String] {
        var seen = Set<String>()
        return runs.compactMap(\.image).filter { seen.insert($0).inserted }
    }

    /// How the HTML refers to an inline picture (its MIME part's Content-ID).
    static func contentId(_ path: String) -> String {
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        return "ll-" + name.filter { $0.isLetter || $0.isNumber || $0 == "-" } + "@loveletter"
    }

    var runs: [Run] = []

    static let bulletPrefix = "\u{2022} "

    var string: String { runs.map(\.text).joined() }
    /// Nothing written yet (a signature alone doesn't count).
    var isBlank: Bool {
        !runs.contains { $0.image != nil }
            && runs.filter { !$0.quiet }.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// A fresh body: an empty first line for writing, then the signature (quiet, still editable).
    static func withSignature(_ signature: String) -> RichText {
        let text = signature.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return RichText() }
        return RichText(runs: [Run(text: "\n\n"), Run(text: text, quiet: true)])
    }

    /// Text for the text/plain part: bullets become "- ", links keep their URL in parentheses.
    var plainText: String {
        let text = runs.map { run in
            if run.image != nil { return "" }   // pictures are in the HTML (and the message's parts)
            guard let link = run.link, link != run.text else { return run.text }
            return "\(run.text) (\(link))"
        }.joined()
        return text.components(separatedBy: "\n").map { line in
            line.hasPrefix(Self.bulletPrefix) ? "- " + line.dropFirst(Self.bulletPrefix.count) : line
        }.joined(separator: "\n")
    }

    /// Plain text with blank lines between paragraphs, the way the reading pane expects message bodies.
    var readingText: String {
        plainText.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .joined(separator: "\n\n")
    }

    /// Simple HTML for the text/html part: one <div> per line, <ul> for bullet runs, <b>/<i>/<a>.
    var html: String {
        var lines: [[Run]] = [[]]
        for run in runs {
            let pieces = run.text.components(separatedBy: "\n")
            for (index, piece) in pieces.enumerated() {
                if index > 0 { lines.append([]) }
                if !piece.isEmpty {
                    lines[lines.count - 1].append(Run(text: piece, bold: run.bold, italic: run.italic, link: run.link,
                                                      quiet: run.quiet, image: run.image))
                }
            }
        }
        func inline(_ runs: [Run]) -> String {
            runs.map { run in
                if let image = run.image {
                    return "<img src=\"cid:\(Self.contentId(image))\" alt=\"\" style=\"max-width:100%;height:auto;border-radius:8px\">"
                }
                var html = Self.escape(run.text)
                if run.bold { html = "<b>\(html)</b>" }
                if run.italic { html = "<i>\(html)</i>" }
                if let link = run.link { html = "<a href=\"\(Self.escape(link))\">\(html)</a>" }
                if run.quiet { html = "<span style=\"color:#888888\">\(html)</span>" }
                return html
            }.joined()
        }
        var out = ""
        var inList = false
        for line in lines {
            let text = line.map(\.text).joined()
            if text.hasPrefix(Self.bulletPrefix) {
                if !inList { out += "<ul>"; inList = true }
                var items = line
                items[0].text = String(items[0].text.dropFirst(Self.bulletPrefix.count))
                out += "<li>\(inline(items))</li>"
            } else {
                if inList { out += "</ul>"; inList = false }
                out += text.isEmpty ? "<div><br></div>" : "<div>\(inline(line))</div>"
            }
        }
        if inList { out += "</ul>" }
        return "<div dir=\"ltr\">\(out)</div>"
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
