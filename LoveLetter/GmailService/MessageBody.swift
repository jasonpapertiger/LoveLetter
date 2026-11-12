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
        if let text = payload.firstDecodedBody(mimeType: "text/plain"), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return text.normalizedPlainText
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
            if let name = part.filename, !name.isEmpty, let body = part.body,
               body.attachmentId != nil || body.data != nil {
                found.append(MessageAttachment(id: "\(id)-\(part.partId ?? name)", filename: name,
                                               mimeType: part.mimeType ?? "application/octet-stream",
                                               size: body.size ?? 0, gmailMessageId: id,
                                               gmailAttachmentId: body.attachmentId))
            }
            part.parts?.forEach(walk)
        }
        if let payload { walk(payload) }
        return found
    }
}

extension GmailMessagePart {
    /// Depth-first search for the first part of a MIME type that carries inline data (attachments skipped).
    func firstDecodedBody(mimeType wanted: String) -> String? {
        if mimeType?.lowercased() == wanted, (filename ?? "").isEmpty,
           let data = body?.data, let decoded = Data(base64URLEncoded: data) {
            return String(data: decoded, encoding: .utf8) ?? String(data: decoded, encoding: .isoLatin1)
        }
        for part in parts ?? [] {
            if let found = part.firstDecodedBody(mimeType: wanted) { return found }
        }
        return nil
    }
}
