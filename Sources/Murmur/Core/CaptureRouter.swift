import AVFoundation
import Foundation
import MurmurKit

/// Where captured audio goes: into the hold in progress, or, between holds with the
/// microphone kept open, into a short pre-roll that the next hold starts from.
///
/// The pre-roll is what makes an always-open microphone feel instant. The key handler runs
/// a few milliseconds after the physical press, and people start talking as their finger
/// lands, so a hold begins with the last `preRollSeconds` of audio from *before* the press.
/// Nothing older is ever kept, and nothing is written anywhere.
///
/// Called from the real-time audio thread, so all state sits behind one lock.
final class CaptureRouter: @unchecked Sendable {
    static let preRollSeconds: Double = 0.3

    private let lock = NSLock()
    private var continuation: AsyncStream<AudioChunk>.Continuation?
    private var onLevel: (@Sendable (Float) -> Void)?
    private var preRoll: [AudioChunk] = []
    private var preRollSeconds: Double = 0

    /// Audio thread: one converted buffer.
    func route(_ chunk: AudioChunk) {
        lock.lock()
        defer { lock.unlock() }
        if let continuation {
            continuation.yield(chunk)
            return
        }
        preRoll.append(chunk)
        preRollSeconds += Self.duration(of: chunk)
        while let first = preRoll.first, preRollSeconds - Self.duration(of: first) >= Self.preRollSeconds {
            preRoll.removeFirst()
            preRollSeconds -= Self.duration(of: first)
        }
    }

    /// Audio thread: input level, forwarded only while a hold is attached.
    func level(_ value: Float) {
        lock.lock()
        let onLevel = onLevel
        lock.unlock()
        onLevel?(value)
    }

    /// Hands the audio to a hold, starting with whatever pre-roll was collected, in the
    /// hold's `format`. The pre-roll is in the format the microphone idled in, which differs
    /// when another engine stands in, and Apple's transcriber ends the process on audio in
    /// any format but its own.
    func attach(
        _ continuation: AsyncStream<AudioChunk>.Continuation,
        as format: AVAudioFormat,
        onLevel: @escaping @Sendable (Float) -> Void
    ) {
        lock.lock()
        defer { lock.unlock() }
        for chunk in Self.converted(preRoll, to: format) { continuation.yield(chunk) }
        preRoll.removeAll()
        preRollSeconds = 0
        self.continuation = continuation
        self.onLevel = onLevel
    }

    /// The hold is over; audio goes back to the pre-roll, starting empty.
    func detach() {
        lock.lock()
        defer { lock.unlock() }
        continuation = nil
        onLevel = nil
        preRoll.removeAll()
        preRollSeconds = 0
    }

    /// Capture idles in mono Float32 for every engine but Apple's. Audio that can't be
    /// converted is left out: a hold that starts 0.3 s late is better than a crash.
    private static func converted(_ chunks: [AudioChunk], to format: AVAudioFormat) -> [AudioChunk] {
        var converter: PCMConverter?
        return chunks.compactMap { chunk in
            let source = chunk.buffer.format
            if source == format { return chunk }
            guard source.channelCount == 1, let samples = chunk.buffer.floatChannelData?[0] else { return nil }
            if converter == nil { converter = PCMConverter(sourceRate: source.sampleRate, target: format) }
            return converter?
                .convert(Array(UnsafeBufferPointer(start: samples, count: Int(chunk.buffer.frameLength))))
                .map { AudioChunk(buffer: $0) }
        }
    }

    private static func duration(of chunk: AudioChunk) -> Double {
        let rate = chunk.buffer.format.sampleRate
        return rate > 0 ? Double(chunk.buffer.frameLength) / rate : 0
    }
}
