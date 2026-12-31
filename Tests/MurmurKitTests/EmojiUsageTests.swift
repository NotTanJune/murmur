import Foundation
import Testing
@testable import MurmurKit

struct EmojiUsageTests {
    private func typed(_ emoji: [String]) -> EmojiUsage {
        var usage = EmojiUsage()
        for one in emoji { usage.record(one) }
        return usage
    }

    @Test("The score of one use fades as Apple's does")
    func scoresAreApples() throws {
        // Read off Apple's list on macOS 27: one use, then seven other emoji.
        var usage = typed(["🍎"])
        for (index, expected) in [0.90909, 0.83333, 0.76923, 0.71429, 0.66667, 0.62500, 0.58824, 0.55556].enumerated() {
            let apple = try #require(usage.entries.first)
            #expect(abs(usage.score(of: apple) - expected) < 0.00001, "after \(index) others")
            usage.record(["🍌", "🍇", "🍓", "🍒", "🍍", "🥝", "🍋", "🍑"][index])
        }
    }

    @Test("Several uses add up as Apple's do")
    func repeatedUses() {
        var usage = typed(["🍎", "🍌", "🍇", "🍓", "🍒", "🍍", "🥝", "🍋"])
        for expected in [1.43541, 2.24242, 2.98785, 3.68049, 4.32739] {
            usage.record("🍎")
            #expect(abs(usage.score(of: usage.entries[0]) - expected) < 0.00001)
        }
    }

    @Test("A favourite stays in front of emoji typed once after it")
    func favouriteStaysFirst() {
        let usage = typed(["🍎", "🍎", "🍎", "🍎", "🍎", "🐶", "🐱", "🐭"])
        #expect(Array(usage.ranked().prefix(4)) == ["🍎", "🐭", "🐱", "🐶"])
    }

    @Test("Emoji typed once each show newest first")
    func onceEach() {
        #expect(Array(typed(["🍎", "🍌", "🍇"]).ranked().prefix(3)) == ["🍇", "🍌", "🍎"])
    }

    @Test("The section is always full, with no emoji twice")
    func alwaysFull() {
        for usage in [EmojiUsage(), typed(["❤️", "😘", "🤪", "🤣", "😊"]), typed(EmojiCatalog.categories[2].emoji)] {
            let shown = usage.ranked()
            #expect(shown.count == EmojiUsage.shown)
            #expect(Set(shown.map(EmojiRecentList.family)).count == shown.count)
        }
    }

    @Test("One entry for an emoji in all its tones, in the tone typed last")
    func tonesAreOneEntry() {
        let usage = typed(["👍", "👍🏽", "🍎", "👍🏼"])
        #expect(Array(usage.ranked().prefix(2)) == ["👍🏼", "🍎"])
        #expect(usage.entries.count == 2)
    }

    @Test("A given order is the order shown, with and without favourites")
    func startsInOrder() {
        let list = Array(EmojiCatalog.categories[1].emoji.prefix(32))
        #expect(EmojiUsage(ordered: list).ranked() == list)
        #expect(EmojiUsage(ordered: list, favourites: 8).ranked() == list)
    }

    @Test("One stray emoji does not pass the favourites of a given order")
    func strayAfterStart() {
        let list = Array(EmojiCatalog.categories[1].emoji.prefix(32))
        var usage = EmojiUsage(ordered: list, favourites: 8)
        usage.record("🗿")
        let place = usage.ranked().firstIndex(of: "🗿")
        #expect(place.map { $0 >= 4 } == true, "it came \(String(describing: place))")
        #expect(usage.ranked().first == list.first)
    }

    @Test("What is kept is limited, survives storage and keeps the order")
    func limitsAndStorage() throws {
        var usage = typed(Array(EmojiCatalog.categories.dropFirst().flatMap(\.emoji).prefix(300)))
        for _ in 0..<200 { usage.record("🍎") }
        #expect(usage.entries.count <= EmojiUsage.entryLimit)
        #expect(usage.entries.allSatisfy { $0.uses.count <= EmojiUsage.useLimit })
        #expect(usage.ranked().first == "🍎")
        let data = try JSONEncoder().encode(usage)
        #expect(data.count < 20_000)
        #expect(try JSONDecoder().decode(EmojiUsage.self, from: data) == usage)
    }
}
