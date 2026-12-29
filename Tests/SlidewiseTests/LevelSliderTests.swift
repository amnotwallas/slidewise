import Foundation
import Testing

@testable import Slidewise

/// A level with a clock moved by hand. Its keys act late, like those of macOS,
/// and from the level that was known when they were pressed.
private final class FakeLevel: @unchecked Sendable {
    enum Change: Equatable {
        case write(Float)
        case key(isUp: Bool, isFine: Bool)
    }

    var level: Float?
    var source: UInt32 = 1
    var canWrite = true
    var changes: [(time: TimeInterval, change: Change)] = []
    var keyDelay: TimeInterval = 0.041
    private(set) var now: TimeInterval = 0
    /// Kept until the end of the test, as the app does.
    var slider: LevelSlider?
    private var pending: [(time: TimeInterval, work: () -> Void)] = []

    init(_ level: Float?) { self.level = level }

    var keys: [Change] { changes.map(\.change).filter { if case .key = $0 { true } else { false } } }
    var writes: Int { changes.count - keys.count }

    var control: LevelSlider.Control {
        LevelSlider.Control(
            source: { [self] in source },
            read: { [self] in level },
            write: { [self] value in
                guard level != nil, canWrite else { return false }
                changes.append((now, .write(value)))
                level = value
                return true
            },
            press: { [self] isUp, isFine in
                changes.append((now, .key(isUp: isUp, isFine: isFine)))
                guard let base = level else { return }
                let step: Float = (isUp ? 1 : -1) / (isFine ? 64 : 16)
                after(keyDelay) { [self] in level = min(max(base + step, 0), 1) }
            })
    }

    func after(_ delay: TimeInterval, _ work: @escaping () -> Void) {
        pending.append((now + delay, work))
    }

    func advance(to time: TimeInterval) {
        while let next = pending.indices.min(by: { pending[$0].time < pending[$1].time }),
            pending[next].time <= time
        {
            let (due, work) = pending.remove(at: next)
            now = due
            work()
        }
        now = time
    }
}

@Suite struct LevelSliderTests {
    private func slider(_ fake: FakeLevel, usesKeys: Bool = true) -> LevelSlider {
        let slider = LevelSlider(control: fake.control, schedule: { fake.after($0, $1) })
        slider.usesKeys = usesKeys
        fake.slider = slider
        return slider
    }

    /// One step at a time, evenly, as a slide does.
    private func slide(_ slider: LevelSlider, _ fake: FakeLevel, steps: Int, perSecond: Double) {
        let start = fake.now
        for index in 0..<abs(steps) {
            fake.advance(to: start + Double(index) / perSecond)
            slider.move(by: steps.signum())
        }
    }

    /// 200 steps a second is a brisk slide on the built-in trackpad.
    @Test(arguments: [true, false]) func aFastSlideSendsFewChanges(usesKeys: Bool) {
        let fake = FakeLevel(0.25)
        let slider = slider(fake, usesKeys: usesKeys)
        slide(slider, fake, steps: 40, perSecond: 200)
        fake.advance(to: 5)
        for (previous, next) in zip(fake.changes, fake.changes.dropFirst()) {
            var pause = LevelSlider.keyInterval
            if case .write = previous.change { pause = LevelSlider.writeInterval }
            #expect(next.time - previous.time >= pause - 1e-9)
        }
        #expect(fake.changes.count <= 10)
        #expect(fake.level == 0.25 + 40 / 64)
        // macOS shows its notice only for keys.
        #expect(fake.keys.isEmpty == !usesKeys)
    }

    @Test func theLastValueIsAppliedSoonAfterTheSlide() {
        let fake = FakeLevel(0.75)
        slide(slider(fake), fake, steps: -31, perSecond: 200)
        fake.advance(to: fake.now + 3 * LevelSlider.keyInterval + fake.keyDelay)
        #expect(fake.level == 0.75 - 31 / 64)
    }

    /// Slow slides feel as they did: each step is a key.
    @Test func aSlowSlidePressesAKeyForEachStep() {
        let fake = FakeLevel(0.5)
        slide(slider(fake), fake, steps: 8, perSecond: 10)
        fake.advance(to: 5)
        #expect(fake.keys.count == 8 && fake.writes == 0)
        #expect(fake.level == 0.5 + 8 / 64)
    }

    /// A key that acts after the next write puts an older level back.
    @Test func aLateKeyDoesNotChangeTheLastValue() {
        let fake = FakeLevel(0.25)
        fake.keyDelay = 0.1
        slide(slider(fake), fake, steps: 40, perSecond: 200)
        fake.advance(to: 5)
        #expect(fake.level == 0.25 + 40 / 64)
    }

    @Test func stepsBackCancelTheOnesNotSent() {
        let fake = FakeLevel(0.5)
        let slider = slider(fake)
        slider.move(by: 1)
        slider.move(by: 10)
        slider.move(by: -11)
        fake.advance(to: 5)
        #expect(fake.level == 0.5)
        #expect(fake.changes.count == 2)
    }

    /// Going past an end does not have to be undone to come back.
    @Test func theLevelTurnsBackFromItsLimitAtOnce() {
        let fake = FakeLevel(1 - 2 / 64)
        let slider = slider(fake)
        #expect(!slider.move(by: 1))
        #expect(slider.move(by: 30))
        #expect(!slider.move(by: -4))
        fake.advance(to: 5)
        #expect(fake.level == 60.0 / 64)
    }

    @Test func aSlideAtTheLimitStillShowsTheNotice() {
        let fake = FakeLevel(1)
        #expect(slider(fake).move(by: 1))
        fake.advance(to: 5)
        #expect(fake.changes.map(\.change) == [.key(isUp: true, isFine: true)])
        #expect(fake.level == 1)
    }

    /// Some external outputs and displays only answer to the keys.
    @Test func aLevelThatCannotBeReadUsesFewLargerKeys() {
        let fake = FakeLevel(nil)
        slide(slider(fake), fake, steps: 42, perSecond: 200)
        fake.advance(to: 5)
        let coarse = fake.keys.count { $0 == .key(isUp: true, isFine: false) }
        let fine = fake.keys.count { $0 == .key(isUp: true, isFine: true) }
        #expect(coarse * 4 + fine == 42)
        #expect(fake.changes.count <= 14)
        #expect(fake.writes == 0)
    }

    /// Writing the level also unmutes the output.
    @Test func withoutKeysASlideUpAtTheLimitWritesIt() {
        let fake = FakeLevel(1)
        let slider = slider(fake, usesKeys: false)
        slider.move(by: 1)
        fake.advance(to: 5)
        slider.move(by: -64)
        fake.advance(to: 10)
        slider.move(by: -1)
        fake.advance(to: 15)
        #expect(fake.changes.map(\.change) == [.write(1), .write(0)])
    }

    /// The level of the speakers could be too loud for headphones.
    @Test(arguments: [0.1, 0.3]) func theLevelIsNotCarriedToAnotherOutput(at time: Double) {
        let fake = FakeLevel(0.5)
        slide(slider(fake), fake, steps: 20, perSecond: 200)
        fake.advance(to: time)
        (fake.source, fake.level) = (2, 0.125)
        fake.advance(to: 5)
        #expect(fake.level == 0.125)
    }

    @Test func aLevelThatCannotBeWrittenUsesTheKeys() {
        let fake = FakeLevel(0.25)
        fake.canWrite = false
        slide(slider(fake), fake, steps: 40, perSecond: 200)
        fake.advance(to: 5)
        #expect(fake.changes.count <= 14)
        #expect(fake.level == 0.25 + 40 / 64)
    }

    @Test func theNextSlideStartsFromTheLevelThereIs() {
        let fake = FakeLevel(0.25)
        let slider = slider(fake)
        slider.move(by: 8)
        fake.advance(to: 5)
        fake.level = 0.75
        slider.move(by: 8)
        fake.advance(to: 10)
        #expect(fake.level == 0.875)
    }
}
