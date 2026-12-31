import Foundation
import MurmurDesign
@testable import MurmurTyping
import UIKit

/// Every one-key slip in a short word of the test sentences, with no clock: what autocorrect makes of it at the space.
@MainActor func shortSlips() throws {
    let folder = Bundle.main.url(forResource: "TypingLM", withExtension: nil)!
    let model = try TypingModel(url: folder.appendingPathComponent("en.mtm"))
    let lm = try NextWordPredictor(files: NextWordPredictor.Files(folder: folder)!, words: model)
    let frames = KeyboardMetrics(width: 393, isLandscape: false, constants: .keyboard(isLandscape: false))
        .frames(for: KeyboardLayout.rows(for: .letters, showsGlobe: false))
    let centres = Dictionary(uniqueKeysWithValues: "abcdefghijklmnopqrstuvwxyz".map { c in
        let f = frames.first { $0.kind.characterValue == String(c) }!.keycap; return (c, CGPoint(x: f.midX, y: f.midY)) })
    // A setting: neighbour cost, margin and floor for a rare short word, floor for a chat word's rival.
    let settings = (env["SETTINGS"] ?? "").split(separator: ";").map(String.init)
    let correctors = (settings.isEmpty ? ["shipped"] : settings).map { text -> (String, Autocorrector) in
        let v = text.split(separator: ",").compactMap { Double($0) }
        guard v.count == 4 else { return (text, Autocorrector(model: model, lettersFrames: frames)) }
        var configuration = TapDecoder.Configuration.tuned; configuration.shortSubstitutionPenalty = v[0]
        var c = Autocorrector(model: model, lettersFrames: frames, configuration: configuration)
        c.thresholds.rareShortMargin = v[1]; c.thresholds.rareShortFloor = Float(v[2]); c.thresholds.chatFloor = v[3]
        return (text, c)
    }
    let part = Int(number("PART", 0)), parts = Int(number("PARTS", 1))
    func lines(_ file: String) throws -> [String] {
        try String(contentsOfFile: file, encoding: .utf8).split(separator: "\n").map { $0.lowercased() }
            .filter { $0.allSatisfy { $0.isLetter || $0 == " " } }
    }
    func eachShortWord(_ all: [String], _ body: (String, String, WordPrediction?) -> Void) {
        for (index, line) in all.enumerated() where index % parts == part {
            let words = line.split(separator: " ").map(String.init)
            for (at, word) in words.enumerated() where (2...3).contains(word.count) {
                let before = words[..<at].map { $0 + " " }.joined()
                body(word, before, try? lm.predict(before: before))
            }
        }
    }
    func judge(_ c: Autocorrector, _ typed: String, _ points: [CGPoint], _ before: String, _ p: WordPrediction?) -> String {
        var tracker = WordTapTracker(); tracker.settle(on: before)
        for (letter, point) in zip(typed, points) { tracker.append(letter: String(letter), at: point) }
        let answer = c.evaluate(textBefore: before + typed, tracker: tracker, field: FieldTraits(), prediction: p)
        if part == 0, let e = answer, (env["SHOW"] ?? "").split(separator: ",").contains(Substring(typed)) {
            let list = e.decoding.candidates.prefix(4).map { "\($0.text) \($0.kind) \(String(format: "%.1f", $0.score))" }.joined(separator: " | ")
            print("SHOW '\(before)' \(typed): \(list) -> \(e.decision)")
        }
        guard let e = answer, let r = e.replacement
        else { return typed }
        return r.text.lowercased().replacingOccurrences(of: " ", with: "_")
    }
    // Words typed right: none may change. The second file is the one whose words look like slips.
    for file in [sentencesFile, env["RIGHT"]!] {
        eachShortWord(try lines(file)) { word, before, p in
            for (name, c) in correctors {
                let got = judge(c, word, word.map { centres[$0]! }, before, p)
                print("CLEAN \(name) \(word) \(got) \(file == sentencesFile ? "replay" : "right") \(before.replacingOccurrences(of: " ", with: "_"))")
            }
        }
    }
    // Every neighbour of every letter, hit in the middle of the wrong key and a quarter of the way back.
    eachShortWord(try lines(sentencesFile)) { word, before, p in
        let letters = Array(word)
        for i in letters.indices {
            let here = centres[letters[i]]!
            for (c, there) in centres.sorted(by: { $0.key < $1.key }) where c != letters[i] && hypot(there.x - here.x, there.y - here.y) < 62 {
                for back in [0, 0.25] {
                    var slip = letters, points = letters.map { centres[$0]! }
                    slip[i] = c; points[i] = CGPoint(x: there.x + back * (here.x - there.x), y: there.y + back * (here.y - there.y))
                    for (name, corrector) in correctors {
                        print("SLIP \(name) \(word) \(String(slip)) \(judge(corrector, String(slip), points, before, p)) \(back)")
                    }
                }
            }
        }
    }
    exit(0)
}
