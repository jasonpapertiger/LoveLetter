import Foundation

/// Makes email HTML safe to show: no scripts, frames, forms, embeds, event handlers, javascript: links,
/// meta refreshes or external stylesheets. (Network loads are also blocked separately in the web view.)
enum HTMLSanitizer {
    /// A sanitized email and whether it has remote images, computed once per HTML string.
    struct Prepared: Sendable {
        let html: String
        let hasRemoteImages: Bool
        /// Laid out by the sender (shown as designed, on a sheet) rather than mostly text (shown in reader view).
        let isDesigned: Bool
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
        let value = Prepared(html: sanitize(html), hasRemoteImages: hasRemoteImages(html), isDesigned: isDesigned(html))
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

    /// Designed by the sender: layout tables, background colors, fixed widths or images. Headings, lists, links
    /// and plain paragraphs (a mostly-text letter) aren't.
    static func isDesigned(_ html: String) -> Bool {
        let patterns = [
            "<table\\b[^>]*\\b(width|bgcolor|cellpadding|align)\\s*=",
            "\\bbgcolor\\s*=",
            "background(-color)?\\s*:",
            "\\b(max-)?width\\s*:\\s*[3-9][0-9]{2}px",
            "<img\\b",
            "<td\\b[^>]*style\\s*=",
        ]
        return patterns.contains { html.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
    }

    /// Tables, images or headings: worth showing as HTML rather than flattened text.
    static func isRich(_ html: String) -> Bool {
        html.range(of: "<(table|img|h1|h2|h3|ul|ol)\\b", options: [.regularExpression, .caseInsensitive]) != nil
    }
}
