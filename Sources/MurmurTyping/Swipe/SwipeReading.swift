import Foundation

// A swiped word read in its sentence. `SwipeDecoder` knows the path and the word before; here the
// language model's view of the whole sentence replaces that one word, and the other readings of a
// swipe are kept so that the word after it can still change it, as for a typed word
// (`SentenceCorrection.swift`). Until 2026-12-31 a swiped word was final the moment it was typed.

extension Autocorrector {
    /// How many readings of a swipe are weighed in the sentence: all the decoder scores in full.
    public static let swipeReadingLimit = SwipeDecoder.Configuration.tuned.rerankCount
    /// Weight of the sentence in a swipe's score. Over 1,769 simulated sloppy swipes with the shipped
    /// models 83.2% were right without the sentence, and 92.9, 93.8, 93.9 and 93.8% at 1, 1.5, 1.6 and 2.
    static let swipeSentenceWeight = 1.5

    /// What stands before a word that starts right after `boundary`.
    func context(at boundary: String, prediction: WordPrediction?) -> WordContext {
        let previous = SuggestionEngine.previousWord(beforeWordAt: boundary)
        return WordContext(
            previous: previous.flatMap { model.id(of: $0) },
            prediction: prediction.flatMap { $0.boundary == boundary ? $0 : nil })
    }

    func score(ofSwipe candidate: SwipeDecoder.Candidate, in context: WordContext) -> Double {
        // A word of the owner's that the model lacks keeps its own prior, at the same weight as the others'.
        guard let id = candidate.id else {
            return candidate.fixedScore + swipeWeight * (candidate.score - candidate.fixedScore)
        }
        return candidate.fixedScore + swipeWeight * decoder.logPrior(id, context: context)
    }

    /// The decoder's readings in the order the sentence before them gives. Without an answer from the
    /// language model for exactly this place the order is the decoder's own.
    public func rankSwipe(
        _ candidates: [SwipeDecoder.Candidate], boundary: String, prediction: WordPrediction?
    ) -> [SwipeDecoder.Candidate] {
        guard let prediction, prediction.boundary == boundary else { return candidates }
        let context = context(at: boundary, prediction: prediction)
        var ranked = candidates
            .map {
                SwipeDecoder.Candidate(
                    text: $0.text, id: $0.id, score: score(ofSwipe: $0, in: context), fixedScore: $0.fixedScore)
            }
            .sorted { $0.score > $1.score }
        // As in the decoder: never first while there is another.
        func isVolunteered(_ candidate: SwipeDecoder.Candidate) -> Bool {
            !SuggestionEngine.neverVolunteered.contains(candidate.text.lowercased())
        }
        if let first = ranked.first, !isVolunteered(first), let better = ranked.firstIndex(where: isVolunteered) {
            ranked.insert(ranked.remove(at: better), at: 0)
        }
        return ranked
    }

    /// What to remember of a swiped word: `readings` are its ranked candidates and how each would stand in
    /// the field, the one typed first. Nil when there is nothing it could change to.
    public func finished(
        swipe readings: [(text: String, candidate: SwipeDecoder.Candidate)], boundary: String
    ) -> FinishedWord? {
        guard level.isOn, let typed = readings.first else { return nil }
        var kept = [FinishedWord.Reading(text: typed.text, score: typed.candidate.score)]
        for reading in readings.dropFirst() where kept.count < Self.readingLimit {
            let folded = UserLexicon.fold(reading.text)
            guard typed.candidate.score - reading.candidate.score <= Self.readingWindow,
                !kept.contains(where: { UserLexicon.fold($0.text) == folded }),
                !rejections.isRejected(original: typed.text, replacement: reading.text),
                !SuggestionEngine.neverVolunteered.contains(folded)
            else { continue }
            kept.append(FinishedWord.Reading(text: reading.text, score: reading.candidate.score))
        }
        guard kept.count > 1 else { return nil }
        return FinishedWord(typed: typed.text, text: typed.text, boundary: boundary, readings: kept, wasKnown: false)
    }

    /// The change a swiped word asks for in the word before it. `boundary` is the text up to the swipe,
    /// its space included.
    public func revise(
        _ last: FinishedWord, boundary: String, swipe following: [SwipeDecoder.Candidate],
        predictions: [String: WordPrediction]
    ) -> Revision? {
        guard level.isOn, let last = last.rebased(onto: boundary) else { return nil }
        return revision(of: last, predictions: predictions) { context in
            following.map { score(ofSwipe: $0, in: context) }.max()
        }
    }
}
