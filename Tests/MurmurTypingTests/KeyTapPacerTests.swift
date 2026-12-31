import Foundation
import Testing

@testable import MurmurTyping

@Suite struct KeyTapPacerTests {
    /// Which of the taps play, each given as when the finger landed and when it was handled.
    private func played(_ taps: [(touch: Double, now: Double)]) -> [Bool] {
        var pacer = KeyTapPacer()
        return taps.map { pacer.allows(touch: $0.touch, now: $0.now) }
    }

    @Test("Taps handled on time all play, however fast they are")
    func onTime() {
        #expect(played([(0, 0.016), (0.09, 0.106), (0.13, 0.146), (0.16, 0.176)]) == [true, true, true, true])
    }

    @Test("Two thumbs landing nearly together each get a tap")
    func together() {
        #expect(played([(1, 1.016), (1.012, 1.028), (1.012, 1.028)]) == [true, true, true])
    }

    @Test("Touches that waited out a stall make one tap, not a burst")
    func burst() {
        #expect(played([(0, 0.2), (0.09, 0.201), (0.17, 0.202), (0.29, 0.306)]) == [true, false, false, true])
    }

    @Test("A thread that is always late by the same amount loses no tap")
    func alwaysLate() {
        #expect(played([(0, 0.1), (0.08, 0.18), (0.16, 0.26)]) == [true, true, true])
    }
}
