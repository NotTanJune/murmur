import Foundation

/// Hindi spoken in among English, written in Roman letters. Apple's `mul-IN` transcriber hears it;
/// this says whether a transcript holds any, and writes it the way it is typed in a chat.
public enum Hinglish {
    /// Apple's multilingual Indian model. It writes Hindi in Roman letters by itself.
    public static let locale = Locale(identifier: "mul-IN")

    /// Words that no English sentence holds. One is enough.
    static let sure: Set<String> = [
        "hai", "hain", "hoon", "nahi", "nahin", "nahee", "kyun", "kyon", "kyunki", "kyonki", "kaise", "kaisa",
        "mujhe", "tujhe", "tumhe", "tumhara", "aap", "aapka", "aapko", "hamara", "humara", "hamen", "yaar", "bhai", "haan",
        "accha", "acha", "achha", "theek", "thik", "matlab", "arre", "chalo", "chaliye", "chalie", "raha", "rahe", "rahi", "karna",
        "karta", "karte", "karti", "kiya", "gaya", "lekin", "phir", "abhi", "bahut", "bohot", "thoda", "wala",
        "wali", "kuch", "kaun", "kitna", "kitne", "dekho", "jaldi", "jaao", "aaya", "pehle", "pahle",
        "yahan", "wahan", "unko", "usko", "isko", "chahiye", "sakta", "sakte", "sakti",
    ]

    /// Words that are Hindi here and could be a name or a slip alone ("Suno", a "bolo" tie, lo "mein"). They
    /// count only beside another.
    static let likely: Set<String> = [
        "kya", "kahan", "mein", "karo", "bolo", "suno", "ka", "ki", "ke", "ko", "aur", "bhi", "toh", "kab", "tum", "ye", "yeh", "wo", "woh", "tha", "thi", "kal", "aaj", "baad", "ghar", "kaam",
        "liye", "saath", "sirf", "iska", "uska", "iske", "uske", "iski", "uski", "agar", "dena", "dekh", "aao", "paas", "wale", "gayi", "gaye",
        "jaate", "jaata", "jaati", "bhej", "bolna", "jaana", "aana", "lena", "kahin", "kabhi", "zyada", "sahi", "mera", "meri", "tera", "teri",
        "tere", "bola", "magar", "karen", "hota", "hoti", "hote", "hua", "hui", "unka", "unki", "unke", "jise", "jinhe", "humne", "tumne", "maine",
        "jagah", "jahan", "pichle", "doosre", "doosri", "poora", "poori",
    ]

    /// Hindi words that English has too ("tab", "se", "bas"). They say nothing about the language: "jab
    /// the button in the other tab" is English. Those in `beside` still make up a pair with a likely one.
    static let lookalikes: Set<String> = [
        "se", "ne", "ya", "jab", "tab", "ab", "tu", "vo", "ho", "bas", "sab", "kar", "kare", "jo", "jao", "din", "hoo", "hu", "mei", "bole", "hue", "gai",
        "baar", "jaha", "deta", "isse", "usse", "hum", "koi", "mere",
    ]
    static let beside: Set<String> = ["ho", "ne", "kar", "kare", "sab", "jao", "hue", "hum", "koi", "mere"]
    /// Enough when nothing else was said.
    private static let alone: Set<String> = ["kya", "kahan", "karo", "bolo"]

    /// Names and English words that are spelled as Hindi ones are. With a capital they stay as they are.
    static let names: Set<String> = [
        "karen", "lena", "mila", "jo", "tab", "hu", "hun", "thora", "suno", "sunni", "mei",
    ]

    /// Verbs, which the transcriber capitalises at random ("Dekhte", "Jaayegi").
    private static let stems = [
        "dekh", "likh", "rakh", "kar", "jaa", "bana", "ban", "bol", "sun", "bata", "samajh", "chal", "mil", "laga", "lag", "bhej", "khol",
        "soch", "pooch", "rah", "nikal", "padh", "pahunch", "kha", "chala",
    ]
    /// Forms of the verbs whose stem is two letters. The stem itself fits names ("Jake", "Lee", "Dee").
    private static let shortVerbs: Set<String> = [
        "jata", "jate", "jati", "jaunga", "jaungi", "jayega", "jayegi", "jayenge", "dete", "deti", "dega", "degi", "denge", "dunga", "dungi",
        "leta", "lete", "leti", "lega", "legi", "lenge", "lunga", "lungi", "aata", "aate", "aati", "aaye", "aayi", "aaunga", "aaungi", "aayega",
        "aayegi", "aayenge",
    ]
    private static let endings: Set<String> = [
        "na", "ne", "ni", "ta", "te", "ti", "o", "en", "ein", "iye", "kar", "ke", "a", "e", "i", "unga", "ungi", "oonga", "oongi", "enge", "engi", "ega", "egi",
        "yega", "yegi", "yenge", "ya", "ye", "yi",
    ]

    /// Spellings of one word, the usual one in a chat first. The owner's own habit goes before it.
    /// Pairs that are two words ("hai" and "hain", "kam" and "kaam", "mein" and "main") are not here.
    static let spellings: [[String]] = [
        ["nahi", "nahin", "nahee"], ["ye", "yeh"], ["wo", "woh", "vo"], ["kyunki", "kyonki", "kyuki"], ["kyun", "kyon", "kyu"],
        ["hume", "hamen", "humein", "hame"], ["hamara", "humara"], ["hamare", "humare"], ["hamari", "humari"],
        ["hoon", "hun", "hu", "hoo"], ["pehle", "pahle"], ["theek", "thik", "thk"], ["accha", "acha", "achha", "achcha"],
        ["bahut", "bohot", "bahot"], ["chaliye", "chalie"], ["tumhe", "tumhen"], ["inhe", "inhen"],
        ["unhe", "unhen"], ["isme", "ismein", "ismen"], ["usme", "usmein", "usmen"], ["jisme", "jismein", "jismen"], ["gaye", "gae"],
        ["gayi", "gai"], ["chahiye", "chahie"], ["zyada", "jyada", "ziyada"], ["zaroorat", "jarurat", "zarurat"], ["paanch", "panch"],
        ["kuch", "kuchh"], ["thoda", "thora"], ["jaise", "jese"], ["kaise", "kese"], ["sahi", "sahee"],
    ]

    private static let groups: [String: [String]] = Dictionary(
        spellings.flatMap { group in group.map { ($0, group) } }, uniquingKeysWith: { first, _ in first })

    /// Whether `tidy` picks the spelling of `word`: seeing it in a dictation does not say the owner writes it so.
    public static func choosesSpelling(of word: String) -> Bool { groups[word.lowercased()] != nil }

    private static let known = sure.union(likely).union(lookalikes).union(groups.keys)

    /// Whether `text` holds Hindi: one word that is only Hindi, or two that are likely to be (the second
    /// may be a verb), and more of those in a long text, where two can be names or slips.
    ///
    /// The lists above are small. `isHindiWord` brings the keyboard's: 8,000 words that people write in Hindi
    /// tweets and an English word list lacks. Some of those are names and new English words ("tiktok"), so it
    /// takes two of them and a share of the text, and none that is capitalised or in `english`, which is what
    /// the English engine heard.
    public static func isIn(_ text: String, english: String = "", isHindiWord: (String) -> Bool = { _ in false }) -> Bool {
        let all = words(of: text)
        if all.count == 1, alone.contains(all[0]) { return true }
        var (seen, near): (Set<String>, Set<String>) = ([], [])
        for (index, word) in all.enumerated() {
            if sure.contains(word) { return true }
            // Chow mein and lo mein.
            if word == "mein", index > 0, ["lo", "low", "chow"].contains(all[index - 1]) { continue }
            if likely.contains(word) { seen.insert(word) }
            if beside.contains(word) || isVerb(word), !likely.contains(word), word != "banana" { near.insert(word) }
        }
        if !seen.isEmpty, seen.count + near.count >= max(2, all.count / 12) { return true }
        let agreed = Set(words(of: english))
        let written = Set(words(of: text, folded: false).filter { $0 == $0.lowercased() && $0.count > 1 })
        let found = written.subtracting(agreed).filter { isHindiWord($0) && $0 != "mein" }.count
        return found >= 2 && Double(found) >= leastShare * Double(all.count)
    }

    /// Of the words of 114 English transcripts of the owner's at most 6% are in the keyboard's Hindi list, and of
    /// 60 Hindi ones at least 14% (2026-12-31).
    private static let leastShare = 0.1

    /// The transcriber writes Hindi formally ("nahin", "yeh") and with stray capitals ("Karte").
    /// Each word takes the spelling the owner uses (`uses` says how often they wrote one), or the
    /// usual one, in lowercase. A word with a capital that is a name stays as it is: `isName` knows the
    /// owner's contacts and terms.
    public static func tidy(
        _ text: String, uses: (String) -> Double = { _ in 0 }, isName: (String) -> Bool = { _ in false }
    ) -> String {
        var result = ""
        var word = ""
        func flush() {
            guard !word.isEmpty else { return }
            let folded = word.lowercased()
            let isShouted = word.count > 1 && word == word.uppercased()
            if isShouted || word.first?.isUppercase == true && (names.contains(folded) || isName(folded)) {
                result += word
            } else if let group = groups[folded] {
                let habit = group.max { uses($0) < uses($1) }
                result += habit.flatMap { uses($0) >= 2 ? $0 : nil } ?? group[0]
            } else {
                result += known.contains(folded) || isVerb(folded) ? folded : word
            }
            word = ""
        }
        for character in text {
            if character.isLetter || character == "'" || character == "’" {
                word.append(character)
            } else {
                flush()
                result.append(character)
            }
        }
        flush()
        return result
    }

    private static func isVerb(_ word: String) -> Bool {
        shortVerbs.contains(word) || stems.contains { stem in
            guard word.hasPrefix(stem) else { return false }
            let ending = String(word.dropFirst(stem.count))
            // One vowel after a short stem is as often a name ("Kari", "Bano").
            return endings.contains(ending) && (stem.count > 3 || ending.count > 1)
        }
    }

    private static func words(of text: String, folded: Bool = true) -> [String] {
        (folded ? text.lowercased() : text).split { !($0.isLetter || $0 == "'" || $0 == "’") }.map(String.init)
    }
}
