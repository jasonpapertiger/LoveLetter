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

extension String {
    /// Normalizes line endings and collapses runs of blank lines so paragraphs split cleanly.
    var normalizedPlainText: String {
        var s = replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        s = s.replacingOccurrences(of: "[ \\t]+\\n", with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Rough HTML-to-text: drops head/style/script, turns block ends into line breaks, removes tags, decodes entities.
    var strippingHTML: String {
        var s = self
        let options: String.CompareOptions = [.regularExpression, .caseInsensitive]
        s = s.replacingOccurrences(of: "<(head|style|script)[^>]*>[\\s\\S]*?</\\1>", with: "", options: options)
        s = s.replacingOccurrences(of: "<!--[\\s\\S]*?-->", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\s*\\n\\s*", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: options)
        s = s.replacingOccurrences(of: "</(p|div|h[1-6]|li|tr|blockquote|table)>", with: "\n\n", options: options)
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        s = s.htmlEntitiesDecoded
        s = s.decodingNumericEntities
        return s.normalizedPlainText
    }
}

extension String {
    /// "&#8217;" / "&#x2019;" -> "’"
    var decodingNumericEntities: String {
        guard contains("&#") else { return self }
        guard let regex = try? NSRegularExpression(pattern: "&#(x?)([0-9a-fA-F]+);") else { return self }
        var result = ""
        var last = startIndex
        for match in regex.matches(in: self, range: NSRange(startIndex..., in: self)) {
            guard let whole = Range(match.range, in: self),
                  let hexFlag = Range(match.range(at: 1), in: self),
                  let digits = Range(match.range(at: 2), in: self) else { continue }
            result += self[last..<whole.lowerBound]
            let radix = self[hexFlag].isEmpty ? 10 : 16
            if let value = UInt32(self[digits], radix: radix), let scalar = Unicode.Scalar(value) {
                result.append(Character(scalar))
            }
            last = whole.upperBound
        }
        result += self[last...]
        return result
    }
}
