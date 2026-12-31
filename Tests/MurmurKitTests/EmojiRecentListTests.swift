import Testing
@testable import MurmurKit

struct EmojiRecentListTests {
    @Test("A stored list with several tones of one emoji keeps only the newest")
    func storedDuplicatesCollapse() {
        // The phone's list on 2026-11-27, newest first.
        let stored = ["🤣", "🪞", "👆🏼", "✊🏽", "🥹", "😘", "✊🏼", "👊🏼", "🤛🏼", "👊🏻", "👊", "😉"]
        #expect(EmojiRecentList.deduplicated(stored) == ["🤣", "🪞", "👆🏼", "✊🏽", "🥹", "😘", "👊🏼", "🤛🏼", "😉"])
    }
}
