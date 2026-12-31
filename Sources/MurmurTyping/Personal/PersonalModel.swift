import Foundation

/// What the keyboard has learned from its owner: the words they write, how often, and what they
/// write next. It holds words and counts and never a sentence, and it lives in one file on the phone.
/// Murmur sends it nowhere; the phone's own backup includes it.
///
/// Counts fade with a half-life of 45 days, so a word stops counting some time after it stops being
/// used. A value type with no clock and no file of its own: the caller passes days and stores it.
public struct PersonalModel: Codable, Equatable, Sendable {
    /// How often something was written, faded to `day`.
    struct Stat: Codable, Equatable, Sendable {
        var count: Double
        var day: Int
        /// On how many different days it was written.
        var days = 1
        /// The owner wrote it by hand at least once. Missing where only dictations were counted, and in
        /// files from before 2026-12-31, which did not tell the two apart.
        var typed: Bool?

        // There are thousands of these in the file.
        enum CodingKeys: String, CodingKey {
            case count = "c"
            case day = "d"
            case days = "n"
            case typed = "t"
        }

        func faded(to today: Int) -> Double {
            count * pow(0.5, Double(max(today - day, 0)) / PersonalModel.halfLifeDays)
        }

        mutating func add(_ weight: Double, on today: Int) {
            count = faded(to: today) + weight
            if today > day { days += 1 }
            day = max(day, today)
        }
    }

    /// One word that has followed the words before the cursor.
    public struct Follower: Equatable, Sendable {
        public let word: String
        /// Faded count, and its share of everything written after the same words.
        public let count: Double
        public let share: Double
        /// How many words before it were matched: 2 for a phrase, 1 for a pair.
        public let depth: Int
    }

    static let halfLifeDays = 45.0
    /// A word the list lacks is taken for a word, and no longer corrected, once it was written this
    /// often on this many different days. One slip typed twice in a message must not become a word.
    static let knownCount = 3.5
    static let knownDays = 2
    /// What putting a word back by hand counts for: enough on its own, until it has faded to
    /// `keptFloor`, about five months after its last use.
    static let keptWeight = 5.0
    static let keptFloor = 0.5
    static let wordLimit = 5000
    static let contextLimit = 10000
    /// Pairs decide the size of the file and the memory: without limits a year of writing took 50 MB.
    static let followerLimit = 20
    static let pairLimit = 20000
    static let longestWord = 24

    /// By folded word (lowercase, straight apostrophe).
    private(set) var words: [String: Stat] = [:]
    /// By the one or two folded words before, separated by a space.
    private(set) var followers: [String: [String: Stat]] = [:]
    /// The spelling of a word that is not written in plain lowercase ("iPhone").
    private(set) var spellings: [String: String] = [:]
    /// Words the owner put back after a correction, or chose as typed.
    private(set) var kept: Set<String> = []
    /// What the voice model hears wrong, by what it writes, with the words the owner put there.
    var heard: [String: [String: Stat]] = [:]
    /// Words the owner put back when one of theirs that sounds alike was written instead.
    var leftAlone: Set<String> = []
    /// How many words stand under all the contexts together. Not stored.
    private(set) var pairCount = 0
    /// The starting counts that came with the build have been taken in.
    public var isSeeded = false
    /// The erase that made this model empty, so it is done once.
    public var erasedAt: Date?

    public init() {}

    private enum CodingKeys: String, CodingKey { case words, followers, spellings, kept, heard, leftAlone, isSeeded, erasedAt }

    /// Every field may be missing, so a file from an older build is still read.
    public init(from decoder: any Decoder) throws {
        let file = try decoder.container(keyedBy: CodingKeys.self)
        words = try file.decodeIfPresent([String: Stat].self, forKey: .words) ?? [:]
        followers = try file.decodeIfPresent([String: [String: Stat]].self, forKey: .followers) ?? [:]
        spellings = try file.decodeIfPresent([String: String].self, forKey: .spellings) ?? [:]
        kept = try file.decodeIfPresent(Set<String>.self, forKey: .kept) ?? []
        heard = try file.decodeIfPresent([String: [String: Stat]].self, forKey: .heard) ?? [:]
        leftAlone = try file.decodeIfPresent(Set<String>.self, forKey: .leftAlone) ?? []
        isSeeded = try file.decodeIfPresent(Bool.self, forKey: .isSeeded) ?? false
        erasedAt = try file.decodeIfPresent(Date.self, forKey: .erasedAt)
        pairCount = followers.values.reduce(0) { $0 + $1.count }
    }

    /// A day number, for `learn` and the readers. Days change at the owner's midnight.
    public static func day(of date: Date) -> Int {
        let local = date.timeIntervalSinceReferenceDate + Double(TimeZone.current.secondsFromGMT(for: date))
        return Int((local / 86400).rounded(.down))
    }

    public var isEmpty: Bool { words.isEmpty && kept.isEmpty }
    public var wordCount: Int { words.count }

    // MARK: - Learning

    /// Counts `word`, written after `previous` (the words before it in the same sentence, nearest
    /// last). Returns whether something that was not a word until now has become one.
    @discardableResult
    public mutating func learn(
        _ word: String, after previous: [String] = [], on day: Int, weight: Double = 1, byHand: Bool = true
    ) -> Bool {
        guard Self.isLearnable(word) else { return false }
        let key = UserLexicon.fold(word)
        let was = isKnown(key, on: day)
        noteSpelling(word, key: key)
        if words[key] == nil { words[key] = Stat(count: weight, day: day) } else { words[key]?.add(weight, on: day) }
        if byHand { words[key]?.typed = true }
        for context in Self.contexts(previous) {
            if followers[context]?[key] == nil {
                followers[context, default: [:]][key] = Stat(count: weight, day: day)
                pairCount += 1
                dropFaintest(of: context, keeping: key, on: day)
            } else {
                followers[context]?[key]?.add(weight, on: day)
            }
        }
        trim(on: day)
        return !was && isKnown(key, on: day)
    }

    /// The owner wants this word as it is.
    public mutating func keep(_ word: String, on day: Int) {
        guard Self.isLearnable(word) else { return }
        kept.insert(UserLexicon.fold(word))
        learn(word, on: day, weight: Self.keptWeight)
    }

    /// Takes one use back, the word and what it followed: the keyboard changed it after it was counted.
    public mutating func unlearn(_ word: String, after previous: [String] = [], on day: Int) {
        let key = UserLexicon.fold(word)
        for context in Self.contexts(previous) {
            guard let stat = followers[context]?[key] else { continue }
            if stat.faded(to: day) - 1 < 0.01 {
                followers[context]?[key] = nil
                pairCount -= 1
                if followers[context]?.isEmpty == true { followers[context] = nil }
            } else {
                followers[context]?[key]?.add(-1, on: stat.day)
            }
        }
        guard let stat = words[key] else { return }
        let left = stat.faded(to: day) - 1
        if left < 0.01 {
            words[key] = nil
            spellings[key] = nil
            kept.remove(key)
        } else {
            words[key]?.add(-1, on: stat.day)
        }
    }

    /// Counts every word of a text that is finished: a dictation. With `isInList`, a word that the list
    /// lacks counts only if the owner has written it by hand: a voice model that hears the same wrong word
    /// every day must not make it one of theirs. Nor does a word count that `isSpelledForThem` names: one
    /// whose spelling Murmur chose, which says nothing about how the owner writes it.
    public mutating func fold(
        _ text: String, on day: Int, isInList: ((String) -> Bool)? = nil, isSpelledForThem: (String) -> Bool = { _ in false }
    ) {
        for sentence in Self.sentences(of: text) {
            for (index, word) in sentence.enumerated() {
                let key = UserLexicon.fold(word)
                if isSpelledForThem(key) { continue }
                if let isInList, !isInList(key), words[key]?.typed != true, !isKnown(key, on: day) { continue }
                learn(word, after: Array(sentence[max(index - 2, 0)..<index]), on: day, byHand: false)
            }
        }
    }

    /// The last word of `text`, with up to two before it in its sentence. Nil when `text` ends in
    /// something else, a space or a mark included: that word was counted when the mark was typed.
    public static func lastWord(of text: String) -> (word: String, previous: [String])? {
        guard text.last?.isLetter == true else { return nil }
        // A number, an address or an emoji at the end is no word, and the one before it was counted.
        let tail = String(text.suffix(120))
        guard let token = tail.split(whereSeparator: \.isWhitespace).last,
            let own = sentences(of: String(token)).last?.last,
            let last = sentences(of: tail).last, let word = last.last, word == own
        else { return nil }
        return (word, Array(last.dropLast().suffix(2)))
    }

    /// The words of each sentence. A digit, an address or any mark but an apostrophe breaks the
    /// chain, so "5pm" or a password with a digit in it leaves nothing behind.
    static func sentences(of text: String) -> [[String]] {
        var result: [[String]] = [[]]
        for token in text.split(whereSeparator: \.isWhitespace) {
            var body = token
            while let first = body.first, "\"“‘('[".contains(first) { body.removeFirst() }
            var ends = false
            while let last = body.last, !last.isLetter, !last.isNumber {
                if !"\"”’')]".contains(last) { ends = true }
                body.removeLast()
            }
            if isLearnable(String(body)) {
                result[result.count - 1].append(String(body))
            } else {
                ends = true
            }
            if ends, result.last?.isEmpty == false { result.append([]) }
        }
        return result.filter { !$0.isEmpty }
    }

    /// Letters with apostrophes inside, and no longer than a word is.
    static func isLearnable(_ word: String) -> Bool {
        guard let first = word.first, first.isLetter, word.count <= longestWord else { return false }
        // Single letters are spelled out ("x y z") far more often than they are words.
        if word.count == 1 { return "aAiI".contains(first) }
        return word.allSatisfy { $0.isLetter || $0 == "'" || $0 == "’" }
    }

    // MARK: - Reading

    /// Whether `word` counts as a word though the word list may lack it.
    public func isKnown(_ word: String, on day: Int) -> Bool {
        let key = UserLexicon.fold(word)
        guard let stat = words[key] else { return false }
        if kept.contains(key), stat.faded(to: day) >= Self.keptFloor { return true }
        return stat.days >= Self.knownDays && stat.faded(to: day) >= Self.knownCount
    }

    /// The owner's own words that `isInList` lacks, as they spell them: the ones put back by hand
    /// first, then the likeliest. The decoders visit each one, so there is a limit.
    public func ownWords(on day: Int, limit: Int = 300, isInList: (String) -> Bool) -> [String] {
        words.filter { isKnown($0.key, on: day) && !isInList($0.key) }
            .sorted {
                let (first, second) = (kept.contains($0.key), kept.contains($1.key))
                if first != second { return first }
                return ($1.value.faded(to: day), $0.key) < ($0.value.faded(to: day), $1.key)
            }
            .prefix(limit).map { spellings[$0.key] ?? $0.key }
    }

    /// How much likelier each word is for this owner than for anyone, in nats, for words of the list
    /// (`frequency` gives a word's share of all writing, nil for a word the list lacks). A word they
    /// write often is read into a doubtful tap or swipe more readily; it is not protected. The words
    /// written for one another ("their", "there") get nothing: any lean between them would be weighed
    /// against the sentence, and "their" would stay where "there" is meant.
    public func familiarity(on day: Int, frequency: (String) -> Double?) -> [String: Double] {
        let total = words.values.reduce(0) { $0 + $1.faded(to: day) }
        guard total > 0 else { return [:] }
        var result: [String: Double] = [:]
        for (word, stat) in words {
            let count = stat.faded(to: day)
            guard count >= 2, MixedUpWords.alternatives(to: word).isEmpty, let general = frequency(word), general > 0 else { continue }
            // A thin history says little: it is weighed as if 2,000 more words had been written.
            let own = count / (total + 2000)
            let bonus = min(log(1 + Self.ownShare * own / general), Self.mostFamiliar)
            if bonus > 0.05 { result[word] = bonus }
        }
        return result
    }

    static let ownShare = 0.3
    /// The most it adds. At 1.5 clean taps of a rare word lost to a familiar one ("coder" to "code").
    static let mostFamiliar = 0.7

    /// What the owner has written after these words, likeliest first. The two words before are used
    /// when they have been seen twice, and the last word alone otherwise.
    public func next(after previous: [String], on day: Int) -> [Follower] {
        for context in Self.contexts(previous) {
            guard let found = followers[context] else { continue }
            let counts = found.mapValues { $0.faded(to: day) }
            let total = counts.values.reduce(0, +)
            guard total >= 1.5 else { continue }
            let depth = context.contains(" ") ? 2 : 1
            return counts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }
                .map { Follower(word: $0.key, count: $0.value, share: $0.value / total, depth: depth) }
        }
        return []
    }

    /// The owner's words that start with `prefix`, most used first.
    public func completions(of prefix: String, on day: Int, limit: Int = 3) -> [String] {
        words.filter { $0.key.count > prefix.count && $0.key.hasPrefix(prefix) && isKnown($0.key, on: day) }
            .sorted { ($1.value.faded(to: day), $0.key) < ($0.value.faded(to: day), $1.key) }
            .prefix(limit).map(\.key)
    }

    /// The word as the owner spells it.
    public func spelling(of word: String) -> String { spellings[word] ?? word }

    // MARK: - Housekeeping

    /// The contexts a word is filed under, the longer first.
    private static func contexts(_ previous: [String]) -> [String] {
        let words = previous.suffix(2).map(UserLexicon.fold)
        guard let last = words.last else { return [] }
        return words.count == 2 ? [words.joined(separator: " "), last] : [last]
    }

    /// A word written in lowercase is a lowercase word from then on: the capital was a sentence
    /// start. One with a capital inside it ("iPhone", "NUS") keeps the newest such spelling, but all
    /// capitals on a word known in lowercase are a raised voice. Called before the word is counted.
    private mutating func noteSpelling(_ word: String, key: String) {
        let straight = word.replacingOccurrences(of: "’", with: "'")
        if straight == key {
            spellings[key] = nil
        } else if straight.dropFirst() != key.dropFirst() {
            let isShouted = straight == straight.uppercased() && words[key] != nil && spellings[key] == nil
            if !isShouted { spellings[key] = straight }
        }
    }

    /// Keeps the words under one context to `followerLimit`; the newest one stays.
    private mutating func dropFaintest(of context: String, keeping key: String, on day: Int) {
        while let found = followers[context], found.count > Self.followerLimit,
            let faintest = found.filter({ $0.key != key }).min(by: {
                ($0.value.faded(to: day), $0.key) < ($1.value.faded(to: day), $1.key)
            })
        {
            followers[context]?[faintest.key] = nil
            pairCount -= 1
        }
    }

    /// Drops the faintest tenth when a table is full, so it does not happen at every word.
    private mutating func trim(on day: Int) {
        if words.count > Self.wordLimit {
            kept = kept.filter { (words[$0]?.faded(to: day) ?? 0) >= Self.keptFloor }
            let faint = words.filter { !kept.contains($0.key) }.sorted { $0.value.faded(to: day) < $1.value.faded(to: day) }
            for (word, _) in faint.prefix(Self.wordLimit / 10) {
                words[word] = nil
                spellings[word] = nil
            }
        }
        if followers.count > Self.contextLimit || pairCount > Self.pairLimit {
            let faint = followers.mapValues { $0.values.map { $0.faded(to: day) }.max() ?? 0 }.sorted { $0.value < $1.value }
            for (context, _) in faint.prefix(max(followers.count / 10, 1)) {
                pairCount -= followers[context]?.count ?? 0
                followers[context] = nil
            }
        }
    }
}

/// Where the keyboard may learn: plain writing. Never a password field, an address, a search or a
/// number, not a field that turned autocorrection off, which is how apps mark names and codes, and
/// not one that says what it holds (`textContentType`: a user name, a one-time code, a card).
public enum TypingLearningPolicy {
    public static func allows(_ field: FieldTraits) -> Bool {
        guard !field.isSecure, field.autocorrectionAllowed, !field.namesItsContent, field.returnKeyTitle != "search"
        else { return false }
        switch field.keyboardKind {
        case .default, .social: return true
        default: return false
        }
    }
}
