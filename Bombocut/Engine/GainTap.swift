import AVFoundation
import MediaToolbox
// Mac Catalyst: UnsafeMutableAudioBufferListPointer lives in CoreAudio there (iPhone gets it through AVFoundation)
#if canImport(CoreAudio)
import CoreAudio
#endif

/// Makes one audio track louder than the audio mix can (its volume stops at 1, 0 dB). Sits on the track's mix
/// parameters, before the mix's own volume and fades, so it works the same in the preview, the export and
/// everything else that reads the composition. Samples past full scale are cut off (clipping): turned up far
/// enough, the sound distorts, on purpose.
enum GainTap {
    private final class Box {
        let gain: Float
        var float = true
        var bits: UInt32 = 32
        init(_ gain: Float) { self.gain = gain }
    }

    /// A tap that multiplies the sound by `gain` (nil when the gain needs none or the tap can't be made).
    static func make(gain: Double) -> MTAudioProcessingTap? {
        guard gain > 1.0001, gain.isFinite else { return nil }
        let box = Unmanaged.passRetained(Box(Float(gain)))
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: box.toOpaque(),
            init: { _, clientInfo, storage in storage.pointee = clientInfo },
            finalize: { tap in
                Unmanaged<Box>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
            },
            prepare: { tap, _, format in
                let b = Unmanaged<Box>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                b.float = format.pointee.mFormatFlags & kAudioFormatFlagIsFloat != 0
                b.bits = format.pointee.mBitsPerChannel
            },
            unprepare: nil,
            process: { tap, frames, _, buffers, framesOut, flagsOut in
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, nil, framesOut) == noErr
                else { return }
                let b = Unmanaged<Box>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                for buf in UnsafeMutableAudioBufferListPointer(buffers) {
                    guard let data = buf.mData else { continue }
                    if b.float && b.bits == 32 {
                        let n = Int(buf.mDataByteSize) / MemoryLayout<Float>.size
                        let s = data.assumingMemoryBound(to: Float.self)
                        for i in 0..<n { s[i] = Swift.min(1, Swift.max(-1, s[i] * b.gain)) }
                    } else if !b.float && b.bits == 16 {
                        let n = Int(buf.mDataByteSize) / MemoryLayout<Int16>.size
                        let s = data.assumingMemoryBound(to: Int16.self)
                        for i in 0..<n {
                            s[i] = Int16(Swift.min(32767, Swift.max(-32768, (Float(s[i]) * b.gain).rounded())))
                        }
                    }
                }
            })
        var tap: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks,
                                                kMTAudioProcessingTapCreationFlag_PreEffects, &tap)
        guard status == noErr, let tap else {
            box.release()
            return nil
        }
        return tap
    }

    /// Splits a gain into what the audio mix plays (at most 1) and what the tap adds on top (at least 1).
    static func split(_ gain: Double) -> (mix: Float, boost: Double) {
        (Float(Swift.min(gain, 1)), Swift.max(gain, 1))
    }
}
