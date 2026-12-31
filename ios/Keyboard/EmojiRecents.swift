import Foundation
import MurmurKit
import MurmurTyping

/// The emoji typed from the keyboard, for its Frequently Used section (`EmojiUsage` has the order). Kept in
/// the shared defaults (the App Group's on the phone) so it survives the keyboard process being recycled.
enum EmojiRecents {
    private static let key = "emojiUsage"
    /// The plain newest-first list kept until 2026-12-31.
    private static let oldKey = "emojiRecents"
    /// In the keyboard's `TypingLM` folder: the order of the owner's stock keyboard, one emoji a line,
    /// git-ignored. The favourites are its first two columns.
    private static let seedFile = "emoji-seed.txt"
    private static let seedFavourites = 8

    /// What the section shows, best first; always a full section.
    static func load() -> [String] { usage().ranked() }

    static func record(_ emoji: String) {
        var usage = usage()
        usage.record(emoji)
        store(usage)
    }

    private static func usage() -> EmojiUsage {
        if let data = MurmurEnvironment.defaults.data(forKey: key),
            let usage = try? JSONDecoder().decode(EmojiUsage.self, from: data)
        {
            return usage
        }
        // The first time: the stock keyboard's order, then what was typed here since, oldest first.
        var usage = EmojiUsage(ordered: seed(), favourites: seedFavourites)
        for emoji in (MurmurEnvironment.defaults.stringArray(forKey: oldKey) ?? []).reversed() { usage.record(emoji) }
        store(usage)
        return usage
    }

    private static func store(_ usage: EmojiUsage) {
        guard let data = try? JSONEncoder().encode(usage) else { return }
        MurmurEnvironment.defaults.set(data, forKey: key)
    }

    private static func seed() -> [String] {
        guard let folder = Bundle.main.url(forResource: NextWordPredictor.Files.folderName, withExtension: nil),
            let text = try? String(contentsOf: folder.appendingPathComponent(seedFile), encoding: .utf8)
        else { return [] }
        return text.split(whereSeparator: \.isNewline).map(String.init)
    }
}
