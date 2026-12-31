import Foundation

/// The emoji for one typed word, for the suggestion strip ("pizza" offers 🍕), as the stock
/// keyboard's predictions do. Far stricter than `EmojiSearch`: the strip has three cells, so an
/// emoji takes one only when the word plainly names it. The words are the CLDR names that are a
/// single word, less the ones that are ordinary verbs or mean something else in a sentence, plus
/// a short hand-written list of feelings and occasions.
public enum EmojiWord {
    /// The base emoji for `word` in any case, or nil. A plural finds its singular ("tacos").
    public static func emoji(for word: String) -> String? {
        let key = word.lowercased()
        if let found = table[key] { return found }
        guard key.count > 3, key.hasSuffix("s") else { return nil }
        return table[String(key.dropLast())]
    }

    /// The emoji for the word just finished: `text` ends with a word and one space.
    public static func emoji(afterWordIn text: String) -> String? {
        guard text.last == " " else { return nil }
        let word = text.dropLast().reversed().prefix { $0.isLetter }
        return word.isEmpty ? nil : emoji(for: String(word.reversed()))
    }

    static let table: [String: String] = {
        var table: [String: String] = [:]
        for entry in EmojiSearch.standard.entries
        where entry.name.count >= 3 && entry.name.allSatisfy({ $0.isLetter && $0.isLowercase })
            && !ordinary.contains(entry.name) && table[entry.name] == nil {
            table[entry.name] = entry.emoji
        }
        return table.merging(chosen) { _, chosen in chosen }
    }()

    /// Names that are mostly used in another sense, where an emoji would be noise.
    private static let ordinary: Set<String> = [
        "bear", "boar", "brick", "briefs", "bucket", "bug", "chains", "child", "clamp", "coin", "collision",
        "construction", "cook", "cooking", "copyright", "cricket", "customs", "cyclone", "divide", "droplet",
        "elf", "ewe", "fly", "gear", "guard", "hole", "hook", "hut", "infinity", "information", "jar", "judge",
        "keyboard", "khanda", "knot", "label", "leg", "link", "locked", "mate", "memo", "minus", "multiply", "oden",
        "package", "person", "pick", "plus", "prohibited", "ram", "registered", "ribbon", "sake", "scroll", "seal",
        "seat", "shield", "ship", "sparkler", "splatter", "station", "technologist", "thread", "unlocked",
        "videocassette", "warning", "watch", "wheel", "wing", "wireless", "wood",
    ]

    private static let chosen: [String: String] = [
        "angry": "😡", "beer": "🍺", "birthday": "🎂", "cake": "🍰", "car": "🚗", "celebrate": "🎉",
        "cheers": "🍻", "chocolate": "🍫", "christmas": "🎄", "coffee": "☕", "congrats": "🎉",
        "congratulations": "🎉", "cool": "😎", "cricket": "🏏", "cry": "😢", "crying": "😭", "donut": "🍩",
        "fire": "🔥", "flight": "✈️", "football": "⚽", "fries": "🍟", "gym": "💪", "haha": "😂", "hahaha": "😂",
        "happy": "😊", "heart": "❤️", "heartbroken": "💔", "hug": "🤗", "hungry": "😋", "idea": "💡",
        "laugh": "😂", "lmao": "🤣", "lol": "😂", "love": "❤️", "money": "💰", "moon": "🌙", "movie": "🎬",
        "music": "🎵", "noodles": "🍜", "ouch": "🤕", "party": "🎉", "phone": "📱", "plane": "✈️",
        "please": "🙏", "poop": "💩", "present": "🎁", "rain": "🌧️", "ramen": "🍜", "rice": "🍚", "sad": "😢",
        "scared": "😱", "shrug": "🤷", "sick": "🤒", "sleep": "😴", "sleepy": "😴", "smile": "😊", "snow": "❄️",
        "soccer": "⚽", "strong": "💪", "sunny": "☀️", "tea": "🍵", "thanks": "🙏", "tired": "😴", "wave": "👋",
        "wine": "🍷", "wink": "😉", "wow": "😮", "yay": "🎉", "yum": "😋", "yummy": "😋",
    ]
}
