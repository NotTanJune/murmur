import MurmurDesign
import MurmurKit
import MurmurTyping
import Observation
import OSLog
import UIKit

extension MetricsConstants {
    /// The stock keyboard's measurements for one orientation, filled from the design tokens.
    /// `MurmurTyping` cannot import `MurmurDesign`, so the iPhone target does it here.
    ///
    @MainActor
    static func keyboard(isLandscape: Bool) -> MetricsConstants {
        MetricsConstants(
            stripHeight: isLandscape ? DS.Keyboard.stripHeightLandscape : DS.Keyboard.stripHeight,
            stripGap: isLandscape ? DS.Keyboard.stripGapLandscape : DS.Keyboard.stripGap,
            keycapHeight: isLandscape ? DS.Keyboard.keycapHeightLandscape : DS.Keyboard.keycapHeight,
            rowGap: isLandscape ? DS.Keyboard.rowGapLandscape : DS.Keyboard.rowGap,
            keyGap: DS.Keyboard.keySpacing,
            sideInset: DS.Keyboard.sideInset,
            bottomInset: DS.Keyboard.bottomInset,
            referenceWidth: DS.Keyboard.referenceWidth,
            modifierKeyWidth: DS.Keyboard.functionKeyWidth,
            pageKeyWidth: DS.Keyboard.pageKeyWidth,
            emojiKeyWidth: DS.Keyboard.pageKeyWidth,
            globeKeyWidth: DS.Keyboard.pageKeyWidth,
            returnKeyWidth: DS.Keyboard.returnKeyWidth,
            spaceHitReach: DS.Keyboard.spaceHitReach)
    }
}

/// The typing side of the keyboard: it owns `TypingEngine`, applies what the engine decides to
/// the host field, and keeps the strip's suggestions.
///
/// The path of a touch: `KeyPlaneView` forwards each finger event here (`handle`), the engine
/// returns effects, and `apply` turns them into calls on `textDocumentProxy` or on the plane.
/// The engine never sees the text, so the rules that need it live here: auto-shift, smart
/// quotes and dashes, the double-space period, a lone "i" becoming "I", and the space a tapped
/// suggestion types (`PendingSpace`). After every change to the text the controller re-reads
/// `documentContextBeforeInput`, so the shift key and the suggestions follow the text whoever
/// changed it (the keys, dictation, the history panel, or the host).
@MainActor
@Observable
final class TypingController {
    /// The strip's cells, left to right. Empty when the field offers none.
    private(set) var suggestions: [Suggestion] = []

    /// The strip's height at the current orientation. The strip is SwiftUI and reads it.
    private(set) var stripHeight = DS.Keyboard.stripHeight
    /// The height of the key plane, for the SwiftUI layer, which keeps that much clear under the
    /// strip. Observed, unlike `planeHeight`, which the view controller reads at each layout.
    private(set) var planeSpace: CGFloat = 0

    /// The word autocorrect replaced, while its undo offer shows: the strip's left suggestion
    /// cell is the undo chip with this word. Nil when no offer is live.
    private(set) var undoChip: String?

    /// The strip cell holding the word the space bar will apply (1, the centre), or nil when no
    /// correction or text replacement is pending. Published with `suggestions`, so the two agree.
    private(set) var autocorrectSlot: Int?

    /// The best reading of the swipe in progress, for the strip's centre cell. Nil when no swipe is
    /// under way or the decoder has no reading yet. While it is set the strip shows only this.
    private(set) var swipePreview: String?

    /// What a tap on the key plane's emoji key does. Set by the keyboard view, which owns the
    /// panels.
    @ObservationIgnored var onShowEmoji: () -> Void = {}

    /// What the keys do while emoji search is open (`beginSearch`): they type into the query and
    /// nowhere else.
    enum SearchKey: Equatable {
        case text(String)
        case delete
        case deleteWord
        /// Return: the search is done.
        case submit
    }

    /// Where the keys' text goes while emoji search is open; nil the rest of the time. This is the
    /// one seam: `apply` hands insertions and deletions to it before any of the text rules, the
    /// autocorrect, the strip or the swipe decoder see them, so none of those runs.
    @ObservationIgnored private(set) var searchSink: ((SearchKey) -> Void)?
    /// How much taller the keyboard is while it searches. The view controller asks for it
    /// (`keyboardHeight`) at its next layout.
    @ObservationIgnored private(set) var searchExtraHeight: CGFloat = 0
    /// How much taller the keyboard is while the emoji grid shows (portrait only, never together
    /// with search's own extra height). Set by the view as its panel changes.
    @ObservationIgnored private(set) var emojiExtraHeight: CGFloat = 0
    /// The keyboard's height changed (search opened or closed): the view controller lays out again.
    @ObservationIgnored var onHeightChange: () -> Void = {}
    /// The owner typed, deleted or chose something: an offered dictation gives way.
    @ObservationIgnored var onTextChangedByKeys: () -> Void = {}
    /// The keyboard went away with search open; the view returns to the emoji grid.
    @ObservationIgnored var onSearchAbandoned: () -> Void = {}
    /// The globe key's touches, with their event, for the keyboard list. Set by the controller.
    @ObservationIgnored var onGlobe: (UIView, UIEvent) -> Void = { _, _ in }
    /// Pop-ups draw on this view's layer, so a first-row pop-up can rise over the strip.
    @ObservationIgnored weak var popupHost: UIView?

    @ObservationIgnored private var engine: TypingEngine
    @ObservationIgnored private let proxy: () -> UITextDocumentProxy?
    @ObservationIgnored private weak var plane: KeyPlaneView?
    @ObservationIgnored private var metrics: KeyboardMetrics
    @ObservationIgnored private var showsGlobe = false
    @ObservationIgnored private var traits = FieldTraits.standard
    @ObservationIgnored private var returnIsProminent = false
    /// The field asks for return to wait until it holds text (`enablesReturnKeyAutomatically`).
    @ObservationIgnored private var returnWaitsForText = false
    @ObservationIgnored private var returnGate = ReturnKeyGate()
    @ObservationIgnored private var returnIsEnabled = true
    /// The cursor during a hold of the space-bar trackpad; nil outside one.
    @ObservationIgnored private var trackpadCursor: TrackpadCursor?
    @ObservationIgnored private var documentID: UUID?
    @ObservationIgnored private var model: TypingModel?
    @ObservationIgnored private var modelLoaded = false
    /// What was dictated into this field, as it was typed. Changes to it teach the voice side.
    @ObservationIgnored private var dictated: String?
    /// The host has reported text since, so an empty field means that it was sent.
    @ObservationIgnored private var dictationWasSeen = false
    @ObservationIgnored private var pending = PendingSpace()
    @ObservationIgnored private var lastSpaceTime: TimeInterval?
    /// Shift is on because the text asked for a capital (not because the key was tapped), so
    /// the text changing again may turn it off. A tapped shift is never taken back.
    @ObservationIgnored private var autoShifted = false
    /// The plane needs a new `KeyPlaneState`: the page, shift or return key changed.
    @ObservationIgnored private var stateIsDirty = false
    /// The text changed (by the keys, dictation or the host) and shift and the strip have not
    /// caught up. They do in one deferred pass per run-loop turn (`scheduleTextRefresh`), so a
    /// burst of touches is typed before any strip work, and a host that reports each change
    /// after the keys already did costs one pass and not two.
    @ObservationIgnored private var textRefreshPending = false
    @ObservationIgnored private var lagCheckScheduled = false
    /// When the finger behind the effects being applied landed.
    @ObservationIgnored private var touchTime: TimeInterval = 0
    @ObservationIgnored private var textRefreshScheduled = false
    /// The host reported a change, so the field's identity and traits are read again too.
    @ObservationIgnored private var fieldCheckPending = false

    // Autocorrect (Milestone 5). The logic lives in `MurmurTyping`; this is the state it needs.
    /// The decoder, the policy and the owner's words. Nil until the word model has loaded.
    @ObservationIgnored private var autocorrector: Autocorrector?
    /// The taps of the word being typed and the text this keyboard left before the cursor. Unknown
    /// after a cursor move, dictation or a change the host made, until the host has reported.
    @ObservationIgnored private var tracker = WordTapTracker()
    /// What autocorrect and text replacements changed lately. `refreshText` offers the original
    /// again whenever the cursor sits at the end of a word that still reads as the replacement.
    @ObservationIgnored private var history = CorrectionHistory()
    /// The last word typed, with its other readings: the word after it may still change it
    /// (`Autocorrector.revise`).
    @ObservationIgnored private var lastWord: FinishedWord?
    /// The language model's answers for the word being typed, by the text each was made for: the
    /// field's own, and the same with each other reading of the last word in it.
    @ObservationIgnored private var answers: [String: WordPrediction] = [:]
    /// When the keyboard last edited the text or moved the cursor. A host's report may be behind for a moment after.
    @ObservationIgnored private var lastEditTime: TimeInterval = -.infinity {
        didSet { lastEditMayTeach = TypingLearningPolicy.allows(traits) }
    }
    /// Whether the field the last edit went into may be learned from: by the time the keyboard sees that
    /// the text is gone, the traits can be another field's.
    @ObservationIgnored private var lastEditMayTeach = false
    /// The owner's Text Replacement entries, from the system lexicon.
    @ObservationIgnored private var replacements = TextReplacements.empty
    /// The letters page's frames in the engine's coordinates, whatever page shows: the decoder
    /// measures every tap against these.
    @ObservationIgnored private var lettersFrames: [KeyFrame] = []
    @ObservationIgnored private var lettersLayout: LettersLayout?
    /// The next-letter bias, built off the typing path and cached per prefix.
    @ObservationIgnored private var biasCache = NextLetterBiasCache()
    /// The strip is computed here, off the main thread; see `refreshSuggestions`.
    @ObservationIgnored private let suggestionQueue = DispatchQueue(
        label: "ai.pivotstudio.murmur.suggestions", qos: .userInitiated)
    /// Counts strip refreshes, read on both queues, so a superseded result is dropped.
    @ObservationIgnored private let suggestionGeneration = OSAllocatedUnfairLock(initialState: 0)
    /// The word being typed is decoded here ahead of its end; see `prepareWordEnd`.
    @ObservationIgnored private let wordEndQueue = DispatchQueue(
        label: "ai.pivotstudio.murmur.word-end", qos: .userInitiated)
    @ObservationIgnored private let wordEndGeneration = OSAllocatedUnfairLock(initialState: 0)
    @ObservationIgnored private var biasTask: Task<Void, Never>?

    // Smart predictions: the language model behind the strip (`SmartPredictions`,
    // `NextWordPredictor`). The pair model answers first and always; the model's answer for the
    // same word boundary replaces it when it is there.
    @ObservationIgnored private let smart = SmartPredictions.shared
    /// What the keyboard has learned from the owner's writing.
    @ObservationIgnored private let learner = TypingLearner.shared
    /// This field's app has reported text before the cursor. Some never do, and there an empty report
    /// does not mean an empty field.
    @ObservationIgnored private var hostReportedText = false
    @ObservationIgnored private var learnedRevision = -1
    /// The model's answer for the newest word boundary. Written on the main actor, read by the
    /// strip's pass on `suggestionQueue`.
    @ObservationIgnored private let prediction = OSAllocatedUnfairLock<WordPrediction?>(initialState: nil)
    /// The boundary last sent to the model, so one word asks once however many letters follow.
    @ObservationIgnored private var requestedBoundary: String?
    /// The text the newest strip pass was scheduled for, and the generation of the last pass
    /// that reached the strip: a prediction that arrives after its pass redoes that pass.
    @ObservationIgnored private var stripText: String?
    @ObservationIgnored private var stripShownGeneration = 0

    // Swipe typing (Milestone 6). The logic is in `MurmurTyping` (`SwipeDecoder`, `SwipeInsertion`);
    // this is the state it needs.
    /// The decoder for the letters page's frames. Nil until the word model has loaded.
    @ObservationIgnored private var swipeDecoder: SwipeDecoder?
    /// The swiped word that is still the last thing typed, with the other readings the strip
    /// offers. Dropped by anything else that edits the text.
    @ObservationIgnored private var swipeOffer: SwipeOffer?
    /// What the live decode needs from the text, read once when the swipe starts: the text cannot
    /// change under a swipe (a second finger ends it), and the proxy is a round trip.
    @ObservationIgnored private var swipeLive: SwipeLive?
    /// Live decodes run here, off the main thread, and their results are dropped when a newer
    /// request or the end of the swipe has superseded them (`swipeLiveGeneration`).
    @ObservationIgnored private let swipeQueue = DispatchQueue(
        label: "ai.pivotstudio.murmur.swipe", qos: .userInitiated)
    @ObservationIgnored private var swipeLiveGeneration = 0
    /// Which swipe the live decode belongs to; a decode waiting for one that is over does nothing.
    @ObservationIgnored private var swipeLiveID = 0
    @ObservationIgnored private var lastLiveDecode: TimeInterval = 0
    /// The path is read here as the finger moves, ahead of the lift (`prepareSwipe`). A new one starts with
    /// every new decoder or lexicon.
    @ObservationIgnored private var swipeMemo = SwipeMemo()
    /// Whether a reading ahead is under way: the next one starts when it is done, on the path as it is then.
    @ObservationIgnored private var isPreparingSwipe = false

    private struct SwipeLive {
        var previous: Int?
        var boundary: String
        var autocorrector: Autocorrector?
        var sentenceCapital: Bool
        var lexicon: UserLexicon
        /// The path as far as the finger has come, and whether a decode of it is due.
        var path: [CGPoint] = []
        var isWaiting = false
    }

    /// The Murmur dictionary revision the lexicon was built from, and the words the system's
    /// supplementary lexicon (contacts, text replacements) brought.
    @ObservationIgnored private var lexiconRevision = -1
    @ObservationIgnored private var systemWords: [String] = []

    /// Most system words kept: the decoder visits every lexicon entry, so a large one would cost
    /// each decode.
    @ObservationIgnored private static let systemWordLimit = 1000

    /// What the letters page's frames were built for.
    private struct LettersLayout: Equatable {
        var width: CGFloat
        var isLandscape: Bool
        var showsGlobe: Bool
    }

    @ObservationIgnored private static let log = Logger(subsystem: "ai.pivotstudio.murmur", category: "keyboard")

    init(proxy: @escaping () -> UITextDocumentProxy?) {
        self.proxy = proxy
        // Portrait at the reference width until the first layout says otherwise.
        let initial = KeyboardMetrics(
            width: DS.Keyboard.referenceWidth, isLandscape: false,
            constants: .keyboard(isLandscape: false))
        metrics = initial
        engine = TypingEngine(metrics: initial)
        engine.webRegions = Self.webRegions
        planeSpace = initial.height - initial.constants.stripHeight
        lettersFrames = initial.frames(for: KeyboardLayout.rows(for: .letters, showsGlobe: false))
    }

    // MARK: - Geometry

    /// The height of the whole keyboard (strip and keys) at the current width and orientation.
    var keyboardHeight: CGFloat {
        let emoji = metrics.isLandscape || searchSink != nil ? 0 : emojiExtraHeight
        return metrics.height + searchExtraHeight + emoji
    }

    /// The emoji grid opened or closed: the keyboard is taller while it shows, in portrait. Search
    /// is not this panel and brings its own height (`beginSearch`).
    func setEmojiPanelShown(_ shown: Bool) {
        let next = shown ? DS.Keyboard.emojiExtraHeight : 0
        guard emojiExtraHeight != next else { return }
        emojiExtraHeight = next
        onHeightChange()
    }

    /// The portrait height, which does not depend on the width. The height constraint starts
    /// here, before the first layout knows the orientation.
    static var initialHeight: CGFloat {
        KeyboardMetrics(
            width: DS.Keyboard.referenceWidth, isLandscape: false,
            constants: .keyboard(isLandscape: false)
        ).height
    }

    /// Called at each layout. The strip and the keys change size with the width, and the globe
    /// key appears or goes with the user's keyboard list.
    func setLayout(width: CGFloat, isLandscape: Bool, showsGlobe: Bool) {
        guard width > 0 else { return }
        let next = KeyboardMetrics(
            width: width, isLandscape: isLandscape, constants: .keyboard(isLandscape: isLandscape))
        let framesBefore = engine.frames
        metrics = next
        self.showsGlobe = showsGlobe
        engine.setLayout(metrics: next, showsGlobe: showsGlobe)
        if engine.frames != framesBefore { stateIsDirty = true }
        updateLettersFrames(width: width, isLandscape: isLandscape, showsGlobe: showsGlobe)
        if stripHeight != next.constants.stripHeight {
            stripHeight = next.constants.stripHeight
            stateIsDirty = true
        }
        if planeSpace != planeHeight { planeSpace = planeHeight }
        flushState()
    }

    /// The decoder reads the letters page whatever page the keys show, so its frames are kept
    /// apart from the engine's and rebuilt only when the geometry changed.
    private func updateLettersFrames(width: CGFloat, isLandscape: Bool, showsGlobe: Bool) {
        let layout = LettersLayout(width: width, isLandscape: isLandscape, showsGlobe: showsGlobe)
        guard layout != lettersLayout else { return }
        lettersLayout = layout
        lettersFrames = metrics.frames(for: KeyboardLayout.rows(for: .letters, showsGlobe: showsGlobe))
        autocorrector?.setLettersFrames(lettersFrames)
        rebuildSwipeDecoder()
    }

    /// The swipe decoder reads the same letters frames as the tap decoder and follows them.
    private func rebuildSwipeDecoder() {
        swipeDecoder = model.map { SwipeDecoder(model: $0, frames: lettersFrames) }
        swipeMemo = SwipeMemo()
    }

    /// The height of the key plane: everything under the strip. Search makes the keyboard taller
    /// above the plane, never the plane.
    var planeHeight: CGFloat { metrics.height - metrics.constants.stripHeight }

    // MARK: - The plane

    /// The plane the view controller owns: a direct subview of the keyboard's root view, not
    /// part of the SwiftUI hierarchy. This points at it and gives it the current state.
    func attach(_ plane: KeyPlaneView) {
        self.plane = plane
        plane.popupHost = popupHost
        plane.onGlobe = onGlobe
        plane.onTouch = { [weak self] event in self?.handle(event) }
        plane.state = currentState
    }

    func detach(_ plane: KeyPlaneView) {
        plane.onTouch = nil
        if self.plane === plane { self.plane = nil }
    }

    /// The emoji and history panels replace the keys: the plane hides while one shows, so it
    /// takes no touches, and a touch it still holds ends first.
    func setPlaneVisible(_ visible: Bool) {
        guard let plane, plane.isHidden == visible else { return }
        if !visible { plane.cancelAllTouches() }
        plane.isHidden = !visible
    }

    private var currentState: KeyPlaneState {
        // While searching, return is the search key and not the field's.
        let searching = searchSink != nil
        return KeyPlaneState(
            frames: engine.frames, page: engine.page, shift: engine.shift,
            returnTitle: searching ? Self.searchReturnTitle : traits.returnKeyTitle,
            returnProminent: searching || returnIsProminent,
            returnEnabled: searching || returnIsEnabled,
            stripHeight: metrics.constants.stripHeight)
    }

    private static let searchReturnTitle = "search"

    private func flushState() {
        guard stateIsDirty else { return }
        stateIsDirty = false
        plane?.state = currentState
    }

    // MARK: - Appearance and field changes

    /// The word model: `TypingLM/en.mtm` from the keyboard's bundle when the build has one (a local
    /// build with Hinglish words, git-ignored, see `Tools/build_typing_model.py --hinglish`), and
    /// otherwise, or when that file is refused, the module's own English model. One log line says
    /// which loaded.
    private static func loadWordModel() throws -> TypingModel {
        if let folder = Bundle.main.url(forResource: NextWordPredictor.Files.folderName, withExtension: nil) {
            let local = folder.appendingPathComponent("en.mtm")
            if FileManager.default.fileExists(atPath: local.path) {
                do {
                    let model = try TypingModel(url: local)
                    log.info("word model: local TypingLM/en.mtm, \(model.wordCount, privacy: .public) words")
                    return model
                } catch {
                    log.error("local word model refused: \(String(describing: error), privacy: .public)")
                }
            }
        }
        let model = try TypingModel.bundled()
        log.info("word model: bundled en.mtm, \(model.wordCount, privacy: .public) words")
        return model
    }

    /// The keyboard came up: read the field, start on the right page, and reset what belongs to
    /// the last field (a pending space, the double-space clock).
    func keyboardAppeared() {
        // The app writes settings and this extension process outlives the change; read them before
        // predictions, autocorrect or auto-capitalisation check them.
        Settings.shared.reloadFromDefaults()
        if !modelLoaded {
            modelLoaded = true
            do {
                let loaded = try Self.loadWordModel()
                model = loaded
                autocorrector = Autocorrector(model: loaded, lettersFrames: lettersFrames)
                rebuildSwipeDecoder()
                buildBias(model: loaded)
            } catch {
                Self.log.error("word model did not load: \(String(describing: error), privacy: .public)")
            }
        }
        syncAutocorrectLevel()
        preparePredictions()
        learner.appeared()
        refreshLexicon(force: true)
        readTraits()
        resetFieldState()
        engine.setPage(traits.keyboardKind.startPage)
        engine.setShift(.off)
        stateIsDirty = true
        refreshText()
        flushState()
    }

    /// The keyboard went away: drop what belongs to the last field's typing.
    func keyboardDisappeared() {
        if searchSink != nil { onSearchAbandoned() }
        noteDictationEdits()
        endDictation()
        learner.disappeared()
        tracker.reset()
        cancelLiveSwipe()
        swipeOffer = nil
        trackpadCursor = nil
    }

    /// The host changed the text, the selection or the field. Traits can differ between fields,
    /// so they are read again; the shift key and the strip follow the text, in the deferred
    /// pass.
    func textDidChange() {
        returnGate.noteHostChange()
        fieldCheckPending = true
        scheduleTextRefresh()
    }

    /// The keyboard is on screen. The field's traits can still be those of the last field when
    /// `keyboardAppeared` runs (`viewWillAppear`), so one deferred pass re-reads them, the
    /// field's identity, shift and the strip, whether or not the host reports a change.
    func keyboardDidAppear() {
        fieldCheckPending = true
        scheduleTextRefresh()
        plane?.syncAppearance()
    }

    /// The emoji panel's ABC key: back to the letters page.
    func showLetters() {
        engine.setPage(.letters)
        stateIsDirty = true
        flushState()
    }

    // MARK: - Emoji search

    /// Emoji search opened: letters, space, delete and return go to `sink`, and the keyboard grows
    /// to hold the search field and its row of results above the keys. The page is the letters
    /// page with shift off, and no suggestion, autocorrect, swipe or auto-shift state survives
    /// into it (each is dropped here and cannot start while the sink is set).
    func beginSearch(_ sink: @escaping (SearchKey) -> Void) {
        searchSink = sink
        swipeOffer = nil
        tracker.reset()
        pending.disarm()
        lastSpaceTime = nil
        cancelLiveSwipe()
        engine.setPage(.letters)
        engine.setShift(.off)
        autoShifted = false
        stateIsDirty = true
        searchExtraHeight = max(DS.Keyboard.emojiSearchRegionHeight - metrics.constants.stripHeight, 0)
        flushState()
        onHeightChange()
    }

    /// Emoji search closed: the keys type into the field again, and shift and the strip catch up
    /// with whatever the search typed there (emoji).
    func endSearch() {
        guard searchSink != nil else { return }
        searchSink = nil
        searchExtraHeight = 0
        stateIsDirty = true
        flushState()
        onHeightChange()
        scheduleTextRefresh()
    }

    /// Hands one effect to the search sink. True when it was one the search takes (so `apply`
    /// does nothing more with it); the cursor trackpad and swipes mean nothing to a query.
    private func routeToSearch(_ effect: TypingEffect, _ sink: (SearchKey) -> Void) -> Bool {
        switch effect {
        case .insert(let text, _):
            sink(text == "\n" ? .submit : .text(text))
            return true
        case .deleteBackward(let count):
            for _ in 0..<max(count, 1) { sink(.delete) }
            return true
        case .deleteWordBackward:
            sink(.deleteWord)
            return true
        case .moveCursor, .moveCursorLines, .swipeUpdate, .swipeEnded:
            return true
        default:
            return false
        }
    }

    /// The field's identity. `UITextDocumentProxy.documentIdentifier` is declared as a
    /// non-optional `UUID`, but a host can leave it nil, and bridging that nil to `UUID` traps:
    /// it crashed the keyboard in `runTextRefresh` on 2026-11-25. So it is read through the
    /// Objective-C runtime as an optional object.
    private func currentDocumentID() -> UUID? {
        guard let object = proxy() as? NSObject else { return nil }
        let selector = NSSelectorFromString("documentIdentifier")
        guard object.responds(to: selector),
              let value = object.perform(selector)?.takeUnretainedValue() as? NSUUID
        else { return nil }
        return value as UUID
    }

    /// Whether the keys now type into another field. The identity alone does not say: iOS can report
    /// none during a change of the text, and gives a field a new one when the keyboard comes up again.
    /// Taking either for a new field threw away the word being typed, which was then never corrected
    /// (2026-12-31). A new identity over the text this keyboard has just left is the same field. An empty
    /// one is not, once something was typed: every message starts empty, so it says nothing.
    private func checkField() {
        guard let id = currentDocumentID(), id != documentID else { return }
        let isEmpty = tracker.text?.isEmpty ?? true
        if documentID == nil || !isEmpty, let before = proxy().map(Self.contextBefore), isEmpty || !before.isEmpty,
            tracker.caughtUp(before) != nil
        {
            documentID = id
            return
        }
        // Letters typed before the field said who it is stay: they are used only if it reports them.
        var typed = tracker
        typed.forgetText()
        // Some apps name the field anew at every edit: a dictation that still stands in it goes on.
        let now = proxy().map { Self.contextBefore($0) + ($0.documentContextAfterInput ?? "") } ?? ""
        let standing = dictated.flatMap { DictationEdits.changes(from: $0, to: now) == nil ? nil : $0 }
        if standing != nil { dictated = nil }
        resetFieldState()
        (dictated, dictationWasSeen) = (standing, standing != nil)
        tracker = typed
    }

    private func resetFieldState() {
        documentID = currentDocumentID()
        pending.disarm()
        lastSpaceTime = nil
        autoShifted = false
        // Taps and the correction history belong to the text of the last field.
        tracker.reset()
        history.clear()
        learner.forgetPending()
        endDictation()
        hostReportedText = false
        lastWord = nil
        swipeOffer = nil
        returnGate = ReturnKeyGate()
        trackpadCursor = nil
    }

    /// Maps the proxy's traits onto `FieldTraits`. Each optional-looking property is read into
    /// an explicitly optional constant, because the protocol declares them optional and an
    /// unset one means the default.
    private func readTraits() {
        guard let proxy = proxy() else { return }
        let autocorrection: UITextAutocorrectionType? = proxy.autocorrectionType
        let spelling: UITextSpellCheckingType? = proxy.spellCheckingType
        let secure: Bool? = proxy.isSecureTextEntry
        let keyboard: UIKeyboardType? = proxy.keyboardType
        let capitalisation: UITextAutocapitalizationType? = proxy.autocapitalizationType
        let quotes: UITextSmartQuotesType? = proxy.smartQuotesType
        let dashes: UITextSmartDashesType? = proxy.smartDashesType
        let returnKey: UIReturnKeyType? = proxy.returnKeyType
        let waits: Bool? = proxy.enablesReturnKeyAutomatically
        let content: UITextContentType? = proxy.textContentType ?? nil
        returnWaitsForText = waits ?? false

        let next = FieldTraits(
            autocorrectionAllowed: autocorrection != .no,
            spellCheckingAllowed: spelling != .no,
            isSecure: secure ?? false,
            keyboardKind: Self.kind(of: keyboard),
            autocapitalization: autoCapitals ? Self.mode(of: capitalisation) : .none,
            smartQuotes: quotes != .no,
            smartDashes: dashes != .no,
            returnKeyTitle: Self.title(for: returnKey),
            namesItsContent: !(content?.rawValue ?? "").isEmpty)
        let prominent = Self.isProminent(returnKey)
        if next != traits || prominent != returnIsProminent {
            let kindChanged = next.keyboardKind != traits.keyboardKind
            traits = next
            returnIsProminent = prominent
            // An email or web address field has its own bottom row on the letters page.
            engine.setField(next.keyboardKind)
            // Focus moved to a field of another kind while the keyboard stayed up (a merchant
            // name, then an amount): open on that field's own page, as the stock keyboard
            // does. `keyboardAppeared` only runs when the keyboard comes up, so without this a
            // number field reached from a text field stayed on the letters page.
            if kindChanged, searchSink == nil { engine.setPage(next.keyboardKind.startPage) }
            stateIsDirty = true
        }
    }

    /// The country endings of the phone's region and languages, for the web endings.
    private static let webRegions: [String] = {
        let regions = [Locale.current.region] + Locale.preferredLanguages.map { Locale(identifier: $0).region }
        var endings: [String] = []
        for region in regions.compactMap({ $0?.identifier.lowercased() })
        where region.count == 2 && region.allSatisfy(\.isLetter) {
            let ending = region == "gb" ? ".uk" : "." + region
            if !endings.contains(ending) { endings.append(ending) }
        }
        return endings
    }()

    private static func kind(of type: UIKeyboardType?) -> FieldKeyboardKind {
        switch type {
        case .URL?: .url
        case .emailAddress?: .email
        case .numberPad?, .asciiCapableNumberPad?: .number
        case .decimalPad?: .decimal
        case .phonePad?, .namePhonePad?: .phone
        case .webSearch?: .webSearch
        case .twitter?: .social
        case .numbersAndPunctuation?: .numbersAndPunctuation
        default: .default
        }
    }

    private static func mode(of type: UITextAutocapitalizationType?) -> AutocapMode {
        switch type {
        case .none?: .none
        case .words?: .words
        case .allCharacters?: .allCharacters
        default: .sentences
        }
    }

    /// The word for a return key with a job; nil for a plain new line, which shows the glyph.
    private static func title(for type: UIReturnKeyType?) -> String? {
        switch type {
        case .send?: "send"
        case .search?, .google?, .yahoo?: "search"
        case .go?, .route?: "go"
        case .done?: "done"
        case .next?: "next"
        case .join?: "join"
        case .continue?: "continue"
        default: nil
        }
    }

    /// Apple's keyboard turns return blue when the field gives it a job that finishes something;
    /// moving on to the next field stays grey (seen on the owner's iPhone, 2026-12-30).
    private static func isProminent(_ type: UIReturnKeyType?) -> Bool {
        switch type {
        case nil, .default?, .continue?, .next?: false
        default: true
        }
    }

    // MARK: - Events

    /// One finger event, from the plane: the engine decides, `apply` carries it out.
    func handle(_ event: TouchEvent) {
        // Whether a touch may swipe is decided as the finger lands, from the setting as it stands
        // now.
        if case .began = event {
            if searchSink == nil { recheckAutoShift() }
            engine.swipeEnabled = searchSink == nil && swipeAllowed
            engine.startsWord = engine.swipeEnabled && !swipesJoin && startsWord
            plane?.swipeTrailWidth = swipeTrailWidth
        }
        if case .began(_, _, let time) = event { touchTime = time } else { touchTime = now }
        let effects = engine.handle(event, bias: biasForTouch())
        if !effects.isEmpty { apply(effects) }
    }

    /// Applies the engine's effects in order. Typing effects go through the text rules; the rest
    /// are calls on the plane. Once the batch is done, a change to the text re-evaluates shift
    /// and the suggestions, and a changed page or shift goes to the plane.
    private func apply(_ effects: [TypingEffect]) {
        var textChanged = false, swiped = false
        for effect in effects {
            if let sink = searchSink, routeToSearch(effect, sink) { continue }
            switch effect {
            case .insert(let text, let tap):
                if text == "\n", !returnActs() { continue }
                trackpadCursor = nil
                typeInsert(text, tap: tap)
                if text != "\n" { returnGate.noteTyped() }
                textChanged = true
            case .deleteBackward(let count):
                // The taps of the word lose the letters deleted. A delete after a swipe takes
                // one character, like any other delete: the owner asked for that over deleting
                // the whole word (2026-11-25).
                swipeOffer = nil
                trackpadCursor = nil
                deleteBackward(count)
                textChanged = true
            case .deleteWordBackward:
                swipeOffer = nil
                trackpadCursor = nil
                deleteWordBackward()
                textChanged = true
            case .moveCursor(let offset):
                swipeOffer = nil
                forgetText()
                moveCursor { $0.move(characters: offset) }
                textChanged = true
            case .moveCursorLines(let lines):
                swipeOffer = nil
                forgetText()
                moveCursor { $0.move(lines: lines) }
                textChanged = true
            case .showPopup(let kind, let alternates, let selected):
                showPopup(kind, alternates: alternates, selected: selected)
            case .hidePopup:
                plane?.hidePopup()
            case .setPage:
                // The engine has switched; the keys follow at once, because a pop-up later in this
                // batch is drawn over the new page's keys.
                stateIsDirty = true
                flushState()
            case .setShift:
                // The user's own shift (or the one after a capital): not the text's doing.
                autoShifted = false
                stateIsDirty = true
            case .trackpad(let active):
                trackpadCursor = nil
                plane?.setTrackpad(active)
            case .feedback:
                KeyFeedback.press(touchedAt: touchTime)
            case .showEmoji:
                onShowEmoji()
            case .globe:
                // The globe is a button over its key, which takes its touches itself.
                break
            case .swipeUpdate(let path):
                swipeUpdate(path)
            case .swipeEnded(let path, let times):
                if swipeEnded(path: path, times: times) { (textChanged, swiped) = (true, true) }
            }
        }
        if textChanged { textChangedByKeys() }
        // The preview has just left the strip and the other readings come with this pass: together they are
        // one drawing. A turn apart they were two, about 5 ms each on the phone (2026-12-31).
        if swiped { runTextRefresh() }
        flushState()
    }

    private func showPopup(_ kind: KeyKind, alternates: [String], selected: Int?) {
        guard let plane, let keycap = engine.frames.first(where: { $0.kind == kind })?.keycap else { return }
        plane.showPopup(
            kind, alternates: alternates, selected: selected,
            row: engine.accentRow(over: keycap, entries: alternates))
    }

    /// Moves the cursor by what `step` works out in the trackpad's copy of the text, which is
    /// read when the first move of a hold needs it and again when the cursor left it.
    private func moveCursor(_ step: (inout TrackpadCursor) -> Int) {
        guard let proxy = proxy() else { return }
        var cursor = trackpadCursor.flatMap { $0.isStale ? nil : $0 }
            ?? TrackpadCursor(
                before: proxy.documentContextBeforeInput ?? "", after: proxy.documentContextAfterInput ?? "",
                lineWidth: Double(metrics.width - DS.Keyboard.hostTextMargins))
        let offset = step(&cursor)
        trackpadCursor = cursor
        if offset != 0 { proxy.adjustTextPosition(byCharacterOffset: offset) }
    }

    /// Whether return acts now. Read from the field at the press, because the strip's pass that
    /// last looked at it may be a key behind.
    private func returnActs() -> Bool {
        guard returnWaitsForText, let proxy = proxy() else { return true }
        return returnGate.allowsReturn(waitsForText: true, hasText: Self.hasText(proxy))
    }

    private static func hasText(_ proxy: UITextDocumentProxy) -> Bool {
        proxy.hasText || proxy.documentContextBeforeInput?.isEmpty == false
            || proxy.documentContextAfterInput?.isEmpty == false
    }

    /// The text before the cursor as the host reports it, with ordinary spaces.
    private static func contextBefore(_ proxy: UITextDocumentProxy) -> String {
        TextRules.plainSpaces(proxy.documentContextBeforeInput ?? "")
    }

    /// Text is selected, so the next insertion or deletion replaces it and not the word before it.
    private static func hasSelection(_ proxy: UITextDocumentProxy) -> Bool {
        proxy.selectedText?.isEmpty == false
    }

    // MARK: - Typing

    /// Rules that read the text and change letters apply in ordinary prose fields.
    private var textRulesApply: Bool {
        traits.autocorrectionAllowed && isProseField
    }

    /// Not a password, an address, a number or a phone field.
    private var isProseField: Bool {
        guard !traits.isSecure else { return false }
        return traits.keyboardKind.isProse
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// How much of the text before the cursor the strip and autocorrect read.
    private static let contextLimit = 400

    /// One typed string. A single character goes through the rules; anything longer (an accent
    /// the engine already cased, a double-space replacement) goes in as it is. `tap` is where a
    /// letter key lifted: the word's taps, for autocorrect.
    private func typeInsert(_ text: String, tap: CGPoint?) {
        // A swiped word is the last thing typed until this key; it is owed a space, which a letter
        // claims below and anything else leaves alone.
        let owed = swipeOffer
        swipeOffer = nil
        guard let proxy = proxy() else { return }
        guard text.count == 1, let mark = text.first else {
            // ".com" sits against a tapped suggestion, as a full stop does.
            if let first = text.first, pending.takesSpace(before: first), !Self.hasSelection(proxy),
                Self.contextBefore(proxy).last == " "
            {
                proxy.deleteBackward()
                tracker.dropLast(1)
            }
            pending.disarm()
            lastSpaceTime = nil
            lastEditTime = now
            tracker.insert(text)
            proxy.insertText(text)
            return
        }
        // An ordinary letter or digit goes straight in. Nothing below applies to it unless a
        // suggestion's space or a swipe's owed space is waiting, and reading the text before the
        // cursor first is a round trip to the host app on the main thread for every key: the
        // owner felt typing as "heavy" beside the stock keyboard on 2026-11-25, which reads
        // nothing and runs inside the app.
        if owed == nil, !pending.isArmed, mark.isLetter || mark.isNumber {
            lastSpaceTime = nil
            lastEditTime = now
            proxy.insertText(text)
            if mark.isLetter, let tap {
                tracker.append(letter: text, at: tap)
            } else {
                tracker.insert(text)
            }
            return
        }
        var before = Self.contextBefore(proxy)

        // Over a selection the key only replaces it: every rule below deletes back from the cursor,
        // and the first deletion would take the selection instead.
        if Self.hasSelection(proxy) {
            pending.disarm()
            lastSpaceTime = nil
            let typed = TextRules.smartQuote(mark, before: before, enabled: traits.smartQuotes && isProseField)
            proxy.insertText(typed)
            settle(on: before + typed, touched: mark.isLetter)
            return
        }
        before = caughtUp(before)
        // Asked before anything below changes the tracker: only a word written here is counted.
        let counts = countsWord(swiped: owed, proxy: proxy)

        if mark == " " {
            typeSpace(before: before, proxy: proxy, finishesWord: owed == nil, countsWord: counts)
            return
        }

        // A mark that closes a word takes the space a tapped suggestion typed.
        if pending.takesSpace(before: mark), before.last == " " {
            before = replaceEnd(of: before, count: 1, with: "", proxy: proxy)
        }
        pending.disarm()
        lastSpaceTime = nil

        // A closing mark or a new line ends the word, so the word is checked before it goes in: a
        // message sent with return has its last word corrected, as on the stock keyboard. A swiped
        // word was chosen by the decoder and is not checked again.
        if owed == nil, mark == "\n" || PendingSpace.closingMarks.contains(mark) {
            before = expandShortcut(before: before, proxy: proxy)
                ?? finishWord(before: before, terminator: String(mark))
        }

        if textRulesApply, autoCapitals, let fix = TextRules.standaloneI(before: before, typed: mark) {
            before = perform(fix, on: before)
        }

        // The space a swipe left owed goes in ahead of a letter. Marks and the space key sit
        // against the word, so punctuation never has a space to take back.
        if let owed, mark.isLetter, !swipesJoin, owed.isConsistent(with: before) {
            if counts { learnWord(endingIn: before) }
            proxy.insertText(" ")
            before += " "
        }

        switch mark {
        case "'", "\"":
            let quote = TextRules.smartQuote(mark, before: before, enabled: traits.smartQuotes && isProseField)
            proxy.insertText(quote)
            settle(on: before + quote, touched: true)
        case "-":
            if let dash = TextRules.smartDash(before: before, enabled: traits.smartDashes && isProseField) {
                settle(on: perform(dash, on: before))
            } else {
                proxy.insertText("-")
                settle(on: before + "-")
            }
        default:
            proxy.insertText(String(mark))
            // A letter key's lift is one more tap of the word; everything else ends the word.
            if mark.isLetter, let tap {
                if tracker.text != before { settle(on: before) }
                lastEditTime = now
                tracker.append(letter: String(mark), at: tap)
            } else {
                settle(on: before + String(mark), touched: true)
                if counts, mark == "\n" || PendingSpace.closingMarks.contains(mark) { learnWord(endingIn: before) }
            }
        }
    }

    private func typeSpace(before: String, proxy: UITextDocumentProxy, finishesWord: Bool, countsWord: Bool) {
        var before = before
        let time = now
        if pending.consumeSpace(), before.last == " " {
            // The suggestion already typed this space. The press still counts toward the
            // double space, so two quick presses after a suggestion give a period.
            lastSpaceTime = time
            return
        }
        if isProseField,
            let period = TextRules.doubleSpacePeriod(before: before, lastSpaceTime: lastSpaceTime, now: time)
        {
            // With auto-capitalisation off the period still goes in, without the shift after it.
            settle(
                on: perform(
                    autoCapitals ? period : period.filter { if case .setShift = $0 { false } else { true } }, on: before))
            lastSpaceTime = nil
            return
        }
        // A text replacement's shortcut ("addr") expands before autocorrect looks at the word,
        // which never changes it: the shortcuts are system words.
        if finishesWord, let expanded = expandShortcut(before: before, proxy: proxy) {
            proxy.insertText(" ")
            settle(on: expanded + " ")
            lastSpaceTime = time
            return
        }
        if finishesWord {
            before = finishWord(before: before, terminator: " ")
            if textRulesApply, autoCapitals, let fix = TextRules.standaloneI(before: before, typed: " ") {
                before = perform(fix, on: before)
            }
        }
        proxy.insertText(" ")
        settle(on: before + " ")
        if countsWord { learnWord(endingIn: before) }
        lastSpaceTime = time
    }

    /// The keyboard has just left `text` before the cursor. `touched` says its last word is still being
    /// typed by hand; any other word is as its owner wants it, and autocorrect leaves it alone.
    private func settle(on text: String, touched: Bool = false) {
        tracker.settle(on: text, touched: touched)
        lastEditTime = now
    }

    /// The text before the cursor is not known until the host has had time to report it.
    private func forgetText() {
        tracker.reset()
        lastWord = nil
        lastEditTime = now
    }

    /// `before` with the last few keys in it, when the host has not reported them yet
    /// (`WordTapTracker.caughtUp`).
    private func caughtUp(_ before: String) -> String {
        guard now - lastEditTime < WordTapTracker.hostLag else {
            tracker.resync(with: before)
            return before
        }
        guard let current = tracker.caughtUp(before) else {
            // The host changed the text, or it is not known: nothing is corrected from a report that
            // may be a key behind, because the deletions would take the wrong letters.
            tracker.reset()
            return before
        }
        return current
    }

    // MARK: - Autocorrect

    /// Expands the text replacement whose shortcut ends `before`, when the cursor is at that
    /// shortcut's end. Returns the text before the cursor afterwards, nil when nothing expanded.
    private func expandShortcut(before: String, proxy: UITextDocumentProxy) -> String? {
        guard isProseField, !replacements.isEmpty, tracker.isTouched,
            let match = replacements.expansion(forTextBefore: before),
            proxy.documentContextAfterInput?.first?.isLetter != true, !Self.hasSelection(proxy)
        else { return nil }
        expand(match, textBefore: before, proxy: proxy)
        return before.dropLast(match.shortcut.count) + match.phrase
    }

    /// Takes the last `count` characters before the cursor and types `text` in their place. Every change of
    /// a word goes through here: an app may report each deletion on its own, so the tracker is told of each,
    /// and a report of a change half made is then known to be late. Without that it read as the app's own
    /// edit, and a letter typed next was put against a swiped word (2026-12-31). Returns the text before the cursor.
    @discardableResult
    private func replaceEnd(of before: String, count: Int, with text: String, proxy: UITextDocumentProxy) -> String {
        tracker.settle(on: before)
        for _ in 0..<count {
            proxy.deleteBackward()
            tracker.dropLast(1)
        }
        if !text.isEmpty { proxy.insertText(text) }
        let after = String(before.dropLast(count)) + text
        settle(on: after)
        return after
    }

    /// Types a text replacement's phrase in place of its shortcut and remembers the pair, so the
    /// strip offers the shortcut back like any corrected word.
    private func expand(_ match: TextReplacements.Match, textBefore: String, proxy: UITextDocumentProxy) {
        replaceEnd(of: textBefore, count: match.shortcut.count, with: match.phrase, proxy: proxy)
        history.record(
            original: match.shortcut, replacement: match.phrase,
            textBeforeWord: String(textBefore.dropLast(match.shortcut.count)))
        lastWord = nil
    }

    /// A space or closing mark is about to be typed: the word before the cursor ends. Decodes its
    /// taps, asks the policy, and on a replacement deletes the word and types the fix in its
    /// place (smart quotes turn the contraction's apostrophe curly). The offer to take it back
    /// starts here. Without taps (the word was typed before the keyboard appeared, or the host
    /// changed it) the contraction rule still applies. Returns the text before the cursor as it
    /// now stands; the caller settles the tracker on it with what ended the word.
    private func finishWord(before: String, terminator: String) -> String {
        defer { history.closeReopened() }
        let last = lastWord
        lastWord = nil
        guard textRulesApply, autocorrector != nil, let proxy = proxy() else { return before }
        // A word the owner chose, dictated or pasted, or one that was already there, is meant as it is.
        guard tracker.isTouched else { return before }
        // A word cut in two by the cursor is not the word the taps describe.
        if proxy.documentContextAfterInput?.first?.isLetter == true { return before }
        // With text selected the first deletion takes the selection, not the word's last letter.
        if Self.hasSelection(proxy) { return before }
        refreshLexicon()
        syncAutocorrectLevel()
        guard let autocorrector else { return before }
        let tail = Self.predictionTail(of: before)
        // The word before this one is weighed again now that this one is known.
        let (revision, evaluation) = autocorrector.wordEnd(
            textBefore: tail, last: last, tracker: tracker, field: traits, predictions: answers)
        guard let result = evaluation else { return before }
        let word = WordAtCursor.trailingWord(of: before)
        // The owner put this very word back after it was corrected here: it is meant.
        if let refused = history.retyped(word, textBeforeWord: result.word.textBeforeWord) {
            self.autocorrector?.recordUndo(refused)
            keepWord(word)
        }
        let kept = history.isKept(word)
        let replacement = kept ? nil : result.replacement
        let typed = replacement.map { fieldForm($0.text, typedWord: word) } ?? word
        logDecision(result, revised: revision != nil)
        if !kept { lastWord = autocorrector.finished(result, text: typed) { fieldForm($0, typedWord: word) } }
        guard replacement != nil || revision != nil else { return before }

        // Everything that changes is taken out and typed again in one go.
        let old = revision.map { $0.old + " " } ?? ""
        let new = revision.map { $0.new + " " } ?? ""
        // The host may report the text as it is now, before the space goes in.
        let changed = replaceEnd(of: before, count: (old + word).count, with: new + typed, proxy: proxy)
        let head = String(before.dropLast((old + word).count))
        if let revision {
            history.record(original: revision.typed, replacement: revision.new, textBeforeWord: head)
            // It was counted as it stood until now.
            if TypingLearningPolicy.allows(traits) { learner.noteRevision(of: revision.old, to: revision.new, after: head) }
        }
        if replacement != nil { history.record(original: word, replacement: typed, textBeforeWord: head + new) }
        return changed
    }

    /// Works out in the background what the end of the word being typed would decide, after each letter
    /// and at each answer of the language model. A badly jumbled word took up to 32 ms of the main
    /// thread at the space on a Mac, and the touches that waited were felt as a burst of haptics
    /// (owner, 2026-12-31). Nothing here is shown or typed: `finishWord` finds the decoding in the
    /// autocorrector's memo. Work that a newer letter has overtaken is not begun.
    private func prepareWordEnd(textBefore tail: String) {
        guard textRulesApply, tracker.isTouched, let autocorrector else { return }
        let generation = wordEndGeneration.withLock { value -> Int in
            value += 1
            return value
        }
        let (last, tracker, field, answers, latest) = (lastWord, self.tracker, traits, self.answers, wordEndGeneration)
        wordEndQueue.async {
            guard latest.withLock({ $0 }) == generation else { return }
            _ = autocorrector.wordEnd(
                textBefore: tail, last: last, tracker: tracker, field: field, predictions: answers)
        }
    }

    /// The end of `before` cut where the language model's text is cut: at a fixed distance from the
    /// start of the word being typed, so its answer is for exactly this text.
    private static func predictionTail(of before: String) -> String {
        let word = WordAtCursor.trailingWord(of: before)
        return String(before.dropLast(word.count).suffix(contextLimit)) + word
    }

    /// A correction as the field gets it: the owner's casing rule and the field's apostrophe.
    private func fieldForm(_ text: String, typedWord: String) -> String {
        smartApostrophes(Self.casedReplacement(text, typedWord: typedWord, autoCapitals: autoCapitals))
    }

    /// Why a word was left or changed, with no word in it: the one trace of a correction that did
    /// not come. `taps` says whether the word still had its own.
    private func logDecision(_ result: Autocorrector.Evaluation, revised: Bool) {
        let outcome = switch result.decision {
        case .keep(let reason): "kept, \(reason)"
        case .replace(let replacement): "changed, \(replacement.kind)"
        }
        let taps = tracker.taps(matching: result.word.text) != nil
        let sentence = answers[result.word.textBeforeWord] != nil
        Self.log.info(
            "word end: \(outcome, privacy: .public), taps \(taps), sentence \(sentence), word before revised \(revised)")
    }

    /// "im" becomes "I'm" by the contraction rule; with auto-capitalisation off a word typed in
    /// lowercase keeps its lowercase start ("i'm"). The space and the strip's pill both use it.
    nonisolated static func casedReplacement(_ text: String, typedWord: String, autoCapitals: Bool) -> String {
        guard !autoCapitals, typedWord == typedWord.lowercased(), let first = text.first, first.isUppercase else {
            return text
        }
        return first.lowercased() + text.dropFirst()
    }

    /// The model stores a straight apostrophe; with smart quotes on the field gets the curly one.
    private func smartApostrophes(_ text: String) -> String {
        traits.smartQuotes ? text.replacingOccurrences(of: "'", with: "\u{2019}") : text
    }

    /// The strip's leading chip: puts the original word back in place of the replacement, with
    /// no space, and refuses that fix for the session (`RejectionSet.recordUndo`).
    func chooseUndo() {
        guard let proxy = proxy() else { return }
        KeyFeedback.press()
        let before = caughtUp(Self.contextBefore(proxy))
        let after = proxy.documentContextAfterInput?.first
        lastWord = nil
        // The field is read again: the entry stands only if it still offers at this cursor.
        if let entry = history.offer(textBefore: before, nextCharacter: after) {
            if Self.hasSelection(proxy) { proxy.deleteBackward() }
            replaceEnd(of: before, count: entry.replacement.count, with: entry.original, proxy: proxy)
            autocorrector?.recordUndo(
                UndoOffer(original: entry.original, replacement: entry.replacement, terminator: ""))
            history.remove(entry)
            if TypingLearningPolicy.allows(traits) {
                learner.takeBack(entry.replacement, after: String(before.dropLast(entry.replacement.count)))
            }
            keepWord(entry.original)
        }
        swipeOffer = nil
        pending.disarm()
        lastSpaceTime = nil
        textChangedByKeys()
        flushState()
    }

    /// Keeps the autocorrector's level in step with Settings. Cheap when nothing changed.
    private func syncAutocorrectLevel() {
        let level = AutocorrectLevel(rawValue: Settings.shared.autocorrectStrength.rawValue) ?? .normal
        autocorrector?.setLevel(level)
    }

    /// Rebuilds the owner's lexicon when the Murmur dictionary changed (its revision moved) or
    /// the system's words arrived. The dictionary is reloaded by `KeyboardDictation` right after
    /// this controller's `keyboardAppeared`, so the revision is checked again at each word end.
    private func refreshLexicon(force: Bool = false) {
        let store = DictionaryStore.shared
        guard force || store.revision != lexiconRevision || learner.revision != learnedRevision else { return }
        lexiconRevision = store.revision
        learnedRevision = learner.revision
        guard let model else { return }
        var lexicon = UserLexicon(entries: store.entries, systemWords: systemWords)
        if learner.isOn {
            let (learned, day) = (learner.model, learner.today)
            lexicon = UserLexicon(
                entries: store.entries, systemWords: systemWords,
                keptWords: learned.ownWords(on: day) { model.id(of: $0) != nil })
            lexicon.familiar = learned.familiarity(on: day) { word in
                model.id(of: word).map { pow(10, Double(model.unigram($0))) }
            }
        }
        autocorrector?.lexicon = lexicon
        swipeMemo = SwipeMemo()
        // A swipe under way goes on with the new words: its old ones would fill the new memo.
        swipeLive?.lexicon = lexicon
        swipeLive?.autocorrector = autocorrector
    }

    /// Whether the word before the cursor is one to count when it ends: typed or swiped just now, or
    /// put back. Not one that was dictated, pasted or already there, nor half a word cut by the cursor.
    private func countsWord(swiped: SwipeOffer?, proxy: UITextDocumentProxy) -> Bool {
        guard tracker.isTouched || swiped != nil || learner.pendingKeep != nil else { return false }
        return proxy.documentContextAfterInput?.first?.isLetter != true
    }

    /// A word has ended and stands in the field as the owner left it: it is counted, where the field
    /// is plain writing (`TypingLearningPolicy`).
    private func learnWord(endingIn text: String) {
        guard searchSink == nil, TypingLearningPolicy.allows(traits) else { return }
        learner.noteWordEnd(in: text) { [model] in model?.id(of: $0) != nil }
        if let dictated { learner.noteEdits(from: dictated, to: text + (proxy()?.documentContextAfterInput ?? "")) }
    }

    /// Looks at what has become of the dictation in the field, a word of it put right last perhaps.
    private func noteDictationEdits() {
        guard let dictated, let proxy = proxy(), TypingLearningPolicy.allows(traits) else { return }
        learner.noteEdits(from: dictated, to: Self.contextBefore(proxy) + (proxy.documentContextAfterInput ?? ""))
    }

    /// The dictation was sent or left behind: what the owner changed in it counts now, and what they
    /// type next is another text.
    private func endDictation() {
        guard dictated != nil else { return }
        dictated = nil
        let terms = Set(dictionaryTerms.map(UserLexicon.fold))
        learner.settleEdits { terms.contains($0) }
    }

    private var dictionaryTerms: [String] { DictionaryStore.shared.entries.filter(\.isEnabled).map(\.write) }

    // MARK: What dictation takes from typing

    /// Dictated text with the words put right that the voice model is known to hear wrong for this
    /// owner, by their own changes and by the words they write.
    func putRight(_ text: String) -> String {
        guard let model else { return text }
        let learned = learner.isOn ? learner.model : PersonalModel()
        return learned.putRight(
            text, on: learner.today, terms: dictionaryTerms, names: Set(systemWords.map(UserLexicon.fold)),
            isHindi: isHindiWord
        ) { word in
            model.id(of: word).map { pow(10, Double(model.unigram($0))) }
        }
    }

    /// The owner's own words, for a voice model that can be told what to expect.
    func ownWords(limit: Int) -> [String] {
        guard learner.isOn, let model else { return [] }
        return learner.model.ownWords(on: learner.today, limit: limit) { model.id(of: $0) != nil }
    }

    /// Whether a word is one of the owner's contacts or terms, by its folded form.
    var isName: (String) -> Bool {
        let names = Set((systemWords + dictionaryTerms).map(UserLexicon.fold))
        return { names.contains($0) }
    }

    /// Whether a word is one that people write in Hindi and not in English, from the local word list
    /// (`Tools/build_typing_model.py --hinglish`): what it has and the English one lacks. A build without that
    /// list knows none.
    var isHindiWord: @Sendable (String) -> Bool {
        guard let model, let english = try? TypingModel.bundled(), model !== english else { return { _ in false } }
        return { model.id(of: $0) != nil && english.id(of: $0) == nil }
    }

    /// How often the owner wrote a word this way.
    func uses(of word: String) -> Double { learner.isOn ? learner.model.uses(of: word, on: learner.today) : 0 }

    /// The owner put this word back: it is not corrected in this field again, and if the word list
    /// lacks it, nor in any other once the word has ended.
    private func keepWord(_ word: String) {
        history.keep(word)
        guard TypingLearningPolicy.allows(traits) else { return }
        learner.keep(word)
    }

    /// The system's supplementary lexicon (`requestSupplementaryLexicon`: contact names and text
    /// replacements) arrived as (`userInput`, `documentText`) pairs. A pair whose sides are the
    /// same word is a contact's name: a system word. Any other pair is a text replacement: its
    /// shortcut is a system word, so autocorrect never changes "addr" to "add", and its phrase is
    /// not (a whole address is not a word).
    func setSystemLexicon(_ pairs: [(shortcut: String, phrase: String)]) {
        replacements = TextReplacements(pairs: pairs)
        var words: [String] = []
        for pair in pairs where UserLexicon.fold(pair.shortcut) == UserLexicon.fold(pair.phrase) {
            words.append(pair.phrase)
        }
        words += replacements.shortcuts
        var seen = Set<String>()
        systemWords = words.filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(Self.systemWordLimit).map { $0 }
        refreshLexicon(force: true)
    }

    // MARK: - Next-letter bias

    /// Builds the bias tables once, on a background task: one pass over the model's unigram
    /// column, which is too long for the typing path. The cache serves no bias until it lands.
    private func buildBias(model: TypingModel) {
        guard biasTask == nil else { return }
        biasTask = Task.detached(priority: .utility) { [weak self] in
            let bias = NextLetterBias(model: model)
            await self?.installBias(bias)
        }
    }

    private func installBias(_ bias: NextLetterBias) {
        biasCache.install(bias)
    }

    /// The log-odds for this touch, only in fields that take autocorrect and on the letters page.
    private func biasForTouch() -> [String: Double] {
        guard searchSink == nil, engine.page == .letters, AutocorrectPolicy.allows(traits) else { return [:] }
        // A swiped word is followed by an owed space, so the next letter starts a new word and the
        // swiped one's letters say nothing about it.
        guard swipeOffer == nil else { return [:] }
        return biasCache.logOdds(tracker: tracker)
    }

    /// Effects a text rule asked for: the rules speak in the engine's vocabulary, and only these
    /// three ever appear in what they return.
    /// Returns `before`, the text before the cursor, as they leave it.
    private func perform(_ effects: [TypingEffect], on before: String) -> String {
        var before = before
        guard let proxy = proxy() else { return before }
        for effect in effects {
            switch effect {
            case .deleteBackward(let count):
                before = replaceEnd(of: before, count: count, with: "", proxy: proxy)
            case .insert(let text, _):
                before = replaceEnd(of: before, count: 0, with: text, proxy: proxy)
            case .setShift(let state):
                engine.setShift(state)
                autoShifted = state == .on
                stateIsDirty = true
            default:
                break
            }
        }
        return before
    }

    private func deleteBackward(_ count: Int) {
        guard let proxy = proxy() else { return }
        if !history.entries.isEmpty {
            history.noteDeletion(textBefore: tracker.text ?? Self.contextBefore(proxy))
        }
        pending.disarm()
        lastSpaceTime = nil
        // Selected text goes as one, and what stands before it stays.
        if Self.hasSelection(proxy) { tracker.reset() } else { tracker.dropLast(count) }
        lastEditTime = now
        for _ in 0..<count { proxy.deleteBackward() }
    }

    /// Deletes back to the start of the previous word: the spaces before the cursor, then the
    /// word or the one mark before them. A line break is its own step.
    private func deleteWordBackward() {
        guard let proxy = proxy() else { return }
        pending.disarm()
        lastSpaceTime = nil
        if Self.hasSelection(proxy) {
            forgetText()
            proxy.deleteBackward()
            return
        }
        let text = caughtUp(Self.contextBefore(proxy))
        history.noteDeletion(textBefore: text)
        let before = Array(text.suffix(120))
        guard var index = before.indices.last else {
            forgetText()
            proxy.deleteBackward()
            return
        }
        var count = 0
        if before[index].isNewline {
            replaceEnd(of: text, count: 1, with: "", proxy: proxy)
            return
        }
        while index >= 0, before[index].isWhitespace, !before[index].isNewline {
            count += 1
            index -= 1
        }
        if index >= 0 {
            if Self.isWordCharacter(before[index]) {
                while index >= 0, Self.isWordCharacter(before[index]) {
                    count += 1
                    index -= 1
                }
            } else if !before[index].isNewline {
                count += 1
            }
        }
        replaceEnd(of: text, count: max(count, 1), with: "", proxy: proxy)
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "'" || character == "’"
    }

    // MARK: - Text from elsewhere

    /// Text typed by something other than the keys (the emoji panel, the history panel). It
    /// ends a pending suggestion space like any other key.
    func insertExternal(_ text: String) {
        pending.disarm()
        lastSpaceTime = nil
        swipeOffer = nil
        lastWord = nil
        lastEditTime = now
        tracker.insert(text, touched: false)
        proxy()?.insertText(text)
        returnGate.noteTyped()
        textChangedByKeys()
        flushState()
    }

    func deleteExternal() {
        swipeOffer = nil
        deleteBackward(1)
        textChangedByKeys()
        flushState()
    }

    /// Dictation typed into the field on its own. Shift and the strip catch up.
    func noteDictationInserted(_ text: String) {
        readTraits()
        if TypingLearningPolicy.allows(traits) {
            learner.noteDictation(text) { [model] in model?.id(of: $0) != nil }
            dictated = (dictated.map { $0 + " " } ?? "") + text
            dictationWasSeen = false
        }
        returnGate.noteTyped()
        pending.disarm()
        lastSpaceTime = nil
        swipeOffer = nil
        forgetText()
        textChangedByKeys()
        flushState()
    }

    /// Dictation asks, as it types, whether the first letter is to be capital: the shift key's
    /// state. A one-shot shift is spent by it, as a typed capital spends it; caps lock stays.
    func takeShiftForDictation() -> Bool {
        let wasOn = engine.shift != .off
        if engine.shift == .on {
            engine.setShift(.off)
            autoShifted = false
            stateIsDirty = true
            flushState()
        }
        return wasOn
    }

    // MARK: - Shift

    private func textChangedByKeys() {
        onTextChangedByKeys()
        scheduleTextRefresh()
    }

    /// Asks for one pass over shift and the strip at the end of this run-loop turn. Any number
    /// of requests before it runs make one pass: each key used to read the field's text twice
    /// and publish to SwiftUI before the next touch was handled.
    private func scheduleTextRefresh() {
        textRefreshPending = true
        guard !textRefreshScheduled else { return }
        textRefreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.runTextRefresh()
        }
    }

    private func runTextRefresh() {
        textRefreshScheduled = false
        // While searching nothing reads the field: the strip is not shown, and shift must not
        // follow the field's text. `endSearch` asks for the pass again.
        guard searchSink == nil else { return }
        guard textRefreshPending else { return }
        textRefreshPending = false
        plane?.syncAppearance()
        if fieldCheckPending {
            fieldCheckPending = false
            checkField()
        }
        // The traits are read on every pass, not only after the host reported a change. At
        // `viewWillAppear` the proxy can still hold the previous field's (or no) traits, and
        // `autocapitalizationType` then reads `.none`; a fresh Notes note stayed lowercase on a
        // device because nothing read it again. The reads are cheap, and a changed value marks
        // the plane dirty, so the shift key follows in this same pass.
        readTraits()
        refreshText()
        flushState()
    }

    /// Reads the field's text once and brings shift and the strip in step with it. Auto-shift is
    /// recomputed on every call, including for an empty field where nothing has been typed: the
    /// first capital of a new note depends on the traits alone.
    private func refreshText() {
        guard let proxy = proxy() else { return }
        var before = Self.contextBefore(proxy)
        let after = proxy.documentContextAfterInput
        // The host's report may be a few keys behind: the newest text stands for a late one, and the
        // field is looked at again once it has had time to arrive. After that the host is right.
        if now - lastEditTime < WordTapTracker.hostLag {
            // A report that fits nothing costs the word only if the field still disagrees at its end.
            before = tracker.caughtUp(before) ?? before
            checkAgainAfterLag()
        } else {
            // The app emptied the field: a message sent with its own button, which no key ends.
            if before.isEmpty, hostReportedText, (after ?? "").isEmpty, tracker.isTouched || swipeOffer != nil,
                lastEditMayTeach, let sent = tracker.text, !sent.isEmpty
            {
                learnWord(endingIn: sent)
            }
            if dictated != nil {
                // A field that shows nothing beside the cursor may still hold text, or a selection.
                if !Self.hasText(proxy), proxy.selectedText?.isEmpty ?? true {
                    if dictationWasSeen { endDictation() }
                } else {
                    dictationWasSeen = true
                    noteDictationEdits()
                }
            }
            tracker.resync(with: before)
        }
        if !before.isEmpty { hostReportedText = true }
        // The original of a replaced word is offered wherever the cursor sits at its end.
        let entry = swipeOffer == nil ? history.offer(textBefore: before, nextCharacter: after?.first) : nil
        if entry?.original != undoChip { undoChip = entry?.original }
        if let offer = swipeOffer, !offer.isConsistent(with: before) { swipeOffer = nil }
        recomputeAutoShift(before: before)
        let acts = returnGate.allowsReturn(waitsForText: returnWaitsForText, hasText: returnWaitsForText && Self.hasText(proxy))
        if acts != returnIsEnabled {
            returnIsEnabled = acts
            stateIsDirty = true
        }
        if let model {
            biasCache.noteText(
                before: String(before.suffix(Self.contextLimit)),
                followedByLetter: after?.first?.isLetter == true, model: model)
        }
        refreshSuggestions(before: before, after: after)
    }

    /// One more pass over the text once the host has had time to report the last edit. One is
    /// waiting at most; if keys land meanwhile, their own passes ask again.
    private func checkAgainAfterLag() {
        guard !lagCheckScheduled else { return }
        lagCheckScheduled = true
        // Counted from the last edit, so that a deletion is seen before the finger gets to Send.
        let left = max(lastEditTime + WordTapTracker.hostLag - now, 0) + 0.005
        DispatchQueue.main.asyncAfter(deadline: .now() + left) { [weak self] in
            self?.lagCheckScheduled = false
            self?.scheduleTextRefresh()
        }
    }

    /// Turns shift on when the text asks for a capital next, and takes back only a shift that
    /// the text itself turned on. A tapped shift stays; caps lock is never touched.
    /// Settings, Auto-capitalisation. Off, the field reads as asking for no capitals, so no
    /// automatic shift is set anywhere; a lone "i" stays as typed and "im" becomes "i'm".
    private var autoCapitals: Bool { Settings.shared.autoCapitalise }

    /// The trail's thickness for the Settings choice.
    private var swipeTrailWidth: CGFloat {
        switch Settings.shared.swipeTrail {
        case .thin: DS.Keyboard.swipeTrailWidthThin
        case .regular: DS.Keyboard.swipeTrailWidth
        case .thick: DS.Keyboard.swipeTrailWidthThick
        case .bold: DS.Keyboard.swipeTrailWidthBold
        }
    }

    /// At a touch-down: a shift that this keyboard turned on by itself is checked against the
    /// text as it stands now, and taken back if the text no longer starts a sentence. Auto-shift
    /// is otherwise only worked out after a change to the text or a call from the host, and a
    /// host can call with an empty or partial context (Notes after a pause is the suspect), which
    /// reads as a sentence start and leaves shift on until the next key. On 2026-11-25 words
    /// swiped or typed after a pause came out capitalised mid-sentence. The read costs one call
    /// to the proxy and only happens while an automatic shift is on. A shift the owner tapped is
    /// never touched.
    private func recheckAutoShift() {
        guard autoShifted, engine.shift == .on, let proxy = proxy() else { return }
        let before = Self.contextBefore(proxy)
        guard !TextRules.autoShift(before: before, autocapitalization: traits.autocapitalization) else { return }
        engine.setShift(.off)
        autoShifted = false
        stateIsDirty = true
        flushState()
    }

    private func recomputeAutoShift(before: String) {
        let wants = TextRules.autoShift(before: before, autocapitalization: traits.autocapitalization)
        switch engine.shift {
        case .capsLock:
            break
        case .off:
            if wants {
                engine.setShift(.on)
                autoShifted = true
                stateIsDirty = true
            }
        case .on:
            if !wants, autoShifted {
                engine.setShift(.off)
                autoShifted = false
                stateIsDirty = true
            }
        }
    }

    // MARK: - Suggestions

    /// Suggestions help in prose fields that accept autocorrection. A word cut in the middle
    /// (letters right after the cursor) has nothing to complete.
    private var suggestionsAllowed: Bool {
        traits.autocorrectionAllowed && isProseField
    }

    /// The strip's cells for the text before the cursor. Assigned only when they differ, so
    /// SwiftUI does not render the strip for a keystroke that changed nothing in it.
    private func refreshSuggestions(before: String, after: String?) {
        // Every refresh supersedes the ones before it; a result computed for older text is
        // dropped when it arrives.
        let generation = suggestionGeneration.withLock { value -> Int in
            value += 1
            return value
        }
        // Right after a swipe the strip offers the swipe's other readings, until anything else
        // edits the text. With none to offer it falls through to the word's usual strip.
        if let offer = swipeOffer, !offer.alternatives.isEmpty {
            let cells = SwipeInsertion.stripCells(for: offer)
            if cells != suggestions { suggestions = cells }
            // The pill marks the word that is in the field.
            if autocorrectSlot != 1 { autocorrectSlot = 1 }
            // What may follow the swiped word, and each other reading of it, is asked now, so the next
            // word is read in its sentence and can still change this one.
            stripText = nil
            if suggestionsAllowed, let model {
                requestPrediction(at: String((before + " ").suffix(Self.contextLimit)), model: model)
            }
            return
        }
        guard suggestionsAllowed, let model, after?.first?.isLetter != true else {
            if !suggestions.isEmpty { suggestions = [] }
            if autocorrectSlot != nil { autocorrectSlot = nil }
            return
        }
        refreshLexicon()
        // The language model predicts from the text up to the start of the word being typed, so
        // the strip's text is cut there and not at a fixed distance from the cursor: the same
        // word then names the same boundary at every letter, however long the text is.
        let tail: String
        if let typed = SuggestionEngine.typedLength(before: before) {
            let boundary = String(before.dropLast(typed).suffix(Self.contextLimit))
            tail = boundary + before.suffix(typed)
            // Until the host has reported the last key, a boundary read from it may be the last one.
            if now - lastEditTime >= WordTapTracker.hostLag || tracker.text != nil {
                requestPrediction(at: boundary, model: model)
            }
            if typed > 0 { prepareWordEnd(textBefore: tail) }
        } else {
            tail = String(before.suffix(Self.contextLimit))
        }
        stripText = tail
        // The strip is worked out on a background queue, and only once the keys have been quiet
        // for `DS.Keyboard.suggestionQuietSeconds`. A fast typist's next tap arrives 80 to 150 ms
        // after the last, so typing never waits on the strip. This was first done on the theory
        // that a busy main thread lost taps; it did not (they were lost in the clear gaps
        // between keycaps, see `touchBackingUIColor`), and it stays because it is cheaper.
        scheduleStrip(generation: generation, text: tail, model: model, delay: DS.Keyboard.suggestionQuietSeconds)
    }

    /// Works the strip out for `text` on the background queue after `delay` and shows it, unless
    /// a newer refresh has superseded `generation` by then. The pass reads the language model's
    /// prediction when it runs, not when it is scheduled, so an answer that arrives during the
    /// quiet time is in the strip the first time it is drawn.
    private func scheduleStrip(generation: Int, text tail: String, model: TypingModel, delay: Double) {
        syncAutocorrectLevel()
        let tracker = self.tracker
        let field = traits
        let autocorrector = self.autocorrector
        let kept = history.untouchable
        let latest = suggestionGeneration
        let prediction = self.prediction
        let capitalisesStarts = autoCapitals
        let replacements = isProseField ? self.replacements : TextReplacements.empty
        let personal = learner.isOn ? learner.model : PersonalModel()
        let day = learner.today
        suggestionQueue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard latest.withLock({ $0 }) == generation else { return }
            let answer = prediction.withLock { $0 }
            var next = SuggestionEngine.suggestions(
                before: tail, model: model, prediction: answer, capitalisesStarts: capitalisesStarts)
            next = SuggestionEngine.personalising(
                next, before: tail, personal: personal, day: day, capitalisesStarts: capitalisesStarts,
                isInList: { model.id(of: $0) != nil })
            // Mid-word, a confident correction takes the centre cell, the typed word stays on
            // the left in quotes, and one completion stays on the right. The evaluation is the
            // one the word's end will make, so whatever the space will type is the pending word:
            // it is merged into the centre even when it only extends the typed letters, and the
            // strip marks it with a pill. A text replacement's phrase is pending the same way.
            var slot: Int?
            if tracker.isTouched, let match = replacements.expansion(forTextBefore: tail) {
                // The shortcut may hold digits or marks the strip's word rules do not read, so
                // the cells are built here: the shortcut as typed, its phrase in the centre.
                next = [
                    Suggestion(text: match.shortcut, kind: .typed), Suggestion(text: match.phrase, kind: .correction),
                ]
                slot = 1
            } else if next.first?.kind == .typed, tracker.isTouched, !kept.contains(UserLexicon.fold(next[0].text)),
                let evaluation = autocorrector?.evaluate(
                    textBefore: tail, tracker: tracker, field: field, prediction: answer),
                let fix = evaluation.replacement
            {
                let word = Self.casedReplacement(
                    fix.text, typedWord: evaluation.word.text, autoCapitals: capitalisesStarts)
                if next.count > 1, next[1].text.lowercased() == word.lowercased() {
                    next[1] = Suggestion(text: word, kind: .correction)
                    slot = 1
                } else {
                    let merged = SuggestionEngine.merging(correction: word, into: next)
                    if merged != next {
                        next = merged
                        slot = 1
                    }
                }
            }
            // The word names an emoji ("pizza"): the right cell offers it, unless the word is
            // about to be corrected into another one.
            if slot == nil, let typed = next.first, typed.kind == .typed, let emoji = EmojiWord.emoji(for: typed.text) {
                next = SuggestionEngine.placing(emoji: emoji, into: next)
            }
            // Just after its space the word's emoji is still offered, to go beside it.
            if slot == nil, next.first?.kind == .next, let emoji = EmojiWord.emoji(afterWordIn: tail) {
                next = SuggestionEngine.placing(emoji: emoji, into: next)
            }
            let result = next
            let pillSlot = slot
            Task { @MainActor [weak self] in
                guard let self, self.suggestionGeneration.withLock({ $0 }) == generation else { return }
                self.stripShownGeneration = generation
                if result != self.suggestions { self.suggestions = result }
                if pillSlot != self.autocorrectSlot { self.autocorrectSlot = pillSlot }
            }
        }
    }

    /// Loads the language model as the keyboard appears, so it is ready before the first word
    /// and ahead of Bark (`SmartPredictions` says why the order matters). Called before the
    /// dictation's own `keyboardAppeared`, which is where Bark's load starts.
    private func preparePredictions() {
        guard Settings.shared.smartPredictions, let model else {
            smart.turnOff()
            return
        }
        smart.prepare(words: model)
    }

    /// Sends a word boundary to the language model, once. The pass starts at the keystroke that
    /// made the boundary (the space) and not after the strip's quiet time, so on a fast phone the
    /// answer is there before the strip is first drawn and the pair model's words never flash;
    /// when it is later than that, the strip shows the pair model's words and then swaps.
    private func requestPrediction(at boundary: String, model: TypingModel) {
        guard Settings.shared.smartPredictions else {
            smart.turnOff()
            if requestedBoundary != nil {
                requestedBoundary = nil
                answers = [:]
                prediction.withLock { $0 = nil }
            }
            return
        }
        guard boundary != requestedBoundary else { return }
        requestedBoundary = boundary
        answers = [:]
        // What would follow each other reading of the last word is asked too, so the end of this
        // word can settle both.
        let asked = lastWord?.rebased(onto: boundary)
        if let asked { lastWord = asked }
        smart.request(boundary, alternates: asked?.questions ?? [], words: model) { [weak self] in
            self?.predictionArrived($0, for: boundary)
        }
    }

    /// The model answered. An answer for a boundary the text has left is dropped. Otherwise it is
    /// kept for the strip's passes, and if the strip already shows this text without it, the pass
    /// is run again at once: the same generation, so a newer refresh still wins.
    private func predictionArrived(_ answer: WordPrediction, for boundary: String) {
        guard boundary == requestedBoundary else { return }
        answers[answer.boundary] = answer
        if let text = stripText, text.count > boundary.count { prepareWordEnd(textBefore: text) }
        guard answer.boundary == boundary else { return }
        prediction.withLock { $0 = answer }
        let generation = suggestionGeneration.withLock { $0 }
        guard stripShownGeneration == generation, let model, let text = stripText else { return }
        scheduleStrip(generation: generation, text: text, model: model, delay: 0)
    }

    /// A tap on a strip cell: the typed word is replaced by the suggestion and a space is typed
    /// after it, which `PendingSpace` then lets the next space press, or a closing mark, take.
    /// The model stores a straight apostrophe, so smart quotes turn it curly here.
    func choose(_ suggestion: Suggestion) {
        guard let proxy = proxy() else { return }
        if let offer = swipeOffer, let next = offer.choosing(suggestion.text) {
            chooseSwipeReading(next, replacing: offer, proxy: proxy)
            return
        }
        // The word the swipe typed: it is in the field already, and now it stays.
        if let offer = swipeOffer, offer.word == suggestion.text {
            KeyFeedback.press()
            lastWord = nil
            return
        }
        swipeOffer = nil
        KeyFeedback.press()
        var before = caughtUp(Self.contextBefore(proxy))
        lastWord = nil
        // A selection goes first, so the deletions below take the typed word's letters.
        if Self.hasSelection(proxy) { proxy.deleteBackward() }
        returnGate.noteTyped()
        // An emoji takes the owner's skin tone and counts as used, as one from the picker does.
        var chosen = suggestion
        if suggestion.kind == .emoji {
            let toned = EmojiTonePreference(defaults: MurmurEnvironment.defaults).preferred(for: suggestion.text)
            EmojiRecents.record(toned)
            chosen = Suggestion(text: toned, kind: .emoji)
        }
        // A text replacement's phrase in the centre cell: the shortcut is swapped for it, which
        // the generic edit cannot do (a shortcut may hold digits or marks).
        if suggestion.kind == .correction, isProseField, let match = replacements.expansion(forTextBefore: before),
            match.phrase == suggestion.text
        {
            expand(match, textBefore: before, proxy: proxy)
            proxy.insertText(" ")
            settle(on: before.dropLast(match.shortcut.count) + match.phrase + " ")
            pending.noteSuggestionInserted(at: now)
            lastSpaceTime = nil
            textChangedByKeys()
            flushState()
            return
        }
        if suggestion.kind == .typed, textRulesApply, autoCapitals,
            let fix = TextRules.standaloneI(before: before, typed: " ")
        {
            before = perform(fix, on: before)
        }
        // The word in quotes says "as I typed it": it is not corrected later in this field either. It
        // is counted like any word and not kept everywhere: that cell is there at every letter, and a
        // tap on it by mistake must not make "tomo" a word.
        if suggestion.kind == .typed { history.keep(suggestion.text) }
        let edit = SuggestionEngine.edit(applying: chosen, before: before)
        let text = traits.smartQuotes ? edit.insert.replacingOccurrences(of: "'", with: "’") : edit.insert
        let ended = replaceEnd(of: before, count: edit.deleteCount, with: text, proxy: proxy)
        learnWord(endingIn: String(ended.last == " " ? ended.dropLast() : ended[...]))
        pending.noteSuggestionInserted(at: now)
        lastSpaceTime = nil
        textChangedByKeys()
        flushState()
    }

    // MARK: - Swipe typing

    /// Whether a touch landing now may become a swipe: the setting is on, VoiceOver is off (it
    /// activates keys, it does not drag), the word model has loaded, and the field is not a
    /// password, a number or a phone field. A field that refuses autocorrection still swipes: a
    /// swipe is how the word was typed, not a correction of it, and mail apps turn autocorrection
    /// off in fields the owner writes whole messages in (asked for on 2026-11-25, with web and
    /// email address fields). The engine adds the page: only the letters page swipes.
    private var swipeAllowed: Bool {
        guard swipeDecoder != nil, Settings.shared.swipeTyping, !UIAccessibility.isVoiceOverRunning,
            !traits.isSecure
        else { return false }
        switch traits.keyboardKind {
        case .number, .decimal, .phone: return false
        case .default, .webSearch, .url, .email, .social, .numbersAndPunctuation: return true
        }
    }

    /// Whether a word may start at the cursor. Asked at every touch, so it is answered from the
    /// keyboard's own copy of the text; the field is read only when there is none.
    private var startsWord: Bool {
        if swipeOffer != nil { return true }
        guard let text = tracker.text ?? proxy().map(Self.contextBefore), let last = text.last else { return true }
        return last.isWhitespace
    }

    /// In a web or email address field swiped words join with no space between them or before
    /// the next letter, because an address has none, and nothing before them is context.
    private var swipesJoin: Bool {
        traits.keyboardKind == .url || traits.keyboardKind == .email
    }

    /// The path so far, at each move of a swipe, and an empty one when the swipe was cancelled.
    /// Draws the trail, and about every `swipeLiveDecodeSeconds` decodes the path off the main
    /// thread and shows the best reading in the strip's centre cell. A result that a newer one or
    /// the swipe's end has overtaken is dropped.
    private func swipeUpdate(_ path: [CGPoint]) {
        plane?.setSwipePath(path)
        guard !path.isEmpty else {
            cancelLiveSwipe()
            return
        }
        let time = now
        if swipeLive == nil {
            beginLiveSwipe()
            lastLiveDecode = time
        }
        guard swipeLive != nil else { return }
        swipeLive?.path = path
        prepareSwipe()
        let wait = DS.Keyboard.swipeLiveDecodeSeconds - (time - lastLiveDecode)
        guard wait > 0 else { return decodeLiveSwipe() }
        // The path's newest end is read too, also when the finger then rests: the preview had stayed
        // on an earlier stretch, and the word typed at the lift was another one.
        guard swipeLive?.isWaiting == false else { return }
        swipeLive?.isWaiting = true
        let swipe = swipeLiveID
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, self.swipeLiveID == swipe, self.swipeLive?.isWaiting == true else { return }
            self.decodeLiveSwipe()
        }
    }

    /// Reads the path as far as the finger has come, in the background. The last move of a swipe comes a
    /// frame or more before the lift, so the lift mostly finds its word read (`SwipeMemo`), and the main
    /// thread, which the next touches wait for, only puts it in its sentence.
    private func prepareSwipe() {
        guard !isPreparingSwipe, let decoder = swipeDecoder, let live = swipeLive else { return }
        let memo = swipeMemo
        guard !memo.has(path: live.path, previous: live.previous) else { return }
        isPreparingSwipe = true
        swipeQueue.async { [weak self] in
            _ = memo.readings(path: live.path, previous: live.previous) {
                decoder.decode(
                    path: live.path, times: nil, previous: live.previous, lexicon: live.lexicon,
                    limit: Autocorrector.swipeReadingLimit)
            }
            Task { @MainActor [weak self] in
                self?.isPreparingSwipe = false
                self?.prepareSwipe()
            }
        }
    }

    private func decodeLiveSwipe() {
        guard let decoder = swipeDecoder, let live = swipeLive else { return }
        swipeLive?.isWaiting = false
        lastLiveDecode = now
        let path = live.path
        // The language model may have answered since the finger landed.
        let prediction = swipesJoin ? nil : answers[live.boundary]
        swipeLiveGeneration += 1
        let generation = swipeLiveGeneration
        let memo = swipeMemo
        swipeQueue.async { [weak self] in
            let readings = memo.readings(path: path, previous: live.previous) {
                decoder.decode(
                    path: path, times: nil, previous: live.previous, lexicon: live.lexicon,
                    limit: Autocorrector.swipeReadingLimit)
            }
            let best = (live.autocorrector?.rankSwipe(readings, boundary: live.boundary, prediction: prediction)
                ?? readings).first?.text
            Task { @MainActor [weak self] in
                self?.showSwipePreview(best, generation: generation)
            }
        }
    }

    /// Reads what the live decode needs from the text, once, as the swipe starts.
    private func beginLiveSwipe() {
        guard let proxy = proxy() else { return }
        refreshLexicon()
        // Only looked at: a report that fits nothing yet may be explained by the time the finger lifts.
        let report = Self.contextBefore(proxy)
        let text = now - lastEditTime < WordTapTracker.hostLag ? tracker.caughtUp(report) ?? report : report
        let before = String(text.suffix(Self.contextLimit))
        let boundary = swipeBoundary(after: text)
        swipeLive = SwipeLive(
            previous: swipesJoin ? nil : SwipeInsertion.previousWord(before: before).flatMap { model?.id(of: $0) },
            boundary: boundary, autocorrector: autocorrector,
            sentenceCapital: !swipesJoin && SwipeInsertion.wantsCapital(
                before: before, autocapitalization: traits.autocapitalization),
            lexicon: autocorrector?.lexicon ?? .empty)
    }

    private func showSwipePreview(_ word: String?, generation: Int) {
        guard generation == swipeLiveGeneration, let live = swipeLive else { return }
        let text = word.map {
            SwipeInsertion.cased(
                smartApostrophes($0), shift: engine.shift, sentenceCapital: live.sentenceCapital,
                capitalisesI: autoCapitals)
        }
        if text != swipePreview { swipePreview = text }
    }

    /// The swipe is over (lifted, cancelled or ended by a second finger): late live results are
    /// dropped and the strip's centre cell goes back to the suggestions.
    private func cancelLiveSwipe() {
        swipeLiveGeneration += 1
        swipeLiveID += 1
        swipeLive = nil
        if swipePreview != nil { swipePreview = nil }
    }

    /// The text up to a word swiped after `before`, with the space the swipe types, cut where the
    /// language model's text is cut.
    private func swipeBoundary(after before: String) -> String {
        String((SwipeInsertion.needsLeadingSpace(before: before) ? before + " " : before).suffix(Self.contextLimit))
    }

    /// The swiped word that has just been read may show that the word before it was misread or
    /// mistyped: that word is changed in the field. Returns the text before the cursor afterwards.
    private func reviseBeforeSwipe(
        _ before: String, candidates: [SwipeDecoder.Candidate], proxy: UITextDocumentProxy
    ) -> String {
        // Without a known text the report may be keys behind, and the deletions would take other letters.
        guard let last = lastWord, tracker.text != nil, textRulesApply, !swipesJoin, !history.isKept(last.text), !Self.hasSelection(proxy),
            let revision = autocorrector?.revise(
                last, boundary: swipeBoundary(after: before), swipe: candidates, predictions: answers)
        else { return before }
        let space = before.last == " " ? " " : ""
        guard before.hasSuffix(revision.old + space) else { return before }
        let head = String(before.dropLast(revision.old.count + space.count))
        let changed = replaceEnd(
            of: before, count: revision.old.count + space.count, with: revision.new + space, proxy: proxy)
        history.record(original: revision.typed, replacement: revision.new, textBeforeWord: head)
        // After its space the word was counted as it stood; before it, it has not been counted yet.
        if !space.isEmpty, TypingLearningPolicy.allows(traits) {
            learner.noteRevision(of: revision.old, to: revision.new, after: head)
        }
        return changed
    }

    /// Types the swiped word, when the decoder has one. Returns whether it typed.
    ///
    /// The path has mostly been read in the background by now (`prepareSwipe`); when the lift added a last
    /// point, it is read here, on the main thread. Finishing synchronously keeps the order: the
    /// word is in the field before the next effect of the same event (a second finger's delete) and
    /// before any later key's insert, which an asynchronous decode could not promise without a
    /// queue of pending inserts.
    ///
    /// The word goes in after a space unless the text before the cursor is empty, ends in
    /// whitespace or an opening mark. Shift, caps lock and a sentence start case it. The space
    /// after it is not typed: it is owed (`SwipeOffer`). A typed word before it is finished first,
    /// as a space would finish it (autocorrect and a lone "i"), unless that word was itself swiped. Then
    /// the path is read in its sentence (`Autocorrector.rankSwipe`), the word before is weighed once more,
    /// and the other readings are kept for the word after to do the same to this one.
    private func swipeEnded(path: [CGPoint], times: [TimeInterval]) -> Bool {
        plane?.setSwipePath([])
        cancelLiveSwipe()
        guard let proxy = proxy(), let decoder = swipeDecoder, let model else { return false }
        refreshLexicon()
        var before = caughtUp(Self.contextBefore(proxy))
        let tail = String(before.suffix(Self.contextLimit))
        let previousWord = swipesJoin ? nil : SwipeInsertion.previousWord(before: tail)
        let previous = previousWord.flatMap { model.id(of: $0) }
        var candidates = swipeMemo.readings(path: path, previous: previous) {
            decoder.decode(
                path: path, times: times, previous: previous, lexicon: autocorrector?.lexicon ?? .empty,
                limit: Autocorrector.swipeReadingLimit)
        }
        guard !candidates.isEmpty else { return false }

        let needsSpace = !swipesJoin && SwipeInsertion.needsLeadingSpace(before: before)
        let counts = countsWord(swiped: swipeOffer, proxy: proxy)
        if needsSpace, swipeOffer == nil, !WordAtCursor.trailingWord(of: before).isEmpty {
            before = finishWord(before: before, terminator: " ")
            if textRulesApply, autoCapitals, !Self.hasSelection(proxy),
                let fix = TextRules.standaloneI(before: before, typed: " ")
            {
                before = perform(fix, on: before)
            }
        }
        swipeOffer = nil
        syncAutocorrectLevel()
        before = reviseBeforeSwipe(before, candidates: candidates, proxy: proxy)
        let boundary = swipeBoundary(after: before)
        if !swipesJoin, let autocorrector {
            candidates = autocorrector.rankSwipe(candidates, boundary: boundary, prediction: answers[boundary])
        }

        let shift = engine.shiftAtSwipeEnd
        let capital =
            shift == .off && !swipesJoin
            && SwipeInsertion.wantsCapital(before: before, autocapitalization: traits.autocapitalization)
        let cased = candidates.map { candidate in
            (text: SwipeInsertion.cased(
                smartApostrophes(candidate.text), shift: shift, sentenceCapital: capital,
                capitalisesI: autoCapitals), candidate: candidate)
        }
        var readings: [String] = []
        for reading in cased.prefix(1 + SwipeOffer.alternativeLimit) where !readings.contains(reading.text) {
            readings.append(reading.text)
        }
        // A contact's name that is also a plain word types as the plain word; its capital form is
        // the first alternative in the strip.
        if let entry = autocorrector?.lexicon.entry(for: candidates[0].text), !entry.respellsKnownWords {
            let name = SwipeInsertion.cased(
                smartApostrophes(entry.display), shift: shift, sentenceCapital: capital, capitalisesI: autoCapitals)
            if !readings.contains(name) { readings.insert(name, at: 1) }
        }
        // The word before this one ends here; the last one of a message ends at its mark or return.
        if needsSpace, counts { learnWord(endingIn: before) }
        let typed = (needsSpace ? " " : "") + readings[0]
        proxy.insertText(typed)
        settle(on: before + typed)
        swipeOffer = SwipeOffer(readings: readings)
        lastWord = textRulesApply && !swipesJoin ? autocorrector?.finished(swipe: cased, boundary: boundary) : nil
        pending.disarm()
        lastSpaceTime = nil
        if engine.spendShiftAfterSwipe() {
            autoShifted = false
            stateIsDirty = true
        }
        return true
    }

    /// A tap on one of the strip's other readings replaces the swiped word with it. The space
    /// the swipe typed before it stays, and the space after it stays owed. The word that was
    /// typed becomes one of the alternatives.
    private func chooseSwipeReading(_ next: SwipeOffer, replacing offer: SwipeOffer, proxy: UITextDocumentProxy) {
        KeyFeedback.press()
        let before = caughtUp(Self.contextBefore(proxy))
        guard offer.isConsistent(with: before) else {
            swipeOffer = nil
            textChangedByKeys()
            flushState()
            return
        }
        if Self.hasSelection(proxy) { proxy.deleteBackward() }
        replaceEnd(of: before, count: offer.word.count, with: next.word, proxy: proxy)
        swipeOffer = next
        // The owner has said which word it is.
        lastWord = nil
        pending.disarm()
        lastSpaceTime = nil
        textChangedByKeys()
        flushState()
    }
}
