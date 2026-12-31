import CoreGraphics
import Foundation

/// One finger event from the key plane. Times are in the caller's monotonic clock, in seconds;
/// the engine has no clock of its own, so a test drives it with made-up times.
public enum TouchEvent: Sendable {
    case began(id: Int, point: CGPoint, time: TimeInterval)
    case moved(id: Int, point: CGPoint, time: TimeInterval)
    case ended(id: Int, point: CGPoint, time: TimeInterval)
    case cancelled(id: Int)
    /// The view sends one every 25 ms while any touch is down, so holds and repeats fire even
    /// when no finger moves.
    case tick(time: TimeInterval)
}

/// What the controller should do after an event. The engine never sees the text, so every effect
/// is a plain instruction.
public enum TypingEffect: Equatable, Sendable {
    /// Type the string. `tap` is where the finger lifted, for spatial autocorrect; nil when the
    /// text did not come from a letter tap (accents, space, return, rules).
    case insert(String, tap: CGPoint?)
    /// Delete this many characters (grapheme clusters).
    case deleteBackward(count: Int)
    case deleteWordBackward
    /// Move the cursor by this many UTF-16 units (negative is left), as the space-bar trackpad does.
    case moveCursor(utf16Offset: Int)
    /// Move the cursor by this many lines (negative is up): the trackpad went up or down. The
    /// controller turns it into an offset (`CursorLines`), because only it sees the text.
    case moveCursorLines(Int)
    /// Show the key's pop-up. With `alternates` empty it is the plain key preview; otherwise it is
    /// the accent row and `selected` is the highlighted entry, nil when the finger left the row.
    case showPopup(KeyKind, alternates: [String], selected: Int?)
    case hidePopup
    case setPage(Page)
    case setShift(ShiftState)
    /// The keys blank while true: the space bar is acting as a trackpad.
    case trackpad(Bool)
    /// Click and light haptic, at touch-down on a key.
    case feedback
    case showEmoji
    case globe
    /// A swipe is under way, or has just begun: the path so far, in the engine's coordinates, from
    /// where the finger landed. The trail draws it and the live decode reads it. An **empty** path
    /// means the swipe was cancelled (iOS took the touch, or the plane went away): the trail
    /// clears and nothing is decoded or typed.
    case swipeUpdate([CGPoint])
    /// A swipe lifted, or a second finger landed and ended it: the whole path with the time of
    /// each point, for the controller's decoder. Nothing has been typed for it: the controller
    /// types the word. A path that is really a tap never comes out as this (the key types as an
    /// ordinary tap instead).
    case swipeEnded([CGPoint], times: [TimeInterval])
}

/// Turns finger events into typing effects: which key a touch means, when a pop-up shows, how
/// shift, pages, delete and the space bar behave. It owns the page, the shift state and the
/// touch state, and sees no text (`TypingController` owns the text rules).
///
/// A touch has one role, fixed at touch-down by the key under it, and everything else follows
/// from the role: a character types at touch-up at the key then under the finger, delete acts at
/// touch-down and repeats, the space bar types at touch-up unless a still hold turns it into a
/// trackpad, shift and the page keys resolve at touch-up and can be slid off onto a character.
///
/// Swipe typing is one more branch of the character role, and it is off unless `swipeEnabled`.
/// A touch that lands on a letter of the letters page while it is on is a swipe *candidate*; it
/// becomes a swipe at the first move that has carried it more than one key pitch from where it
/// landed, if that happens within `accentHoldDelay` of touch-down and the accent row has not
/// opened. From then on its key never types, no pop-up or accent row shows, and the engine
/// reports the path (`swipeUpdate`, `swipeEnded`). A touch that travels one pitch or less is
/// exactly the touch it always was, but for a quick stroke that spells one of `neighbourWords`
/// where a word may start.
public struct TypingEngine: Sendable {
    // MARK: - Timings and constants

    /// How long a finger must rest on a letter with accents before the accent row opens. Seconds.
    public static let accentHoldDelay: TimeInterval = 0.36
    /// An entry of the accent row, in points; a long row's cells shrink to fit the keyboard.
    public static let accentCellWidth: CGFloat = 36.5
    /// More entries than this take two lines, as the stock a does.
    public static let accentLineLimit = 11
    /// How far above the key the finger goes to choose from the second line. Turned, the two lines
    /// share the room over the key and meet half-way.
    public static let accentUpperLineReach: CGFloat = 50
    /// The cell of an entry that is a word (".com").
    public static let wordCellWidth: CGFloat = 53
    /// How far the finger moves on an open accent row before it starts choosing.
    public static let accentSlop: CGFloat = 5
    /// The space kept between the accent row's cells and the keyboard's edge.
    public static let accentRowInset: CGFloat = 10

    /// Delete repeats this long after touch-down, then every `deleteRepeatInterval`.
    public static let deleteRepeatDelay: TimeInterval = 0.36
    public static let deleteRepeatInterval: TimeInterval = 0.075
    /// From this long after touch-down the repeat is faster.
    public static let deleteFastThreshold: TimeInterval = 0.85
    public static let deleteFastInterval: TimeInterval = 0.05
    /// From this long after touch-down each repeat deletes a whole word.
    public static let deleteWordThreshold: TimeInterval = 1.4
    /// The plan fixes no pace for word deletion; a word per quarter second is quick without
    /// emptying a field in a blink.
    public static let deleteWordInterval: TimeInterval = 0.25

    /// A finger that stays within `trackpadStillRadius` of where it landed on the space bar for
    /// this long turns the bar into a trackpad. The radius is a long press's usual allowance: at
    /// 4 pt the roll of a resting thumb was enough to refuse the trackpad for the whole touch.
    public static let trackpadHoldDelay: TimeInterval = 0.35
    public static let trackpadStillRadius: CGFloat = 10
    /// How far a character touch must travel before the key under the lift point, rather than
    /// the one it landed on, is typed. About a third of a key pitch: a tap's roll stays well
    /// under it, a slide to the next key goes well past it.
    public static let slideCommitDistance: CGFloat = 12
    /// The everyday words made of two keys side by side. Their stroke never gets further than a key
    /// pitch, which is what makes a touch a swipe, so "we" typed its e.
    public static let neighbourWords: Set<String> = ["as", "we"]
    /// How much of a key pitch such a stroke covers at least: well past a tap's roll.
    public static let neighbourTravelPitches: CGFloat = 0.6
    /// Effective travel per cursor step, in points.
    public static let trackpadPointsPerCharacter: CGFloat = 7.5
    /// Travel per line, in points: about the line height of body text, so the cursor keeps pace
    /// with the finger. Not amplified, because a line is a big step.
    public static let trackpadPointsPerLine: CGFloat = 22
    /// Shortest time step used for a speed, so two events with the same timestamp do not read as
    /// infinite speed.
    public static let trackpadMinimumInterval: TimeInterval = 0.008
    /// (speed in points per second, gain) pairs, linear between them. Below the first the gain is
    /// 1, above the last it stays at the last.
    public static let trackpadGainCurve: [(speed: CGFloat, gain: CGFloat)] = [
        (100, 1.0), (400, 1.4), (1000, 2.0), (2000, 2.6),
    ]

    /// Two shift taps within this long (touch-down to touch-down) lock caps.
    public static let shiftDoubleTapWindow: TimeInterval = 0.3

    /// A tolerance for comparing times that came from sums of fractions.
    private static let epsilon: TimeInterval = 1e-9
    /// The most delete repeats one event may emit, so a clock that jumps cannot empty a field.
    private static let maximumRepeatsPerEvent = 50

    // MARK: - State

    public private(set) var page: Page {
        // Any change of page, even to the same one, ends the "typed on this page" run that
        // lets space go back to letters.
        didSet { typedOnSymbolPage = false }
    }

    /// A character was typed since the numbers or symbols page appeared; the next space then
    /// returns to letters, as on the stock keyboard. Space with nothing typed stays on the page.
    private var typedOnSymbolPage = false
    public private(set) var shift: ShiftState
    /// The frames of the current page, as the view draws them.
    public private(set) var frames: [KeyFrame] = []
    /// How many lifts hit no key and typed the touch's last key instead. Counted for the
    /// keyboard's typing evidence (Setup), never reset by the engine.
    public private(set) var offKeyLifts = 0

    /// The country endings (".sg") the web endings include, from the phone's region and languages.
    public var webRegions: [String] = []
    /// Whether a touch that lands on a letter may become a swipe. The controller sets it from the
    /// setting, VoiceOver and the field (default off, in which case the engine behaves as it did
    /// before swipe typing). It is read once per touch, at touch-down.
    public var swipeEnabled = false
    /// Whether the text ends where a new word may start. Set with `swipeEnabled`, for `neighbourWords`.
    public var startsWord = false
    /// The shift state when the last `swipeEnded` was emitted, for the controller, which types
    /// the word after the engine has already moved on (a second finger that landed on shift
    /// changes `shift` in the same event). Caps lock uppercases the word, `on` capitalises it.
    public private(set) var shiftAtSwipeEnd: ShiftState = .off

    /// A letter key's width plus the gap, in points: the unit of a swipe's thresholds. Read off
    /// the letters page, q to w across, as `SwipeDecoder` reads it; kept when another page shows.
    private var letterPitch: CGFloat = 0

    private var metrics: KeyboardMetrics
    private var showsGlobe: Bool
    /// The kind of field being typed into, which decides the letters page's bottom row.
    private var field: FieldKeyboardKind = .default
    private var touches: [Int: Touch] = [:]
    /// The touch-down time of the last shift tap that turned shift on, for the double tap.
    private var lastShiftTapDown: TimeInterval?

    public init(
        metrics: KeyboardMetrics, showsGlobe: Bool = false, page: Page = .letters,
        shift: ShiftState = .off
    ) {
        self.metrics = metrics
        self.showsGlobe = showsGlobe
        self.page = page
        self.shift = shift
        recomputeFrames()
        if page != .letters {
            letterPitch = Self.pitch(of: metrics.frames(for: KeyboardLayout.rows(for: .letters, showsGlobe: showsGlobe)))
        }
    }

    /// New geometry, when the keyboard's width or orientation changes or the globe key appears.
    /// Touches already down keep going; they look keys up again at their next event.
    public mutating func setLayout(metrics: KeyboardMetrics, showsGlobe: Bool) {
        self.metrics = metrics
        self.showsGlobe = showsGlobe
        recomputeFrames()
    }

    /// The field changed kind (an email address, a web address): the letters page's bottom row
    /// follows it. Touches already down look keys up again at their next event.
    public mutating func setField(_ field: FieldKeyboardKind) {
        guard field != self.field else { return }
        self.field = field
        recomputeFrames()
    }

    /// Moves to a page without an effect: the controller changed it (the emoji panel's ABC key).
    public mutating func setPage(_ page: Page) {
        self.page = page
        recomputeFrames()
    }

    /// Sets shift without an effect. The controller calls this with auto-shift after each change
    /// to the text.
    public mutating func setShift(_ state: ShiftState) {
        shift = state
    }

    /// Where a long press's entries sit over its key. The one source of the cells, for drawing
    /// them and for choosing one.
    public struct AccentRow: Equatable, Sendable {
        /// The left edge of column 0.
        public let minX: CGFloat
        public let cellWidth: CGFloat
        /// The column of each entry. Entry 0, the key's own character, is over the key.
        public let columns: [Int]
        /// How many entries the line next to the key holds; the rest are on a second line above.
        public let perLine: Int
        /// The top and height of the key the row belongs to.
        let key: CGRect

        public var lines: Int { columns.count > perLine ? 2 : 1 }
        public var maxX: CGFloat { minX + cellWidth * CGFloat(perLine) }

        /// The line of entry `index`: 0 is next to the key, 1 above it.
        public func line(_ index: Int) -> Int { index < perLine ? 0 : 1 }

        /// Entry `index`'s cell, at the key's own height; the view moves it up.
        public func cell(_ index: Int) -> CGRect {
            CGRect(
                x: minX + CGFloat(columns[index]) * cellWidth, y: key.minY, width: cellWidth,
                height: key.height)
        }

        /// Whether a finger at `y` points at the second line.
        public func isUpper(_ y: CGFloat) -> Bool {
            lines == 2 && y < key.minY - min(TypingEngine.accentUpperLineReach, key.minY / 2)
        }

        /// The entry whose cell is at `point`; past either end, the last one there.
        public func index(at point: CGPoint) -> Int {
            let column = min(max(Int(((point.x - minX) / cellWidth).rounded(.down)), 0), perLine - 1)
            let entries = isUpper(point.y) ? perLine..<columns.count : 0..<min(perLine, columns.count)
            return entries.min { abs(columns[$0] - column) < abs(columns[$1] - column) } ?? 0
        }
    }

    /// The row for `entries` over `keycap`, laid out as the stock keyboard's (read off the owner's
    /// iPhone, 2026-12-30). It opens toward the farther edge with the key's own character over
    /// the key. Entries that do not fit on that side are every second one, and go on the key's
    /// other side. More than `accentLineLimit` entries take two lines.
    public func accentRow(over keycap: CGRect, entries: [String]) -> AccentRow {
        let count = max(entries.count, 1)
        let perLine = count > Self.accentLineLimit ? (count + 1) / 2 : count
        let ideal = entries.contains { $0.count > 1 } ? Self.wordCellWidth : Self.accentCellWidth
        let cell = min(ideal, (metrics.width - 2 * Self.accentRowInset) / CGFloat(perLine))
        let leftward = keycap.midX > metrics.width / 2
        let side = leftward ? keycap.midX : metrics.width - keycap.midX
        // The nearest whole number of cells, so moving the row onto the screen never takes the
        // key's own character off the key.
        let room = max(Int(((side - Self.accentRowInset) / cell - 0.5).rounded()), 0)

        let others = Array(1..<max(perLine, 1))
        var behind = Array(stride(from: leftward ? 3 : 2, to: perLine, by: 2).prefix(max(others.count - room, 0)))
        // Never needed for the stock rows; keeps a long row on a narrow phone on the screen.
        for index in others.reversed() where behind.count < others.count - room && !behind.contains(index) {
            behind.append(index)
        }
        let ahead = others.filter { !behind.contains($0) }
        let base = leftward ? ahead.count : behind.count
        var columns = Array(repeating: base, count: perLine)
        for (step, index) in ahead.enumerated() { columns[index] = leftward ? base - step - 1 : base + step + 1 }
        for (step, index) in behind.enumerated() { columns[index] = leftward ? base + step + 1 : base - step - 1 }
        // The second line runs on from the same end as the first.
        for index in perLine..<max(count, perLine) {
            columns.append(leftward ? perLine - 1 - (index - perLine) : index - perLine)
        }

        let ideally = keycap.midX - cell * (CGFloat(base) + 0.5)
        let last = metrics.width - Self.accentRowInset - cell * CGFloat(perLine)
        return AccentRow(
            minX: max(min(ideally, last), Self.accentRowInset), cellWidth: cell, columns: columns,
            perLine: perLine, key: keycap)
    }

    /// The trackpad's gain at a finger speed in points per second.
    public static func trackpadGain(speed: CGFloat) -> CGFloat {
        let curve = trackpadGainCurve
        guard let first = curve.first, let last = curve.last else { return 1 }
        if speed <= first.speed { return 1 }
        if speed >= last.speed { return last.gain }
        for index in 1..<curve.count where speed <= curve[index].speed {
            let low = curve[index - 1]
            let high = curve[index]
            let fraction = (speed - low.speed) / (high.speed - low.speed)
            return low.gain + (high.gain - low.gain) * fraction
        }
        return last.gain
    }

    /// What a long press on a key offers, lowercase, nearest the key first, or empty. The first
    /// entry is the key's own character, so a press held a moment too long and lifted still types
    /// the key. Web endings are on `.com` in an address field and on the full stop in an email or
    /// search field, where a plain hold and lift types ".com", as on the stock keyboard (seen on
    /// the owner's iPhone, 2026-12-30). An address field's own full stop is a trackpad when held.
    public static func alternates(for key: String, field: FieldKeyboardKind, regions: [String] = []) -> [String] {
        switch (key, field) {
        case (".", .email), (".", .webSearch), (".com", _):
            return [".com", ".org", ".edu"] + regions.prefix(2) + [".net"]
        case (".", .url): return []
        default:
            guard let others = alternateTable[key] else { return [] }
            return [key] + others.split(separator: " ").map(String.init)
        }
    }

    /// The characters and their order are the stock US English keyboard's, checked on 2026-12-30
    /// against the tables macOS 27 carries for iOS apps.
    private static let alternateTable: [String: String] = [
        "a": "à á â ä ǎ æ ã å ā ă ą",
        "c": "ç ć č ċ",
        "d": "ď ð",
        "e": "è é ê ë ě ẽ ē ė ę",
        "g": "ğ ġ",
        "h": "ħ",
        "i": "ì í î ï ǐ ĩ ī ı į",
        "k": "ķ",
        "l": "ł ļ ľ",
        "n": "ñ ń ņ ň",
        "o": "ò ó ô ö ǒ œ ø õ ō ő",
        "r": "ř",
        "s": "ß ş ș ś š",
        "t": "ț ť þ",
        "u": "ù ú û ü ǔ ũ ū ű ů ų",
        "w": "ŵ",
        "y": "ý ŷ ÿ",
        "z": "ź ž ż",
        ".": "…",
        "-": "\u{2013} \u{2014} •",
        "$": "€ £ ¥ ₩ ₽ ¢",
        "&": "§",
        "?": "¿",
        "!": "¡",
        "0": "°",
        "/": "\\",
        "'": "’ ‘ `",
        "\"": "” “ „ » «",
        "%": "‰",
        "=": "≠ ≈",
    ]

    // MARK: - Touch state

    /// What a touch does, decided by the key it landed on.
    private enum Role: Sendable {
        case character, delete, space, shift, pageKey, button
        /// Already acted on (a rollover committed it); its lift does nothing.
        case finished
    }

    private struct Accents: Sendable {
        var alternates: [String]
        var selected: Int?
        /// The finger's x when the row opened. Entry 0 stays chosen until the finger has moved
        /// `accentSlop` from it, so a hold near the key's edge does not pick a neighbour; from
        /// then on the cell under the finger is chosen.
        var anchorX: CGFloat
        var isFollowing = false
        var row: AccentRow
    }

    private struct Touch: Sendable {
        var role: Role
        var origin: KeyFrame
        var start: CGPoint
        var point: CGPoint
        var downTime: TimeInterval
        /// The key under the finger now, and since when. The accent hold counts from the entry.
        var currentKey: KeyFrame?
        /// The last key the finger was on. `currentKey` goes nil when the finger leaves every
        /// key (into the strip, past an edge); this does not, so a lift there types this key.
        var lastKey: KeyFrame?
        var keyEnteredAt: TimeInterval
        /// The key whose pop-up this touch is showing, if any.
        var popup: KeyKind?
        var accents: Accents?
        /// Delete: the offset from touch-down of the next repeat.
        var nextRepeat: TimeInterval = TypingEngine.deleteRepeatDelay
        /// Space: the finger left the still radius before the hold, so no trackpad.
        var drifted = false
        var trackpadActive = false
        var trackpadLast = CGPoint.zero
        var trackpadLastTime: TimeInterval = 0
        var trackpadResidual: CGFloat = 0
        var trackpadLineResidual: CGFloat = 0
        /// Shift: what shift was at touch-down, and whether another finger used it meanwhile.
        var priorShift: ShiftState = .off
        var shiftUsed = false
        /// Page key: the page to return to after a slide onto a key.
        var returnPage: Page = .letters
        /// Character: swipe typing was on when the finger landed on a letter of the letters
        /// page, so this touch may become a swipe. Only a candidate records its path.
        var swipeCandidate = false
        /// A candidate that landed where a word may start: it may spell one of `neighbourWords`.
        var mayNeighbour = false
        /// The finger has travelled past `swipeStartPitches` in time: this touch is a swipe.
        var isSwiping = false
        /// A candidate's points from touch-down, and the time of each. Empty for any other touch.
        var path: [CGPoint] = []
        var times: [TimeInterval] = []
    }

    private mutating func recomputeFrames() {
        frames = metrics.frames(
            for: KeyboardLayout.rows(for: page, showsGlobe: showsGlobe, field: field),
            isNumberPad: page == .numberPad)
        if page == .letters { letterPitch = Self.pitch(of: frames) }
    }

    /// The distance between the centres of q and w, which sit in one row: a key's width plus the
    /// gap. Zero when the frames are not the letters page.
    private static func pitch(of frames: [KeyFrame]) -> CGFloat {
        guard let q = frames.first(where: { $0.kind == .character("q") }),
            let w = frames.first(where: { $0.kind == .character("w") })
        else { return 0 }
        return abs(w.keycap.midX - q.keycap.midX)
    }

    // MARK: - Events

    /// Feeds one event and returns what to do. `bias` is the next-letter log-odds the hit tester
    /// uses (Milestone 5.6); pass `[:]` until then.
    public mutating func handle(_ event: TouchEvent, bias: [String: Double]) -> [TypingEffect] {
        var out: [TypingEffect] = []
        switch event {
        case .began(let id, let point, let time):
            began(id: id, point: point, time: time, bias: bias, into: &out)
        case .moved(let id, let point, let time):
            moved(id: id, point: point, time: time, bias: bias, into: &out)
        case .ended(let id, let point, let time):
            ended(id: id, point: point, time: time, bias: bias, into: &out)
        case .cancelled(let id):
            cancelled(id: id, into: &out)
        case .tick(let time):
            for id in touches.keys.sorted() { advance(id: id, to: time, into: &out) }
        }
        return out
    }

    private mutating func began(
        id: Int, point: CGPoint, time: TimeInterval, bias: [String: Double],
        into out: inout [TypingEffect]
    ) {
        guard var frame = HitTester.key(at: point, frames: frames, bias: bias) else { return }

        // Rollover: a character or space still down is committed before this key, so fast typing
        // that overlaps two fingers comes out in order. A held shift counts as used.
        for other in touches.keys.sorted() where other != id {
            guard let held = touches[other] else { continue }
            if held.role == .shift { touches[other]?.shiftUsed = true }
            commitIfHeld(id: other, bias: bias, into: &out)
        }
        // A committed space or apostrophe can bring the letters back: this finger is then on them.
        if let now = HitTester.key(at: point, frames: frames, bias: bias) { frame = now }

        out.append(.feedback)
        var touch = Touch(
            role: .button, origin: frame, start: point, point: point, downTime: time,
            currentKey: frame, lastKey: frame, keyEnteredAt: time)

        switch frame.kind {
        case .character:
            touch.role = .character
            // The number pad's keys are big and have no pop-up.
            touch.popup = page == .numberPad ? nil : frame.kind
            if swipeEnabled, page == .letters, letterPitch > 0 {
                touch.swipeCandidate = true
                touch.mayNeighbour = startsWord
                touch.path = [point]
                touch.times = [time]
            }
            if page != .numberPad { out.append(.showPopup(frame.kind, alternates: [], selected: nil)) }
        case .delete:
            touch.role = .delete
            out.append(.deleteBackward(count: 1))
        case .space:
            touch.role = .space
        case .shift:
            touch.role = .shift
            touch.priorShift = shift
            // The capitals show while the key is held, as on the stock keyboard.
            if shift == .off {
                shift = .on
                out.append(.setShift(.on))
            }
        case .pageSwitch(let target):
            touch.role = .pageKey
            touch.returnPage = page
            page = target
            recomputeFrames()
            out.append(.setPage(target))
        case .return, .emoji, .globe:
            touch.role = .button
        }
        touches[id] = touch
    }

    private mutating func moved(
        id: Int, point: CGPoint, time: TimeInterval, bias: [String: Double],
        into out: inout [TypingEffect]
    ) {
        guard touches[id] != nil else { return }
        advance(id: id, to: time, into: &out)
        guard var touch = touches[id] else { return }
        touch.point = point

        switch touch.role {
        case .character, .shift, .pageKey:
            if touch.swipeCandidate {
                touch.path.append(point)
                touch.times.append(time)
                if touch.isSwiping {
                    out.append(.swipeUpdate(touch.path))
                } else if touch.accents == nil, startsSwipe(touch, at: time) {
                    touch.isSwiping = true
                    // The key's pop-up goes: a swipe shows no previews.
                    if touch.popup != nil {
                        touch.popup = nil
                        out.append(.hidePopup)
                    }
                    out.append(.swipeUpdate(touch.path))
                } else if touch.accents != nil {
                    updateAccentSelection(&touch, into: &out)
                } else {
                    followKey(&touch, bias: bias, time: time, into: &out)
                }
            } else if touch.accents != nil {
                updateAccentSelection(&touch, into: &out)
            } else {
                followKey(&touch, bias: bias, time: time, into: &out)
            }
        case .space:
            if touch.trackpadActive {
                moveTrackpad(&touch, to: point, time: time, into: &out)
            } else if distance(point, touch.start) > Self.trackpadStillRadius {
                touch.drifted = true
            }
        case .delete, .button, .finished:
            break
        }
        touches[id] = touch
    }

    private mutating func ended(
        id: Int, point: CGPoint, time: TimeInterval, bias: [String: Double],
        into out: inout [TypingEffect]
    ) {
        guard touches[id] != nil else { return }
        advance(id: id, to: time, into: &out)
        guard var touch = touches.removeValue(forKey: id) else { return }
        touch.point = point

        switch touch.role {
        case .character:
            if touch.isSwiping {
                finishSwipe(touch, at: time, into: &out)
            } else {
                finishCharacter(touch, at: time, bias: bias, into: &out)
            }
        case .space:
            if touch.trackpadActive {
                out.append(.trackpad(false))
            } else {
                typeSpace(into: &out)
            }
        case .delete, .finished:
            break
        case .shift:
            resolveShift(touch, bias: bias, into: &out)
        case .pageKey:
            let landed = HitTester.key(at: point, frames: frames, bias: bias)
            if let landed, case .character(let text) = landed.kind {
                if touch.popup != nil { out.append(.hidePopup) }
                typeCharacter(text, tap: point, into: &out)
                page = touch.returnPage
                recomputeFrames()
                out.append(.setPage(touch.returnPage))
            } else if touch.popup != nil {
                out.append(.hidePopup)
            }
        case .button:
            // A button acts only if the finger is still on it, so sliding off cancels it.
            let landed = HitTester.key(at: point, frames: frames, bias: bias)
            guard landed?.kind == touch.origin.kind else { break }
            switch touch.origin.kind {
            case .return:
                out.append(.insert("\n", tap: nil))
                returnToLettersAfterTyping(into: &out)
            case .emoji: out.append(.showEmoji)
            case .globe: out.append(.globe)
            default: break
            }
        }
    }

    private mutating func cancelled(id: Int, into out: inout [TypingEffect]) {
        guard let touch = touches.removeValue(forKey: id) else { return }
        if touch.popup != nil { out.append(.hidePopup) }
        if touch.isSwiping { out.append(.swipeUpdate([])) }
        if touch.trackpadActive { out.append(.trackpad(false)) }
        if touch.role == .shift, shift != touch.priorShift {
            shift = touch.priorShift
            out.append(.setShift(shift))
        }
    }

    // MARK: - Timers

    /// Fires whatever has come due for one touch: the accent hold, the trackpad hold, delete
    /// repeats. Called by every event that carries a time, so a lift or a move that arrives after
    /// a hold's deadline sees the hold first.
    private mutating func advance(id: Int, to time: TimeInterval, into out: inout [TypingEffect]) {
        guard var touch = touches[id] else { return }
        switch touch.role {
        case .character:
            // An address field has no space bar, so its full stop and slash are the trackpad.
            if field == .url, page == .letters, touch.accents == nil, !touch.isSwiping,
                case .character(let text) = touch.origin.kind,
                text == "." || text == "/", touch.currentKey?.kind == touch.origin.kind,
                distance(touch.point, touch.start) <= Self.trackpadStillRadius,
                time - touch.downTime + Self.epsilon >= Self.trackpadHoldDelay
            {
                if touch.popup != nil { out.append(.hidePopup) }
                touch.popup = nil
                touch.role = .space
                touch.trackpadActive = true
                touch.trackpadLast = touch.point
                touch.trackpadLastTime = time
                out.append(.trackpad(true))
                break
            }
            if page != .numberPad, touch.accents == nil, !touch.isSwiping, let key = touch.currentKey,
                case .character(let text) = key.kind,
                time - touch.keyEnteredAt + Self.epsilon >= Self.accentHoldDelay
            {
                let entries = Self.alternates(for: text, field: field, regions: webRegions)
                if !entries.isEmpty {
                    let cased = entries.map { casedForShift($0) }
                    let accents = Accents(
                        alternates: cased, selected: 0, anchorX: touch.point.x,
                        row: accentRow(over: key.keycap, entries: cased))
                    touch.accents = accents
                    touch.popup = key.kind
                    out.append(.showPopup(key.kind, alternates: cased, selected: 0))
                }
            }
        case .space:
            if !touch.trackpadActive, !touch.drifted,
                time - touch.downTime + Self.epsilon >= Self.trackpadHoldDelay
            {
                touch.trackpadActive = true
                touch.trackpadLast = touch.point
                touch.trackpadLastTime = time
                out.append(.trackpad(true))
            }
        case .delete:
            var emitted = 0
            while time - touch.downTime + Self.epsilon >= touch.nextRepeat,
                emitted < Self.maximumRepeatsPerEvent
            {
                out.append(.feedback)
                out.append(
                    touch.nextRepeat + Self.epsilon >= Self.deleteWordThreshold
                        ? .deleteWordBackward : .deleteBackward(count: 1))
                touch.nextRepeat = Self.repeatOffset(after: touch.nextRepeat)
                emitted += 1
            }
            if emitted == Self.maximumRepeatsPerEvent {
                // The clock jumped; do not owe the repeats it skipped.
                while time - touch.downTime + Self.epsilon >= touch.nextRepeat {
                    touch.nextRepeat = Self.repeatOffset(after: touch.nextRepeat)
                }
            }
        case .shift, .pageKey, .button, .finished:
            break
        }
        touches[id] = touch
    }

    /// The offset of the repeat after the one at `offset`, both measured from touch-down. The pace
    /// steps up at the thresholds, and a repeat is placed on a threshold when the step would cross
    /// it, so the faster pace and the word deletion start exactly there.
    private static func repeatOffset(after offset: TimeInterval) -> TimeInterval {
        let interval: TimeInterval
        if offset + epsilon >= deleteWordThreshold {
            interval = deleteWordInterval
        } else if offset + epsilon >= deleteFastThreshold {
            interval = deleteFastInterval
        } else {
            interval = deleteRepeatInterval
        }
        var next = offset + interval
        for boundary in [deleteFastThreshold, deleteWordThreshold]
        where offset + epsilon < boundary && next > boundary - epsilon {
            next = boundary
            break
        }
        // Round away the error of summing fractions so thresholds compare cleanly.
        return (next * 1e6).rounded() / 1e6
    }

    // MARK: - Characters

    /// Moves the touch to the key now under the finger and keeps the pop-up on it. The accent
    /// hold restarts on each new key.
    private func followKey(
        _ touch: inout Touch, bias: [String: Double], time: TimeInterval,
        into out: inout [TypingEffect]
    ) {
        let key = HitTester.key(at: touch.point, frames: frames, bias: bias)
        guard key?.kind != touch.currentKey?.kind else { return }
        touch.currentKey = key
        if let key { touch.lastKey = key }
        touch.keyEnteredAt = time
        if page != .numberPad, let key, case .character = key.kind {
            touch.popup = key.kind
            out.append(.showPopup(key.kind, alternates: [], selected: nil))
        } else if touch.popup != nil {
            touch.popup = nil
            out.append(.hidePopup)
        }
    }

    private func updateAccentSelection(_ touch: inout Touch, into out: inout [TypingEffect]) {
        guard var accents = touch.accents, let key = touch.currentKey else { return }
        let selected: Int?
        if touch.point.y > key.hitRect.maxY {
            // Below the key is out of the row: lifting here types nothing.
            selected = nil
        } else {
            if abs(touch.point.x - accents.anchorX) > Self.accentSlop || accents.row.isUpper(touch.point.y) {
                accents.isFollowing = true
            }
            touch.accents = accents
            selected = accents.isFollowing ? accents.row.index(at: touch.point) : 0
        }
        guard selected != accents.selected else { return }
        accents.selected = selected
        touch.accents = accents
        out.append(.showPopup(key.kind, alternates: accents.alternates, selected: selected))
    }

    /// The lift of a character touch (or its rollover commit): the accent row's selection, or the
    /// character under the lift point.
    private mutating func finishCharacter(
        _ touch: Touch, at time: TimeInterval, bias: [String: Double], into out: inout [TypingEffect]
    ) {
        if touch.popup != nil { out.append(.hidePopup) }
        if spellsNeighbours(touch, at: time) {
            finishSwipe(touch, at: time, into: &out)
            return
        }
        if let accents = touch.accents {
            if let selected = accents.selected {
                // The key's own character is an ordinary tap of the key, for autocorrect.
                let isKey = selected == 0 && touch.currentKey?.kind.characterValue == accents.alternates[0].lowercased()
                let tap = isKey ? touch.currentKey.map { CGPoint(x: $0.keycap.midX, y: $0.keycap.midY) } : nil
                typeCased(accents.alternates[selected], tap: tap, into: &out)
            }
            return
        }
        // A quick tap types the key it landed on: a fast finger rolls a few points as it lifts,
        // and reading the lift point typed the neighbour ("nrown", "ocer" on the owner's phone,
        // 2026-11-25). Only a deliberate slide, longer than `slideCommitDistance`, types the key
        // under the lift point.
        let slid = distance(touch.point, touch.start) > Self.slideCommitDistance
        let decidingPoint = slid ? touch.point : touch.start
        // A lift that hits no key (the finger drifted into the strip or past an edge) types the
        // key the touch was last on: a character touch that began on a key was meant to type.
        var key = HitTester.key(at: decidingPoint, frames: frames, bias: bias)
        if key == nil, let last = touch.lastKey {
            key = last
            offKeyLifts += 1
        }
        if let key, case .character(let text) = key.kind {
            typeCharacter(text, tap: decidingPoint, into: &out)
        }
    }

    /// Whether this move makes the touch a swipe: swipe typing is on for the touch, no accent row
    /// is open, and the finger is now more than one key pitch from where it landed, within
    /// `accentHoldDelay` of touch-down or after moving more than a pitch by then. Any later touch is the
    /// plain character touch it always was, so a slow slide types the key under the lift.
    private func startsSwipe(_ touch: Touch, at time: TimeInterval) -> Bool {
        guard page == .letters, SwipeDecoder.isSwipe(start: touch.start, current: touch.point, pitch: letterPitch)
        else { return false }
        if time - touch.downTime + Self.epsilon < Self.accentHoldDelay { return true }
        // "the" goes down to h and back past the t: the finger has gone a long way while it is still near
        // where it landed, and is no resting finger that slides off its key late.
        var travelled = CGFloat(0)
        for index in touch.path.indices.dropFirst() where touch.times[index] - touch.downTime < Self.accentHoldDelay {
            travelled += hypot(
                touch.path[index].x - touch.path[index - 1].x, touch.path[index].y - touch.path[index - 1].y)
        }
        return travelled >= letterPitch
    }

    /// Whether a touch too short to be a swipe is the stroke of one of `neighbourWords`.
    private func spellsNeighbours(_ touch: Touch, at time: TimeInterval) -> Bool {
        guard touch.mayNeighbour, page == .letters, touch.accents == nil,
            time - touch.downTime + Self.epsilon < Self.accentHoldDelay,
            distance(touch.point, touch.start) >= Self.neighbourTravelPitches * letterPitch,
            case .character(let first) = touch.origin.kind,
            case .character(let last)? = HitTester.key(at: touch.point, frames: frames, bias: [:])?.kind
        else { return false }
        return Self.neighbourWords.contains(first + last)
    }

    /// The end of a swipe, by lift or by another finger landing. A path that lifts on its
    /// starting key within `tapTravelPitches` of it is a tap, typed as one at the point where the
    /// finger landed. Anything else is handed to the controller, which decodes and types it. The
    /// shift state is noted first, because the event that ended the swipe may change it.
    private mutating func finishSwipe(_ touch: Touch, at time: TimeInterval, into out: inout [TypingEffect]) {
        var path = touch.path
        var times = touch.times
        if path.last != touch.point {
            path.append(touch.point)
            times.append(max(time, times.last ?? time))
        }
        if SwipeDecoder.isTap(path: path, frames: frames, pitch: letterPitch),
            case .character(let text) = touch.origin.kind
        {
            typeCharacter(text, tap: touch.start, into: &out)
            return
        }
        shiftAtSwipeEnd = shift
        out.append(.swipeEnded(path, times: times))
    }

    /// Spends shift after the controller typed a swiped word, as a typed capital spends it: one
    /// shift goes back to off unless a finger still holds the shift key, caps lock stays. True
    /// when shift changed, so the controller redraws the keys.
    public mutating func spendShiftAfterSwipe() -> Bool {
        guard page == .letters, shift == .on, !touches.values.contains(where: { $0.role == .shift })
        else { return false }
        shift = .off
        lastShiftTapDown = nil
        return true
    }

    /// Commits a held character or space (not a trackpad) as if it had lifted, then marks it
    /// finished so its real lift does nothing.
    private mutating func commitIfHeld(
        id: Int, bias: [String: Double], into out: inout [TypingEffect]
    ) {
        guard var touch = touches[id] else { return }
        switch touch.role {
        case .character:
            // Done with before its key acts: an apostrophe brings the letters back, and the keys
            // under fingers still typing get new pop-ups then.
            touches[id]?.role = .finished
            if touch.isSwiping {
                // A second finger landed: the swipe ends here, before that finger is handled.
                finishSwipe(touch, at: touch.times.last ?? touch.downTime, into: &out)
            } else {
                finishCharacter(touch, at: touch.times.last ?? touch.downTime, bias: bias, into: &out)
            }
        case .space where !touch.trackpadActive:
            typeSpace(into: &out)
        default:
            return
        }
        touch.role = .finished
        touch.popup = nil
        touch.accents = nil
        touch.isSwiping = false
        touches[id] = touch
    }

    /// Types a key's character in the case shift implies. Shift applies on the letters page only.
    private mutating func typeCharacter(
        _ text: String, tap: CGPoint?, into out: inout [TypingEffect]
    ) {
        typeCased(casedForShift(text), tap: tap, into: &out)
    }

    /// Types text that already has its case. After one capital with shift `on`, shift falls back
    /// to `off`, unless a finger is still holding the shift key (it then restores itself).
    private mutating func typeCased(
        _ text: String, tap: CGPoint?, into out: inout [TypingEffect]
    ) {
        out.append(.insert(text, tap: tap))
        lastShiftTapDown = nil
        if page == .numbers || page == .symbols {
            typedOnSymbolPage = true
            // An apostrophe is typed in the middle of a word ("don't"), so the letters come back
            // at once, as on the stock keyboard.
            if text == "'" || text == "’" { returnToLettersAfterTyping(into: &out) }
        }
        if page == .letters, shift == .on, !touches.values.contains(where: { $0.role == .shift }) {
            shift = .off
            out.append(.setShift(.off))
        }
    }

    private mutating func typeSpace(into out: inout [TypingEffect]) {
        out.append(.insert(" ", tap: nil))
        lastShiftTapDown = nil
        returnToLettersAfterTyping(into: &out)
    }

    /// A space, a return or an apostrophe after something typed on the numbers or symbols page
    /// goes back to letters in the same batch, so the plane has switched before the next touch.
    private mutating func returnToLettersAfterTyping(into out: inout [TypingEffect]) {
        guard typedOnSymbolPage, page == .numbers || page == .symbols else { return }
        page = .letters
        recomputeFrames()
        out.append(.setPage(.letters))
        // A finger already down for the next character is on the letters now, and its pop-up says so.
        for id in touches.keys.sorted() {
            guard var touch = touches[id], touch.role == .character, touch.accents == nil else { continue }
            followKey(&touch, bias: [:], time: touch.keyEnteredAt, into: &out)
            touches[id] = touch
        }
    }

    private func casedForShift(_ text: String) -> String {
        guard page == .letters, shift != .off else { return text }
        return Self.capitalised(text)
    }

    /// "ß" has no one-letter uppercase in `uppercased()` (it becomes "SS"); the capital sharp s
    /// is the right capital for a key that types one letter.
    /// A key that types more than one character (".com") is not a letter and keeps its case.
    private static func capitalised(_ text: String) -> String {
        guard text.count == 1 else { return text }
        switch text {
        case "ß": return "\u{1E9E}"
        // The dotless i's capital is a plain I; the stock row offers the dotted one there.
        case "ı": return "İ"
        default: return text.uppercased()
        }
    }

    // MARK: - Shift

    /// The lift of a shift touch. On the shift key it taps: off to on, on to off (or to caps lock
    /// on a second tap within the window), caps lock to off. Slid onto a character it types that
    /// character as a capital and goes back to what shift was before the touch (caps lock stays,
    /// anything else ends up off). Anywhere else, or if another finger used shift meanwhile, it
    /// restores what it was.
    private mutating func resolveShift(
        _ touch: Touch, bias: [String: Double], into out: inout [TypingEffect]
    ) {
        if touch.popup != nil { out.append(.hidePopup) }
        let landed = HitTester.key(at: touch.point, frames: frames, bias: bias)
        var result = touch.priorShift

        if !touch.shiftUsed {
            if landed?.kind == .shift {
                let isDouble =
                    touch.priorShift == .on
                    && lastShiftTapDown.map {
                        touch.downTime - $0 <= Self.shiftDoubleTapWindow + Self.epsilon
                    } == true
                switch touch.priorShift {
                case .off:
                    result = .on
                    lastShiftTapDown = touch.downTime
                case .on:
                    result = isDouble ? .capsLock : .off
                    lastShiftTapDown = nil
                case .capsLock:
                    result = .off
                    lastShiftTapDown = nil
                }
            } else if let landed, case .character(let text) = landed.kind, page == .letters {
                out.append(.insert(Self.capitalised(text), tap: touch.point))
                lastShiftTapDown = nil
                result = touch.priorShift == .capsLock ? .capsLock : .off
            }
        }
        if shift != result {
            shift = result
            out.append(.setShift(result))
        }
    }

    // MARK: - Trackpad

    /// Turns travel into cursor steps. Faster sideways movement is amplified, so a long sweep
    /// crosses a line while a slow one places the cursor exactly; up and down go line by line.
    private func moveTrackpad(
        _ touch: inout Touch, to point: CGPoint, time: TimeInterval,
        into out: inout [TypingEffect]
    ) {
        let travel = point.x - touch.trackpadLast.x
        // A thumb sweeping sideways also arcs up or down; only movement that is mostly vertical
        // counts toward a line, and a sideways step forgets what had gathered.
        let rise = point.y - touch.trackpadLast.y
        if abs(rise) > abs(travel) { touch.trackpadLineResidual += rise }
        let elapsed = max(time - touch.trackpadLastTime, Self.trackpadMinimumInterval)
        let speed = abs(travel) / CGFloat(elapsed)
        touch.trackpadLast = point
        touch.trackpadLastTime = time
        touch.trackpadResidual += travel * Self.trackpadGain(speed: speed)
        let steps = Int((touch.trackpadResidual / Self.trackpadPointsPerCharacter).rounded(.towardZero))
        if steps != 0 {
            touch.trackpadResidual -= CGFloat(steps) * Self.trackpadPointsPerCharacter
            touch.trackpadLineResidual = 0
            out.append(.moveCursor(utf16Offset: steps))
        }
        let lines = Int((touch.trackpadLineResidual / Self.trackpadPointsPerLine).rounded(.towardZero))
        if lines != 0 {
            touch.trackpadLineResidual -= CGFloat(lines) * Self.trackpadPointsPerLine
            out.append(.moveCursorLines(lines))
        }
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
    }
}
