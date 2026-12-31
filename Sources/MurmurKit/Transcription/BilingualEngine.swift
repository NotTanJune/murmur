import AVFoundation
import Foundation

/// Two engines hear the same hold: the one that is best at English and one that also knows Hindi.
/// The English one is typed unless the other heard Hindi, so nobody has to say which language comes
/// next. On 115 of the owner's English recordings the second never heard any (2026-12-31).
///
/// English must not pay for it: the second engine starts beside the first, is fed from a queue of its
/// own, and at the release gets `patience` to finish; only once it has heard Hindi is it waited for.
/// If it fails or never ends, what it had counts only when it is about as long as the English text.
public actor BilingualEngine: TranscriptionEngine {
    private let english: any TranscriptionEngine
    private let mixed: any TranscriptionEngine
    /// Asked with the second engine's text and the first one's.
    private let holdsHindi: @Sendable (String, String) -> Bool
    private let patience: Duration
    private let hindiPatience: Duration

    private var mixedAudio: AsyncStream<AudioChunk>.Continuation?
    private var mixedText = ""
    /// Nothing more comes from it, and whether its text is all it had to say.
    private var mixedIsDone = false
    private var mixedIsWhole = false
    /// Tells the parts of an earlier session on the same instance from this one's.
    private var session = 0
    /// Whether the text of the last session came from the engine that knows Hindi.
    public private(set) var usedMixed = false

    public init(
        english: any TranscriptionEngine, mixed: any TranscriptionEngine,
        patience: Duration = .milliseconds(350), hindiPatience: Duration = .seconds(3),
        holdsHindi: @escaping @Sendable (String, String) -> Bool = { Hinglish.isIn($0, english: $1) }
    ) {
        self.english = english
        self.mixed = mixed
        self.patience = patience
        self.hindiPatience = hindiPatience
        self.holdsHindi = holdsHindi
    }

    public func preferredInputFormat() async -> AVAudioFormat? { await english.preferredInputFormat() }

    public func start() async throws -> AsyncThrowingStream<TranscriptionChunk, Error> {
        session += 1
        let current = session
        mixedText = ""
        mixedIsDone = false
        mixedIsWhole = false
        usedMixed = false
        let transcripts = try await english.start()
        let (audio, input) = AsyncStream<AudioChunk>.makeStream()
        mixedAudio = input
        Task { await self.runMixed(audio, session: current) }

        let (chunks, output) = AsyncThrowingStream<TranscriptionChunk, Error>.makeStream()
        Task {
            var text = ""
            var failure: (any Error)?
            do {
                for try await chunk in transcripts {
                    text = chunk.text
                    if chunk.isFinal { break }
                    output.yield(chunk)
                }
            } catch {
                failure = error
            }
            if let heard = await self.settle(session: current, english: text) {
                output.yield(TranscriptionChunk(text: heard, isFinal: true))
            } else if let failure {
                output.finish(throwing: failure)
                return
            } else {
                output.yield(TranscriptionChunk(text: text, isFinal: true))
            }
            output.finish()
        }
        return chunks
    }

    public func feed(_ chunk: AudioChunk) async {
        mixedAudio?.yield(chunk)
        await english.feed(chunk)
    }

    public func finish() async {
        mixedAudio?.finish()
        mixedAudio = nil
        await english.finish()
    }

    /// The second engine's whole session. It outlives `finish` when nobody waits for it.
    private func runMixed(_ audio: AsyncStream<AudioChunk>, session: Int) async {
        var isWhole = false
        do {
            guard let format = await mixed.preferredInputFormat() else { throw TranscriptionError.noAudioFormat }
            let transcripts = try await mixed.start()
            let reader = Task {
                for try await chunk in transcripts { self.heard(chunk, session: session) }
            }
            var resampler: BufferResampler?
            for await chunk in audio {
                if chunk.buffer.format == format {
                    await mixed.feed(chunk)
                    continue
                }
                if resampler == nil { resampler = BufferResampler(from: chunk.buffer.format, to: format) }
                if let converted = resampler?.convert(chunk.buffer) { await mixed.feed(AudioChunk(buffer: converted)) }
            }
            await mixed.finish()
            try await reader.value
            isWhole = true
        } catch {
            Log.speech.error("the Hindi engine did not run: \(error.localizedDescription, privacy: .public)")
            await mixed.finish()
        }
        guard session == self.session else { return }
        mixedIsDone = true
        if isWhole { mixedIsWhole = true }
    }

    private func heard(_ chunk: TranscriptionChunk, session: Int) {
        guard session == self.session else { return }
        mixedText = chunk.text
        if chunk.isFinal { (mixedIsDone, mixedIsWhole) = (true, true) }
    }

    /// The second engine's text if it heard Hindi, nil if the hold was in English.
    private func settle(session: Int, english: String) async -> String? {
        let start = ContinuousClock.now
        while session == self.session, !mixedIsDone {
            let limit = holdsHindi(mixedText, english) ? hindiPatience : patience
            guard ContinuousClock.now - start < limit else { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        guard session == self.session, holdsHindi(mixedText, english) else { return nil }
        if !mixedIsWhole {
            func words(_ text: String) -> Int { text.split(whereSeparator: \.isWhitespace).count }
            guard Double(words(mixedText)) >= 0.7 * Double(words(english)) else { return nil }
        }
        usedMixed = true
        return mixedText
    }
}

/// Turns one engine's buffers into another's format, keeping the resampler's state between them.
private final class BufferResampler {
    private let converter: AVAudioConverter
    private let target: AVAudioFormat

    init?(from source: AVAudioFormat, to target: AVAudioFormat) {
        guard let converter = AVAudioConverter(from: source, to: target) else { return nil }
        self.converter = converter
        self.target = target
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
        // Called synchronously inside `convert`, so nothing else touches it.
        nonisolated(unsafe) var pending: AVAudioPCMBuffer? = buffer
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, state in
            guard let next = pending else {
                state.pointee = .noDataNow
                return nil
            }
            pending = nil
            state.pointee = .haveData
            return next
        }
        guard status != .error, error == nil, output.frameLength > 0 else { return nil }
        return output
    }
}
