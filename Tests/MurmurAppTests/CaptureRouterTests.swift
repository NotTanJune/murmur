import AVFoundation
import Speech
import Testing
import MurmurKit
@testable import Murmur

@Suite struct CaptureRouterTests {
    private static let float = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

    /// A 0.1 s buffer at 16 kHz whose first sample identifies it.
    private func chunk(_ id: Float) -> AudioChunk {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1_600)!
        buffer.frameLength = 1_600
        buffer.floatChannelData![0][0] = id
        return AudioChunk(buffer: buffer)
    }

    private func ids(_ stream: AsyncStream<AudioChunk>, count: Int) async -> [Float] {
        var result: [Float] = []
        for await chunk in stream {
            result.append(chunk.buffer.floatChannelData![0][0])
            if result.count == count { break }
        }
        return result
    }

    @Test("Between holds only the last ~0.3 s is kept, and a press starts from it, in order")
    func preRollThenLive() async {
        let router = CaptureRouter()
        for id in 1...10 { router.route(chunk(Float(id))) }   // 1 s of idle audio

        let (stream, continuation) = AsyncStream<AudioChunk>.makeStream()
        router.attach(continuation, as: Self.float) { _ in }
        router.route(chunk(11))
        router.route(chunk(12))

        // 0.3 s of pre-roll (chunks 8–10), then live audio.
        #expect(await ids(stream, count: 5) == [8, 9, 10, 11, 12])
    }

    @Test("Releasing a hold sends audio back to an empty pre-roll")
    func detachClears() async {
        let router = CaptureRouter()
        let (first, firstContinuation) = AsyncStream<AudioChunk>.makeStream()
        router.attach(firstContinuation, as: Self.float) { _ in }
        router.route(chunk(1))
        router.detach()
        router.route(chunk(2))

        let (second, secondContinuation) = AsyncStream<AudioChunk>.makeStream()
        router.attach(secondContinuation, as: Self.float) { _ in }
        router.route(chunk(3))
        #expect(await ids(first, count: 1) == [1])
        #expect(await ids(second, count: 2) == [2, 3])
    }

    @Test("A hold whose engine wants another format gets its pre-roll in that format")
    func preRollMatchesTheHold() async throws {
        // The microphone idles in Bark's Float32 while Apple's transcriber stands in for a
        // Bark that is still loading. SpeechAnalyzer ends the process on anything but Int16.
        let int16 = try #require(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true))
        let router = CaptureRouter()
        for _ in 0..<3 { router.route(chunk(0.5)) }

        let (stream, continuation) = AsyncStream<AudioChunk>.makeStream()
        router.attach(continuation, as: int16) { _ in }
        continuation.finish()

        var frames = 0
        var firstSamples: [Int16] = []
        for await chunk in stream {
            try #require(chunk.buffer.format == int16)
            _ = AnalyzerInput(buffer: chunk.buffer)
            frames += Int(chunk.buffer.frameLength)
            firstSamples.append(try #require(chunk.buffer.int16ChannelData)[0][0])
        }
        #expect(frames == 4_800)
        #expect(firstSamples.count == 3)
        #expect(firstSamples.allSatisfy { abs(Int($0) - 16_384) <= 2 })
    }
}
