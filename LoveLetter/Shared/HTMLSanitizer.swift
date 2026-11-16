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
        func has(_ pattern: String) -> Bool { html.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
        func count(_ pattern: String) -> Int {
            (try? NSRegularExpression(pattern: pattern, options: .caseInsensitive))?
                .numberOfMatches(in: html, range: NSRange(html.startIndex..., in: html)) ?? 0
        }
        var score = 0
        if has("mailchimp|mcusercontent|list-manage\\.com|klaviyo|substack|sendgrid|hubspot|hs-email|campaign-archive|mailjet|constantcontact|convertkit") { score += 2 }
        if has("<table\\b[^>]*(width\\s*=\\s*[\"']?(100%|[4-9][0-9]{2})|max-width\\s*:\\s*[4-9][0-9]{2}px|width\\s*:\\s*[4-9][0-9]{2}px)")
            || has("max-width\\s*:\\s*[5-7][0-9]{2}px") { score += 1 }
        if has("\\bbgcolor\\s*=") || count("background(-color)?\\s*:\\s*#") >= 3 { score += 1 }
        if count("<table\\b") >= 3 { score += 1 }
        return score
    }

    /// Written in a mail client: Gmail / Apple Mail / Outlook / Thunderbird reply, quote or signature markup.
    static func isConversational(_ html: String) -> Bool {
        html.range(of: "gmail_quote|gmail_signature|gmail_attr|type=[\"']cite[\"']|divRplyFwdMsg|appendonsend|moz-cite-prefix|moz-signature",
                   options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// The new part of a conversational email, and what folds behind "…" (cached).
    static func split(_ sanitized: String) -> MailSplitter.Split {
        let key = sanitized as NSString
        if let hit = splitCache.object(forKey: key) { return hit.value }
        let value = MailSplitter.split(sanitized)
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

    /// Tables, images or headings: worth showing as HTML rather than flattened text.
    static func isRich(_ html: String) -> Bool {
        html.range(of: "<(table|img|h1|h2|h3|ul|ol)\\b", options: [.regularExpression, .caseInsensitive]) != nil
    }
}
