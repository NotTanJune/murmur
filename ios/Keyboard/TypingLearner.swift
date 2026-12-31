import Foundation
import MurmurKit
import MurmurTyping
import OSLog

/// Keeps what the keyboard has learned (`PersonalModel`) between appearances: loads it, counts the
/// words the owner writes and dictates, saves it, and forgets it when the app says so.
///
/// One per process, like `SmartPredictions`: iOS makes a new view controller at many appearances.
/// The file is in the shared folder, so without Full Access what is learned may not be kept. Reading
/// and writing it take longer the more there is, so both happen off the main thread.
@MainActor
final class TypingLearner {
    static let shared = TypingLearner()

    private(set) var model = PersonalModel()
    /// Goes up when the lexicon has to be built again: a word the list lacks started to count as a
    /// word, or the counts were loaded or erased.
    private(set) var revision = 0
    /// The owner has just put this word back. It is kept when it is still there at its end, so a tap
    /// on the wrong cell that is deleted again leaves nothing behind.
    private(set) var pendingKeep: String?

    private enum Load { case none, running, done }
    private var load = Load.none
    private var isDirty = false
    private var lastSave = Date.distantPast

    private static let saveInterval: TimeInterval = 120
    private nonisolated static let log = Logger(subsystem: "ai.pivotstudio.murmur", category: "learning")
    private let queue = DispatchQueue(label: "ai.pivotstudio.murmur.learning", qos: .utility)

    private init() {}

    var isOn: Bool { Settings.shared.keyboardLearning }
    var today: Int { PersonalModel.day(of: Date()) }

    private static var file: URL { MurmurEnvironment.storageRoot.appendingPathComponent(TypingFiles.learned) }

    /// When the owner last erased it, from the app.
    private static var erased: Date? {
        let stamp = MurmurEnvironment.defaults.double(forKey: TypingFiles.erasedAtKey)
        return stamp > 0 ? Date(timeIntervalSinceReferenceDate: stamp) : nil
    }

    /// The keyboard came up: obey an erase, also while learning is off, and load once.
    func appeared() {
        pendingKeep = nil
        switch load {
        case .running: return
        case .done:
            obeyErase()
            save()
        case .none:
            let erased = Self.erased
            guard isOn || erased != nil else { return }
            load = .running
            let file = Self.file
            let seed = Bundle.main.url(forResource: NextWordPredictor.Files.folderName, withExtension: nil)?
                .appendingPathComponent(TypingFiles.seed)
            queue.async {
                let stored = Self.read(file)
                let start = stored?.isSeeded == true || erased != nil ? nil : seed.flatMap(Self.read)
                Task { @MainActor in self.finishLoad(stored: stored, start: start) }
            }
        }
    }

    private func finishLoad(stored: PersonalModel?, start: PersonalModel?) {
        load = .done
        model = stored ?? PersonalModel()
        if !model.isSeeded {
            if model.isEmpty, let start { model = start }
            model.isSeeded = true
            isDirty = true
        }
        obeyErase()
        revision += 1
        save()
    }

    private func obeyErase() {
        guard let erased = Self.erased, (model.erasedAt ?? .distantPast) < erased else { return }
        model = PersonalModel()
        model.erasedAt = erased
        // Erased means empty: the starting counts stay out too.
        model.isSeeded = true
        pendingKeep = nil
        isDirty = true
        revision += 1
    }

    private nonisolated static func read(_ file: URL) -> PersonalModel? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        do {
            return try JSONDecoder().decode(PersonalModel.self, from: data)
        } catch {
            log.error("learned words did not load: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    private var isReady: Bool { isOn && load == .done }

    /// A word the owner typed, swiped or chose has just ended: `text` runs up to it.
    func noteWordEnd(in text: String, isInList: (String) -> Bool) {
        let keep = pendingKeep
        pendingKeep = nil
        guard isReady, let (word, previous) = PersonalModel.lastWord(of: text) else { return }
        let becameKnown: Bool
        if keep == UserLexicon.fold(word) {
            model.keep(word, on: today)
            becameKnown = true
        } else {
            becameKnown = model.learn(word, after: previous, on: today)
        }
        if becameKnown, !isInList(UserLexicon.fold(word)) { revision += 1 }
        noteChange()
    }

    /// How the dictation in the field differs from what was heard, as it stands now. It counts once the
    /// owner is done with it (`settleEdits`): half way through, a word being retyped is any word.
    private var pendingEdits: [DictationEdits.Change] = []

    /// A dictation went into a field that may be learned from.
    func noteDictation(_ text: String, isInList: @escaping (String) -> Bool) {
        guard isReady else { return }
        model.fold(text, on: today, isInList: isInList, isSpelledForThem: Hinglish.choosesSpelling)
        revision += 1
        noteChange()
    }

    /// What was dictated now reads `now`: a word the owner put in the place of one that sounds like it
    /// is what the voice model should have written.
    func noteEdits(from dictated: String, to now: String) {
        guard isReady, let changes = DictationEdits.changes(from: dictated, to: now) else { return }
        pendingEdits = changes
    }

    /// The dictation is over: sent, left, or the keyboard went away. `isOwn` says which words are the
    /// owner's beside those they write.
    func settleEdits(isOwn: (String) -> Bool) {
        let changes = pendingEdits
        pendingEdits = []
        guard isReady, !changes.isEmpty else { return }
        for change in changes {
            let isTheirs = isOwn(change.heard) || model.isKnown(change.heard, on: today)
            model.note(change, on: today, isOwn: isTheirs)
        }
        noteChange()
    }

    /// The owner put this word back. It counts once it ends (`noteWordEnd`).
    func keep(_ word: String) {
        guard isReady else { return }
        pendingKeep = UserLexicon.fold(word)
    }

    /// The keyboard changed the word after `head` from `old` to `new`, having counted it as it stood.
    func noteRevision(of old: String, to new: String, after head: String) {
        guard isReady, let (word, previous) = PersonalModel.lastWord(of: head + new) else { return }
        takeBack(old, after: head)
        model.learn(word, after: previous, on: today)
    }

    /// The word that stood after `head` was counted and is gone: the owner undid a correction.
    func takeBack(_ word: String, after head: String) {
        guard isReady, let (counted, previous) = PersonalModel.lastWord(of: head + word) else { return }
        model.unlearn(counted, after: previous, on: today)
        isDirty = true
    }

    func forgetPending() { pendingKeep = nil }

    func disappeared() { save() }

    private func noteChange() {
        isDirty = true
        if Date().timeIntervalSince(lastSave) > Self.saveInterval { save() }
    }

    private func save() {
        guard isDirty, load == .done else { return }
        isDirty = false
        lastSave = Date()
        let snapshot = model
        let file = Self.file
        queue.async {
            do {
                try JSONEncoder().encode(snapshot).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            } catch {
                Self.log.error("learned words not saved: \(String(describing: error), privacy: .public)")
            }
        }
    }
}
