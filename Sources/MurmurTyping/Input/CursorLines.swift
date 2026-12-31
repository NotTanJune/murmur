import Foundation

/// How far the cursor moves when the space-bar trackpad goes up or down a line. A keyboard
/// extension can only move the cursor by an offset (`adjustTextPosition(byCharacterOffset:)`) and
/// cannot see where the host wraps its text, so the lines are worked out here: a line break is
/// exact, and a long paragraph is wrapped at the last space that fits an estimated line width.
/// Pure, so it is checked on the Mac.
public enum CursorLines {
    /// The offset in UTF-16 units that moves the cursor `lines` lines (negative is up), keeping
    /// how far across the line it is (`goal`, or where it is now) and stopping at the target
    /// line's end when that is shorter. The stock cursor keeps its place on the screen, not its
    /// count of characters: under "four fiv" it goes up to "one tw" (the owner's iPhone,
    /// 2026-12-30). On the first line up does nothing, and on the last down does nothing.
    public static func offset(
        lines: Int, before: String, after: String, lineWidth: Double, goal: Double? = nil
    ) -> Int {
        let text = Array(before + after)
        // Counted from the end, in case the cursor's two sides join into one grapheme.
        let cursor = text.count - min(after.count, text.count)
        let starts = lineStarts(of: text, lineWidth: lineWidth)
        let line = (starts.lastIndex { $0 <= cursor }) ?? 0
        let target = min(max(line + lines, 0), starts.count - 1)
        guard target != line else { return 0 }
        // The last position on a line is before its line break, or before the first character of
        // the next line where the text wrapped.
        let end = target + 1 < starts.count ? starts[target + 1] - 1 : text.count
        let across = goal ?? text[starts[line]..<cursor].reduce(0) { $0 + width(of: $1) }
        var destination = starts[target]
        var x = 0.0
        while destination < end {
            let step = width(of: text[destination])
            // Past the middle of a character the cursor goes after it.
            if x + step / 2 > across { break }
            x += step
            destination += 1
        }
        let span = text[min(cursor, destination)..<max(cursor, destination)]
        let units = span.reduce(0) { $0 + $1.utf16.count }
        return destination < cursor ? -units : units
    }

    /// How far across its line the cursor is after `before`, for `goal`.
    static func across(before: String, after: String, lineWidth: Double) -> Double {
        let text = Array(before + after)
        let cursor = text.count - min(after.count, text.count)
        let start = lineStarts(of: text, lineWidth: lineWidth).last { $0 <= cursor } ?? 0
        return text[start..<cursor].reduce(0) { $0 + width(of: $1) }
    }

    /// A character's width in the system font at 17 pt, which most hosts set text in. Only the
    /// proportions matter. ASCII is measured; the rest is a letter's or an emoji's typical width.
    private static func width(of character: Character) -> Double {
        if let ascii = character.asciiValue, ascii >= 32, ascii < 127 { return asciiWidths[Int(ascii) - 32] }
        let isEmoji = character.unicodeScalars.contains { $0.properties.isEmojiPresentation || $0.value == 0xFE0F }
        return isEmoji ? 23 : 9.5
    }

    private static let asciiWidths: [Double] = [
        4.3, 4.9, 7.7, 10.3, 10.3, 15.3, 11.7, 4.6, 6.1, 6.1, 7.6, 10.3, 4.6, 7.6, 4.6, 4.7,
        10.3, 7.5, 9.8, 10.2, 10.5, 10.1, 10.4, 9.2, 10.4, 10.4, 4.6, 4.6, 10.3, 10.3, 10.3, 8.3,
        15.2, 11.0, 10.7, 11.7, 11.9, 9.7, 9.3, 12.3, 12.2, 4.1, 8.7, 10.8, 9.2, 14.4, 12.2, 12.7,
        10.4, 12.7, 10.7, 10.4, 10.3, 12.1, 11.0, 16.0, 11.1, 10.7, 10.8, 6.1, 4.7, 6.1, 10.3, 9.5,
        8.1, 8.9, 10.0, 9.1, 10.0, 9.3, 5.7, 9.9, 9.6, 3.8, 3.8, 8.8, 3.9, 14.4, 9.5, 9.6,
        9.9, 9.9, 6.0, 8.5, 5.7, 9.5, 8.8, 12.7, 8.5, 8.8, 8.7, 6.1, 4.0, 6.1, 10.3,
    ]

    /// The index of each line's first character: 0, the character after every line break, and the
    /// places a paragraph wider than `lineWidth` wraps. Counting letters instead was wrong about
    /// six times in ten: "illicit" is half as wide as "mammoth".
    private static func lineStarts(of text: [Character], lineWidth: Double) -> [Int] {
        var starts = [0]
        var lastSpace: Int?
        // How far across the line the text has come, and how much of that is after its last space.
        var x = 0.0
        var afterSpace = 0.0
        for (index, character) in text.enumerated() {
            if character.isNewline {
                starts.append(index + 1)
                lastSpace = nil
                x = 0
                continue
            }
            // Spaces hang past the edge, as they do in a text view; a letter past it wraps.
            let step = width(of: character)
            if !character.isWhitespace, x + step > lineWidth, index > starts[starts.count - 1] {
                starts.append(lastSpace.map { $0 + 1 } ?? index)
                x = lastSpace == nil ? 0 : afterSpace
                lastSpace = nil
            }
            x += step
            afterSpace += step
            if character.isWhitespace {
                lastSpace = index
                afterSpace = 0
            }
        }
        return starts
    }
}

/// The cursor during one hold of the space-bar trackpad. The host answers a cursor move late (its
/// text around the cursor is stale for about a tenth of a second), and nothing is typed while the
/// finger moves, so the text is read once when the trackpad starts and the cursor is followed in
/// that copy. Moves are whole characters, so the cursor never stops inside an emoji.
public struct TrackpadCursor: Sendable {
    private let text: [Character]
    private var index: Int
    private let lineWidth: Double
    /// How far across the line the cursor was when it last moved sideways, so going through a short
    /// line and on does not lose the place.
    private var goal: Double?
    /// The cursor went past the text the host showed; read it again before the next move.
    public private(set) var isStale = false

    /// `lineWidth` is the guessed width of the host's text in points at 17 pt.
    public init(before: String, after: String, lineWidth: Double) {
        text = Array(before) + Array(after)
        index = before.count
        self.lineWidth = lineWidth
    }

    /// The UTF-16 offset for `count` characters sideways (negative is left). Past the end of the
    /// known text each character counts as one unit: the host may have more than it showed.
    public mutating func move(characters count: Int) -> Int {
        goal = nil
        let target = index + count
        let destination = min(max(target, 0), text.count)
        if target != destination { isStale = true }
        return travel(to: destination) + (target - destination)
    }

    /// The UTF-16 offset for `count` lines (negative is up). With the cursor at the very start or
    /// end of the known text it is one step over that edge, which crosses the line break a host
    /// may stop its text at.
    public mutating func move(lines count: Int) -> Int {
        let before = String(text[..<index])
        let after = String(text[index...])
        let across = goal ?? CursorLines.across(before: before, after: after, lineWidth: lineWidth)
        goal = across
        let units = CursorLines.offset(
            lines: count, before: before, after: after, lineWidth: lineWidth, goal: across)
        guard units != 0 else {
            guard count < 0 ? index == 0 : index == text.count else { return 0 }
            isStale = true
            return count.signum()
        }
        var remaining = abs(units)
        while remaining > 0, units < 0 ? index > 0 : index < text.count {
            if units < 0 { index -= 1 }
            remaining -= text[index].utf16.count
            if units > 0 { index += 1 }
        }
        return units
    }

    private mutating func travel(to destination: Int) -> Int {
        let units = text[min(index, destination)..<max(index, destination)].reduce(0) { $0 + $1.utf16.count }
        defer { index = destination }
        return destination < index ? -units : units
    }
}
