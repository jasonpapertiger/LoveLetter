import AppKit
import SwiftUI

/// Swipe state for the thread list: which card is moving, by how much, and which ones just left (so an undo
/// can bring them back from the side they went). Gesture input comes from the trackpad monitor and click-drag.
@Observable
@MainActor
final class SwipeController {
    var width: CGFloat = 330
    var threshold: CGFloat { width * Theme.swipeCommitFraction }
    private(set) var activeKey: String?
    private(set) var activeOffset: CGFloat = 0
    private(set) var departed: [String: HorizontalEdge] = [:]

    @ObservationIgnored var hoveredKey: String?
    @ObservationIgnored var reduceMotion = false
    /// Set by the list on every render so it always sees the current order.
    @ObservationIgnored var onCommit: ((String, HorizontalEdge) -> Void)?
    @ObservationIgnored private var dragIsHorizontal: Bool?
    @ObservationIgnored private var suppressTapUntil = Date.distantPast
    @ObservationIgnored private var crossedThreshold = false

    func offset(for key: String) -> CGFloat { key == activeKey ? activeOffset : 0 }

    func hover(_ key: String, _ inside: Bool) {
        if inside { hoveredKey = key; hoverSuspendedAt = nil } else if hoveredKey == key { hoveredKey = nil }
    }

    /// After j/k (or a scroll under a still pointer) the card under the pointer isn't the target any more, until
    /// the mouse moves again.
    @ObservationIgnored private var hoverSuspendedAt: NSPoint?

    func suspendHover() { hoverSuspendedAt = NSEvent.mouseLocation }

    /// The hovered card, unless hover is suspended and the pointer hasn't moved since.
    var effectiveHoveredKey: String? {
        if let point = hoverSuspendedAt {
            guard NSEvent.mouseLocation != point else { return nil }
            hoverSuspendedAt = nil
        }
        return hoveredKey
    }

    /// True while a card is mid-swipe (or just released), so the swipe doesn't also count as a click.
    func isSwiping(_ key: String) -> Bool {
        Date() < suppressTapUntil || (activeKey == key && abs(activeOffset) > 2)
    }

    // MARK: Tracking

    /// How far the finger (or pointer) has gone; the card follows it with resistance.
    @ObservationIgnored private var travel: CGFloat = 0

    func move(_ key: String, by dx: CGFloat) {
        if activeKey != key { activeKey = key; activeOffset = 0; travel = 0; crossedThreshold = false }
        follow(travel + dx)
    }

    /// The card resists more the further it goes: each extra point of travel moves it a little less, so a light
    /// swipe is a nudge and reaching the commit point takes a clear, deliberate swipe.
    private func follow(_ newTravel: CGFloat) {
        travel = newTravel
        let scale = max(width, 1) * Theme.swipeResistance
        activeOffset = (travel > 0 ? 1 : -1) * scale * (1 - exp(-abs(travel) / scale))
        suppressTapUntil = Date().addingTimeInterval(0.3)
        let crossed = abs(activeOffset) >= threshold
        if crossed != crossedThreshold {
            crossedThreshold = crossed
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }

    /// Release: commit past the threshold or on a quick flick in the same direction; otherwise spring back.
    func end(_ key: String, flick: CGFloat) {
        guard activeKey == key else { return }
        let flicked = abs(flick) > Theme.swipeFlickSpeed && (flick > 0) == (activeOffset > 0)
            && abs(activeOffset) > width * Theme.swipeFlickMinFraction
        if abs(activeOffset) >= threshold || flicked {
            onCommit?(key, activeOffset > 0 ? .trailing : .leading)
        } else {
            travel = 0
            withAnimation(Motion.flow(reduceMotion)) { activeOffset = 0 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, self.activeOffset == 0 else { return }
                self.activeKey = nil
            }
        }
    }

    /// Back to rest without leaving (a swipe that asks first).
    func springBack(_ key: String) {
        guard activeKey == key else { return }
        travel = 0
        withAnimation(Motion.flow(reduceMotion)) { activeOffset = 0 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, self.activeOffset == 0 else { return }
            self.activeKey = nil
        }
    }

    func drag(_ key: String, translation: CGSize) {
        if dragIsHorizontal == nil {
            guard abs(translation.width) + abs(translation.height) > 6 else { return }
            dragIsHorizontal = abs(translation.width) > abs(translation.height) * 1.2
        }
        guard dragIsHorizontal == true else { return }
        if activeKey != key { activeKey = key; activeOffset = 0; travel = 0; crossedThreshold = false }
        follow(translation.width)
    }

    func dragEnded(_ key: String, predicted: CGFloat) {
        defer { dragIsHorizontal = nil }
        guard dragIsHorizontal == true else { return }
        end(key, flick: (predicted - activeOffset) / 10)
    }

    // MARK: Leaving and coming back

    /// Slides a card off toward `edge`, then runs `completion` (which removes it from the list).
    /// Cards currently sliding out (a second e/# or swipe on them is ignored).
    @ObservationIgnored private(set) var leaving: Set<String> = []

    func slideOut(_ key: String, _ edge: HorizontalEdge, completion: @escaping () -> Void) {
        guard leaving.insert(key).inserted else { return }
        if activeKey != key { activeKey = key; activeOffset = 0 }
        let distance = (width + 40) * (edge == .trailing ? 1 : -1)
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .smooth(duration: 0.28)) { activeOffset = distance }
        if hoveredKey == key { hoveredKey = nil }
        DispatchQueue.main.asyncAfter(deadline: .now() + (reduceMotion ? 0.12 : 0.22)) { [weak self] in
            guard let self else { return }
            self.departed[key] = edge
            self.leaving.remove(key)
            completion()
            self.activeKey = nil
            self.activeOffset = 0
        }
    }

    /// A card that left by swiping comes back (undo) from the side it went; everything else uses the list motion.
    func transition(for key: String, reduceMotion: Bool) -> AnyTransition {
        guard let edge = departed[key], !reduceMotion else { return Motion.listRow(reduceMotion) }
        return .asymmetric(insertion: .opacity.combined(with: .offset(x: edge == .trailing ? Motion.swipeReturnDistance : -Motion.swipeReturnDistance)),
                           removal: .opacity)
    }
}

/// Two-finger horizontal swipes over a card. Locks to an axis after the first few points so vertical scrolling
/// is untouched; a horizontal gesture (and its momentum) is consumed and drives the card.
struct SwipeScrollMonitor: NSViewRepresentable {
    let controller: SwipeController
    let commit: (String, HorizontalEdge) -> Void

    func makeNSView(context: Context) -> MonitorView { MonitorView() }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.controller = controller
        controller.onCommit = commit
    }

    /// The commit closure captures the list (and its query results); drop it with the list, or it keeps them alive.
    static func dismantleNSView(_ view: MonitorView, coordinator: ()) {
        view.controller?.onCommit = nil
    }

    final class MonitorView: NSView {
        weak var controller: SwipeController?
        private var monitor: Any?
        private var key: String?
        private var horizontal: Bool?
        private var accumulated = CGSize.zero
        private var lastDelta: CGFloat = 0
        private var swallowingMomentum = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, event.window === self.window else { return event }
                // Local event monitors run on the main thread.
                let box = EventBox(event: event)
                let used = MainActor.assumeIsolated { self.handle(box.event) }
                return used ? nil : event
            }
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }

        @MainActor
        /// Whether the event was used (and should be swallowed).
        private func handle(_ event: NSEvent) -> Bool {
            if !event.momentumPhase.isEmpty {
                // The momentum after a horizontal swipe is swallowed through its last event.
                let swallow = swallowingMomentum
                if event.momentumPhase.contains(.ended) || event.momentumPhase.contains(.cancelled) { swallowingMomentum = false }
                if !swallow { controller?.suspendHover() }
                return swallow
            }
            guard event.hasPreciseScrollingDeltas else { controller?.suspendHover(); return false }
            if event.phase.contains(.began) {
                // Only gestures that start over the list count (the hovered card may have just left).
                let point = convert(event.locationInWindow, from: nil)
                key = bounds.contains(point) ? controller?.hoveredKey : nil
                horizontal = nil
                accumulated = .zero
                lastDelta = 0
                swallowingMomentum = false
            }
            guard let key, let controller else { return false }
            // Follow the fingers whichever way the user's scroll direction is set.
            let dx = event.scrollingDeltaX * (event.isDirectionInvertedFromDevice ? 1 : -1) * Theme.swipeTrackpadGain
            let dy = event.scrollingDeltaY

            if horizontal == nil {
                accumulated.width += dx
                accumulated.height += dy
                guard abs(accumulated.width) + abs(accumulated.height) > 8 else { return false }
                // Clearly sideways before it counts as a swipe; anything diagonal stays a scroll.
                horizontal = abs(accumulated.width) > abs(accumulated.height) * 1.8
                // A vertical scroll moves cards out from under a still pointer.
                guard horizontal == true else { controller.suspendHover(); return false }
                controller.move(key, by: accumulated.width)
                return true
            }
            guard horizontal == true else { controller.suspendHover(); return false }

            if event.phase.contains(.changed) {
                controller.move(key, by: dx)
                lastDelta = dx
            }
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                swallowingMomentum = true
                controller.end(key, flick: lastDelta)
                self.key = nil
                horizontal = nil
            }
            return true
        }
    }
}

/// Plain-key shortcuts for the list. Ignored while something is being typed.
struct ListKeyMonitor: NSViewRepresentable {
    /// Only the newest exclusive monitor handles keys (lists overlap briefly while crossfading).
    var exclusive = true
    /// Returns whether the key was used.
    let handler: (NSEvent) -> Bool

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.exclusive = exclusive
        return view
    }
    func updateNSView(_ view: MonitorView, context: Context) { view.handler = handler }

    final class MonitorView: NSView {
        nonisolated(unsafe) private static weak var newest: MonitorView?
        var handler: ((NSEvent) -> Bool)?
        var exclusive = true
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            if exclusive { Self.newest = self }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                // While two lists overlap in a crossfade, only the newest one handles keys.
                guard let self, !self.exclusive || self === Self.newest, let window = self.window, event.window === window
                else { return event }
                if let text = window.firstResponder as? NSTextView, text.isEditable { return event }
                return MainActor.assumeIsolated { self.handler?(event) == true } ? nil : event
            }
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }
}

/// Carries an event into a main-actor closure from a monitor that is already on the main thread.
private struct EventBox: @unchecked Sendable {
    let event: NSEvent
}

/// Which thread the triage keys act on: the hovered card when there is one in the list, else the selected thread.
enum TriageTarget {
    static func resolve(hovered: String?, selected: String?, in keys: [String]) -> String? {
        if let hovered, keys.contains(hovered) { return hovered }
        if let selected, keys.contains(selected) { return selected }
        return nil
    }
}
