import AVFoundation

/// Optional stereo files use the mixer's own sample cursor, including its
/// silence gaps, pauses, live volume moves and mutes. No pre-mute audio is kept.
final class SeparateAudio {
    final class Track {
        var samples = [Float](repeating: 0, count: AudioMixer.capacity * 2)
        let file: AVAudioFile
        private let buffer: AVAudioPCMBuffer

        init(url: URL) throws {
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: audioRate,
                AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 160_000,
            ]
            guard !FileManager.default.fileExists(atPath: url.path),
                let format = AVAudioFormat(standardFormatWithSampleRate: Double(audioRate), channels: 2),
                let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024)
            else { throw FastTimeError("Unable to prepare separate audio.") }
            self.buffer = buffer
            file = try AVAudioFile(
                forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        }

        func drain(start: Int, count: Int) throws {
            buffer.frameLength = AVAudioFrameCount(count)
            guard let channels = buffer.floatChannelData else {
                throw FastTimeError("Unable to access the separate audio buffers.")
            }
            for i in 0..<count {
                let pos = ((start + i) % AudioMixer.capacity) * 2
                channels[0][i] = samples[pos]
                channels[1][i] = samples[pos + 1]
                samples[pos] = 0
                samples[pos + 1] = 0
            }
            try file.write(from: buffer)
        }
    }

    private var tracks: [Lane: Track] = [:]
    private(set) var error: String?

    init(files: TakeFiles) throws {
        do {
            for lane in Lane.allCases { tracks[lane] = try Track(url: files.audio(lane)) }
        } catch {
            cancel()
            throw error
        }
    }

    subscript(_ lane: Lane) -> Track? { tracks[lane] }

    func drain(start: Int, count: Int) {
        do {
            for track in tracks.values { try track.drain(start: start, count: count) }
        } catch {
            // A side file failing must never sacrifice the main recording.
            self.error = "Separate audio could not be saved. " + error.localizedDescription
            cancel()
        }
    }

    func finish() {
        for track in tracks.values { track.file.close() }
        tracks.removeAll()
    }

    func cancel() {
        let partials = tracks.values.map { $0.file.url }
        finish()
        for url in partials { try? FileManager.default.removeItem(at: url) }
    }
}
