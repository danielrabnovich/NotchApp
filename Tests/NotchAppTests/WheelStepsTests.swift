import Foundation
import Testing
@testable import NotchApp

@Suite struct WheelStepsTests {
    @Test func oneClickIsOneTab() {
        var w = WheelSteps()
        #expect(w.step(dx: 0, dy: -1, precise: false, at: 10) == 1)
        #expect(w.step(dx: 0, dy: 1, precise: false, at: 11) == -1)
        #expect(w.step(dx: -1, dy: 0, precise: false, at: 12) == 1)
    }

    @Test func aFastSpinIsHeldBack() {
        var w = WheelSteps()
        let steps = (0..<50).map { w.step(dx: 0, dy: -3, precise: false, at: 10 + Double($0) * 0.01) }
        #expect((4...5).contains(steps.reduce(0, +)))
    }

    @Test func aSmoothWheelAddsUp() {
        var w = WheelSteps()
        let steps = (0..<6).map { w.step(dx: 0, dy: -10, precise: true, at: 10 + Double($0) * 0.05) }
        #expect(steps == [0, 0, 1, 0, 0, 1] || steps.reduce(0, +) == 1)
        // A nudge, then nothing, then another nudge: not a turn.
        #expect(w.step(dx: 0, dy: -20, precise: true, at: 20) == 0)
        #expect(w.step(dx: 0, dy: -20, precise: true, at: 21) == 0)
        // Back the other way starts over.
        #expect(w.step(dx: 0, dy: 20, precise: true, at: 21.1) == 0)
    }

    @Test func nothingMovedIsNoStep() {
        var w = WheelSteps()
        #expect(w.step(dx: 0, dy: 0, precise: false, at: 10) == 0)
    }
}
