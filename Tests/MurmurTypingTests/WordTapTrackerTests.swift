import CoreGraphics
import Foundation
import Testing

@testable import MurmurTyping

/// What the keyboard believes stands before the cursor, against a host that reports late, shows part
/// of its text, or changes it.
@Suite("Word tap tracker")
struct WordTapTrackerTests {
    private func tracker(after start: String, typing word: String) -> WordTapTracker {
        var tracker = WordTapTracker()
        tracker.settle(on: start)
        for letter in word { tracker.append(letter: String(letter), at: .zero) }
        return tracker
    }

    @Test("A report that is a few keys behind is not a change of text")
    func lateHost() {
        let typed = tracker(after: "i saw ", typing: "teh")
        for late in ["i saw teh", "i saw te", "i saw t", "i saw "] {
            #expect(typed.caughtUp(late) == "i saw teh", "\(late)")
        }
        #expect(typed.caughtUp("i saw it") == nil)
        #expect(typed.caughtUp("hello world") == nil)
        #expect(typed.caughtUp("") == nil)
        #expect(tracker(after: "a ", typing: "t").caughtUp("data") == nil)
    }

    @Test("A host may show only the last line or sentence")
    func partialHost() {
        #expect(tracker(after: "hi\n", typing: "teh").caughtUp("te") == "hi\nteh")
        #expect(tracker(after: "it is done. ", typing: "teh").caughtUp("teh") == "it is done. teh")
        #expect(tracker(after: "done. ", typing: "teh").caughtUp("so it is done. te") == "done. teh")
        // The same letters at the end of another word are another word.
        #expect(tracker(after: "", typing: "ay").caughtUp("away") == nil)
    }

    @Test("Deleting back into a finished word and typing its end again", arguments: [0, 1, 2, 3])
    func retypedEnd(behind: Int) {
        var tracker = tracker(after: "i went ", typing: "away")
        tracker.settle(on: "i went away ")
        var reports = ["i went away "]
        for _ in 0..<3 {
            tracker.dropLast(1)
            reports.append(String(reports.last!.dropLast()))
        }
        for letter in ["a", "y"] {
            tracker.append(letter: letter, at: .zero)
            reports.append(reports.last! + letter)
        }
        #expect(tracker.letters == "away" && tracker.lead == "aw" && tracker.wordStart == "i went ")
        #expect(tracker.isTouched)
        #expect(tracker.caughtUp(reports[reports.count - 1 - behind]) == "i went away")
    }

    @Test("Only a word typed or edited by hand is touched")
    func touched() {
        var tracker = WordTapTracker()
        tracker.settle(on: "some boba ")
        #expect(!tracker.isTouched)
        tracker.dropLast(1)
        #expect(tracker.letters == "boba" && !tracker.isTouched)
        var mark = tracker
        mark.insert("!")
        mark.dropLast(1)
        #expect(mark.letters == "boba" && !mark.isTouched)
        tracker.dropLast(1)
        #expect(tracker.letters == "bob" && tracker.isTouched)
        tracker.settle(on: "some boba")
        tracker.append(letter: "s", at: .zero)
        #expect(tracker.letters == "bobas" && tracker.isTouched)
        // An emoji or a dictated word is not the owner's typing.
        tracker.insert("🍕", touched: false)
        #expect(!tracker.isTouched)
    }

    @Test("Digits, marks and apostrophes keep the text known")
    func otherKeys() {
        var tracker = tracker(after: "the ", typing: "a")
        tracker.insert("4")
        tracker.append(letter: "t", at: .zero)
        #expect(tracker.text == "the a4t" && tracker.letters == "t")
        tracker.settle(on: "she'", touched: true)
        tracker.append(letter: "s", at: .zero)
        #expect(tracker.letters == "she's")
        #expect(tracker.taps(matching: "s") != nil && tracker.taps(matching: "she's") == nil)
    }

    @Test("Once the host has had time, it is right")
    func resync() {
        var tracker = tracker(after: "i saw ", typing: "teh")
        tracker.resync(with: "i saw teh")
        #expect(tracker.taps.count == 3)
        // The host capitalised the word: still the owner's typing.
        tracker.resync(with: "i saw Teh")
        #expect(tracker.letters == "Teh" && tracker.isTouched)
        // The cursor was put after another word.
        tracker.resync(with: "look at the figma")
        #expect(tracker.letters == "figma" && !tracker.isTouched && tracker.isEmpty)
        var unknown = WordTapTracker()
        unknown.append(letter: "t", at: .zero)
        unknown.append(letter: "e", at: .zero)
        #expect(unknown.caughtUp("a te") == "a te" && unknown.caughtUp("a t") == nil)
        unknown.resync(with: "a te")
        #expect(unknown.wordStart == "a " && unknown.taps.count == 2 && unknown.isTouched)
    }

    @Test("Deleting more than is known forgets everything")
    func deletePastStart() {
        var tracker = tracker(after: "a ", typing: "b")
        tracker.dropLast(9)
        #expect(tracker.text == nil && tracker.isEmpty)
        for _ in 0..<40 { tracker.append(letter: "a", at: .zero) }
        #expect(tracker.taps.count == WordTapTracker.capacity)
    }
}

/// The controller's typing path on a host that reports `lag` edits late: letters, deletes and spaces,
/// with every correction applied by deleting and typing, as `TypingController.finishWord` does it.
@Suite("Typing into a late host")
struct LateHostTests {
    private struct Field {
        let fixture: TypingFixture
        let corrector: Autocorrector
        let lag: Int
        var text = ""
        var reports = [""]
        var tracker = WordTapTracker()

        init(fixture: TypingFixture, lag: Int) {
            self.fixture = fixture
            self.lag = lag
            corrector = Autocorrector(model: fixture.model, lettersFrames: fixture.frames)
            tracker.settle(on: "")
        }

        private func centre(of key: Character) -> CGPoint {
            let keycap = fixture.frame(key).keycap
            return CGPoint(x: keycap.midX, y: keycap.midY)
        }

        var report: String { reports[max(reports.count - 1 - lag, 0)] }

        mutating func edit(_ change: (inout String) -> Void) {
            change(&text)
            reports.append(text)
        }

        mutating func type(_ keys: String) {
            for key in keys {
                switch key {
                case "<":
                    tracker.dropLast(1)
                    edit { _ = $0.popLast() }
                case " ": space()
                default:
                    tracker.append(letter: String(key), at: centre(of: key))
                    edit { $0.append(key) }
                }
            }
        }

        private mutating func space() {
            var before = tracker.caughtUp(report)
            if before == nil { tracker.reset() }
            if let known = before, tracker.isTouched,
                let evaluation = corrector.evaluate(textBefore: known, tracker: tracker, field: .standard),
                let fix = evaluation.replacement
            {
                let word = evaluation.word.text
                for _ in word { edit { _ = $0.popLast() } }
                edit { $0 += fix.text }
                before = known.dropLast(word.count) + fix.text
                tracker.settle(on: before!)
            }
            edit { $0 += " " }
            tracker.settle(on: (before ?? report) + " ")
        }
    }

    @Test("Deleting into a word and typing it again never damages the text", arguments: [0, 1, 2, 3])
    func deleteAndRetype(lag: Int) throws {
        let fixture = try TypingFixture()
        var wrong: [String] = []
        let url = try #require(Bundle.module.url(forResource: "replay-sentences", withExtension: "txt"))
        for sentence in try String(contentsOf: url, encoding: .utf8).split(separator: "\n").prefix(60) {
            let words = sentence.lowercased().split(separator: " ").map(String.init)
                .filter { $0.allSatisfy { $0.isLetter && $0.isASCII } }
            for count in 1...3 {
                var field = Field(fixture: fixture, lag: lag)
                var reference = Field(fixture: fixture, lag: 0)
                for word in words {
                    field.type(word + " ")
                    reference.type(word + " ")
                    // What stands there now, the end of it taken out and typed again.
                    let end = String(reference.text.dropLast().suffix(count))
                    guard end.count == count, end.allSatisfy(\.isLetter) else { continue }
                    field.type(String(repeating: "<", count: count + 1) + end + " ")
                }
                if field.text != reference.text { wrong.append("\(reference.text) -> \(field.text)") }
            }
        }
        #expect(wrong.isEmpty, "\(wrong.count): \(wrong.prefix(5))")
    }

    @Test("A report of a correction half made is late, not a change by the app")
    func halfMade() {
        var tracker = WordTapTracker()
        tracker.settle(on: "i think too the")
        var reports = ["i think too the"]
        for _ in 0..<7 {
            tracker.dropLast(1)
            reports.append(tracker.text ?? "nil")
        }
        #expect(reports.last == "i think ")
        tracker.settle(on: "i think definitely the")
        for report in reports { #expect(tracker.caughtUp(report) == "i think definitely the", "\(report)") }
        #expect(tracker.caughtUp("i thank ") == nil)
    }

    @Test("A late report of a text the app changed further back is brought up to date")
    func changedFurtherBack() {
        var tracker = WordTapTracker()
        tracker.settle(on: "ok -- when we go back to the house please pit ")
        tracker.append(letter: "i", at: .zero)
        #expect(tracker.caughtUp("ok \u{2014} when we go back to the house please pit ") == "ok \u{2014} when we go back to the house please pit i")
        tracker.settle(on: "ok -- when we go back to the house please put it")
        for late in ["pit ", "pit i", "put it"] {
            #expect(tracker.caughtUp("ok \u{2014} when we go back to the house please " + late) == "ok \u{2014} when we go back to the house please put it", "\(late)")
        }
        // The cursor is somewhere else, or the end is another text's.
        #expect(tracker.caughtUp("ok \u{2014} when we go back") == nil)
        #expect(tracker.caughtUp("see you at the house") == nil)
    }

    @Test("Slips are corrected however late the host is", arguments: [0, 1, 2, 3])
    func slips(lag: Int) throws {
        let fixture = try TypingFixture()
        var field = Field(fixture: fixture, lag: lag)
        field.type("i saw teh dog becuase it was definately there ")
        #expect(field.text == "i saw the dog because it was definitely there ")
    }
}
