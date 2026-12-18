import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers

func stamp(_ seconds: Double, precise: Bool = false) -> String {
    let n = max(0, Int(seconds.isFinite ? seconds : 0))
    let prefix = n >= 3600 ? String(format: "%d:%02d:", n / 3600, n / 60 % 60) : String(format: "%02d:", n / 60)
    let tail =
        precise && seconds.isFinite
        ? String(format: "%02d.%d", n % 60, Int(seconds * 10) % 10) : String(format: "%02d", n % 60)
    return prefix + tail
}

@MainActor final class PlayerModel: ObservableObject {
    let project: MovieProject
    let player = AVPlayer()
    let skin: String
    @Published private(set) var recipe: EditRecipe
    @Published var time = 0.0
    @Published var isPlaying = false
    @Published var speed: Float = 1
    @Published var volume: Float = 1
    @Published var inspector = false
    @Published var adding = false
    @Published var selected: UUID?
    @Published var errorText: String?
    @Published var exportProgress: Double?
    @Published var exported: URL?
    @Published var waveform = [CGFloat]()
    @Published private(set) var history: [EditRecipe] = []
    weak var window: NSWindow?
    private var timeObserver: Any?
    private var observation: NSKeyValueObservation?
    private var refreshTask: Task<Void, Never>?
    private var waveTask: Task<Void, Never>?
    private var exportTask: Task<Void, Never>?
    private var lastEdit = 0.0
    private var hasChanges = false
    private var canSave: Bool
    private var atEnd = false
    private var needsRefresh = false
    private var seekNumber = 0
    private var seeking = false
    private var curve: ZoomCurve
    var duration: Double { project.duration.seconds }
    var out: Double { recipe.trimEnd ?? duration }
    var hasVideo: Bool { project.videoID != nil }
    var hasCamera: Bool { project.webcamID != nil }
    var hasTrim: Bool { recipe.trimStart > 0 || recipe.trimEnd != nil }
    var canExport: Bool { exportProgress == nil }

    init(_ project: MovieProject, skin: String) {
        self.project = project
        self.skin = skin
        recipe = project.initial
        curve = ZoomCurve(project.initial)
        inspector = project.webcamID != nil || !project.initial.points.isEmpty || !project.audioTracks.isEmpty
        errorText = project.warning
        canSave = project.allowsEditSaving
        player.actionAtItemEnd = .pause
        time = recipe.trimStart
        refreshPlayer()
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 24), queue: .main) {
            [weak self] now in
            Task { @MainActor in self?.updateTime(now) }
        }
        waveTask = Task { [weak self] in
            let samples = await AudioOverview.read(project)
            if !Task.isCancelled { self?.waveform = samples }
        }
    }

    func close() {
        player.pause()
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        observation?.invalidate()
        refreshTask?.cancel()
        waveTask?.cancel()
        if hasChanges { savePreferences() }
        player.replaceCurrentItem(with: nil)
    }

    private func updateTime(_ now: CMTime) {
        guard !seeking, now.seconds.isFinite, now.seconds >= 0 else { return }
        time = min(duration, now.seconds)
        if isPlaying && time >= out - 0.008 {
            player.pause()
            time = out
            isPlaying = false
            atEnd = true
        }
    }

    private func refreshPlayer() {
        // Editing a zoom, ripple, or camera placement can reuse the loaded
        // tracks. Only replace the player item when switching between source
        // playback and the composition, which have different underlying assets.
        if let item = player.currentItem, item.status == .readyToPlay {
            let composed = item.videoComposition != nil
            let render = project.composition(for: recipe)
            if composed == (render != nil) {
                item.forwardPlaybackEndTime = videoTime(out)
                if composed { item.videoComposition = render }
                needsRefresh = false
                return
            }
        }
        let item = project.playerItem(for: recipe)
        item.forwardPlaybackEndTime = videoTime(out)
        observation?.invalidate()
        observation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            let description = item.error?.localizedDescription ?? "The file could not be played."
            Task { @MainActor in
                self?.isPlaying = false
                self?.errorText = description
            }
        }
        player.replaceCurrentItem(with: item)
        seek(time)
        needsRefresh = false
    }

    func seek(_ target: Double) {
        let t = min(max(0, target), duration)
        time = t
        atEnd = t >= out - 0.01
        seeking = true
        seekNumber &+= 1
        let index = seekNumber
        player.seek(to: videoTime(t), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.seekNumber == index else { return }
                self.seeking = false
                if self.isPlaying { self.player.rate = self.speed }
            }
        }
    }

    func playPause() {
        adding = false
        if isPlaying {
            pause()
            return
        }
        if atEnd || time < recipe.trimStart || time >= out - 0.02 { seek(recipe.trimStart) }
        isPlaying = true
        player.rate = speed
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func setSpeed(_ value: Float) {
        speed = value
        if isPlaying { player.rate = value }
    }

    func setVolume(_ value: Float) {
        volume = value
        player.volume = value
    }

    func update(_ edits: EditRecipe, repaint: Bool = true, combine: Bool = false) {
        guard edits != recipe else { return }
        let now = hostTime()
        if !combine || now - lastEdit > 0.35 {
            if history.count >= 60 { history.removeFirst() }
            history.append(recipe)
        }
        lastEdit = now
        apply(edits, repaint: repaint)
    }

    private func apply(_ edits: EditRecipe, repaint: Bool) {
        let oldAudio = recipe.audio
        recipe = edits
        recipe.validate(duration: duration)
        if oldAudio != recipe.audio {
            player.currentItem?.audioMix = project.audioMix(for: recipe)
        }
        hasChanges = true
        exported = nil
        curve = ZoomCurve(recipe)
        if repaint { needsRefresh = true } else { player.currentItem?.forwardPlaybackEndTime = videoTime(out) }
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 90_000_000) } catch { return }
            guard let self else { return }
            if needsRefresh { refreshPlayer() }
            savePreferences()
        }
    }

    func recordedVolume(_ key: WritableKeyPath<RecordedLevels, Double>) -> Binding<Double> {
        Binding(
            get: { self.recipe.audio?[keyPath: key] ?? 1 },
            set: { value in
                var next = self.recipe
                next.audio?[keyPath: key] = value
                self.update(next, repaint: false, combine: true)
            })
    }

    private func savePreferences() {
        guard hasChanges, canSave else { return }
        do {
            try recipe.save(to: project.files)
            hasChanges = false
        } catch {
            canSave = false
            errorText = "Couldn’t save these settings next to the original. You can still export a copy."
        }
    }

    func binding<T>(_ key: WritableKeyPath<EditRecipe, T>, combine: Bool = false) -> Binding<T> {
        Binding(
            get: { self.recipe[keyPath: key] },
            set: { value in
                var next = self.recipe
                next[keyPath: key] = value
                self.update(next, combine: combine)
            })
    }

    func undo() {
        guard let prior = history.popLast() else { return }
        selected = nil
        apply(prior, repaint: true)
    }

    func trim(start: Double?, end: Double?, combine: Bool = false) {
        let minimum = min(0.12, duration)
        var next = recipe
        if let start { next.trimStart = max(0, min(out - minimum, start)) }
        if let end {
            let stop = min(duration, max(next.trimStart + minimum, end))
            next.trimEnd = stop >= duration - 0.001 ? nil : stop
        }
        update(next, repaint: false, combine: combine)
    }

    func select(_ point: ZoomPoint) {
        pause()
        selected = point.id
        seek(point.time)
        adding = false
    }

    func addPoint(_ p: CGPoint) {
        guard adding, hasVideo else { return }
        let original = curve.framing(at: time).sourcePoint(x: p.x, y: p.y)
        let point = ZoomPoint(time: time, x: original.x, y: original.y, manual: true)
        var next = recipe
        next.points.removeAll { abs($0.time - time) < 0.06 }
        next.points.append(point)
        next.zoomEnabled = true
        selected = point.id
        adding = false
        update(next)
    }

    func removeSelected() {
        guard let selected else { return }
        var next = recipe
        next.points.removeAll { $0.id == selected }
        self.selected = nil
        update(next)
    }

    func beginExport() {
        guard canExport, let window else { return }
        pause()
        let panel = NSSavePanel()
        let ext = hasVideo ? "mp4" : "m4a"
        panel.allowedContentTypes = hasVideo ? [.mpeg4Movie] : [.mpeg4Audio]
        let source = project.files.movie
        panel.nameFieldStringValue = source.deletingPathExtension().lastPathComponent + " – Edited." + ext
        let isExample = source.lastPathComponent == "FastTime Demo.mp4"
        panel.directoryURL =
            isExample
            ? FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
            : source.deletingLastPathComponent()
        panel.prompt = "Export"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let target = panel.url else { return }
            self?.export(to: target)
        }
    }

    func export(to target: URL) {
        guard canExport else { return }
        let canonical = target.resolvingSymlinksInPath().standardizedFileURL
        guard
            ![project.files.movie, project.files.camera, project.files.audio(.mic), project.files.audio(.system)]
                .contains(where: {
                    canonical.path.caseInsensitiveCompare($0.resolvingSymlinksInPath().standardizedFileURL.path)
                        == .orderedSame
                })
        else {
            errorText = "Choose a different filename to keep the original footage."
            return
        }
        let edits = recipe
        let fm = FileManager.default
        let staging = target.deletingLastPathComponent().appendingPathComponent(
            ".fasttime-\(UUID().uuidString).\(target.pathExtension)")
        exportProgress = 0
        exported = nil
        exportTask = Task {
            defer {
                exportProgress = nil
                exportTask = nil
            }
            do {
                let session = try project.exporter(for: edits)
                let progress = Task {
                    for await state in session.states(updateInterval: 0.15) {
                        if case .exporting(let p) = state { exportProgress = p.fractionCompleted }
                    }
                }
                defer { progress.cancel() }
                try await session.export(to: staging, as: hasVideo ? .mp4 : .m4a)
                try Task.checkCancellation()
                if fm.fileExists(atPath: target.path) {
                    _ = try fm.replaceItemAt(target, withItemAt: staging)
                } else {
                    try fm.moveItem(at: staging, to: target)
                }
                exported = target
            } catch {
                try? fm.removeItem(at: staging)
                if !Task.isCancelled { errorText = "Export failed. " + error.localizedDescription }
            }
        }
    }

    func cancelExport() { exportTask?.cancel() }
}

/// A fixed-size peak envelope; decoding is incremental and off the main actor.
enum AudioOverview {
    static func read(_ project: MovieProject) async -> [CGFloat] {
        do {
            guard let track = try await project.asset.loadTracks(withMediaType: .audio).first else { return [] }
            let reader = try AVAssetReader(asset: project.asset)
            let output = AVAssetReaderTrackOutput(
                track: track,
                outputSettings: [
                    AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true,
                    AVLinearPCMBitDepthKey: 32, AVLinearPCMIsNonInterleaved: false,
                    AVSampleRateKey: 8000, AVNumberOfChannelsKey: 1,
                ])
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { return [] }
            reader.add(output)
            guard reader.startReading() else { return [] }
            var levels = [CGFloat](repeating: 0, count: 680)
            while let packet = output.copyNextSampleBuffer() {
                if Task.isCancelled {
                    reader.cancelReading()
                    return []
                }
                guard let data = packet.dataBuffer else { continue }
                let length = CMBlockBufferGetDataLength(data)
                var floats = [Float](repeating: 0, count: length / 4)
                let status = floats.withUnsafeMutableBytes { p in
                    CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: length, destination: p.baseAddress!)
                }
                if status != noErr { continue }
                let start = packet.presentationTimeStamp.seconds
                for (i, sample) in floats.enumerated() {
                    let t = (start + Double(i) / 8000) / project.duration.seconds
                    let bucket = min(levels.count - 1, max(0, Int(t * Double(levels.count))))
                    levels[bucket] = max(levels[bucket], CGFloat(abs(sample)))
                }
            }
            let peak = max(0.01, levels.max() ?? 1)
            return levels.map { sqrt($0 / peak) }
        } catch { return [] }
    }
}
