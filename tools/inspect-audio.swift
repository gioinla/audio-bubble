import Foundation
import CoreAudio

func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
}
func scalar(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32 {
    var a = address(selector), value: UInt32 = 0
    var size = UInt32(MemoryLayout<UInt32>.size)
    _ = AudioObjectGetPropertyData(id, &a, 0, nil, &size, &value)
    return value
}
func list(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
          scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
    var a = address(selector), size: UInt32 = 0
    a.mScope = scope
    guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
    var values = [AudioObjectID](repeating: 0, count: Int(size) / 4)
    guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &values) == noErr else { return [] }
    return values
}
func name(_ id: AudioObjectID) -> String {
    var a = address(kAudioObjectPropertyName)
    var value: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &value) == noErr,
          let result = value?.takeRetainedValue() else { return "" }
    return result as String
}
let system = AudioObjectID(kAudioObjectSystemObject)
for (label, selector) in [("input", kAudioHardwarePropertyDefaultInputDevice),
                          ("output", kAudioHardwarePropertyDefaultOutputDevice),
                          ("alerts", kAudioHardwarePropertyDefaultSystemOutputDevice)] {
    let id = scalar(system, selector)
    print("default \(label): \(id) \(name(id))")
}
if #available(macOS 14.2, *) {
    let pids = CommandLine.arguments.dropFirst().compactMap(UInt32.init)
    var found = Set<UInt32>()
    for process in list(system, kAudioHardwarePropertyProcessObjectList) {
        let pid = scalar(process, kAudioProcessPropertyPID)
        guard pids.contains(pid) else { continue }
        found.insert(pid)
        print("pid=\(pid) inputActive=\(scalar(process, kAudioProcessPropertyIsRunningInput)) outputActive=\(scalar(process, kAudioProcessPropertyIsRunningOutput)) devices=\(list(process, kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeInput).map(name))")
    }
    for pid in pids where !found.contains(pid) { print("pid=\(pid) no Core Audio process object (no active input stream)") }
}
