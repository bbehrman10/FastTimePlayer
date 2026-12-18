import AVFoundation
import AppKit
import ScreenCaptureKit

@MainActor final class Recorder: NSObject {
    enum Phase: String {
        case idle, preparing, countdown, recording, paused, saving
        var active: Bool { self == .recording || self == .paused }
    }
    static let skins = ["rewind", "pocket", "signal", "lagoon"]
    let deck = RecorderWindow()
    let library: Library
    let areaPicker = AreaPicker()
    let preferences: UserDefaults
    private(set) var phase: Phase = .idle
    private(set) var skin = "rewind"
    private var options = CaptureOptions()
    private(set) var source = CaptureTarget.display()
    private var targets: [UInt32: CaptureTarget] = [:]
    private var inputs = Inputs()
    private var armed = Inputs()
    private var remaining = 0
    private(set) var elapsed = 0.0
    private var prepareTask: Task<Void, Never>?
    private var session: RecordingSession?
    private var updateTimer: Timer?
    private var clickMonitors: [Any] = []
    private var lastDiskCheck = 0.0
    private var activity: NSObjectProtocol?
    private var status: NSStatusItem?
    private let keys = RecordingKeys()
    private var endReason: String?
    var changed: (() -> Void)?
    var quitWhenFinished = false
    enum Access { case normal, disabled, recorderOnly }
    var access: Access = .normal
    private var allowCapture: Bool { access == .normal }

    private var canStart: Bool {
        switch access {
        case .normal: return true
        case .disabled: return false
        case .recorderOnly:
            // The end-to-end test can only request our own silent, cursor-free
            // recorder window. It cannot fall back to a desktop or a device.
            return source.isFastTimeWindow && Int(source.id) == deck.window.windowNumber
                && !inputs.hasAudio && !inputs.camera && !options.showsCursor
        }
    }

    init(defaults: UserDefaults = .standard) {
        preferences = defaults
        library = Library(defaults)
        if let saved = defaults.string(forKey: "skin"), Self.skins.contains(saved) { skin = saved }
        if let saved = defaults.data(forKey: "options"),
            let settings = try? JSONDecoder().decode(CaptureOptions.self, from: saved), settings.isValid
        {
            options = settings
        }
        super.init()
        deck.action = { [weak self] command, data in self?.handle(command, data) }
        library.showError = { [weak self] error in self?.problem("Couldn’t open the file", detail: error) }
    }

    func present() { deck.show() }
    func expand() {
        if deck.compact {
            deck.setCompact(false)
            deck.send(["compact": false])
        }
    }

    func problem(_ title: String, detail: String, permission: String? = nil) {
        present()
        expand()
        var info = ["title": title, "detail": detail]
        if let permission { info["permission"] = permission }
        deck.send(["error": info])
    }

    private func report(_ error: Error) {
        let access = error as? DeviceAccess
        problem(
            access == nil ? "FastTime couldn’t finish" : "Permission needed",
            detail: error.localizedDescription, permission: access?.category)
    }

    private func sync(_ extra: [String: Any] = [:]) {
        deck.showWebcam(showsWebcamPreview && phase == .recording)
        let config = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(options))) ?? [:]
        var state: [String: Any] = [
            "skin": skin, "phase": phase.rawValue, "source": source.dictionary,
            "system": inputs.system, "mic": inputs.mic, "camera": inputs.camera, "clickZoom": inputs.clickZoom,
            "armed": ["mic": armed.mic, "system": armed.system], "remaining": remaining,
            "compact": deck.compact, "elapsed": elapsed, "config": config, "folder": library.folder.path,
            "webcamPreview": showsWebcamPreview,
        ]
        state.merge(extra) { _, new in new }
        deck.send(state)
        changed?()
    }

    // The live camera monitor is part of the recorder window. Don't bake it
    // into the screen movie when it could be seen, even if the deck moves.
    private var showsWebcamPreview: Bool {
        let capturesDeck =
            source.mode == .window
            ? source.isFastTimeWindow && Int(source.id) == deck.window.windowNumber
            : options.includeFastTime
        return inputs.camera && !capturesDeck
    }

    func settings() {
        present()
        guard phase == .idle else {
            deck.send(["notice": "Settings unlock after saving."])
            return
        }
        expand()
        let devices = allowCapture ? DeviceAccess.devices(video: false) : []
        let cameras = allowCapture ? DeviceAccess.devices(video: true) : []
        if !options.micDevice.isEmpty && !devices.contains(where: { $0["id"] == options.micDevice }) {
            options.micDevice = ""
        }
        if !options.cameraDevice.isEmpty && !cameras.contains(where: { $0["id"] == options.cameraDevice }) {
            options.cameraDevice = ""
        }
        sync(["devices": devices, "cameras": cameras, "show": "settings"])
    }

    func recordings() {
        guard phase == .idle else { return }
        present()
        expand()
        do { sync(["recordings": try library.list(), "show": "recordings"]) } catch { report(error) }
    }

    func setSkin(_ name: String) {
        guard Self.skins.contains(name) else { return }
        skin = name
        preferences.set(name, forKey: "skin")
        sync()
    }

    func handle(_ action: String, _ data: [String: Any] = [:]) {
        let id = data["id"] as? String ?? ""
        let value = data["value"] as? Bool ?? false
        switch action {
        case "ready": sync()
        case "close": deck.window.orderOut(nil)
        case "minimize": deck.window.miniaturize(nil)
        case "compact":
            deck.setCompact(value)
            sync()
        case "settings": settings()
        case "recordings": recordings()
        case "openFile": library.openFile()
        case "example": library.example()
        case "folder": library.revealFolder()
        case "play", "reveal": library.select(id, reveal: action == "reveal")
        case "permission": DeviceAccess.settings(data["value"] as? String ?? "")
        case "skin": setSkin(data["value"] as? String ?? "")
        case "input": changeInput(data["key"] as? String ?? "", value)
        case "volume":
            guard let lane = Lane(rawValue: data["key"] as? String ?? ""),
                let percent = data["percent"] as? Int, (0...100).contains(percent),
                phase == .idle || (phase.active && (lane == .system ? armed.system : armed.mic))
            else {
                sync()
                return
            }
            if lane == .system { options.systemVolume = percent } else { options.micVolume = percent }
            session?.setVolume(percent, for: lane)
            if let bytes = try? JSONEncoder().encode(options) { preferences.set(bytes, forKey: "options") }
        // The range control already displays this value. Avoid a round trip
        // that would move a slider backwards during a continuous drag.
        case "record": toggle()
        case "pause": pause()
        default:
            guard phase == .idle else { return }
            switch action {
            case "configure":
                if let config = data["config"] as? [String: Any],
                    let bytes = try? JSONSerialization.data(withJSONObject: config),
                    let requested = try? JSONDecoder().decode(CaptureOptions.self, from: bytes), requested.isValid
                {
                    options = requested
                    preferences.set(bytes, forKey: "options")
                }
                sync()
            case "chooseFolder":
                library.changeFolder(in: deck.window) { [weak self] in self?.settings() }
            case "displays":
                let displays = NSScreen.screens.map { s -> [String: String] in
                    let size = CGDisplayCopyDisplayMode(s.captureID)
                    return [
                        "id": String(s.captureID), "name": s.localizedName,
                        "detail":
                            "\(size?.pixelWidth ?? Int(s.frame.width)) × \(size?.pixelHeight ?? Int(s.frame.height))",
                    ]
                }
                sync(["displays": displays, "show": "display"])
            case "windows", "otherWindows": Task { await windowList(requestAccess: action == "otherWindows") }
            case "area":
                guard allowCapture else { return }
                if !options.includeFastTime { deck.window.orderOut(nil) }
                areaPicker.choose { [weak self] newSource in
                    guard let self else { return }
                    if let newSource { source = newSource }
                    present()
                    sync()
                }
            case "source":
                guard let number = UInt32(id) else { return }
                if data["mode"] as? String == "display" {
                    source = .display(number)
                } else if let target = targets[number] {
                    source = target
                }
                targets = [:]
                sync()
            default: break
            }
        }
    }

    private func changeInput(_ key: String, _ value: Bool) {
        if phase == .idle {
            switch key {
            case "system": inputs.system = value
            case "mic": inputs.mic = value
            case "camera": inputs.camera = value
            case "clickZoom": inputs.clickZoom = value
            default: return
            }
        } else if phase.active {
            if key == "system" && armed.system {
                inputs.system = value
                session?.mute(.system, !value)
            }
            if key == "mic" && armed.mic {
                inputs.mic = value
                session?.mute(.mic, !value)
            }
        }
        sync()
    }

    private func content() async throws -> SCShareableContent {
        do { return try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) } catch {
            if !CGPreflightScreenCaptureAccess() || (error as NSError).code == -3801 {
                throw DeviceAccess(category: "ScreenCapture")
            }
            throw error
        }
    }

    private func windowList(requestAccess: Bool) async {
        do {
            let loadOthers = allowCapture && (requestAccess || CGPreflightScreenCaptureAccess())
            let others = loadOthers ? CaptureTarget.otherWindows(try await content()) : []
            guard phase == .idle else { return }
            targets = [:]
            var list: [[String: String]] = []
            // Use AppKit for our own names and IDs. This includes the borderless
            // deck, and avoids requesting desktop access for a FastTime demo.
            let players = NSApp.orderedWindows.filter { $0.delegate is PlayerWindowController }
            for window in [deck.window] + players where window.isVisible && !window.isMiniaturized {
                guard let id = CGWindowID(exactly: window.windowNumber), id > 0 else { continue }
                let movie = window === deck.window ? nil : window.title
                let target = CaptureTarget.fastTimeWindow(id: id, movie: movie)
                targets[id] = target
                list.append([
                    "id": String(id), "name": "FastTime " + target.label, "detail": movie ?? "This window",
                ])
            }
            for item in others {
                let target = CaptureTarget.window(item)
                targets[target.id] = target
                list.append(["id": String(target.id), "name": target.label, "detail": item.title ?? target.name])
            }
            sync(["windows": list, "offerOtherWindows": !loadOthers && allowCapture])
        } catch { report(error) }
    }

    @objc func toggle() {
        switch phase {
        case .idle:
            guard canStart else { return }
            phase = .preparing
            armed = inputs
            sync()
            prepareTask = Task { [weak self] in await self?.begin() }
        case .countdown: prepareTask?.cancel()
        case .recording, .paused: stop()
        case .preparing, .saving: break
        }
    }

    @objc func pause() {
        guard phase.active else { return }
        phase = phase == .paused ? .recording : .paused
        session?.setPaused(phase == .paused)
        sync()
        refreshStatus()
    }

    func finishForQuit() {
        quitWhenFinished = true
        if phase.active { stop() }
        if phase == .countdown || phase == .preparing { prepareTask?.cancel() }
    }

    private func begin() async {
        defer { prepareTask = nil }
        do {
            let files = try TakeFiles.next(in: library.folder)
            try checkSpace(minimum: 256 * 1024 * 1024)
            let shared: SCShareableContent
            if source.isFastTimeWindow {
                shared = try await SCShareableContent.currentProcess
            } else {
                shared = try await content()
            }
            try Task.checkCancellation()
            if inputs.mic { try await DeviceAccess.check(.audio) }
            if inputs.camera { try await DeviceAccess.check(.video) }
            try Task.checkCancellation()
            let plan = try source.makePlan(content: shared, options: options, inputs: inputs)
            if options.countdown > 0 {
                phase = .countdown
                for i in (1...options.countdown).reversed() {
                    remaining = i
                    sync()
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                }
                remaining = 0
                phase = .preparing
                sync()
            }
            try Task.checkCancellation()
            let preview = showsWebcamPreview ? deck.preview.sampleBufferRenderer : nil
            let capture = try RecordingSession(
                plan: plan, inputs: inputs, options: options, files: files, preview: preview
            ) { [weak self] error in
                Task { @MainActor in self?.interrupted(error) }
            }
            session = capture
            try await capture.start()
            phase = .recording
            if quitWhenFinished || Task.isCancelled {
                stop()
                return
            }
            if inputs.clickZoom { monitorClicks(for: plan) }
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleSystemSleepDisabled],
                reason: "Recording screen and audio")
            installStatus()
            lastDiskCheck = hostTime()
            let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
            RunLoop.main.add(timer, forMode: .common)
            updateTimer = timer
            sync()
        } catch {
            reset()
            if !quitWhenFinished && !(error is CancellationError) { report(error) }
        }
    }

    private func monitorClicks(for plan: CapturePlan) {
        let buttons: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        if !plan.target.isFastTimeWindow,
            let monitor = NSEvent.addGlobalMonitorForEvents(
                matching: buttons,
                handler: { [weak self] event in
                    guard let self, phase == .recording, let point = plan.externalPosition(of: event) else {
                        return
                    }
                    session?.click(point)
                })
        {
            clickMonitors.append(monitor)
        }
        if plan.target.includesFastTime(options),
            let monitor = NSEvent.addLocalMonitorForEvents(
                matching: buttons,
                handler: { [weak self] event in
                    if let self, phase == .recording, let point = plan.localPosition(of: event) {
                        session?.click(point)
                    }
                    return event
                })
        {
            clickMonitors.append(monitor)
        }
    }

    private func checkSpace(minimum: Int64) throws {
        let resource = try library.folder.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey,
        ])
        let bytes =
            resource.volumeAvailableCapacityForImportantUsage ?? resource.volumeAvailableCapacity.map(Int64.init)
        if let bytes, bytes < minimum {
            throw FastTimeError("Your recording drive is almost full. Free up space or choose another folder.")
        }
    }

    private func tick() {
        guard phase.active, let current = session else { return }
        if hostTime() - lastDiskCheck > 5 {
            lastDiskCheck = hostTime()
            do { try checkSpace(minimum: 160 * 1024 * 1024) } catch {
                interrupted(error)
                return
            }
        }
        current.tick { [weak self, weak current] info in
            Task { @MainActor in
                guard let self, let current, self.session === current, self.phase.active else { return }
                let changedSecond = Int(self.elapsed) != Int(info.elapsed)
                self.elapsed = info.elapsed
                self.deck.send(["elapsed": self.elapsed, "levels": info.audio.dictionary])
                if changedSecond { self.refreshStatus() }
            }
        }
    }

    private func interrupted(_ error: Error) {
        guard phase.active else { return }
        endReason = error.localizedDescription
        stop()
    }

    @objc func stop() {
        guard phase.active, let session else { return }
        phase = .saving
        keys.uninstall()
        updateTimer?.invalidate()
        updateTimer = nil
        for monitor in clickMonitors { NSEvent.removeMonitor(monitor) }
        clickMonitors.removeAll()
        refreshStatus()
        sync()
        Task {
            do {
                let take = try await session.stop()
                var warnings = take.warnings
                if let endReason { warnings.insert("Recording stopped early. " + endReason, at: 0) }
                let openPlayer = options.openAfter
                reset()
                if !quitWhenFinished {
                    if openPlayer {
                        library.open?(take.files.movie)
                    } else {
                        present()
                        deck.send(["notice": "Saved " + take.files.movie.lastPathComponent])
                    }
                    if !warnings.isEmpty {
                        problem("Recording saved with a warning", detail: warnings.joined(separator: "\n"))
                    }
                }
            } catch {
                reset()
                if !quitWhenFinished { report(error) }
            }
        }
    }

    private func reset() {
        keys.uninstall()
        if let status { NSStatusBar.system.removeStatusItem(status) }
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        status = nil
        activity = nil
        phase = .idle
        inputs = armed
        endReason = nil
        remaining = 0
        elapsed = 0
        session = nil
        sync()
        if quitWhenFinished { NSApp.reply(toApplicationShouldTerminate: true) }
    }

    @objc private func showFromMenu() { present() }

    private func installStatus() {
        keys.install { [weak self] kind in
            if kind == .pause { self?.pause() } else { self?.stop() }
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status = item
        let menu = NSMenu()
        let show = menu.addItem(withTitle: "Show FastTime", action: #selector(showFromMenu), keyEquivalent: "")
        show.target = self
        menu.addItem(.separator())
        let pauseItem = menu.addItem(withTitle: "Pause", action: #selector(pause), keyEquivalent: "")
        pauseItem.target = self
        let stopItem = menu.addItem(
            withTitle: "Stop & Save" + keys.stopHint, action: #selector(stop), keyEquivalent: "")
        stopItem.target = self
        item.menu = menu
        item.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        refreshStatus()
    }

    private func refreshStatus() {
        guard let status else { return }
        let seconds = Int(elapsed)
        let stamp = String(format: " %02d:%02d", seconds / 60, seconds % 60)
        let image =
            phase == .paused ? "pause.circle.fill" : phase == .saving ? "square.and.arrow.down" : "record.circle"
        status.button?.image = NSImage(systemSymbolName: image, accessibilityDescription: "FastTime")
        status.button?.imagePosition = .imageLeading
        status.button?.title = phase == .saving ? " Saving" : stamp
        status.button?.toolTip = "FastTime · Click to pause or stop"
        status.menu?.item(at: 2)?.title = (phase == .paused ? "Resume" : "Pause") + keys.pauseHint
        status.menu?.item(at: 2)?.isHidden = !phase.active
        status.menu?.item(at: 3)?.isHidden = !phase.active
    }
}
