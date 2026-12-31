import Foundation
import Testing

@testable import MurmurTyping

struct HeardWordsTests {
    private typealias Change = DictationEdits.Change
    private let list: [String: Double] = [
        "open": 1e-4, "the": 5e-2, "app": 1e-4, "cloud": 1.6e-5, "code": 1e-4, "yarn": 3e-6, "is": 1e-2, "broken": 3e-5, "bark": 5e-6, "and": 2e-2,
        "cube": 6e-6, "control": 2e-4, "tell": 1e-4, "me": 1e-3,
    ]
    private func share(_ word: String) -> Double? { list[word] }

    @Test("A word put in the place of one that sounds like it is a mishearing")
    func changes() {
        #expect(DictationEdits.changes(from: "open the kelpy app now", to: "open the Kelpie app now") == [Change(heard: "kelpy", meant: "Kelpie")])
        #expect(DictationEdits.changes(from: "run cube control on it", to: "run kubectl on it") == [Change(heard: "cube control", meant: "kubectl")])
        #expect(DictationEdits.changes(from: "Kelpy is broken", to: "Kelpie is broken")?.first?.meant == "Kelpie")
        #expect(DictationEdits.changes(from: "tell me about kelpy", to: "tell me about Kelpie")?.first?.heard == "kelpy")
    }

    @Test("Other changes teach nothing", arguments: [
        ("send the big report today", "send the large report today"),  // another word
        ("send the report today", "send the report today please"),  // more text
        ("send the report today", "hi there send the report today"),
        ("send the report today", "send report today"),  // a word less
        ("send the report today", "Send The report today"),  // only capitals
        ("send the report today", "what are you doing"),  // another message
        ("call me at five", "call me at 5"), ("", "hello"), ("hello", ""),
        ("call Zimquob now", "call zamkob and zimquob now"),  // a word more, typed before it
        ("tell me about blorpington", "tell me about blorpi"),  // half deleted
        ("Zanthropic is up ok", "anthropic is up ok then"), ("Zanthropic is up ok", "thropic is up ok then"),  // cut by the host
        ("call Rohit now", "call rahul now"), ("ask Priya about it", "ask Pooja about it"),  // another name
        ("send the invoice today", "send the invite today"), ("get a burger now", "get a burrito now"),
        ("main dikhaunga kal", "main dikhaungi kal"), ("use GPT4 now", "use GPT5 now"),
    ])
    func nothing(_ dictated: String, _ now: String) { #expect(DictationEdits.changes(from: dictated, to: now)?.isEmpty ?? true) }

    @Test("A word heard longer than it was said is a mishearing inside the text, not at its end")
    func shorter() {
        // "bhai I" runs together.
        #expect(DictationEdits.changes(from: "dinner with bhaiya always takes long", to: "dinner with bhai always takes long") == [Change(heard: "bhaiya", meant: "bhai")])
        // At the end it can be a deletion under way, and another consonant is another word.
        #expect(DictationEdits.changes(from: "kya hua bhaiya", to: "kya hua bhai") == [])
        #expect(DictationEdits.changes(from: "send the meetings today", to: "send the meeting today") == [])
        #expect(DictationEdits.changes(from: "tell blorpington about it", to: "tell blorpi about it") == [])
        // Both are words, so it takes two, and putting it back takes the rule away.
        // The shares are the shipped list's.
        let hindi = ["bhai": 1.4e-3, "bhaiya": 6.9e-5, "yaar": 3e-4, "yar": 6e-5, "nahi": 4e-3]
        let share: (String) -> Double? = { hindi[$0] ?? list[$0] }
        let isHindi: (String) -> Bool = { hindi[$0] != nil }
        var model = PersonalModel()
        model.note(Change(heard: "bhaiya", meant: "bhai"), on: 1)
        #expect(model.putRight("with bhaiya always", on: 1, isHindi: isHindi, frequency: share) == "with bhaiya always")
        model.note(Change(heard: "bhaiya", meant: "bhai"), on: 1)
        #expect(model.putRight("with bhaiya always", on: 1, isHindi: isHindi, frequency: share) == "with bhai always")
        for change in DictationEdits.changes(from: "with bhai always", to: "with bhaiya always") ?? [] { model.note(change, on: 1) }
        #expect(model.putRight("with bhaiya always", on: 1, isHindi: isHindi, frequency: share) == "with bhaiya always")
        // Not in English, however often it was changed, and not a Hindi word that is as common.
        for day in 1...3 {
            model.note(Change(heard: "broken", meant: "brokn"), on: day)
            model.note(Change(heard: "nahi", meant: "nah"), on: day)
            model.note(Change(heard: "bhaiya", meant: "bhai"), on: day)
        }
        #expect(model.putRight("nahi broken bhaiya", on: 3, isHindi: isHindi, frequency: share) == "nahi broken bhai")
        #expect(model.putRight("with bhaiya", on: 3, frequency: share) == "with bhaiya")
    }

    @Test("Another text is told from one that was not changed")
    func another() {
        #expect(DictationEdits.changes(from: "send the report today", to: "what are you doing") == nil)
        #expect(DictationEdits.changes(from: "send the report today", to: "send the report today") == [])
    }

    @Test("What is said every day is not replaced, whatever was changed twice")
    func common() {
        var model = PersonalModel()
        for (heard, meant) in [("the app", "that"), ("tell me", "tommy"), ("and code", "encode")] {
            for day in 1...3 { model.note(Change(heard: heard, meant: meant), on: day) }
        }
        let text = "tell me the app and code"
        #expect(model.putRight(text, on: 3, frequency: share) == text)
        // No word, but another sound: it takes two.
        model.note(Change(heard: "zimquob", meant: "zimquop"), on: 3)
        #expect(model.putRight("zimquob", on: 3, frequency: share) == "zimquob")
        model.note(Change(heard: "zimquob", meant: "zimquop"), on: 3)
        #expect(model.putRight("zimquob", on: 3, frequency: share) == "zimquop")
    }

    @Test("Putting back what was replaced by one of the owner's words does not swap the two")
    func putBack() {
        var model = PersonalModel()
        model.keep("Kelpie", on: 1)
        #expect(model.putRight("open kelpi", on: 1, frequency: share) == "open kelpie")
        model.note(Change(heard: "kelpie", meant: "kelpi"), on: 1, isOwn: true)
        #expect(model.putRight("open kelpi and Kelpie", on: 1, frequency: share) == "open kelpi and Kelpie")
        #expect(model.heard.isEmpty)
        // A dictionary term is safe too, and a rule made before the word became the owner's.
        model.note(Change(heard: "vercel", meant: "Versel"), on: 1, isOwn: true)
        #expect(model.putRight("Vercel", on: 1, terms: ["Vercel"], frequency: share) == "Vercel")
        // They want it after all.
        for _ in 1...2 { model.note(Change(heard: "kelpi", meant: "Kelpie"), on: 1) }
        #expect(model.putRight("kelpi", on: 1, frequency: share) == "Kelpie")
    }

    @Test("Other endings, other numbers and contacts are not the owner's word", arguments: [
        ("samjhaunga", "samjhaungi"), ("bhejunga", "bhejungi"), ("GPT5", "GPT4"), ("Qwen2", "Qwen3"), ("iOS27", "iOS26"),
    ])
    func notAlike(_ said: String, _ own: String) {
        #expect(PersonalModel().putRight(said, on: 1, terms: [own], frequency: share) == said)
        #expect(PersonalModel().putRight("Shaun", on: 1, terms: ["Shaan"], names: ["shaun"], frequency: share) == "Shaun")
    }

    @Test("What is no word is put right after one change, a rare word after two, a common one never")
    func rules() {
        var model = PersonalModel()
        model.note(Change(heard: "kelpy", meant: "Kelpie"), on: 1)
        #expect(model.putRight("Open the kelpy app.", on: 2, frequency: share) == "Open the Kelpie app.")
        model.note(Change(heard: "yarn", meant: "yaar"), on: 1)
        #expect(model.putRight("yarn is broken", on: 1, frequency: share) == "yarn is broken")
        model.note(Change(heard: "yarn", meant: "yaar"), on: 2)
        #expect(model.putRight("Yarn is broken", on: 2, frequency: share) == "Yaar is broken")
        for day in 1...6 { model.note(Change(heard: "cloud", meant: "Claude"), on: day) }
        #expect(model.putRight("the cloud code", on: 6, frequency: share) == "the cloud code")
        for day in 1...2 { model.note(Change(heard: "cube control", meant: "kubectl"), on: day) }
        #expect(model.putRight("open cube control, and tell me", on: 2, frequency: share) == "open kubectl, and tell me")
        #expect(model.putRight("the cube, control", on: 2, frequency: share) == "the cube, control")
    }

    @Test("Changing it back takes the rule away, and rules fade")
    func undone() {
        var model = PersonalModel()
        model.note(Change(heard: "kelpy", meant: "Kelpie"), on: 1)
        #expect(model.putRight("kelpy", on: 400, frequency: share) == "kelpy")
        model.note(Change(heard: "kelpie", meant: "kelpy"), on: 2)
        #expect(model.putRight("kelpy", on: 2, frequency: share) == "kelpy")
        #expect(model.heard.isEmpty)
    }

    @Test("A word that is none and sounds like one of the owner's becomes it")
    func alike() {
        var model = PersonalModel()
        model.keep("yaar", on: 1)
        #expect(model.putRight("yar the app is broken", on: 1, frequency: share) == "yaar the app is broken")
        #expect(PersonalModel().putRight("open kelpi", on: 1, terms: ["Kelpie", "Pivot Studio"], frequency: share) == "open Kelpie")
        // A real word stays, and so does one that sounds like two of them.
        #expect(PersonalModel().putRight("bark", on: 1, terms: ["Barack"], frequency: share) == "bark")
        #expect(PersonalModel().putRight("kelpi", on: 1, terms: ["Kelpie", "Kelpy"], frequency: share) == "kelpi")
    }

    @Test("A dictated word the list lacks counts only once it was written by hand")
    func dictatedWords() {
        var model = PersonalModel()
        for day in 1...6 { model.fold("open kelpy", on: day, isInList: { list[$0] != nil }) }
        #expect(!model.isKnown("kelpy", on: 6))
        #expect(model.uses(of: "open", on: 6) > 5)
        model.learn("Kelpie", on: 6)
        for day in 7...10 { model.fold("open Kelpie", on: day, isInList: { list[$0] != nil }) }
        #expect(model.isKnown("kelpie", on: 10))
        // Counts of an older build do not say who wrote it.
        var old = PersonalModel()
        old.fold("open kelpy", on: 1)
        for day in 2...6 { old.fold("open kelpy", on: day, isInList: { list[$0] != nil }) }
        #expect(!old.isKnown("kelpy", on: 6))
        // A spelling Murmur chose is not the owner's habit.
        model.fold("tell me", on: 10, isSpelledForThem: { $0 == "tell" })
        #expect(model.uses(of: "tell", on: 10) == 0 && model.uses(of: "me", on: 10) == 1)
    }

    @Test("The rules are kept in the file, and an older file has none")
    func stored() throws {
        var model = PersonalModel()
        model.note(Change(heard: "kelpy", meant: "Kelpie"), on: 1)
        #expect(try JSONDecoder().decode(PersonalModel.self, from: JSONEncoder().encode(model)) == model)
        #expect(try JSONDecoder().decode(PersonalModel.self, from: Data("{}".utf8)).heard.isEmpty)
    }

    /// `MURMUR_HEARD_EVAL=1`: what the sound rule does to every saved transcript of this Mac, printed
    /// as counts and changed words.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MURMUR_HEARD_EVAL"] != nil))
    func evaluation() throws {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Murmur")
        struct Run: Decodable { var rawText: String?; var label: String? }
        let runs = try String(contentsOf: root.appendingPathComponent("runs.jsonl"), encoding: .utf8).split(separator: "\n")
            .compactMap { try? JSONDecoder().decode(Run.self, from: Data($0.utf8)) }
        let terms = try String(contentsOf: root.appendingPathComponent("dictionary.txt"), encoding: .utf8).split(separator: "\n")
            .filter { !$0.hasPrefix("#") }.map { ($0.components(separatedBy: "->").last ?? "").trimmingCharacters(in: .whitespaces) }
        let words = try TypingModel.bundled()
        var changed: [String: Int] = [:]
        for run in runs {
            guard let raw = run.rawText else { continue }
            let right = PersonalModel().putRight(raw, on: 1, terms: terms) { words.id(of: $0).map { pow(10, Double(words.unigram($0))) } }
            let (old, new) = (raw.split(separator: " "), right.split(separator: " "))
            for (a, b) in zip(old, new) where a != b { changed["\(a) > \(b)", default: 0] += 1 }
        }
        print("heard eval:", runs.count, "runs,", terms.count, "terms,", changed.sorted { $0.value > $1.value }.map { "\($0.key) x\($0.value)" })
    }
}
