// How long the main thread is busy while someone types fast and badly. A touch that lands during a stall waits,
// and the haptics of the touches that waited come all at once (owner, 2026-12-31). MODE=timing; run it on a
// quiet Mac, one process at a time.
import Foundation
@testable import MurmurTyping
import UIKit

@MainActor final class Stalls {
    var spans: [String: [Double]] = [:]
    /// From the main run loop waking to it sleeping again.
    var busy: [Double] = []
    private var woke = ContinuousClock.now
    private var observer: CFRunLoopObserver?

    static func ms(_ from: ContinuousClock.Instant) -> Double { (ContinuousClock.now - from) / .milliseconds(1) }

    func watch() {
        let flags: CFRunLoopActivity = [.afterWaiting, .beforeWaiting]
        observer = CFRunLoopObserverCreateWithHandler(nil, flags.rawValue, true, 0) { [weak self] _, activity in
            MainActor.assumeIsolated {
                guard let self else { return }
                if activity == .afterWaiting { self.woke = .now } else { self.busy.append(Self.ms(self.woke)) }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    func time(_ name: String, _ body: () -> Void) {
        let from = ContinuousClock.now
        body()
        spans[name, default: []].append(Self.ms(from))
    }

    static func line(_ name: String, _ values: [Double]) -> String {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return "" }
        func at(_ share: Double) -> String { String(format: "%6.2f", sorted[min(Int(Double(sorted.count) * share), sorted.count - 1)]) }
        let over = [8.0, 16, 30].map { limit in "\(sorted.filter { $0 > limit }.count)" }.joined(separator: "/")
        return "TIMING \(name.padding(toLength: 14, withPad: " ", startingAt: 0)) n \(sorted.count) median \(at(0.5)) p90 \(at(0.9)) p99 \(at(0.99)) max \(at(1)) ms, over 8/16/30 ms: \(over)"
    }
}

@MainActor func measureStalls(_ t: Typist, lines: [String]) async {
    let stalls = Stalls()
    var random = Random(seed: UInt64(number("SEED", 1)) &* 31)
    stalls.watch()
    for line in lines {
        for word in line.lowercased().split(separator: " ").map(String.init) {
            var letters = Array(word)
            let roll = Double.random(in: 0..<1, using: &random)
            if word.count >= 4, roll < 0.6 { letters = edited(edited(letters, t, &random), t, &random) }
            if word.count >= 7, roll < 0.3 { letters = edited(letters, t, &random) }
            for c in letters + [" "] {
                let k = t.centre(c)
                let p = CGPoint(x: k.x + 5 * AutocorrectReplayTests.gaussian(&random), y: k.y + 6 * AutocorrectReplayTests.gaussian(&random))
                t.touch += 1
                let id = t.touch
                stalls.time("touch down") { t.typing.handle(.began(id: id, point: p, time: t.uptime)) }
                await sleep(pace / 2)
                stalls.time(c == " " ? "word end" : "letter") { t.typing.handle(.ended(id: id, point: p, time: t.uptime)) }
                await sleep(pace / 2)
            }
        }
        await sleep(0.2 + lag)
        t.host.clear()
        await sleep(0.2 + lag)
    }
    for (name, values) in stalls.spans.sorted(by: { $0.key < $1.key }) { print(Stalls.line(name, values)) }
    print(Stalls.line("main busy", stalls.busy))
}
