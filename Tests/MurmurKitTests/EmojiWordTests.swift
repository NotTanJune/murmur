import Testing

@testable import MurmurKit

@Suite struct EmojiWordTests {
    @Test("A word that names an emoji finds it, in any case and in the plural")
    func names() {
        #expect(EmojiWord.emoji(for: "pizza") == "🍕")
        #expect(EmojiWord.emoji(for: "Pizza") == "🍕")
        #expect(EmojiWord.emoji(for: "tacos") == "🌮")
        #expect(EmojiWord.emoji(for: "love") == "❤️")
        #expect(EmojiWord.emoji(for: "bus") == "🚌")
    }

    @Test("Ordinary words offer nothing")
    func ordinary() {
        for word in ["the", "watch", "ship", "link", "piz", "is", "as", "ships", "this", "plus", "bear", ""] {
            #expect(EmojiWord.emoji(for: word) == nil, "\(word)")
        }
    }

    @Test("Every emoji offered is one the picker has")
    func known() {
        let all = Set(EmojiCatalog.categories.flatMap(\.emoji))
        for (word, emoji) in EmojiWord.table { #expect(all.contains(emoji), "\(word) \(emoji)") }
    }

    @Test("The word just finished offers its emoji only right after its space")
    func afterWord() {
        #expect(EmojiWord.emoji(afterWordIn: "want pizza ") == "🍕")
        #expect(EmojiWord.emoji(afterWordIn: "pizza  ") == nil)
        #expect(EmojiWord.emoji(afterWordIn: "pizza") == nil)
        #expect(EmojiWord.emoji(afterWordIn: "pizza 🍕 ") == nil)
        #expect(EmojiWord.emoji(afterWordIn: "") == nil)
    }
}
