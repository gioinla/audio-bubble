import Foundation
import CoreAudio
import AVFoundation

var checks = 0
func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    checks += 1
    if !condition() { fatalError("FAIL: \(message)") }
}
func action(_ p: inout MeterRecovery, _ t: Double, running: Bool = false, buffer: Double? = nil, permitted: Bool = true) -> MeterRecovery.Action {
    p.action(now: t, permitted: permitted, running: running, lastBuffer: buffer)
}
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
p.routeChanged(now: 80) // Includes output-only events with unchanged input.
for time in stride(from: 80.0, through: 80.4, by: 0.01) { p.routeChanged(now: time) }
expect(action(&p, 80.49) == .none, "notification burst settles")
expect(action(&p, 80.5) == .start, "notification storm cannot postpone forever")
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

let devices = [AudioDevice(id: 1, name: "Built-in", hasInput: true, hasOutput: true),
               AudioDevice(id: 2, name: "Bluetooth", hasInput: true, hasOutput: false),
               AudioDevice(id: 3, name: "Virtual", hasInput: false, hasOutput: true)]
var writes: [(UInt32, UInt32)] = []
let writer: (UInt32, UInt32) -> OSStatus = { writes.append(($0, $1)); return noErr }
expect(CA.setDefault(2, input: true, devices: devices, write: writer) == nil, "valid input switch")
expect(writes.count == 1 && writes[0].0 == kAudioHardwarePropertyDefaultInputDevice, "input leaves output alone")
writes = []
expect(CA.setDefault(3, input: false, devices: devices, write: writer) == nil, "valid virtual output")
expect(writes.map { $0.0 } == [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultSystemOutputDevice], "output follows existing alert-output behavior")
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
