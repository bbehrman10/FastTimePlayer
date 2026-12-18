import AVFoundation
import CoreMedia

/// The screen and webcam are separate encodes with the same zero-based timeline.
/// Pixel buffer timestamps are supplied explicitly, including the last static frame.
final class MovieSink {
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let pixels: AVAssetWriterInputPixelBufferAdaptor
    private let audio: AVAssetWriterInput?
    private let fps: Double
    private let offline: Bool
    private var lastFrame: CVPixelBuffer?
    private var lastPTS = -1.0
    private(set) var droppedFrames = 0

    init(
        url: URL, size: CGSize, options: CaptureOptions, withAudio: Bool,
        camera: Bool = false, offline: Bool = false
    ) throws {
        let frameRate = camera ? 30 : options.fps
        self.fps = Double(frameRate)
        self.offline = offline
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.movieTimeScale = 60_000
        let hevc = !camera && options.codec == "HEVC"
        let codec: AVVideoCodecType = hevc ? .hevc : .h264
        let bitrate = min(120_000_000, max(1_500_000, Int(size.width * size.height * fps * (hevc ? 0.09 : 0.14))))
        let videoSettings: [String: Any] = [
            AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
            AVVideoCodecKey: codec,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate, AVVideoExpectedSourceFrameRateKey: frameRate,
                AVVideoAllowFrameReorderingKey: false, AVVideoMaxKeyFrameIntervalDurationKey: 2.0,
            ],
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ]
        guard writer.canApply(outputSettings: videoSettings, forMediaType: .video) else {
            throw FastTimeError("Choose a lower resolution or switch the video codec in Settings.")
        }
        video = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        video.expectsMediaDataInRealTime = true
        video.mediaTimeScale = 60_000
        pixels = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: nil)
        guard writer.canAdd(video) else { throw FastTimeError("Can’t add a video track.") }
        writer.add(video)
        if withAudio {
            let input = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: audioRate,
                    AVEncoderBitRateKey: 192_000, AVNumberOfChannelsKey: 2,
                ])
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else { throw FastTimeError("Can’t add a stereo AAC track.") }
            writer.add(input)
            audio = input
        } else {
            audio = nil
        }
        guard writer.startWriting() else { throw writer.error ?? FastTimeError("The MP4 writer couldn’t start.") }
        writer.startSession(atSourceTime: .zero)
    }

    private func check() throws {
        guard writer.status == .writing else {
            throw writer.error ?? FastTimeError("Recording was interrupted. Check that there is enough disk space.")
        }
    }

    private func ready(_ input: AVAssetWriterInput, wait: Bool) throws -> Bool {
        if input.isReadyForMoreMediaData { return true }
        try check()
        if !wait { return false }
        let deadline = hostTime() + 6
        while !input.isReadyForMoreMediaData {
            try check()
            if hostTime() > deadline {
                throw FastTimeError("The encoder stalled. Try a lower resolution or frame rate.")
            }
            Thread.sleep(forTimeInterval: 0.002)
        }
        return true
    }

    func append(_ frame: CVPixelBuffer, at time: Double, final: Bool = false) throws {
        let pts = lastPTS < 0 ? 0 : time
        guard pts > lastPTS + 0.0001 else { return }
        guard try ready(video, wait: offline || lastPTS < 0 || final) else {
            droppedFrames += 1
            return
        }
        guard pixels.append(frame, withPresentationTime: videoTime(pts)) else {
            throw writer.error ?? FastTimeError("A frame could not be encoded.")
        }
        lastPTS = pts
        lastFrame = frame
    }

    // On static desktops ScreenCaptureKit may send no new images for minutes.
    func extend(at time: Double, final: Bool = false) throws {
        guard let lastFrame, time - lastPTS >= (final ? 1.5 / fps : 0.75) else { return }
        try append(lastFrame, at: max(0, time - 1 / fps), final: final)
    }

    func drain(_ mixer: AudioMixer?, until seconds: Double, final: Bool = false) throws {
        guard let mixer, let audio else { return }
        let frame = Int((seconds * Double(audioRate)).rounded(.down))
        while mixer.cursor < frame && (final || mixer.cursor + 1024 <= frame) {
            guard try ready(audio, wait: final) else { return }
            guard let chunk = try mixer.nextBuffer(endingAt: frame), audio.append(chunk) else {
                throw writer.error ?? FastTimeError("AAC encoding failed.")
            }
        }
    }

    func end(duration: Double, mixer: AudioMixer?) throws {
        try check()
        try extend(at: duration, final: true)
        video.markAsFinished()
        try drain(mixer, until: duration, final: true)
        audio?.markAsFinished()
        writer.endSession(atSourceTime: videoTime(duration))
        lastFrame = nil
    }

    func finish() async throws {
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw writer.error ?? FastTimeError("Couldn’t finish the MP4 file.")
        }
    }

    func cancel() {
        if writer.status == .writing { writer.cancelWriting() }
    }
}

struct CaptureResult {
    let files: TakeFiles
    let duration: Double
    let warnings: [String]
}

/// Access only on the stream's serial queue. Synchronous methods cannot race a
/// pause, a source switch, or finalization. All callbacks stop before finish().
final class TakeWriter {
    let files: TakeFiles
    private let screen: MovieSink
    private let options: CaptureOptions
    private let mixer: AudioMixer?
    private let inputs: Inputs
    private let offline: Bool
    private var webcam: MovieSink?
    private var cameraError: String?
    private let decoders: [Lane: PCMDecoder] = [.mic: PCMDecoder(), .system: PCMDecoder()]
    private var muted = Set<Lane>()
    private(set) var clock = Timeline()
    private(set) var clicks: [ZoomPoint] = []

    init(files: TakeFiles, size: CGSize, options: CaptureOptions, inputs: Inputs, offline: Bool = false) throws {
        self.files = files
        self.options = options
        self.inputs = inputs
        self.offline = offline
        let separate = options.keepSeparateAudio && inputs.mic && inputs.system
        if inputs.camera || inputs.clickZoom || separate { try files.prepareExtras() }
        mixer =
            inputs.hasAudio
            ? try AudioMixer(
                systemVolume: options.systemVolume, micVolume: options.micVolume,
                separateFiles: separate ? files : nil) : nil
        do {
            screen = try MovieSink(
                url: files.movie, size: size, options: options, withAudio: inputs.hasAudio, offline: offline)
        } catch {
            mixer?.separate?.cancel()
            throw error
        }
    }

    func image(_ frame: CVPixelBuffer, host: Double) throws {
        clock.begin(at: host)
        guard let time = clock.stamp(host) else { return }
        try screen.append(frame, at: time)
    }

    func camera(_ frame: CVPixelBuffer, host: Double) {
        guard inputs.camera, let time = clock.stamp(host), cameraError == nil else { return }
        do {
            if webcam == nil {
                let size = CGSize(width: CVPixelBufferGetWidth(frame), height: CVPixelBufferGetHeight(frame))
                webcam = try MovieSink(
                    url: files.camera, size: size, options: options, withAudio: false, camera: true,
                    offline: offline)
            }
            try webcam?.append(frame, at: time)
        } catch {
            cameraError = "Webcam: " + error.localizedDescription
        }
    }

    func audio(_ buffer: CMSampleBuffer, lane: Lane, host: Double) throws {
        guard let mixer, let time = clock.stamp(host),
            let pcm = try decoders[lane]?.decode(buffer)
        else { return }
        try mixer.push(pcm, lane: lane, at: time, muted: muted.contains(lane))
    }

    func setMuted(_ value: Bool, for lane: Lane) {
        if value { muted.insert(lane) } else { muted.remove(lane) }
    }

    func setVolume(_ percent: Int, for lane: Lane) {
        mixer?.setVolume(percent, for: lane)
    }

    func click(_ position: CGPoint, host: Double) {
        guard inputs.clickZoom, let time = clock.stamp(host) else { return }
        let point = ZoomPoint(time: time, x: position.x, y: position.y)
        if point.valid { clicks.append(point) }
    }

    func pause(host: Double) { clock.pause(at: host) }
    func resume(host: Double) { clock.resume(at: host) }

    func tick(host: Double) throws -> AudioLevel {
        guard let time = clock.stamp(host) else { return AudioLevel() }
        try screen.extend(at: time)
        try screen.drain(mixer, until: time - AudioMixer.delay)
        return mixer?.meter() ?? AudioLevel()
    }

    func finish(host: Double) async throws -> CaptureResult {
        guard clock.start != nil else {
            cancel()
            throw FastTimeError("No screen frames arrived. Make sure the source is visible and try again.")
        }
        let duration = max(clock.elapsed(at: host), 1 / Double(options.fps))
        var warnings: [String] = []
        do {
            try screen.end(duration: duration, mixer: mixer)
            try await screen.finish()
        } catch {
            cancel()
            throw error
        }
        let separate = mixer?.separate
        separate?.finish()
        if let error = separate?.error { warnings.append(error) }
        let canRemix = separate != nil && separate?.error == nil
        if let webcam {
            do {
                try webcam.end(duration: duration, mixer: nil)
                try await webcam.finish()
            } catch {
                webcam.cancel()
                cameraError = "Webcam: " + error.localizedDescription
            }
        } else if inputs.camera {
            warnings.append("No webcam frames arrived. Check the selected camera.")
        }
        if let cameraError { warnings.append(cameraError) }
        if inputs.mic && mixer?.received.contains(.mic) != true {
            warnings.append("No microphone samples arrived.")
        }
        if inputs.system && mixer?.received.contains(.system) != true {
            warnings.append("No system audio samples arrived.")
        }
        if screen.droppedFrames > max(3, Int(duration * Double(options.fps) * 0.02)) {
            warnings.append(
                "The encoder dropped \(screen.droppedFrames) frames. Try a lower resolution or frame rate.")
        }
        if inputs.camera || inputs.clickZoom || canRemix {
            var edits = EditRecipe()
            if canRemix { edits.audio = RecordedLevels() }
            edits.points = clicks
            edits.fps = options.fps
            edits.cameraEnabled = webcam != nil && cameraError == nil
            edits.validate(duration: duration)
            do { try edits.save(to: files) } catch {
                warnings.append("Couldn’t save edits: " + error.localizedDescription)
            }
        }
        return CaptureResult(files: files, duration: duration, warnings: warnings)
    }

    func cancel() {
        screen.cancel()
        webcam?.cancel()
        mixer?.separate?.cancel()
    }
}
