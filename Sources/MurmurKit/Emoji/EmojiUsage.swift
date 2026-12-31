import Foundation

/// What the keyboard's Frequently Used section is made from: when each emoji was typed, counted in
/// emoji and not in hours. The order is the stock keyboard's, observed on macOS 27 by typing into
/// Apple's own list in memory (2026-12-31): every use is worth 1 / (1 + 0.1 x emoji typed since), and
/// the sum ranks the emoji. A favourite therefore stays in front of an emoji typed once just now, where
/// the plain newest-first list this replaced put every stray emoji first.
///
/// Unlike Apple's, one emoji is one entry whatever its skin tone, shown in the tone typed last (the
/// owner's choice, 2026-11-27). Pure, so it runs in tests; the keyboard stores it (`EmojiRecents`).
public struct EmojiUsage: Codable, Equatable, Sendable {
    /// How many emoji the section shows: eight full columns of four on the owner's iPhone.
    public static let shown = 32
    /// Emoji kept, and uses kept of each. The hundredth use before the last is worth next to nothing.
    static let entryLimit = 100
    static let useLimit = 60
    static let decay = 0.1

    struct Entry: Codable, Equatable, Sendable {
        /// The form typed last, its tone included.
        var form: String
        /// The running number of each use, oldest first.
        var uses: [Int]
    }

    /// How many emoji have been typed in all.
    private(set) var count = 0
    private(set) var entries: [Entry] = []

    public init() {}

    /// A start from a list in the order it should show, favourites first: the order of the owner's
    /// stock keyboard, or the newest-first list kept before. The first `favourites` get more uses,
    /// so that one stray emoji does not pass them.
    public init(ordered list: [String], favourites: Int = 0) {
        let list = Array(EmojiRecentList.deduplicated(list).prefix(Self.entryLimit))
        for _ in 0..<2 { for emoji in list.prefix(favourites).reversed() { record(emoji) } }
        for emoji in list.reversed() { record(emoji) }
    }

    public mutating func record(_ emoji: String) {
        let family = EmojiRecentList.family(of: emoji)
        if let index = entries.firstIndex(where: { EmojiRecentList.family(of: $0.form) == family }) {
            entries[index].form = emoji
            entries[index].uses = Array((entries[index].uses + [count]).suffix(Self.useLimit))
        } else {
            entries.append(Entry(form: emoji, uses: [count]))
        }
        count += 1
        if entries.count > Self.entryLimit { entries = Array(sorted().prefix(Self.entryLimit)) }
    }

    func score(of entry: Entry) -> Double {
        entry.uses.reduce(0) { $0 + 1 / (1 + Self.decay * Double(count - $1)) }
    }

    /// The emoji typed, best first; between equals the one typed last.
    private func sorted() -> [Entry] {
        entries.map { (entry: $0, score: score(of: $0)) }
            .sorted { ($0.score, $0.entry.uses.last ?? 0) > ($1.score, $1.entry.uses.last ?? 0) }
            .map(\.entry)
    }

    /// The section's emoji, best first, made up to `limit` with common ones as the stock keyboard's is:
    /// a short list left a half-empty column in the middle of the grid.
    public func ranked(limit: Int = shown) -> [String] {
        let own = sorted().prefix(limit).map(\.form)
        return Array(EmojiRecentList.deduplicated(own + EmojiSearch.popular).prefix(limit))
    }
}
