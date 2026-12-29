import Foundation

/// Moves the volume or the brightness along with a finger.
///
/// macOS takes tens of milliseconds to apply a change, and applies the keys one
/// by one. A finger is faster, so its steps are gathered and sent together every
/// few hundredths of a second, by setting the level. Only keys make macOS show
/// its notice, so there is one now and then. The last step is always applied.
///
/// Used from a single queue, which `schedule` calls back on.
final class LevelSlider {
    struct Control {
        /// The output or display the level is of.
        var source: () -> UInt32?
        /// The level from 0 to 1, or `nil` if only the keys can change it.
        var read: () -> Float?
        /// Returns whether it was possible.
        var write: (Float) -> Bool
        /// Presses a key, which makes macOS show its notice.
        var press: (_ isUp: Bool, _ isFine: Bool) -> Void
    }

    /// macOS applies a key after it is pressed, but a level while it is set.
    static let keyInterval: TimeInterval = 0.06
    static let writeInterval: TimeInterval = 0.03
    private static let writesPerKey = 3
    /// When every key has surely taken effect.
    private static let settleTime: TimeInterval = 0.2
    /// A fine key moves the level by one step, and a normal one by four.
    static let stepsInLevel = 64
    private static let stepsInKey = 4

    /// Whether keys may be pressed for the notice.
    var usesKeys = false

    private let control: Control
    private let schedule: (TimeInterval, @escaping () -> Void) -> Void
    /// Between the first step and the check after the last one.
    private var isSliding = false
    /// A change was sent a moment ago.
    private var isWaiting = false
    /// Counts what happens, to tell whether a check is still due.
    private var turn = 0
    private var source: UInt32?
    /// In steps, not whole when the slide starts between two. `nil` if unknown.
    private var sent: Float?
    private var target: Float = 0
    /// Steps still to send, when the level is unknown.
    private var unsent = 0
    private var writesSinceKey = 0

    init(control: Control, schedule: @escaping (TimeInterval, @escaping () -> Void) -> Void) {
        self.control = control
        self.schedule = schedule
    }

    /// Returns whether the level is at one of its limits.
    @discardableResult
    func move(by steps: Int) -> Bool {
        let limit = Float(Self.stepsInLevel)
        let begins = !isSliding
        if begins {
            isSliding = true
            start()
        }
        guard sent != nil else {
            unsent = min(max(unsent + steps, -Self.stepsInLevel), Self.stepsInLevel)
            if !isWaiting { advance() }
            return false
        }
        target = min(max(target + Float(steps), 0), limit)
        // Nothing changes at the limit, but the notice says so and an output
        // that is muted is heard again.
        if begins, target == sent {
            if usesKeys {
                control.press(steps > 0, true)
            } else if steps > 0 {
                _ = control.write(target / limit)
            }
        }
        if !isWaiting { advance() }
        return target <= 0 || target >= limit
    }

    private func start() {
        source = control.source()
        sent = control.read().map { $0 * Float(Self.stepsInLevel) }
        target = sent ?? 0
        (unsent, writesSinceKey) = (0, 0)
    }

    /// Sends what there is and comes back until there is nothing left.
    private func advance() {
        turn += 1
        // The level of one output must not be given to another.
        if control.source() != source { start() }
        isWaiting = send()
        if isWaiting {
            let pause = writesSinceKey > 0 ? Self.writeInterval : Self.keyInterval
            schedule(pause) { [weak self] in self?.advance() }
        } else {
            schedule(Self.settleTime) { [weak self, turn] in
                if self?.turn == turn { self?.settle() }
            }
        }
    }

    /// Returns whether something had to be sent.
    private func send() -> Bool {
        guard let sent else { return sendKeys() }
        let distance = target - sent
        guard abs(distance) > 0.01 else { return false }
        let isUp = distance > 0
        // A step for the key, so that the notice follows the finger.
        let isKeyTurn = usesKeys && (writesSinceKey >= Self.writesPerKey || abs(distance) <= 1)
        if !isKeyTurn {
            let level = usesKeys ? target - (isUp ? 1 : -1) : target
            if control.write(level / Float(Self.stepsInLevel)) {
                self.sent = level
                writesSinceKey += 1
                return true
            }
            guard usesKeys else { return false }
            self.sent = nil
            (unsent, writesSinceKey) = (Int(distance.rounded()), 0)
            return sendKeys()
        }
        control.press(isUp, true)
        self.sent = abs(distance) <= 1 ? target : sent + (isUp ? 1 : -1)
        writesSinceKey = 0
        return true
    }

    private func sendKeys() -> Bool {
        let isFine = abs(unsent) < Self.stepsInKey
        guard unsent != 0, usesKeys || !isFine else { return false }
        control.press(unsent > 0, isFine)
        unsent -= unsent.signum() * (isFine ? 1 : Self.stepsInKey)
        return true
    }

    /// A key that acted late may have put an older level back.
    private func settle() {
        isSliding = false
        guard sent != nil, control.source() == source, let level = control.read() else { return }
        // Many outputs round the level, which is not worth correcting.
        if abs(level * Float(Self.stepsInLevel) - target) > 0.75 {
            _ = control.write(target / Float(Self.stepsInLevel))
        }
    }
}
