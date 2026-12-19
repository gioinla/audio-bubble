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
    private var attempts: [String: [TimeInterval]] = [:]
    private var globalAttempts: [TimeInterval] = []
    private var cooldowns: [String: TimeInterval] = [:]
    private var retryAfter: [String: TimeInterval] = [:]
    private var singleProbe = Set<String>()
    private var globalCooldown: TimeInterval?
    private(set) var isPaused = false
    private var inputRoute: MeterInputRoute?
    private var inputKey: String { inputRoute?.uid ?? "unidentified" }

    mutating func observeInput(_ route: MeterInputRoute, now: TimeInterval) -> Bool {
        guard inputRoute != route else { return false }
        inputRoute = route
        routeChanged(now: now)
        return true
    }

    mutating func setEnabled(_ value: Bool, now: TimeInterval) {
        enabled = value
        isPaused = false
        attempts = [:]
        globalAttempts = []
        cooldowns = [:]
        retryAfter = [:]
        singleProbe = []
        globalCooldown = nil
        failures = 0
        startedAt = nil
        healthySince = nil
        nextAttempt = value ? now : nil
    }

    // Wait for the route to settle; device notifications must not bypass failure backoff.
    mutating func routeChanged(now: TimeInterval) {
        guard enabled else { return }
        startedAt = nil
        healthySince = nil
        nextAttempt = max(now + 1, retryAfter[inputKey] ?? 0,
                          cooldowns[inputKey] ?? 0, globalCooldown ?? 0)
        isPaused = (cooldowns[inputKey] ?? 0) > now || (globalCooldown ?? 0) > now
    }

    mutating func didStart(now: TimeInterval) {
        startedAt = now
        healthySince = nil
        nextAttempt = nil
        retryAfter[inputKey] = nil
        isPaused = false
    }

    mutating func didFail(now: TimeInterval) {
        startedAt = nil
        healthySince = nil
        guard enabled else { nextAttempt = nil; return }
        let delays: [TimeInterval] = [0.5, 1, 2, 4, 8, 15]
        nextAttempt = now + delays[min(failures, delays.count - 1)]
        retryAfter[inputKey] = nextAttempt
        failures = min(failures + 1, delays.count)
    }

    mutating func action(now: TimeInterval, permitted: Bool, running: Bool,
                         lastBuffer: TimeInterval?, inputReady: Bool = true) -> Action {
        guard enabled, permitted else { return .none }
        if let startedAt {
            // Health depends on delivered buffers, never their amplitude: silence is healthy.
            if (!running && (lastBuffer != nil || now - startedAt > 5)) ||
                (lastBuffer.map { now - $0 > 3 } ?? (now - startedAt > 5)) {
                return .recover
            }
            if lastBuffer != nil {
                if healthySince == nil { healthySince = now }
                if now - (healthySince ?? now) >= 10 { failures = 0 }
                if now - (healthySince ?? now) >= 60 {
                    attempts[inputKey] = nil
                    singleProbe.remove(inputKey)
                    globalAttempts = []
                    globalCooldown = nil
                }
            }
            return .none
        }
        guard inputReady else { return .none }
        // A different current input has its own history. Nothing here chooses a device.
        if let deadline = cooldowns[inputKey] {
            if now < deadline { isPaused = true; return .none }
            cooldowns[inputKey] = nil
            attempts[inputKey] = nil
            singleProbe.insert(inputKey) // One gentle probe, not another burst of three.
        }
        if let deadline = globalCooldown {
            if now < deadline { isPaused = true; return .none }
            globalCooldown = nil
        }
        isPaused = false
        guard let deadline = nextAttempt, now >= deadline else { return .none }
        attempts = attempts.mapValues { $0.filter { now - $0 < 120 } }.filter { !$0.value.isEmpty }
        globalAttempts.removeAll { now - $0 >= 120 }
        // Bound retained hardware history without storing it in preferences.
        cooldowns = cooldowns.filter { now - $0.value < 120 }
        retryAfter = retryAfter.filter { now - $0.value < 120 }
        singleProbe = singleProbe.filter { $0 == inputKey || attempts[$0] != nil || cooldowns[$0] != nil }
        guard (attempts[inputKey]?.count ?? 0) < (singleProbe.contains(inputKey) ? 1 : 3) else {
            cooldowns[inputKey] = now + 60
            isPaused = true
            nextAttempt = now + 60
            return .none
        }
        guard globalAttempts.count < 6 else {
            let deadline = max(now + 30, (globalAttempts.first ?? now) + 120)
            globalCooldown = deadline
            isPaused = true
            nextAttempt = deadline
            return .none
        }
        attempts[inputKey, default: []].append(now)
        globalAttempts.append(now)
        nextAttempt = nil // Consume the start request, even before its completion.
        return .start
    }

    // A deliberate user selection may retry immediately; automatic notifications cannot.
    mutating func userSelectedInput(now: TimeInterval) {
        attempts[inputKey] = nil
        cooldowns[inputKey] = nil
        retryAfter[inputKey] = nil
        singleProbe.remove(inputKey)
        globalAttempts = []
        globalCooldown = nil
        isPaused = false
        failures = 0
        if enabled && startedAt == nil { nextAttempt = now + 1 }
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
