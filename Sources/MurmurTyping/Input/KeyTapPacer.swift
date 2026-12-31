import Foundation

/// Decides whether a key's click and haptic tap still play. Touches that waited for a busy main
/// thread are all handled at once when it is free, and their taps then came as one burst, some time
/// after the fingers (owner, 2026-12-31). One tap plays for such a burst; keys that really landed
/// close together, as two thumbs do, each keep theirs.
public struct KeyTapPacer: Sendable {
    /// Two taps closer than this are looked at.
    static let window: TimeInterval = 0.035
    /// How much closer together than their touches they must be to count as a burst.
    static let slack: TimeInterval = 0.015

    private var lastPlayed: TimeInterval = -.infinity
    private var lastTouch: TimeInterval = -.infinity

    public init() {}

    /// `touch` is when the finger landed, on the same clock as `now`.
    public mutating func allows(touch: TimeInterval, now: TimeInterval) -> Bool {
        let gap = now - lastPlayed
        if gap < Self.window, (touch - lastTouch) - gap > Self.slack { return false }
        lastPlayed = now
        lastTouch = touch
        return true
    }
}
