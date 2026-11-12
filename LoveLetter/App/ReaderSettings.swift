import Foundation
import Observation
import SwiftUI

/// Reading preferences: dark mode, warmth and body text size. Persisted in UserDefaults.
@Observable
@MainActor
final class ReaderSettings {
    static let bodySizeRange: ClosedRange<Double> = 14...26
    static let defaultBodySize: Double = 17
    static let warmthRange = Palette.warmthRange
    static let defaultWarmth: Double = 8

    private enum Key {
        static let darkMode = "ReaderDarkMode"
        static let warmth = "ReaderWarmth"
        static let bodySize = "ReaderBodySize"
    }

    @ObservationIgnored private let defaults: UserDefaults

    var darkMode: Bool {
        didSet { defaults.set(darkMode, forKey: Key.darkMode) }
    }

    /// 0–24, whole steps.
    var warmth: Double {
        didSet { defaults.set(warmth, forKey: Key.warmth) }
    }

    /// 14–26 pt, whole steps.
    var bodySize: Double {
        didSet { defaults.set(bodySize, forKey: Key.bodySize) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        darkMode = defaults.bool(forKey: Key.darkMode)
        warmth = Self.clamp(defaults.object(forKey: Key.warmth) as? Double ?? Self.defaultWarmth, Self.warmthRange)
        bodySize = Self.clamp(defaults.object(forKey: Key.bodySize) as? Double ?? Self.defaultBodySize, Self.bodySizeRange)
    }

    var palette: Palette { .make(darkMode: darkMode, warmth: warmth) }

    var canIncreaseSize: Bool { bodySize < Self.bodySizeRange.upperBound }
    var canDecreaseSize: Bool { bodySize > Self.bodySizeRange.lowerBound }

    func setBodySize(_ size: Double) { bodySize = Self.clamp(size, Self.bodySizeRange) }
    func setWarmth(_ value: Double) { warmth = Self.clamp(value, Self.warmthRange) }
    func increaseSize() { setBodySize(bodySize + 1) }
    func decreaseSize() { setBodySize(bodySize - 1) }

    /// Whole steps within range; a non-number (e.g. a corrupted preference) falls back to the low end.
    private static func clamp(_ value: Double, _ range: ClosedRange<Double>) -> Double {
        guard value.isFinite else { return range.lowerBound }
        return min(max(value.rounded(), range.lowerBound), range.upperBound)
    }
}
