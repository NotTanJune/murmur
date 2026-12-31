// Exact sequences of keys, swipes and changes of field, each with what the field must read afterwards.
// Every one was a fault once (`MODE=scenario TEST=<name>`; `run.py` runs them all).
import Foundation
@testable import MurmurKit
@testable import MurmurTyping
import UIKit

@MainActor final class Scenarios {
    let t: Typist
    var tried = 0, failed = 0, revised = 0
    var h: Host { t.host }
    let end = ProcessInfo.processInfo.systemUptime + number("SECONDS", 35)
    var hasTime: Bool { ProcessInfo.processInfo.systemUptime < end }
    /// A swipe, the one after it that changes it, and the text before both.
    let pairs = [
        ("pit", "it", "please "), ("of", "you", "where did you "), ("too", "the", "i think "), ("our", "it", "this is "),
        ("on", "the", "i think "),
    ]

    init(_ typist: Typist) { t = typist }

    func expect(_ holds: Bool, _ message: @autoclosure () -> String) {
        tried += 1
        if !holds { failed += 1; print("BAD \(message())") }
    }
    /// Short words with one key wrong, typed whole through the keyboard: the owner's I hit as a J, and words
    /// that look like slips and are not. The odd ones follow a space of the field's own, as after a pause.
    func short() async {
        for (typed, meant) in [
            ("i am jn the car ", "i am in the car "), ("i think jt is fine ", "i think it is fine "),
            ("let me know jf you can ", "let me know if you can "), ("what js the plan ", "what is the plan "),
            ("he js here and jt works ", "he is here and it works "), ("do you want yo go ", "do you want to go "),
            ("i hope je is ok ", "i hope he is ok "), ("yo what are you doing ", "yo what are you doing "),
            ("so hit me up ", "so hit me up "), ("is it on tv ", "is it on tv "),
            ("tum ko pata hai kya ", "tum ko pata hai kya "), ("ye kya ho raha hai ", "ye kya ho raha hai "),
        ] {
            await fresh(); await type(typed); await sleep(0.3 + lag)
            expect(h.text == meant, "typed '\(typed)' got '\(h.text)'")
        }
    }
    /// Words of two keys side by side, swiped: the finger lands and lifts up to a fifth of a key off.
    func neighbours() async {
        func stroke(_ word: String, slip: Bool = false) async {
            t.touch += 1; let id = t.touch, from = t.centre(word.first!), to = t.centre(word.last!)
            func off() -> CGFloat { slip ? 0 : .random(in: -7...7, using: &t.random) }
            let a = CGPoint(x: from.x + off(), y: from.y + off()), b = CGPoint(x: to.x + off() - (slip ? 4 : 0), y: to.y + off())
            t.typing.handle(.began(id: id, point: a, time: t.uptime))
            for i in 1...8 {
                await sleep(0.012); let s = CGFloat(i) / 8
                t.typing.handle(.moved(id: id, point: CGPoint(x: a.x + (b.x - a.x) * s, y: a.y + (b.y - a.y) * s), time: t.uptime))
            }
            await sleep(0.012); t.typing.handle(.ended(id: id, point: b, time: t.uptime)); await sleep(0.3 + lag)
        }
        for (lead, word) in [
            ("", "we"), ("where are ", "we"), ("i think ", "we"), ("when can ", "we"), ("yes ", "we"), ("same ", "as"),
            ("as soon ", "as"), ("not as good ", "as"), ("it works ", "as"),
        ] {
            for _ in 0..<3 {
                await fresh(lead); await stroke(word)
                expect(h.text.lowercased() == lead + word, "swiped '\(lead)<\(word)>' got '\(h.text)'")
            }
        }
        // In a word the same stroke is a slip onto the next key.
        for (typed, word) in [("th", "we"), ("w", "as")] {
            await fresh(); await type(typed); await stroke(word, slip: true)
            expect(h.text.lowercased() == typed + String(word.last!), "slid after '\(typed)' got '\(h.text)'")
        }
        // After a swipe the next word starts without a space of its own.
        await fresh("i think "); await stroke("we"); await type("n")
        expect(h.text.lowercased() == "i think we n", "typed on after a swipe: '\(h.text)'")
    }
    func fresh(_ text: String = "", returnKey: UIReturnKeyType = .default) async {
        t.typing.keyboardDisappeared()
        (h.after, h.selection, h.rewrites) = ("", "", [])
        h.open(text, returnKey: returnKey)
        t.typing.keyboardAppeared(); t.typing.keyboardDidAppear()
        await sleep(0.4 + lag)
    }
    func type(_ text: String) async { for c in text { await t.tap(t.centre(c)) } }
    func mark(_ mark: String) { t.typing.apply([.insert(mark, tap: nil)]) }
    var learner: TypingLearner { .shared }
    func count(_ word: String) -> Double { learner.model.words[word]?.faded(to: learner.today) ?? 0 }
    func follows(_ word: String, _ context: String) -> Double {
        learner.model.followers[context]?[word]?.faded(to: learner.today) ?? 0
    }
    /// Two swipes, the second of which may change the first. Returns the text after each.
    func twoSwipes(_ a: String, _ b: String, after lead: String, gap: Double) async -> (String, String) {
        await fresh(lead)
        t.gap = 0.25; _ = await t.swipe(a); await sleep(0.2)
        let one = h.text
        t.gap = gap; _ = await t.swipe(b)
        if !h.text.hasPrefix(one + " ") { revised += 1 }
        return (one, h.text)
    }

    /// A letter typed straight after a swipe that changed the word before it starts a new word.
    func joined() async {
        while hasTime { for (a, b, lead) in pairs {
            let (one, two) = await twoSwipes(a, b, after: lead, gap: 0.08)
            await t.tap(t.centre("n"))
            expect(h.text.hasSuffix(" n"), "'\(one)' -> '\(two)' -> '\(h.text)'")
        } }
    }

    /// The same after a word chosen in the strip or put back, where a mark also takes the space.
    func chosen() async {
        // An undone correction is refused from then on, so each round needs another slip.
        for (slip, meant) in [("teh", "the"), ("freind", "friend"), ("waht", "what"), ("jsut", "just"), ("thier", "their")] {
            await fresh("i will "); await type("tomo"); await sleep(0.3)
            guard let word = t.typing.suggestions.first(where: { $0.kind != .typed && $0.kind != .emoji }) else { continue }
            t.typing.choose(word); await sleep(0.04); mark(","); await sleep(0.04)
            expect(h.text == "i will \(word.text),", "chose \(word.text), then a comma: '\(h.text)'")
            await fresh("i saw "); await type(slip + " "); t.delete(); await sleep(0.5)
            expect(h.text == "i saw " + meant && t.typing.undoChip == slip, "no undo of \(slip) at '\(h.text)'")
            t.typing.chooseUndo(); await sleep(0.04)
            await type(" becuase ")
            expect(h.text == "i saw \(slip) because ", "undo, then a slip: '\(h.text)'")
            await fresh("see you "); _ = await t.swipe("there"); let swiped = h.text
            guard let other = t.typing.suggestions.last, !swiped.hasSuffix(other.text) else { continue }
            t.typing.choose(other); await sleep(0.04); await type("n")
            expect(h.text == "see you \(other.text) n", "another reading, then a letter: '\(h.text)'")
        }
    }

    /// Another field is another field, also when both are empty.
    func field() async {
        for round in 0..<4 {
            let query = ["blorptag", "zimquob", "frandel", "quostip"][round]
            await fresh(returnKey: .search); await type(query); await sleep(0.5)
            h.open(""); await sleep(0.6)
            expect(count(query) == 0, "a search was learned")
            await fresh(); await type("hel"); await sleep(0.5); let before = count("hel")
            h.open(""); await sleep(0.6)
            // An app that never says which field it is cannot be told from one that sent its message.
            if identity != "missing" { expect(count("hel") == before, "half a word was learned") }
            await fresh(); await type("teh "); await sleep(0.5)
            h.open(""); await sleep(0.5)
            if identity != "missing" { expect(t.typing.history.entries.isEmpty, "the undo of another field") }
            await type("teh "); await sleep(0.4)
            expect(h.text == "the ", "a slip in the new field: '\(h.text)'")
        }
    }

    /// The counts after a change of the word before say what stands in the field.
    func learned() async {
        while hasTime { for (a, b, lead) in pairs {
            await fresh(lead); t.gap = 0.25; _ = await t.swipe(a)
            let one = String(h.text.dropFirst(lead.count)).lowercased(), last = String(lead.split(separator: " ").last!)
            let word = UserLexicon.fold(one), were = (count(word), follows(word, last))
            await t.tap(t.centre(" ")); await sleep(0.1); _ = await t.swipe(b); await sleep(0.1)
            guard !h.text.hasPrefix(lead + one + " "), !h.text.lowercased().split(separator: " ").contains(one[...]) else { continue }
            revised += 1
            expect(abs(count(word) - were.0) < 0.05 && abs(follows(word, last) - were.1) < 0.05,
                "'\(lead)\(one)' -> '\(h.text)': \(word) \(were) -> \((count(word), follows(word, last)))")
        } }
    }

    /// A dictated word changed by hand teaches the voice side; other changes teach it nothing.
    func dictated() async {
        func dictate(_ text: String, cursorAfter head: String, typing word: String, deleting: Int, end: String = " ") async {
            await fresh()
            h.insertText(text); t.typing.noteDictationInserted(text); await sleep(0.5)
            // The finger puts the cursor behind the wrong word.
            h.after = String(text.dropFirst(head.count)); h.text = head; h.edit(); await sleep(0.5)
            for _ in 0..<deleting { t.delete(); await sleep(0.05) }
            await type(word + end); await sleep(0.3)
        }
        /// The app's own Send button.
        func send() async { h.after = ""; h.clear(); await sleep(0.8 + lag) }
        let start = learner.model
        await dictate("open the blorpy app now", cursorAfter: "open the blorpy", typing: "ie", deleting: 1)
        expect(learner.model.heard["blorpy"] == nil, "counted before the owner was done: \(learner.model.heard)")
        await send()
        expect(learner.model.heard["blorpy"]?.count == 1, "mid sentence: \(learner.model.heard)")
        expect(t.typing.putRight("Blorpy is up") == "Blorpie is up", "put right: \(t.typing.putRight("Blorpy is up"))")
        await dictate("tell me about zimquob", cursorAfter: "tell me about zimquob", typing: "p", deleting: 1, end: "")
        expect(learner.model.heard["zimquob"] == nil, "a half typed word was taken")
        t.typing.keyboardDisappeared()
        expect(learner.model.heard["zimquob"]?.keys.first == "zimquop", "at the close: \(learner.model.heard)")
        let before = learner.model.heard
        await dictate("send the big report", cursorAfter: "send the big", typing: "small", deleting: 3)
        await dictate("send the report", cursorAfter: "send the report", typing: " today", deleting: 0)
        expect(learner.model.heard == before, "a change of mind was taken: \(learner.model.heard)")
        await fresh("call blorpo now"); for _ in 0..<5 { t.delete(); await sleep(0.05) }
        await type("later "); await sleep(0.3)
        expect(learner.model.heard == before, "typed text was taken: \(learner.model.heard)")
        // Only what the field reads in the end counts.
        await dictate("call zimquob now", cursorAfter: "call zimquob", typing: "zamkob and zimquob", deleting: 7)
        await send()
        await dictate("tell me about blorpington", cursorAfter: "tell me about blorpington", typing: "", deleting: 5, end: "")
        t.typing.keyboardDisappeared()
        expect(learner.model.heard == before, "half an edit was taken: \(learner.model.heard)")
        // A message that was sent has nothing to do with the next.
        await fresh()
        h.insertText("deploy blorpex today"); t.typing.noteDictationInserted("deploy blorpex today"); await sleep(0.6 + lag)
        await send(); await type("deploy blorpaz today "); await sleep(0.5); await send()
        expect(learner.model.heard == before, "the next message was taken for an edit: \(learner.model.heard)")
        let long = "please tell them that we will be there at some point later on today"
        h.insertText(long); t.typing.noteDictationInserted(long); await sleep(0.6 + lag); await send()
        h.insertText("open the glimpy app now"); t.typing.noteDictationInserted("open the glimpy app now"); await sleep(0.6 + lag)
        (h.after, h.text) = (" app now", "open the glimpy"); h.edit(); await sleep(0.5)
        t.delete(); await sleep(0.05); await type("ie"); await sleep(0.8 + lag); await send()
        expect(learner.model.heard["glimpy"]?.keys.first == "glimpie", "after a long message: \(learner.model.heard)")
        // "bhai I" runs together. Both are words, so it takes two changes.
        let mixed = "dinner with bhaiya always takes long"
        for times in 1...2 {
            await dictate(mixed, cursorAfter: "dinner with bhaiya", typing: "", deleting: 2, end: "")
            // The way from the delete key to Send.
            await sleep(0.1 + lag); await send()
            let next = t.typing.putRight(mixed)
            expect(next == (times == 1 ? mixed : "dinner with bhai always takes long"), "bhaiya, change \(times): '\(next)' \(learner.model.heard)")
        }
        // A word the voice model gets wrong every day does not become the owner's.
        for _ in 0..<5 { t.typing.noteDictationInserted("quostip is here") }
        expect(count("quostip") == 0 && count("here") > (start.words["here"]?.count ?? 0), "dictated words: \(count("quostip"))")
        for (word, right) in [("Yeh code", "Yeh code"), ("open the app", "open the app")] { expect(t.typing.putRight(word) == right, word) }
    }

    /// The app tidies its text far back while its reports are late: no letter but the word's own may go.
    func rewritten() async {
        while hasTime { for (a, b, lead) in pairs {
            await fresh("ok -- when we go back to the house tomorrow " + lead)
            t.gap = 0; _ = await t.swipe(a)
            h.rewrites = [("--", "\u{2014}")]; h.edit(); h.rewrites = []
            await t.tap(t.centre(" ")); await sleep(lag + 0.06); await t.tap(t.centre("i"))
            let before = h.text; t.step = 0.0008; _ = await t.swipe(b); t.step = 0.012
            let words = before.split(separator: " ").dropLast(2).joined(separator: " ")
            expect(h.text.hasPrefix(words + " ") && h.text.contains(" i "), "'\(before)' -> '\(h.text)'")
            await sleep(0.3)
        } }
    }

    /// Words drawn out on purpose stay; a key that landed once too often does not.
    func drawnOut() async {
        for word in "hmmm sooo nooo yesss ohhh heyyy byeee yayyy aaa mmm shhh gooo loool wowww cuteee pleaseee loveee hiii yeahhh niceee stoppp".split(separator: " ") {
            await fresh("this is "); await type(word + " ")
            expect(h.text == "this is \(word) ", "\(word) -> '\(h.text)'")
        }
        for (typed, meant) in [("weeek", "week"), ("helllo", "hello"), ("schoool", "school")] {
            await fresh("this is "); await type(typed + " ")
            expect(h.text == "this is \(meant) ", "\(typed) -> '\(h.text)'")
        }
    }

    /// Anything in any order: an edit may touch the last two words and nothing else, and words stay apart.
    func anything() async {
        var r = Random(seed: UInt64(number("SEED", 1)) &* 991)
        let words = "the their there put pot it is in on for you we were where are our out to too of off if and an me my by this that they them then than with will well what want need have had has been be see so some no not now know good great home time today work week"
            .split(separator: " ").map(String.init)
        while hasTime {
            await fresh()
            var trail: [String] = []
            for _ in 0..<25 {
                let before = h.text, word = words.randomElement(using: &r)!
                let count = before.split(whereSeparator: \.isWhitespace).count
                func head(_ n: Int) -> Int {
                    var s = Substring(before)
                    for _ in 0..<n {
                        while s.last?.isWhitespace == true { s.removeLast() }
                        while s.last?.isWhitespace == false { s.removeLast() }
                    }
                    return s.count
                }
                t.step = [0.003, 0.006, 0.012].randomElement(using: &r)!
                t.gap = [0.01, 0.06, 0.2, 0.35].randomElement(using: &r)!
                var name = "", keep = head(2), least = count, apart = true
                switch Int.random(in: 0..<100, using: &r) {
                case 0..<45:
                    // A very short one ("see") may be a slide onto the next key and type only that.
                    let typed = await t.swipe(word) && h.text.count > before.count + 2
                    name = typed ? "swipe(\(word))" : "short(\(word))"
                    if !before.isEmpty, !h.text.hasPrefix(before.trimmingCharacters(in: .whitespaces)) { revised += 1 }
                case 45..<65:
                    var letters = Array(word)
                    if letters.count > 2, Bool.random(using: &r) { letters.swapAt(0, 1) }
                    name = "type(\(String(letters)))"; keep = before.count
                    await type(String(letters))
                    if trail.last?.hasPrefix("swipe") == true, before.last?.isLetter == true { apart = h.text.dropFirst(before.count).first == " " }
                case 65..<82: name = "space"; await t.tap(t.centre(" "))
                case 82..<90:
                    name = "delete"; keep = max(before.count - 1, 0); least = max(count - 1, 0)
                    t.delete(); await sleep(t.gap); apart = h.text.count == keep
                case 90..<94: let m = [",", ".", "?", ")"].randomElement(using: &r)!; name = "mark(\(m))"; mark(m); await sleep(t.gap)
                case 94..<97:
                    name = "choose"; keep = head(1)
                    if t.typing.suggestions.count > 1 { t.typing.choose(t.typing.suggestions[1]); await sleep(t.gap) }
                default: name = "undo"; keep = head(1); least = count - 1; if t.typing.undoChip != nil { t.typing.chooseUndo() }; await sleep(t.gap)
                }
                let now = h.text
                trail.append("\(name) '\(now.suffix(12))'")
                expect(apart && now.hasPrefix(before.prefix(keep)) && now.split(whereSeparator: \.isWhitespace).count >= least,
                    "\(name): '\(before)' -> '\(now)' after \(trail.suffix(5))")
            }
        }
    }

    /// The contacts' names arrive half way through a swipe: the word is the one it is with the names there
    /// from the start, not one read with the words of before.
    func names() async {
        for (i, name) in ["Kushagra", "Ishita", "Zubair", "Shubham", "Aarav", "Kritika"].enumerated() {
            var typed: [String] = []
            for early in [true, false] {
                let bring = { self.t.typing.setSystemLexicon([(name, name)]) }
                await fresh("call "); t.typing.setSystemLexicon([]); await sleep(0.3)
                if early { bring() } else { t.midway = bring }
                t.random = Random(seed: UInt64(i + 1)); _ = await t.swipe(name.lowercased()); t.midway = nil
                typed.append(h.text)
            }
            expect(typed[0] == typed[1], "\(name): '\(typed[0])' with the name there, '\(typed[1])' when it came midway")
        }
    }

    func run(_ name: String) async {
        switch name {
        case "names": await names()
        case "joined": await joined()
        case "chosen": await chosen()
        case "field": await field()
        case "learned": await learned()
        case "dictated": await dictated()
        case "rewritten": await rewritten()
        case "drawnout": await drawnOut()
        case "short": await short()
        case "neighbours": await neighbours()
        default: await anything()
        }
        print("SCENARIO \(name): \(tried) checks, \(failed) failed, \(revised) words changed by the next")
    }
}
