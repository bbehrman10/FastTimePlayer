import AVFoundation
import AppKit
import ScreenCaptureKit

struct CaptureTarget {
    private static let background = CGColor(gray: 0, alpha: 1)
    enum Mode: String { case display, window, area }
    let mode: Mode
    let id: UInt32
    var region: CGRect?
    var appPID: pid_t?
    var name: String
    var label: String

    var isFastTimeWindow: Bool { mode == .window && appPID == getpid() }

    // Selecting a single FastTime window is an explicit request to record
    // that window. The display preference must never widen a window capture.
    func includesFastTime(_ options: CaptureOptions) -> Bool {
        mode == .window ? isFastTimeWindow : options.includeFastTime
    }

    static func display(_ id: CGDirectDisplayID = CGMainDisplayID()) -> CaptureTarget {
        let screen = NSScreen.screens.first { $0.captureID == id }
        let number = NSScreen.screens.firstIndex { $0.captureID == id }.map { $0 + 1 } ?? 1
        return CaptureTarget(
            mode: .display, id: id, name: screen?.localizedName ?? "Main display",
            label: NSScreen.screens.count > 1 ? "Display \(number)" : "Display")
    }

    static func area(_ id: CGDirectDisplayID, region: CGRect) -> CaptureTarget {
        CaptureTarget(
            mode: .area, id: id, region: region, name: "Selected area on \(display(id).name)",
            label: "\(Int(region.width)) × \(Int(region.height))")
    }

    static func window(_ window: SCWindow) -> CaptureTarget {
        let app = window.owningApplication
        let label = app?.applicationName ?? "Window"
        let title = window.title.flatMap { $0.isEmpty ? nil : $0 } ?? label
        return CaptureTarget(
            mode: .window, id: window.windowID, appPID: app?.processID,
            name: title == label ? label : "\(label) — \(title)", label: label)
    }

    static func fastTimeWindow(id: CGWindowID, movie: String? = nil) -> CaptureTarget {
        let label = movie == nil ? "Recorder" : "Player"
        return CaptureTarget(
            mode: .window, id: id, appPID: getpid(),
            name: "FastTime " + label + (movie.map { " — " + $0 } ?? ""), label: label)
    }

    var dictionary: [String: Any] { ["mode": mode.rawValue, "id": String(id), "title": name, "label": label] }

    static func otherWindows(_ content: SCShareableContent) -> [SCWindow] {
        content.windows.filter {
            guard let app = $0.owningApplication else { return false }
            return app.processID != getpid() && !$0.frame.isEmpty && $0.isOnScreen && $0.windowLayer == 0
                && $0.frame.width >= 80 && $0.frame.height >= 60 && !app.applicationName.isEmpty
        }.sorted {
            ($0.owningApplication?.applicationName ?? "").localizedCaseInsensitiveCompare(
                $1.owningApplication?.applicationName ?? "") == .orderedAscending
        }
    }

    func makePlan(content: SCShareableContent, options: CaptureOptions, inputs: Inputs) throws -> CapturePlan {
        let filter: SCContentFilter
        let bounds: CGRect
        if mode == .window {
            guard
                let window = content.windows.first(where: {
                    $0.windowID == id && $0.owningApplication?.processID == appPID
                })
            else { throw FastTimeError("The selected window is no longer visible. Pick another window.") }
            filter = SCContentFilter(desktopIndependentWindow: window)
            bounds = window.frame
        } else {
            guard let display = content.displays.first(where: { $0.displayID == id }) else {
                throw FastTimeError("That display is no longer connected. Pick another display.")
            }
            let mine = content.applications.filter { $0.processID == getpid() }
            if includesFastTime(options) {
                filter = SCContentFilter(display: display, excludingWindows: [])
            } else if mine.isEmpty {
                let ownWindows = content.windows.filter { $0.owningApplication?.processID == getpid() }
                filter = SCContentFilter(display: display, excludingWindows: ownWindows)
            } else {
                filter = SCContentFilter(display: display, excludingApplications: mine, exceptingWindows: [])
            }
            let visible = CGRect(origin: .zero, size: display.frame.size)
            let rect = region ?? visible
            guard visible.contains(rect), rect.width >= 24, rect.height >= 24 else {
                throw FastTimeError("The display layout changed. Select the recording area again.")
            }
            bounds = rect.offsetBy(dx: display.frame.minX, dy: display.frame.minY)
        }
        let size = options.outputSize(for: bounds.size, scale: max(1, CGFloat(filter.pointPixelScale)))
        let config = SCStreamConfiguration()
        config.streamName = "FastTime"
        config.width = Int(size.width)
        config.height = Int(size.height)
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(options.fps))
        config.queueDepth = 6
        config.showsCursor = options.showsCursor
        config.showMouseClicks = options.showsCursor && options.clicks
        config.pixelFormat =
            config.showMouseClicks ? kCVPixelFormatType_32BGRA : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.colorSpaceName = CGColorSpace.itur_709
        if !config.showMouseClicks { config.colorMatrix = kCVImageBufferYCbCrMatrix_ITU_R_709_2 }
        config.scalesToFit = true
        config.preservesAspectRatio = true
        config.ignoreShadowsSingleWindow = true
        config.shouldBeOpaque = true
        config.backgroundColor = Self.background
        if let region { config.sourceRect = region }
        config.capturesAudio = inputs.system
        config.excludesCurrentProcessAudio = !includesFastTime(options)
        config.channelCount = 2
        config.sampleRate = audioRate
        config.captureMicrophone = inputs.mic
        if inputs.mic && !options.micDevice.isEmpty {
            guard AVCaptureDevice(uniqueID: options.micDevice) != nil else {
                throw FastTimeError("The selected microphone is missing. Choose another input in Settings.")
            }
            config.microphoneCaptureDeviceID = options.micDevice
        }
        return CapturePlan(target: self, filter: filter, config: config, size: size, bounds: bounds)
    }
}

extension NSScreen {
    var captureID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32) ?? 0
    }
}

struct CapturePlan {
    let target: CaptureTarget
    let filter: SCContentFilter
    let config: SCStreamConfiguration
    let size: CGSize
    let bounds: CGRect

    /// Convert a Quartz screen click into normalized video coordinates. A
    /// resized window may have padding around its aspect-fit image.
    static func normalized(_ point: CGPoint, in rect: CGRect, output: CGSize) -> CGPoint? {
        guard rect.contains(point), !rect.isEmpty, output.width > 0, output.height > 0 else { return nil }
        let s = min(output.width / rect.width, output.height / rect.height)
        return CGPoint(
            x: 0.5 + (point.x - rect.midX) * s / output.width, y: 0.5 + (point.y - rect.midY) * s / output.height)
    }

    /// AppKit sends our own clicks to a local monitor only. Use the actual
    /// destination window so a player click can never land in a recorder take.
    @MainActor func localPosition(of event: NSEvent) -> CGPoint? {
        guard let window = event.window else { return nil }
        let point = event.locationInWindow
        if target.mode == .window {
            guard target.isFastTimeWindow, window.windowNumber == Int(target.id) else { return nil }
            let frame = CGRect(origin: .zero, size: window.frame.size)
            return Self.normalized(CGPoint(x: point.x, y: frame.height - point.y), in: frame, output: size)
        }
        guard let main = NSScreen.screens.first else { return nil }
        let screen = window.convertPoint(toScreen: point)
        return Self.normalized(CGPoint(x: screen.x, y: main.frame.maxY - screen.y), in: bounds, output: size)
    }

    @MainActor func externalPosition(of event: NSEvent) -> CGPoint? {
        guard let point = event.cgEvent?.location else { return nil }
        var frame = bounds
        if target.mode == .window {
            guard let pid = target.appPID, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                let screens = NSScreen.screens.first
            else { return nil }
            let cocoa = CGPoint(x: point.x, y: screens.frame.maxY - point.y)
            let hit = NSWindow.windowNumber(at: cocoa, belowWindowWithWindowNumber: 0)
            guard hit == Int(target.id),
                let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, target.id) as? [[String: Any]],
                let data = info.first?[kCGWindowBounds as String] as? [String: Any],
                let live = CGRect(dictionaryRepresentation: data as CFDictionary)
            else { return nil }
            frame = live
        }
        return Self.normalized(point, in: frame, output: size)
    }
}
