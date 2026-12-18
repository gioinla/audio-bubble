import Foundation

// Hardware-free scheduling policy. All calls are made on the main thread.
struct MeterRecovery {
    enum Action { case none, start, recover }
    private(set) var enabled = false
    private(set) var nextAttempt: TimeInterval?
    private(set) var startedAt: TimeInterval?
    private(set) var failures = 0
    private var healthySince: TimeInterval?

    mutating func setEnabled(_ value: Bool, now: TimeInterval) {
        enabled = value
        failures = 0
        startedAt = nil
        healthySince = nil
        nextAttempt = value ? now : nil
    }

    // Keep the first deadline in a burst; repeated notifications must not starve recovery.
    mutating func routeChanged(now: TimeInterval) {
        guard enabled else { return }
        startedAt = nil
        healthySince = nil
        nextAttempt = min(nextAttempt ?? (now + 0.5), now + 0.5)
    }

    mutating func didStart(now: TimeInterval) {
        startedAt = now
        healthySince = nil
        nextAttempt = nil
    }

    mutating func didFail(now: TimeInterval) {
        startedAt = nil
        healthySince = nil
        guard enabled else { nextAttempt = nil; return }
        let delays: [TimeInterval] = [0.5, 1, 2, 4, 8, 15]
        nextAttempt = now + delays[min(failures, delays.count - 1)]
        failures = min(failures + 1, delays.count)
    }

    mutating func action(now: TimeInterval, permitted: Bool, running: Bool,
                         lastBuffer: TimeInterval?) -> Action {
        guard enabled, permitted else { return .none }
        if let startedAt {
            // Health depends on delivered buffers, never their amplitude: silence is healthy.
            if !running || (lastBuffer.map { now - $0 > 3 } ?? (now - startedAt > 5)) {
                return .recover
            }
            if lastBuffer != nil {
                if healthySince == nil { healthySince = now }
                if now - (healthySince ?? now) >= 10 { failures = 0 }
            }
            return .none
        }
        return nextAttempt.map { now >= $0 ? .start : .none } ?? .none
    }
}

// Only a peak and heartbeat are retained. No voice audio is stored.
// The token fences callbacks from an engine that has already been discarded.
final class MeterSamples {
    private let lock = NSLock()
    private var generation = 0
    private var peak: Float = 0
    private var lastBuffer: TimeInterval?
    private var count: UInt64 = 0
    private var sawSignal = false

    @discardableResult func reset() -> Int {
        lock.lock(); defer { lock.unlock() }
        generation += 1
        peak = 0; lastBuffer = nil; count = 0; sawSignal = false
        return generation
    }

    func accept(token: Int, peak value: Float, at time: TimeInterval) {
        lock.lock(); defer { lock.unlock() }
        guard token == generation else { return }
        peak = max(peak, value)
        lastBuffer = time
        count += 1
        sawSignal = sawSignal || value > 0.001
    }

    func read(clearPeak: Bool = false) -> (peak: Float, lastBuffer: TimeInterval?, count: UInt64, sawSignal: Bool) {
        lock.lock(); defer { lock.unlock() }
        let value = (peak, lastBuffer, count, sawSignal)
        if clearPeak { peak = 0 }
        return value
    }
}
