/// Whether the return key works, for a field that asks for it to wait for text
/// (`enablesReturnKeyAutomatically`: a message's Send, a search's Search). Apple's keyboard dims
/// return there while the field is empty.
///
/// A host that does not report its text would leave the key dead for good, so once something was
/// typed into the field the key only waits if that host has been seen to report text.
public struct ReturnKeyGate: Equatable, Sendable {
    private var typed = false
    private var hostReportsText = false
    /// Typed since the host last reported a change: its text may not show the letters yet.
    private var awaitingHost = false

    public init() {}

    /// The keys, dictation or a panel put text into the field.
    public mutating func noteTyped() {
        typed = true
        awaitingHost = true
    }

    /// The host reported a change, so what it says about its text is current.
    public mutating func noteHostChange() { awaitingHost = false }

    /// Whether return acts, given whether the field asks for the wait and whether the host shows
    /// any text in it now.
    public mutating func allowsReturn(waitsForText: Bool, hasText: Bool) -> Bool {
        if hasText { hostReportsText = true }
        guard waitsForText else { return true }
        return hasText || awaitingHost || (typed && !hostReportsText)
    }
}
