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

/// Turns plain-text mail back into paragraphs. Mail clients wrap lines at about 72–78 characters; shown as they
/// come, each wrapped line would read as its own line (or paragraph). Paragraphs come back separated by blank lines,
/// with the line breaks that were meant (lists, quotes, signatures, short lines, tables, a URL alone) kept as "\n".
enum PlainTextReflow {
    // MARK: format=flowed (RFC 3676)

    /// A format=flowed body: a line ending in a space continues on the next (same quote depth), space-stuffing is
    /// removed, and with DelSp=yes the space that marked the soft break is dropped too.
    static func unflow(_ text: String, delSp: Bool) -> String {
        var out: [String] = []
        var pending: (depth: Int, text: String)?
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            var line = Substring(raw)
            var depth = 0
            while line.first == ">" { depth += 1; line = line.dropFirst() }
            if line.first == " " { line = line.dropFirst() }   // space-stuffing (and the space after ">")
            let isSignature = line == "-- "
            let flowed = !isSignature && line.hasSuffix(" ")
            var content = String(line)
            if flowed && delSp { content.removeLast() }
            if var current = pending, current.depth == depth {
                current.text += content
                pending = current
            } else {
                if let current = pending { out.append(quoted(current)) }
                pending = (depth, content)
            }
            if !flowed, let current = pending { out.append(quoted(current)); pending = nil }
        }
        if let current = pending { out.append(quoted(current)) }
        return out.joined(separator: "\n")
    }

    private static func quoted(_ line: (depth: Int, text: String)) -> String {
        line.depth == 0 ? line.text : String(repeating: ">", count: line.depth) + " " + line.text
    }

    // MARK: Hard-wrapped text

    /// Lines at least this long count towards finding the wrap width; a message needs a few of them to look wrapped.
    static let longLine = 40
    static let longLinesNeeded = 3
    /// Beyond this, lines aren't being wrapped by the sender's client (the text has its own long lines).
    static let widestWrap = 100

    /// The width the sender's client wrapped at, if the text looks hard-wrapped.
    static func wrapWidth(_ lines: [String]) -> Int? {
        let lengths = lines.filter { isProse($0) }.map(\.count).filter { $0 >= longLine }.sorted(by: >)
        guard lengths.count >= longLinesNeeded else { return nil }
        // The second longest, so one over-long line (a word that couldn't break) doesn't set it.
        let width = lengths[1]
        return width <= widestWrap ? width : nil
    }

    /// Reflowed paragraphs: soft wraps joined with a space, meant breaks kept as "\n".
    static func paragraphs(_ text: String) -> [String] {
        let blocks = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .newlines) }
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let width = wrapWidth(blocks.flatMap { $0.components(separatedBy: "\n") })
        var afterSignature = false
        return blocks.map { block in
            let lines = block.components(separatedBy: "\n")
            var result = ""
            for (i, line) in lines.enumerated() {
                if line == "-- " || line.trimmingCharacters(in: .whitespaces) == "--" { afterSignature = true }
                guard i > 0 else { result = line; continue }
                let previous = lines[i - 1]
                if let width, !afterSignature, isSoftWrap(previous, line, width: width) {
                    // "well-" + "known" stays one word.
                    let joinsWord = previous.hasSuffix("-") && previous.dropLast().last?.isLetter == true
                        && line.first?.isLowercase == true
                    result += (joinsWord ? "" : " ") + line.trimmingCharacters(in: .whitespaces)
                } else {
                    result += "\n" + line
                }
            }
            return result.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
    }

    /// Whether the break between two lines was the sender's client wrapping (the next word didn't fit).
    static func isSoftWrap(_ line: String, _ next: String, width: Int) -> Bool {
        let a = line.trimmingCharacters(in: .whitespaces), b = next.trimmingCharacters(in: .whitespaces)
        guard !a.isEmpty, !b.isEmpty else { return false }
        if isStructural(line) || isStructural(next) { return false }
        let firstWord = b.prefix { !$0.isWhitespace }.count
        // A short line the next word would have fitted on was ended on purpose.
        return line.count + 1 + firstWord > width
    }

    /// Lines that stand on their own: list items, quotes, the signature delimiter, headings in capitals, a URL alone,
    /// columns lined up with runs of spaces or tabs, table rules.
    static func isStructural(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix(">") || t == "--" || line == "-- " { return true }
        if t.range(of: "^([-*•‣◦+]|\\d{1,3}[.)]|[a-zA-Z][.)])\\s", options: .regularExpression) != nil { return true }
        if t.range(of: "^(https?://|www\\.)\\S+$", options: [.regularExpression, .caseInsensitive]) != nil { return true }
        if t.contains("\t") || t.range(of: "\\S {3,}\\S", options: .regularExpression) != nil || t.contains("|") { return true }
        if t.range(of: "^[-=_*~]{3,}$", options: .regularExpression) != nil { return true }
        let letters = t.filter(\.isLetter)
        if letters.count >= 2, letters.allSatisfy(\.isUppercase) { return true }
        return false
    }

    /// Ordinary text (for finding the wrap width): has spaces, isn't structural.
    private static func isProse(_ line: String) -> Bool {
        line.contains(" ") && !isStructural(line)
    }
}
