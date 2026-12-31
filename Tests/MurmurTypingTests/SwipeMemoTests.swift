import CoreGraphics
import Foundation
import os
import Testing
@testable import MurmurTyping

struct SwipeMemoTests {
    private let path = [CGPoint(x: 10, y: 10), CGPoint(x: 60, y: 12)]
    private func reading(_ word: String) -> [SwipeDecoder.Candidate] {
        [SwipeDecoder.Candidate(text: word, id: nil, score: 0, fixedScore: 0)]
    }

    @Test("A path is read once, whoever asks first")
    func readOnce() {
        let memo = SwipeMemo()
        #expect(!memo.has(path: path, previous: 3))
        #expect(memo.readings(path: path, previous: 3) { reading("to") }.first?.text == "to")
        #expect(memo.has(path: path, previous: 3))
        let again = memo.readings(path: path, previous: 3) {
            Issue.record("read again")
            return reading("no")
        }
        #expect(again.first?.text == "to")
    }

    @Test("Another path or another word before it is read anew")
    func otherPathOrWord() {
        let memo = SwipeMemo()
        _ = memo.readings(path: path, previous: 3) { reading("to") }
        #expect(memo.readings(path: path + [CGPoint(x: 61, y: 12)], previous: 3) { reading("top") }.first?.text == "top")
        #expect(memo.readings(path: path, previous: nil) { reading("too") }.first?.text == "too")
        #expect(memo.readings(path: path, previous: 3) { reading("no") }.first?.text == "to")
    }

    @Test("Old stretches of a long swipe are let go")
    func bounded() {
        let memo = SwipeMemo()
        for x in 0..<50 { _ = memo.readings(path: [CGPoint(x: x, y: 0)], previous: nil) { reading("\(x)") } }
        #expect(!memo.has(path: [CGPoint(x: 0, y: 0)], previous: nil))
        #expect(memo.has(path: [CGPoint(x: 49, y: 0)], previous: nil))
    }

    @Test("The lift waits for a reading under way instead of making its own")
    func waitsForOneUnderWay() async {
        let memo = SwipeMemo(), path = path, made = OSAllocatedUnfairLock(initialState: 0)
        let words = await withTaskGroup(of: String?.self) { group in
            for _ in 0..<4 {
                group.addTask {
                    memo.readings(path: path, previous: nil) {
                        made.withLock { $0 += 1 }
                        Thread.sleep(forTimeInterval: 0.05)
                        return [SwipeDecoder.Candidate(text: "to", id: nil, score: 0, fixedScore: 0)]
                    }.first?.text
                }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }
        #expect(words == ["to", "to", "to", "to"])
        #expect(made.withLock { $0 } == 1)
    }
}
