import Foundation

// The second look at a word. When a word ends, only what comes before it can say what was meant;
// the word after it often says more ("I went their" is only clearly wrong once "yesterday"
// follows). `FinishedWord` keeps what the last word could have been, the language model is asked
// what would follow each of those readings while the next word is being typed, and when that word
// ends `Autocorrector.revise` weighs both words together. Nothing older than the one word is ever
// touched.

/// The last word the keyboard finished, with the other readings of its taps.
public struct FinishedWord: Equatable, Sendable {
    public struct Reading: Equatable, Sendable {
        /// As it would stand in the field.
        public let text: String
        /// The decoder's score, with what came before the word counted in.
        let score: Double
    }

    /// What was typed, before any correction.
    public let typed: String
    /// What stands in the field now.
    public let text: String
    /// The text before the word, as the language model was given it.
    public let boundary: String
    /// Every reading worth asking about, the one in the field first.
    public let readings: [Reading]
    /// The word was spelled right and left alone, so changing it now takes more evidence.
    let wasKnown: Bool

    /// The text before the next word if this word were `reading`.
    public func boundary(after reading: Reading) -> String { boundary + reading.text + " " }

    /// The same word seen from `next`, the text before the word that follows, whose start may have
    /// been cut at another place. Nil when `next` does not end in this word, in the same place, and
    /// one space.
    public func rebased(onto next: String) -> FinishedWord? {
        guard next.hasSuffix(text + " ") else { return nil }
        let head = String(next.dropLast(text.count + 1))
        let compared = min(head.count, boundary.count, CorrectionHistory.contextLength)
        guard head.suffix(compared) == boundary.suffix(compared), compared > 0 || head.isEmpty == boundary.isEmpty
        else { return nil }
        return FinishedWord(typed: typed, text: text, boundary: head, readings: readings, wasKnown: wasKnown)
    }

    /// What the language model has to be asked besides the text in the field.
    public var questions: [String] { readings.dropFirst().map { boundary(after: $0) } }
}

/// The last word changed because of the word that now follows it.
public struct Revision: Equatable, Sendable {
    /// What stood in the field, and what goes there instead.
    public let old: String
    public let new: String
    /// What the owner had typed.
    public let typed: String
    public let textBeforeWord: String
    /// The text before the word that has just ended, after the change.
    public var boundary: String { textBeforeWord + new + " " }
}

extension Autocorrector {
    /// How far behind the best reading another one may be and still be asked about, in nats, and how
    /// many are.
    static let readingWindow = 9.0
    static let readingLimit = 4

    /// What to remember of the word `evaluation` judged, once `text` stands in the field for it. Nil
    /// for a word that must not be looked at again: a protected one, one the policy never touches,
    /// or one with no other reading. `fieldForm` turns the model's spelling into the field's (curly
    /// apostrophes, no capital).
    public func finished(
        _ evaluation: Evaluation, text: String, fieldForm: (String) -> String = { $0 }
    ) -> FinishedWord? {
        switch evaluation.decision {
        case .replace(let replacement) where replacement.isContraction: return nil
        case .keep(.fieldDisallows), .keep(.notAPlainWord), .keep(.tooShortOrAcronym), .keep(.protectedWord),
            .keep(.capitalMidSentence), .keep(.turnedOff), .keep(.noCandidate),
            .keep(.deliberate), .keep(.rejected):
            return nil
        default: break
        }
        let typed = evaluation.word.text
        let current = UserLexicon.fold(text)
        let candidates = evaluation.decoding.candidates
        guard let best = candidates.first, let mine = candidates.first(where: { UserLexicon.fold($0.text) == current })
        else { return nil }
        var readings = [FinishedWord.Reading(text: text, score: mine.score)]
        for candidate in candidates where readings.count < Self.readingLimit {
            let folded = UserLexicon.fold(candidate.text)
            guard folded != current, best.score - candidate.score <= Self.readingWindow,
                candidate.kind != .literal || folded == evaluation.word.folded,
                !rejections.isRejected(original: evaluation.word.folded, replacement: candidate.text),
                !folded.split(separator: " ").contains(where: { SuggestionEngine.neverVolunteered.contains(String($0)) })
            else { continue }
            let cased = AutocorrectPolicy.cased(candidate.text, matching: typed, preservesCase: candidate.preservesCase)
            readings.append(FinishedWord.Reading(text: fieldForm(cased), score: candidate.score))
        }
        guard readings.count > 1 else { return nil }
        return FinishedWord(
            typed: typed, text: text, boundary: evaluation.word.textBeforeWord, readings: readings,
            wasKnown: evaluation.decoding.typedID != nil && current == evaluation.word.folded)
    }

    /// Everything the end of the word at the end of `textBefore` decides: the change to the word before
    /// it, and what becomes of the word itself. The keyboard asks at the space, on the main thread, and
    /// in the background after each letter, so that the answer is usually waiting in the memo.
    public func wordEnd(
        textBefore: String, last: FinishedWord?, tracker: WordTapTracker, field: FieldTraits,
        predictions: [String: WordPrediction]
    ) -> (revision: Revision?, result: Evaluation?) {
        let revision = last.flatMap {
            revise($0, textBefore: textBefore, tracker: tracker, field: field, predictions: predictions)
        }
        let word = WordAtCursor.trailingWord(of: textBefore)
        let boundary = revision?.boundary ?? String(textBefore.dropLast(word.count))
        let result = evaluate(
            textBefore: boundary + word, tracker: tracker, field: field, prediction: predictions[boundary])
        return (revision, result)
    }

    /// The change the word at the end of `textBefore` asks for in the word before it, or nil.
    /// `predictions` holds the language model's answers by the text they were made for; a reading
    /// with no answer yet is left out, and with no answer for the field's own text nothing changes.
    public func revise(
        _ last: FinishedWord, textBefore: String, tracker: WordTapTracker, field: FieldTraits,
        predictions: [String: WordPrediction]
    ) -> Revision? {
        guard level.isOn, let word = WordAtCursor.ending(textBefore: textBefore),
            let last = last.rebased(onto: word.textBeforeWord)
        else { return nil }
        // The word that follows, as every reading of its own taps: it may be misspelled too.
        let decoded = evaluate(
            textBefore: textBefore, tracker: tracker, field: field, prediction: predictions[word.textBeforeWord])
        var following = decoded?.decoding.candidates ?? []
        if following.isEmpty {
            guard let id = model.id(of: word.folded) else { return nil }
            following = [
                TapDecoder.Candidate(
                    text: word.folded, ids: [id], score: 0, posterior: 1, kind: .exact, preservesCase: false, fixedScore: 0)
            ]
        }
        return revision(of: last, predictions: predictions) { context in
            following.map { decoder.score(of: $0, in: context) }.max()
        }
    }

    /// The reading of `last` that goes best with the word after it, when it beats the one in the field
    /// by enough. `following` scores the best reading of that next word in a context.
    func revision(
        of last: FinishedWord, predictions: [String: WordPrediction], following: (WordContext) -> Double?
    ) -> Revision? {
        func total(_ reading: FinishedWord.Reading) -> Double? {
            guard let prediction = predictions[last.boundary(after: reading)] else { return nil }
            return following(context(at: prediction.boundary, prediction: prediction)).map { reading.score + $0 }
        }
        guard let current = total(last.readings[0]) else { return nil }
        var best: (reading: FinishedWord.Reading, total: Double)?
        for reading in last.readings.dropFirst() {
            guard let score = total(reading), score > best?.total ?? -.infinity else { continue }
            best = (reading, score)
        }
        let margin = last.wasKnown ? thresholds.reviseKnownMargin : thresholds.reviseGuessMargin
        guard let best, best.total - current >= margin else { return nil }
        return Revision(old: last.text, new: best.reading.text, typed: last.typed, textBeforeWord: last.boundary)
    }
}
