import Foundation
import CoreAudio

// MARK: - Core Audio helpers

struct AudioDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let name: String
    let hasInput: Bool
    let hasOutput: Bool
    var uid: String = ""
}

enum CA {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func addr(_ sel: AudioObjectPropertySelector,
                     _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                     _ el: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: el)
    }

    static func allDevices() -> [AudioDevice] {
        var a = addr(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            var hiddenAddress = addr(kAudioDevicePropertyIsHidden)
            var hidden: UInt32 = 0
            var hiddenSize = UInt32(MemoryLayout<UInt32>.size)
            _ = AudioObjectGetPropertyData(id, &hiddenAddress, 0, nil, &hiddenSize, &hidden)
            guard hidden == 0 else { return nil }
            let n = name(id)
            let i = channels(id, kAudioDevicePropertyScopeInput) > 0
            let o = channels(id, kAudioDevicePropertyScopeOutput) > 0
            // Hide private aggregate/tap devices with no name.
            guard !n.isEmpty, !n.hasPrefix("CADefaultDeviceAggregate"), i || o else { return nil }
            return AudioDevice(id: id, name: n, hasInput: i, hasOutput: o, uid: uid(id))
        }.sorted { $0.id < $1.id }
    }

    static func name(_ id: AudioDeviceID) -> String { stringProperty(id, kAudioObjectPropertyName) }
    static func uid(_ id: AudioDeviceID) -> String { stringProperty(id, kAudioDevicePropertyDeviceUID) }
    private static func stringProperty(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String {
        var a = addr(selector)
        var cf: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &cf) == noErr, let s = cf?.takeRetainedValue() else { return "" }
        return s as String
    }

    static func channels(_ id: AudioDeviceID, _ scope: AudioObjectPropertyScope) -> Int {
        var a = addr(kAudioDevicePropertyStreamConfiguration, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    static func defaultDevice(input: Bool) -> AudioDeviceID {
        var a = addr(input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(system, &a, 0, nil, &size, &id)
        return id
    }

    // Optional adapters let tests exercise actual control logic without touching hardware.
    static func setDefault(_ id: AudioDeviceID, input: Bool,
                           expectedUID: String? = nil,
                           devices: [AudioDevice]? = nil,
                           write: ((AudioObjectPropertySelector, AudioDeviceID) -> OSStatus)? = nil) -> String? {
        guard let target = (devices ?? allDevices()).first(where: {
            $0.id == id && (input ? $0.hasInput : $0.hasOutput)
        }) else { return "Device unavailable. Choose another device." }
        // A menu may outlive a device. Never reinterpret a reused Core Audio ID as a new choice.
        if let expectedUID, expectedUID.isEmpty || target.uid != expectedUID {
            return "Device changed. Open the list and choose again."
        }
        let set: (AudioObjectPropertySelector, AudioDeviceID) -> OSStatus = write ?? { selector, value in
            var a = addr(selector)
            var v = value
            return AudioObjectSetPropertyData(system, &a, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &v)
        }
        let result = set(input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice, id)
        guard result == noErr else { return "Device could not be selected (\(result))." }
        if !input && set(kAudioHardwarePropertyDefaultSystemOutputDevice, id) != noErr {
            return "Output changed; alert output could not change."
        }
        return nil
    }

    /// Volume 0...1, or nil if the device has no software volume.
    static func volume(_ id: AudioDeviceID, input: Bool) -> Float? {
        let scope = input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput
        let count = channels(id, scope)
        let elements: [UInt32] = [kAudioObjectPropertyElementMain] + (count > 0 ? Array(1...UInt32(count)) : [])
        var values: [Float] = []
        for el in elements {
            var a = addr(kAudioDevicePropertyVolumeScalar, scope, el)
            if AudioObjectHasProperty(id, &a) {
                var v = Float32(0)
                var size = UInt32(MemoryLayout<Float32>.size)
                if AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr, v.isFinite {
                    let value = max(0, min(1, v))
                    if el == kAudioObjectPropertyElementMain { return value }
                    values.append(value)
                }
            }
        }
        return values.isEmpty ? nil : values.reduce(0, +) / Float(values.count)
    }

    static func writableVolumeElements(_ id: AudioDeviceID, input: Bool) -> [UInt32] {
        let scope = input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput
        func writable(_ el: UInt32) -> Bool {
            var a = addr(kAudioDevicePropertyVolumeScalar, scope, el)
            var settable: DarwinBoolean = false
            return AudioObjectHasProperty(id, &a) &&
                AudioObjectIsPropertySettable(id, &a, &settable) == noErr && settable.boolValue
        }
        if writable(kAudioObjectPropertyElementMain) { return [kAudioObjectPropertyElementMain] }
        let count = channels(id, scope)
        guard count > 0 else { return [] }
        return (1...UInt32(count)).filter(writable)
    }

    @discardableResult static func setVolume(_ id: AudioDeviceID, input: Bool, _ value: Float,
                          elements: [UInt32]? = nil,
                          write: ((UInt32, Float32) -> OSStatus)? = nil) -> Bool {
        guard value.isFinite else { return false }
        let available = elements ?? writableVolumeElements(id, input: input)
        guard !available.isEmpty else { return false }
        let set: (UInt32, Float32) -> OSStatus = write ?? { el, value in
            var a = addr(kAudioDevicePropertyVolumeScalar,
                         input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput, el)
            var v = value
            return AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &v)
        }
        // Attempt all supported channels, reporting partial failures instead of pretending success.
        let results = available.map { set($0, max(0, min(1, value))) }
        return results.allSatisfy { $0 == noErr }
    }

    static func isMuted(_ id: AudioDeviceID, input: Bool) -> Bool {
        var a = addr(kAudioDevicePropertyMute, input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput)
        guard AudioObjectHasProperty(id, &a) else { return false }
        var m = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(id, &a, 0, nil, &size, &m)
        return m != 0
    }

    static func sampleRate(_ id: AudioDeviceID) -> Double {
        var a = addr(kAudioDevicePropertyNominalSampleRate)
        var r = Float64(0)
        var size = UInt32(MemoryLayout<Float64>.size)
        AudioObjectGetPropertyData(id, &a, 0, nil, &size, &r)
        return r.isFinite && r > 0 ? r : 0
    }
}

