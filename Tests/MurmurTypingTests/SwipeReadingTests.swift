import CoreGraphics
import Foundation
import Testing

@testable import MurmurTyping

/// A swiped word read in its sentence, and changed by the word that follows it.
@Suite("Swipe reading")
struct SwipeReadingTests {
    private struct Setup {
        let fixture: SwipeFixture
        let corrector: Autocorrector

        init() throws {
            fixture = try SwipeFixture()
            corrector = Autocorrector(model: fixture.model, lettersFrames: fixture.frames)
        }

        func prediction(_ boundary: String, _ words: [String: Float]) throws -> WordPrediction {
            var scores: [Int: Float] = [:]
            for (word, probability) in words { scores[try #require(fixture.model.id(of: word), "\(word)")] = probability }
            return WordPrediction(boundary: boundary, scores: scores)
        }

        func read(_ letters: String, previous: String? = nil) -> [SwipeDecoder.Candidate] {
            fixture.decode(fixture.path(through: letters), previous: previous, limit: Autocorrector.swipeReadingLimit)
        }

        func finished(_ candidates: [SwipeDecoder.Candidate], boundary: String) -> FinishedWord? {
            corrector.finished(swipe: candidates.map { ($0.text, $0) }, boundary: boundary)
        }
    }

    @Test("The sentence orders readings of one path")
    func ranked() throws {
        let setup = try Setup()
        // "pit", "pot" and "put" run over neighbouring keys.
        let readings = setup.read("pot")
        #expect(readings.map(\.text).contains("put") && readings.map(\.text).contains("pot"))
        let boundary = "where did you "
        let put = try setup.prediction(boundary, ["put": 0.2, "pot": 0.00001])
        #expect(setup.corrector.rankSwipe(readings, boundary: boundary, prediction: put).first?.text == "put")
        let pot = try setup.prediction(boundary, ["put": 0.00001, "pot": 0.2])
        #expect(setup.corrector.rankSwipe(readings, boundary: boundary, prediction: pot).first?.text == "pot")
    }

    @Test("Without an answer for this very place the decoder's order stands")
    func unranked() throws {
        let setup = try Setup()
        let readings = setup.read("pot")
        #expect(setup.corrector.rankSwipe(readings, boundary: "a ", prediction: nil) == readings)
        let other = try setup.prediction("the ", ["put": 0.9])
        #expect(setup.corrector.rankSwipe(readings, boundary: "a ", prediction: other) == readings)
    }

    @Test("The next swipe changes a swiped word that does not fit, and only then")
    func revised() throws {
        let setup = try Setup()
        let boundary = "please "
        let first = setup.corrector.rankSwipe(
            setup.read("pot"), boundary: boundary, prediction: try setup.prediction(boundary, ["pot": 0.02, "put": 0.01]))
        #expect(first.first?.text == "pot")
        let last = try #require(setup.finished(first, boundary: boundary))
        #expect(last.questions.contains("please put "))
        let next = setup.read("it")
        let fits = [
            "please pot ": try setup.prediction("please pot ", ["it": 0.0001]),
            "please put ": try setup.prediction("please put ", ["it": 0.4]),
        ]
        let revision = setup.corrector.revise(last, boundary: "please pot ", swipe: next, predictions: fits)
        #expect(revision?.old == "pot" && revision?.new == "put" && revision?.boundary == "please put ")
        let same = [
            "please pot ": try setup.prediction("please pot ", ["it": 0.2]),
            "please put ": try setup.prediction("please put ", ["it": 0.2]),
        ]
        #expect(setup.corrector.revise(last, boundary: "please pot ", swipe: next, predictions: same) == nil)
        // The field no longer holds the word.
        #expect(setup.corrector.revise(last, boundary: "please pan ", swipe: next, predictions: fits) == nil)
    }

    @Test("A typed word changes the swiped word before it")
    func revisedByTyping() throws {
        let setup = try Setup()
        let boundary = "please "
        let last = try #require(
            setup.finished(
                setup.corrector.rankSwipe(
                    setup.read("pot"), boundary: boundary,
                    prediction: try setup.prediction(boundary, ["pot": 0.02, "put": 0.01])), boundary: boundary))
        var tracker = WordTapTracker()
        for tap in setup.fixture.typing.taps("it") { tracker.append(letter: tap.key.characterValue!, at: tap.point) }
        let answers = [
            "please pot ": try setup.prediction("please pot ", ["it": 0.0001]),
            "please put ": try setup.prediction("please put ", ["it": 0.4]),
        ]
        let revision = setup.corrector.revise(
            last, textBefore: "please pot it", tracker: tracker, field: .standard, predictions: answers)
        #expect(revision?.new == "put")
    }

    @Test("A refused change and words the strip never offers are not readings; off means off")
    func refused() throws {
        var setup = try Setup().corrector
        let fixture = try Setup()
        let readings = fixture.read("pot").map { ($0.text, $0) }
        setup.recordUndo(UndoOffer(original: readings[0].0, replacement: readings[1].0, terminator: ""))
        let kept = try #require(setup.finished(swipe: readings, boundary: "a "))
        #expect(!kept.readings.contains { $0.text == readings[1].0 })
        #expect(!kept.readings.contains { SuggestionEngine.neverVolunteered.contains($0.text) })
        setup.setLevel(.off)
        #expect(setup.finished(swipe: readings, boundary: "a ") == nil)
    }

    @Test("A web editor's no-break spaces are spaces")
    func plainSpaces() {
        #expect(TextRules.plainSpaces("i\u{A0}saw teh\u{A0}") == "i saw teh ")
        #expect(TextRules.plainSpaces("i saw\u{202F}it") == "i saw it")
        #expect(TextRules.plainSpaces("कल मिलते हैं 👍🏽 ") == "कल मिलते हैं 👍🏽 ")
    }

    @Test("The word being typed survives a change further back and a field that says who it is late")
    func trackerKeepsTheWord() {
        var tracker = WordTapTracker()
        tracker.settle(on: "hello -- i saw ")
        for letter in "teh" { tracker.append(letter: String(letter), at: .zero) }
        // The host turned the dashes into one.
        #expect(tracker.caughtUp("hello \u{2014} i saw teh") == "hello \u{2014} i saw teh")
        #expect(tracker.caughtUp("hello \u{2014} i saw te") == nil)
        tracker.forgetText()
        #expect(tracker.typed == "teh" && tracker.isTouched)
        #expect(tracker.caughtUp("i saw teh") == "i saw teh")
        #expect(tracker.caughtUp("another field") == nil)
    }
}
