import Foundation
import CoreAudio
import AVFoundation
import AudioToolbox

var checks = 0
func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    checks += 1
    if !condition() { fatalError("FAIL: \(message)") }
}
func action(_ p: inout MeterRecovery, _ t: Double, running: Bool = false, buffer: Double? = nil, permitted: Bool = true) -> MeterRecovery.Action {
    p.action(now: t, permitted: permitted, running: running, lastBuffer: buffer)
}
let laptopScreen = CGRect(x: 0, y: 0, width: 1440, height: 880)
let secondScreen = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
let panel = CGRect(x: 100, y: 150, width: 260, height: 112)
expect(PanelPlacement.visibleFrame(panel, screens: [laptopScreen]) == panel, "manual panel position stays put")
let onExternal = CGRect(x: -1000, y: 600, width: 260, height: 112)
expect(PanelPlacement.visibleFrame(onExternal, screens: [laptopScreen, secondScreen]) == onExternal, "panel stays on the chosen external screen")
let returned = PanelPlacement.visibleFrame(onExternal, screens: [laptopScreen])
expect(laptopScreen.contains(returned), "unplugged display brings panel onto remaining screen")
for x in [-10000.0, -1, 100, 1400, 10000] {
    for y in [-10000.0, -1, 100, 860, 10000] {
        let placed = PanelPlacement.visibleFrame(CGRect(x: x, y: y, width: 260, height: 112), screens: [laptopScreen])
        expect(laptopScreen.contains(placed), "panel header and close button remain reachable after display changes")
    }
}
expect(PanelPlacement.visibleFrame(panel, screens: []) == panel, "temporary no-display state is harmless")
var p = MeterRecovery()
expect(action(&p, 0) == .none, "meter starts off")
p.routeChanged(now: 0)
expect(action(&p, 10) == .none, "off ignores device notifications")
p.setEnabled(true, now: 10)
expect(action(&p, 10, permitted: false) == .none, "denied permission prevents capture")
expect(action(&p, 10) == .start, "permission grant allows requested start")
p.didStart(now: 10)
expect(action(&p, 14.9, running: true) == .none, "Bluetooth startup grace")
expect(action(&p, 15.1, running: true) == .recover, "no first buffer recovers")
p.didFail(now: 15.1)
expect(action(&p, 15.5) == .none, "no busy retries")
expect(action(&p, 15.6) == .start, "retry deadline")
p.didStart(now: 15.6)
for time in stride(from: 16.0, to: 80.0, by: 0.5) {
    expect(action(&p, time, running: true, buffer: time) == .none, "silence is healthy with buffers")
}
expect(action(&p, 83.1, running: true, buffer: 80) == .recover, "stalled running engine detected")
expect(action(&p, 80, running: false, buffer: 80) == .recover, "stopped engine detected despite fresh buffer")
p.routeChanged(now: 80) // Input reconfiguration needs a stable interval.
for time in stride(from: 80.0, through: 80.4, by: 0.01) { p.routeChanged(now: time) }
expect(action(&p, 80.49) == .none, "notification burst settles")
expect(action(&p, 81.39) == .none, "wait until the last route notification settles")
expect(action(&p, 81.5) == .start, "restart once the input has settled")
p.setEnabled(false, now: 80.5)
expect(action(&p, 100) == .none, "off cancels pending retry and delayed permission completion")
p.setEnabled(true, now: 0)
var time = 0.0
for expected in [0.5, 1.0, 2, 4, 8, 15, 15, 15] {
    p.didFail(now: time)
    expect(p.nextAttempt == time + expected, "bounded Bluetooth backoff")
    time += expected
}
p.didStart(now: time)
_ = action(&p, time, running: true, buffer: time)
_ = action(&p, time + 11, running: true, buffer: time + 11)
expect(p.failures == 0, "stable capture resets retry history")

let samples = MeterSamples()
let oldToken = samples.reset()
samples.accept(token: oldToken, peak: 0.7, at: 1)
expect(samples.read(clearPeak: true).peak == 0.7, "sample peak accumulated")
expect(samples.read().peak == 0 && samples.read().lastBuffer == 1, "drawing does not erase heartbeat")
let newToken = samples.reset()
samples.accept(token: oldToken, peak: 1, at: 2)
expect(samples.read().lastBuffer == nil, "stale tap cannot revive stopped meter")
samples.accept(token: newToken, peak: 0, at: 3)
expect(samples.read().lastBuffer == 3 && !samples.read().sawSignal, "silent callback retains heartbeat")
DispatchQueue.concurrentPerform(iterations: 10000) { i in
    samples.accept(token: newToken, peak: Float(i % 10) / 10, at: 4)
    _ = samples.read(clearPeak: i % 3 == 0)
}
expect(samples.read().count == 10001, "concurrent audio/UI accesses retain all callbacks")

for interleaved in [false, true] {
    for channels: AVAudioChannelCount in [1, 2, 8] {
      for rate in [16000.0, 44100, 48000, 96000] {
        let layout = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | channels)!
        let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, interleaved: interleaved, channelLayout: layout)
        let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 64)!
        buf.frameLength = 64
        let buffers = UnsafeMutableAudioBufferListPointer(buf.mutableAudioBufferList)
        for audio in buffers {
            let data = audio.mData!.assumingMemoryBound(to: Float.self)
            data.initialize(repeating: 0, count: Int(audio.mDataByteSize) / MemoryLayout<Float>.size)
        }
        expect(MeterDSP.peak(buf) == 0, "silent multichannel buffer")
        let last = buffers[buffers.count - 1]
        last.mData!.assumingMemoryBound(to: Float.self)[Int(last.mDataByteSize) / MemoryLayout<Float>.size - 1] = -0.75
        expect(MeterDSP.peak(buf) == 0.75, "all channel layouts meter correctly")
        buf.frameLength = 0
        expect(MeterDSP.peak(buf) == 0, "empty buffer")
      }
    }
}

let devices = [AudioDevice(id: 1, name: "Built-in", hasInput: true, hasOutput: true, uid: "fixture-built-in"),
               AudioDevice(id: 2, name: "Bluetooth", hasInput: true, hasOutput: false, uid: "fixture-bluetooth"),
               AudioDevice(id: 3, name: "Virtual", hasInput: false, hasOutput: true, uid: "fixture-virtual")]
var writes: [(UInt32, UInt32)] = []
let writer: (UInt32, UInt32) -> OSStatus = { writes.append(($0, $1)); return noErr }
expect(CA.setDefault(2, input: true, devices: devices, write: writer) == nil, "valid input switch")
expect(writes.count == 1 && writes[0].0 == kAudioHardwarePropertyDefaultInputDevice, "input leaves output alone")
writes = []
expect(CA.setDefault(3, input: false, devices: devices, write: writer) == nil, "valid virtual output")
expect(writes.map { $0.0 } == [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultSystemOutputDevice], "output follows existing alert-output behavior")
writes = []
expect(CA.setDefault(2, input: true, expectedUID: "fixture-disconnected", devices: devices, write: writer) != nil && writes.isEmpty, "a reused device ID cannot redirect a stale click")
expect(CA.setDefault(2, input: true, expectedUID: "", devices: devices, write: writer) != nil && writes.isEmpty, "missing device identity cannot redirect a click")
expect(CA.setDefault(2, input: true, expectedUID: "fixture-bluetooth", devices: devices, write: writer) == nil && writes.count == 1, "matching identity permits one explicit selection")
writes = []
expect(CA.setDefault(999, input: true, devices: devices, write: writer) != nil && writes.isEmpty, "disappearing device cannot be selected")
expect(CA.setDefault(2, input: false, devices: devices, write: writer) != nil && writes.isEmpty, "unsupported direction cannot be selected")
expect(CA.setDefault(1, input: false, devices: devices, write: { _, _ in -1 }) != nil, "hardware error surfaced")
var attempts = 0
expect(CA.setDefault(1, input: false, devices: devices, write: { _, _ in attempts += 1; return attempts == 1 ? 0 : -1 })?.contains("Output changed") == true, "partial alert-routing failure is explicit")
var volumeWrites: [Float] = []
let volumeWriter: (UInt32, Float) -> OSStatus = { _, v in volumeWrites.append(v); return 0 }
expect(!CA.setVolume(1, input: false, 0.5, elements: [], write: volumeWriter) && volumeWrites.isEmpty, "unsupported volume does not write")
expect(!CA.setVolume(1, input: false, .nan, elements: [0], write: volumeWriter) && volumeWrites.isEmpty, "invalid volume does not write")
expect(CA.setVolume(1, input: false, 1.5, elements: [1,2,3,4,5,6,7,8], write: volumeWriter), "all writable channels supported")
expect(volumeWrites == Array(repeating: 1, count: 8), "volume clamps to safe scalar bounds")
expect(!CA.setVolume(1, input: false, 0.5, elements: [1,2], write: { el, _ in el == 1 ? 0 : -1 }), "partial volume failure surfaced")

// Reproduce the previous event-loop failure: reconfiguration bypassed retry backoff.
var replay = MeterRecovery()
replay.setEnabled(true, now: 0)
var replayStarts = 0
for step in 0..<20 {
    let t = Double(step) * 2
    if action(&replay, t) == .start { replayStarts += 1; replay.didStart(now: t) }
    replay.routeChanged(now: t + 0.1)
}
expect(replayStarts == 3 && replay.isPaused, "route feedback stops after three attempts, not twenty")
replay.routeChanged(now: 40)
expect(action(&replay, 41) == .none, "device storms cannot bypass cooldown")
expect(action(&replay, 67) == .start, "cooldown retries automatically without an off/on toggle")
replay.didStart(now: 67)
replay.routeChanged(now: 68)
expect(action(&replay, 70) == .none && replay.isPaused, "failed automatic probe returns to cooldown without a burst")
replay.setEnabled(false, now: 1003)
replay.setEnabled(true, now: 1004)
expect(action(&replay, 1004) == .start, "explicit off/on permits a new attempt")
expect(action(&replay, 1004) == .none, "start request consumed before completion")

var inputPolicy = MeterRecovery()
let route = MeterInputRoute(id: 20, uid: "synthetic-input", sampleRate: 48000, channels: 2)
_ = inputPolicy.observeInput(route, now: 0)
inputPolicy.setEnabled(true, now: 0)
expect(action(&inputPolicy, 0) == .start, "first input start")
inputPolicy.didStart(now: 0)
for t in 1...1000 {
    expect(!inputPolicy.observeInput(route, now: Double(t)), "output or device-list refresh leaves unchanged input alone")
    expect(action(&inputPolicy, Double(t), running: true, buffer: Double(t)) == .none, "healthy capture survives output-only refreshes")
}
expect(inputPolicy.observeInput(MeterInputRoute(id: 21, uid: "synthetic-input", sampleRate: 16000, channels: 1), now: 1001), "reconnected input and changed format are noticed")
var unavailable = MeterRecovery()
unavailable.setEnabled(true, now: 0)
for t in 0..<1000 {
    expect(unavailable.action(now: Double(t), permitted: true, running: false, lastBuffer: nil, inputReady: false) == .none, "missing Bluetooth input does not open capture")
}
expect(!unavailable.isPaused, "missing device does not consume capture attempts")
expect(action(&unavailable, 1000) == .start, "delayed availability can recover")
var backoff = MeterRecovery()
backoff.setEnabled(true, now: 0)
for _ in 0..<6 { backoff.didFail(now: 0) }
backoff.routeChanged(now: 1)
expect(backoff.nextAttempt == 15, "route notifications cannot shorten failure backoff")

var otherInput = MeterRecovery()
_ = otherInput.observeInput(route, now: 0)
otherInput.setEnabled(true, now: 0)
for t in [0.0, 2, 4] {
    expect(action(&otherInput, t) == .start, "initial device attempts")
    otherInput.didStart(now: t)
    otherInput.routeChanged(now: t + 0.1)
}
expect(action(&otherInput, 6) == .none && otherInput.isPaused, "unstable input enters cooldown")
_ = otherInput.observeInput(MeterInputRoute(id: 30, uid: "healthy-built-in", sampleRate: 48000, channels: 1), now: 7)
expect(action(&otherInput, 8) == .start, "new current input can recover while prior device cools down")
otherInput.didStart(now: 8)
otherInput.userSelectedInput(now: 9)
expect(action(&otherInput, 10, running: true, buffer: 10) == .none, "explicit selection retains an already healthy stream")

// Automatically changing device identities cannot bypass the global start limit.
var identityStorm = MeterRecovery()
identityStorm.setEnabled(true, now: 0)
var recentStarts: [Double] = []
for n in 0..<1800 {
    let t = Double(n) * 2
    _ = identityStorm.observeInput(MeterInputRoute(id: UInt32(n + 100), uid: "fixture-\(n)", sampleRate: 48000, channels: 1), now: t)
    if action(&identityStorm, t + 1) == .start {
        recentStarts.append(t + 1)
        identityStorm.didStart(now: t + 1)
    }
    recentStarts.removeAll { t + 1 - $0 >= 120 }
    expect(recentStarts.count <= 6, "one hour of changing identities never exceeds six automatic starts per two minutes")
}
var prolongedFailure = MeterRecovery()
prolongedFailure.setEnabled(true, now: 0)
var probeTimes: [Double] = []
for n in 0..<3600 {
    let t = Double(n)
    if action(&prolongedFailure, t) == .start {
        probeTimes.append(t)
        prolongedFailure.didFail(now: t)
    }
}
expect(probeTimes.count > 3 && probeTimes.count < 65, "failed input retries hands-free but slowly over an hour")
for pair in zip(probeTimes.dropFirst(3), probeTimes.dropFirst(4)) {
    expect(pair.1 - pair.0 >= 60, "later automatic probes are at least a minute apart")
}
prolongedFailure.setEnabled(false, now: 3601)
expect(action(&prolongedFailure, 7200) == .none, "meter off cancels an automatic cooldown retry")

// Exercise the real input-capture lifecycle against a fake AudioQueue boundary.
final class FakeInputBackend: InputQueueBackend {
    var events: [String] = []
    var failAt: String?
    var active = false
    var callback: AudioQueueInputCallback?
    var context: UnsafeMutableRawPointer?
    let handle = OpaquePointer(bitPattern: 1)!
    func result(_ operation: String) -> OSStatus { events.append(operation); return failAt == operation ? -1 : 0 }
    func create(_ format: inout AudioStreamBasicDescription, context: UnsafeMutableRawPointer,
                callback: AudioQueueInputCallback, queue: inout AudioQueueRef?) -> OSStatus {
        self.callback = callback; self.context = context
        expect(format.mFormatID == kAudioFormatLinearPCM && format.mBitsPerChannel == 32, "input requests Float32 PCM")
        let status = result("create")
        if status == 0 { queue = handle }
        return status
    }
    func selectInput(_ queue: AudioQueueRef, uid: CFString) -> OSStatus {
        expect(uid as String == "synthetic-input", "capture selects the requested input UID")
        return result("select-input")
    }
    func prepare(_ queue: AudioQueueRef, bytes: UInt32) -> OSStatus { result("prepare") }
    func start(_ queue: AudioQueueRef) -> OSStatus { let r = result("start-input"); active = r == 0; return r }
    func enqueue(_ queue: AudioQueueRef, buffer: AudioQueueBufferRef) -> OSStatus { result("enqueue") }
    func running(_ queue: AudioQueueRef) -> Bool { active }
    func stop(_ queue: AudioQueueRef) { events.append("stop-input"); active = false }
    func dispose(_ queue: AudioQueueRef) { events.append("dispose") }
}
for failure in [nil, "create", "select-input", "prepare", "start-input"] as [String?] {
    let backend = FakeInputBackend(); backend.failAt = failure
    let capture = InputQueueCapture(backend: backend)
    let values = MeterSamples(); let token = values.reset()
    do {
        try capture.start(uid: "synthetic-input", sampleRate: 48000, channels: 2, samples: values, token: token)
        expect(failure == nil, "injected setup failure must throw")
        expect(capture.isRunning, "successful input runs")
        let count = backend.events.count
        try capture.start(uid: "synthetic-input", sampleRate: 48000, channels: 2, samples: values, token: token)
        expect(backend.events.count == count, "duplicate start is idempotent")
        expect(backend.events == ["create", "select-input", "prepare", "start-input"], "select input before starting; no output operation")
    } catch { expect(failure != nil, "only injected failure throws") }
    capture.stop(); capture.stop()
    expect(!capture.isRunning, "stop closes capture")
    expect(backend.events.filter { $0 == "dispose" }.count == (failure == "create" ? 0 : 1), "each allocated input disposed exactly once on success or failure")
    if failure != "create" { expect(Array(backend.events.suffix(2)) == ["stop-input", "dispose"], "stop before disposal") }
}
let interleaved: [Float] = [0, 0.2, -.infinity, .nan, -0.8, 0.4]
expect(interleaved.withUnsafeBufferPointer { MeterDSP.peakInterleaved($0.baseAddress!, count: $0.count) } == 0.8, "input queue PCM peak handles channels and nonfinite values")

// Deliver generated samples through the actual queue callback, never a microphone.
let callbackBackend = FakeInputBackend()
let callbackCapture = InputQueueCapture(backend: callbackBackend)
let callbackSamples = MeterSamples()
let callbackToken = callbackSamples.reset()
try callbackCapture.start(uid: "synthetic-input", sampleRate: 48000, channels: 2,
                          samples: callbackSamples, token: callbackToken)
var generated: [Float] = [0, 0, 0, 0]
generated.withUnsafeMutableBufferPointer { floats in
    var buffer = AudioQueueBuffer(mAudioDataBytesCapacity: 16, mAudioData: floats.baseAddress!,
        mAudioDataByteSize: 16, mUserData: nil, mPacketDescriptionCapacity: 0,
        mPacketDescriptions: nil, mPacketDescriptionCount: 0)
    var stamp = AudioTimeStamp()
    callbackBackend.callback!(callbackBackend.context, callbackBackend.handle, &buffer, &stamp, 2, nil)
    expect(callbackSamples.read().count == 1 && callbackSamples.read().peak == 0, "silent queue callback is healthy")
    floats[3] = -0.65
    callbackBackend.callback!(callbackBackend.context, callbackBackend.handle, &buffer, &stamp, 2, nil)
    expect(callbackSamples.read().count == 2 && callbackSamples.read().peak == 0.65, "actual callback meters all input channels")
    _ = callbackSamples.reset()
    callbackBackend.callback!(callbackBackend.context, callbackBackend.handle, &buffer, &stamp, 2, nil)
    expect(callbackSamples.read().count == 0, "invalidated callback cannot restore old meter data")
    callbackBackend.failAt = "enqueue"
    callbackBackend.callback!(callbackBackend.context, callbackBackend.handle, &buffer, &stamp, 2, nil)
    expect(!callbackCapture.isRunning, "failed buffer requeue is visible to recovery")
}
callbackCapture.stop()
expect(callbackBackend.events.filter { $0 == "dispose" }.count == 1, "callback failure disposes once")

// Deterministic event stress: fake engine lifecycle, no hardware or permission APIs.
var rng: UInt64 = 42
var live = 0
var starts = 0
var fakeLast: Double?
p = MeterRecovery()
for step in 0..<100000 {
    let t = Double(step) / 10
    rng = rng &* 6364136223846793005 &+ 1
    switch (rng >> 32) % 13 {
    case 0: p.setEnabled(false, now: t); live = 0; fakeLast = nil
    case 1: if !p.enabled { p.setEnabled(true, now: t) }
    case 2, 3: p.routeChanged(now: t); live = 0; fakeLast = nil
    case 4: live = 0 // engine unexpectedly stops
    case 5: break // simulate missing callbacks
    default: if live == 1 { fakeLast = t }
    }
    let permitted = (rng >> 40) % 7 != 0
    if !permitted { live = 0; fakeLast = nil; p.routeChanged(now: t) }
    switch action(&p, t, running: live == 1, buffer: fakeLast, permitted: permitted) {
    case .none: break
    case .start:
        expect(live == 0 && p.enabled && permitted, "no duplicate or unauthorized start")
        starts += 1
        if rng % 3 == 0 { p.didFail(now: t) }
        else { live = 1; fakeLast = nil; p.didStart(now: t) }
    case .recover: live = 0; fakeLast = nil; p.didFail(now: t)
    }
    expect(live <= 1 && (p.enabled || live == 0), "one stream maximum, zero when off")
}
expect(starts > 100, "stress exercises repeated recovery")
print("PASS: \(checks) checks; 100000 simulated events; \(starts) simulated starts; no real audio devices opened or changed")
