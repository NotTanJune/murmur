import CoreGraphics
import Foundation
import Testing

@testable import MurmurTyping

@Suite struct PersonalModelTests {
    static let model = try! TypingModel.bundled()

    private func written(_ lines: [(String, Int)]) -> PersonalModel {
        var personal = PersonalModel()
        for (text, day) in lines { personal.fold(text, on: day) }
        return personal
    }

    @Test("A count halves in 45 days") func fades() {
        var personal = PersonalModel()
        personal.learn("figma", on: 100, weight: 8)
        #expect(abs((personal.words["figma"]?.faded(to: 145) ?? 0) - 4) < 0.001)
        personal.learn("figma", on: 145)
        #expect(abs((personal.words["figma"]?.count ?? 0) - 5) < 0.001)
    }

    @Test("An unknown word becomes a word after several uses on two days, not after one busy one")
    func becomesKnown() {
        var personal = PersonalModel()
        for _ in 0..<10 { personal.learn("zorvex", on: 1) }
        #expect(!personal.isKnown("zorvex", on: 1))
        let becameKnown = personal.learn("zorvex", on: 2)
        #expect(becameKnown, "the second day makes it a word")
        #expect(personal.isKnown("Zorvex", on: 2))
        #expect(personal.ownWords(on: 2) { _ in false } == ["zorvex"])
    }

    @Test("A slip or two never becomes a word") func slips() {
        var personal = PersonalModel()
        personal.learn("hsve", on: 1)
        personal.learn("hsve", on: 9)
        personal.learn("hsve", on: 30)
        #expect(!personal.isKnown("hsve", on: 30))
    }

    @Test("A word put back by hand counts at once") func keptAtOnce() {
        var personal = PersonalModel()
        personal.keep("boba", on: 5)
        #expect(personal.isKnown("boba", on: 5))
        #expect(personal.isKnown("boba", on: 100))
        #expect(!personal.isKnown("boba", on: 500), "a word kept by mistake goes in the end")
        for day in 6...30 { personal.learn("zorvex", on: day) }
        #expect(personal.ownWords(on: 100, limit: 1) { _ in false } == ["boba"], "it comes before the counted ones")
    }

    @Test("Only words are stored: no digits, addresses or long strings")
    func onlyWords() {
        let personal = written([("mail me@site.com my code is hunter2 at 5pm https://x.y/zed okay", 1)])
        #expect(Set(personal.words.keys) == ["mail", "my", "code", "is", "at", "okay"])
        #expect(personal.followers["is"] == nil, "nothing is linked across the thing left out")
        #expect(!PersonalModel.isLearnable(String(repeating: "a", count: 25)))
    }

    @Test("The last word and the two before it, in the same sentence", arguments: [
        ("see you at the", "the", ["you", "at"]),
        ("done. see you", "you", ["see"]),
        ("hello", "hello", []),
        ("don’t", "don’t", []),
    ])
    func lastWord(text: String, word: String, previous: [String]) throws {
        let found = try #require(PersonalModel.lastWord(of: text))
        #expect(found.word == word)
        #expect(found.previous == previous)
    }

    @Test("Text that does not end in a word gives none", arguments: ["", "call at 5pm", "pizza 🍕", "a@b.com", "hello!", "see you ", "(yes)"])
    func noLastWord(text: String) { #expect(PersonalModel.lastWord(of: text) == nil) }

    @Test("What follows is read from two words first, then one") func follows() {
        let personal = written([("talk to you later", 1), ("talk to you later", 2), ("nice to you all", 2), ("thank you so much", 3)])
        #expect(personal.next(after: ["to", "you"], on: 3).first?.word == "later")
        #expect(personal.next(after: ["to", "you"], on: 3).first?.depth == 2)
        #expect(personal.next(after: ["never", "seen"], on: 3).isEmpty)
    }

    @Test("Spelling: a capital inside stays, a sentence start does not") func spelling() {
        let personal = written([("Hello from NUS and my iPhone", 1), ("hello again", 2)])
        #expect(personal.spelling(of: "nus") == "NUS")
        #expect(personal.spelling(of: "iphone") == "iPhone")
        #expect(personal.spelling(of: "hello") == "hello")
        let loud = written([("yaar later", 1), ("yaar later", 2), ("YAAR LATER", 3)])
        #expect(loud.spelling(of: "yaar") == "yaar", "all capitals once is a raised voice")
    }

    @Test("A use that was not meant is taken back") func unlearns() {
        var personal = PersonalModel()
        personal.learn("comming", on: 3)
        personal.unlearn("comming", on: 3)
        #expect(personal.isEmpty)
        for day in 1...5 { personal.learn("zorvex", on: day) }
        let count = personal.words["zorvex"]?.count ?? 0
        personal.unlearn("zorvex", on: 5)
        #expect(abs((personal.words["zorvex"]?.count ?? 0) - (count - 1)) < 0.001)
        // What it followed goes with it.
        personal.learn("you", after: ["where", "did"], on: 5)
        let pairs = personal.pairCount
        personal.learn("of", after: ["did", "you"], on: 5)
        personal.unlearn("of", after: ["did", "you"], on: 5)
        #expect(personal.pairCount == pairs && personal.followers["you"] == nil && personal.followers["did you"] == nil)
        personal.learn("too", after: ["think"], on: 5)
        personal.learn("too", after: ["think"], on: 5)
        personal.unlearn("too", after: ["think"], on: 5)
        #expect(abs((personal.followers["think"]?["too"]?.count ?? 0) - 1) < 0.001)
    }

    @Test("A year of writing stays small") func bounded() throws {
        var personal = PersonalModel()
        var state: UInt64 = 7
        func word() -> String {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let unit = Double(state >> 33) / Double(1 << 31)
            return Self.model.word(min(Int(exp(unit * log(12000))), Self.model.wordCount - 1))
        }
        var last = ["the", "of"]
        for index in 0..<60_000 {
            let next = word()
            personal.learn(next, after: last, on: index / 500)
            last = [last[1], next]
        }
        #expect(personal.pairCount == personal.followers.values.reduce(0) { $0 + $1.count })
        #expect(personal.pairCount <= PersonalModel.pairLimit)
        #expect(personal.followers.values.allSatisfy { $0.count <= PersonalModel.followerLimit })
        #expect(try JSONEncoder().encode(personal).count < 1_500_000)
    }

    @Test("A file from another build is read") func tolerantFile() throws {
        let old = Data(#"{"words":{"figma":{"c":4,"d":5,"n":2}},"foldedThrough":1}"#.utf8)
        #expect(try JSONDecoder().decode(PersonalModel.self, from: old).isKnown("figma", on: 5))
    }

    @Test("The tables stay inside their limits and keep what was put back") func limits() {
        var personal = PersonalModel()
        personal.keep("boba", on: 380)
        func name(_ index: Int) -> String {
            String(String(index).map { Character(UnicodeScalar(UInt8(97 + ($0.wholeNumberValue ?? 0)))) }) + "x"
        }
        for index in 0..<(PersonalModel.wordLimit + 200) { personal.learn(name(index), after: [name(index + 1)], on: 400) }
        #expect(personal.wordCount <= PersonalModel.wordLimit)
        #expect(personal.isKnown("boba", on: 400))
    }

    @Test("It survives being saved") func roundTrip() throws {
        var personal = written([("talk to you later at NUS", 1)])
        personal.keep("boba", on: 2)
        let back = try JSONDecoder().decode(PersonalModel.self, from: JSONEncoder().encode(personal))
        #expect(back == personal)
    }

    @Test("Never a password, an address, a search or a field without autocorrection") func policy() {
        func field(_ kind: FieldKeyboardKind, secure: Bool = false, corrects: Bool = true) -> FieldTraits {
            FieldTraits(autocorrectionAllowed: corrects, isSecure: secure, keyboardKind: kind)
        }
        #expect(TypingLearningPolicy.allows(field(.default)))
        #expect(!TypingLearningPolicy.allows(field(.default, secure: true)))
        #expect(!TypingLearningPolicy.allows(field(.default, corrects: false)))
        #expect(!TypingLearningPolicy.allows(FieldTraits(returnKeyTitle: "search")))
        #expect(!TypingLearningPolicy.allows(FieldTraits(namesItsContent: true)))
        #expect(TypingLearningPolicy.allows(FieldTraits(returnKeyTitle: "send")))
        for kind in [FieldKeyboardKind.url, .email, .number, .phone, .webSearch] { #expect(!TypingLearningPolicy.allows(field(kind))) }
    }

    // MARK: - In the strip

    private func strip(_ text: String, _ personal: PersonalModel, day: Int = 5) -> [String] {
        SuggestionEngine.personalising(
            SuggestionEngine.suggestions(before: text, model: Self.model), before: text, personal: personal, day: day,
            isInList: { Self.model.id(of: $0) != nil }
        ).map(\.text)
    }

    @Test("A phrase the owner repeats takes the centre") func phrase() {
        let personal = written([("lets build the keyboard", 3), ("please build the keyboard", 4)])
        let cells = strip("now build the ", personal)
        #expect(cells.count == 3)
        #expect(cells[1] == "keyboard")
        #expect(Set(cells).count == 3, "no word twice: \(cells)")
    }

    @Test("A pair just written is not offered again") func noLoop() {
        let personal = written([("build the keyboard", 3), ("build the keyboard", 4)])
        #expect(!strip("build the keyboard and build the ", personal).contains("keyboard"))
    }

    @Test("Explicit words are never offered as a next word") func neverVolunteered() {
        let personal = written([("what the fuck", 3), ("what the fuck", 4), ("what the fuck", 5)])
        #expect(!strip("what the ", personal).contains("fuck"))
    }

    @Test("A word of the owner's own completes") func completes() {
        var personal = PersonalModel()
        personal.keep("zorvex", on: 4)
        #expect(strip("zor", personal).contains("zorvex"))
        #expect(strip("Zor", personal).contains("Zorvex"))
    }

    @Test("A slip typed twice is not offered") func slipNotOffered() {
        let personal = written([("when are you comming", 5), ("when are you comming", 5)])
        #expect(!strip("when are you ", personal).contains("comming"))
        #expect(!strip("when are you c", personal).contains("comming"))
    }

    @Test("Nothing learned changes nothing") func empty() {
        for text in ["", "see you ", "th", "wait."] {
            #expect(strip(text, PersonalModel()) == SuggestionEngine.suggestions(before: text, model: Self.model).map(\.text))
        }
    }

    // MARK: - In autocorrect

    private func corrector(_ personal: PersonalModel, day: Int = 5) -> Autocorrector {
        let metrics = KeyboardMetrics(width: 393, isLandscape: false)
        var corrector = Autocorrector(
            model: Self.model, lettersFrames: metrics.frames(for: KeyboardLayout.rows(for: .letters, showsGlobe: false)))
        var lexicon = UserLexicon(keptWords: personal.ownWords(on: day) { Self.model.id(of: $0) != nil })
        lexicon.familiar = personal.familiarity(on: day) { word in
            Self.model.id(of: word).map { pow(10, Double(Self.model.unigram($0))) }
        }
        corrector.lexicon = lexicon
        return corrector
    }

    private static func prediction(_ words: [String: Float], for boundary: String) -> WordPrediction {
        var scores: [Int: Float] = [:]
        for (word, probability) in words { scores[model.id(of: word)!] = probability }
        return WordPrediction(boundary: boundary, scores: scores)
    }

    private func result(_ text: String, _ corrector: Autocorrector) -> String? {
        corrector.evaluate(textBefore: text, tracker: WordTapTracker(), field: FieldTraits())?.replacement?.text
    }

    @Test("A learned word is left alone and pulls its near misses") func learnedWord() {
        var personal = PersonalModel()
        for day in 1...5 { personal.learn("kelpify", on: day) }
        let learned = corrector(personal)
        #expect(result("open kelpify", learned) == nil)
        #expect(result("open kelpufy", learned) == "kelpify", "a key beside the letter")
        #expect(result("open keplify", learned) == "kelpify", "two letters swapped")
        #expect(result("open kelpfy", learned) == "kelpify", "a letter left out")
    }

    @Test("Writing a word often does not protect it where another is meant, or break a plain fix")
    func familiarIsNotProtected() {
        var personal = PersonalModel()
        for day in 1...5 { for _ in 0..<20 { personal.learn("their", on: day); personal.learn("figma", on: day) } }
        let learned = corrector(personal)
        #expect(!learned.lexicon.isProtected("their"))
        #expect(learned.lexicon.familiar.values.allSatisfy { $0 <= PersonalModel.mostFamiliar })
        #expect(learned.lexicon.familiar["their"] == nil)
        // The sentence still decides between words written for one another.
        let prediction = Self.prediction(["there": 0.2, "their": 0.00005], for: "we went over ")
        let plain = corrector(PersonalModel())
        for corrector in [plain, learned] {
            #expect(
                corrector.evaluate(
                    textBefore: "we went over their", tracker: WordTapTracker(), field: FieldTraits(),
                    prediction: prediction)?.replacement?.text == "there")
        }
        for (typed, meant) in [("teh", "the"), ("becuase", "because"), ("recieve", "receive")] {
            #expect(result("i " + typed, learned) == meant)
        }
    }

    // MARK: - The starting counts

    /// Writes the counts the owner's build starts from: words and counts of the Mac's dictations.
    /// `MURMUR_SEED_FROM` is the history file, `MURMUR_SEED_OUT` the file to write.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MURMUR_SEED_OUT"] != nil)) func writeSeed() throws {
        let environment = ProcessInfo.processInfo.environment
        let texts = try Self.dictations(at: #require(environment["MURMUR_SEED_FROM"]))
        var personal = PersonalModel()
        for entry in texts { personal.fold(entry.text, on: PersonalModel.day(of: entry.date)) }
        let data = try JSONEncoder().encode(personal)
        try data.write(to: URL(fileURLWithPath: #require(environment["MURMUR_SEED_OUT"])))
        let day = PersonalModel.day(of: Date())
        print("seed: \(texts.count) dictations, \(personal.wordCount) words, \(data.count) bytes, own words:",
            personal.ownWords(on: day) { Self.model.id(of: $0) != nil }.joined(separator: " "))
    }

    /// What learning is worth: taught the older four fifths of the dictations, how often the next
    /// word of the newest fifth is among the three offered, and how often the centre one, with and
    /// without it. With `MURMUR_LEARN_LM` (the `TypingLM` folder) the language model answers first,
    /// as on the phone.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MURMUR_LEARN_EVAL"] != nil)) func heldOut() throws {
        let environment = ProcessInfo.processInfo.environment
        let texts = try Self.dictations(at: #require(environment["MURMUR_LEARN_EVAL"]))
        let cut = texts.count * 4 / 5
        var personal = PersonalModel()
        for entry in texts[..<cut] { personal.fold(entry.text, on: PersonalModel.day(of: entry.date)) }
        let predictor = try environment["MURMUR_LEARN_LM"].map {
            try NextWordPredictor(files: #require(.init(folder: URL(fileURLWithPath: $0))), words: Self.model)
        }
        var total = 0
        var centre = (plain: 0, learned: 0)
        var three = (plain: 0, learned: 0)
        for entry in texts[cut...] {
            let day = PersonalModel.day(of: entry.date)
            for sentence in PersonalModel.sentences(of: entry.text) where sentence.count > 1 {
                for index in 1..<sentence.count {
                    let before = sentence[..<index].joined(separator: " ") + " "
                    let meant = UserLexicon.fold(sentence[index])
                    let plain = SuggestionEngine.suggestions(
                        before: before, model: Self.model, prediction: try predictor?.predict(before: before))
                    let learned = SuggestionEngine.personalising(
                        plain, before: before, personal: personal, day: day, isInList: { Self.model.id(of: $0) != nil })
                    total += 1
                    if plain.count > 1, UserLexicon.fold(plain[1].text) == meant { centre.plain += 1 }
                    if learned.count > 1, UserLexicon.fold(learned[1].text) == meant { centre.learned += 1 }
                    if plain.contains(where: { UserLexicon.fold($0.text) == meant }) { three.plain += 1 }
                    if learned.contains(where: { UserLexicon.fold($0.text) == meant }) { three.learned += 1 }
                }
            }
        }
        func share(_ count: Int) -> String { String(format: "%.1f%%", 100 * Double(count) / Double(max(total, 1))) }
        print("learning: \(cut) dictations taught, \(total) next words of \(texts.count - cut) newer ones;",
            "centre \(share(centre.plain)) -> \(share(centre.learned)), any of three \(share(three.plain)) -> \(share(three.learned))")
        #expect(three.learned >= three.plain)
    }

    /// The history file's dictations outside comparisons, oldest first.
    private static func dictations(at path: String) throws -> [(text: String, date: Date)] {
        let source = try String(contentsOfFile: path, encoding: .utf8)
        var runs: [String: [String: Any]] = [:]
        for line in source.split(separator: "\n") {
            guard let run = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                let id = run["id"] as? String, run["group"] == nil
            else { continue }
            runs[id] = run
        }
        var texts: [(text: String, date: Date)] = []
        let parser = ISO8601DateFormatter()
        for run in runs.values {
            guard let text = (run["label"] ?? run["text"]) as? String, let stamp = run["date"] as? String,
                let date = parser.date(from: stamp)
            else { continue }
            texts.append((text, date))
        }
        return texts.sorted { $0.date < $1.date }
    }
}
