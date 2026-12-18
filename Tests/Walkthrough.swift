import AVFoundation
import CoreGraphics
import Foundation
import ImageIO

/// Six seconds of editing fit between the last recorder click and the three
/// skin changes. All player states and the edited ending come from FastTime.
enum Walkthrough {
    static let folder = URL(fileURLWithPath: "Tests/output/editor-frames", isDirectory: true)
    static let output = folder.appendingPathComponent("Walkthrough", isDirectory: true)
    static let mixStart = 1.60, sizeStart = 3.30, share = 5.05
    static let gainHandle = CGPoint(x: 1135.5, y: 163)
    static let sizeHandle = CGPoint(x: 1017.5, y: 333)
    static let exportButton = CGPoint(x: 1065, y: 63)

    static func ease(_ time: Double, _ start: Double, _ end: Double) -> Double {
        let t = min(1, max(0, (time - start) / (end - start)))
        return t * t * t * (10 + t * (6 * t - 15))
    }

    // Camera positions are measured in AppKit points, relative to the top left
    // of the 1160 x 748 player. The first and last fill the shot with its video.
    struct Shot {
        let x: Double, y: Double, width: Double
        func blend(to b: Shot, by p: Double) -> Shot {
            Shot(x: x + (b.x - x) * p, y: y + (b.y - y) * p, width: width + (b.width - width) * p)
        }
        func project(_ point: CGPoint) -> CGPoint {
            CGPoint(x: (point.x - x) * 1920 / width, y: 1080 - (point.y - y) * 1920 / width)
        }
    }
    static func shot(_ t: Double) -> Shot {
        let movie = Shot(x: 0, y: 97.5, width: 895)
        let wide = Shot(x: -140, y: -31, width: 1440)
        let mix = Shot(x: 673, y: -28, width: 530)
        let camera = Shot(x: 636, y: 224, width: 665)
        if t < 0.95 { return movie.blend(to: wide, by: ease(t, 0, 0.71)) }
        if t < 2.57 { return wide.blend(to: mix, by: ease(t, 0.95, 1.57)) }
        if t < 4.17 { return mix.blend(to: camera, by: ease(t, 2.57, 3.22)) }
        if t < 5.29 { return camera.blend(to: wide, by: ease(t, 4.17, 4.86)) }
        return wide.blend(to: movie, by: ease(t, 5.29, 6))
    }
    static func gain(_ t: Double) -> Double { ease(t, mixStart + 0.05, 2.36) }
    static func size(_ t: Double) -> Double { ease(t, sizeStart + 0.04, 3.98) }
    static func still(_ t: Double) -> String {
        if t < sizeStart { return "volume-\(100-2*Int((gain(t)*35).rounded()))" }
        return "size-\(26+Int((size(t)*13).rounded()))"
    }
    static func pointer(_ t: Double) -> CGPoint {
        func glide(_ from: CGPoint, _ to: CGPoint, _ p: Double, _ arc: Double) -> CGPoint {
            CGPoint(x: from.x + (to.x - from.x) * p + arc * sin(.pi * p), y: from.y + (to.y - from.y) * p)
        }
        let gainPosition = CGPoint(x: gainHandle.x - 151.2 * gain(t), y: gainHandle.y)
        let sizePosition = CGPoint(x: sizeHandle.x + 80.2 * size(t), y: sizeHandle.y)
        if t < 2.52 { return glide(CGPoint(x: 785, y: 422), gainPosition, ease(t, 0.72, 1.52), -29) }
        if t < 4.19 { return glide(gainPosition, sizePosition, ease(t, 2.52, 3.24), -30) }
        return glide(sizePosition, exportButton, ease(t, 4.19, 4.98), -48)
    }
    static func drawPointer(_ t: Double, _ shot: Shot, _ ctx: CGContext) {
        let origin = shot.project(pointer(t))
        let events = [(mixStart, gainHandle), (sizeStart, sizeHandle), (share, exportButton)]
        for (start, position) in events {
            let progress = (t - start) / 0.48
            guard progress >= 0 && progress < 1 else { continue }
            let center = shot.project(position)
            let r = 15 + 46 * (1 - pow(1 - progress, 2))
            ctx.setLineWidth(3.8)
            ctx.setStrokeColor(color(1, 0.72, 0.18, 0.95 * (1 - progress)))
            ctx.strokeEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
        }
        let distance = events.map { abs($0.0 - t) }.min() ?? 1
        let press = max(0, 1 - 8 * distance)
        ctx.setAlpha(ease(t, 0.52, 0.73) * (1 - ease(t, 5.32, 5.56)))
        ctx.translateBy(x: origin.x, y: origin.y)
        Example.arrow(ctx, size: (0.85 + 570 / shot.width) * (1 - press * 0.22))
    }

    // Only button presses and skin changes make sounds. Each note decays
    // completely before the next action. The first four match the short cut.
    static func sounds() throws {
        let times = Example.points.map { $0.0 } + [9 + mixStart, 9 + sizeStart, 9 + share, 15.2, 16.1, 17]
        let pitches = Array(Example.pitches.prefix(4)) + [830.61, 880, 987.77, 1046.50, 1174.66, 1318.51]
        var samples = [Float](repeating: 0, count: 18 * audioRate)
        for (when, hz) in zip(times, pitches) {
            let start = Int((when * Double(audioRate)).rounded())
            for n in 0..<(audioRate * 7 / 10) {
                samples[start + n] = Example.chime(Double(n) / Double(audioRate), hz: hz)
            }
        }
        try samples.withUnsafeBytes { try Data($0).write(to: output.appendingPathComponent("Chimes.f32")) }
    }

    static func render() async throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let url = output.appendingPathComponent("Edit-\(UUID().uuidString).mp4")
        let movie = try MovieSink(
            url: url, size: Example.screenSize, options: CaptureOptions(),
            withAudio: false, offline: true)
        let backdrop = Example.landscape()
        backdrop.setFillColor(color(0.09, 0.05, 0.16, 0.26))
        backdrop.fill(CGRect(origin: .zero, size: Example.screenSize))
        let wallpaper = backdrop.makeImage()!
        var last = ""
        var image: CGImage?
        for n in 0..<360 {
            try autoreleasepool {
                let t = Double(n) / 60
                let key = still(t)
                if key != last {
                    let path = folder.appendingPathComponent(key + ".png")
                    guard let source = CGImageSourceCreateWithURL(path as CFURL, nil),
                        let frame = CGImageSourceCreateImageAtIndex(source, 0, nil),
                        frame.width == 2320 && frame.height == 1496
                    else {
                        throw FastTimeError(
                            "Run Scripts/smoke.sh --own-window --editor-frames on the reference Mac first.")
                    }
                    image = frame
                    last = key
                }
                let view = shot(t)
                let scale = 1920 / view.width
                let window = CGRect(
                    origin: view.project(CGPoint(x: 0, y: 748)),
                    size: CGSize(width: scale * 1160, height: scale * 748))
                let buffer = try buildFrame(Example.screenSize) { ctx in
                    ctx.draw(wallpaper, in: CGRect(origin: .zero, size: Example.screenSize))
                    ctx.saveGState()
                    ctx.interpolationQuality = .high
                    ctx.setShadow(
                        offset: CGSize(width: 0, height: -14), blur: 38,
                        color: color(0.07, 0.03, 0.15, 0.54))
                    ctx.draw(image!, in: window)
                    ctx.restoreGState()
                    drawPointer(t, view, ctx)
                }
                try movie.append(buffer, at: t)
            }
        }
        try movie.end(duration: 6, mixer: nil)
        try await movie.finish()
        try sounds()
        let result = output.appendingPathComponent("Edit.mp4")
        let fm = FileManager.default
        if fm.fileExists(atPath: result.path) {
            _ = try fm.replaceItemAt(result, withItemAt: url)
        } else {
            try fm.moveItem(at: url, to: result)
        }
        print(result.path)
    }
}
