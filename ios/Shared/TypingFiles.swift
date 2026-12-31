import Foundation

/// The names the app and the keyboard share for what the keyboard learns. The app does not link
/// `MurmurTyping`, and needs only these to erase it.
enum TypingFiles {
    /// In the shared folder: the learned words and counts.
    static let learned = "typing-learned.json"
    /// In the keyboard's `TypingLM` folder: starting counts, git-ignored (`make ios-seed`).
    static let seed = "learned-seed.json"
    /// In the shared defaults: when the owner last erased it. The keyboard may hold the counts in
    /// memory and would write them back, so it compares this at each appearance.
    static let erasedAtKey = "keyboardLearningErasedAt"
}
