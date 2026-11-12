import Foundation

/// A mailing list's unsubscribe options, from the List-Unsubscribe and List-Unsubscribe-Post headers
/// (RFC 2369, RFC 8058).
struct ListUnsubscribe: Hashable, Sendable {
    /// How LoveLetter will unsubscribe, best first.
    enum Method: Hashable, Sendable {
        /// RFC 8058: a POST of "List-Unsubscribe=One-Click" to an https URL. No page, no cookies.
        case oneClick(URL)
        /// An email to the list's unsubscribe address (sent from the account, through Gmail).
        case mail(address: String, subject: String, body: String)
        /// Only a web page: opened in the browser, after the user's click.
        case page(URL)
    }

    let method: Method

    /// nil when the headers offer nothing usable.
    static func parse(header: String?, post: String?) -> ListUnsubscribe? {
        guard let header else { return nil }
        // "<mailto:a@b.c?subject=x>, <https://…>": each URI in angle brackets.
        var uris: [URL] = []
        var rest = Substring(header)
        while let open = rest.firstIndex(of: "<"), let close = rest[open...].firstIndex(of: ">") {
            let value = rest[rest.index(after: open)..<close].trimmingCharacters(in: .whitespacesAndNewlines)
            if let url = URL(string: value.replacingOccurrences(of: " ", with: "")) { uris.append(url) }
            rest = rest[rest.index(after: close)...]
        }
        let https = uris.first { $0.scheme?.lowercased() == "https" && $0.host != nil }
        let oneClick = post?.replacingOccurrences(of: " ", with: "").lowercased() == "list-unsubscribe=one-click"
        if oneClick, let https { return ListUnsubscribe(method: .oneClick(https)) }
        if let mailto = uris.first(where: { $0.scheme?.lowercased() == "mailto" }), let mail = mailParts(mailto) {
            return ListUnsubscribe(method: .mail(address: mail.address, subject: mail.subject, body: mail.body))
        }
        if let page = https ?? uris.first(where: { $0.scheme?.lowercased() == "http" && $0.host != nil }) {
            return ListUnsubscribe(method: .page(page))
        }
        return nil
    }

    private static func mailParts(_ url: URL) -> (address: String, subject: String, body: String)? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let address = components.path.removingPercentEncoding ?? components.path
        guard address.contains("@"), !address.contains(","), !address.contains(" ") else { return nil }
        let items = components.queryItems ?? []
        func item(_ name: String) -> String? {
            items.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
        }
        return (address, item("subject") ?? "unsubscribe", item("body") ?? "unsubscribe")
    }

    /// The RFC 8058 request: a POST with exactly this body, no cookies, no redirects to follow into a page.
    static func oneClickRequest(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("List-Unsubscribe=One-Click".utf8)
        request.httpShouldHandleCookies = false
        return request
    }
}
