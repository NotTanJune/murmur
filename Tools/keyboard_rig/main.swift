// Runs the iPhone keyboard's real `TypingController` on this Mac (Mac Catalyst, no simulator) with the
// shipped models, against a text field that behaves like another app's: its reports come late, in part,
// with odd spaces or without saying which field it is. `run.py` starts many at once; see its header.
import Foundation
import MurmurDesign
@testable import MurmurKit
@testable import MurmurTyping
import UIKit

typealias Random = AutocorrectReplayTests.SplitMix64
let sentencesFile = ProcessInfo.processInfo.environment["SENTENCES"]!
let env = ProcessInfo.processInfo.environment
func number(_ k: String, _ d: Double) -> Double { Double(env[k] ?? "") ?? d }
let lag = number("LAG", 0.05), jitter = number("JITTER", 0.03), pace = number("PACE", 0.12)
let view = env["VIEW"] ?? "full", identity = env["IDENTITY"] ?? "stable", mode = env["MODE"] ?? "type"
let count = Int(number("COUNT", 40)), skip = Int(number("SKIP", 0)), verbose = env["VERBOSE"] == "1"

/// A field in another process: edits reach it at once, its reports come back late.
@MainActor final class Host: NSObject, UITextDocumentProxy {
    var text = "" ; var log: [(TimeInterval, String)] = [(0, "")]
    var changed: () -> Void = {}
    var random = Random(seed: 5)
    var id = UUID()
    var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    var reported: String { let t = now; return log.last { $0.0 <= t }?.1 ?? "" }
    func edit() {
        for (from, to) in rewrites { text = text.replacingOccurrences(of: from, with: to) }
        let delay = lag + Double.random(in: 0...max(jitter, 1e-6), using: &random)
        let at = max(now + delay, log.last!.0)
        log.append((at, text)); if log.count > 200 { log.removeFirst(100) }
        DispatchQueue.main.asyncAfter(deadline: .now() + (at - now) + 0.0005) {
            if identity == "changing" { self.id = UUID() }
            self.changed()
        }
    }
    /// Another field gets the focus.
    func open(_ s: String, returnKey: UIReturnKeyType = .default) {
        (text, log, id, returnKeyType) = (s, [(0, s)], UUID(), returnKey)
        changed()
    }
    /// What the app makes of its own text at the next edit.
    var rewrites: [(String, String)] = []
    var after = "", selection = ""
    var returnKeyType: UIReturnKeyType = .default
    func clear() { text = ""; edit() }
    var documentContextBeforeInput: String? {
        let r = reported
        switch view {
        case "sentence": // from the last sentence end
            if let e = r.dropLast(2).lastIndex(where: { ".!?\n".contains($0) }) { return String(r[r.index(after: e)...]) }
            return r
        case "window": return String(r.suffix(20))
        case "none": return nil
        // A web text box holds a trailing space as a no-break space, some of them every space.
        case "web": return r.hasSuffix(" ") ? r.dropLast() + "\u{A0}" : r
        case "weball": return r.replacingOccurrences(of: " ", with: "\u{A0}")
        // A field that ends every report with a line break or a zero-width mark before the text.
        case "zero": return r.isEmpty ? r : "\u{200B}" + r
        case "nospace": return r.hasSuffix(" ") ? String(r.dropLast()) : r
        default: return r
        }
    }
    var documentContextAfterInput: String? { after.isEmpty ? nil : after }
    var selectedText: String? { selection.isEmpty ? nil : selection }
    var documentInputMode: UITextInputMode? { nil }
    var documentIdentifier: UUID { id }
    // The controller reads it through the runtime, where it can be nil.
    override func perform(_ s: Selector!) -> Unmanaged<AnyObject>! {
        if s == NSSelectorFromString("documentIdentifier"), identity == "missing" || identity == "flicker" && Int.random(in: 0..<3) == 0 { return nil }
        return super.perform(s)
    }
    func adjustTextPosition(byCharacterOffset offset: Int) {}
    func setMarkedText(_ markedText: String, selectedRange: NSRange) {}
    func unmarkText() {}
    var hasText: Bool { !reported.isEmpty }
    func insertText(_ t: String) { selection = ""; text += t; edit() }
    func deleteBackward() {
        if !selection.isEmpty { selection = "" } else if !text.isEmpty { text.removeLast() }
        edit()
    }
}

func sleep(_ s: Double) async { try? await Task.sleep(for: .seconds(max(s, 0))) }

@MainActor final class Typist {
    let host = Host()
    var typing: TypingController
    let frames: [KeyFrame]
    var random = Random(seed: UInt64(number("SEED", 1)))
    var touch = 0
    /// The time between two points of a swipe, and after it.
    var step = 0.012, gap = 0.25
    /// What happens when a swipe is half way.
    var midway: (() -> Void)?
    /// How long each lift of a swipe held the main thread, in ms.
    var lifts: [Double] = []
    init() {
        let host = host
        typing = TypingController(proxy: { host })
        host.changed = { [weak typing] in typing?.textDidChange() }
        typing.setLayout(width: 393, isLandscape: false, showsGlobe: false)
        frames = KeyboardMetrics(width: 393, isLandscape: false, constants: .keyboard(isLandscape: false))
            .frames(for: KeyboardLayout.rows(for: .letters, showsGlobe: false))
    }
    /// iOS brings the keyboard up again: a new controller, and a new identity for the same field.
    func reopen() async {
        typing.keyboardDisappeared()
        let host = host
        typing = TypingController(proxy: { host })
        host.changed = { [weak typing] in typing?.textDidChange() }
        typing.setLayout(width: 393, isLandscape: false, showsGlobe: false)
        typing.keyboardAppeared(); typing.keyboardDidAppear()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { host.id = UUID(); host.changed() }
        await sleep(0.1)
    }
    func delete() { let f = frames.first { $0.kind == .delete }!; let p = CGPoint(x: f.keycap.midX, y: f.keycap.midY)
        touch += 1; typing.handle(.began(id: touch, point: p, time: uptime)); typing.handle(.ended(id: touch, point: p, time: uptime)) }
    var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }
    func centre(_ c: Character) -> CGPoint {
        let f = frames.first { c == " " ? $0.kind == .space : $0.kind.characterValue == String(c) }!
        return CGPoint(x: f.keycap.midX, y: f.keycap.midY)
    }
    func tap(_ p: CGPoint) async {
        touch += 1; let id = touch
        typing.handle(.began(id: id, point: p, time: uptime))
        await sleep(min(0.06, pace / 2))
        typing.handle(.ended(id: id, point: p, time: uptime))
        await sleep(pace / 2 * Double.random(in: 0.6...1.4, using: &random))
    }
    /// How many nats the previewed word is behind the typed one, when it was a reading at all.
    func behind(_ shown: String?) -> String {
        guard let readings = typing.lastWord?.readings, let best = readings.first,
            let other = readings.first(where: { $0.text == shown }) else { return "-" }
        return String(format: "%.1f", best.score - other.score)
    }
    func swipe(_ word: String) async -> Bool {
        let centres = Dictionary(uniqueKeysWithValues: "abcdefghijklmnopqrstuvwxyz".map { ($0, centre($0)) })
        let pitch = Double(centres["w"]!.x - centres["q"]!.x)
        let path = SloppySwipe.synthesise(word, fixture: SwipeFixture(centres: centres), pitch: pitch, random: &random)
        guard path.count > 3 else { return false }
        // A sloppy swipe from "m" can begin on delete, which then deletes.
        guard frames.first(where: { $0.hitRect.contains(path[0]) })?.kind.characterValue != nil else { return false }
        touch += 1; let id = touch
        typing.handle(.began(id: id, point: path[0], time: uptime))
        for (i, p) in path.enumerated().dropFirst() {
            if i == path.count / 2 { midway?() }
            await sleep(step); typing.handle(.moved(id: id, point: p, time: uptime))
        }
        // A finger is lifted a frame or more after its last move.
        await sleep(step)
        let before = host.text, shown = typing.swipePreview
        // AHEAD=off: as if nothing had been read while the finger moved.
        if env["AHEAD"] == "off" { typing.swipeMemo = SwipeMemo() }
        let lifted = ContinuousClock.now
        typing.handle(.ended(id: id, point: path.last!, time: uptime))
        lifts.append(Stalls.ms(lifted))
        let got = typing.swipeOffer?.word ?? ""
        if verbose { print("LIFT \(word) shown \(shown ?? "-") typed \(got.isEmpty ? "-" : got) others \((typing.swipeOffer?.alternatives ?? []).joined(separator: ",")) behind \(behind(shown))") }
        if verbose, host.text == before || host.text.count - before.count < 2 {
            let length = zip(path, path.dropFirst()).map { hypot($0.x - $1.x, $0.y - $1.y) }.reduce(0, +) / pitch
            print("NOTHING \(word): \(path.count) points, \(String(format: "%.1f", length)) pitches, typed '\(host.text.dropFirst(before.count))' start \(path[0]) far \(path.map { hypot($0.x - path[0].x, $0.y - path[0].y) }.max()! / pitch)")
        }
        await sleep(gap)
        return true
    }
}

/// One mistake a finger makes.
@MainActor func edited(_ word: [Character], _ t: Typist, _ random: inout Random) -> [Character] {
    var w = word; guard w.count > 1 else { return w }
    let i = Int.random(in: 0..<w.count, using: &random)
    switch Int.random(in: 0..<10, using: &random) {
    case 0..<3: w.remove(at: i)
    case 3..<7:
        let here = t.centre(w[i])
        let near = "abcdefghijklmnopqrstuvwxyz".filter { $0 != w[i] && hypot(t.centre($0).x - here.x, t.centre($0).y - here.y) < 62 }
        w[i] = near.randomElement(using: &random)!
    case 7..<9: let f = min(i, w.count - 2); w.swapAt(f, f + 1)
    default: w.insert(w[i], at: i)
    }
    return w
}

struct Slot { let want: String; let typed: String }

/// Lines the field's words up with what was typed (a fix may split a word in two).
func align(_ slots: [Slot], _ got: [String]) -> [String] {
    let n = slots.count, m = got.count
    func cost(_ s: Slot, _ g: String) -> Int { g == s.want ? 0 : g == s.typed ? 1 : 2 }
    var d = [[Int]](repeating: [Int](repeating: 9999, count: m + 1), count: n + 1)
    for i in 0...n { for j in 0...m {
        if i == 0 { d[i][j] = 3 * j; continue }; if j == 0 { d[i][j] = 3 * i; continue }
        d[i][j] = min(d[i-1][j-1] + cost(slots[i-1], got[j-1]), d[i-1][j] + 3, d[i][j-1] + 3)
    } }
    var out = [String](repeating: "", count: n); var i = n, j = m
    while i > 0 {
        if j > 0, d[i][j] == d[i-1][j-1] + cost(slots[i-1], got[j-1]) { out[i-1] = got[j-1]; i -= 1; j -= 1 }
        else if j > 0, d[i][j] == d[i][j-1] + 3 { j -= 1 } else { i -= 1 }
    }
    return out
}

@MainActor func run() async {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("rig-\(getpid())")
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let suite = "rig-\(getpid())"; let defaults = UserDefaults(suiteName: suite)!
    MurmurEnvironment.configure(storageRoot: root, defaults: defaults)
    defaults.set(env["LEVEL"] ?? "normal", forKey: "autocorrectStrength")
    if env["LM"] == "off" { defaults.set(false, forKey: "smartPredictions") }
    let t = Typist()
    t.typing.keyboardAppeared(); t.typing.keyboardDidAppear()
    await SmartPredictions.shared.waitForLoad(timeout: 60)
    print("RIG mode \(mode) lag \(lag)+\(jitter) pace \(pace) view \(view) identity \(identity) level \(env["LEVEL"] ?? "normal") model \(SmartPredictions.shared.state)")
    await sleep(0.5)
    if mode == "scenario" {
        await Scenarios(t).run(env["TEST"] ?? "")
        defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root)
        exit(0)
    }
    let file = sentencesFile
    let lines = try! String(contentsOfFile: file, encoding: .utf8).split(separator: "\n").map(String.init)
        .filter { $0.allSatisfy { $0.isLetter || $0 == " " } }
    if mode == "timing" {
        await measureStalls(t, lines: Array(lines.dropFirst(skip).prefix(count)))
        defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root)
        exit(0)
    }
    var random = Random(seed: UInt64(number("SEED", 1)) &* 77)
    var tally: [String: (n: Int, ok: Int, left: Int)] = [:]
    for line in lines.dropFirst(skip).prefix(count) {
        var slots: [(Slot, String)] = []
        for word in line.lowercased().split(separator: " ").map(String.init) {
            let roll = Double.random(in: 0..<1, using: &random)
            var letters = Array(word), kind = "clean"
            if mode == "swipe", word.count > 1 {
                if await t.swipe(word) { slots.append((Slot(want: word, typed: ""), "swipe")); continue }
            }
            if mode != "swipe" {
                if word.count >= 6, roll < 0.15 { letters = edited(edited(letters, t, &random), t, &random); kind = "two slips" }
                else if word.count >= 3, roll < 0.40 { letters = edited(letters, t, &random); kind = "one slip" }
                if String(letters) == word { kind = "clean" }
            }
            if number("REOPEN", 0) > Double.random(in: 0..<1, using: &random) { await t.reopen() }
            let pauseAt = number("PAUSE", 0) > Double.random(in: 0..<1, using: &random) ? letters.count / 2 : -1
            let retypeAt = number("RETYPE", 0) > Double.random(in: 0..<1, using: &random) ? letters.count / 2 : -1
            for (at, c) in letters.enumerated() {
                if at == pauseAt { await sleep(0.45 + lag) }
                if at == retypeAt { await t.tap(t.centre("m")); t.delete(); await sleep(pace) }
                let k = t.centre(c)
                await t.tap(CGPoint(x: k.x + 5 * AutocorrectReplayTests.gaussian(&random), y: k.y + 6 * AutocorrectReplayTests.gaussian(&random)))
            }
            await t.tap(t.centre(" "))
            slots.append((Slot(want: word, typed: String(letters)), kind))
        }
        await sleep(0.4 + lag)
        let got = t.host.text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'").split(separator: " ").map(String.init)
        for ((slot, kind), g) in zip(slots, align(slots.map(\.0), got)) {
            var e = tally[kind] ?? (0, 0, 0); e.n += 1
            if g == slot.want { e.ok += 1 } else { if g == slot.typed { e.left += 1 }; if verbose { print("MISS \(kind): \(slot.typed) -> \(g) want \(slot.want)") } }
            tally[kind] = e
        }
        if verbose { print("LINE \(t.host.text)") }
        t.host.clear(); await sleep(0.5 + lag)
    }
    for (k, e) in tally.sorted(by: { $0.key < $1.key }) {
        print("RESULT \(k): \(e.n) words, right \(e.ok) (\(String(format: "%.1f", 100 * Double(e.ok) / Double(e.n)))%), left as typed \(e.left), other \(e.n - e.ok - e.left)")
    }
    if !t.lifts.isEmpty { print(Stalls.line("swipe lift", t.lifts)) }
    defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root)
    exit(0)
}
setvbuf(stdout, nil, _IOLBF, 0)
if mode == "tune" { try tuneSwipes() }
if mode == "short" { try shortSlips() }
Task { @MainActor in await run() }
CFRunLoopRun()
