import Foundation

extension String {
    /// Decodes the handful of HTML entities Gmail puts in snippets.
    var htmlEntitiesDecoded: String {
        guard contains("&") else { return self }
        var s = self
        let map = ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&nbsp;": " "]
        for (entity, char) in map { s = s.replacingOccurrences(of: entity, with: char) }
        return s
    }
}

enum EmailAddress {
    /// "Jane Doe <jane@x.com>" -> "Jane Doe"; "jane@x.com" -> "jane@x.com"
    static func displayName(_ header: String) -> String {
        let trimmed = header.trimmingCharacters(in: .whitespaces)
        if let lt = trimmed.firstIndex(of: "<") {
            let name = trimmed[..<lt]
                .trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            if !name.isEmpty { return name }
        }
        return address(trimmed)
    }

    /// "Jane Doe <jane@x.com>" -> "jane@x.com"
    static func address(_ header: String) -> String {
        if let lt = header.firstIndex(of: "<"), let gt = header.lastIndex(of: ">"), lt < gt {
            return String(header[header.index(after: lt)..<gt]).lowercased()
        }
        return header.trimmingCharacters(in: .whitespaces).lowercased()
    }
}
