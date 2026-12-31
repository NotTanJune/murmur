import CoreGraphics
import Foundation
import os
import Testing

@testable import MurmurTyping

/// Corrections that need the sentence, the word after, or the whole word list, and the ways a word
/// used to be passed over in silence.
@Suite struct SentenceCorrectionTests {
    private func corrector(_ fixture: TypingFixture) -> Autocorrector {
        Autocorrector(model: fixture.model, lettersFrames: fixture.frames)
    }

    private func tracker(_ fixture: TypingFixture, _ word: String) -> WordTapTracker {
        var tracker = WordTapTracker()
        for tap in fixture.taps(word) { tracker.append(letter: tap.key.characterValue!, at: tap.point) }
        return tracker
    }

    /// A stand-in for the language model's answer.
    private func prediction(_ fixture: TypingFixture, _ boundary: String, _ words: [String: Float]) throws -> WordPrediction {
        var scores: [Int: Float] = [:]
        for (word, probability) in words { scores[try #require(fixture.model.id(of: word), "\(word)")] = probability }
        return WordPrediction(boundary: boundary, scores: scores)
    }

    private func fix(
        _ fixture: TypingFixture, _ word: String, after boundary: String = "i saw ", taps: Bool = true
    ) -> String? {
        corrector(fixture).evaluate(
            textBefore: boundary + word, tracker: taps ? tracker(fixture, word) : WordTapTracker(), field: .standard)?
            .replacement?.text
    }

    // MARK: - Jumbled words

    @Test("Long and jumbled words are found, with their taps and without")
    func jumbled() throws {
        let fixture = try TypingFixture()
        for (typed, meant) in [
            ("definately", "definitely"), ("tommorow", "tomorrow"), ("becuasse", "because"), ("restuarnt", "restaurant"),
            ("probalbly", "probably"), ("diffrnet", "different"), ("embarassing", "embarrassing"), ("beleive", "believe"),
            ("acommodation", "accommodation"), ("intresting", "interesting"),
        ] {
            #expect(fix(fixture, typed) == meant, "\(typed)")
            #expect(fix(fixture, typed, taps: false) == meant, "\(typed) without taps")
        }
    }

    @Test("Chat words, drawn out words and keyboard noise stay as typed")
    func deliberate() throws {
        let fixture = try TypingFixture()
        for word in ["lmao", "tysm", "soooo", "gonna", "hmmm", "idk"] { #expect(fix(fixture, word) == nil, "\(word)") }
    }

    @Test("A short word one key off gives way to the word its sentence asks for, and only then")
    func shortSlips() throws {
        let fixture = try TypingFixture()
        func fix(_ typed: String, after boundary: String, expecting words: [String: Float]) throws -> String? {
            corrector(fixture).evaluate(
                textBefore: boundary + typed, tracker: tracker(fixture, typed), field: .standard,
                prediction: try prediction(fixture, boundary, words))?.replacement?.text
        }
        // An I typed as a J, in no word list.
        for (typed, meant) in [("jn", "in"), ("jt", "it"), ("jf", "if"), ("js", "is")] {
            #expect(try fix(typed, after: "i know ", expecting: ["in": 0.1, "it": 0.1, "if": 0.1, "is": 0.1]) == meant, "\(typed)")
        }
        // Entries of the word list that are seldom meant.
        #expect(try fix("st", after: "we met ", expecting: ["at": 0.15, "st": 0.00001]) == "at")
        // A chat word stays, unless a neighbour of it is what comes next.
        #expect(try fix("yo", after: "my brother is coming ", expecting: ["to": 0.3, "you": 0.0001]) == "to")
        #expect(try fix("yo", after: "hey ", expecting: ["you": 0.1, "to": 0.001]) == nil)
        // A real word does not lose a letter it was typed with.
        #expect(try fix("hit", after: "so ", expecting: ["it": 0.05, "hit": 0.0005]) == nil)
        // And a short word that fits stays.
        #expect(try fix("he", after: "i think ", expecting: ["we": 0.1, "he": 0.05]) == nil)
    }

    @Test("A letter once too often is a slip, a word drawn out is not")
    func tripled() throws {
        let fixture = try TypingFixture()
        for (typed, meant) in [("weeek", "week"), ("helllo", "hello"), ("schoool", "school")] {
            #expect(fix(fixture, typed) == meant, "\(typed)")
        }
        #expect(fix(fixture, "neeed") != nil)
        for word in ["yesss", "neeeed", "pleaseee", "looool", "sooo", "shhh", "byeee", "gooo", "aaa"] { #expect(fix(fixture, word) == nil, "\(word)") }
    }

    @Test("A bare contraction gets its apostrophe and never loses its last letter")
    func bareContractions() throws {
        let fixture = try TypingFixture()
        for (typed, meant) in [("shes", "she's"), ("hes", "he's"), ("whats", "what's"), ("thats", "that's"), ("theyre", "they're")] {
            #expect(fix(fixture, typed) == meant, "\(typed)")
        }
    }

    // MARK: - The sentence

    @Test("The sentence tells a real word from the one that was meant")
    func realWord() throws {
        let fixture = try TypingFixture()
        let boundary = "i went to "
        let their = try prediction(fixture, boundary, ["their": 0.2, "there": 0.0001])
        func result(_ prediction: WordPrediction?) -> String? {
            // A new one each time: the same text always has the same answer, and readings are kept.
            corrector(fixture).evaluate(
                textBefore: boundary + "there", tracker: tracker(fixture, "there"), field: .standard, prediction: prediction)?
                .replacement?.text
        }
        #expect(result(their) == "their")
        #expect(result(nil) == nil)
        // An answer for another text says nothing.
        #expect(result(try prediction(fixture, "she went to ", ["their": 0.2, "there": 0.0001])) == nil)
        // A likely enough word is left alone.
        #expect(result(try prediction(fixture, boundary, ["their": 0.2, "there": 0.1])) == nil)
    }

    @Test("The word after may change the last word, and only that one")
    func secondLook() throws {
        let fixture = try TypingFixture()
        let corrector = corrector(fixture)
        let start = "we were "
        let first = try #require(
            corrector.evaluate(
                textBefore: start + "their", tracker: tracker(fixture, "their"), field: .standard,
                prediction: try prediction(fixture, start, ["their": 0.05, "there": 0.05])))
        #expect(first.replacement == nil)
        let last = try #require(corrector.finished(first, text: "their"))
        #expect(last.questions.contains(start + "there "))

        let answers = [
            start + "their ": try prediction(fixture, start + "their ", ["yesterday": 0.00001, "house": 0.1]),
            start + "there ": try prediction(fixture, start + "there ", ["yesterday": 0.2, "house": 0.0001]),
        ]
        func revise(_ word: String, _ answers: [String: WordPrediction], before: String? = nil) -> Revision? {
            corrector.revise(
                last, textBefore: (before ?? start + "their ") + word, tracker: tracker(fixture, word), field: .standard,
                predictions: answers)
        }
        let revision = try #require(revise("yesterday", answers))
        #expect(revision.old == "their" && revision.new == "there")
        #expect(revision.boundary == start + "there ")
        #expect(revise("house", answers) == nil)
        // No answers yet, or a cursor that has moved on: nothing changes.
        #expect(revise("yesterday", [:]) == nil)
        #expect(revise("yesterday", answers, before: start + "their old ") == nil)
    }

    // MARK: - Taking a correction back

    @Test("A word typed again where it was corrected is kept")
    func retyped() {
        var history = CorrectionHistory()
        history.record(original: "kelpi", replacement: "kelp", textBeforeWord: "open ")
        // The same slip at the same place of the next message is a slip.
        #expect(history.retyped("kelpi", textBeforeWord: "open ") == nil)
        history.noteDeletion(textBefore: "open kelp now")
        #expect(history.reopened == nil)
        history.noteDeletion(textBefore: "open kelp ")
        #expect(history.untouchable == ["kelpi"])
        #expect(history.retyped("kelpi", textBeforeWord: "open ")?.replacement == "kelp")
        #expect(history.retyped("kelpi", textBeforeWord: "close ") == nil)
        #expect(!history.isKept("Kelpi"))
        history.keep("kelpi")
        #expect(history.isKept("Kelpi"))
        #expect(history.entries.isEmpty)
        history.clear()
        #expect(!history.isKept("kelpi"))
    }

    @Test("The space uses the strip's reading, and new words from the owner throw it away")
    func memo() throws {
        let fixture = try TypingFixture()
        var corrector = corrector(fixture)
        let strip = corrector
        let taps = tracker(fixture, "kelpiee")
        func read(_ corrector: Autocorrector) -> TapDecoder.Decoding? {
            corrector.evaluate(textBefore: "open kelpiee", tracker: taps, field: .standard)?.decoding
        }
        let first = try #require(read(strip))
        #expect(read(corrector)?.candidates == first.candidates)
        corrector.lexicon = UserLexicon(dictionaryTerms: ["Kelpie"])
        #expect(read(corrector)?.top?.text == "Kelpie")
    }

    @Test("A decoding under way in the background is waited for, not made again")
    func memoIsShared() {
        let memo = DecodeMemo()
        let made = OSAllocatedUnfairLock(initialState: 0)
        let taps = [WordTap(point: CGPoint(x: 1, y: 1), key: .character("a"))]
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            let decoding = memo.decoding(of: taps, in: WordContext(previous: 3)) {
                made.withLock { $0 += 1 }
                Thread.sleep(forTimeInterval: 0.02)
                return TapDecoder.Decoding(typed: "a", typedID: 7, candidates: [])
            }
            #expect(decoding.typedID == 7)
        }
        #expect(made.withLock { $0 } == 1)
    }

    @Test("What the background works out ahead is what the space then decides")
    func wordEndAhead() throws {
        let fixture = try TypingFixture()
        let ahead = corrector(fixture), alone = corrector(fixture)
        let taps = tracker(fixture, "tommorow")
        func end(_ corrector: Autocorrector) -> Autocorrector.Evaluation? {
            corrector.wordEnd(
                textBefore: "see you tommorow", last: nil, tracker: taps, field: .standard, predictions: [:]).result
        }
        let first = try #require(end(ahead))
        let again = try #require(end(ahead))
        let direct = try #require(
            alone.evaluate(textBefore: "see you tommorow", tracker: taps, field: .standard))
        #expect(first.replacement?.text == "tomorrow")
        #expect(again.decision == first.decision)
        #expect(direct.decision == first.decision)
    }
}
