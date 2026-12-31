import CoreGraphics
import os

/// The readings of the last few stretches of a swipe. The path is decoded in the background while the
/// finger moves, so that the lift, on the main thread, finds its word read already. A decoding is made by
/// whoever asks first; the lift waits for the rest of one under way instead of making it again, and an
/// unfair lock lends the main thread's priority to the thread it waits for (as `DecodeMemo` does for taps).
///
/// It knows nothing of the lexicon or the decoder: whoever changes those starts a new memo.
public final class SwipeMemo: Sendable {
    private final class Entry: Sendable {
        let path: [CGPoint]
        let previous: Int?
        let readings = OSAllocatedUnfairLock<[SwipeDecoder.Candidate]?>(initialState: nil)

        init(path: [CGPoint], previous: Int?) { (self.path, self.previous) = (path, previous) }
    }

    /// The stretch being read, the one before, and one for the preview.
    private static let limit = 3
    private let entries = OSAllocatedUnfairLock(initialState: [Entry]())

    public init() {}

    /// Whether the readings are there, made or being made.
    public func has(path: [CGPoint], previous: Int?) -> Bool {
        entries.withLock { $0.contains { $0.previous == previous && $0.path == path } }
    }

    public func readings(
        path: [CGPoint], previous: Int?, decode: () -> [SwipeDecoder.Candidate]
    ) -> [SwipeDecoder.Candidate] {
        let entry = entries.withLock { entries in
            if let known = entries.first(where: { $0.previous == previous && $0.path == path }) { return known }
            let entry = Entry(path: path, previous: previous)
            entries = [entry] + entries.prefix(Self.limit - 1)
            return entry
        }
        return entry.readings.withLockUnchecked { readings in
            if let readings { return readings }
            let made = decode()
            readings = made
            return made
        }
    }
}
