import AVFoundation
import AudioToolbox
import CoreMedia

enum Lane: String, CaseIterable { case system, mic }

/// ScreenCaptureKit sends stereo float system sound. Microphones use the
/// device's native rate, channel count and layout, even if the stream is 48 kHz.
final class PCMDecoder {
    private var source: AVAudioFormat?
    private var converter: AVAudioConverter?
    private let target = AVAudioFormat(standardFormatWithSampleRate: Double(audioRate), channels: 2)!

    func decode(_ buffer: CMSampleBuffer) throws -> AVAudioPCMBuffer? {
        guard let desc = buffer.formatDescription, buffer.numSamples > 0 else { return nil }
        let format = AVAudioFormat(cmAudioFormatDescription: desc)
        let count = AVAudioFrameCount(buffer.numSamples)
        guard format.sampleRate > 0, format.channelCount > 0,
            let raw = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)
        else {
            throw FastTimeError("The audio device returned an unsupported sample format.")
        }
        raw.frameLength = count
        let copy = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            buffer, at: 0, frameCount: Int32(count), into: raw.mutableAudioBufferList)
        guard copy == noErr else { throw FastTimeError("Couldn’t read audio samples (\(copy)).") }
        if format == target { return raw }
        if source != format {
            source = format
            converter = AVAudioConverter(from: format, to: target)
            converter?.primeMethod = .none
            if format.channelCount == 1 { converter?.channelMap = [0, 0] }
        }
        let capacity = AVAudioFrameCount(ceil(Double(count) * target.sampleRate / format.sampleRate)) + 256
        guard let converter, let pcm = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else {
            throw FastTimeError("Can’t convert the selected input to stereo audio.")
        }
        var provided = false
        var error: NSError?
        let result = converter.convert(to: pcm, error: &error) { _, status in
            if provided {
                status.pointee = .noDataNow
                return nil
            }
            provided = true
            status.pointee = .haveData
            return raw
        }
        if result == .error { throw error ?? FastTimeError("Audio conversion failed.") as Error }
        return pcm.frameLength > 0 ? pcm : nil
    }
}

struct AudioLevel {
    var system: Float = 0
    var mic: Float = 0
    var wave: [Float] = [0, 0]

    var dictionary: [String: Any] { ["system": system, "mic": mic, "wave": wave] }
}

/// Render both inputs into one timestamped stereo AAC track. A bounded lookahead
/// absorbs independent callback timing, and unfilled frames naturally give silence.
final class AudioMixer {
    static let delay = 0.25
    static let capacity = audioRate * 4
    private var samples = [Float](repeating: 0, count: capacity * 2)
    private var nextFrame: [Lane: Int] = [:]
    private var peaks: [Lane: Float] = [:]
    private var level = AudioLevel()
    private(set) var cursor = 0
    private(set) var received = Set<Lane>()
    private let description: CMAudioFormatDescription

    init() throws {
        var format = AudioStreamBasicDescription(
            mSampleRate: Double(audioRate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagsNativeFloatPacked, mBytesPerPacket: 8,
            mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2,
            mBitsPerChannel: 32, mReserved: 0)
        var desc: CMAudioFormatDescription?
        let result = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault, asbd: &format,
            layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil,
            extensions: nil, formatDescriptionOut: &desc)
        guard result == noErr, let desc else { throw FastTimeError("Can’t prepare stereo audio.") }
        description = desc
    }

    func push(_ pcm: AVAudioPCMBuffer, lane: Lane, at time: Double, muted: Bool) throws {
        guard let channels = pcm.floatChannelData, pcm.frameLength > 0, time.isFinite else { return }
        received.insert(lane)
        var start = Int((time * Double(audioRate)).rounded())
        // Fractional rate conversions can round differently for adjacent buffers.
        if let next = nextFrame[lane], abs(next - start) <= 32 { start = next }
        let count = Int(pcm.frameLength)
        nextFrame[lane] = start + count
        guard !muted, start + count > cursor else { return }
        guard start + count <= cursor + Self.capacity else {
            throw FastTimeError("Audio encoding fell too far behind. Try a lower frame rate or resolution.")
        }
        var peak = peaks[lane] ?? 0
        let left = channels[0]
        let right = channels[1]
        for i in max(0, cursor - start)..<count {
            let pos = ((start + i) % Self.capacity) * 2
            let l = left[i].isFinite ? left[i] : 0
            let r = right[i].isFinite ? right[i] : 0
            peak = max(peak, abs(l), abs(r))
            samples[pos] += l
            samples[pos + 1] += r
        }
        peaks[lane] = peak
    }

    private func limited(_ value: Float) -> Float {
        let a = abs(value)
        if a < 0.85 { return value }
        // A smooth knee only affects loud overlapping peaks.
        let v = 0.85 + 0.15 * tanhf((a - 0.85) / 0.15)
        return value < 0 ? -v : v
    }

    func nextBuffer(endingAt frame: Int) throws -> CMSampleBuffer? {
        let count = min(1024, frame - cursor)
        guard count > 0 else { return nil }
        let size = count * 2 * MemoryLayout<Float>.stride
        var block: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil, blockLength: size, blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
            offsetToData: 0, dataLength: size, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        guard status == noErr, let block else { throw FastTimeError("Couldn’t allocate audio memory.") }
        var bytes: UnsafeMutablePointer<Int8>?
        status = CMBlockBufferGetDataPointer(
            block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: nil, dataPointerOut: &bytes)
        guard status == noErr, let bytes else { throw FastTimeError("Couldn’t map audio memory.") }
        let data = UnsafeMutableRawPointer(bytes).assumingMemoryBound(to: Float.self)
        for i in 0..<count {
            let pos = ((cursor + i) % Self.capacity) * 2
            data[i * 2] = limited(samples[pos])
            data[i * 2 + 1] = limited(samples[pos + 1])
            samples[pos] = 0
            samples[pos + 1] = 0
        }
        // Keep a short waveform for the audio scope. No sample history goes to disk.
        if count >= 384 {
            level.wave = (0..<192).map { i in
                let pos = i * 4
                return min(1, max(-1, (data[pos] + data[pos + 1]) * 1.65))
            }
        }
        var buffer: CMSampleBuffer?
        status = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault,
            dataBuffer: block, formatDescription: description, sampleCount: count,
            presentationTimeStamp: CMTime(value: CMTimeValue(cursor), timescale: CMTimeScale(audioRate)),
            packetDescriptions: nil, sampleBufferOut: &buffer)
        guard status == noErr, let buffer else { throw FastTimeError("Couldn’t encode an audio packet.") }
        cursor += count
        return buffer
    }

    func meter() -> AudioLevel {
        func scaled(_ peak: Float) -> Float { min(1, max(0, 1 + log10f(max(peak, 0.00001)) / 2.8)) }
        level.system = max(level.system * 0.72, scaled(peaks[.system] ?? 0))
        level.mic = max(level.mic * 0.72, scaled(peaks[.mic] ?? 0))
        peaks = [:]
        let result = level
        level.wave = [0, 0]
        return result
    }
}
