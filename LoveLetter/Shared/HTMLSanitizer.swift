import Foundation

/// Makes email HTML safe to show: no scripts, frames, forms, embeds, event handlers, javascript: links,
/// meta refreshes or external stylesheets. (Network loads are also blocked separately in the web view.)
enum HTMLSanitizer {
    /// A sanitized email and whether it has remote images, computed once per HTML string.
    struct Prepared: Sendable {
        let html: String
        let hasRemoteImages: Bool
        /// How strongly it looks laid out by the sender (newsletter, receipt, marketing): see `designScore`.
        let designScore: Int
        /// Written in a mail client (a reply, a signature, quoted history), however it's formatted.
        let isConversational: Bool

        /// Shown as designed, on the white sheet; otherwise in the app's reader view. Bulk mail (it has
        /// List-Unsubscribe) needs less evidence; mail from a person needs more.
        func isDesigned(bulk: Bool) -> Bool {
            designScore + (bulk ? 1 : 0) >= (isConversational ? 3 : 2)
        }
        var isDesigned: Bool { isDesigned(bulk: false) }
    }

    private final class Box: NSObject {
        let value: Prepared
        init(_ value: Prepared) { self.value = value }
    }

    nonisolated(unsafe) private static let cache: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        cache.countLimit = 200
        return cache
    }()

    static func prepared(_ html: String) -> Prepared {
        let key = html as NSString
        if let hit = cache.object(forKey: key) { return hit.value }
        let value = Prepared(html: sanitize(html), hasRemoteImages: hasRemoteImages(html), designScore: designScore(html),
                             isConversational: isConversational(html))
        cache.setObject(Box(value), forKey: key)
        return value
    }

    private static let removeBlocks = ["script", "iframe", "object", "form", "noscript", "frameset", "applet"]
    private static let removeTags = ["embed", "link", "base", "frame", "input", "button", "textarea", "select"]

    static func sanitize(_ html: String) -> String {
        var s = html
        let options: String.CompareOptions = [.regularExpression, .caseInsensitive]
        for tag in removeBlocks {
            s = s.replacingOccurrences(of: "<\\s*\(tag)\\b[\\s\\S]*?<\\s*/\\s*\(tag)\\s*>", with: "", options: options)
            s = s.replacingOccurrences(of: "<\\s*/?\\s*\(tag)\\b[^>]*>", with: "", options: options)
        }
        for tag in removeTags {
            s = s.replacingOccurrences(of: "<\\s*/?\\s*\(tag)\\b[^>]*>", with: "", options: options)
        }
        s = s.replacingOccurrences(of: "<meta[^>]*http-equiv[^>]*>", with: "", options: options)
        // on…= handlers, quoted or not.
        s = s.replacingOccurrences(of: "\\son[a-z]+\\s*=\\s*(\"[^\"]*\"|'[^']*'|[^\\s>]+)", with: "", options: options)
        // javascript:/vbscript:/data:text URLs in links and sources.
        s = s.replacingOccurrences(of: "(href|src|action)\\s*=\\s*([\"']?)\\s*(javascript|vbscript|data:text)[^\"'\\s>]*",
                                   with: "$1=$2#", options: options)
        // CSS expressions and imports.
        s = s.replacingOccurrences(of: "expression\\s*\\(", with: "(", options: options)
        s = s.replacingOccurrences(of: "@import[^;]+;", with: "", options: options)
        return s
    }

    /// Whether the HTML loads images from the network (blocked until "Load images").
    static func hasRemoteImages(_ html: String) -> Bool {
        html.range(of: "<img[^>]+src\\s*=\\s*[\"']?https?://", options: [.regularExpression, .caseInsensitive]) != nil
            || html.range(of: "url\\(\\s*[\"']?https?://", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Evidence that the sender laid the email out (one point each): an email service's markers, a wide layout
    /// table or fixed-width wrapper, background colours, several tables. A logo in a signature or a single
    /// table isn't enough on its own.
    static func designScore(_ html: String) -> Int {
        // Lowercased once and searched for literal anchors, with each pattern tried only on the short stretch after
        // an anchor: a whole-body case-insensitive regex took most of a long thread's open time.
        let text = html.lowercased() as NSString
        let all = NSRange(location: 0, length: text.length)
        func anchors(_ needle: String) -> [Int] {
            var found: [Int] = []
            var range = all
            while true {
                let hit = text.range(of: needle, options: .literal, range: range)
                if hit.location == NSNotFound { return found }
                found.append(hit.location)
                let next = hit.location + hit.length
                range = NSRange(location: next, length: all.length - next)
            }
        }
        /// The stretch from an anchor: to the end of its tag, or a few dozen characters.
        func stretch(_ at: Int, toTagEnd: Bool) -> String {
            let limit = min(text.length - at, toTagEnd ? designTagLimit : designWindow)
            var piece = text.substring(with: NSRange(location: at, length: limit))
            if toTagEnd, let end = piece.firstIndex(of: ">") { piece = String(piece[..<end]) }
            return piece
        }
        func matches(_ piece: String, _ pattern: String) -> Bool { piece.range(of: pattern, options: [.regularExpression, .anchored]) != nil }

        var score = 0
        if designMarkers.contains(where: { text.range(of: $0, options: .literal).location != NSNotFound }) { score += 2 }
        let tables = anchors("<table").filter { at in
            let after = at + "<table".utf16.count
            guard after < text.length else { return true }
            let next = text.character(at: after)
            return !(CharacterSet.alphanumerics.contains(Unicode.Scalar(next) ?? " ") || next == UInt16(UInt8(ascii: "_")))
        }
        let wideTable = tables.contains { matches(stretch($0, toTagEnd: true),
            "<table\\b[^>]*(width\\s*=\\s*[\"']?(100%|[4-9][0-9]{2})|max-width\\s*:\\s*[4-9][0-9]{2}px|width\\s*:\\s*[4-9][0-9]{2}px)") }
        let wideWrapper = anchors("max-width").contains { matches(stretch($0, toTagEnd: false), "max-width\\s*:\\s*[5-7][0-9]{2}px") }
        if wideTable || wideWrapper { score += 1 }
        let bgcolor = anchors("bgcolor").contains { at in
            let before = at > 0 ? text.character(at: at - 1) : UInt16(UInt8(ascii: " "))
            let wordBefore = CharacterSet.alphanumerics.contains(Unicode.Scalar(before) ?? " ") || before == UInt16(UInt8(ascii: "_"))
            return !wordBefore && matches(stretch(at, toTagEnd: false), "bgcolor\\s*=")
        }
        let backgrounds = anchors("background").filter { matches(stretch($0, toTagEnd: false), "background(-color)?\\s*:\\s*#") }.count
        if bgcolor || backgrounds >= 3 { score += 1 }
        if tables.count >= 3 { score += 1 }
        return score
    }

    private static let designMarkers = ["mailchimp", "mcusercontent", "list-manage.com", "klaviyo", "substack", "sendgrid",
                                         "hubspot", "hs-email", "campaign-archive", "mailjet", "constantcontact", "convertkit"]
    /// How far past an anchor a pattern may reach (a style declaration), and how long a tag may be.
    private static let designWindow = 64
    private static let designTagLimit = 4096

    /// Written in a mail client: Gmail / Apple Mail / Outlook / Thunderbird reply, quote or signature markup.
    static func isConversational(_ html: String) -> Bool {
        html.range(of: "gmail_quote|gmail_signature|gmail_attr|type=[\"']cite[\"']|divRplyFwdMsg|appendonsend|moz-cite-prefix|moz-signature",
                   options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// The new part of a conversational email, and what folds behind "…" (cached).
    static func split(_ sanitized: String) -> MailSplitter.Split {
        let key = sanitized as NSString
        if let hit = splitCache.object(forKey: key) { return hit.value }
        let parts = MailSplitter.split(sanitized)
        let value = MailSplitter.Split(main: reflowBreaks(parts.main), folded: parts.folded)
        splitCache.setObject(SplitBox(value), forKey: key)
        return value
    }

    private final class SplitBox: NSObject {
        let value: MailSplitter.Split
        init(_ value: MailSplitter.Split) { self.value = value }
    }
    nonisolated(unsafe) private static let splitCache: NSCache<NSString, SplitBox> = {
        let cache = NSCache<NSString, SplitBox>()
        cache.countLimit = 200
        return cache
    }()

    /// HTML that wraps its lines with <br> (Outlook, Apple Mail and others sending plain-ish HTML): a <br> where the
    /// next word wouldn't have fitted at the message's wrap width becomes a space, so the paragraph flows. Breaks
    /// that were meant (short lines, lists, blank lines) stay.
    static func reflowBreaks(_ html: String) -> String {
        let brPattern = "<br\\s*/?>"
        guard html.range(of: brPattern, options: [.regularExpression, .caseInsensitive]) != nil else { return html }
        let blockPattern = "</?(p|div|table|tr|td|th|li|ul|ol|blockquote|h[1-6]|pre|hr)\\b[^>]*>"
        // The pieces between breaks, as raw HTML.
        var segments: [String] = []
        var rest = html[...]
        while let br = rest.range(of: brPattern, options: [.regularExpression, .caseInsensitive]) {
            segments.append(String(rest[..<br.lowerBound]))
            rest = rest[br.upperBound...]
        }
        segments.append(String(rest))
        func visible(_ fragment: String) -> String {
            fragment.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                .htmlEntitiesDecoded
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
        }
        func pieces(_ segment: String) -> [String] {
            segment.replacingOccurrences(of: blockPattern, with: "\u{0}", options: [.regularExpression, .caseInsensitive])
                .components(separatedBy: "\u{0}")
        }
        // A line ends a segment after its last block tag; the next line starts it before its first.
        let tails = segments.map { visible(pieces($0).last ?? "") }
        let heads = segments.map { visible(pieces($0).first ?? "") }
        guard let width = PlainTextReflow.wrapWidth(segments.flatMap { pieces($0).map(visible) }) else { return html }
        var out = segments[0]
        for i in 1..<segments.count {
            // Not across a block's edge (a <br> right after </div> or before <p> is between blocks).
            let edge = segments[i - 1].range(of: blockPattern + "\\s*$", options: [.regularExpression, .caseInsensitive]) != nil
                || segments[i].range(of: "^\\s*" + blockPattern, options: [.regularExpression, .caseInsensitive]) != nil
            let soft = !edge && PlainTextReflow.isSoftWrap(tails[i - 1], heads[i], width: width)
            out += (soft ? " " : "<br>") + segments[i]
        }
        return out
    }

    #if DEBUG
    static func clearCaches() { cache.removeAllObjects(); splitCache.removeAllObjects() }
    #endif

    /// Tables, images or headings: worth showing as HTML rather than flattened text.
    static func isRich(_ html: String) -> Bool {
        html.range(of: "<(table|img|h1|h2|h3|ul|ol)\\b", options: [.regularExpression, .caseInsensitive]) != nil
    }
}
