import Foundation

/// The last resort for a string that is no word: every word of the list, compared with the whole
/// run of taps at once. The beam search in `TapDecoder` allows two edits and keeps only the
/// likeliest prefixes, so a word with three slips in it, or one whose first letters are the wrong
/// ones, never reaches its end. This search gives nothing up on the way: any number of letters
/// left out, doubled, swapped or hit wrong is only a cost, and a word made of the same letters in
/// another order is always found.
///
/// It is one pass over the sorted list as an implicit trie. The rows of the edit table are kept per
/// letter of the word, so words that share a prefix share its rows, and a prefix that already
/// costs more than could still win is skipped with every word that starts with it.
struct WordRescue {
    /// What each kind of slip costs, in the decoder's nats.
    struct Costs {
        var omission: Float
        var insertion: Float
        var transposition: Float
        /// A letter typed twice for once, or once for twice ("untill", "comming").
        var doubled: Float = 1.5
        /// One letter written for another that sounds like it ("definately").
        var sound: Float = 4.5
        /// A tap on a key that has nothing to do with the letter.
        var stranger: Float = 9
        /// Added to every edit, because the word has already used the cheap readings up.
        var extra: Float
        var apostrophe: Float
        /// The same letters in another order: a base cost and one per letter out of place.
        var anagram: Float
        var anagramPerLetter: Float = 1
    }

    struct Match {
        let id: Int
        /// The typing cost, positive.
        let cost: Float
        /// Cost and prior together, as the decoder scores words.
        let score: Double
    }

    /// `substitution[tap * 26 + letter]`: the cost of reading a tap as a letter.
    let substitution: [Float]
    /// The letters the taps typed, 0 to 25.
    let typed: [Int]
    let costs: Costs

    static let vowels: Set<Int> = [0, 4, 8, 14, 20, 24]
    /// Consonants that are written for one another by ear: c k, c s, s z, g j, f v.
    static let soundPairs: Set<Int> = Set([(2, 10), (2, 18), (18, 25), (6, 9), (5, 21)].flatMap { [$0.0 * 26 + $0.1, $0.1 * 26 + $0.0] })

    static func soundsAlike(_ a: Int, _ b: Int) -> Bool {
        vowels.contains(a) && vowels.contains(b) || soundPairs.contains(a * 26 + b)
    }

    /// The best `limit` words by cost and prior. `weight` and `prior` are the decoder's language
    /// term; `prior` is asked only for a word whose cost could still make the list.
    /// `ceiling` is the most a word may cost, and `bound` the best any language term can be.
    func matches(
        model: TypingModel, limit: Int, ceiling: Float, bound: Float, weight: Double, prior: (Int) -> Double
    ) -> [Match] {
        let taps = typed.count
        let longest = taps + 5
        let width = taps + 1
        var rows = [Float](repeating: 0, count: (longest + 1) * width)
        for tap in 1...taps { rows[tap] = rows[tap - 1] + insertion(tap - 1) }
        var path = [Int](repeating: -1, count: longest + 1)
        var depth = 0
        var pruned = false
        var best: [Match] = []
        // A longer word may hold more slips.
        var ceiling = min(ceiling, 6 + 2 * Float(taps), 26)
        var letterCounts = [Int](repeating: 0, count: 26)
        for letter in typed { letterCounts[letter] += 1 }

        func offer(_ id: Int, _ cost: Float) {
            let score = -Double(cost) + weight * prior(id)
            if best.count == limit, score <= best[limit - 1].score { return }
            if let same = best.firstIndex(where: { $0.id == id }) {
                if best[same].score >= score { return }
                best.remove(at: same)
            }
            let place = best.firstIndex { $0.score < score } ?? best.count
            best.insert(Match(id: id, cost: cost, score: score), at: place)
            if best.count > limit { best.removeLast() }
            // A full list, or a clear leader, leaves less room for the rest.
            ceiling = min(ceiling, bound - Float(best[0].score) + 9)
            if best.count == limit { ceiling = min(ceiling, bound - Float(best[limit - 1].score)) }
        }

        rows.withUnsafeMutableBufferPointer { rows in
            path.withUnsafeMutableBufferPointer { path in
                model.scanWords { id, word in
                    let length = word.count
                    guard length >= 2, length <= longest else { return }
                    if length == taps, let cost = anagramCost(word, letterCounts: &letterCounts) { offer(id, cost) }
                    // Rows shared with the word before stay as they are.
                    var shared = 0
                    while shared < depth, shared < length, code(word[shared]) == path[shared] { shared += 1 }
                    if pruned {
                        if shared == depth { return }
                        pruned = false
                    }
                    depth = shared
                    while depth < length {
                        let letter = code(word[depth])
                        guard letter >= 0 else { return }
                        path[depth] = letter
                        depth += 1
                        if fill(row: depth, letter: letter, rows: rows, path: path, width: width) > ceiling {
                            pruned = true
                            return
                        }
                    }
                    let cost = rows[length * width + taps]
                    if cost <= ceiling { offer(id, cost) }
                }
            }
        }
        return best
    }

    /// 0 to 25 for a letter, 26 for an apostrophe, -1 for anything else.
    @inline(__always) private func code(_ byte: UInt8) -> Int {
        byte >= 97 && byte < 123 ? Int(byte) - 97 : (byte == 0x27 ? 26 : -1)
    }

    private func insertion(_ tap: Int) -> Float {
        (tap > 0 && typed[tap] == typed[tap - 1] ? costs.doubled : costs.insertion) + costs.extra
    }

    /// Fills one row of the edit table and returns its smallest value, below which no word with
    /// this prefix can come (a swap reaches back two rows, so the row before counts too).
    private func fill(
        row: Int, letter: Int, rows: UnsafeMutableBufferPointer<Float>, path: UnsafeMutableBufferPointer<Int>, width: Int
    ) -> Float {
        let here = row * width
        let above = here - width
        let omission: Float
        if letter == 26 {
            omission = costs.apostrophe
        } else {
            omission = (row >= 2 && path[row - 2] == letter ? costs.doubled : costs.omission) + costs.extra
        }
        rows[here] = rows[above] + omission
        var smallest = min(rows[here], rows[above])
        for tap in 1..<width {
            var value = rows[above + tap] + omission
            value = min(value, rows[here + tap - 1] + insertion(tap - 1))
            if letter < 26 {
                value = min(value, rows[above + tap - 1] + substitution[(tap - 1) * 26 + letter])
                if row >= 2, tap >= 2, path[row - 2] < 26, path[row - 2] != letter,
                    typed[tap - 2] == letter, typed[tap - 1] == path[row - 2]
                {
                    value = min(value, rows[above - width + tap - 2] + costs.transposition + costs.extra)
                }
            }
            rows[here + tap] = value
            smallest = min(smallest, value, rows[above + tap])
        }
        return smallest
    }

    /// The cost of a word that has exactly the typed letters in another order, or nil.
    private func anagramCost(_ word: UnsafeRawBufferPointer, letterCounts: inout [Int]) -> Float? {
        var used = 0
        var outOfPlace = 0
        var same = true
        for position in 0..<word.count {
            let letter = code(word[position])
            guard letter >= 0, letter < 26, letterCounts[letter] > 0 else {
                same = false
                break
            }
            letterCounts[letter] -= 1
            used += 1
            if typed[position] != letter { outOfPlace += 1 }
        }
        for position in 0..<used { letterCounts[code(word[position])] += 1 }
        guard same, outOfPlace > 0 else { return nil }
        return costs.anagram + costs.anagramPerLetter * Float(outOfPlace)
    }
}
