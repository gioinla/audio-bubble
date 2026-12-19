import Foundation
import AudioToolbox

// An input-only API boundary: there is deliberately no output queue or system-default setter.
protocol InputQueueBackend {
    func create(_ format: inout AudioStreamBasicDescription, context: UnsafeMutableRawPointer,
                callback: AudioQueueInputCallback, queue: inout AudioQueueRef?) -> OSStatus
    func selectInput(_ queue: AudioQueueRef, uid: CFString) -> OSStatus
    func prepare(_ queue: AudioQueueRef, bytes: UInt32) -> OSStatus
    func start(_ queue: AudioQueueRef) -> OSStatus
    func enqueue(_ queue: AudioQueueRef, buffer: AudioQueueBufferRef) -> OSStatus
    func running(_ queue: AudioQueueRef) -> Bool
    func stop(_ queue: AudioQueueRef)
    func dispose(_ queue: AudioQueueRef)
}

struct SystemInputQueueBackend: InputQueueBackend {
    func create(_ format: inout AudioStreamBasicDescription, context: UnsafeMutableRawPointer,
                callback: AudioQueueInputCallback, queue: inout AudioQueueRef?) -> OSStatus {
        AudioQueueNewInput(&format, callback, context, nil, nil, 0, &queue)
    }
    func selectInput(_ queue: AudioQueueRef, uid: CFString) -> OSStatus {
        var reference = Unmanaged.passUnretained(uid)
        return AudioQueueSetProperty(queue, kAudioQueueProperty_CurrentDevice, &reference,
                                     UInt32(MemoryLayout<Unmanaged<CFString>>.size))
    }
    func prepare(_ queue: AudioQueueRef, bytes: UInt32) -> OSStatus {
        for _ in 0..<3 {
            var buffer: AudioQueueBufferRef?
            let result = AudioQueueAllocateBuffer(queue, bytes, &buffer)
            guard result == noErr, let buffer else { return result == noErr ? -50 : result }
            let enqueueResult = AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
            guard enqueueResult == noErr else { return enqueueResult }
        }
        return noErr
    }
    func start(_ queue: AudioQueueRef) -> OSStatus { AudioQueueStart(queue, nil) }
    func enqueue(_ queue: AudioQueueRef, buffer: AudioQueueBufferRef) -> OSStatus {
        AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
    }
    func running(_ queue: AudioQueueRef) -> Bool {
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioQueueGetProperty(queue, kAudioQueueProperty_IsRunning, &value, &size) == noErr && value != 0
    }
    func stop(_ queue: AudioQueueRef) { AudioQueueStop(queue, true) }
    func dispose(_ queue: AudioQueueRef) { AudioQueueDispose(queue, true) }
}

private final class InputQueueContext {
    let samples: MeterSamples
    let token: Int
    let bytesPerFrame: Int
    let backend: InputQueueBackend
    private let lock = NSLock()
    private var active = true
    private var failed = false

    init(samples: MeterSamples, token: Int, bytesPerFrame: Int, backend: InputQueueBackend) {
        self.samples = samples; self.token = token
        self.bytesPerFrame = bytesPerFrame; self.backend = backend
    }
    func deactivate() { lock.lock(); active = false; lock.unlock() }
    var hasFailed: Bool { lock.lock(); defer { lock.unlock() }; return failed }
    func receive(_ queue: AudioQueueRef, buffer: AudioQueueBufferRef) {
        lock.lock(); let accepting = active; lock.unlock()
        guard accepting else { return }
        let bytes = Int(buffer.pointee.mAudioDataByteSize)
        if bytes >= bytesPerFrame, bytes <= Int(buffer.pointee.mAudioDataBytesCapacity) {
            let count = (bytes / bytesPerFrame) * bytesPerFrame / MemoryLayout<Float>.size
            let data = buffer.pointee.mAudioData.assumingMemoryBound(to: Float.self)
            let peak = MeterDSP.peakInterleaved(data, count: count)
            samples.accept(token: token, peak: peak, at: ProcessInfo.processInfo.systemUptime)
        }
        // The queue stays alive until synchronous disposal finishes any in-flight callback.
        if backend.enqueue(queue, buffer: buffer) != noErr {
            lock.lock(); failed = true; lock.unlock()
        }
    }
}

private let inputQueueCallback: AudioQueueInputCallback = { context, queue, buffer, _, _, _ in
    guard let context else { return }
    Unmanaged<InputQueueContext>.fromOpaque(context).takeUnretainedValue().receive(queue, buffer: buffer)
}

final class InputQueueCapture {
    struct Failure: Error, CustomStringConvertible {
        let operation: String
        let status: OSStatus
        var description: String { "\(operation) (\(status))" }
    }
    private let backend: InputQueueBackend
    private var queue: AudioQueueRef?
    private var context: InputQueueContext?
    init(backend: InputQueueBackend = SystemInputQueueBackend()) { self.backend = backend }
    deinit { stop() }
    var isRunning: Bool { queue.map { backend.running($0) && context?.hasFailed == false } ?? false }

    func start(uid: String, sampleRate: Double, channels: UInt32, samples: MeterSamples, token: Int) throws {
        guard queue == nil else { return } // Idempotent: never opens a second stream.
        guard !uid.isEmpty, sampleRate.isFinite, sampleRate > 0, channels > 0, channels <= 256 else {
            throw Failure(operation: "Input format unavailable", status: -50)
        }
        let bytesPerFrame = channels * UInt32(MemoryLayout<Float>.size)
        var format = AudioStreamBasicDescription(mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagsNativeFloatPacked, mBytesPerPacket: bytesPerFrame,
            mFramesPerPacket: 1, mBytesPerFrame: bytesPerFrame, mChannelsPerFrame: channels,
            mBitsPerChannel: 32, mReserved: 0)
        let context = InputQueueContext(samples: samples, token: token, bytesPerFrame: Int(bytesPerFrame), backend: backend)
        self.context = context
        do {
            try check(backend.create(&format, context: Unmanaged.passUnretained(context).toOpaque(),
                                     callback: inputQueueCallback, queue: &queue), "Create input")
            guard let queue else { throw Failure(operation: "Create input", status: -50) }
            try check(backend.selectInput(queue, uid: uid as CFString), "Select input")
            try check(backend.prepare(queue, bytes: bytesPerFrame * 1024), "Prepare input")
            try check(backend.start(queue), "Start input")
        } catch {
            stop()
            throw error
        }
    }
    func stop() {
        context?.deactivate()
        if let queue { backend.stop(queue); backend.dispose(queue) }
        queue = nil
        context = nil
    }
    private func check(_ status: OSStatus, _ operation: String) throws {
        guard status == noErr else { throw Failure(operation: operation, status: status) }
    }
}
