import Foundation

/// The last few things the keyboard replaced (autocorrect, a text replacement), kept so the
/// original can be offered again wherever the cursor comes back to the replaced word, not only
/// right after the correction. The stock keyboard does this: delete back through a later word,
/// or tap into the text, and the word it changed shows its original in the strip.
public struct CorrectionHistory: Sendable, Equatable {
    public struct Entry: Equatable, Sendable {
        /// What the owner typed.
        public let original: String
        /// What went into the field in its place.
        public let replacement: String
        /// Up to `contextLength` characters of the text that preceded the replacement.
        public let before: String

        /// Whether `head` is the text this was typed after. The shorter of the two is compared, for a
        /// host that shows less of its text later. The start of a text only matches the start of a
        /// text: with nothing to compare, a message's first word matched the same word anywhere in the
        /// next messages.
        func follows(_ head: Substring) -> Bool {
            let count = min(head.count, before.count)
            return count == 0 ? head.isEmpty == before.isEmpty : head.suffix(count) == before.suffix(count)
        }
    }

    public static let capacity = 8
    public static let contextLength = 24

    /// Newest first.
    public private(set) var entries: [Entry] = []
    /// Words the owner put back after a correction, folded: left alone for as long as the field is.
    public private(set) var kept: Set<String> = []
    /// The correction the owner is deleting: what they type in its place next says whether they
    /// meant the original.
    public private(set) var reopened: Entry?

    public init() {}

    public mutating func record(original: String, replacement: String, textBeforeWord: String) {
        let entry = Entry(
            original: original, replacement: replacement, before: String(textBeforeWord.suffix(Self.contextLength)))
        entries.removeAll { $0 == entry }
        entries.insert(entry, at: 0)
        if entries.count > Self.capacity { entries.removeLast(entries.count - Self.capacity) }
    }

    /// The newest entry whose replacement is the whole word that ends `textBefore`, with no word
    /// character at the cursor's other side, and that still follows the text it was typed after.
    public func offer(textBefore: String, nextCharacter: Character?) -> Entry? {
        if let next = nextCharacter, next.isLetter || next.isNumber { return nil }
        for entry in entries where !entry.replacement.isEmpty && textBefore.hasSuffix(entry.replacement) {
            let head = textBefore.dropLast(entry.replacement.count)
            if let last = head.last, last.isLetter || last.isNumber { continue }
            if entry.follows(head) { return entry }
        }
        return nil
    }

    public mutating func remove(_ entry: Entry) {
        entries.removeAll { $0 == entry }
    }

    /// A deletion is about to happen with `textBefore` before the cursor. Deleting into a replacement
    /// opens it again; deleting anywhere else changes nothing.
    public mutating func noteDeletion(textBefore: String) {
        guard !entries.isEmpty else { return }
        var text = Substring(textBefore)
        while text.last == " " { text.removeLast() }
        if let entry = offer(textBefore: String(text), nextCharacter: nil) { reopened = entry }
    }

    /// The word in the place of the reopened one has ended.
    public mutating func closeReopened() { reopened = nil }

    /// Words a space must not correct: the kept ones, and the original of a correction being deleted.
    public var untouchable: Set<String> {
        reopened.map { kept.union([UserLexicon.fold($0.original)]) } ?? kept
    }

    /// The correction that `word`, typed again where it was corrected, undoes: the owner deleted the
    /// replacement and wrote the same thing once more, so they mean it. The same slip in the same
    /// place of another text (the first word of the next message) is only a slip.
    public func retyped(_ word: String, textBeforeWord: String) -> UndoOffer? {
        guard let entry = reopened, UserLexicon.fold(entry.original) == UserLexicon.fold(word) else { return nil }
        guard entry.follows(textBeforeWord[...]) else { return nil }
        return UndoOffer(original: entry.original, replacement: entry.replacement, terminator: "")
    }

    public mutating func keep(_ word: String) {
        kept.insert(UserLexicon.fold(word))
        entries.removeAll { UserLexicon.fold($0.original) == UserLexicon.fold(word) }
    }

    public func isKept(_ word: String) -> Bool { kept.contains(UserLexicon.fold(word)) }

    public mutating func clear() {
        entries.removeAll()
        kept.removeAll()
        reopened = nil
    }
}
