import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Reply actions

/// "Reply   Reply all   Forward" under the last message, quiet until hovered.
struct ReplyActions: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Theme.messageActionSpacing) {
            action("arrowshape.turn.up.left", "Reply", key: "R", mode: .reply)
            action("arrowshape.turn.up.left.2", "Reply all", key: "A", mode: .replyAll)
            action("arrowshape.turn.up.right", "Forward", key: "F", mode: .forward)
            Spacer(minLength: 0)
        }
        .padding(.leading, Theme.iconRowLeadingInset)
    }

    private func action(_ symbol: String, _ title: String, key: String, mode: Composer.Mode) -> some View {
        QuietIconButton(systemName: symbol, label: title, shortcut: key) {
            withAnimation(Motion.flow(reduceMotion)) { model.startComposer(mode) }
        }
    }
}

/// "Sent · Undo" for the undo window after sending.
struct SentUndoLine: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Space.sm) {
            Text("Sending\u{2026}").foregroundStyle(palette.muted)
            Text("\u{00B7}").foregroundStyle(palette.muted)
            Button("Undo") { withAnimation(Motion.flow(reduceMotion)) { model.undoSend() } }
                .buttonStyle(QuietTextButtonStyle(emphasized: true))
            Spacer(minLength: 0)
        }
        .font(Theme.undoLineFont)
    }
}

// MARK: - Composer

/// Inline reply / forward: writing continues on the page, no box. A muted "To …" line, the editor in the body
/// serif, an optional quoted original, attachment chips and a quiet footer.
struct ComposerView: View {
    let composer: Composer
    let bodySize: Double
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var editor = EditorController()
    /// Changes when the editor's text height changes, so SwiftUI re-measures it (typing doesn't otherwise touch
    /// observed state).
    @State private var editorHeight: CGFloat = 0
    @State private var confirmsDiscard = false
    @State private var isDropTargeted = false
    @State private var showsSendLater = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.none) {
            if composer.isNewMessage {
                fromLine
                    .padding(.bottom, Space.ms)
            } else {
                Hairline()
                    .padding(.bottom, Theme.composerRuleBottomSpacing)
            }
            recipients
                .padding(.bottom, Theme.readingParagraphSpacing(bodySize))
            if composer.isNewMessage {
                PlainTextField(text: composer.subject, color: NSColor(palette.fg), autoFocus: false,
                               placeholder: "Subject", placeholderColor: NSColor(palette.muted),
                               font: Theme.composerSubjectNSFont(bodySize),
                               onEscape: collapse) { model.setComposerSubject($0) }
                    .frame(height: ceil(bodySize * Theme.readingSubjectScale * 1.35))
                    .accessibilityLabel("Subject")
                    .padding(.bottom, Theme.readingParagraphSpacing(bodySize))
            }

            ComposerEditor(composer: composer, bodySize: bodySize, palette: palette, controller: editor,
                           autoFocus: composer.mode != .forward && composer.mode != .new,
                           textHeight: editorHeight, onTextHeight: { editorHeight = $0 })
                .overlay(alignment: .topLeading) { formatBar }

            if let quoted = composer.quotedText {
                QuotedFold(text: quoted, bodySize: bodySize)
                    .padding(.top, Theme.readingParagraphSpacing(bodySize))
            }

            if !composer.attachments.isEmpty {
                AttachmentChips(urls: composer.attachments) { url in
                    withAnimation(Motion.gentle(reduceMotion)) { model.removeAttachment(url) }
                }
                .padding(.top, Space.ml)
            }

            footer
                .padding(.top, Theme.composerActionsTopSpacing)
                #if DEBUG
                .modifier(LayoutProbe.FrameLogger(name: "composerFooter"))
                #endif
            if showsSendLater {
                SendLaterRow(canSend: composer.canSend) { date in
                    withAnimation(Motion.flow(reduceMotion)) { model.scheduleComposer(at: date) }
                }
                .padding(.top, Space.m)
                .transition(Motion.insertion(reduceMotion))
            }
        }
        .padding(.vertical, Space.xs)
        .background(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .fill(isDropTargeted ? palette.cardHover : .clear)
                .padding(-Theme.dropTargetOutset)
        )
        .animation(Motion.hover, value: isDropTargeted)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            loadFileURLs(providers)
            return true
        }
        .confirmationDialog("Discard this draft?", isPresented: $confirmsDiscard) {
            Button("Discard", role: .destructive) { withAnimation(Motion.flow(reduceMotion)) { model.discardComposer() } }
            Button("Keep Writing", role: .cancel) {}
        }
    }

    // To / Cc: one muted line until clicked, then plain fields with a hairline under the active one.
    @ViewBuilder
    private var recipients: some View {
        if composer.showsFields {
            VStack(alignment: .leading, spacing: Space.sm) {
                RecipientField(label: "To", text: composer.toText,
                               autoFocus: composer.mode == .forward || composer.mode == .new,
                               fromAccount: composer.accountEmail, onEscape: collapse) {
                    model.setComposerRecipients(to: $0)
                }
                RecipientField(label: "Cc", text: composer.ccText, autoFocus: false,
                               fromAccount: composer.accountEmail, onEscape: collapse) {
                    model.setComposerRecipients(cc: $0)
                }
                GoogleContactsQuestion(account: composer.accountEmail)
            }
            .transition(.opacity)
        } else {
            Button(composer.recipientSummary) {
                withAnimation(Motion.flow(reduceMotion)) { model.showRecipientFields() }
            }
            .buttonStyle(QuietTextButtonStyle())
            .help("Edit recipients")
            .transition(.opacity)
        }
    }

    private func collapse() {
        // While a draft is being written, Esc stops it (keeping what's there) rather than closing the reply.
        if model.replyDraftState == .drafting { return model.stopDraftingReply() }
        withAnimation(Motion.flow(reduceMotion)) { model.collapseComposer() }
    }

    /// New message: "From me@…", click to send from another account.
    private var fromLine: some View {
        let title = model.accountTitle(composer.accountEmail)
        return Button { model.cycleComposerAccount() } label: {
            HStack(spacing: Space.sm) {
                Text("From \(title)")
                if title != composer.accountEmail {
                    Text(composer.accountEmail).foregroundStyle(palette.muted)
                }
            }
        }
            .buttonStyle(QuietTextButtonStyle())
            .help("Send from another account")
    }

    /// One group at the lower right, on one line: the tools (attach, send later, Draft reply), a pale divider, then
    /// Discard and Send. The same in a new message, a reply and a forward.
    private var footer: some View {
        HStack(spacing: Theme.composerFooterSpacing) {
            Spacer(minLength: Space.none)
            // Late at night or early in the morning: offer to let it land at a kinder hour.
            if SendTime.isQuietHours(Date()) {
                let morning = SendTime.nextMorning(after: Date())
                Button("Send at \(morning.formatted(date: .omitted, time: .shortened))?") {
                    withAnimation(Motion.flow(reduceMotion)) { model.scheduleComposer(at: morning) }
                }
                .buttonStyle(QuietTextButtonStyle())
                .disabled(!composer.canSend)
                .help("It\u{2019}s late. Schedule this for \(SendTime.describe(morning)) so it doesn\u{2019}t land in the night.")
            }
            HStack(spacing: Theme.composerToolSpacing) {
                Button { pickAttachments() } label: {
                    ChromeIcon(systemName: "paperclip")
                }
                .buttonStyle(ChromeIconButtonStyle())
                .help("Attach files")
                .accessibilityLabel("Attach files")
                QuietIconButton(systemName: "clock", label: showsSendLater ? "Hide send later" : "Send later") {
                    withAnimation(Motion.flow(reduceMotion)) { showsSendLater.toggle() }
                }
                if model.canDraftReply { DraftReplyControl().padding(.leading, Theme.composerToolSpacing) }
            }
            .padding(.horizontal, -Theme.composerToolInkInset)   // design: icon ink on the text line; even gaps at the divider
            Rectangle()
                .fill(palette.outline)
                .frame(width: Line.hairline, height: Theme.composerDividerHeight)
                .accessibilityHidden(true)
            Button("Discard") {
                if !composer.hasContent {
                    withAnimation(Motion.flow(reduceMotion)) { model.discardComposer() }
                } else {
                    confirmsDiscard = true
                }
            }
            .buttonStyle(QuietTextButtonStyle())
            HStack(spacing: Space.sm) {
                Button("Send") { withAnimation(Motion.flow(reduceMotion)) { model.sendComposer() } }
                    .buttonStyle(QuietTextButtonStyle(primary: true))
                    .disabled(!composer.canSend)
                Text("\u{2318}\u{21A9}")
                    .font(Theme.caption)
                    .foregroundStyle(palette.muted)
            }
        }
    }

    @ViewBuilder
    private var formatBar: some View {
        if let rect = editor.selectionRect {
            FormatBar(controller: editor)
                .fixedSize()
                .offset(x: max(0, rect.minX), y: rect.minY - Theme.formatBarHeight - Theme.formatBarGap)
                .transition(Motion.panel(reduceMotion, anchor: .bottomLeading))
        }
    }

    private func pickAttachments() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return }
        withAnimation(Motion.gentle(reduceMotion)) { model.addAttachments(panel.urls) }
    }

    private func loadFileURLs(_ providers: [NSItemProvider]) {
        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.isFileURL else { return }
                Task { @MainActor in
                    withAnimation(Motion.gentle(reduceMotion)) { model.addAttachments([url]) }
                }
            }
        }
    }
}

/// A To / Cc field: the people on it as quiet chips, then the address being typed. Suggestions appear under it from
/// the first letter (people from your mail and contacts, the From account's first); ↑ ↓ move, Return or Tab
/// accepts, Esc closes them, a comma (or a space after a whole address) turns what's typed into a chip, and Delete
/// in an empty field removes the last chip.
struct RecipientField: View {
    let label: String
    /// The field's addresses as a header value ("Ana Ruiz <ana@x.com>, theo@y.com"), plus anything half typed.
    let text: String
    let autoFocus: Bool
    let fromAccount: String
    var onEscape: (() -> Void)? = nil
    let onChange: (String) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var typed = ""
    @State private var suggestions: [Person] = []
    @State private var highlighted = 0
    @State private var focused = false
    @State private var loaded = false

    private var contacts: [EmailContact] { RecipientText.split(text).contacts }
    private var showsSuggestions: Bool { focused && !suggestions.isEmpty }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Text(label)
                .font(Theme.composerFieldFont)
                .foregroundStyle(palette.muted)
                .frame(width: Width.fieldLabel, alignment: .leading)
            FlowLayout {
                ForEach(Array(contacts.enumerated()), id: \.offset) { index, contact in
                    RecipientChip(contact: contact) { remove(at: index) }
                        .transition(.opacity.combined(with: .scale(scale: Motion.chipScale)))
                }
                PlainTextField(text: typed, color: NSColor(palette.fg), autoFocus: autoFocus, onEscape: onEscape,
                               onFocus: { inside in
                                   guard !inside else { focused = true; return }
                                   DispatchQueue.main.asyncAfter(deadline: .now() + Motion.suggestionsLinger) {
                                       focused = false
                                       commitTyped(onlyWhole: true)
                                   }
                               },
                               onCommand: handle, followsTextWhileEditing: true, onChange: typedChanged)
            }
            .animation(Motion.gentle(reduceMotion), value: contacts.count)
        }
        .overlay(alignment: .bottomLeading) {
            if showsSuggestions {
                SuggestionPanel(people: suggestions, query: typed, highlighted: highlighted) { accept($0) }
                    .padding(.leading, Width.fieldLabel + Space.s)
                    // Its top just under the field.
                    .alignmentGuide(.bottom) { $0[.top] - Theme.suggestionsGap }
                    .transition(Motion.panel(reduceMotion, anchor: .top))
            }
        }
        .zIndex(showsSuggestions ? 1 : 0)
        .animation(Motion.flow(reduceMotion), value: showsSuggestions)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            typed = RecipientText.split(text).pending
        }
    }

    // MARK: Editing

    private func publish(_ contacts: [EmailContact], pending: String) {
        onChange(RecipientText.join(contacts, pending: pending))
    }

    private func typedChanged(_ value: String) {
        // A comma or semicolon (or pasting a list) turns each whole address into a chip.
        if value.contains(",") || value.contains(";") {
            var pieces = value.components(separatedBy: CharacterSet(charactersIn: ",;"))
            let rest = pieces.removeLast()
            var added = contacts
            for piece in pieces {
                let trimmed = piece.trimmingCharacters(in: .whitespaces)
                if let contact = RecipientText.contact(trimmed) {
                    added.append(contact)
                } else if !trimmed.isEmpty, let person = suggestions.indices.contains(highlighted) ? suggestions[highlighted] : nil {
                    added.append(EmailContact(name: person.name, address: person.email))
                }
            }
            typed = rest.trimmingCharacters(in: .whitespaces)
            publish(added, pending: typed)
        } else if value.hasSuffix(" "), let contact = RecipientText.contact(value.trimmingCharacters(in: .whitespaces)),
                  !value.trimmingCharacters(in: .whitespaces).contains(" ") {
            // A space after a whole address (not while typing a name).
            typed = ""
            publish(contacts + [contact], pending: "")
        } else {
            typed = value
            publish(contacts, pending: value)
        }
        refreshSuggestions()
    }

    private func refreshSuggestions() {
        let found = model.recipientSuggestions(typed, fromAccount: fromAccount, excluding: contacts)
        suggestions = found
        highlighted = min(highlighted, max(0, found.count - 1))
        if typed.isEmpty { highlighted = 0 }
    }

    private func accept(_ person: Person) {
        typed = ""
        suggestions = []
        highlighted = 0
        publish(contacts + [EmailContact(name: person.name, address: person.email)], pending: "")
    }

    /// Leaving the field (or Return with no suggestion): a whole address becomes a chip.
    private func commitTyped(onlyWhole: Bool) {
        guard let contact = RecipientText.contact(typed.trimmingCharacters(in: .whitespaces)) else { return }
        typed = ""
        suggestions = []
        publish(contacts + [contact], pending: "")
    }

    private func remove(at index: Int) {
        var list = contacts
        guard list.indices.contains(index) else { return }
        list.remove(at: index)
        publish(list, pending: typed)
    }

    private func handle(_ selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)) where showsSuggestions:
            highlighted = min(highlighted + 1, suggestions.count - 1); return true
        case #selector(NSResponder.moveUp(_:)) where showsSuggestions:
            highlighted = max(highlighted - 1, 0); return true
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
            if showsSuggestions, suggestions.indices.contains(highlighted) { accept(suggestions[highlighted]); return true }
            if RecipientText.contact(typed.trimmingCharacters(in: .whitespaces)) != nil {
                commitTyped(onlyWhole: true)
                return selector == #selector(NSResponder.insertNewline(_:))
            }
            return false
        case #selector(NSResponder.cancelOperation(_:)) where showsSuggestions:
            suggestions = []; return true
        case #selector(NSResponder.deleteBackward(_:)) where typed.isEmpty && !contacts.isEmpty:
            remove(at: contacts.count - 1); return true
        default:
            return false
        }
    }
}

/// Asked once per account, the first time you write after the update: suggest people from Google contacts too?
struct GoogleContactsQuestion: View {
    let account: String
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette

    var body: some View {
        let _ = model.peopleVersion
        if model.asksAboutGoogleContacts(account) {
            HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                Text("Suggest people from your Google contacts?")
                    .font(TypeScale.caption)
                    .foregroundStyle(palette.muted)
                Button("Allow") { model.allowGoogleContacts(account) }
                    .buttonStyle(QuietTextButtonStyle(emphasized: true))
                Button("Not now") { model.declineGoogleContacts(account) }
                    .buttonStyle(QuietTextButtonStyle())
            }
            .padding(.leading, Width.fieldLabel + Space.s)
            .transition(.opacity)
        }
    }
}

/// A recipient on a To / Cc line: their name (or address) in a quiet pill; × to remove shows on hover.
struct RecipientChip: View {
    let contact: EmailContact
    let onRemove: () -> Void
    @Environment(\.palette) private var palette
    @State private var hovering = false

    var body: some View {
        HStack(spacing: Space.xs) {
            Text(contact.displayName)
                .font(Theme.composerFieldFont)
                .foregroundStyle(palette.fg)
                .lineLimit(1)
            Button(action: onRemove) {
                Image(systemName: "xmark").font(.system(size: Glyph.tiny, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(palette.muted)
            .opacity(hovering ? 1 : 0)
            .frame(width: hovering ? nil : 0)
            .accessibilityLabel("Remove \(contact.displayName)")
        }
        .padding(.horizontal, Space.s)
        .frame(height: Control.chip)
        .background(Capsule().fill(hovering ? palette.cardHover : palette.card))
        .help(contact.address)
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(contact.displayName), \(contact.address)")
    }
}

/// Up to six people under the field, in the app's popup style: name, address muted, a small avatar. What's typed
/// is set a little heavier in the name.
struct SuggestionPanel: View {
    let people: [Person]
    let query: String
    let highlighted: Int
    let onPick: (Person) -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: Space.hair) {
            ForEach(Array(people.enumerated()), id: \.element.email) { index, person in
                Button { onPick(person) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                        SenderAvatar(name: person.name.isEmpty ? person.email : person.name, size: Control.suggestionAvatar)
                        Text(highlightedName(person))
                            .foregroundStyle(palette.fg)
                            .lineLimit(1)
                            .layoutPriority(1)
                        Text(person.email)
                            .font(TypeScale.caption)
                            .foregroundStyle(palette.muted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: Space.none)
                    }
                    .padding(.horizontal, Space.s)
                    .frame(height: Control.rowHeight)
                    .background(RoundedRectangle(cornerRadius: Radius.pill, style: .continuous)
                        .fill(index == highlighted ? palette.cardHover : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(person.name.isEmpty ? person.email : person.name), \(person.email)")
            }
        }
        .padding(Space.xs)
        .frame(width: Width.suggestions, alignment: .leading)
        .panelSurface(palette, radius: Radius.panel, fill: palette.bg)
    }

    /// The name with the typed words' matching starts a step heavier (or the address, when there's no name).
    private func highlightedName(_ person: Person) -> AttributedString {
        let shown = person.name.isEmpty ? person.email : person.name
        var text = AttributedString(shown)
        text.font = TypeScale.ui
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        let lower = shown.lowercased()
        for word in words where !word.isEmpty {
            var start = lower.startIndex
            while let range = lower.range(of: word, range: start..<lower.endIndex) {
                let atWordStart = range.lowerBound == lower.startIndex
                    || !(lower[lower.index(before: range.lowerBound)].isLetter || lower[lower.index(before: range.lowerBound)].isNumber)
                if atWordStart, let lowerBound = AttributedString.Index(range.lowerBound, within: text),
                   let upperBound = AttributedString.Index(range.upperBound, within: text) {
                    text[lowerBound..<upperBound].font = TypeScale.uiMedium
                    break
                }
                start = range.upperBound
            }
        }
        return text
    }
}

/// Small muted filename chips with an x.
struct AttachmentChips: View {
    let urls: [URL]
    let onRemove: (URL) -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: Space.s) {
            ForEach(urls, id: \.self) { url in
                HStack(spacing: Space.sm) {
                    Text(url.lastPathComponent)
                        .font(Theme.caption)
                        .foregroundStyle(palette.muted)
                        .lineLimit(1)
                    Button { onRemove(url) } label: {
                        Image(systemName: "xmark").font(.system(size: Glyph.tiny, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(palette.muted)
                    .accessibilityLabel("Remove \(url.lastPathComponent)")
                }
                .padding(.horizontal, Space.ms)
                .frame(height: Control.height)
                .background(Capsule().fill(palette.card))
                .transition(.opacity.combined(with: .scale(scale: 0.95)))
            }
        }
    }
}

/// B, I and link, floating just above a selection in the composer. In-app panel style.
struct FormatBar: View {
    let controller: EditorController
    @Environment(\.palette) private var palette
    @State private var url = ""
    @FocusState private var urlFocused: Bool

    var body: some View {
        HStack(spacing: Space.xxs) {
            if controller.isEditingLink {
                TextField("Paste a link", text: $url)
                    .textFieldStyle(.plain)
                    .font(Theme.caption)
                    .frame(width: Width.linkField)
                    .focused($urlFocused)
                    .onSubmit { controller.applyLink(url); url = "" }
                    .onExitCommand { controller.endLinkEditing() }
                    .onAppear { url = controller.currentLink ?? ""; DispatchQueue.main.async { urlFocused = true } }
                    .padding(.horizontal, Space.s)
            } else {
                Button { controller.toggleBold() } label: { Text("B").font(TypeScale.captionBold) }
                    .buttonStyle(ReaderControlButtonStyle())
                    .accessibilityLabel("Bold")
                Button { controller.toggleItalic() } label: { Text("I").font(.system(size: Glyph.regular, design: .serif).italic()) }
                    .buttonStyle(ReaderControlButtonStyle())
                    .accessibilityLabel("Italic")
                Button { controller.startLinkEditing() } label: { Image(systemName: "link").font(.system(size: Glyph.compact)) }
                    .buttonStyle(ReaderControlButtonStyle())
                    .accessibilityLabel("Link")
            }
        }
        .padding(Space.xs)
        .frame(height: Theme.formatBarHeight)
        .panelSurface(palette)
    }
}

/// Text-only quiet button: muted, fg on hover (or always fg when emphasized), no bezel.
struct QuietTextButtonStyle: ButtonStyle {
    var emphasized = false
    /// A colour of its own (the warm red of Delete), instead of fg/muted.
    var tint: Color? = nil
    /// The one main action (Send): full ink at medium weight; when it can't be used yet, dimmed but readable.
    var primary = false
    func makeBody(configuration: Configuration) -> some View {
        TextBody(configuration: configuration, emphasized: emphasized || primary, tint: tint, primary: primary)
    }

    private struct TextBody: View {
        let configuration: Configuration
        let emphasized: Bool
        let tint: Color?
        let primary: Bool
        @State private var hovering = false
        @Environment(\.palette) private var palette
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(primary ? TypeScale.uiMedium : TypeScale.ui)
                .foregroundStyle(tint.map { $0.opacity(hovering ? 1 : Tone.tintRest) }
                                 ?? (primary || (isEnabled && (hovering || emphasized)) ? palette.fg : palette.muted))
                .opacity(isEnabled ? (configuration.isPressed ? Tone.pressed : 1) : (primary ? Tone.dimmed : Tone.disabled))
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .animation(Motion.hover, value: hovering)
        }
    }
}

// MARK: - Editor

/// Bridges the format bar to the text view, and carries the selection rect for positioning the bar.
@Observable
@MainActor
final class EditorController {
    /// Selection bounds in the editor's coordinates, when something is selected.
    var selectionRect: CGRect?
    var isEditingLink = false
    @ObservationIgnored weak var textView: ComposerTextView?

    /// The text the link will go on, remembered while focus is in the link field.
    @ObservationIgnored private var linkRange: NSRange?

    var currentLink: String? { textView?.linkAtSelection }
    func toggleBold() { textView?.toggleTrait(.llBold) }
    func toggleItalic() { textView?.toggleTrait(.llItalic) }

    /// Opens the link field, keeping the editor's selection while focus moves into it.
    func startLinkEditing() {
        guard let textView, textView.selectedRange().length > 0 else { return }
        linkRange = textView.selectedRange()
        textView.keepsSelectionOnResign = true
        isEditingLink = true
    }

    func applyLink(_ url: String) {
        if let textView, let range = linkRange {
            textView.applyLink(url.trimmingCharacters(in: .whitespaces), to: range)
        }
        endLinkEditing()
    }

    func endLinkEditing() {
        isEditingLink = false
        linkRange = nil
        guard let textView else { return }
        textView.keepsSelectionOnResign = false
        textView.window?.makeFirstResponder(textView)
    }
}

struct ComposerEditor: NSViewRepresentable {
    let composer: Composer
    let bodySize: Double
    let palette: Palette
    let controller: EditorController
    let autoFocus: Bool
    /// Not read here; passing it makes SwiftUI update and re-measure the editor when the text height changes.
    let textHeight: CGFloat
    let onTextHeight: (CGFloat) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    final class Coordinator {
        var size: Double = 0
        var fg: NSColor?
        var composerId: UUID?
        var bodyVersion = -1
        /// Last measured height by (width, edit generation, size), so repeated layout probes are free.
        var measured: (width: CGFloat, generation: Int, size: Double, height: CGFloat)?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> ComposerTextView {
        let view = ComposerTextView.makeComposer()
        view.autoFocus = autoFocus
        controller.textView = view
        return view
    }

    func updateNSView(_ view: ComposerTextView, context: Context) {
        let model = model
        let controller = controller
        let reduceMotion = reduceMotion
        view.highlight = NSColor(palette.highlight)
        view.placeholderColor = NSColor(palette.muted)
        view.palette = palette
        view.bodySize = bodySize
        view.insertionPointColor = NSColor(palette.fg)
        view.onEdited = { model.composerEdited(hasText: $0) }
        view.onTextHeight = onTextHeight
        composer.bodyReader = { [weak view] in Theme.richText(from: view?.textStorage ?? NSAttributedString()) }
        view.onSend = { withAnimation(Motion.flow(reduceMotion)) { model.sendComposer() } }
        view.onEscape = { withAnimation(Motion.flow(reduceMotion)) { model.collapseComposer() } }
        view.onRequestLink = { controller.startLinkEditing() }
        view.onAttachFiles = { urls in withAnimation(Motion.gentle(reduceMotion)) { model.addAttachments(urls) } }
        view.onSelectionRect = { rect in
            withAnimation(Motion.gentle(reduceMotion)) {
                controller.selectionRect = rect
                if rect == nil, controller.isEditingLink { controller.endLinkEditing() }
            }
        }

        let fg = NSColor(palette.fg)
        if context.coordinator.composerId != composer.id || context.coordinator.bodyVersion != composer.bodyVersion {
            // A new composer, a restored draft or an undo: load its body.
            context.coordinator.composerId = composer.id
            context.coordinator.bodyVersion = composer.bodyVersion
            view.textStorage?.setAttributedString(Theme.composerText(composer.body, size: bodySize, palette: palette))
            // A drafted reply arrives as one undo step (⌘Z puts the body back as it was).
            if let previous = composer.undoBodyOnNextLoad {
                composer.undoBodyOnNextLoad = nil
                view.undoManager?.registerUndo(withTarget: composer) { target in
                    MainActor.assumeIsolated { target.replaceBody(previous) }
                }
                view.undoManager?.setActionName("Draft Reply")
            }
            // A fresh body with a signature: write above it.
            if composer.body.isBlank { view.setSelectedRange(NSRange(location: 0, length: 0)) }
            view.editGeneration += 1
        } else if context.coordinator.size != bodySize || context.coordinator.fg != fg, let storage = view.textStorage {
            // Text size or palette changed: re-style in place, keeping the selection.
            let selection = view.selectedRanges
            Theme.restyleParagraphs(storage, size: bodySize, palette: palette)
            view.selectedRanges = selection
            view.editGeneration += 1
        }
        view.resetTypingAttributes()
        context.coordinator.size = bodySize
        context.coordinator.fg = fg
    }

    /// Measures a copy of the editor's text on a throwaway layout (see SelectableText), once per edit and width;
    /// at least one line tall so the placeholder fits.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: ComposerTextView, context: Context) -> CGSize? {
        // Asked for its minimum (a zero width): it can be as narrow as the window needs; it just wraps.
        if proposal.width == 0 { return CGSize(width: 0, height: 0) }
        var width = proposal.width ?? Theme.readingColumnWidth
        if !width.isFinite || width <= 0 { width = Theme.readingColumnWidth }
        if let cached = context.coordinator.measured, cached.width == width,
           cached.generation == view.editGeneration, cached.size == bodySize {
            return CGSize(width: width, height: cached.height)
        }
        let text = NSAttributedString(attributedString: view.textStorage ?? NSAttributedString())
        let storage = NSTextStorage(attributedString: text)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        var height = layout.usedRect(for: container).height
        // A trailing newline adds an empty last line the used rect doesn't include.
        if text.string.hasSuffix("\n") || text.length == 0 { height += bodySize * Theme.readingLineHeight }
        let result = max(ceil(height), ceil(bodySize * Theme.readingLineHeight))
        context.coordinator.measured = (width, view.editGeneration, bodySize, result)
        return CGSize(width: width, height: result)
    }
}

/// The composer's text view: rich, editable, with a placeholder, ⌘B/⌘I/⌘K, "- " bullets, ⌘↩ to send, Esc to close.
final class ComposerTextView: ReadingTextView {
    var autoFocus = false
    var placeholderColor: NSColor = .secondaryLabelColor
    var palette: Palette = .make(darkMode: false, warmth: 8)
    var bodySize: Double = 17
    /// Every edit: whether there's any text (cheap); the full body is read on demand via `bodyReader`.
    var onEdited: ((Bool) -> Void)?
    /// Bumped on every change to the text, for measurement caching.
    var editGeneration = 0
    var onTextHeight: ((CGFloat) -> Void)?
    private var lastTextHeight: CGFloat = -1
    var onSend: (() -> Void)?
    var onEscape: (() -> Void)?
    var onRequestLink: (() -> Void)?
    var onSelectionRect: ((CGRect?) -> Void)?
    /// Files dropped or pasted into the body that aren't pictures: they become attachment chips.
    var onAttachFiles: (([URL]) -> Void)?
    private var lastReportedRect: CGRect?

    static func makeComposer() -> ComposerTextView {
        let (storage, container) = makeStack()
        let view = ComposerTextView(frame: .zero, textContainer: container)
        view.setUp(storage: storage)
        view.isEditable = true
        view.isRichText = true
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = true
        view.isAutomaticDashSubstitutionEnabled = true
        view.isContinuousSpellCheckingEnabled = true
        view.importsGraphics = false
        return view
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard autoFocus, let window else { return }
        autoFocus = false
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            window.makeFirstResponder(self)
            self.scrollRangeToVisible(self.selectedRange())
        }
    }

    /// Leaving the editor hides the format bar, except when focus is moving into its link field.
    override func resignFirstResponder() -> Bool {
        if !keepsSelectionOnResign {
            lastReportedRect = nil
            onSelectionRect?(nil)
        }
        return super.resignFirstResponder()
    }

    /// The live layout's height (the container tracks this view's width); reported only when it changes.
    private func reportTextHeightIfChanged() {
        guard let layoutManager, let textContainer else { return }
        layoutManager.ensureLayout(for: textContainer)
        var height = layoutManager.usedRect(for: textContainer).height
        if string.hasSuffix("\n") { height += bodySize * Theme.readingLineHeight }
        height = ceil(height)
        guard height != lastTextHeight else { return }
        lastTextHeight = height
        onTextHeight?(height)
    }

    func resetTypingAttributes() {
        let bold = typingAttributes[.llBold] as? Bool ?? false
        let italic = typingAttributes[.llItalic] as? Bool ?? false
        typingAttributes = Theme.composerAttributes(size: bodySize, palette: palette, bold: bold, italic: italic,
                                                    bullet: currentLineIsBullet)
    }

    // MARK: Pictures and files

    /// Picture data and files can be pasted too (the text view doesn't take graphics on its own).
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        [.fileURL, .png, .tiff] + super.readablePasteboardTypes
    }

    /// Dropped or pasted files: pictures go in at the caret (never their path as text); other files attach.
    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        if takePicturesAndFiles(from: pboard) { return true }
        return super.readSelection(from: pboard, type: type)
    }

    override func readSelection(from pboard: NSPasteboard) -> Bool {
        if takePicturesAndFiles(from: pboard) { return true }
        return super.readSelection(from: pboard)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let pboard = sender.draggingPasteboard
        if pboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) {
            // At the drop point, not wherever the caret was.
            let point = convert(sender.draggingLocation, from: nil)
            let index = characterIndexForInsertion(at: point)
            setSelectedRange(NSRange(location: index, length: 0))
            return takePicturesAndFiles(from: pboard)
        }
        return super.performDragOperation(sender)
    }

    private func takePicturesAndFiles(from pboard: NSPasteboard) -> Bool {
        let urls = (pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        if !urls.isEmpty {
            let pictures = urls.filter(InlineImageStore.isImage)
            insertPictures(pictures.compactMap(InlineImageStore.store(fileAt:)))
            let files = urls.filter { !InlineImageStore.isImage($0) }
            if !files.isEmpty { onAttachFiles?(files) }
            return true
        }
        // Picture data on the clipboard (a screenshot, an image copied from a page).
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            if let data = pboard.data(forType: type), let stored = InlineImageStore.store(data: data) {
                insertPictures([stored])
                return true
            }
        }
        return false
    }

    private func insertPictures(_ files: [URL]) {
        guard !files.isEmpty else { return }
        let width = min(Theme.readingColumnWidth, textContainer?.size.width ?? Theme.readingColumnWidth)
        let text = NSMutableAttributedString()
        for file in files {
            text.append(Theme.composerImage(file.path, size: bodySize, palette: palette, maxWidth: width))
        }
        let range = selectedRange()
        guard shouldChangeText(in: range, replacementString: text.string) else { return }
        textStorage?.replaceCharacters(in: range, with: text)
        didChangeText()
        setSelectedRange(NSRange(location: range.location + text.length, length: 0))
    }

    // MARK: Placeholder

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard !hasOwnText, firstLineIsEmpty else { return }
        var attributes = Theme.composerAttributes(size: bodySize, palette: palette)
        attributes[.foregroundColor] = placeholderColor
        NSAttributedString(string: Theme.composerPlaceholder, attributes: attributes)
            .draw(at: NSPoint(x: textContainerOrigin.x, y: textContainerOrigin.y))
    }

    // MARK: Changes

    /// Something written, not counting the (quiet) signature.
    var hasOwnText: Bool {
        guard let storage = textStorage else { return false }
        var found = false
        storage.enumerateAttribute(.llQuiet, in: NSRange(location: 0, length: storage.length)) { value, range, stop in
            if value as? Bool != true, storage.attributedSubstring(from: range).string.contains(where: { !$0.isWhitespace }) {
                found = true
                stop.pointee = true
            }
        }
        return found
    }

    private var firstLineIsEmpty: Bool { string.isEmpty || string.hasPrefix("\n") }

    override func didChangeText() {
        super.didChangeText()
        editGeneration += 1
        onEdited?(hasOwnText)
        reportTextHeightIfChanged()
        needsDisplay = true
        DispatchQueue.main.async { [weak self] in self?.keepCaretAndActionsInView() }
    }

    /// As the reply grows, keep the caret and the action row below it a comfortable margin above the window's bottom.
    private func keepCaretAndActionsInView() {
        guard let scrollView = enclosingScrollView, let documentView = scrollView.documentView,
              let layoutManager, let textContainer else { return }
        let caretIndex = min(selectedRange().location, (string as NSString).length)
        let glyph = layoutManager.glyphIndexForCharacter(at: max(0, caretIndex - (caretIndex == (string as NSString).length && caretIndex > 0 ? 1 : 0)))
        var caret = layoutManager.lineFragmentRect(forGlyphAt: min(glyph, max(0, layoutManager.numberOfGlyphs - 1)), effectiveRange: nil)
        if layoutManager.numberOfGlyphs == 0 { caret = NSRect(x: 0, y: 0, width: 1, height: bodySize * Theme.readingLineHeight) }
        caret = caret.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
        _ = textContainer
        let caretInDocument = convert(caret, to: documentView)
        let clip = scrollView.contentView
        let visible = clip.documentVisibleRect
        let needed = caretInDocument.maxY + Theme.composerFooterAllowance + Theme.composerScrollMargin
        let flipped = documentView.isFlipped
        if flipped {
            guard needed > visible.maxY else { return }
            let maxY = documentView.bounds.height - visible.height
            let target = NSPoint(x: visible.minX, y: min(maxY, needed - visible.height))
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                clip.animator().setBoundsOrigin(target)
            }
            scrollView.reflectScrolledClipView(clip)
        }
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        guard !stillSelecting else { return }
        reportSelection()
    }

    private func reportSelection() {
        let range = selectedRange()
        var rect: CGRect?
        if range.length > 0, let layoutManager, let textContainer {
            let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let bounds = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
            rect = bounds.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
        }
        guard rect != lastReportedRect else { return }
        lastReportedRect = rect
        onSelectionRect?(rect)
    }

    // MARK: Keys

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "b": toggleTrait(.llBold); return true
            case "i": toggleTrait(.llItalic); return true
            case "k":
                if selectedRange().length > 0 { onRequestLink?() }
                return true
            case "\r": onSend?(); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, event.keyCode == 36 || event.keyCode == 76 { onSend?(); return }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    // MARK: Bullets

    private var currentLineRange: NSRange {
        (string as NSString).paragraphRange(for: NSRange(location: selectedRange().location, length: 0))
    }

    private var currentLineIsBullet: Bool {
        guard !string.isEmpty else { return false }
        return (string as NSString).substring(with: currentLineRange).hasPrefix(RichText.bulletPrefix)
    }

    /// "- " at the start of a line becomes a bullet.
    override func insertText(_ string: Any, replacementRange: NSRange) {
        super.insertText(string, replacementRange: replacementRange)
        guard (string as? String) == " " else { return }
        let line = currentLineRange
        let text = (self.string as NSString).substring(with: line)
        guard text.hasPrefix("- ") else { return }
        let dash = NSRange(location: line.location, length: 2)
        if shouldChangeText(in: dash, replacementString: RichText.bulletPrefix) {
            textStorage?.replaceCharacters(in: dash, with: NSAttributedString(
                string: RichText.bulletPrefix, attributes: Theme.composerAttributes(size: bodySize, palette: palette, bullet: true)))
            restyle()
            didChangeText()
        }
    }

    /// Return continues a list; Return on an empty bullet ends it.
    override func insertNewline(_ sender: Any?) {
        guard currentLineIsBullet else { return super.insertNewline(sender) }
        let line = currentLineRange
        let content = (string as NSString).substring(with: line)
            .trimmingCharacters(in: .newlines)
        if content == RichText.bulletPrefix.trimmingCharacters(in: .whitespaces) || content == RichText.bulletPrefix {
            let bullet = NSRange(location: line.location, length: (content as NSString).length)
            if shouldChangeText(in: bullet, replacementString: "") {
                textStorage?.replaceCharacters(in: bullet, with: "")
                restyle()
                didChangeText()
            }
            return
        }
        super.insertNewline(sender)
        insertText(RichText.bulletPrefix, replacementRange: selectedRange())
        restyle()
    }

    private func restyle() {
        guard let textStorage else { return }
        let selection = selectedRanges
        Theme.restyleParagraphs(textStorage, size: bodySize, palette: palette)
        selectedRanges = selection
        resetTypingAttributes()
    }

    // MARK: Formatting

    func toggleTrait(_ key: NSAttributedString.Key) {
        let range = selectedRange()
        guard let textStorage else { return }
        if range.length == 0 {
            var attributes = typingAttributes
            let on = !(attributes[key] as? Bool ?? false)
            attributes[key] = on
            typingAttributes = Theme.composerAttributes(size: bodySize, palette: palette,
                                                        bold: attributes[.llBold] as? Bool ?? false,
                                                        italic: attributes[.llItalic] as? Bool ?? false,
                                                        bullet: currentLineIsBullet)
            return
        }
        var allOn = true
        textStorage.enumerateAttribute(key, in: range) { value, _, stop in
            if !(value as? Bool ?? false) { allOn = false; stop.pointee = true }
        }
        guard shouldChangeText(in: range, replacementString: nil) else { return }
        textStorage.addAttribute(key, value: !allOn, range: range)
        restyle()
        didChangeText()
    }

    var linkAtSelection: String? {
        let range = selectedRange()
        guard range.length > 0, let textStorage else { return nil }
        return textStorage.attribute(.link, at: range.location, effectiveRange: nil).map { "\($0)" }
    }

    func applyLink(_ url: String, to range: NSRange) {
        guard range.length > 0, NSMaxRange(range) <= (string as NSString).length, let textStorage,
              shouldChangeText(in: range, replacementString: nil) else { return }
        if url.isEmpty {
            textStorage.removeAttribute(.link, range: range)
        } else {
            let normalized = url.contains("://") || url.hasPrefix("mailto:") ? url : "https://\(url)"
            textStorage.addAttribute(.link, value: normalized, range: range)
        }
        restyle()
        didChangeText()
        setSelectedRange(range)
    }
}


// MARK: - Quoted content

/// Quoted history or a forwarded original, folded behind a small "•••" pill. Click to unroll, click again to fold.
struct QuotedFold: View {
    let text: String
    let bodySize: Double
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.none) {
            FoldPill(expanded: expanded) {
                withAnimation(Motion.reveal(reduceMotion)) { expanded.toggle() }
            }

            Collapsible(isExpanded: expanded) {
                VStack(alignment: .leading, spacing: Space.none) {
                    SelectableText(text: Theme.readingQuotedText(text, size: bodySize, palette: palette),
                                   highlight: palette.highlight)
                        .padding(.top, Theme.readingParagraphSpacing(bodySize))
                    // A second pill at the end: a long quote closes without scrolling back up.
                    FoldPill(expanded: true) { withAnimation(Motion.reveal(reduceMotion)) { expanded = false } }
                        .padding(.top, Theme.readingParagraphSpacing(bodySize))
                }
                .revealRow(index: 0)
            }
        }
    }
}

/// A borderless one-line field: no focus ring, no bezel, caret in fg (not the system accent).
struct PlainTextField: NSViewRepresentable {
    let text: String
    let color: NSColor
    let autoFocus: Bool
    var placeholder: String? = nil
    var placeholderColor: NSColor = .placeholderTextColor
    var font: NSFont = Theme.composerFieldNSFont
    var onEscape: (() -> Void)? = nil
    var onSubmit: (() -> Void)? = nil
    var onFocus: ((Bool) -> Void)? = nil
    /// Sees editing commands first (arrows, Return, Tab, Esc, Delete); true means handled.
    var onCommand: ((Selector) -> Bool)? = nil
    /// Let `text` replace what's in the field even while it's being edited (a recipient field clears itself when
    /// an address becomes a chip).
    var followsTextWhileEditing = false
    let onChange: (String) -> Void

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var onChange: (String) -> Void = { _ in }
        var onEscape: (() -> Void)?
        var onSubmit: (() -> Void)?
        var onCommand: ((Selector) -> Bool)?
        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            field.needsDisplay = true   // the placeholder goes as soon as there's text
            onChange(field.stringValue)
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if let onCommand, onCommand(selector) { return true }
            if selector == #selector(NSResponder.cancelOperation(_:)), let onEscape { onEscape(); return true }
            if selector == #selector(NSResponder.insertNewline(_:)), let onSubmit { onSubmit(); return true }
            return false
        }
    }

    /// Draws the placeholder through the same text path as typed text. AppKit's own placeholder sits about a
    /// third of a line too high in Source Serif (its top was clipped, and the caret looked misaligned with it).
    final class HintCell: NSTextFieldCell {
        var hint: NSAttributedString?

        override func drawInterior(withFrame frame: NSRect, in view: NSView) {
            super.drawInterior(withFrame: frame, in: view)
            let editing = ((view as? NSTextField)?.currentEditor() as? NSTextView)?.string
            guard let hint, (editing ?? stringValue).isEmpty else { return }
            // Typed text starts after the text container's own 2pt padding: the hint starts there too.
            hint.draw(with: titleRect(forBounds: frame).offsetBy(dx: Theme.textFieldTextInset, dy: 0),
                      options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }

    final class Field: NSTextField {
        var hint: NSAttributedString? {
            get { (cell as? HintCell)?.hint }
            set { (cell as? HintCell)?.hint = newValue; needsDisplay = true }
        }
        var caret: NSColor = .textColor
        var highlight: NSColor = .yellow
        var focusOnAppear = false

        /// Told when the field gains or loses keyboard focus (a form field draws its underline from it).
        var onFocus: ((Bool) -> Void)?

        override func textDidEndEditing(_ notification: Notification) {
            super.textDidEndEditing(notification)
            onFocus?(false)
        }

        override func becomeFirstResponder() -> Bool {
            let became = super.becomeFirstResponder()
            if became { onFocus?(true) }
            if let editor = currentEditor() as? NSTextView {
                editor.insertionPointColor = caret
                editor.selectedTextAttributes = [.backgroundColor: highlight]
            }
            return became
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard focusOnAppear, let window else { return }
            focusOnAppear = false
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                window.makeFirstResponder(self)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        let cell = HintCell(textCell: "")
        cell.isEditable = true
        cell.isSelectable = true
        cell.isScrollable = true
        cell.wraps = false
        field.cell = cell
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = font
        field.lineBreakMode = .byTruncatingTail
        field.cell?.usesSingleLineMode = true
        field.stringValue = text
        field.delegate = context.coordinator
        field.focusOnAppear = autoFocus
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.onChange = onChange
        context.coordinator.onEscape = onEscape
        context.coordinator.onSubmit = onSubmit
        context.coordinator.onCommand = onCommand
        field.onFocus = onFocus
        field.textColor = color
        field.caret = color
        field.highlight = NSColor(context.environment.palette.highlight)
        field.font = font
        if let placeholder {
            let hint = NSAttributedString(string: placeholder, attributes: [.foregroundColor: placeholderColor, .font: font])
            if field.hint != hint { field.hint = hint }
        }
        (field.currentEditor() as? NSTextView)?.insertionPointColor = color
        if let editor = field.currentEditor() as? NSTextView {
            if followsTextWhileEditing, editor.string != text {
                editor.string = text
                editor.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
            }
        } else if field.stringValue != text {
            field.stringValue = text
        }
    }
}

/// "Send later": the presets, or a date and time of your choosing.
struct SendLaterRow: View {
    let canSend: Bool
    let schedule: (Date) -> Void
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var picking = false
    @State private var picked = SendTime.nextMorning(after: Date())

    var body: some View {
        VStack(alignment: .trailing, spacing: Space.ms) {
            HStack(spacing: Theme.composerFooterSpacing) {
                Spacer(minLength: 0)
                Text("Send").foregroundStyle(palette.muted).font(TypeScale.ui)
                ForEach(SendTime.presets(now: Date()), id: \.title) { preset in
                    Button(preset.title) { schedule(preset.date) }
                        .buttonStyle(QuietTextButtonStyle(emphasized: true))
                        .disabled(!canSend)
                }
                Button("Pick a time\u{2026}") { withAnimation(Motion.gentle(reduceMotion)) { picking.toggle() } }
                    .buttonStyle(QuietTextButtonStyle())
            }
            if picking {
                HStack(spacing: Theme.composerFooterSpacing) {
                    Spacer(minLength: 0)
                    DatePicker("Send at", selection: $picked, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                        .labelsHidden()
                        .datePickerStyle(.field)
                        .font(TypeScale.ui)
                    Button("Schedule") { schedule(picked) }
                        .buttonStyle(QuietTextButtonStyle(emphasized: true))
                        .disabled(!canSend || picked <= Date())
                }
                .transition(.opacity)
            }
        }
    }
}

/// The small "…" that shows or hides what's folded away (quoted replies, a signature).
struct FoldPill: View {
    let expanded: Bool
    let toggle: () -> Void
    @Environment(\.palette) private var palette
    @State private var hovering = false

    var body: some View {
        Button(action: toggle) {
            Image(systemName: "ellipsis")
                .font(.system(size: Glyph.compact, weight: .semibold))
                .foregroundStyle(hovering || expanded ? palette.fg : palette.muted)
                .frame(width: Theme.foldPillWidth, height: Theme.foldPillHeight)
                // Open: a slightly darker fill, so it reads as the thing that closes it.
                .background(Capsule().fill(expanded ? palette.hover : palette.card))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .animation(Motion.hover, value: expanded)
        .help(expanded ? "Hide" : "Show more")
        .accessibilityLabel(expanded ? "Hide" : "Show more")
    }
}

/// "Draft reply": a quiet text button with a small sparkle. While it writes, the sparkle softly pulses and it reads
/// "Drafting…" (click or Esc stops). If the reply already had words: "Replace · Add below · Cancel".
struct DraftReplyControl: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        Group {
            switch model.replyDraftState {
            case .choosing:
                HStack(spacing: Space.sm) {
                    Button("Replace") { withAnimation(Motion.gentle(reduceMotion)) { model.applyHeldDraft(addBelow: false) } }
                        .buttonStyle(QuietTextButtonStyle(emphasized: true))
                    Text("\u{00B7}").foregroundStyle(palette.muted)
                    Button("Add below") { withAnimation(Motion.gentle(reduceMotion)) { model.applyHeldDraft(addBelow: true) } }
                        .buttonStyle(QuietTextButtonStyle(emphasized: true))
                    Text("\u{00B7}").foregroundStyle(palette.muted)
                    Button("Cancel") { withAnimation(Motion.gentle(reduceMotion)) { model.dismissHeldDraft() } }
                        .buttonStyle(QuietTextButtonStyle())
                }
                .font(TypeScale.ui)
            default:
                let drafting = model.replyDraftState == .drafting
                Button {
                    withAnimation(Motion.gentle(reduceMotion)) { drafting ? model.stopDraftingReply() : model.draftReply() }
                } label: {
                    HStack(spacing: Space.sm) {
                        ChromeIcon(systemName: "sparkles")
                            .opacity(drafting && pulse ? Tone.disabled : 1)
                        Text(drafting ? "Drafting\u{2026}" : "Draft reply")
                    }
                }
                .buttonStyle(QuietTextButtonStyle())
                .help(drafting ? "Stop (Esc)" : "Write a draft of the reply, on this Mac with Apple Intelligence")
                .onChange(of: drafting, initial: true) { _, on in
                    guard on, !reduceMotion else { pulse = false; return }
                    withAnimation(.easeInOut(duration: Motion.pulseDuration).repeatForever(autoreverses: true)) { pulse = true }
                }
            }
        }
        .transition(.opacity)
    }
}
