import SwiftUI

/// The sender's initials, white on the app's tan, beside their name: 24 pt in the list, 20 pt on cards, 35 pt on an open email.
/// Hidden from VoiceOver, since the name sits right beside it. Settings › Layout turns these off.
struct SenderAvatar: View {
    let name: String
    var size: CGFloat = Theme.avatarSize
    @Environment(\.palette) private var palette

    var body: some View {
        Text(SenderAvatar.initials(name))
            .font(Theme.font(size * 0.4, .semibold))
            .foregroundStyle(Color.white)
            .frame(width: size, height: size)
            .background(Circle().fill(Theme.avatarTan(dark: palette.colorScheme == .dark)))
            // In a baseline-aligned row the circle's middle sits on the name's optical middle: halfway between the
            // middle of its capitals and of its lowercase (names are mostly lowercase after a capital). This
            // follows the name's font, not the circle's size, so every avatar size centres the same way.
            .alignmentGuide(.firstTextBaseline) { $0.height / 2 + SenderAvatar.nameOpticalMiddle }
            .accessibilityHidden(true)
    }

    /// How far above the baseline a name (Geist 13, beside every avatar) looks centred.
    static let nameOpticalMiddle: CGFloat = {
        let font = Theme.composerFieldNSFont   // Geist 13 (system 13 without it)
        return (font.capHeight + font.xHeight) / 4
    }()

    /// The same sender always gets the same colour (a fixed hash of the name; Swift's own hash changes each launch).
    static func fill(for name: String, in palette: Palette) -> Color {
        let key = name.lowercased().trimmingCharacters(in: .whitespaces)
        var hash: UInt32 = 5381
        for scalar in key.unicodeScalars { hash = (hash &* 33) &+ scalar.value }
        return palette.avatarFills[Int(hash % UInt32(palette.avatarFills.count))]
    }

    /// "Mara Ellison" → "ME"; "Calendar" → "C"; "noreply@northwind.com" → "N" (the domain, when the address is generic).
    static func initials(_ raw: String) -> String {
        var source = raw.trimmingCharacters(in: .whitespaces)
        if source.contains("@"), !source.contains(" ") {
            let parts = source.split(separator: "@", maxSplits: 1).map(String.init)
            let local = parts.first ?? ""
            let generic = ["noreply", "no-reply", "donotreply", "do-not-reply", "info", "hello", "hi", "support",
                           "team", "mail", "notification", "notifications", "billing"]
            source = generic.contains(local.lowercased()) && parts.count > 1
                ? String(parts[1].split(separator: ".").first ?? "") : local
            source = source.replacingOccurrences(of: "[._-]+", with: " ", options: .regularExpression)
        }
        let words = source.split(whereSeparator: { $0.isWhitespace })
            .map { $0.filter { $0.isLetter || $0.isNumber } }
            .filter { !$0.isEmpty }
        guard let first = words.first?.first else { return "" }
        let last = words.count > 1 ? words.last?.first.map(String.init) ?? "" : ""
        return (String(first) + last).uppercased()
    }

    /// The person a thread row stands for: the first sender in its participants that isn't me
    /// ("To Mara Ellison" on a draft → Mara Ellison).
    static func threadName(_ participants: String, account: String) -> String {
        var list = participants
        if list.hasPrefix("To ") { list.removeFirst(3) }
        let names = list.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return names.first { $0 != "me" && !$0.isEmpty } ?? account
    }
}
