import CoreGraphics
import Foundation
import os

// The pure state behind the keyboard's autocorrect. `TypingController` (UIKit) keeps one value of
// each type here and calls them as keys land: `WordTapTracker` collects the taps of the word being
// typed, `Autocorrector` decodes them when a word ends, `UndoOffer` remembers a replacement so
// delete can offer it back, and `NextLetterBiasCache` feeds the touch engine's hit tester. None of
// it imports UIKit, so each rule is checked on the Mac.

// MARK: - The word at the cursor

/// The word that ends at the cursor, read from the text before it.
public struct WordAtCursor: Equatable, Sendable {
    /// The word as it stands in the field: letters and apostrophes with their capitals.
    public let text: String
    /// Everything before the word, which gives its place in the sentence and the word before it.
    public let textBeforeWord: String
    /// The folded word before this one, when the bigram may use it (see
    /// `SuggestionEngine.previousWord(beforeWordAt:)`).
    public let previous: String?
    public let position: SentencePosition

    /// Lowercase with straight apostrophes, the form the model keys words by.
    public var folded: String { UserLexicon.fold(text) }

    /// What may stand directly before a word that autocorrect is allowed to touch: the start of
    /// the text, whitespace, or an opening mark. A word that follows a digit, `@`, `#`, `/`, `.`,
    /// `-` or `_` is part of something that is not prose (a handle, a path, a compound).
    static let openingMarks: Set<Character> = [
        "(", "[", "{", "\u{201C}", "\u{2018}", "\"", "'", "\u{2019}", "\u{2014}", "\u{2013}",
        // Marks that end a word, when the space after them was left out.
        ",", ";", "!", "?", "\u{2026}", ")",
    ]

    /// Whether prose may start again right after `text`: after a space or an opening mark, an
    /// emoji, or the hyphen of a compound ("well-knwon", but not "--flag").
    static func startsWord(after text: String) -> Bool {
        guard let boundary = text.last else { return true }
        if boundary.isWhitespace || openingMarks.contains(boundary) { return true }
        if boundary == "-" { return text.dropLast().last?.isLetter == true }
        return boundary.unicodeScalars.contains { $0.properties.isEmojiPresentation || $0.value == 0xFE0F }
    }

    /// The letters and apostrophes right before the end of `text`, without apostrophes that open
    /// the word (a single quote in front is not part of it). Empty when the text does not end in
    /// a letter or an apostrophe.
    public static func trailingWord(of text: String) -> String {
        var start = text.endIndex
        while start > text.startIndex {
            let before = text.index(before: start)
            let character = text[before]
            guard character.isLetter || character == "'" || character == "\u{2019}" else { break }
            start = before
        }
        while start < text.endIndex, text[start] == "'" || text[start] == "\u{2019}" {
            start = text.index(after: start)
        }
        return String(text[start...])
    }

    /// The word the text ends with, when autocorrect may consider it: it has a letter and sits
    /// after the start of the text, whitespace or an opening mark.
    public static func ending(textBefore text: String) -> WordAtCursor? {
        let word = trailingWord(of: text)
        guard !word.isEmpty, word.contains(where: \.isLetter) else { return nil }
        let head = String(text.dropLast(word.count))
        guard startsWord(after: head) else { return nil }
        return WordAtCursor(
            text: word, textBeforeWord: head,
            previous: SuggestionEngine.previousWord(beforeWordAt: head),
            position: SentencePosition.of(textBeforeWord: head))
    }
}

// MARK: - Taps of the current word

/// The word being typed: the taps of its letters, and the text the keyboard knows it left before the
/// cursor. The controller adds a tap for each letter the engine inserts, takes letters back for a
/// delete, and calls `settle` whenever it knows the whole text. The taps are checked against the field
/// before they are used (`taps(matching:)`).
///
/// The text is kept because a host reports its own a moment after an edit, and a fast typist's next key
/// is already in by then. A report that is one of the last few states of the text is late, and the
/// newest state stands for it (`caughtUp`); any other report is a change made by the host. Only whole
/// states are compared: guessing from the letters alone took "ay", typed again after deleting back
/// into "away", for a word of its own (2026-12-30).
public struct WordTapTracker: Equatable, Sendable {
    /// The most taps kept. A longer word is not decoded (`TapDecoder.Configuration.maxTaps` is 20)
    /// and the tracker stops growing, so its letters no longer equal the word and it matches nothing.
    public static let capacity = 32

    public private(set) var taps: [WordTap] = []
    /// The letters that have taps, as the keys produced them (capitals included).
    public private(set) var typed = ""
    /// The text before the word, nil while the keyboard does not know what stands before the cursor.
    public private(set) var wordStart: String?
    /// The word's letters before `typed`: they were there already, and have no taps.
    public private(set) var lead = ""
    /// The word (or a shortcut's last mark) was typed by hand, or a letter of it deleted. A word that was dictated, pasted, swiped,
    /// tapped in the strip or simply already there is as its owner wants it, and is not corrected.
    public private(set) var isTouched = false
    /// The last texts before the cursor, newest last, empty while the text is unknown.
    private var states: [String] = []

    public init() {}

    public var isEmpty: Bool { taps.isEmpty }

    /// The word as far as it is known.
    public var letters: String { lead + typed }

    /// The text before the cursor as this keyboard left it.
    public var text: String? { wordStart.map { $0 + lead + typed } }

    /// The text before the cursor is `text`. `touched` says its last word was typed by hand.
    public mutating func settle(on text: String, touched: Bool = false) {
        let text = String(text.suffix(Self.textLimit))
        let word = WordAtCursor.trailingWord(of: text)
        wordStart = String(text.dropLast(word.count))
        lead = word
        typed = ""
        taps = []
        isTouched = touched
        noteState()
    }

    /// The field reads `text` and has had time to report every key: it is right, whatever was
    /// expected. The word's taps stay while they still are its letters or its ending.
    public mutating func resync(with text: String) {
        guard text.suffix(Self.textLimit) != self.text.map({ $0[...] }) else { return }
        let word = WordAtCursor.trailingWord(of: text)
        let isSame = UserLexicon.fold(word) == UserLexicon.fold(letters)
        let keepsTaps = !typed.isEmpty && word.hasSuffix(typed)
        let (oldTaps, oldTyped, wasTouched) = (taps, typed, isTouched)
        states = []
        settle(on: text, touched: wasTouched && (isSame || keepsTaps))
        guard keepsTaps else { return }
        lead = String(word.dropLast(oldTyped.count))
        (taps, typed) = (oldTaps, oldTyped)
    }

    /// Adds one letter and where the finger lifted. `letter` is one character as typed; the key
    /// recorded for the decoder is its lowercase form, the letters page's key.
    public mutating func append(letter: String, at point: CGPoint) {
        guard taps.count < Self.capacity else {
            forgetText()
            return
        }
        typed += letter
        taps.append(WordTap(point: point, key: .character(letter.lowercased())))
        isTouched = true
        noteState()
    }

    /// Something other than a tapped letter was typed: a digit, a mark, an accent, an emoji.
    public mutating func insert(_ inserted: String, touched: Bool = true) {
        guard let text else {
            reset()
            return
        }
        settle(on: text + inserted, touched: touched)
    }

    /// Takes back the last `count` characters, for a delete. Deleting past the word's taps goes into
    /// letters that have none, or into the word before.
    public mutating func dropLast(_ count: Int) {
        guard count > 0 else { return }
        if count <= typed.count {
            taps.removeLast(count)
            typed.removeLast(count)
            if letters.isEmpty { isTouched = false }
            noteState()
            return
        }
        guard let text, text.count >= count else {
            reset()
            return
        }
        // Cutting into a word is work on that word; taking a space or a mark off its end is not.
        let first = text[text.index(text.endIndex, offsetBy: -count)]
        settle(on: String(text.dropLast(count)), touched: isTouched && count < letters.count || first.isLetter)
    }

    /// Nothing is known any more: neither the word nor the text before it.
    public mutating func reset() {
        self = WordTapTracker()
    }

    /// What stands before the word is not known any more, only the letters just typed. They are used
    /// again when the field reports a word that is exactly them.
    public mutating func forgetText() {
        wordStart = nil
        lead = ""
        states = []
    }

    private mutating func noteState() {
        guard let text, text != states.last else { return }
        states.append(text)
        if states.count > Self.stateLimit { states.removeFirst(states.count - Self.stateLimit) }
    }

    /// The taps, when they are exactly the letters of `word`.
    public func taps(matching word: String) -> [WordTap]? {
        !taps.isEmpty && typed == word ? taps : nil
    }

    /// The text before the cursor as this keyboard left it, when `textBefore` is that text or an older
    /// state of it. Nil when it is neither, so the host changed it, and nil when the keyboard does not
    /// know its text and `textBefore` does not end in the letters just typed. The caller asks only
    /// within `hostLag` of its last edit: later, `resync` believes the host.
    public func caughtUp(_ textBefore: String) -> String? {
        guard let text else {
            return !typed.isEmpty && WordAtCursor.trailingWord(of: textBefore) == typed ? textBefore : nil
        }
        // Some hosts report only the line the cursor is on, so lines are what is compared.
        let line = Self.lastLine(of: textBefore)
        if states.reversed().contains(where: { Self.agree(line, Self.lastLine(of: $0)) }) { return text }
        if let rebuilt = changedFurtherBack(line, text: text) { return rebuilt }
        // The host changed something further back, but the word it reports is the word being typed, whole:
        // its letters can be replaced, which is all a correction does.
        return !typed.isEmpty && letters.count > 1 && WordAtCursor.trailingWord(of: textBefore) == letters ? textBefore : nil
    }

    /// The app changed its text further back (it made one dash of two) and its report is late as well: the
    /// report ends as one of the known texts did, and what was typed since is what the newest text has
    /// after the place where the two part. Nil unless a long end agrees and nothing before it moved since.
    private func changedFurtherBack(_ line: Substring, text: String) -> String? {
        let newest = Self.lastLine(of: text)
        for state in states.reversed() {
            let known = Self.lastLine(of: state)
            let end = zip(line.reversed(), known.reversed()).prefix { $0 == $1 }.count
            guard end >= Self.shortestTail, newest.hasPrefix(known.dropLast(end)) else { continue }
            return String(line.dropLast(end) + newest.dropFirst(known.count - end))
        }
        return nil
    }

    /// Whether two views of the text before the cursor are of the same text. A host may show only the
    /// last sentence, or a window that slides, so one may be the end of the other: a long end, or one
    /// that starts where a word does.
    private static func agree(_ a: Substring, _ b: Substring) -> Bool {
        if a == b { return true }
        let (long, short) = a.count > b.count ? (a, b) : (b, a)
        guard !short.isEmpty, long.hasSuffix(short) else { return false }
        return short.count >= shortestTail || long.dropLast(short.count).last?.isWhitespace == true
    }

    private static func lastLine(of text: String) -> Substring {
        guard let end = text.lastIndex(where: \.isNewline) else { return text[...] }
        return text[text.index(after: end)...]
    }

    /// How long after an edit a host's report may still be behind, in seconds. The context was stale
    /// for about 0.1 s after a cursor move on the owner's phone.
    public static let hostLag = 0.3
    /// How many states are kept: the keys a fast typist presses within `hostLag`, and among them a
    /// correction of two long words, which is a state for every letter it deletes.
    private static let stateLimit = 40
    /// How much of two views has to agree when one starts in the middle of a word of the other.
    private static let shortestTail = 12
    /// How much text is kept: more than the 400 characters the strip and autocorrect read.
    static let textLimit = 600
}

// MARK: - Autocorrector

/// The decoder, the policy and the owner's words together: what the keyboard knows when a word
/// ends or while it is being typed.
public struct Autocorrector: Sendable {
    /// The answer for the word at the cursor.
    public struct Evaluation: Sendable {
        public let word: WordAtCursor
        public let decoding: TapDecoder.Decoding
        public let decision: AutocorrectDecision

        /// The replacement to type, when the decision is to replace.
        public var replacement: Replacement? {
            if case .replace(let replacement) = decision { return replacement }
            return nil
        }

        /// What the strip offers in its centre cell while the word is still being typed: the
        /// replacement, unless it only extends the typed letters (a completion, which the strip's
        /// other cell already offers) and is not a contraction.
        public var stripCorrection: String? {
            guard let replacement else { return nil }
            if !replacement.isContraction, replacement.kind != .split,
                UserLexicon.fold(replacement.text).hasPrefix(word.folded)
            {
                return nil
            }
            return replacement.text
        }
    }

    public let model: TypingModel
    /// The words the owner has: Murmur dictionary terms, the system's names, kept words.
    public var lexicon: UserLexicon {
        didSet { memo = DecodeMemo() }
    }
    /// The fixes the owner refused.
    public var rejections: RejectionSet
    public var thresholds = AutocorrectPolicy.Thresholds.tuned
    /// Weight of the sentence in a swipe's score.
    var swipeWeight = Autocorrector.swipeSentenceWeight
    /// The owner's setting. Set it through `setLevel`, which also sets `thresholds` and the
    /// decoder's penalties.
    public private(set) var level = AutocorrectLevel.normal
    private(set) var decoder: TapDecoder {
        didSet { memo = DecodeMemo() }
    }
    /// Shared by copies of this value, so the reading the strip made of the last letter, off the main
    /// thread, is the one the space uses.
    private var memo = DecodeMemo()
    private var frames: [KeyFrame]

    /// - Parameter lettersFrames: the letters page's key frames in the engine's coordinates, the
    ///   same space the taps are in, whatever page the keyboard shows.
    public init(
        model: TypingModel, lettersFrames: [KeyFrame], lexicon: UserLexicon = .empty,
        rejections: RejectionSet = RejectionSet(), configuration: TapDecoder.Configuration = .tuned
    ) {
        self.model = model
        self.lexicon = lexicon
        self.rejections = rejections
        frames = lettersFrames
        decoder = TapDecoder(model: model, frames: lettersFrames, configuration: configuration)
    }

    /// New geometry: the decoder's key centres and spreads follow the width.
    public mutating func setLettersFrames(_ frames: [KeyFrame]) {
        self.frames = frames
        decoder = TapDecoder(model: model, frames: frames, configuration: decoder.configuration)
    }

    /// The owner's autocorrect level: its thresholds, and a decoder with its penalties.
    public mutating func setLevel(_ level: AutocorrectLevel) {
        guard level != self.level else { return }
        self.level = level
        thresholds = level.thresholds
        if level.configuration != decoder.configuration {
            decoder = TapDecoder(model: model, frames: frames, configuration: level.configuration)
        }
    }

    /// The owner undid a fix: refuse it for the session, and count it toward the persisted limit.
    public mutating func recordUndo(_ offer: UndoOffer) {
        rejections.recordUndo(original: offer.original, replacement: offer.replacement)
    }

    /// Decodes and judges the word at the end of `textBefore`. Nil when the text does not end in
    /// a word autocorrect may consider. Taps that do not match the word (the host changed it, or
    /// it was typed before the keyboard appeared) are replaced, where the level allows
    /// (`AutocorrectLevel.decodesWithoutTaps`), by taps on the centres of the word's keys; the
    /// taps of the word's end are kept when they still match it. Otherwise the decoder is skipped
    /// and only the contraction rule can fire, which needs no taps.
    ///
    /// `prediction` is the language model's answer for the text up to this word; one made for any
    /// other text is ignored.
    public func evaluate(
        textBefore: String, tracker: WordTapTracker, field: FieldTraits, prediction: WordPrediction? = nil
    ) -> Evaluation? {
        guard let word = WordAtCursor.ending(textBefore: textBefore) else { return nil }
        let folded = word.folded
        var decoding = TapDecoder.Decoding(typed: folded, typedID: model.id(of: folded), candidates: [])
        guard level.isOn else { return Evaluation(word: word, decoding: decoding, decision: .keep(.turnedOff)) }
        let sentence = prediction.flatMap { $0.boundary == word.textBeforeWord ? $0 : nil }
        // One tap is a single letter or a word the policy keeps whatever the decoder says.
        if AutocorrectPolicy.allows(field), let taps = taps(for: word.text, tracker: tracker), taps.count >= 2 {
            let context = WordContext(previous: word.previous.flatMap { model.id(of: $0) }, prediction: sentence)
            decoding = memo.decoding(of: taps, in: context) {
                decoder.decode(taps: taps, context: context, lexicon: lexicon)
            }
        }
        let decision = AutocorrectPolicy.decide(
            typed: word.text, decoding: decoding, field: field,
            knowledge: lexicon.knowledge(of: word.text, model: model), position: word.position,
            rejections: rejections, model: model, thresholds: thresholds, knowsSentence: sentence != nil)
        return Evaluation(word: word, decoding: decoding, decision: decision)
    }

    /// The taps to decode `word` from: the tracker's when they are the word's letters; else, when
    /// the level allows, a centre tap for each letter the tracker does not hold, followed by the
    /// tracker's own taps when they are the word's ending. Nil when the word has anything but
    /// `a` to `z` in it, which the decoder cannot read anyway.
    func taps(for word: String, tracker: WordTapTracker) -> [WordTap]? {
        if let taps = tracker.taps(matching: word) { return taps }
        guard level.decodesWithoutTaps else { return nil }
        let kept = !tracker.isEmpty && word.hasSuffix(tracker.typed) ? tracker.taps : []
        var taps: [WordTap] = []
        for letter in word.lowercased().dropLast(kept.count) {
            guard let centre = decoder.keyCentre(of: letter) else { return nil }
            taps.append(WordTap(point: centre, key: .character(String(letter))))
        }
        return taps + kept
    }
}

/// The last few decodings. A badly jumbled word is compared with the whole word list, which is too
/// slow for the main thread at the space, so it is decoded in the background as its letters land
/// (`Autocorrector.wordEnd`) and found here. A new decoder or lexicon starts an empty one.
final class DecodeMemo: Sendable {
    /// One decoding, made by whoever takes its lock first. Anyone else who wants it waits for the rest
    /// of that work instead of doing it all again, and an unfair lock lends the main thread's priority
    /// to the thread it waits for.
    private final class Entry: Sendable {
        let taps: [WordTap]
        let previous: Int?
        /// The text the language model answered for, nil without an answer.
        let boundary: String?
        let decoding = OSAllocatedUnfairLock<TapDecoder.Decoding?>(initialState: nil)

        init(taps: [WordTap], previous: Int?, boundary: String?) {
            (self.taps, self.previous, self.boundary) = (taps, previous, boundary)
        }
    }

    /// A word end can ask for two (the word before may change), before and after the sentence is known.
    private static let limit = 8
    private let entries = OSAllocatedUnfairLock(initialState: [Entry]())

    func decoding(
        of taps: [WordTap], in context: WordContext, decode: () -> TapDecoder.Decoding
    ) -> TapDecoder.Decoding {
        let boundary = context.prediction?.boundary
        let entry = entries.withLock { entries in
            if let known = entries.first(where: {
                $0.previous == context.previous && $0.boundary == boundary && $0.taps == taps
            }) {
                return known
            }
            let entry = Entry(taps: taps, previous: context.previous, boundary: boundary)
            entries = [entry] + entries.prefix(Self.limit - 1)
            return entry
        }
        return entry.decoding.withLockUnchecked { decoding in
            if let decoding { return decoding }
            let made = decode()
            decoding = made
            return made
        }
    }
}

// MARK: - Undo offer

/// A replacement the owner may take back. After autocorrect typed `replacement` and then the
/// terminator (a space or a closing mark), one delete removes only the terminator and shows the
/// original word on the strip; tapping it puts the original back with no space. Any other edit
/// ends the offer.
public struct UndoOffer: Equatable, Sendable {
    /// What the owner typed.
    public let original: String
    /// What autocorrect typed in its place, as it stands in the field.
    public let replacement: String
    /// What was typed after the replacement: a space, or one of `, . ! ? ; : )`.
    public let terminator: String
    /// The terminator was deleted: the chip shows.
    public private(set) var isShown = false

    public init(original: String, replacement: String, terminator: String) {
        self.original = original
        self.replacement = replacement
        self.terminator = terminator
    }

    /// The offer after a delete of `count` characters, or nil when the delete ends it. Only one
    /// character, right after the replacement, keeps it, and it shows the chip; a second delete,
    /// or a repeat of the first, ends it.
    public func afterDelete(count: Int) -> UndoOffer? {
        guard !isShown, count == 1 else { return nil }
        var next = self
        next.isShown = true
        return next
    }

    /// Whether the field still ends the way this offer expects: the replacement and its
    /// terminator, or the replacement alone once the terminator is gone.
    public func isConsistent(with textBefore: String) -> Bool {
        textBefore.hasSuffix(isShown ? replacement : replacement + terminator)
    }

    /// How many characters to delete to take the replacement out.
    public var restoreDeleteCount: Int { replacement.count }
}

// MARK: - Next-letter bias

/// The next-letter bias for the touch engine, cached by prefix. The controller feeds it the text
/// at each coalesced refresh (`noteText`), and asks for `logOdds` on every touch event; the
/// tables behind it (`NextLetterBias`) are built once, off the typing path, and installed when
/// ready. A touch recomputes nothing unless the prefix or the previous word changed.
public struct NextLetterBiasCache {
    /// How many times the underlying model was asked, for the tests.
    public private(set) var computations = 0

    private var bias: NextLetterBias?
    /// Whether the text at the cursor lets a bias apply: not in the middle of a word, not right
    /// after a digit or punctuation, not in a word that follows `@`, `/` and the like.
    private var allowed = false
    /// The letters of the word at the cursor as of the last `noteText`.
    private var textPrefix = ""
    private var previous: Int?
    private var cached: (prefix: String, previous: Int?, value: [String: Double])?

    public init() {}

    /// The tables are ready.
    public mutating func install(_ bias: NextLetterBias) {
        self.bias = bias
        cached = nil
    }

    public var isReady: Bool { bias != nil }

    /// Reads the text before the cursor: the word being typed and the word before it.
    /// `followedByLetter` is true when letters sit right after the cursor (a word cut in two).
    public mutating func noteText(before text: String, followedByLetter: Bool, model: TypingModel) {
        previous = nil
        textPrefix = ""
        allowed = false
        guard !followedByLetter else { return }
        let word = WordAtCursor.trailingWord(of: text)
        if word.isEmpty {
            // At a word start: after whitespace, or an empty field. Right after a mark or a digit
            // there is no word to bias.
            if let last = text.last, !last.isWhitespace { return }
            allowed = true
            previous = SuggestionEngine.previousWord(beforeWordAt: text).flatMap { model.id(of: $0) }
        } else if let ending = WordAtCursor.ending(textBefore: text) {
            allowed = true
            textPrefix = ending.folded
            previous = ending.previous.flatMap { model.id(of: $0) }
        }
    }

    /// The log-odds for the letters that may come next, or empty for no bias. The prefix is the
    /// tracker's letters when it holds any (they are current within a burst of touches), else the
    /// word at the cursor as of the last `noteText`.
    public mutating func logOdds(tracker: WordTapTracker) -> [String: Double] {
        guard let bias, allowed else { return [:] }
        let prefix = UserLexicon.fold(tracker.isEmpty ? textPrefix : tracker.letters)
        if let cached, cached.prefix == prefix, cached.previous == previous { return cached.value }
        let value = bias.logOdds(prefix: prefix, previous: previous)
        computations += 1
        cached = (prefix, previous, value)
        return value
    }
}
