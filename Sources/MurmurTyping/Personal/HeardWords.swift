import Foundation

/// What the owner changed in a dictation after it was typed: a word heard wrong, and the word meant.
public enum DictationEdits {
    public struct Change: Hashable, Sendable {
        /// Folded, one to three words.
        public let heard: String
        /// As the owner wrote it, one or two words.
        public let meant: String

        public init(heard: String, meant: String) {
            self.heard = heard
            self.meant = meant
        }
    }

    /// The places where `now` differs from what was dictated and the difference sounds alike. A place
    /// counts only between words that stayed (or the dictation's own end), so text typed around the
    /// dictation is not read as a change of it, and "big" made "large" is a change of mind, not of hearing.
    ///
    /// Nil when too little of the dictation is left to say: another text, or a host that shows only a part.
    public static func changes(from dictated: String, to now: String) -> [Change]? {
        let old = words(of: dictated)
        let new = words(of: now)
        guard !old.isEmpty, !new.isEmpty, old.count <= wordLimit, new.count <= 2 * wordLimit else { return nil }
        let kept = matches(old.map(UserLexicon.fold), new.map(UserLexicon.fold))
        // Little of it is left: this is another text.
        guard kept.count * 2 >= old.count || (old.count <= 3 && !kept.isEmpty) else { return nil }
        var result: [Change] = []
        for (first, second) in zip(kept, kept.dropFirst()) {
            add(old[(first.0 + 1)..<second.0], new[(first.1 + 1)..<second.1], isInside: true, to: &result)
        }
        // The first and last word of a dictation, when nothing else was in the field before or after.
        if let first = kept.first { add(old[..<first.0], new[..<first.1], isInside: false, to: &result) }
        if let last = kept.last { add(old[(last.0 + 1)...], new[(last.1 + 1)...], isInside: false, to: &result) }
        return result
    }

    /// Comparing takes time by the square of the length. A longer dictation teaches nothing.
    static let wordLimit = 400

    /// `isInside`: between two words that stayed.
    private static func add(
        _ heard: ArraySlice<String>, _ meant: ArraySlice<String>, isInside: Bool, to result: inout [Change]
    ) {
        guard (1...3).contains(heard.count), (1...2).contains(meant.count), meant.allSatisfy(PersonalModel.isLearnable) else { return }
        let from = heard.map(UserLexicon.fold).joined(separator: " ")
        let to = meant.joined(separator: " ")
        let folded = UserLexicon.fold(to)
        let isWord = heard.count == 1 && meant.count == 1
        // Half of the word is a deletion under way, or a host that cuts its text inside a word. Inside the
        // text neither is likely, and the same consonants are the same sound: "bhai I" is heard as "bhaiya".
        let isShortened = isInside && isWord && from.hasPrefix(folded) && SoundAlike.key(from) == SoundAlike.key(folded)
        guard isShortened || !from.hasPrefix(folded) && !from.hasSuffix(folded) else { return }
        guard isWord ? SoundAlike.isMisheard(from, folded) : SoundAlike.isNear(from, folded) else { return }
        let change = Change(heard: from, meant: to)
        if !result.contains(change) { result.append(change) }
    }

    private static func words(of text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).compactMap { token in
            let word = token.drop { !$0.isLetter && !$0.isNumber }
            let end = word.lastIndex { $0.isLetter || $0.isNumber }
            return end.map { String(word[...$0]) }
        }
    }

    /// The longest common run of words, as index pairs in order.
    private static func matches(_ old: [String], _ new: [String]) -> [(Int, Int)] {
        let width = new.count + 1
        var table = [Int](repeating: 0, count: (old.count + 1) * width)
        for i in stride(from: old.count - 1, through: 0, by: -1) {
            for j in stride(from: new.count - 1, through: 0, by: -1) {
                table[i * width + j] = old[i] == new[j]
                    ? table[(i + 1) * width + j + 1] + 1 : max(table[(i + 1) * width + j], table[i * width + j + 1])
            }
        }
        var (i, j) = (0, 0)
        var result: [(Int, Int)] = []
        while i < old.count, j < new.count {
            if old[i] == new[j] {
                result.append((i, j))
                (i, j) = (i + 1, j + 1)
            } else if table[(i + 1) * width + j] >= table[i * width + j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
        return result
    }
}

/// Whether two spellings could be one sound.
public enum SoundAlike {
    /// The consonants a word is heard by, with sounds that are mistaken for one another made one.
    static func key(_ word: String) -> String {
        var letters = Array(word.lowercased().filter(\.isLetter))
        var result = ""
        var index = 0
        func at(_ offset: Int) -> Character? { index + offset < letters.count ? letters[index + offset] : nil }
        letters = letters.map { $0 == "q" ? "k" : $0 == "w" ? "v" : $0 == "z" ? "s" : $0 }
        while index < letters.count {
            let letter = letters[index]
            var sound: Character? = letter
            switch letter {
            case "p" where at(1) == "h": sound = "f"; index += 1
            case "s" where at(1) == "h", "c" where at(1) == "h": sound = letter == "s" ? "x" : "c"; index += 1
            case "c": sound = at(1).map { "eiy".contains($0) } == true ? "s" : "k"
            case "x": result.append("k"); sound = "s"
            case "a", "e", "i", "o", "u": sound = index == 0 ? "a" : nil
            case "y": sound = index == 0 ? "y" : nil
            case "h": sound = index == 0 ? "h" : nil
            default: break
            }
            if let sound, result.last != sound { result.append(sound) }
            index += 1
        }
        return result
    }

    /// Sounds that are taken for one another.
    private static let pairs: Set<String> = ["bp", "dt", "gk", "fv", "mn", "bd", "cj", "sx", "cx", "bv"]

    /// Whether `second` could be what was said where the voice model wrote `first`, two single words.
    /// Tight: "Rohit" and "Rahul", "burger" and "burrito" differ by a consonant or two and are a change of
    /// mind. Nor is another ending of the same word ("dikhaunga", "dikhaungi") a mishearing.
    static func isMisheard(_ first: String, _ second: String) -> Bool {
        let vowels = "aeiou"
        if first.count == second.count, first.dropLast() == second.dropLast(), let a = first.last, let b = second.last,
            vowels.contains(a), vowels.contains(b)
        { return false }
        let (a, b) = (Array(key(first)), Array(key(second)))
        guard !a.isEmpty, !b.isEmpty, digits(first) == digits(second) else { return false }
        let apart = cost(a, b) { pairs.contains(String([$0, $1].sorted())) ? 0.5 : 1 }
        return apart < 0.25 * Double(max(a.count, b.count))
    }

    /// Near enough for a phrase heard in place of a name ("cube control"): wider, since it breaks elsewhere.
    static func isNear(_ first: String, _ second: String) -> Bool {
        let (a, b) = (key(first), key(second))
        guard let start = a.first, let other = b.first else { return false }
        let longest = max(a.count, b.count)
        let apart = distance(Array(a), Array(b))
        if start == other { return Double(apart) <= max(1, Double(longest) * 0.5) }
        return longest >= 3 && Double(apart) <= Double(longest) * 0.34
    }

    /// The same sound in another spelling: "kelpy" and "Kelpie", "yar" and "yaar". The digits must agree
    /// ("GPT4", "GPT5") and so must the ending, which is all that tells "samjhaunga" from "samjhaungi".
    static func isSame(_ first: String, _ second: String) -> Bool {
        guard first.count >= 3, second.count >= 4, key(first).count >= 2, key(first) == key(second),
            digits(first) == digits(second), ending(first) == ending(second)
        else { return false }
        return distance(Array(first), Array(second)) <= max(1, second.count / 3)
    }

    private static func digits(_ word: String) -> String { word.filter(\.isNumber) }

    /// The vowel a word ends in, empty after a consonant.
    private static func ending(_ word: String) -> String {
        let tail = String(word.lowercased().reversed().prefix { "aeiouy".contains($0) }.reversed())
        switch tail {
        case "ie", "ey", "ee", "y", "i": return "i"
        case "aa": return "a"
        case "oo", "u": return "u"
        default: return tail
        }
    }

    static func distance(_ a: [Character], _ b: [Character]) -> Int { Int(cost(a, b) { _, _ in 1 }) }

    /// Edits from `a` to `b`, a letter more or less at 1 and one for another at `swap`.
    private static func cost(_ a: [Character], _ b: [Character], swap: (Character, Character) -> Double) -> Double {
        var row = (0...b.count).map(Double.init)
        for (i, x) in a.enumerated() {
            var last = row[0]
            row[0] = Double(i + 1)
            for (j, y) in b.enumerated() {
                let next = min(row[j + 1] + 1, row[j] + 1, last + (x == y ? 0 : swap(x, y)))
                last = row[j + 1]
                row[j + 1] = next
            }
        }
        return row[b.count]
    }
}

extension PersonalModel {
    /// The owner made `change.heard` into `change.meant` in a dictation. `isOwn` says that `heard`
    /// is one of their words, which `putRight` writes in place of what sounds like it.
    public mutating func note(_ change: DictationEdits.Change, on day: Int, isOwn: Bool = false) {
        let back = UserLexicon.fold(change.meant)
        // One of the owner's words was put there and taken out again. The word that stands there now is
        // meant as it is; their own word stays right elsewhere.
        if isOwn {
            if SoundAlike.isSame(back, change.heard) { leave(back) }
            if heard[back] == nil { return }
        }
        // They undid one of these: it was not a rule.
        if let rules = heard[back], let wrong = rules.keys.first(where: { UserLexicon.fold($0) == change.heard }) {
            heard[back]?[wrong] = nil
            if heard[back]?.isEmpty == true { heard[back] = nil }
            leave(back)
            return
        }
        if isOwn { return }
        leftAlone.remove(change.heard)
        if heard[change.heard]?[change.meant] == nil {
            heard[change.heard, default: [:]][change.meant] = Stat(count: 1, day: day)
        } else {
            heard[change.heard]?[change.meant]?.add(1, on: day)
        }
        if heard.count > Self.heardLimit,
            let faintest = heard.min(by: { ($0.value.values.map { $0.faded(to: day) }.max() ?? 0) < ($1.value.values.map { $0.faded(to: day) }.max() ?? 0) })
        {
            heard[faintest.key] = nil
        }
    }

    private mutating func leave(_ word: String) {
        if leftAlone.count >= Self.heardLimit, let any = leftAlone.first { leftAlone.remove(any) }
        leftAlone.insert(word)
    }

    static let heardLimit = 500
    /// A word this common is what was said more often than not ("cloud"), so it is never replaced on
    /// the strength of a few changes. As a share of all writing.
    static let commonWord = 1e-5
    /// The list's Hindi counts come from tweets and run high ("bhaiya" at 7e-5), so a Hindi word may be this
    /// common, if the word meant sounds the same and is written `likelier` times as often ("bhai").
    static let commonHindiWord = 1e-4
    static let likelier = 10.0

    /// Puts right what the voice model is known to hear wrong. `frequency` gives a word's share of all
    /// writing, nil for a word the list lacks; `terms` are words that are certainly the owner's, and
    /// `names` (folded) others that are words though the list lacks them. `isHindi` tells the list's Hindi words.
    ///
    /// The owner's own words are never replaced. Something that is no word is replaced after one change by
    /// hand to a word of the same sound, and after two to another; a rare word, or a phrase with one in it,
    /// after two; and something that is no word and sounds like exactly one of the owner's words becomes
    /// that word.
    public func putRight(
        _ text: String, on day: Int, terms: [String] = [], names: Set<String> = [],
        isHindi: (String) -> Bool = { _ in false }, frequency: (String) -> Double?
    ) -> String {
        let own = Dictionary(
            (terms.filter { !$0.contains(" ") } + ownWords(on: day, isInList: { frequency($0) != nil }))
                .map { (UserLexicon.fold($0), $0) }, uniquingKeysWith: { first, _ in first })
        guard !heard.isEmpty || !own.isEmpty else { return text }
        let spans = Self.wordSpans(of: text)
        var result = ""
        var cursor = text.startIndex
        var index = 0
        while index < spans.count {
            var found: (count: Int, text: String)?
            for count in stride(from: min(3, spans.count - index), through: 1, by: -1) {
                // Words with anything but a space or a hyphen between them are not a phrase.
                let run = spans[index..<(index + count)]
                let joined = zip(run, run.dropFirst()).allSatisfy { text[$0.upperBound..<$1.lowerBound].allSatisfy { $0 == " " || $0 == "-" } }
                guard joined else { continue }
                let phrase = run.map { UserLexicon.fold(String(text[$0])) }
                if let meant = replacement(for: phrase, own: own, names: names, on: day, isHindi: isHindi, frequency: frequency) {
                    found = (count, meant)
                    break
                }
            }
            if let found {
                let range = spans[index].lowerBound..<spans[index + found.count - 1].upperBound
                let isCapital = text[range].first?.isUppercase == true && found.text == found.text.lowercased()
                result += text[cursor..<range.lowerBound]
                result += isCapital ? found.text.prefix(1).uppercased() + found.text.dropFirst() : found.text
                cursor = range.upperBound
                index += found.count
            } else {
                index += 1
            }
        }
        return result + text[cursor...]
    }

    private func replacement(
        for words: [String], own: [String: String], names: Set<String>, on day: Int,
        isHindi: (String) -> Bool, frequency: (String) -> Double?
    ) -> String? {
        let phrase = words.joined(separator: " ")
        guard own[phrase] == nil else { return nil }
        let isNone = words.count == 1 && !names.contains(phrase) && frequency(phrase) == nil
        // The rarest word decides: "going to" and "a lot" are what was said, "cube control" hardly.
        let share = words.map { frequency($0) ?? 0 }.min() ?? 0
        if let (meant, stat) = heard[phrase]?.max(by: { $0.value.faded(to: day) < $1.value.faded(to: day) }) {
            let uses = stat.faded(to: day)
            if isNone, uses >= 0.4, SoundAlike.isSame(phrase, UserLexicon.fold(meant)) { return meant }
            if share < Self.commonWord, uses >= 1.5 { return meant }
            let right = UserLexicon.fold(meant)
            if words.count == 1, uses >= 1.5, share < Self.commonHindiWord, let usual = frequency(right), usual >= Self.likelier * share,
                SoundAlike.key(phrase) == SoundAlike.key(right), isHindi(phrase), isHindi(right)
            { return meant }
        }
        guard isNone, !leftAlone.contains(phrase) else { return nil }
        let alike = own.filter { SoundAlike.isSame(phrase, $0.key) }
        return alike.count == 1 ? alike.first?.value : nil
    }

    private static func wordSpans(of text: String) -> [Range<String.Index>] {
        var spans: [Range<String.Index>] = []
        var start: String.Index?
        for index in text.indices {
            let character = text[index]
            let inWord = character.isLetter || character.isNumber || ((character == "'" || character == "’") && start != nil)
            if inWord {
                if start == nil { start = index }
            } else if let begin = start {
                spans.append(begin..<index)
                start = nil
            }
        }
        if let begin = start { spans.append(begin..<text.endIndex) }
        return spans
    }

    /// How often the owner wrote `word`, faded to `day`.
    public func uses(of word: String, on day: Int) -> Double { words[UserLexicon.fold(word)]?.faded(to: day) ?? 0 }
}
