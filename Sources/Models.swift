import CoreGraphics
import CoreMedia
import Foundation

let audioRate = 48_000
let captureClock = CMClockGetHostTimeClock()
func hostTime() -> Double { CMClockGetTime(captureClock).seconds }
func videoTime(_ seconds: Double) -> CMTime {
    CMTime(seconds: seconds, preferredTimescale: 60_000)
}

struct FastTimeError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}

struct CaptureOptions: Codable, Equatable {
    var resolution = "1080p"
    var fps = 60
    var codec = "H.264"
    var countdown = 3
    var showsCursor = true
    var clicks = false
    var micDevice = ""
    var cameraDevice = ""
    var openAfter = true
    var includeFastTime = false
    var systemVolume = 100
    var micVolume = 100
    var keepSeparateAudio = false

    var isValid: Bool {
        ["720p", "1080p", "1440p", "4K", "Native"].contains(resolution)
            && [24, 30, 60].contains(fps) && ["H.264", "HEVC"].contains(codec)
            && [0, 3, 5, 10].contains(countdown)
            && (0...100).contains(systemVolume) && (0...100).contains(micVolume)
    }

    // A native recording is still bounded by practical encoder limits.
    func outputSize(for size: CGSize, scale: CGFloat) -> CGSize {
        let limit: CGFloat
        switch resolution {
        case "720p": limit = 1280
        case "1080p": limit = 1920
        case "1440p": limit = 2560
        case "4K": limit = 3840
        default: limit = codec == "HEVC" ? 7680 : 4096
        }
        let shortLimit = resolution == "Native" ? limit : limit * 9 / 16
        let multiplier = min(
            scale, limit / max(size.width, size.height, 1),
            shortLimit / max(1, min(size.width, size.height)))
        func even(_ value: CGFloat) -> CGFloat { max(2, (value * multiplier / 2).rounded(.down) * 2) }
        return CGSize(width: even(size.width), height: even(size.height))
    }
}

extension CaptureOptions {
    // Older installations saved a complete set of settings without the
    // FastTime switch. Keep their resolution, devices, countdown, etc.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        resolution = try values.decode(String.self, forKey: .resolution)
        fps = try values.decode(Int.self, forKey: .fps)
        codec = try values.decode(String.self, forKey: .codec)
        countdown = try values.decode(Int.self, forKey: .countdown)
        showsCursor = try values.decode(Bool.self, forKey: .showsCursor)
        clicks = try values.decode(Bool.self, forKey: .clicks)
        micDevice = try values.decode(String.self, forKey: .micDevice)
        cameraDevice = try values.decode(String.self, forKey: .cameraDevice)
        openAfter = try values.decode(Bool.self, forKey: .openAfter)
        includeFastTime = try values.decodeIfPresent(Bool.self, forKey: .includeFastTime) ?? false
        systemVolume = try values.decodeIfPresent(Int.self, forKey: .systemVolume) ?? 100
        micVolume = try values.decodeIfPresent(Int.self, forKey: .micVolume) ?? 100
        keepSeparateAudio = try values.decodeIfPresent(Bool.self, forKey: .keepSeparateAudio) ?? false
    }
}

struct Inputs: Equatable {
    var system = true
    var mic = false
    var camera = false
    var clickZoom = false
    var hasAudio: Bool { system || mic }
}

/// The recording is always usable on its own. Optional camera and edit files stay
/// in an adjacent directory, so a shared MP4 never includes hidden camera video.
struct TakeFiles {
    let movie: URL
    var assets: URL {
        movie.deletingLastPathComponent().appendingPathComponent("FastTime Edits", isDirectory: true)
            .appendingPathComponent(movie.lastPathComponent, isDirectory: true)
    }
    var camera: URL { assets.appendingPathComponent("Webcam.mp4") }
    var edits: URL { assets.appendingPathComponent("Edits.json") }
    func audio(_ lane: Lane) -> URL {
        assets.appendingPathComponent(lane == .system ? "System.m4a" : "Microphone.m4a")
    }

    func prepareExtras() throws {
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
    }

    static func next(in directory: URL, date: Date = Date()) throws -> TakeFiles {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = DateFormatter()
        name.locale = Locale(identifier: "en_US_POSIX")
        name.dateFormat = "'FastTime' yyyy-MM-dd 'at' HH.mm.ss"
        let stem = name.string(from: date)
        for n in 0...999 {
            let suffix = n == 0 ? "" : " (\(n + 1))"
            let files = TakeFiles(movie: directory.appendingPathComponent(stem + suffix + ".mp4"))
            if !fm.fileExists(atPath: files.movie.path) && !fm.fileExists(atPath: files.assets.path) {
                return files
            }
        }
        throw FastTimeError("Choose another folder for this recording.")
    }
}

enum BubblePosition: String, CaseIterable, Codable {
    case topLeft = "Top left"
    case topRight = "Top right"
    case bottomLeft = "Bottom left"
    case bottomRight = "Bottom right"
    case custom = "Custom"
    var isLeft: Bool { self == .topLeft || self == .bottomLeft }
    var isTop: Bool { self == .topLeft || self == .topRight }
}

struct ZoomPoint: Codable, Equatable, Identifiable {
    var id = UUID()
    var time: Double
    // Normalized coordinates from the top left of the original movie.
    var x: Double
    var y: Double
    var manual = false

    var valid: Bool { time.isFinite && time >= 0 && (0...1).contains(x) && (0...1).contains(y) }
}

struct RecordedLevels: Codable, Equatable {
    var system = 1.0
    var mic = 1.0
}

struct EditRecipe: Codable, Equatable {
    var audio: RecordedLevels?
    var points: [ZoomPoint] = []
    var zoomEnabled = true
    var magnification = 1.65
    var hold = 1.1
    var showRing = true
    var cameraEnabled = true
    var mirrorCamera = true
    var cameraPosition: BubblePosition = .bottomRight
    var customCenter: CGPoint?
    var cameraSize = 0.255
    var trimStart = 0.0
    var trimEnd: Double?
    var fps = 30

    /// In display coordinates (top left). The preview drag target and the
    /// compositor use the same geometry even when the movie is letterboxed.
    func bubble(in bounds: CGRect) -> CGRect {
        let side = min(bounds.width, bounds.height)
        let diameter = side * cameraSize
        let inset = side * 0.036 + diameter / 2
        var x = cameraPosition.isLeft ? inset : bounds.width - inset
        var y = cameraPosition.isTop ? inset : bounds.height - inset
        if cameraPosition == .custom, let customCenter {
            x = min(bounds.width - inset, max(inset, customCenter.x * bounds.width))
            y = min(bounds.height - inset, max(inset, customCenter.y * bounds.height))
        }
        return CGRect(
            x: bounds.minX + x - diameter / 2, y: bounds.minY + y - diameter / 2, width: diameter, height: diameter)
    }

    mutating func validate(duration: Double) {
        if let levels = audio {
            audio = RecordedLevels(system: min(1, max(0, levels.system)), mic: min(1, max(0, levels.mic)))
        }
        points = points.filter { $0.valid && $0.time <= duration }.sorted { $0.time < $1.time }
        magnification = min(3, max(1.1, magnification))
        hold = min(4, max(0.4, hold))
        cameraSize = min(0.45, max(0.1, cameraSize))
        trimStart = max(0, min(duration - 0.1, trimStart))
        if let end = trimEnd, end < trimStart + 0.1 || end > duration { trimEnd = nil }
        if ![24, 30, 60].contains(fps) { fps = 30 }
    }

    func save(to files: TakeFiles) throws {
        try files.prepareExtras()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: files.edits, options: .atomic)
    }

    static func load(from files: TakeFiles) throws -> EditRecipe? {
        guard FileManager.default.fileExists(atPath: files.edits.path) else { return nil }
        return try JSONDecoder().decode(EditRecipe.self, from: Data(contentsOf: files.edits))
    }
}
