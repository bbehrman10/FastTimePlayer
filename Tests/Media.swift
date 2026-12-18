import AVFoundation
import CoreGraphics
import Foundation

func expect(_ result: @autoclosure () -> Bool, _ message: String) throws {
    if !result() { throw FastTimeError("FAILED: " + message) }
}

func near(_ a: Double, _ b: Double, tolerance: Double = 0.00001) -> Bool {
    abs(a - b) <= tolerance
}

func buildFrame(_ size: CGSize, paint: (CGContext) -> Void) throws -> CVPixelBuffer {
    let width = Int(size.width)
    let height = Int(size.height)
    var image: CVPixelBuffer?
    let properties: [String: Any] = [
        kCVPixelBufferIOSurfacePropertiesKey as String: [:],
        kCVPixelBufferCGImageCompatibilityKey as String: true,
        kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
    ]
    let code = CVPixelBufferCreate(
        nil, width, height, kCVPixelFormatType_32BGRA, properties as CFDictionary, &image)
    guard code == kCVReturnSuccess, let image else { throw FastTimeError("Test image allocation failed") }
    CVPixelBufferLockBaseAddress(image, [])
    defer { CVPixelBufferUnlockBaseAddress(image, []) }
    let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
    guard
        let ctx = CGContext(
            data: CVPixelBufferGetBaseAddress(image), width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(image), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info)
    else {
        throw FastTimeError("Test context failed")
    }
    paint(ctx)
    return image
}

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: r, green: g, blue: b, alpha: a)
}

func pattern(_ size: CGSize, time: Double, camera: Bool) throws -> CVPixelBuffer {
    try buildFrame(size) { ctx in
        let width = size.width
        let height = size.height
        ctx.setFillColor(camera ? color(0.95, 0.42, 0.05) : color(0.04, 0.19, 0.39))
        ctx.fill(CGRect(origin: .zero, size: size))
        ctx.setFillColor(camera ? color(0.06, 0.12, 0.31) : color(0.15, 0.37, 0.61))
        for i in 1...19 {
            ctx.fill(CGRect(x: width * Double(i) / 20, y: 0, width: 1, height: height))
            ctx.fill(CGRect(x: 0, y: height * Double(i) / 20, width: width, height: 1))
        }
        ctx.setFillColor(color(0.2, 0.9, 0.75))
        ctx.fillEllipse(in: CGRect(x: width * 0.21, y: height * 0.62, width: width * 0.08, height: height * 0.16))
        ctx.setFillColor(color(0.99, 0.99, 1))
        ctx.fillEllipse(
            in: CGRect(
                x: width * (0.35 + 0.15 * sin(time * 3)), y: height * 0.34, width: width * 0.05,
                height: height * 0.1))
    }
}

// Construct ScreenCaptureKit-like packets with independent formats and rates.
func tone(_ lane: Lane, packet: Int, demo: Bool = false) throws -> CMSampleBuffer {
    let mono = lane == .mic && !demo
    let rate = mono ? 44_100 : 48_000
    let channels = mono ? 1 : 2
    let count = rate / 100
    let format = AVAudioFormat(
        commonFormat: mono ? .pcmFormatInt16 : .pcmFormatFloat32,
        sampleRate: Double(rate), channels: AVAudioChannelCount(channels), interleaved: mono)!
    let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
    pcm.frameLength = AVAudioFrameCount(count)
    for i in 0..<count {
        let t = 2 * Double.pi * Double(packet * count + i) / Double(rate)
        if let floats = pcm.floatChannelData {
            floats[0][i] = demo ? Example.sound(t / (2 * .pi), lane: lane) : Float(sin(440 * t) * 0.22)
            floats[1][i] = demo ? floats[0][i] : Float(sin(660 * t) * 0.19)
        } else {
            pcm.int16ChannelData![0][i] = Int16(sin(880 * t) * 8600)
        }
    }
    var sample: CMSampleBuffer?
    var timing = CMSampleTimingInfo(
        duration: CMTime(value: 1, timescale: CMTimeScale(rate)),
        presentationTimeStamp: CMTime(value: CMTimeValue(packet), timescale: 100), decodeTimeStamp: .invalid)
    var status = CMSampleBufferCreate(
        allocator: kCFAllocatorDefault, dataBuffer: nil, dataReady: false,
        makeDataReadyCallback: nil, refcon: nil, formatDescription: format.formatDescription,
        sampleCount: count, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
        sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample)
    guard status == noErr, let sample else { throw FastTimeError("Audio sample allocation failed") }
    status = CMSampleBufferSetDataBufferFromAudioBufferList(
        sample, blockBufferAllocator: kCFAllocatorDefault,
        blockBufferMemoryAllocator: kCFAllocatorDefault, flags: 0, bufferList: pcm.audioBufferList)
    try expect(status == noErr, "Audio buffer installation \(status)")
    CMSampleBufferSetDataReady(sample)
    return sample
}

func exerciseRecording(at directory: URL) async throws -> TakeFiles {
    let files = try TakeFiles.next(in: directory)
    var options = CaptureOptions()
    options.fps = 30
    options.systemVolume = 30
    options.keepSeparateAudio = true
    let inputs = Inputs(system: true, mic: true, camera: true, clickZoom: true)
    let size = CGSize(width: 1280, height: 720)
    let writer = try TakeWriter(files: files, size: size, options: options, inputs: inputs, offline: true)
    for i in 0..<500 {
        try autoreleasepool {
            let now = 1000 + Double(i) / 100
            if i == 70 { writer.setVolume(100, for: .system) }
            if i == 95 { writer.setVolume(50, for: .mic) }
            if i == 110 { writer.pause(host: now) }
            if i == 155 { writer.setVolume(80, for: .system) }
            if i == 210 { writer.resume(host: now) }
            if i == 270 { writer.setMuted(true, for: .mic) }
            if i == 330 { writer.setMuted(false, for: .mic) }
            if i == 398 { writer.setVolume(0, for: .system) }
            if i == 430 {
                writer.setVolume(100, for: .system)
                writer.setVolume(0, for: .mic)
            }
            if i == 80 || i == 150 || i == 350 {
                writer.click(CGPoint(x: i < 100 ? 0.25 : 0.93, y: 0.3), host: now)
            }
            // The display stops changing before the end to exercise static screens.
            if i % 4 == 0 && i < 380 {
                try writer.image(pattern(size, time: now, camera: false), host: now)
            }
            if i % 5 == 0 {
                try writer.camera(pattern(CGSize(width: 640, height: 360), time: now, camera: true), host: now)
            }
            for lane in Lane.allCases { try writer.audio(tone(lane, packet: i), lane: lane, host: now) }
            if i % 6 == 0 { _ = try writer.tick(host: now) }
        }
    }
    let result = try await writer.finish(host: 1005)
    try expect(near(result.duration, 4), "Pause removed from duration")
    try expect(result.warnings.isEmpty, "Unexpected recording warning: \(result.warnings)")
    let edits = try EditRecipe.load(from: files)
    try expect(edits?.audio == RecordedLevels(), "Offer audio editing only when both tracks were saved")
    try expect(edits?.points.count == 2, "Excluded paused click")
    try expect(near(edits?.points.last?.time ?? -1, 2.5), "Mapped click timestamps")
    return files
}

func verifyTones(_ file: URL, offset: Double = 0, systemScale: Double = 1, micScale: Double = 1) async throws {
    let asset = AVURLAsset(url: file)
    guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
        throw FastTimeError("Missing audio")
    }
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(
        track: track,
        outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsNonInterleaved: false, AVSampleRateKey: audioRate, AVNumberOfChannelsKey: 2,
        ])
    reader.add(output)
    try expect(reader.startReading(), "Decode AAC")
    var samples = [Float]()
    while let packet = output.copyNextSampleBuffer() {
        if let data = packet.dataBuffer {
            let length = CMBlockBufferGetDataLength(data)
            var floats = [Float](repeating: 0, count: length / 4)
            let status = floats.withUnsafeMutableBytes { bytes in
                CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: length, destination: bytes.baseAddress!)
            }
            try expect(status == noErr, "Read audio samples")
            samples.append(contentsOf: floats)
        }
    }
    try expect(reader.status == .completed, reader.error?.localizedDescription ?? "Decode completed")
    func amplitude(_ hz: Double, channel: Int, time: Double) -> Double {
        let start = Int((time - offset) * Double(audioRate))
        guard (start + 4800) * 2 < samples.count && start >= 0 else { return -1 }
        var re = 0.0
        var im = 0.0
        for i in 0..<4800 {
            let v = Double(samples[(start + i) * 2 + channel])
            let angle = Double(i) * 2 * .pi * hz / Double(audioRate)
            re += v * cos(angle)
            im += v * sin(angle)
        }
        return hypot(re, im) / 2400
    }
    // Measure each frequency independently after AAC decoding, including
    // changes made while paused, unmuting at 50%, and both zero endpoints.
    let levels = [
        (0.45, 0.3, 1.0), (0.76, 1, 1), (1.35, 0.8, 0.5), (1.88, 0.8, 0), (2.65, 0.8, 0.5),
        (3.12, 0, 0.5), (3.45, 1, 0),
    ]
    for (time, recordedSystem, recordedMic) in levels {
        let system = recordedSystem * systemScale
        let mic = recordedMic * micScale
        let l = amplitude(440, channel: 0, time: time)
        let r = amplitude(660, channel: 1, time: time)
        let m1 = amplitude(880, channel: 0, time: time)
        let m2 = amplitude(880, channel: 1, time: time)
        print(String(format: "%.2fs L %.3f R %.3f mic %.3f/%.3f", time, l, r, m1, m2))
        try expect(
            near(l, 0.22 * system, tolerance: 0.012) && near(r, 0.19 * system, tolerance: 0.012),
            "System volume at \(time)")
        try expect(amplitude(440, channel: 1, time: time) < 0.04, "Stereo separation")
        try expect(
            near(m1, 0.263 * mic, tolerance: 0.012) && near(m2, 0.263 * mic, tolerance: 0.012),
            "Microphone volume at \(time)")
    }
}

func verifyMath() throws {
    let legacy = Data(
        #"""
        {"resolution":"1440p","fps":24,"codec":"HEVC","countdown":5,"showsCursor":false,"clicks":false,
        "micDevice":"mic-A","cameraDevice":"cam-A","openAfter":false}
        """#.utf8)
    var saved = try JSONDecoder().decode(CaptureOptions.self, from: legacy)
    try expect(
        saved.micVolume == 100 && saved.systemVolume == 100 && !saved.keepSeparateAudio,
        "Legacy mix stays at unity without extra audio files")
    try expect(
        !saved.includeFastTime && saved.fps == 24 && saved.resolution == "1440p" && saved.micDevice == "mic-A"
            && saved.cameraDevice == "cam-A" && !saved.openAfter, "Existing settings survive the upgrade")
    let display = CaptureTarget(mode: .display, id: 1, name: "Display", label: "Display")
    let area = CaptureTarget(mode: .area, id: 1, name: "Area", label: "Area")
    let own = CaptureTarget.fastTimeWindow(id: 2)
    let other = CaptureTarget(mode: .window, id: 3, appPID: 0, name: "Other", label: "Other")
    try expect(!display.includesFastTime(saved) && !area.includesFastTime(saved), "FastTime hidden by default")
    try expect(own.includesFastTime(saved) && !other.includesFastTime(saved), "Only explicit window is included")
    saved.includeFastTime = true
    saved.systemVolume = 30
    saved.micVolume = 85
    let restored = try JSONDecoder().decode(CaptureOptions.self, from: JSONEncoder().encode(saved))
    try expect(restored.systemVolume == 30 && restored.micVolume == 85, "Remember both volume controls")
    try expect(
        display.includesFastTime(restored) && area.includesFastTime(restored), "Remember opt-in on both modes")
    try expect(
        own.includesFastTime(restored) && !other.includesFastTime(restored), "Keep window selection isolated")
    var clock = Timeline()
    clock.begin(at: 12)
    clock.pause(at: 14)
    clock.resume(at: 17.5)
    try expect(clock.stamp(15) == nil, "Discard a delayed paused sample")
    try expect(near(clock.stamp(18) ?? -1, 2.5), "Pause compensation")
    var edits = EditRecipe()
    edits.points = [
        ZoomPoint(time: 1, x: 0, y: 0), ZoomPoint(time: 1.06, x: 0, y: 0), ZoomPoint(time: 2.5, x: 1, y: 1),
    ]
    let curve = ZoomCurve(edits)
    for tick in 0...600 {
        let frame = curve.framing(at: Double(tick) / 100)
        try expect(
            frame.x >= 0 && frame.y >= 0 && frame.x + 1 / frame.scale <= 1.00001
                && frame.y + 1 / frame.scale <= 1.00001, "Cover output")
    }
    try expect(near(curve.framing(at: 1.8).scale, edits.magnification), "Hold between points")
    try expect(near(curve.framing(at: 5).scale, 1), "Ease back out")
    try expect(near(curve.framing(at: 2.8).x, 1 - 1 / edits.magnification), "Focus at edge")
    var options = CaptureOptions()
    try expect(
        options.outputSize(for: CGSize(width: 1001, height: 801), scale: 1) == CGSize(width: 1000, height: 800),
        "Even size")
    options.resolution = "4K"
    try expect(
        options.outputSize(for: CGSize(width: 2160, height: 3840), scale: 2) == CGSize(width: 2160, height: 3840),
        "Portrait output")
    let square = options.outputSize(for: CGSize(width: 4000, height: 4000), scale: 2)
    try expect(square == CGSize(width: 2160, height: 2160), "Both resolution limits")
    let rect = CGRect(x: -1000, y: -200, width: 600, height: 400)
    let aspectFit = CGSize(width: 750, height: 750)
    let position = CapturePlan.normalized(CGPoint(x: -1000, y: -200), in: rect, output: aspectFit)
    try expect(position?.x == 0 && near(Double(position?.y ?? 0), 1.0 / 6.0), "Moving window with letterboxing")
    try expect(CapturePlan.normalized(.zero, in: rect, output: aspectFit) == nil, "Outside click rejected")
    for bounds in [CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: 32, y: 14, width: 720, height: 1280)] {
        for anchor in BubblePosition.allCases {
            edits.cameraPosition = anchor
            edits.customCenter = CGPoint(x: 2, y: -0.3)
            edits.cameraSize = 0.45
            let box = edits.bubble(in: bounds)
            try expect(bounds.contains(box) && box.width == box.height, "Webcam fit at every corner")
        }
    }
    var packetClock = PacketClock()
    let base = packetClock.host(3, arrived: 1200)
    let next = packetClock.host(3.01, arrived: 1200.04)
    try expect(near(next - base, 0.01), "Preserve native packet spacing")
    var quiet = edits
    quiet.zoomEnabled = false
    let flat = ZoomCurve(quiet)
    try expect(flat.framing(at: 1.3) == Framing() && flat.ring(at: 1.1) == nil, "Bypass all click effects")
    var longSeries = EditRecipe()
    longSeries.points = (0..<400).map { i in
        let t = 0.07 * Double(i)
        return ZoomPoint(time: t, x: abs(sin(t * 23)), y: abs(cos(t * 30)))
    }
    let dense = ZoomCurve(longSeries)
    try expect(near(dense.framing(at: 1.4).scale, longSeries.magnification), "Rapid clicking keeps zoom active")
    for i in 0..<2000 {
        let pose = dense.framing(at: Double(i) / 60)
        let location = pose.sourcePoint(x: 0.2, y: 0.89)
        let restored = pose.screenPoint(ZoomPoint(time: 0, x: location.x, y: location.y))
        try expect(near(restored.x, 0.2) && near(restored.y, 0.89), "Manual zoom coordinate conversion")
        try expect(
            pose.x >= 0 && pose.y >= 0 && pose.x + 1 / pose.scale <= 1.00001 && pose.y + 1 / pose.scale <= 1.00001,
            "Dense clicks stay in frame")
    }
}

func exerciseVariants(in folder: URL) async throws {
    let size = CGSize(width: 360, height: 640)
    let image = try pattern(size, time: 0, camera: false)
    let fixedDate = Date(timeIntervalSince1970: 70)
    var options = CaptureOptions()
    options.codec = "HEVC"
    options.fps = 24
    let file = try TakeFiles.next(in: folder, date: fixedDate)
    let take = try TakeWriter(
        files: file, size: size, options: options, inputs: Inputs(system: false), offline: true)
    try take.image(image, host: 100)
    for i in 1...80 { _ = try take.tick(host: 100 + Double(i)) }
    take.pause(host: 181)
    let result = try await take.finish(host: 188)
    let asset = AVURLAsset(url: result.files.movie)
    let duration = try await asset.load(.duration)
    let audio = try await asset.loadTracks(withMediaType: .audio)
    let video = try await asset.loadTracks(withMediaType: .video)
    let description = try await video.first!.load(.formatDescriptions)
    try expect(near(duration.seconds, 81, tolerance: 0.05) && audio.isEmpty, "Silent, static, stopped during pause")
    try expect(description.first?.mediaSubType.rawValue == kCMVideoCodecType_HEVC, "HEVC selected")
    let second = try TakeFiles.next(in: folder, date: fixedDate)
    try expect(second.movie != file.movie, "Never reuse filenames")
    options.codec = "H.264"
    options.keepSeparateAudio = true
    let micOnly = try TakeWriter(
        files: second, size: size, options: options, inputs: Inputs(system: false, mic: true), offline: true)
    try micOnly.image(image, host: 3)
    for i in 0..<125 {
        let now = 3.0 + Double(i) / 100
        try micOnly.audio(tone(.mic, packet: i), lane: .mic, host: now)
        if i % 5 == 0 { _ = try micOnly.tick(host: now) }
    }
    let micResult = try await micOnly.finish(host: 4.25)
    try expect(
        !FileManager.default.fileExists(atPath: second.assets.path), "One input never creates separate files")
    let micAsset = AVURLAsset(url: micResult.files.movie)
    let track = try await micAsset.loadTracks(withMediaType: .audio)
    try expect(track.count == 1 && micResult.warnings.isEmpty, "Mic only")
    let plain = try await MovieProject.open(second.movie)
    try expect(
        plain.composition(for: plain.initial) == nil && plain.webcamID == nil, "Bypass renderer for clean takes")
    try expect(plain.size == size, "Portrait frame orientation")
    let standard = try TakeFiles.next(in: folder, date: fixedDate)
    let regular = try TakeWriter(
        files: standard, size: size, options: CaptureOptions(),
        inputs: Inputs(system: true, mic: true), offline: true)
    try regular.image(image, host: 0)
    for i in 0..<60 {
        for lane in Lane.allCases {
            try regular.audio(tone(lane, packet: i), lane: lane, host: Double(i) / 100)
        }
    }
    let ordinary = try await regular.finish(host: 0.6)
    let standardTracks = try await AVURLAsset(url: standard.movie).loadTracks(withMediaType: .audio)
    try expect(
        ordinary.warnings.isEmpty && standardTracks.count == 1
            && !FileManager.default.fileExists(atPath: standard.assets.path),
        "Two inputs still save one stereo mix by default")
    let noFrame = try TakeWriter(
        files: try TakeFiles.next(in: folder), size: size, options: options, inputs: Inputs(system: false))
    do {
        _ = try await noFrame.finish(host: 100)
        throw FastTimeError("Expected to reject empty capture")
    } catch let error as FastTimeError where error.message.hasPrefix("No screen frames") {}
    print("Portrait, silent HEVC, static frame, mic-only and no-frame checks passed.")
}

func exportExample(_ files: TakeFiles) async throws {
    let project = try await MovieProject.open(files.movie)
    try expect(project.videoID != nil && project.webcamID != nil, "Load both video tracks")
    var recipe = project.initial
    try expect(project.audioTracks.count == 2 && project.warning == nil, "Load the separate stereo files")
    recipe.audio = RecordedLevels(system: 0.4, mic: 0.75)
    recipe.trimStart = 0.2
    recipe.trimEnd = 3.8
    let url = files.movie.deletingLastPathComponent().appendingPathComponent("Export.mp4")
    let session = try project.exporter(for: recipe)
    let start = hostTime()
    try await session.export(to: url, as: .mp4)
    print(String(format: "Exported 3.6s at 720p30 in %.3fs", hostTime() - start))
    try await verifyTones(url, offset: 0.2, systemScale: 0.4, micScale: 0.75)
    let result = AVURLAsset(url: url)
    let duration = try await result.load(.duration)
    try expect(near(duration.seconds, 3.6, tolerance: 0.04), "Trimmed duration")
    let videos = try await result.loadTracks(withMediaType: .video)
    let audio = try await result.loadTracks(withMediaType: .audio)
    try expect(videos.count == 1 && audio.count == 1, "One video and one mixed track in the exported file")
    let frame = AVAssetImageGenerator(asset: result)
    frame.requestedTimeToleranceAfter = .zero
    frame.requestedTimeToleranceBefore = .zero
    let (image, _) = try await frame.image(at: videoTime(0.8))
    try expect(image.width == 1280 && image.height == 720, "Output dimensions")
    let pixels = try buildFrame(project.size) { ctx in
        ctx.draw(image, in: CGRect(origin: .zero, size: project.size))
    }
    CVPixelBufferLockBaseAddress(pixels, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
    func sample(_ x: Int, _ y: Int) -> (blue: UInt8, green: UInt8, red: UInt8) {
        let ptr = CVPixelBufferGetBaseAddress(pixels)!.assumingMemoryBound(to: UInt8.self)
        let pos = y * CVPixelBufferGetBytesPerRow(pixels) + x * 4
        return (ptr[pos], ptr[pos + 1], ptr[pos + 2])
    }
    let bubble = sample(1136, 618)
    let corner = sample(1270, 710)
    let dot = sample(529, 355)
    print("Frame samples — camera \(bubble), outside \(corner), zoomed target \(dot)")
    try expect(bubble.red > 180 && bubble.blue < 90, "Camera overlay")
    try expect(corner.red < 100 && corner.blue > 45, "Circle mask")
    try expect(dot.green > 160 && dot.red < 130, "Zoom maps original target to expected screen point")
}

func verifyRemixOnly(_ files: TakeFiles) async throws {
    let dir = files.movie.deletingLastPathComponent()
    let copy = TakeFiles(movie: dir.appendingPathComponent("FastTime Sound.mp4"))
    let fm = FileManager.default
    try copy.prepareExtras()
    try fm.copyItem(at: files.movie, to: copy.movie)
    try fm.copyItem(at: files.audio(.system), to: copy.audio(.system))
    var edits = EditRecipe()
    edits.audio = RecordedLevels(system: 0, mic: 0.6)
    try edits.save(to: copy)
    let missing = try await MovieProject.open(copy.movie)
    try expect(
        missing.audioTracks.isEmpty && missing.warning != nil && !missing.allowsEditSaving,
        "A missing mic file falls back to the original mix without rewriting the settings")
    try fm.copyItem(at: files.audio(.mic), to: copy.audio(.mic))
    let project = try await MovieProject.open(copy.movie)
    try expect(
        project.initial.audio == edits.audio && project.composition(for: edits) == nil,
        "Reopen a saved remix without camera or zoom")
    let out = dir.appendingPathComponent("Remix.mp4")
    try await project.exporter(for: edits).export(to: out, as: .mp4)
    try await verifyTones(out, systemScale: 0, micScale: 0.6)
    let asset = AVURLAsset(url: out)
    let tracks = try await asset.loadTracks(withMediaType: .audio)
    try expect(tracks.count == 1, "No alternate audio in a shared copy")
    print("Audio-only changes to a video exported correctly.")
}

func verifyPlaybackFallbacks(_ files: TakeFiles) async throws {
    let dir = files.movie.deletingLastPathComponent()
    let audioURL = dir.appendingPathComponent("Source.m4a")
    let cutURL = dir.appendingPathComponent("Trimmed.m4a")
    let asset = AVURLAsset(url: files.movie)
    guard let makeAudio = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
        throw FastTimeError("Prepare audio-only fixture")
    }
    try await makeAudio.export(to: audioURL, as: .m4a)
    let audio = try await MovieProject.open(audioURL)
    try expect(audio.videoID == nil && !audio.allowsEditSaving, "External audio opens without creating sidecars")
    var recipe = audio.initial
    recipe.trimStart = 0.2
    recipe.trimEnd = 3.8
    let trim = try audio.exporter(for: recipe)
    try await trim.export(to: cutURL, as: .m4a)
    let result = try await AVURLAsset(url: cutURL).load(.duration)
    try expect(near(result.seconds, 3.6, tolerance: 0.05), "Audio-only trim duration")
    try await verifyTones(cutURL, offset: 0.2)

    let damaged = TakeFiles(movie: dir.appendingPathComponent("FastTime Damaged.mp4"))
    try damaged.prepareExtras()
    try FileManager.default.copyItem(at: files.movie, to: damaged.movie)
    try FileManager.default.copyItem(at: files.camera, to: damaged.camera)
    try Data("{".utf8).write(to: damaged.edits)
    let recovered = try await MovieProject.open(damaged.movie)
    try expect(
        recovered.videoID != nil && recovered.webcamID != nil && recovered.warning != nil
            && !recovered.allowsEditSaving && !recovered.initial.cameraEnabled,
        "An unreadable sidecar never blocks the original or silently includes camera footage")
    print("Audio-only import and trim, and damaged edit recovery passed.")
}

@main
struct MediaChecks {
    static func main() async {
        do {
            try verifyMath()
            if CommandLine.arguments.contains("--benchmark") {
                try await Example.benchmark()
                return
            }
            if CommandLine.arguments.contains("--example") {
                try await Example.render()
                return
            }
            if CommandLine.arguments.contains("--walkthrough") {
                try await Walkthrough.render()
                return
            }
            let dir = URL(fileURLWithPath: "Tests/output/\(UUID().uuidString)", isDirectory: true)
            let files = try await exerciseRecording(at: dir)
            print(files.movie.path)
            try await verifyTones(files.movie)
            try await verifyTones(files.audio(.system), micScale: 0)
            try await verifyTones(files.audio(.mic), systemScale: 0)
            try await exportExample(files)
            try await verifyRemixOnly(files)
            try await verifyPlaybackFallbacks(files)
            try await exerciseVariants(in: dir)
            print("Media tests passed.")
        } catch {
            print("Test failure: \(error)")
            exit(1)
        }
    }
}
