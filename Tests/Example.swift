import AVFoundation
import CoreGraphics
import Foundation
import ImageIO

/// A reproducible local demo generated from our own UI, synthetic stereo chimes
/// and an animated test camera. No screen, camera or microphone access.
enum Example {
    static let screenSize = CGSize(width: 1920, height: 1080)
    static let cameraSize = CGSize(width: 1280, height: 720)
    static let duration = 12
    static let points: [(Double, CGPoint)] = [
        (1.25, CGPoint(x: 214, y: 298)), (2.75, CGPoint(x: 440, y: 298)),
        (5.65, CGPoint(x: 214, y: 383)), (7.2, CGPoint(x: 440, y: 383)),
    ]
    static let panel = CGRect(x: 570, y: 150, width: 780, height: 780)
    static let factor = panel.width / 500

    static func screenPosition(_ p: CGPoint) -> CGPoint {
        CGPoint(x: panel.minX + p.x * factor, y: panel.minY + p.y * factor)
    }

    static func still(_ index: Int) throws -> CGImage {
        let url = URL(fileURLWithPath: "Tests/output/demo-frames/\(index).png")
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
            let image = CGImageSourceCreateImageAtIndex(src, 0, nil)
        else {
            throw FastTimeError("Run node Scripts/check.mjs --frames to prepare the example.")
        }
        let ctx = landscape()
        ctx.setShadow(offset: CGSize(width: 0, height: -24), blur: 45, color: color(0.13, 0.05, 0.2, 0.39))
        ctx.interpolationQuality = .high
        ctx.draw(image, in: panel)
        return ctx.makeImage()!
    }

    static func landscape() -> CGContext {
        let ctx = CGContext(
            data: nil, width: 1920, height: 1080, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        let sky = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [
                color(1, 0.76, 0.47), color(1, 0.6, 0.52), color(0.58, 0.48, 0.78), color(0.25, 0.3, 0.63),
            ] as CFArray, locations: [0, 0.36, 0.72, 1])!
        ctx.drawLinearGradient(
            sky, start: CGPoint(x: 300, y: 200), end: CGPoint(x: 0, y: 1080),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.setFillColor(color(1, 0.9, 0.65))
        ctx.fillEllipse(in: CGRect(x: 215, y: 488, width: 222, height: 222))
        for layer in 0..<7 {
            let a = Double(layer)
            var y = 650.0 - a * 80.0
            ctx.beginPath()
            ctx.move(to: CGPoint(x: 0, y: 0))
            for i in stride(from: 0, through: 1920, by: 2) {
                let x = Double(i)
                y =
                    560.0 - a * 77.0 + 93 * cos(x / 220 + a * 0.72) + 45 * sin(x / 135 + 0.5 * a) - 28
                    * sin(x / 74 + a)
                y += x < 520 ? (x / 520 - 1) * 220 : max(0, (x - 1300) / 620) * 225
                ctx.addLine(to: CGPoint(x: x, y: y))
            }
            ctx.addLine(to: CGPoint(x: 1920, y: 0))
            ctx.closePath()
            ctx.setFillColor(color(0.67 - a * 0.092, 0.39 - a * 0.044, 0.6 - a * 0.05))
            ctx.fillPath()
        }
        for i in 0..<65 {
            let x = (i * 127 + 57) % 1920
            let y = 767 + (i * 83 + Int(sin(Double(i)) * 68)) % 300
            let s = (i % 5 == 0) ? 3.5 : 1.8
            ctx.setFillColor(color(1, 1, 1, 0.55))
            ctx.fillEllipse(in: CGRect(x: Double(x), y: Double(y), width: s, height: s))
        }
        return ctx
    }

    static func cursor(_ t: Double) -> CGPoint {
        var previous = CGPoint(x: 1510, y: 665)
        for (time, position) in points + [(8.95, CGPoint(x: 902, y: 220))] {
            let target = screenPosition(position)
            if t < time {
                let v = max(0, min(1, (t - time + 0.86) / 0.74))
                let u = v * v * (3 - 2 * v)
                return CGPoint(
                    x: previous.x + (target.x - previous.x) * u,
                    y: previous.y + (target.y - previous.y) * u - 42 * sin(u * .pi))
            }
            previous = target
        }
        return previous
    }

    static func screen(_ image: CGImage, _ t: Double) throws -> CVPixelBuffer {
        try buildFrame(screenSize) { ctx in
            ctx.draw(image, in: CGRect(origin: .zero, size: screenSize))
            let mouse = cursor(t)
            ctx.translateBy(x: mouse.x, y: 1080 - mouse.y)
            let elapsed = points.map { abs(t - $0.0) }.min() ?? 1
            let size = 1.25 - 0.25 * max(0, 1 - elapsed * 8)
            arrow(ctx, size: size)
        }
    }

    static func arrow(_ ctx: CGContext, size: Double) {
        ctx.scaleBy(x: size, y: -size)
        ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 3, color: color(0, 0, 0, 0.4))
        ctx.setFillColor(color(0.06, 0.06, 0.08))
        ctx.setStrokeColor(color(1, 1, 1))
        ctx.setLineWidth(1.8)
        ctx.setLineJoin(.round)
        ctx.move(to: .zero)
        for (x, y) in [(2, 25), (8, 19), (12, 28), (17, 26), (13, 17), (22, 17)] {
            ctx.addLine(to: CGPoint(x: x, y: y))
        }
        ctx.closePath()
        ctx.drawPath(using: .fillStroke)
    }

    static func camera(_ t: Double) throws -> CVPixelBuffer {
        try buildFrame(cameraSize) { ctx in
            let rect = CGRect(origin: .zero, size: cameraSize)
            let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [
                    color(0.4, 0.24, 0.8), color(0.68, 0.53, 1), color(0.96, 0.65, 0.86),
                ] as CFArray, locations: nil)!
            ctx.drawLinearGradient(
                gradient, start: CGPoint(x: 400, y: 0), end: CGPoint(x: 870, y: 720),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            ctx.translateBy(x: rect.midX, y: rect.midY + 16 * sin(t * 3))
            ctx.rotate(by: 0.08 * sin(t * 2.2))
            func plate(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double, _ fill: CGColor) {
                ctx.setFillColor(fill)
                ctx.addPath(
                    CGPath(
                        roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r,
                        transform: nil))
                ctx.fillPath()
            }
            let white = color(1, 0.97, 0.89)
            let navy = color(0.09, 0.09, 0.25)
            let mint = color(0.56, 1, 0.89)
            let orange = color(1, 0.48, 0.17)
            plate(-162, -463, 324, 293, 95, white)
            plate(-97, -214, 194, 100, 30, navy)
            plate(-11, 136, 22, 116, 10, navy)
            plate(-36, 211, 72, 72, 36, orange)
            plate(-288, -83, 576, 174, 42, orange)
            plate(-242, -179, 484, 357, 125, white)
            plate(-205, -127, 410, 258, 95, navy)
            let blink = max(13, 100 * (1 - pow(max(0, sin(t * 3.9)), 60)))
            for x in [-94.0, 94.0] {
                plate(x - 24 + 20 * sin(t * 1.7), 24 - blink / 2, 49, blink, 24, mint)
            }
            ctx.setLineCap(.round)
            ctx.setStrokeColor(mint)
            ctx.setLineWidth(13)
            ctx.move(to: CGPoint(x: -28, y: -46))
            ctx.addQuadCurve(to: CGPoint(x: 28, y: -46), control: CGPoint(x: 0, y: -87))
            ctx.strokePath()
        }
    }

    static func chime(_ dt: Double, hz: Double) -> Float {
        guard dt >= 0 && dt < 0.7 else { return 0 }
        let phase = 2 * Double.pi * dt * hz
        let envelope = min(1, dt * 400) * exp(-dt * 10) * min(1, (0.7 - dt) * 100)
        return Float(0.105 * envelope * (sin(phase) + 0.25 * sin(phase * 2.004)))
    }

    // Alternate click sounds so the two sliders can be auditioned separately.
    static let hits = points.map { $0.0 } + [9.2, 10.1, 11]
    static let pitches = [523.25, 587.33, 659.25, 783.99, 880, 987.77, 1046.5]
    static func sound(_ t: Double, lane: Lane) -> Float {
        for (index, hit) in hits.enumerated() where (index.isMultiple(of: 2)) == (lane == .system) {
            if t >= hit && t < hit + 0.7 { return chime(t - hit, hz: pitches[index]) }
        }
        return 0
    }

    /// Compare effect costs with identical footage and export settings. Rotate
    /// the run order so every case takes a turn being first, second and third.
    static func benchmark() async throws {
        let fm = FileManager.default
        let dir = URL(fileURLWithPath: "Tests/output/Benchmark-\(UUID().uuidString)", isDirectory: true)
        let files = TakeFiles(movie: dir.appendingPathComponent("Screen.mp4"))
        try files.prepareExtras()
        let source = URL(fileURLWithPath: "Assets/Example", isDirectory: true)
        for (name, url) in [("Screen.mp4", files.movie), ("Webcam.mp4", files.camera), ("Edits.json", files.edits)]
        {
            try fm.copyItem(at: source.appendingPathComponent(name), to: url)
        }
        // Hold the audio configuration constant for the visual effects benchmark.
        if var edits = try EditRecipe.load(from: files) {
            edits.audio = nil
            try edits.save(to: files)
        }
        let project = try await MovieProject.open(files.movie)
        try expect(
            project.size == screenSize && project.initial.fps == 60 && project.webcamID != nil
                && project.initial.points.count == 4,
            "Benchmark needs the full editable demo")
        let cases = ["plain", "zoom", "zoom-and-webcam"]
        var seconds = [[Double]](repeating: [], count: cases.count)
        for run in 0..<3 {
            for offset in 0..<cases.count {
                let index = (run + offset) % cases.count
                var edits = project.initial
                edits.zoomEnabled = index >= 1
                edits.cameraEnabled = index == 2
                let out = dir.appendingPathComponent("\(cases[index])-\(run+1).mp4")
                let start = hostTime()
                let session = try project.exporter(for: edits)
                try await session.export(to: out, as: .mp4)
                let wallTime = hostTime() - start
                let asset = AVURLAsset(url: out)
                let tracks = try await asset.loadTracks(withMediaType: .video)
                guard let video = tracks.first else { throw FastTimeError("Missing rendered picture") }
                let (size, rate) = try await video.load(.naturalSize, .nominalFrameRate)
                let length = try await asset.load(.duration)
                let audio = try await asset.loadTracks(withMediaType: .audio)
                try expect(
                    near(length.seconds, Double(duration), tolerance: 1.0 / 60) && tracks.count == 1
                        && audio.count == 1
                        && size == screenSize && abs(rate - 60) < 0.2,
                    "Benchmark output must stay 1080p60 with sound")
                seconds[index].append(wallTime)
                print("Run \(run+1) \(cases[index]): \(String(format:"%.3f",wallTime))s")
                // Only discard the intermediate created here. Keep the final outputs for inspection.
                if run != 2 { try fm.removeItem(at: out) }
            }
        }
        for (index, name) in cases.enumerated() {
            let median = seconds[index].sorted()[1]
            print("\(name) median wall time: \(String(format:"%.3f",median))s for \(duration)s of video")
        }
        print(dir.path)
    }

    static func render() async throws {
        let dir = URL(fileURLWithPath: "Tests/output/Example", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let files = TakeFiles(movie: dir.appendingPathComponent("FastTime Demo.mp4"))
        let images = try (0...7).map(still)
        var options = CaptureOptions()
        options.keepSeparateAudio = true
        let writer = try TakeWriter(
            files: files, size: screenSize, options: options,
            inputs: Inputs(system: true, mic: true, camera: true, clickZoom: true), offline: true)
        var i = 0
        let start = hostTime()
        for n in 0..<(duration * 300) {
            try autoreleasepool {
                let t = Double(n) / 300
                if i < points.count && t >= points[i].0 {
                    let position = screenPosition(points[i].1)
                    writer.click(CGPoint(x: position.x / 1920, y: position.y / 1080), host: t)
                    i += 1
                }
                let frame = t >= 11 ? 7 : t >= 10.1 ? 6 : t >= 9.2 ? 5 : i
                if n % 5 == 0 { try writer.image(screen(images[frame], t), host: t) }
                if n % 10 == 0 { try writer.camera(camera(t), host: t) }
                if n % 3 == 0 {
                    for lane in Lane.allCases {
                        try writer.audio(tone(lane, packet: n / 3, demo: true), lane: lane, host: t)
                    }
                }
                if n % 15 == 0 { _ = try writer.tick(host: t) }
            }
        }
        let result = try await writer.finish(host: Double(duration))
        try expect(result.warnings.isEmpty, "Example capture: \(result.warnings)")
        print("Synthetic frame drawing + capture took \(hostTime()-start)s")
        let project = try await MovieProject.open(files.movie)
        try expect(project.audioTracks.count == 2 && project.warning == nil, "Editable demo audio")
        let session = try project.exporter(for: project.initial)
        let output = dir.appendingPathComponent("Demo.mp4")
        let exportStart = hostTime()
        try await session.export(to: output, as: .mp4)
        print(
            String(
                format: "Exported %ds at 1080p60 with 720p30 camera in %.3fs", duration, hostTime() - exportStart))
        print(output.path)
        let rendered = AVURLAsset(url: output)
        let actual = try await rendered.load(.duration)
        let streams = try await rendered.loadTracks(withMediaType: .video)
        try expect(
            near(actual.seconds, Double(duration), tolerance: 1.0 / 60) && streams.count == 1,
            "Demo output length and tracks")
    }
}
