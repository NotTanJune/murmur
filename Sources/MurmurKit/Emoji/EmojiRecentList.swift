import Foundation

/// Emoji lists with one entry per emoji whatever its skin tone. `EmojiUsage` orders the section.
public enum EmojiRecentList {
    /// What two forms share when they are one emoji in different tones: the untoned base.
    public static func family(of emoji: String) -> String { EmojiCatalog.base(ofToned: emoji) ?? emoji }

    /// `list` with only the first form of each emoji.
    public static func deduplicated(_ list: [String]) -> [String] {
        var seen = Set<String>()
        return list.filter { seen.insert(family(of: $0)).inserted }
    }
}
