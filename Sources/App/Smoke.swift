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
            try await setVolume("system", percent: 30)
            try await setVolume("mic", percent: 85)
            try await checkJS(
                "!state.mic && document.querySelector('#systemPercent').textContent === '30%' && document.querySelector('#micPercent').textContent === '85%'",
                "Independent faders leave the mic off")
            guard let data = recorder.preferences.data(forKey: "options"),
                let levels = try? JSONDecoder().decode(CaptureOptions.self, from: data),
                levels.systemVolume == 30, levels.micVolume == 85
            else { throw FastTimeError("Recording volumes did not persist") }
            try await click("mic")
            try await checkJS(
                "document.querySelector('#mic').getAttribute('aria-checked')==='true'", "Microphone toggle")
            try await click("camera")
            try await click("clickZoom")
            try await checkJS(
                "state.config.systemVolume === 30 && state.config.micVolume === 85", "Remember recording levels")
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
            try await checkJS(
                "document.querySelectorAll('[data-setting]').length===11 && !state.config.includeFastTime && !state.config.keepSeparateAudio && panel.scrollHeight <= panel.clientHeight+2",
                "Capture options")
            try await clickSetting("keepSeparateAudio")
            try await clickSetting("includeFastTime")
            try await checkJS(
                "state.config.includeFastTime && !state.webcamPreview", "Keep camera out of the screen movie")
            guard let saved = recorder.preferences.data(forKey: "options"),
                let settings = try? JSONDecoder().decode(CaptureOptions.self, from: saved),
                settings.includeFastTime, settings.keepSeparateAudio
            else { throw FastTimeError("Recording opt-ins were not saved") }
            try await click("dismiss")
            try await click("display")
            try await checkJS("document.querySelector('[data-setting=includeFastTime]').checked", "Display switch")
            try await clickSetting("includeFastTime")
            try await checkJS("!state.config.includeFastTime && state.webcamPreview", "Restore normal capture")
            try await click("dismiss")
            try await click("record")
            try await checkJS("state.phase==='idle'", "Capture disabled in test")
            let file = try Library.copyExample(to: folder)
            try await checkSyntheticPreview(deck, file: file)
            try await selectOwnWindow(deck.window)
            try await checkJS(
                "!state.config.includeFastTime && !state.webcamPreview", "Explicit recorder selection")
            if CommandLine.arguments.contains("--own-window") {
                try await checkRecorderCapture(folder: folder)
            }
            deck.window.orderOut(nil)
            let project = try await MovieProject.open(file)
            let editor = PlayerWindowController(project, skin: "rewind")
            let model = editor.model
            model.setVolume(0)
            editor.window.orderBack(nil)
            try await delay(700)
            guard model.player.currentItem?.status == .readyToPlay, model.hasCamera, model.recipe.points.count == 4,
                model.player.currentItem?.audioMix?.inputParameters.count == 2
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
            model.recordedVolume(\.system).wrappedValue = 0.3
            guard model.recipe.audio == RecordedLevels(system: 0.3, mic: 1), model.player.currentItem === loadedItem
            else { throw FastTimeError("Adjust the system level without interrupting playback") }
            model.undo()
            guard model.recipe.audio == RecordedLevels() else { throw FastTimeError("Undo audio edit") }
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
            edits.audio?.system = 0.3
            model.update(edits)
            model.trim(start: 0.25, end: 1.75)
            try await delay(350)
            let result = try EditRecipe.load(from: project.files)
            guard result?.points.count == 5, result?.cameraPosition == .topLeft, result?.trimEnd == 1.75,
                result?.audio == RecordedLevels(system: 0.3, mic: 1)
            else {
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
            if CommandLine.arguments.contains("--own-window") && CommandLine.arguments.contains("--editor-frames") {
                try await editorFrames(editor, in: folder.appendingPathComponent("editor-frames"))
            }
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
    private func clickSetting(_ name: String) async throws {
        _ = try await recorder.deck.web.evaluateJavaScript(
            "document.querySelector('[data-setting=\(name)]').click()")
        try await delay(130)
    }
    private func setVolume(_ key: String, percent: Int) async throws {
        _ = try await recorder.deck.web.evaluateJavaScript(
            """
            (() => {
                const slider = document.getElementById('\(key)Volume');
                slider.value = \(percent);
                slider.dispatchEvent(new Event('input'));
            })()
            """)
        try await delay(100)
    }
    private func selectOwnWindow(_ window: NSWindow) async throws {
        try await click("window")
        let number = window.windowNumber
        let selector = "document.querySelector('[data-window=\"\(number)\"]')"
        try await checkJS("!!" + selector, "Window picker lists " + window.title)
        _ = try await recorder.deck.web.evaluateJavaScript(selector + ".click()")
        try await delay(130)
        guard recorder.source.isFastTimeWindow, Int(recorder.source.id) == number else {
            throw FastTimeError("Window picker selected the wrong target")
        }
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
    /// Input for the short walkthrough. Take stills of the actual editor at
    /// each slider position using only the window containing the test fixture.
    private func editorFrames(_ editor: PlayerWindowController, in folder: URL) async throws {
        let model = editor.model
        model.pause()
        editor.window.setContentSize(CGSize(width: 1160, height: 716))
        model.update(model.project.initial)
        model.setVolume(1)
        model.seek(9)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await delay(500)
        let content = try await SCShareableContent.currentProcess
        let id = CGWindowID(editor.window.windowNumber)
        guard
            let window = content.windows.first(where: {
                $0.windowID == id && $0.owningApplication?.processID == getpid()
            })
        else { throw FastTimeError("Missing demo window") }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let configuration = SCStreamConfiguration()
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        configuration.width = Int(window.frame.width * 2)
        configuration.height = Int(window.frame.height * 2)
        func frame(_ name: String) async throws {
            for attempt in 0...3 {
                let image: CGImage
                do {
                    image = try await SCScreenshotManager.captureImage(
                        contentFilter: filter, configuration: configuration)
                } catch {
                    // WindowServer can still be releasing the preceding frame.
                    guard attempt < 3 else { throw error }
                    try await delay(320)
                    continue
                }
                guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
                else { throw FastTimeError("Unable to save demo frame") }
                try png.write(to: folder.appendingPathComponent(name + ".png"))
                return
            }
        }
        for percent in stride(from: 100, through: 30, by: -2) {
            model.recordedVolume(\.system).wrappedValue = Double(percent) / 100
            try await delay(80)
            try await frame("volume-\(percent)")
        }
        for percent in 26...39 {
            model.binding(\.cameraSize, combine: true).wrappedValue = Double(percent) / 100
            try await delay(290)
            try await frame("size-\(percent)")
        }
        let copy = folder.appendingPathComponent("Edited.mp4")
        model.export(to: copy)
        let limit = hostTime() + 30
        while model.exportProgress != nil && hostTime() < limit { try await delay(100) }
        guard model.exported == copy else { throw FastTimeError(model.errorText ?? "Demo edit export") }
        print("Saved editor frames and edited movie to " + folder.path)
    }

    /// Exercise the actual record and stop buttons on the recorder itself.
    /// Keep this check isolated from all other apps, devices and displays.
    private func checkRecorderCapture(folder: URL) async throws {
        let deck = recorder.deck
        let library = recorder.library
        let previousOpen = library.open
        let previousFolder = library.folder
        defer {
            recorder.access = .disabled
            library.open = previousOpen
            library.folder = previousFolder
        }
        library.folder = folder.appendingPathComponent("Self-test", isDirectory: true)
        var saved: URL?
        library.open = { saved = $0 }
        for key in ["system", "mic", "camera"] { recorder.handle("input", ["key": key, "value": false]) }
        var options = CaptureOptions()
        options.countdown = 0
        options.showsCursor = false
        options.fps = 30
        let config = try JSONSerialization.jsonObject(with: JSONEncoder().encode(options))
        recorder.handle("configure", ["config": config])
        recorder.setSkin("rewind")
        recorder.access = .recorderOnly
        try await click("record")
        let startLimit = hostTime() + 10
        while recorder.phase == .preparing && hostTime() < startLimit { try await delay(50) }
        guard recorder.phase == .recording else {
            let detail = try await deck.web.evaluateJavaScript("document.querySelector('#panelBody').innerText")
            throw FastTimeError("Recorder could not capture itself. \(detail ?? "")")
        }
        try await delay(450)
        // Send one synthetic click to the timer through this app's local event
        // monitor. The pointer and other applications are untouched.
        for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard
                let event = NSEvent.mouseEvent(
                    with: kind, location: NSPoint(x: 320, y: 365), modifierFlags: [], timestamp: hostTime(),
                    windowNumber: deck.window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
                )
            else { throw FastTimeError("Could not construct a local click") }
            NSApp.sendEvent(event)
        }
        try await delay(1050)
        for skin in ["pocket", "signal", "lagoon"] {
            recorder.setSkin(skin)
            try await delay(1500)
        }
        try await click("record")
        let stopLimit = hostTime() + 10
        while recorder.phase == .saving && hostTime() < stopLimit { try await delay(50) }
        guard let saved, recorder.phase == .idle else { throw FastTimeError("Recorder self-capture failed") }
        let files = TakeFiles(movie: saved)
        let edits = try EditRecipe.load(from: files)
        guard let point = edits?.points.first, abs(point.x - 0.64) < 0.01, abs(point.y - 0.27) < 0.01 else {
            throw FastTimeError("Missing or misplaced recorder click: \(String(describing: edits?.points))")
        }
        let movie = AVURLAsset(url: saved)
        let length = try await movie.load(.duration)
        let audio = try await movie.loadTracks(withMediaType: .audio)
        guard length.seconds >= 5.9, audio.isEmpty, !FileManager.default.fileExists(atPath: files.camera.path)
        else { throw FastTimeError("Unexpected recorder self-capture tracks or duration") }
        let frames = AVAssetImageGenerator(asset: movie)
        frames.requestedTimeToleranceBefore = videoTime(0.2)
        frames.requestedTimeToleranceAfter = videoTime(0.2)
        var colors = [NSColor]()
        for (i, skin) in Recorder.skins.enumerated() {
            let (image, _) = try await frames.image(at: videoTime(0.9 + Double(i) * 1.5))
            let bitmap = NSBitmapImageRep(cgImage: image)
            guard image.width == image.height,
                let color = bitmap.colorAt(x: image.width / 4, y: image.height / 20)?.usingColorSpace(.sRGB)
            else { throw FastTimeError("Could not decode a recorder frame") }
            colors.append(color)
            try bitmap.representation(using: .png, properties: [:])?.write(
                to: folder.appendingPathComponent("Captured-\(skin).png"))
        }
        guard colors[0].redComponent > 0.75, colors[1].blueComponent > colors[1].greenComponent,
            colors[2].redComponent < 0.45, colors[3].blueComponent > 0.8
        else { throw FastTimeError("Missing skin change in the recorded video: \(colors)") }
        print("Captured the recorder switching through all four skins with a local zoom point: " + saved.path)
    }

    /// Restrict this integration check to the synthetic player's own window.
    /// Never fall back to a display, microphone, webcam or a system-wide query.
    func checkPlayerCapture(_ editor: PlayerWindowController, folder: URL) async throws {
        recorder.deck.window.orderBack(nil)
        try await selectOwnWindow(editor.window)
        recorder.deck.window.orderOut(nil)
        let target = recorder.source
        let content = try await SCShareableContent.currentProcess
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
            guard plan.config.capturesAudio, !plan.config.excludesCurrentProcessAudio else {
                throw FastTimeError("FastTime playback audio was excluded")
            }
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
