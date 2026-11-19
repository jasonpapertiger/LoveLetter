import Foundation

extension GmailMessage {
    /// The HTML part, if this message should be shown as HTML: it has no plain text part, or its HTML is
    /// rich (tables, images, headings) rather than a styled copy of the text.
    var readableHTMLBody: String? {
        guard let html = payload?.firstDecodedBody(mimeType: "text/html") else { return nil }
        let plain = payload?.firstDecodedBody(mimeType: "text/plain")
        let hasPlain = !(plain ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return !hasPlain || HTMLSanitizer.isRich(html) ? html : nil
    }

    /// The readable text of the message: the first text/plain part, else text/html with tags stripped.
    var plainTextBody: String {
        guard let payload else { return (snippet ?? "").htmlEntitiesDecoded }
        if let part = payload.firstPart(mimeType: "text/plain"), let text = part.decodedBody,
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // format=flowed says exactly where its soft breaks are: join them before anything else.
            let flowed = part.contentTypeParameter("format")?.lowercased() == "flowed"
            let delSp = part.contentTypeParameter("delsp")?.lowercased() == "yes"
            return (flowed ? PlainTextReflow.unflow(text, delSp: delSp) : text).normalizedPlainText
        }
        if let html = payload.firstDecodedBody(mimeType: "text/html") {
            return html.strippingHTML
        }
        return (snippet ?? "").htmlEntitiesDecoded
    }
}

extension GmailMessage {
    /// Every part with a filename (attachments and named inline files).
    var attachments: [MessageAttachment] {
        var found: [MessageAttachment] = []
        func walk(_ part: GmailMessagePart) {
            let contentId = part.headers?.first { $0.name.caseInsensitiveCompare("Content-ID") == .orderedSame }?.value
                .trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
            let isImage = part.mimeType?.lowercased().hasPrefix("image/") ?? false
            // Named parts, and pictures placed by Content-ID even without a name.
            let name = (part.filename ?? "").isEmpty ? (isImage && contentId != nil ? "image" : "") : part.filename ?? ""
            if !name.isEmpty, let body = part.body, body.attachmentId != nil || body.data != nil {
                found.append(MessageAttachment(id: "\(id)-\(part.partId ?? name)", filename: name,
                                               mimeType: part.mimeType ?? "application/octet-stream",
                                               size: body.size ?? 0, gmailMessageId: id,
                                               gmailAttachmentId: body.attachmentId,
                                               contentId: contentId?.isEmpty == false ? contentId : nil,
                                               inlineData: body.attachmentId == nil ? body.data : nil))
            }
            part.parts?.forEach(walk)
        }
        if let payload { walk(payload) }
        return found
    }
}

extension GmailMessagePart {
    /// The charset parameter of this part's Content-Type, if any ("utf-8", "windows-1252", "shift_jis"…).
    var charset: String? {
        guard let contentType = headers?.first(where: { $0.name.caseInsensitiveCompare("Content-Type") == .orderedSame })?.value,
              let range = contentType.range(of: "charset\\s*=\\s*\"?([^\";\\s]+)", options: [.regularExpression, .caseInsensitive])
        else { return nil }
        let match = String(contentType[range])
        return match.split(separator: "=", maxSplits: 1).last.map {
            $0.trimmingCharacters(in: CharacterSet(charactersIn: "\" ").union(.whitespaces))
        }
    }

    /// Text in its declared charset; UTF-8, then Windows-1252 (a superset of Latin-1 used by most mislabeled mail).
    static func decode(_ data: Data, charset: String?) -> String? {
        if let charset {
            let cfEncoding = CFStringConvertIANACharSetNameToEncoding(charset as CFString)
            if cfEncoding != kCFStringEncodingInvalidId {
                let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEncoding))
                if let text = String(data: data, encoding: encoding) { return text }
            }
        }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252)
            ?? String(data: data, encoding: .isoLatin1)
    }

    /// Depth-first search for the first part of a MIME type that carries inline data (attachments skipped).
    func firstDecodedBody(mimeType wanted: String) -> String? {
        firstPart(mimeType: wanted)?.decodedBody
    }

    func firstPart(mimeType wanted: String) -> GmailMessagePart? {
        if mimeType?.lowercased() == wanted, (filename ?? "").isEmpty, body?.data != nil { return self }
        for part in parts ?? [] {
            if let found = part.firstPart(mimeType: wanted) { return found }
        }
        return nil
    }

    var decodedBody: String? {
        guard let data = body?.data, let decoded = Data(base64URLEncoded: data) else { return nil }
        return Self.decode(decoded, charset: charset)
    }

    /// A parameter of this part's Content-Type ("format", "delsp"…), unquoted.
    func contentTypeParameter(_ name: String) -> String? {
        guard let contentType = headers?.first(where: { $0.name.caseInsensitiveCompare("Content-Type") == .orderedSame })?.value
        else { return nil }
        for piece in contentType.split(separator: ";").dropFirst() {
            let pair = piece.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if pair.count == 2, pair[0].caseInsensitiveCompare(name) == .orderedSame {
                return pair[1].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            }
        }
        return nil
    }
}
