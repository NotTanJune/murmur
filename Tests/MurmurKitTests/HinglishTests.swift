import AVFoundation
import Foundation
import Testing

@testable import MurmurKit

struct HinglishTests {
    @Test("Hindi is found in mixed speech", arguments: [
        "yaar let's go for coffee tomorrow", "Acha, I will check and tell you.", "chalo thik Hai, see you tomorrow.",
        "dinner ke liye kya order Karen?", "mummy ne bola tha", "tum kal office aa rahe ho Kya?",
        "Kya?", "kahan ho", "report ko forward karo please", "mere ghar aao", "ghar mein koi hai",
    ])
    func found(_ text: String) { #expect(Hinglish.isIn(text)) }

    @Test("English is not taken for Hindi", arguments: [
        "open the tab and send me the report", "it is not a bug per se", "ya sure", "Okay.", "", "the main thing is to do it now",
        "jab the button in the other tab", "I hope he can bring the car to the bar", "let me see the sum of all this",
        "I made this song with Suno", "aur the chicken low mein please.", "a mere hum in the room", "he wore a bolo tie",
        "the koi pond has a mere two fish", "Kahan summation", "the chow mein and the koi",
    ])
    func english(_ text: String) { #expect(!Hinglish.isIn(text)) }

    @Test("The keyboard's list finds Hindi that the short lists do not know")
    func byList() {
        let list: Set<String> = ["fir", "batao", "dost", "tiktok", "rahul", "priya", "mein", "aur", "crypto"]
        func isIn(_ text: String, english: String = "") -> Bool { Hinglish.isIn(text, english: english, isHindiWord: list.contains) }
        #expect(isIn("fir batao dost"))
        #expect(!Hinglish.isIn("fir batao dost"))
        #expect(!isIn("open tiktok"))
        #expect(!isIn("tell Rahul and Priya"))
        // Both engines heard them, so they are no Hindi.
        #expect(!isIn("the crypto ad on tiktok", english: "The crypto ad on TikTok."))
        #expect(!isIn("aur the chicken low mein please", english: "Order the chicken lo mein please."))
        // Two in a long English text.
        #expect(!isIn("the crypto ad on tiktok " + String(repeating: "is what they said about it ", count: 5)))
    }

    @Test("Hindi takes its usual spelling and loses stray capitals")
    func tidied() {
        #expect(Hinglish.tidy("yeh kaam nahin kar Raha") == "ye kaam nahi kar raha")
        #expect(Hinglish.tidy("main Karte hain, thik Hai?") == "main karte hain, theek hai?")
        #expect(Hinglish.tidy("hum Dekhte hain wo Jaayegi, Swagat hai Shweta ka") == "hum dekhte hain wo jaayegi, Swagat hai Shweta ka")
        #expect(Hinglish.tidy("Rahul ko GitHub par bhejo") == "Rahul ko GitHub par bhejo")
        // Words that are not the same word keep apart.
        #expect(Hinglish.tidy("main ghar mein hoon aur wo hain") == "main ghar mein hoon aur wo hain")
    }

    @Test("Names keep their capital", arguments: [
        "Jake ko bolo yaar", "Lee aur Jane kal aa rahe hain", "Jai aur Karen ko bolo", "Leo aur Mila aur Lena aur Jo aur Dee kal",
        "iPhone SE mein kya hai", "mera Tab S9", "Hu ko bolo", "Thora ko bolo", "Kari ko bolo",
    ])
    func names(_ text: String) { #expect(Hinglish.tidy(text) == text) }

    @Test("A contact keeps their name")
    func contact() {
        #expect(Hinglish.tidy("Sahi ko bolo") == "sahi ko bolo")
        #expect(Hinglish.tidy("Sahi ko bolo", isName: { $0 == "sahi" }) == "Sahi ko bolo")
    }

    @Test("The owner's own spelling goes before the usual one")
    func habit() {
        let uses = ["nahin": 6.0, "nahi": 1, "woh": 1]
        #expect(Hinglish.tidy("nahi yaar wo nahin", uses: { uses[$0] ?? 0 }) == "nahin yaar wo nahin")
    }

    @Test("Cleanup leaves Hindi words alone")
    func cleaned() async {
        let text = await RuleBasedFormatter().format("um yaar ye code kaam nahi kar raha")
        #expect(text.lowercased().hasPrefix("yaar ye code kaam nahi kar raha"))
    }
}

/// Says fixed things at fixed moments.
private actor ScriptedEngine: TranscriptionEngine {
    let live: String, final: String
    let delay: Duration
    let fails: Bool, breaks: Bool
    let format: AVAudioFormat
    private(set) var fed: AVAudioFrameCount = 0
    private(set) var fedFormat: AVAudioFormat?
    private var output: AsyncThrowingStream<TranscriptionChunk, Error>.Continuation?

    init(_ final: String, live: String = "", after delay: Duration = .zero, fails: Bool = false, breaks: Bool = false, rate: Double = 16_000) {
        (self.final, self.live, self.delay, self.fails, self.breaks) = (final, live, delay, fails, breaks)
        format = AVAudioFormat(commonFormat: rate == 16_000 ? .pcmFormatFloat32 : .pcmFormatInt16, sampleRate: rate, channels: 1, interleaved: true)!
    }

    func preferredInputFormat() async -> AVAudioFormat? { format }
    func start() async throws -> AsyncThrowingStream<TranscriptionChunk, Error> {
        if fails { throw TranscriptionError.notRunning }
        fed = 0
        let (stream, output) = AsyncThrowingStream<TranscriptionChunk, Error>.makeStream()
        self.output = output
        return stream
    }
    func feed(_ chunk: AudioChunk) async {
        fed += chunk.buffer.frameLength
        fedFormat = chunk.buffer.format
        if !live.isEmpty { output?.yield(TranscriptionChunk(text: live, isFinal: false)) }
    }
    func finish() async {
        guard let output else { return }
        self.output = nil
        let (final, delay, breaks) = (final, delay, breaks)
        Task {
            try? await Task.sleep(for: delay)
            if breaks { return output.finish(throwing: TranscriptionError.notRunning) }
            output.yield(TranscriptionChunk(text: final, isFinal: true))
            output.finish()
        }
    }
}

struct BilingualEngineTests {
    private func hear(_ engine: BilingualEngine) async throws -> (text: String, seconds: Double) {
        let transcripts = try await engine.start()
        let format = try #require(await engine.preferredInputFormat())
        for _ in 0..<5 {
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1_600))
            buffer.frameLength = 1_600
            await engine.feed(AudioChunk(buffer: buffer))
        }
        try await Task.sleep(for: .milliseconds(50))
        let released = ContinuousClock.now
        await engine.finish()
        var text = ""
        for try await chunk in transcripts { text = chunk.text }
        return (text, Double((ContinuousClock.now - released) / .milliseconds(1)) / 1000)
    }

    @Test("English is typed by the English engine, Hindi by the other")
    func picks() async throws {
        let english = BilingualEngine(english: ScriptedEngine("Send me the report."), mixed: ScriptedEngine("send me the report"))
        #expect(try await hear(english).text == "Send me the report.")
        #expect(await english.usedMixed == false)
        let hindi = BilingualEngine(english: ScriptedEngine("Yeah, code come nay."), mixed: ScriptedEngine("ye code kaam nahin kar raha"))
        #expect(try await hear(hindi).text == "ye code kaam nahin kar raha")
        #expect(await hindi.usedMixed)
        // The same instance again, now in the other language.
        #expect(try await hear(hindi).text == "ye code kaam nahin kar raha")
    }

    @Test("English does not wait for a slow second engine, Hindi does")
    func waits() async throws {
        let english = BilingualEngine(english: ScriptedEngine("Hello."), mixed: ScriptedEngine("hello", live: "hello", after: .seconds(5)))
        let quick = try await hear(english)
        #expect(quick.text == "Hello.")
        #expect(quick.seconds < 1)
        let hindi = BilingualEngine(english: ScriptedEngine("Oh."), mixed: ScriptedEngine("abhi nahi yaar", live: "abhi", after: .milliseconds(800)))
        #expect(try await hear(hindi).text == "abhi nahi yaar")
    }

    @Test("Either engine may fail")
    func fails() async throws {
        let alone = BilingualEngine(english: ScriptedEngine("Hello."), mixed: ScriptedEngine("", fails: true))
        let quick = try await hear(alone)
        #expect(quick.text == "Hello.")
        #expect(quick.seconds < 0.3)
        let broken = BilingualEngine(english: ScriptedEngine("", fails: true), mixed: ScriptedEngine("abhi nahi"))
        await #expect(throws: (any Error).self) { _ = try await broken.start() }
    }

    @Test("Half of what the second engine had to say does not replace the English text")
    func partial() async throws {
        let said = "Please tell Rahul that the meeting moved to five."
        let broken = BilingualEngine(english: ScriptedEngine(said), mixed: ScriptedEngine("", live: "yaar", breaks: true))
        #expect(try await hear(broken).text == said)
        let stuck = BilingualEngine(
            english: ScriptedEngine(said), mixed: ScriptedEngine("", live: "yaar", after: .seconds(9)), hindiPatience: .milliseconds(600))
        #expect(try await hear(stuck).text == said)
        // Nearly all of it is better than Hindi heard as English.
        let late = BilingualEngine(
            english: ScriptedEngine("Yeah, code come nay."), mixed: ScriptedEngine("", live: "ye code kaam nahi", after: .seconds(9)),
            hindiPatience: .milliseconds(600))
        #expect(try await hear(late).text == "ye code kaam nahi")
    }

    @Test("The second engine gets the whole hold in its own format")
    func converts() async throws {
        let mixed = ScriptedEngine("abhi nahi", rate: 24_000)
        _ = try await hear(BilingualEngine(english: ScriptedEngine("Oh."), mixed: mixed))
        #expect(await mixed.fedFormat?.sampleRate == 24_000)
        #expect(abs(Int(await mixed.fed) - 12_000) < 200)
    }
}

/// `MURMUR_HINDI_EVAL=<folder of audio>`: both of Apple's engines hear each file at the speed it was
/// spoken, as a hold would, and what the release waits for is printed. The English one stands in for
/// Bark, whose model a test process would have to compile first.
struct BilingualEvaluation {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MURMUR_HINDI_EVAL"] != nil))
    func release() async throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MURMUR_HINDI_EVAL"] ?? "")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { ["wav", "flac"].contains($0.pathExtension) }.sorted { $0.path < $1.path }
        #expect(await AppleSpeechEngine.prewarm(locale: Hinglish.locale))
        // One at a time: side by side they wait for each other.
        for file in files {
                    var line = file.lastPathComponent
                    for both in [false, true] {
                        let english = AppleSpeechEngine(locale: Locale(identifier: "en-US"))
                        let engine: any TranscriptionEngine = both
                            ? BilingualEngine(english: english, mixed: AppleSpeechEngine(locale: Hinglish.locale)) : english
                        let format = try #require(await engine.preferredInputFormat())
                        let audio = try AVAudioFile(forReading: file, commonFormat: format.commonFormat, interleaved: format.isInterleaved)
                        try #require(audio.processingFormat.sampleRate == format.sampleRate)
                        let transcripts = try await engine.start()
                        let reader = Task {
                            var text = ""
                            for try await chunk in transcripts { text = chunk.text }
                            return text
                        }
                        let step = AVAudioFrameCount(format.sampleRate / 20)
                        while audio.framePosition < audio.length {
                            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: step))
                            try audio.read(into: buffer, frameCount: step)
                            await engine.feed(AudioChunk(buffer: buffer))
                            try await Task.sleep(for: .milliseconds(50))
                        }
                        let released = ContinuousClock.now
                        await engine.finish()
                        let text = try await reader.value
                        line += "\t\(Int((ContinuousClock.now - released) / .milliseconds(1)))"
                        if let engine = engine as? BilingualEngine { line += "\t\(await engine.usedMixed ? "Hindi" : "English")\t\(Hinglish.tidy(text))" }
                    }
                    print("release:", line)
        }
    }
}
