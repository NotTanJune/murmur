import CoreGraphics
import Foundation
import Testing

@testable import MurmurTyping

/// The whole of autocorrect on whole sentences, with the language model the phone ships: every
/// word is typed with noise, finished with a space as `TypingController` finishes it, and compared
/// with what was meant. Each wrong word is put in the class of the mistake that made it.
///
/// Skipped unless `MURMUR_CONTEXT_BENCH=1`. `MURMUR_TYPING_LM_DIR=ios/TypingLM` gives it the model
/// (without it the pair model stands alone) and `MURMUR_HINGLISH_MTM` the shipped word list.
/// `MURMUR_CONTEXT_SETTINGS` holds settings to compare, split by `;`: `@strong` for a level or
/// `knownMargin=3,mixedUp=4`. `MURMUR_CONTEXT_SENTENCES` names a file of more sentences, one a line. `MURMUR_CONTEXT_SPLIT`
/// is `odd` or `even`, and `MURMUR_CONTEXT_SEED` changes the noise. `MURMUR_CONTEXT_LIST=1` prints every miss.
@Suite struct ContextCorrectionBench {
    static let environment = ProcessInfo.processInfo.environment
    static let enabled = environment["MURMUR_CONTEXT_BENCH"] == "1"

    enum Mistake: String, CaseIterable {
        case none, slip, jumbled, realWord, lostTaps
    }

    struct Tally {
        var words = 0, right = 0, changed = 0
    }

    typealias Random = AutocorrectReplayTests.SplitMix64

    /// Pairs that people mix up and spelling alone cannot tell apart.
    static let mixedUp: [String: String] = [
        "their": "there", "there": "their", "your": "you're", "you're": "your", "its": "it's", "it's": "its",
        "then": "than", "than": "then", "from": "form", "form": "from", "were": "where", "where": "were",
        "too": "to", "quite": "quiet", "quiet": "quite", "lose": "loose", "of": "if", "if": "of", "on": "in",
        "in": "on", "we're": "were", "and": "an", "for": "fir", "with": "wish", "now": "not", "want": "wait",
    ]

    @Test(.enabled(if: ContextCorrectionBench.enabled))
    func sentences() throws {
        let environment = Self.environment
        let model = try environment["MURMUR_HINGLISH_MTM"].map { try TypingModel(url: URL(fileURLWithPath: $0)) }
        let fixture = try TypingFixture(model: model)
        let predictor = try environment["MURMUR_TYPING_LM_DIR"].map { path in
            try NextWordPredictor(
                files: #require(NextWordPredictor.Files(folder: URL(fileURLWithPath: path))), words: fixture.model)
        }
        var lines = try AutocorrectReplayTests.sentences()
        if let path = environment["MURMUR_CONTEXT_SENTENCES"] {
            lines = try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n").map(String.init)
        }
        if let split = environment["MURMUR_CONTEXT_SPLIT"] {
            lines = lines.enumerated().filter { ($0.offset % 2 == 1) == (split == "odd") }.map(\.element)
        }
        // The same noise for every setting.
        var random = Random(seed: 0xC0_17E5 &+ (UInt64(environment["MURMUR_CONTEXT_SEED"] ?? "") ?? 0))
        let typed = lines.compactMap { Self.typed($0, fixture: fixture, random: &random) }
        let settings = (environment["MURMUR_CONTEXT_SETTINGS"] ?? "").components(separatedBy: ";")
        var runs = settings.map { Run(setting: $0, fixture: fixture, predictor: predictor) }
        for sentence in typed {
            // The settings ask the language model mostly the same questions.
            let answers = Answers()
            for index in runs.indices { runs[index].type(sentence, answers: answers) }
        }
        for index in runs.indices {
            runs[index].report(list: environment["MURMUR_CONTEXT_LIST"] == "1")
            try Self.unknownOnPurpose(typist: &runs[index].typist, fixture: fixture)
        }
    }

    struct TypedWord {
        let intended: String
        let letters: String
        let taps: [WordTap]
        let mistake: Mistake
    }

    struct TypedSentence {
        let line: String
        let words: [TypedWord]
    }

    static func typed(_ line: String, fixture: TypingFixture, random: inout Random) -> TypedSentence? {
        let intended = line.lowercased().split(separator: " ").map(String.init)
            .filter { $0.allSatisfy { $0.isLetter || $0 == "'" } && fixture.model.id(of: $0) != nil }
        guard intended.count >= 3 else { return nil }
        let words = intended.map { word -> TypedWord in
            let (letters, mistake) = mistype(word, fixture: fixture, random: &random)
            let taps = letters.map { letter -> WordTap in
                let keycap = fixture.frame(letter).keycap
                return WordTap(
                    point: CGPoint(
                        x: keycap.midX + 6 * AutocorrectReplayTests.gaussian(&random),
                        y: keycap.midY + 7 * AutocorrectReplayTests.gaussian(&random)),
                    key: .character(String(letter)))
            }
            return TypedWord(
                intended: word, letters: String(letters), taps: mistake == .lostTaps ? [] : taps, mistake: mistake)
        }
        return TypedSentence(line: line, words: words)
    }

    /// The language model's answers within one sentence.
    final class Answers {
        var byText: [String: WordPrediction] = [:]
    }

    /// One setting (`@max` for a level, else `name=value,...`) and its tallies.
    struct Run {
        let setting: String
        var typist: Typist
        var tallies: [Mistake: Tally] = [:]
        var reasons: [String: Int] = [:]
        var milliseconds: [Double] = []
        var misses: [String] = []

        init(setting: String, fixture: TypingFixture, predictor: NextWordPredictor?) {
            self.setting = setting
            typist = Typist(fixture: fixture, predictor: predictor)
            if setting.hasPrefix("@"), let level = AutocorrectLevel(rawValue: String(setting.dropFirst())) {
                typist.corrector.setLevel(level)
            } else if !setting.isEmpty {
                var configuration = TapDecoder.Configuration.tuned
                var thresholds = AutocorrectPolicy.Thresholds.tuned
                AutocorrectReplayTests.apply(setting, to: &configuration, thresholds: &thresholds)
                typist.corrector = Autocorrector(
                    model: fixture.model, lettersFrames: fixture.frames, configuration: configuration)
                typist.corrector.thresholds = thresholds
            }
        }

        mutating func type(_ sentence: TypedSentence, answers: Answers) {
            typist.start()
            for word in sentence.words {
                typist.ask(answers)
                // The thread's own time, so that a busy machine does not count.
                let started = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                typist.type(word.letters, taps: word.taps)
                milliseconds.append(Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - started) / 1e6)
            }
            // A split fix makes two words of one, so the words are compared through the pieces the
            // typist kept, one per typed word.
            for (index, word) in sentence.words.enumerated() {
                let final = typist.pieces[index]
                var tally = tallies[word.mistake] ?? Tally()
                tally.words += 1
                if final.lowercased() == word.intended { tally.right += 1 }
                if final.lowercased() != word.letters { tally.changed += 1 }
                tallies[word.mistake] = tally
                if final.lowercased() != word.intended {
                    let reason = final == word.letters ? typist.reasons[index] : "wrong fix"
                    reasons[reason, default: 0] += 1
                    misses.append(
                        "\(word.mistake.rawValue): \(word.letters) -> \(final) (wanted \(word.intended); \(reason)) in \"\(sentence.line)\"")
                }
            }
        }

        func report(list: Bool) {
            print("CONTEXT setting [\(setting)]")
            for mistake in Mistake.allCases {
                guard let tally = tallies[mistake] else { continue }
                print(
                    "CONTEXT \(mistake.rawValue): \(tally.words) words, right \(tally.right) "
                        + String(format: "(%.2f%%)", 100 * Double(tally.right) / Double(tally.words))
                        + ", changed \(tally.changed)")
            }
            let wrong = tallies.filter { $0.key != .none }.values
            print("CONTEXT all mistakes: \(wrong.map(\.right).reduce(0, +)) of \(wrong.map(\.words).reduce(0, +)) corrected")
            print("CONTEXT words changed on the second look: \(typist.revisions)")
            print("CONTEXT misses by reason: \(reasons.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" })")
            let sorted = milliseconds.sorted()
            print(
                String(
                    format: "CONTEXT ms a word: p50 %.2f p99 %.2f max %.2f", sorted[sorted.count / 2],
                    sorted[sorted.count * 99 / 100], sorted.last!))
            if list { for miss in misses { print("MISS \(miss)") } }
        }
    }

    /// Names, slang and terms typed on purpose, letter for letter, that the word list may lack. Every
    /// one changed is a word the owner has to put back, once.
    static let onPurpose = """
        lmao lmaoo bruh sus rizz yeet tysm idk ngl tbh fr omw brb ikr kpop vercel supabase kubectl nginx xcode figma \
        notion linear openai anthropic chatgpt kelpie arjun rohan sneha aditi karthik meera \
        bangalore koramangala indiranagar swiggy zomato blinkit zepto paytm phonepe hmmm okayy yaay soooo pleaseee \
        haha hehe umm ooh gonna wanna gotta dunno kinda sorta lemme gimme cuz tho thru nvm abt pls thx
        """.split(whereSeparator: \.isWhitespace).map(String.init)

    static func unknownOnPurpose(typist: inout Typist, fixture: TypingFixture) throws {
        var changed: [String] = []
        for word in onPurpose where word != "\\" {
            typist.start()
            for (before, letters) in [("i", "i"), ("said", "said"), (word, word)] {
                typist.ask()
                typist.type(before, taps: fixture.taps(letters))
            }
            if typist.pieces[2] != word { changed.append("\(word)->\(typist.pieces[2])") }
        }
        print("CONTEXT typed on purpose: \(onPurpose.count) words, changed \(changed.count): \(changed.joined(separator: " "))")
    }

    /// One in four words goes wrong, and the class of mistake says how.
    static func mistype(_ word: String, fixture: TypingFixture, random: inout Random) -> ([Character], Mistake) {
        let letters = Array(word.filter { $0 != "'" })
        let roll = Double.random(in: 0..<1, using: &random)
        func edited(_ edits: Int) -> [Character] {
            var result = letters
            for _ in 0..<edits { result = edit(result, fixture: fixture, random: &random) }
            return result
        }
        var result = letters
        var mistake = Mistake.none
        if let other = mixedUp[word], roll < 0.3 {
            (result, mistake) = (Array(other.filter { $0 != "'" }), .realWord)
        } else if letters.count >= 6, roll < 0.2 {
            (result, mistake) = (edited(letters.count >= 9 ? 4 : 3), .jumbled)
        } else if letters.count >= 3, roll < 0.32 {
            (result, mistake) = (edited(1), .slip)
        } else if letters.count >= 3, roll < 0.38 {
            (result, mistake) = (edited(1), .lostTaps)
        }
        return result == letters || result.isEmpty ? (letters, .none) : (result, mistake)
    }

    static func edit(_ letters: [Character], fixture: TypingFixture, random: inout Random) -> [Character] {
        var letters = letters
        guard letters.count >= 2 else { return letters }
        let index = Int.random(in: 0..<letters.count, using: &random)
        switch Int.random(in: 0..<10, using: &random) {
        case 0..<4:
            letters.remove(at: index)
        case 4..<7:
            let here = fixture.frame(letters[index]).keycap
            let beside = fixture.frames.compactMap { frame -> Character? in
                guard let key = frame.kind.characterValue?.first, key.isLetter, key != letters[index],
                    hypot(frame.keycap.midX - here.midX, frame.keycap.midY - here.midY) < 62
                else { return nil }
                return key
            }
            letters[index] = beside.randomElement(using: &random) ?? letters[index]
        case 7..<9:
            let first = min(index, letters.count - 2)
            letters.swapAt(first, first + 1)
        default:
            letters.insert(letters[index], at: index)
        }
        return letters
    }

    /// Finishes words the way the keyboard does.
    struct Typist {
        let predictor: NextWordPredictor?
        var corrector: Autocorrector
        /// What stands in the field for each typed word, and why a kept word was kept.
        var pieces: [String] = []
        var reasons: [String] = []
        var last: FinishedWord?
        var predictions: [String: WordPrediction] = [:]
        var revisions = 0

        init(fixture: TypingFixture, predictor: NextWordPredictor?) {
            self.predictor = predictor
            corrector = Autocorrector(model: fixture.model, lettersFrames: fixture.frames)
        }

        mutating func start() { (pieces, reasons, last) = ([], [], nil) }

        /// The language model's answers, which on the phone arrive while the word is typed.
        mutating func ask(_ answers: Answers = Answers()) {
            predictions = [:]
            guard let predictor else { return }
            for text in [pieces.map { $0 + " " }.joined()] + (last?.questions ?? []) {
                let answer = answers.byText[text] ?? (try? predictor.predict(before: text))
                answers.byText[text] = answer
                predictions[text] = answer
            }
        }

        mutating func type(_ word: String, taps: [WordTap]) {
            var tracker = WordTapTracker()
            for tap in taps { tracker.append(letter: tap.key.characterValue!, at: tap.point) }
            var boundary = pieces.map { $0 + " " }.joined()
            if let last, let revision = corrector.revise(
                last, textBefore: boundary + word, tracker: tracker, field: .standard, predictions: predictions)
            {
                pieces[pieces.count - 1] = revision.new
                reasons[reasons.count - 1] = "revised"
                boundary = revision.boundary
                revisions += 1
            }
            let evaluation = corrector.evaluate(
                textBefore: boundary + word, tracker: tracker, field: .standard, prediction: predictions[boundary])
            pieces.append(evaluation?.replacement?.text ?? word)
            if case .keep(let reason)? = evaluation?.decision { reasons.append("\(reason)") } else { reasons.append("-") }
            last = evaluation.flatMap { corrector.finished($0, text: pieces.last!) }
        }
    }
}
