import AVFoundation
import AppKit
import UniformTypeIdentifiers

@MainActor final class Library {
    private let preferences: UserDefaults
    private var recent: [URL] = []
    var open: ((URL) -> Void)?
    var showError: ((String) -> Void)?
    var folder: URL {
        didSet { preferences.set(folder.path, forKey: "recordingFolder") }
    }

    init(_ defaults: UserDefaults) {
        preferences = defaults
        if let path = defaults.string(forKey: "recordingFolder") {
            folder = URL(fileURLWithPath: path, isDirectory: true)
        } else {
            folder = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("FastTime", isDirectory: true)
        }
    }

    func changeFolder(in window: NSWindow, completion: @escaping () -> Void) {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canCreateDirectories = true
        picker.canChooseFiles = false
        picker.directoryURL = folder
        picker.prompt = "Save Recordings Here"
        picker.beginSheetModal(for: window) { [weak self] response in
            if response == .OK, let next = picker.url { self?.folder = next }
            completion()
        }
    }

    func openFile() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.movie, .video, .audio]
        picker.canChooseDirectories = false
        picker.canChooseFiles = true
        picker.prompt = "Play"
        picker.begin { [weak self] response in
            if response == .OK, let file = picker.url { self?.open?(file) }
        }
    }

    func revealFolder() {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(folder)
        } catch { showError?(error.localizedDescription) }
    }

    func list() throws -> [[String: String]] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        let urls = try FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles])
        let files = urls.compactMap { url -> (URL, Date, Int)? in
            guard url.pathExtension.lowercased() == "mp4", url.lastPathComponent.hasPrefix("FastTime "),
                let info = try? url.resourceValues(forKeys: [
                    .isRegularFileKey, .contentModificationDateKey, .fileSizeKey,
                ]),
                info.isRegularFile == true, let date = info.contentModificationDate, let size = info.fileSize,
                size > 0
            else { return nil }
            return (url, date, size)
        }.sorted { $0.1 > $1.1 }.prefix(30)
        recent = files.map { $0.0 }
        return files.enumerated().map { (index, entry) in
            let date = entry.1.formatted(date: .abbreviated, time: .shortened)
            let bytes = ByteCountFormatter.string(fromByteCount: Int64(entry.2), countStyle: .file)
            return [
                "id": String(index), "name": entry.0.deletingPathExtension().lastPathComponent,
                "detail": "\(date) · \(bytes)",
            ]
        }
    }

    func select(_ id: String, reveal: Bool) {
        guard let index = Int(id), recent.indices.contains(index) else { return }
        let file = recent[index]
        if reveal { NSWorkspace.shared.activateFileViewerSelecting([file]) } else { open?(file) }
    }

    /// Copy the bundled footage before editing, keeping changes out of the
    /// signed app bundle. A fresh example is independent of previous edits.
    func example() {
        do { open?(try Self.copyExample()) } catch { showError?(error.localizedDescription) }
    }

    static func copyExample(to root: URL? = nil) throws -> URL {
        let fm = FileManager.default
        let location = root ?? fm.temporaryDirectory
        let folder = location.appendingPathComponent("FastTime-\(UUID().uuidString)", isDirectory: true)
        let files = TakeFiles(movie: folder.appendingPathComponent("FastTime Demo.mp4"))
        try files.prepareExtras()
        let source = Bundle.main.resourceURL!.appendingPathComponent("Example", isDirectory: true)
        for (name, destination) in [
            ("Screen.mp4", files.movie), ("Webcam.mp4", files.camera), ("Edits.json", files.edits),
            ("System.m4a", files.audio(.system)), ("Microphone.m4a", files.audio(.mic)),
        ] {
            try fm.copyItem(at: source.appendingPathComponent(name), to: destination)
        }
        return files.movie
    }
}

struct DeviceAccess: LocalizedError {
    let category: String
    var errorDescription: String? {
        switch category {
        case "Camera": return "Allow FastTime to use the webcam in Privacy & Security, or switch off Webcam."
        case "Microphone":
            return "Allow FastTime to use the microphone in Privacy & Security, or switch off Microphone."
        default:
            return
                "Allow FastTime in Privacy & Security → Screen & System Audio Recording. If macOS asks, quit and reopen FastTime."
        }
    }

    static func check(_ media: AVMediaType) async throws {
        var status = AVCaptureDevice.authorizationStatus(for: media)
        if status == .notDetermined {
            let granted = await AVCaptureDevice.requestAccess(for: media)
            status = granted ? .authorized : .denied
        }
        if status != .authorized { throw DeviceAccess(category: media == .video ? "Camera" : "Microphone") }
    }

    static func devices(video: Bool) -> [[String: String]] {
        let types: [AVCaptureDevice.DeviceType] =
            video ? [.builtInWideAngleCamera, .external, .continuityCamera] : [.microphone, .external]
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: types, mediaType: video ? .video : .audio, position: .unspecified)
        return discovery.devices.map { ["id": $0.uniqueID, "name": $0.localizedName] }
    }

    @MainActor static func settings(_ permission: String) {
        guard ["ScreenCapture", "Camera", "Microphone"].contains(permission),
            let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(permission)")
        else { return }
        NSWorkspace.shared.open(url)
    }
}
