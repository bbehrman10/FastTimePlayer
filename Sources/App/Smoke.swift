import AVFoundation
import AppKit
import ScreenCaptureKit
import WebKit

/// Explicit --smoke mode disables live input and uses a disposable defaults
/// suite. All snapshots below are of our own AppKit views, never the desktop.
extension Application {
    func smoke() async {
        do {
            let folder = URL(fileURLWithPath: "Tests/output", isDirectory: true)
            let deck = recorder.deck
            deck.window.orderBack(nil)
            let limit = hostTime() + 15
            while !deck.ready && hostTime() < limit { try await delay(75) }
            guard deck.ready else { throw FastTimeError("WebKit did not load the local recorder") }
            try await delay(300)
            try await checkJS(
                "document.querySelector('#status').textContent==='Ready' && !demo && !!document.querySelector('.tape')",
                "Boot")
            for skin in Recorder.skins {
                recorder.setSkin(skin)
                try await delay(160)
                try await checkJS("document.querySelector('main').dataset.skin==='\(skin)'", "Skin \(skin)")
                let image = try await deck.web.takeSnapshot(configuration: nil)
                try save(image, at: folder.appendingPathComponent("Mac-\(skin).png"))
            }
            try await click("mic")
            try await checkJS(
                "document.querySelector('#mic').getAttribute('aria-checked')==='true'", "Microphone toggle")
            try await click("camera")
            try await click("clickZoom")
            try await checkJS("state.camera && state.clickZoom", "Camera and zoom")
            try await click("zoom")
            if !deck.compact || deck.window.frame.height != 146 { throw FastTimeError("Compact mode") }
            try await click("zoom")
            try await click("skin")
            try await checkJS("document.querySelectorAll('[data-skin].item').length===4", "Skin selector")
            try await click("dismiss")
            try await click("display")
            try await checkJS("document.querySelectorAll('button[data-display]').length>0", "Display selector")
            try await click("dismiss")
            try await click("settings")
            try await checkJS("document.querySelectorAll('[data-setting]').length===9", "Capture options")
            try await click("dismiss")
            try await click("record")
            try await checkJS("state.phase==='idle'", "Capture disabled in test")
            let file = try Library.copyExample(to: folder)
            try await checkSyntheticPreview(deck, file: file)
            deck.window.orderOut(nil)
            let project = try await MovieProject.open(file)
            let editor = PlayerWindowController(project, skin: "rewind")
            let model = editor.model
            model.setVolume(0)
            editor.window.orderBack(nil)
            try await delay(700)
            guard model.player.currentItem?.status == .readyToPlay, model.hasCamera, model.recipe.points.count == 4
            else {
                throw FastTimeError("Sample did not load: \(model.errorText ?? "no player error")")
            }
            try snapshot(editor.window, to: folder.appendingPathComponent("Mac-player.png"))
            if CommandLine.arguments.contains("--own-window") {
                try await checkPlayerCapture(editor, folder: folder)
            }
            model.playPause()
            try await delay(570)
            model.pause()
            guard model.player.currentTime().seconds > 0.10 else { throw FastTimeError("Demo playback stalled") }
            if model.waveform.isEmpty { throw FastTimeError("Audio overview unavailable") }
            let loadedItem = model.player.currentItem
            model.select(model.recipe.points[1])
            model.removeSelected()
            try await delay(320)
            guard model.recipe.points.count == 3, model.player.currentItem === loadedItem,
                let instruction = loadedItem?.videoComposition?.instructions.first as? StudioInstruction,
                instruction.edits.points.count == 3
            else { throw FastTimeError("Zoom removal and preview refresh") }
            model.undo()
            model.seek(4.25)
            model.adding = true
            model.addPoint(CGPoint(x: 0.15, y: 0.45))
            var edits = model.recipe
            edits.cameraPosition = .topLeft
            edits.mirrorCamera = false
            model.update(edits)
            model.trim(start: 0.25, end: 1.75)
            try await delay(350)
            let result = try EditRecipe.load(from: project.files)
            guard result?.points.count == 5, result?.cameraPosition == .topLeft, result?.trimEnd == 1.75 else {
                throw FastTimeError("Saved edit state")
            }
            model.export(to: project.files.movie)
            guard model.errorText?.hasPrefix("Choose a different filename") == true else {
                throw FastTimeError("Original overwrite protection")
            }
            model.errorText = nil
            let copy = file.deletingLastPathComponent().appendingPathComponent("Cut.mp4")
            model.export(to: copy)
            let end = hostTime() + 30
            while model.exportProgress != nil && hostTime() < end { try await delay(100) }
            guard model.exported == copy, model.errorText == nil else {
                throw FastTimeError("Export: \(model.errorText ?? "no file")")
            }
            let exported = try await AVURLAsset(url: copy).load(.duration)
            guard abs(exported.seconds - 1.5) < 0.04 else { throw FastTimeError("Trim inaccurate") }
            print("Playback and export verified. Waveform has \(model.waveform.count) samples.")
            let keys = RecordingKeys()
            keys.install { _ in }
            print("Available recording shortcuts: \(keys.pauseHint) \(keys.stopHint)")
            keys.uninstall()
            editor.window.close()
            print("Native UI smoke test passed.")
            exit(0)
        } catch {
            print("Smoke test failed: \(error)")
            exit(1)
        }
    }

    private func delay(_ ms: UInt64) async throws { try await Task.sleep(nanoseconds: ms * 1_000_000) }
    private func checkSyntheticPreview(_ deck: RecorderWindow, file: URL) async throws {
        let camera = AVURLAsset(url: TakeFiles(movie: file).camera)
        let reader = try AVAssetReader(asset: camera)
        guard let track = try await camera.loadTracks(withMediaType: .video).first else {
            throw FastTimeError("No sample webcam track")
        }
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            ])
        reader.add(output)
        guard reader.startReading(), let sample = output.copyNextSampleBuffer() else {
            throw FastTimeError("Cannot decode preview frame")
        }
        reader.cancelReading()
        var frame: CMSampleBuffer?
        var timing = CMSampleTimingInfo(
            duration: videoTime(0.04), presentationTimeStamp: videoTime(hostTime()), decodeTimeStamp: .invalid)
        let status = CMSampleBufferCreateCopyWithNewTiming(
            allocator: nil, sampleBuffer: sample, sampleTimingEntryCount: 1,
            sampleTimingArray: &timing, sampleBufferOut: &frame)
        guard status == noErr, let frame else { throw FastTimeError("Preview timing") }
        deck.send([
            "phase": "recording", "elapsed": 63.1, "armed": ["system": true, "mic": true],
            "levels": AudioLevel(system: 0.65, mic: 0.4, wave: [0, 0.2, 0]).dictionary,
        ])
        deck.showWebcam(true)
        deck.preview.sampleBufferRenderer.enqueue(frame)
        try await delay(400)
        try await checkJS(
            "document.querySelectorAll('#system .lit').length===16 && document.querySelector('#clock').getAttribute('aria-label')==='00:01:03'",
            "Meter and timer")
        guard deck.preview.isReadyForDisplay else { throw FastTimeError("Missing synthetic camera preview") }
        deck.showWebcam(false)
        deck.preview.sampleBufferRenderer.flush()
        deck.send(["phase": "idle", "elapsed": 0.0])
        print("Preview monitor displayed a synthetic webcam frame.")
    }
    private func click(_ id: String) async throws {
        _ = try await recorder.deck.web.evaluateJavaScript("document.getElementById('\(id)').click()")
        try await delay(130)
    }
    private func checkJS(_ condition: String, _ label: String) async throws {
        let result = try await recorder.deck.web.evaluateJavaScript(condition)
        if result as? Bool != true { throw FastTimeError("UI assertion failed: " + label) }
        print("Passed: " + label)
    }
    private func save(_ image: NSImage, at url: URL) throws {
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
            let png = bitmap.representation(using: .png, properties: [:])
        else { throw FastTimeError("Snapshot failed") }
        try png.write(to: url)
    }
    private func snapshot(_ window: NSWindow, to url: URL) throws {
        guard let view = window.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else {
            throw FastTimeError("No window content")
        }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])?.write(to: url)
    }
}

extension Application {
    /// Restrict this integration check to the synthetic player's own window.
    /// Never fall back to a display, microphone, webcam or a system-wide query.
    func checkPlayerCapture(_ editor: PlayerWindowController, folder: URL) async throws {
        let content = try await SCShareableContent.currentProcess
        guard
            let own = content.windows.first(where: {
                $0.owningApplication?.processID == getpid() && $0.windowID == CGWindowID(editor.window.windowNumber)
            })
        else { throw FastTimeError("Our test player window was unavailable.") }
        let target = CaptureTarget.window(own)
        var options = CaptureOptions()
        options.showsCursor = false
        options.fps = 30
        options.resolution = "Native"
        let testAudio = CommandLine.arguments.contains("--own-audio")
        let inputs = Inputs(system: testAudio, mic: false, camera: false, clickZoom: false)
        let plan = try target.makePlan(content: content, options: options, inputs: inputs)
        if testAudio {
            guard #available(macOS 15.2, *), plan.filter.includedWindows.count == 1,
                plan.filter.includedWindows.first?.owningApplication?.processID == getpid()
            else {
                throw FastTimeError("The test filter must contain only the demo player.")
            }
            // The fixture has a quiet 523 Hz chime at 1.25s. Read only this
            // process's audio, never a display mix. Don't alter system volume.
            plan.config.excludesCurrentProcessAudio = false
            editor.model.setVolume(0.06)
        }
        let movie = try TakeFiles.next(in: folder.appendingPathComponent("Self-test", isDirectory: true))
        let recorder = try RecordingSession(plan: plan, inputs: inputs, options: options, files: movie) { error in
            print("Unexpected self-test stop: \(error.localizedDescription)")
        }
        try await recorder.start()
        try await delay(240)
        editor.model.playPause()
        try await delay(480)
        recorder.setPaused(true)
        try await delay(280)
        recorder.setPaused(false)
        for _ in 0..<10 {
            recorder.tick { _ in }
            try await delay(100)
        }
        editor.model.pause()
        editor.model.setVolume(0)
        let result = try await recorder.stop()
        let asset = AVURLAsset(url: result.files.movie)
        let duration = try await asset.load(.duration)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        guard audio.count == (testAudio ? 1 : 0), abs(duration.seconds - 1.72) < 0.6 else {
            throw FastTimeError("Unexpected self-test duration or audio")
        }
        if testAudio {
            guard result.warnings.isEmpty else { throw FastTimeError(result.warnings.joined(separator: " ")) }
            let overview = await AudioOverview.read(try await MovieProject.open(result.files.movie))
            guard (overview.max() ?? 0) > 0.05 else { throw FastTimeError("The app's chime was missing") }
            print("Captured this app’s chime: " + movie.movie.path)
        }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = videoTime(0.1)
        for (name, t) in [("Player", 0.4), ("Player-zoom", 1.46)] {
            let (image, _) = try await generator.image(at: videoTime(t))
            let bitmap = NSBitmapImageRep(cgImage: image)
            try bitmap.representation(using: .png, properties: [:])?.write(
                to: folder.appendingPathComponent(name + ".png"))
        }
        print("Self-capture verified at \(plan.size) for \(duration.seconds) seconds")
    }
}
