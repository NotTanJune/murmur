import CoreGraphics
import Foundation
import Testing

@testable import MurmurTyping

/// The stock keyboard's small behaviours, one test each: what a long press offers and what lifting
/// without moving types, when the numbers page goes back to letters, how the space-bar trackpad
/// starts and moves, and which keys a field brings.
@Suite struct StockBehaviourTests {
    private let metrics = KeyboardMetrics(width: 393, isLandscape: false)

    private func makeEngine(page: Page = .letters, field: FieldKeyboardKind = .default) -> TypingEngine {
        var engine = TypingEngine(metrics: metrics, page: page)
        engine.setField(field)
        return engine
    }

    private func center(_ kind: KeyKind, in engine: TypingEngine) -> CGPoint {
        let rect = engine.frames.first { $0.kind == kind }!.keycap
        return CGPoint(x: rect.midX, y: rect.midY)
    }

    private func inserts(_ effects: [TypingEffect]) -> [String] {
        effects.compactMap { if case .insert(let s, _) = $0 { s } else { nil } }
    }

    @discardableResult
    private func tap(_ kind: KeyKind, _ engine: inout TypingEngine, at time: TimeInterval) -> [TypingEffect] {
        let point = center(kind, in: engine)
        return engine.handle(.began(id: 1, point: point, time: time), bias: [:])
            + engine.handle(.ended(id: 1, point: point, time: time + 0.05), bias: [:])
    }

    // MARK: Long press

    @Test("Lifting from a long press without moving types the key itself, not its first accent")
    func longPressLiftTypesBase() {
        for key in ["a", "e", "o", "u", "n", "s"] {
            var engine = makeEngine()
            let point = center(.character(key), in: engine)
            _ = engine.handle(.began(id: 1, point: point, time: 0), bias: [:])
            _ = engine.handle(.tick(time: 0.5), bias: [:])
            #expect(inserts(engine.handle(.ended(id: 1, point: point, time: 0.6), bias: [:])) == [key])
        }
        var numbers = makeEngine(page: .numbers)
        for key in ["0", "$", "-", ".", "?", "!", "&", "/", "\""] {
            let point = center(.character(key), in: numbers)
            _ = numbers.handle(.began(id: 1, point: point, time: 0), bias: [:])
            _ = numbers.handle(.tick(time: 0.5), bias: [:])
            #expect(inserts(numbers.handle(.ended(id: 1, point: point, time: 0.6), bias: [:])) == [key])
        }
    }

    @Test("Every row starts with its key, holds no repeats, and carries Apple's US English characters")
    func alternateTable() {
        #expect(TypingEngine.alternates(for: "a", field: .default) == "a à á â ä ǎ æ ã å ā ă ą".components(separatedBy: " "))
        #expect(TypingEngine.alternates(for: "s", field: .default) == "s ß ş ș ś š".components(separatedBy: " "))
        #expect(TypingEngine.alternates(for: "=", field: .default) == ["=", "≠", "≈"])
        #expect(TypingEngine.alternates(for: "0", field: .default) == ["0", "°"])
        #expect(TypingEngine.alternates(for: "q", field: .default).isEmpty)
        let keys = [Page.letters, .numbers, .symbols].flatMap { page in
            KeyboardLayout.rows(for: page, showsGlobe: false).flatMap { $0 }.compactMap(\.characterValue)
        }
        for key in keys {
            let row = TypingEngine.alternates(for: key, field: .default)
            guard !row.isEmpty else { continue }
            #expect(row.first == key)
            #expect(Set(row).count == row.count)
        }
    }

    @Test("Accent rows are laid out as on the stock keyboard at 393 pt", arguments: [
        ("e", ["ëéeèêěẽēėę"]), ("u", ["ųůűũüúùuûǔū"]), ("i", ["įıīĩïíìiîǐ"]), ("y", ["ÿŷýy"]),
        ("l", ["ľļłl"]), ("a", ["aàáâäǎ", "æãåāăą"]),
    ])
    func stockAccentLayout(key: String, lines: [String]) {
        let engine = makeEngine()
        let keycap = engine.frames.first { $0.kind == .character(key) }!.keycap
        let entries = TypingEngine.alternates(for: key, field: .default)
        let row = engine.accentRow(over: keycap, entries: entries)
        #expect(row.lines == lines.count)
        for line in lines.indices {
            let shown = entries.indices.filter { row.line($0) == line }
                .sorted { row.cell($0).minX < row.cell($1).minX }.map { entries[$0] }
            #expect(shown.joined() == lines[line])
        }
    }

    @Test("Sliding up from a chooses from the second line; staying level keeps the first")
    func secondAccentLine() {
        for (rise, expected) in [(0.0, "á"), (80, "å")] {
            var engine = makeEngine()
            let a = engine.frames.first { $0.kind == .character("a") }!.keycap
            let row = engine.accentRow(over: a, entries: TypingEngine.alternates(for: "a", field: .default))
            let end = CGPoint(x: row.cell(2).midX, y: a.midY - rise)
            _ = engine.handle(.began(id: 1, point: CGPoint(x: a.midX, y: a.midY), time: 0), bias: [:])
            _ = engine.handle(.tick(time: 0.5), bias: [:])
            _ = engine.handle(.moved(id: 1, point: end, time: 0.6), bias: [:])
            #expect(inserts(engine.handle(.ended(id: 1, point: end, time: 0.7), bias: [:])) == [expected])
        }
    }

    @Test("Every accent row fits the keyboard, with the key's own entry over the key and cells a thumb can hit")
    func rowsFit() {
        for width in [375.0, 393, 402, 430, 440] {
            for page in [Page.letters, .numbers, .symbols] {
                let engine = TypingEngine(metrics: KeyboardMetrics(width: width, isLandscape: false), page: page)
                for frame in engine.frames {
                    guard let text = frame.kind.characterValue else { continue }
                    let row = TypingEngine.alternates(for: text, field: .default)
                    guard !row.isEmpty else { continue }
                    let shape = engine.accentRow(over: frame.keycap, entries: row)
                    #expect(shape.cell(0).contains(CGPoint(x: frame.keycap.midX, y: shape.cell(0).midY)), "\(text) at \(width)")
                    #expect(shape.minX >= -0.01 && shape.maxX <= width + 0.01, "\(text) at \(width)")
                    #expect(shape.cellWidth >= 20)
                }
            }
        }
    }

    @Test("Web endings are on .com in an address field and on . in an email or search field")
    func topLevelDomains() {
        let endings = [".com", ".org", ".edu", ".sg", ".in", ".net"]
        let regions = [".sg", ".in"]
        for field in [FieldKeyboardKind.email, .webSearch] {
            #expect(TypingEngine.alternates(for: ".", field: field, regions: regions) == endings)
        }
        #expect(TypingEngine.alternates(for: ".com", field: .url, regions: regions) == endings)
        #expect(TypingEngine.alternates(for: ".", field: .url).isEmpty)
        #expect(TypingEngine.alternates(for: ".", field: .default) == [".", "…"])
        #expect(TypingEngine.alternates(for: ".", field: .email) == [".com", ".org", ".edu", ".net"])
        for (index, expected) in [(0, ".com"), (3, ".sg")] {
            var engine = makeEngine(field: .email)
            engine.webRegions = regions
            let dot = engine.frames.first { $0.kind == .character(".") }!.keycap
            let end = CGPoint(x: engine.accentRow(over: dot, entries: endings).cell(index).midX, y: dot.midY)
            _ = engine.handle(.began(id: 1, point: CGPoint(x: dot.midX, y: dot.midY), time: 0), bias: [:])
            _ = engine.handle(.tick(time: 0.5), bias: [:])
            _ = engine.handle(.moved(id: 1, point: end, time: 0.6), bias: [:])
            #expect(engine.handle(.ended(id: 1, point: end, time: 0.7), bias: [:]).contains(.insert(expected, tap: nil)))
        }
    }

    @Test("Holding . or / in an address field moves the cursor and types nothing; a tap still types")
    func addressTrackpad() {
        for key in [".", "/"] {
            var engine = makeEngine(field: .url)
            let point = center(.character(key), in: engine)
            _ = engine.handle(.began(id: 1, point: point, time: 0), bias: [:])
            #expect(engine.handle(.tick(time: 0.36), bias: [:]) == [.hidePopup, .trackpad(true)])
            let moved = engine.handle(.moved(id: 1, point: CGPoint(x: point.x + 40, y: point.y), time: 0.6), bias: [:])
            #expect(moved.contains { if case .moveCursor = $0 { true } else { false } })
            #expect(engine.handle(.ended(id: 1, point: point, time: 0.7), bias: [:]) == [.trackpad(false)])
            _ = engine.handle(.began(id: 2, point: point, time: 1), bias: [:])
            #expect(inserts(engine.handle(.ended(id: 2, point: point, time: 1.1), bias: [:])) == [key])
        }
    }

    @Test("An open accent row or a swipe in an address field does not turn into the trackpad")
    func addressTrackpadLeavesOthersAlone() {
        var engine = makeEngine(field: .url)
        let slash = center(.character("/"), in: engine)
        _ = engine.handle(.began(id: 1, point: slash, time: 0), bias: [:])
        _ = engine.handle(.moved(id: 1, point: CGPoint(x: slash.x + 12, y: slash.y), time: 0.1), bias: [:])
        _ = engine.handle(.tick(time: 0.5), bias: [:])
        _ = engine.handle(.moved(id: 1, point: CGPoint(x: slash.x + 8, y: slash.y), time: 0.6), bias: [:])
        #expect(inserts(engine.handle(.ended(id: 1, point: CGPoint(x: slash.x + 8, y: slash.y), time: 0.7), bias: [:])) == ["/"])
    }

    @Test("Turned, the finger crosses to the second accent line where the two are drawn to meet")
    func upperLineTurned() {
        let key = CGRect(x: 100, y: 90, width: 40, height: 32)
        let row = makeEngine().accentRow(over: key, entries: (0..<12).map(String.init))
        #expect(row.lines == 2 && !row.isUpper(46) && row.isUpper(44))
    }

    // MARK: Back to letters

    @Test("An apostrophe on the numbers or symbols page goes straight back to letters")
    func apostropheReturnsToLetters() {
        for page in [Page.numbers, .symbols] {
            var engine = makeEngine(page: page)
            let effects = tap(.character("'"), &engine, at: 0)
            #expect(inserts(effects) == ["'"])
            #expect(effects.last == .setPage(.letters))
            #expect(engine.page == .letters)
        }
    }

    @Test("An apostrophe finished by the next finger leaves no pop-up of its own behind")
    func apostropheOverlap() {
        var engine = makeEngine(page: .numbers)
        let mark = center(.character("'"), in: engine)
        _ = engine.handle(.began(id: 1, point: mark, time: 0), bias: [:])
        let five = center(.character("5"), in: engine)
        var effects = engine.handle(.began(id: 2, point: five, time: 0.05), bias: [:])
        let popups = effects.compactMap { if case .showPopup(let kind, _, _) = $0 { kind } else { nil } }
        #expect(popups == [.character("t")])
        effects += engine.handle(.ended(id: 1, point: mark, time: 0.08), bias: [:])
        effects += engine.handle(.ended(id: 2, point: five, time: 0.1), bias: [:])
        #expect(inserts(effects) == ["'", "t"])
    }

    @Test("Return after a number or symbol goes back to letters; with nothing typed it stays")
    func returnReturnsToLetters() {
        var engine = makeEngine(page: .numbers)
        tap(.return, &engine, at: 0)
        #expect(engine.page == .numbers)
        tap(.character("4"), &engine, at: 1)
        let effects = tap(.return, &engine, at: 2)
        #expect(inserts(effects) == ["\n"])
        #expect(engine.page == .letters)
        var pad = makeEngine(page: .numberPad, field: .number)
        tap(.character("4"), &pad, at: 0)
        #expect(pad.page == .numberPad)
    }

    // MARK: Trackpad

    @Test("A thumb that rolls up to 10 pt while it holds the space bar still gets the trackpad")
    func trackpadForgivesRoll() {
        var engine = makeEngine()
        let space = center(.space, in: engine)
        _ = engine.handle(.began(id: 1, point: space, time: 0), bias: [:])
        _ = engine.handle(.moved(id: 1, point: CGPoint(x: space.x + 9.5, y: space.y - 3), time: 0.2), bias: [:])
        #expect(engine.handle(.tick(time: 0.36), bias: [:]) == [.trackpad(true)])
    }

    @Test("Dragging up or down on the trackpad moves by lines, and a small wobble does not")
    func trackpadLines() {
        var engine = makeEngine()
        let space = center(.space, in: engine)
        _ = engine.handle(.began(id: 1, point: space, time: 0), bias: [:])
        _ = engine.handle(.tick(time: 0.4), bias: [:])
        #expect(engine.handle(.moved(id: 1, point: CGPoint(x: space.x, y: space.y - 8), time: 0.5), bias: [:]).isEmpty)
        let step = TypingEngine.trackpadPointsPerLine
        #expect(engine.handle(.moved(id: 1, point: CGPoint(x: space.x, y: space.y - step - 1), time: 0.8), bias: [:])
            == [.moveCursorLines(-1)])
        #expect(engine.handle(.moved(id: 1, point: CGPoint(x: space.x, y: space.y + step), time: 1.2), bias: [:])
            == [.moveCursorLines(2)])
    }

    @Test("A sideways sweep that arcs a line's height up moves no line")
    func trackpadArc() {
        var engine = makeEngine()
        let space = center(.space, in: engine)
        _ = engine.handle(.began(id: 1, point: space, time: 0), bias: [:])
        _ = engine.handle(.tick(time: 0.4), bias: [:])
        var effects: [TypingEffect] = []
        for step in 1...30 {
            let t = CGFloat(step)
            effects += engine.handle(
                .moved(id: 1, point: CGPoint(x: space.x + 2 * t, y: space.y - t), time: 0.4 + Double(step) * 0.016),
                bias: [:])
        }
        #expect(effects.contains { if case .moveCursor = $0 { true } else { false } })
        #expect(!effects.contains { if case .moveCursorLines = $0 { true } else { false } })
    }

    @Test("The accent chosen is the cell under the finger, wherever on the key it landed")
    func accentUnderFinger() {
        for key in ["e", "o"] {
            for edge in [-14.0, 0, 14] {
                var engine = makeEngine()
                let keycap = engine.frames.first { $0.kind == .character(key) }!.keycap
                let row = TypingEngine.alternates(for: key, field: .default)
                let shape = engine.accentRow(over: keycap, entries: row)
                let landing = CGPoint(x: keycap.midX + edge, y: keycap.midY)
                _ = engine.handle(.began(id: 1, point: landing, time: 0), bias: [:])
                _ = engine.handle(.tick(time: 0.5), bias: [:])
                for index in 2..<row.count {
                    let cell = shape.cell(index)
                    for x in [cell.minX + 3, cell.maxX - 3] {
                        _ = engine.handle(.moved(id: 1, point: CGPoint(x: x, y: keycap.midY), time: 0.6), bias: [:])
                        var lifted = engine
                        let out = lifted.handle(.ended(id: 1, point: CGPoint(x: x, y: keycap.midY), time: 0.7), bias: [:])
                        #expect(inserts(out) == [row[index]])
                    }
                }
            }
        }
    }

    @Test("A finger down for the next character when the letters come back shows and types the letter")
    func overlapAfterReturn() {
        for closing in [KeyKind.return, .space] {
            var engine = makeEngine(page: .numbers)
            tap(.character("4"), &engine, at: 0)
            let five = center(.character("5"), in: engine)
            let end = center(closing, in: engine)
            var effects = engine.handle(.began(id: 2, point: end, time: 1), bias: [:])
            effects += engine.handle(.began(id: 3, point: five, time: 1.05), bias: [:])
            effects += engine.handle(.ended(id: 2, point: end, time: 1.1), bias: [:])
            let shown = effects.compactMap { if case .showPopup(let kind, _, _) = $0 { kind } else { nil } }
            #expect(shown.last == .character("t"))
            #expect(inserts(engine.handle(.ended(id: 3, point: five, time: 1.15), bias: [:])) == ["t"])
        }
    }

    // MARK: Fields

    @Test("A Twitter-style field has @ and # beside the space bar")
    func socialField() {
        let row = KeyboardLayout.rows(for: .letters, showsGlobe: false, field: .social).last!
        #expect(row == [.pageSwitch(.numbers), .emoji, .space, .character("@"), .character("#"), .return])
    }
}

/// How far the cursor moves for one line up or down (`CursorLines`).
@Suite struct CursorLinesTests {
    private func up(_ before: String, _ after: String = "", width: Double = 400) -> Int {
        CursorLines.offset(lines: -1, before: before, after: after, lineWidth: width)
    }
    private func down(_ before: String, _ after: String, width: Double = 400) -> Int {
        CursorLines.offset(lines: 1, before: before, after: after, lineWidth: width)
    }

    @Test("Up keeps the column in the line above, or stops at a shorter line's end")
    func upKeepsColumn() {
        #expect(up("one two three\nfour fiv") == -16)  // under "one tw", as on the stock keyboard
        #expect(up("aaaaa\nabc") == -6)       // three letters across
        #expect(up("iiiiiiiiii\nmm") == -5)   // two wide letters are eight narrow ones
        #expect(up("hi\nabcdef") == -7)       // line above is shorter: its end
        #expect(up("one\n\nab") == -3)        // an empty line in between
    }

    @Test("Down keeps the column in the line below, or stops at its end")
    func downKeepsColumn() {
        #expect(down("abc", "def\nhello") == 8)  // "abc" is as wide as "hell"
        #expect(down("abcdef", "\nhi") == 3)
        #expect(down("ab", "\n\nxyz") == 1)
    }

    @Test("Going through a short line and on keeps the place across the line")
    func goalColumn() {
        var cursor = TrackpadCursor(before: "aaaa bbbb\nc\naaaa bb", after: "", lineWidth: 400)
        #expect(cursor.move(lines: -1) == -8)
        #expect(cursor.move(lines: -1) == -4)  // back under "aaaa bb", not at "a"
    }

    @Test("On the first line up does nothing, on the last down does nothing")
    func edges() {
        #expect(up("abc") == 0)
        #expect(down("ab", "cd") == 0)
        #expect(CursorLines.offset(lines: -5, before: "ab\ncd", after: "", lineWidth: 400) == -3)
        #expect(up("") == 0)
        #expect(down("abc", "") == 0)
    }

    @Test("A long paragraph wraps at the last space that fits")
    func wraps() {
        // "aaaa bbbb " / "cccc dddd": each is about 80 points wide.
        #expect(up("aaaa bbbb cccc", width: 100) == -10)
        #expect(down("aaaa", " bbbb cccc dddd", width: 100) == 10)
    }

    @Test("Narrow letters fit more to a line than wide ones, and a word with no space breaks")
    func wrapsByWidth() {
        // Ten i's and a space are 42 points, ten m's 144: both m words wrap, the i words do not.
        #expect(up("iiiiiiiiii iiiiiiiiii", width: 150) == 0)
        #expect(up("mmmmmmmmmm mmmmmmmmmm", width: 150) == -11)
        #expect(up("mmmmmmmmmmmm", width: 145) == -10)
        // The wrapped word's own width counts towards its new line.
        #expect(up("aaaa bbbb cccc dddd eeee", width: 100) == -10)
    }

    @Test("Several lines at once, and emoji counted in UTF-16 units")
    func severalAndEmoji() {
        #expect(CursorLines.offset(lines: -2, before: "ab\ncd\nef", after: "", lineWidth: 400) == -6)
        #expect(up("👍🏽\nmm") == -3)   // past the emoji's middle: after it
        #expect(up("👍🏽b\na") == -7)   // short of its middle: before it, all four units
    }
}

@Suite struct TrackpadCursorTests {
    @Test("Sideways moves step over whole emoji")
    func wholeCharacters() {
        var cursor = TrackpadCursor(before: "a👍🏽", after: "👨‍👩‍👧b", lineWidth: 400)
        #expect(cursor.move(characters: -1) == -4)
        #expect(cursor.move(characters: 2) == 4 + 8)
        #expect(cursor.move(characters: 1) == 1)
        #expect(!cursor.isStale)
    }

    @Test("Several line moves in one hold follow the copy, not the host")
    func successiveLines() {
        var cursor = TrackpadCursor(before: "abc\nde\nfgh", after: "", lineWidth: 400)
        #expect(cursor.move(lines: -1) == -4)  // end of "de"
        #expect(cursor.move(lines: -1) == -3)  // "fgh" is nearly as wide as "abc": its end
        #expect(cursor.move(lines: 2) == 7)    // back to the end of "fgh"
    }

    @Test("Past the text the host showed, it steps over the edge and asks for a new read")
    func edges() {
        var cursor = TrackpadCursor(before: "", after: "ab", lineWidth: 400)
        #expect(cursor.move(lines: -1) == -1)
        #expect(cursor.isStale)
        var side = TrackpadCursor(before: "a", after: "", lineWidth: 400)
        #expect(side.move(characters: -3) == -3)
        #expect(side.isStale)
    }
}

@Suite struct ReturnKeyGateTests {
    @Test("Return waits for text only where the field asks")
    func waits() {
        var gate = ReturnKeyGate()
        let plain = gate.allowsReturn(waitsForText: false, hasText: false)
        let empty = gate.allowsReturn(waitsForText: true, hasText: false)
        let filled = gate.allowsReturn(waitsForText: true, hasText: true)
        let clearedAgain = gate.allowsReturn(waitsForText: true, hasText: false)
        #expect(plain && !empty && filled && !clearedAgain)
    }

    @Test("Return right after a letter acts before the host has caught up")
    func quickSend() {
        var gate = ReturnKeyGate()
        _ = gate.allowsReturn(waitsForText: true, hasText: true)
        gate.noteHostChange()
        gate.noteTyped()
        let quick = gate.allowsReturn(waitsForText: true, hasText: false)
        gate.noteHostChange()
        let empty = gate.allowsReturn(waitsForText: true, hasText: false)
        #expect(quick && !empty)
    }

    @Test("A host that never reports its text does not leave the key dead")
    func silentHost() {
        var gate = ReturnKeyGate()
        gate.noteTyped()
        let silent = gate.allowsReturn(waitsForText: true, hasText: false)
        #expect(silent)
        gate.noteHostChange()
        _ = gate.allowsReturn(waitsForText: true, hasText: true)
        let sent = gate.allowsReturn(waitsForText: true, hasText: false)
        #expect(!sent)
    }
}

@Suite struct EmojiCellTests {
    private let typed = Suggestion(text: "pizza", kind: .typed)
    private let emoji = Suggestion(text: "🍕", kind: .emoji)

    @Test("The emoji takes the right cell after the best completion, or the centre when there is none")
    func rightCell() {
        let best = Suggestion(text: "pizzas", kind: .completion)
        let second = Suggestion(text: "pizzeria", kind: .completion)
        #expect(SuggestionEngine.placing(emoji: "🍕", into: [typed, best, second]) == [typed, best, emoji])
        #expect(SuggestionEngine.placing(emoji: "🍕", into: [typed, best]) == [typed, best, emoji])
        #expect(SuggestionEngine.placing(emoji: "🍕", into: [typed]) == [typed, emoji])
    }

    @Test("Mid-word a tap swaps the word for the emoji; after the space it goes beside the word")
    func edits() {
        let next = ["hut", "is", "and"].map { Suggestion(text: $0, kind: .next) }
        #expect(SuggestionEngine.placing(emoji: "🍕", into: next) == [next[0], next[1], emoji])
        #expect(SuggestionEngine.edit(applying: emoji, before: "want pizza ")
            == SuggestionEdit(deleteCount: 0, insert: "🍕 "))
        #expect(SuggestionEngine.edit(applying: emoji, before: "want pizza")
            == SuggestionEdit(deleteCount: 5, insert: "🍕 "))
    }
}
