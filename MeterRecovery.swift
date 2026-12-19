import Foundation

// The capture route deliberately excludes every output-device property.
struct MeterInputRoute: Equatable {
    let id: UInt32
    let uid: String
    let sampleRate: Double
    let channels: Int
}

// Hardware-free scheduling policy. All calls are made on the main thread.
struct MeterRecovery {
    enum Action { case none, start, recover }
    private(set) var enabled = false
    private(set) var nextAttempt: TimeInterval?
    private(set) var startedAt: TimeInterval?
    private(set) var failures = 0
    private var healthySince: TimeInterval?
    private var attempts: [TimeInterval] = []
    private(set) var isPaused = false
    private var inputRoute: MeterInputRoute?

    mutating func observeInput(_ route: MeterInputRoute, now: TimeInterval) -> Bool {
        guard inputRoute != route else { return false }
        inputRoute = route
        routeChanged(now: now)
        return true
    }

    mutating func setEnabled(_ value: Bool, now: TimeInterval) {
        enabled = value
        isPaused = false
        attempts = []
        failures = 0
        startedAt = nil
        healthySince = nil
        nextAttempt = value ? now : nil
    }

    // Wait for the route to settle; device notifications must not bypass failure backoff.
    mutating func routeChanged(now: TimeInterval) {
        guard enabled, !isPaused else { return }
        startedAt = nil
        healthySince = nil
        nextAttempt = max(nextAttempt ?? 0, now + 1)
    }

    mutating func didStart(now: TimeInterval) {
        startedAt = now
        healthySince = nil
        nextAttempt = nil
    }

    mutating func didFail(now: TimeInterval) {
        startedAt = nil
        healthySince = nil
        guard enabled, !isPaused else { nextAttempt = nil; return }
        let delays: [TimeInterval] = [0.5, 1, 2, 4, 8, 15]
        nextAttempt = now + delays[min(failures, delays.count - 1)]
        failures = min(failures + 1, delays.count)
    }

    mutating func action(now: TimeInterval, permitted: Bool, running: Bool,
                         lastBuffer: TimeInterval?, inputReady: Bool = true) -> Action {
        guard enabled, permitted, !isPaused else { return .none }
        if let startedAt {
            // Health depends on delivered buffers, never their amplitude: silence is healthy.
            if (!running && (lastBuffer != nil || now - startedAt > 5)) ||
                (lastBuffer.map { now - $0 > 3 } ?? (now - startedAt > 5)) {
                return .recover
            }
            if lastBuffer != nil {
                if healthySince == nil { healthySince = now }
                if now - (healthySince ?? now) >= 10 { failures = 0 }
                if now - (healthySince ?? now) >= 60 { attempts = [] }
            }
            return .none
        }
        guard inputReady, let deadline = nextAttempt, now >= deadline else { return .none }
        attempts.removeAll { now - $0 >= 120 }
        guard attempts.count < 3 else {
            isPaused = true
            nextAttempt = nil
            return .none
        }
        attempts.append(now)
        nextAttempt = nil // Consume the start request, even before its completion.
        return .start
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
