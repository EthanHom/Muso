import Foundation
import AVFoundation
import MediaToolbox
import CoreMedia
import CoreAudioTypes
import CoreMotion
import Darwin
import os

/// Real-time lock-free audio DSP processor for MTAudioProcessingTap (10-band EQ, loudness leveling, boost, spatial stage & head tracking).
final class AudioEffectsEngine: @unchecked Sendable {
    nonisolated static let shared = AudioEffectsEngine()

    private let lock = OSAllocatedUnfairLock(initialState: AudioDSPParameters())
    nonisolated(unsafe) private let motionManager = CMHeadphoneMotionManager()
    private let motionQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "muso.headtracking"
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    nonisolated init() {}

    nonisolated var isHeadTrackingSupported: Bool {
        motionManager.isDeviceMotionAvailable
    }

    nonisolated func updateParameters(_ params: AudioDSPParameters) {
        lock.withLock { state in
            let currentYaw = state.headYawRadians
            let currentLoudness = params.trackLoudnessDB ?? state.trackLoudnessDB
            var next = params
            next.headYawRadians = currentYaw
            next.trackLoudnessDB = currentLoudness
            state = next
        }
    }

    nonisolated func updateTrackLoudness(_ loudnessDB: Double?) {
        lock.withLock { state in
            state.trackLoudnessDB = loudnessDB
        }
    }

    nonisolated func setHeadTrackingActive(_ enabled: Bool) {
        guard enabled && motionManager.isDeviceMotionAvailable else {
            motionManager.stopDeviceMotionUpdates()
            lock.withLock { $0.headYawRadians = 0 }
            return
        }
        guard !motionManager.isDeviceMotionActive else { return }
        motionManager.startDeviceMotionUpdates(to: motionQueue) { [weak self] motion, _ in
            guard let self, let yaw = motion?.attitude.yaw, yaw.isFinite else { return }
            self.lock.withLock { state in
                state.headYawRadians = max(-1.2, min(1.2, yaw))
            }
        }
    }

    nonisolated func currentParameters() -> AudioDSPParameters {
        lock.withLock { $0 }
    }

    nonisolated func makeAudioMix(for track: AVAssetTrack) -> AVAudioMix? {
        let context = TapContext(engine: self)
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passUnretained(context).toOpaque(),
            init: { _, clientInfo, tapStorageOut in
                guard let clientInfo else { return }
                let ctx = Unmanaged<TapContext>.fromOpaque(clientInfo).takeUnretainedValue()
                tapStorageOut.pointee = Unmanaged.passRetained(ctx).toOpaque()
            },
            finalize: { tap in
                let storage = MTAudioProcessingTapGetStorage(tap)
                Unmanaged<TapContext>.fromOpaque(storage).release()
            },
            prepare: { tap, _, processingFormat in
                let storage = MTAudioProcessingTapGetStorage(tap)
                let ctx = Unmanaged<TapContext>.fromOpaque(storage).takeUnretainedValue()
                ctx.prepare(sampleRate: processingFormat.pointee.mSampleRate, channels: Int(processingFormat.pointee.mChannelsPerFrame))
            },
            unprepare: { tap in
                let storage = MTAudioProcessingTapGetStorage(tap)
                let ctx = Unmanaged<TapContext>.fromOpaque(storage).takeUnretainedValue()
                ctx.resetFilters()
            },
            process: { tap, numberFrames, _, bufferListInOut, numberFramesOut, flagsOut in
                var timeRange = CMTimeRange.zero
                let status = MTAudioProcessingTapGetSourceAudio(
                    tap,
                    numberFrames,
                    bufferListInOut,
                    flagsOut,
                    &timeRange,
                    numberFramesOut
                )
                guard status == noErr else { return }
                let storage = MTAudioProcessingTapGetStorage(tap)
                let ctx = Unmanaged<TapContext>.fromOpaque(storage).takeUnretainedValue()
                ctx.process(bufferList: bufferListInOut, frameCount: Int(numberFramesOut.pointee))
            }
        )

        var tap: MTAudioProcessingTap?
        let status = withExtendedLifetime(context) {
            MTAudioProcessingTapCreate(
                kCFAllocatorDefault,
                &callbacks,
                kMTAudioProcessingTapCreationFlag_PostEffects,
                &tap
            )
        }
        guard status == noErr, let createdTap = tap else {
            return nil
        }

        let params = AVMutableAudioMixInputParameters(track: track)
        params.audioTapProcessor = createdTap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        return mix
    }
}

private final class TapContext: @unchecked Sendable {
    private struct Biquad: Sendable {
        var b0: Float = 1, b1: Float = 0, b2: Float = 0
        var a1: Float = 0, a2: Float = 0
        var z1: Float = 0, z2: Float = 0

        nonisolated init() {}

        nonisolated mutating func configurePeaking(freq: Double, sampleRate: Double, q: Double, gainDB: Double) {
            guard sampleRate > 0, freq < sampleRate * 0.48, abs(gainDB) > 0.05 else {
                b0 = 1; b1 = 0; b2 = 0; a1 = 0; a2 = 0
                return
            }
            let a = pow(10.0, gainDB / 40.0)
            let w0 = 2.0 * Double.pi * freq / sampleRate
            let cosW0 = cos(w0)
            let alpha = sin(w0) / (2.0 * q)
            let a0 = 1.0 + alpha / a
            b0 = Float((1.0 + alpha * a) / a0)
            b1 = Float((-2.0 * cosW0) / a0)
            b2 = Float((1.0 - alpha * a) / a0)
            a1 = Float((-2.0 * cosW0) / a0)
            a2 = Float((1.0 - alpha / a) / a0)
        }

        nonisolated mutating func reset() {
            z1 = 0; z2 = 0
        }

        @inline(__always)
        nonisolated mutating func apply(_ x: Float) -> Float {
            let y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            return y
        }
    }

    private let engine: AudioEffectsEngine
    nonisolated(unsafe) private var sampleRate: Double = 44100
    nonisolated(unsafe) private var channelCount: Int = 2
    nonisolated(unsafe) private var filters: [[Biquad]] = []
    nonisolated(unsafe) private var lastGains: [Double] = []
    nonisolated(unsafe) private var lastEQEnabled = false

    nonisolated init(engine: AudioEffectsEngine) {
        self.engine = engine
    }

    nonisolated func prepare(sampleRate: Double, channels: Int) {
        self.sampleRate = sampleRate > 0 ? sampleRate : 44100
        self.channelCount = max(1, min(channels, 8))
        self.filters = Array(repeating: Array(repeating: Biquad(), count: 10), count: self.channelCount)
        self.lastGains = []
    }

    nonisolated func resetFilters() {
        for c in filters.indices {
            for b in filters[c].indices {
                filters[c][b].reset()
            }
        }
    }

    nonisolated func process(bufferList: UnsafeMutablePointer<AudioBufferList>, frameCount: Int) {
        guard frameCount > 0 else { return }
        let params = engine.currentParameters()
        guard params.isProcessingActive else { return }

        if params.eqEnabled != lastEQEnabled || params.bandGainsDB != lastGains {
            updateFilters(enabled: params.eqEnabled, gains: params.bandGainsDB)
        }

        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        let gain = Float(params.linearGainMultiplier)
        let applySoftClip = gain > 1.01

        // Apply 10-band EQ & loudness/boost gain per channel (non-interleaved float32 standard on iOS).
        for (channelIdx, buffer) in buffers.enumerated() {
            guard let rawPtr = buffer.mData, channelIdx < filters.count else { continue }
            let samples = rawPtr.assumingMemoryBound(to: Float.self)
            let count = min(frameCount, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)

            if params.eqEnabled {
                for i in 0..<count {
                    var s = samples[i]
                    for b in 0..<10 {
                        s = filters[channelIdx][b].apply(s)
                    }
                    s *= gain
                    samples[i] = applySoftClip ? tanhf(s) : max(-1.0, min(1.0, s))
                }
            } else if abs(gain - 1.0) > 0.005 {
                for i in 0..<count {
                    let s = samples[i] * gain
                    samples[i] = applySoftClip ? tanhf(s) : max(-1.0, min(1.0, s))
                }
            }
        }

        // Spatial virtual soundstage width + head-tracking yaw panner for stereo buffers.
        if params.spatialAudioEnabled && buffers.count >= 2,
           let leftRaw = buffers[0].mData, let rightRaw = buffers[1].mData {
            let left = leftRaw.assumingMemoryBound(to: Float.self)
            let right = rightRaw.assumingMemoryBound(to: Float.self)
            let count = min(
                frameCount,
                min(Int(buffers[0].mDataByteSize), Int(buffers[1].mDataByteSize)) / MemoryLayout<Float>.size
            )
            // Stage width 15° -> narrow/intimate crossfeed, 90° -> wide stereo image
            let widthNorm = Float((params.spatialStageWidthDegrees - 15.0) / 75.0)
            let widthGain: Float = 0.75 + widthNorm * 0.65
            let crossfeed: Float = 0.16 * (1.0 - widthNorm * 0.5)
            // Head yaw subtly shifts balance opposite head rotation to anchor the virtual stage
            let yawBias = Float(max(-0.35, min(0.35, -params.headYawRadians * 0.35)))
            let leftPan = max(0.65, min(1.25, 1.0 - yawBias))
            let rightPan = max(0.65, min(1.25, 1.0 + yawBias))

            for i in 0..<count {
                let l = left[i]
                let r = right[i]
                let mid = (l + r) * 0.5
                let side = (l - r) * 0.5 * widthGain
                let outL = ((mid + side) * (1.0 - crossfeed) + r * crossfeed) * leftPan
                let outR = ((mid - side) * (1.0 - crossfeed) + l * crossfeed) * rightPan
                left[i] = max(-1.0, min(1.0, outL))
                right[i] = max(-1.0, min(1.0, outR))
            }
        }
    }

    nonisolated private func updateFilters(enabled: Bool, gains: [Double]) {
        lastEQEnabled = enabled
        lastGains = gains
        let freqs = EqualizerPreset.bandFrequenciesHz
        for c in filters.indices {
            for b in 0..<min(10, gains.count) {
                filters[c][b].configurePeaking(
                    freq: freqs[b],
                    sampleRate: sampleRate,
                    q: 1.41,
                    gainDB: enabled ? gains[b] : 0
                )
            }
        }
    }
}
