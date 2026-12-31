import Foundation
import MurmurDesign
@testable import MurmurTyping
import UIKit

/// Swipes whole sentences with no clock: the same calls the controller makes, for many settings at once.
@MainActor func tuneSwipes() throws {
    let folder = Bundle.main.url(forResource: "TypingLM", withExtension: nil)!
    let model = try TypingModel(url: folder.appendingPathComponent("en.mtm"))
    let lm = try NextWordPredictor(files: NextWordPredictor.Files(folder: folder)!, words: model)
    let frames = KeyboardMetrics(width: 393, isLandscape: false, constants: .keyboard(isLandscape: false))
        .frames(for: KeyboardLayout.rows(for: .letters, showsGlobe: false))
    let centres = Dictionary(uniqueKeysWithValues: "abcdefghijklmnopqrstuvwxyz".map { c in
        let f = frames.first { $0.kind.characterValue == String(c) }!.keycap; return (c, CGPoint(x: f.midX, y: f.midY)) })
    let decoder = SwipeDecoder(model: model, frames: frames)
    struct Run { let name: String; var corrector: Autocorrector; let ranks: Bool, revises: Bool; var right = 0, held = 0, heldN = 0, n = 0, fixed = 0, broke = 0; var out: [String] = [], last: FinishedWord? }
    var runs = (env["SETTINGS"] ?? "none;1,1").split(separator: ";").map { text -> Run in
        var c = Autocorrector(model: model, lettersFrames: frames)
        let v = text.split(separator: ",").compactMap { Double($0) }
        if v.count > 1 { c.swipeWeight = v[0]; c.thresholds.reviseGuessMargin = v[1] }
        return Run(name: String(text), corrector: c, ranks: !v.isEmpty, revises: v.count > 1)
    }
    let lines = try String(contentsOfFile: sentencesFile, encoding: .utf8)
        .split(separator: "\n").map { $0.lowercased() }.filter { $0.allSatisfy { $0.isLetter || $0 == " " } }
    let part = Int(number("PART", 0)), parts = Int(number("PARTS", 1))
    for (index, line) in lines.enumerated() where index % parts == part {
        var random = Random(seed: UInt64(index) &* 7919 &+ UInt64(number("SEED", 1)))
        var answers: [String: WordPrediction] = [:]
        func ask(_ t: String) -> WordPrediction? { if answers[t] == nil { answers[t] = try? lm.predict(before: t) }; return answers[t] }
        let words = line.split(separator: " ").map(String.init)
        for r in runs.indices { runs[r].out = []; runs[r].last = nil }
        for word in words {
            var path: [CGPoint] = []
            if word.count > 1 { for _ in 0..<20 {
                path = SloppySwipe.synthesise(word, fixture: SwipeFixture(centres: centres), pitch: decoder.pitch, random: &random)
                if path[0].y > 50, path[0].y < 205 { break } } }
            for r in runs.indices {
                var before = runs[r].out.map { $0 + " " }.joined()
                guard word.count > 1 else { runs[r].out.append(word); runs[r].last = nil; continue }
                let previous = runs[r].out.last.flatMap { model.id(of: $0) }
                var c = decoder.decode(path: path, previous: previous, limit: Autocorrector.swipeReadingLimit)
                if runs[r].revises, let last = runs[r].last {
                    _ = ask(before); var given: [String: WordPrediction] = [before: answers[before]!]
                    for q in last.questions { given[q] = ask(q) }
                    if let rev = runs[r].corrector.revise(last, boundary: before, swipe: c, predictions: given) {
                        let want = words[runs[r].out.count - 1]
                        if rev.new == want { runs[r].fixed += 1 } else if rev.old == want { runs[r].broke += 1 }
                        runs[r].out[runs[r].out.count - 1] = rev.new
                        before = runs[r].out.map { $0 + " " }.joined()
                    }
                }
                if runs[r].ranks { c = runs[r].corrector.rankSwipe(c, boundary: before, prediction: ask(before)) }
                runs[r].last = runs[r].revises ? runs[r].corrector.finished(swipe: c.map { ($0.text, $0) }, boundary: before) : nil
                runs[r].out.append(c.first?.text ?? "?")
            }
        }
        for r in runs.indices { for (w, g) in zip(words, runs[r].out) where w.count > 1 {
            let ok = w == g.lowercased(); runs[r].n += 1; if ok { runs[r].right += 1 }
            if index % 2 == 1 { runs[r].heldN += 1; if ok { runs[r].held += 1 } }
            if verbose, !ok, r == runs.count - 1 { print("MISS \(w) -> \(g) in \(line)") }
        } }
    }
    for r in runs { print("TUNE \(r.name) \(r.n) \(r.right) \(r.heldN) \(r.held) \(r.fixed) \(r.broke)") }
    exit(0)
}
