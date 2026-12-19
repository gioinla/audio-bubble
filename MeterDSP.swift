import AVFoundation

enum MeterDSP {
    static func peakInterleaved(_ data: UnsafePointer<Float>, count: Int) -> Float {
        guard count > 0 else { return 0 }
        var peak: Float = 0
        for i in 0..<count {
            let value = abs(data[i])
            if value.isFinite { peak = max(peak, value) }
        }
        return peak
    }

    static func peak(_ buffer: AVAudioPCMBuffer) -> Float {
        // The tap requests Float32. Use buffer lists to support both channel layouts.
        guard buffer.format.commonFormat == .pcmFormatFloat32 else { return 0 }
        let frames = Int(buffer.frameLength)
        var peak: Float = 0
        for audio in UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList) {
            guard let raw = audio.mData else { continue }
            let data = raw.assumingMemoryBound(to: Float.self)
            let count = min(Int(audio.mDataByteSize) / MemoryLayout<Float>.size,
                            frames * Int(audio.mNumberChannels))
            for i in 0..<count {
                let value = abs(data[i])
                if value.isFinite { peak = max(peak, value) }
            }
        }
        return peak
    }
}
