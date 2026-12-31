import Foundation

/// What is known about a word before a letter of it is read: the word before it, and, when the
/// language model has answered for this place in the text, its probability for every word given
/// the whole sentence so far.
public struct WordContext: Sendable {
    public let previous: Int?
    public let prediction: WordPrediction?

    public init(previous: Int?, prediction: WordPrediction? = nil) {
        self.previous = previous
        self.prediction = prediction
    }

    public static let none = WordContext(previous: nil)
}

/// Words that people write for one another, which no slip of the finger explains and only the
/// sentence can tell apart.
enum MixedUpWords {
    private static let groups: [[String]] = [
        ["there", "their", "they're"], ["your", "you're"], ["its", "it's"], ["then", "than"], ["to", "too"],
        ["were", "we're", "where"], ["quiet", "quite"], ["lose", "loose"], ["whose", "who's"], ["affect", "effect"],
        ["accept", "except"], ["advice", "advise"], ["hear", "here"], ["know", "no"], ["knew", "new"],
        ["right", "write"], ["weather", "whether"], ["passed", "past"], ["peace", "piece"], ["break", "brake"],
        ["buy", "by", "bye"], ["wait", "weight"], ["week", "weak"], ["weekend", "weakened"], ["our", "are"],
        ["breath", "breathe"], ["desert", "dessert"], ["principal", "principle"], ["threw", "through"],
        ["led", "lead"], ["lets", "let's"], ["well", "we'll"], ["ill", "i'll"], ["wont", "won't"],
        ["cant", "can't"], ["hell", "he'll"], ["shell", "she'll"], ["id", "i'd"], ["wed", "we'd"], ["shed", "she'd"],
        ["and", "an"], ["of", "off"], ["meet", "meat"], ["sea", "see"], ["son", "sun"], ["hole", "whole"],
    ]

    private static let others: [String: [String]] = {
        var table: [String: [String]] = [:]
        for group in groups {
            for word in group { table[word, default: []] += group.filter { $0 != word } }
        }
        return table
    }()

    static func alternatives(to word: String) -> [String] { others[word] ?? [] }
}
