import AVFoundation
import AppKit
import WebKit

final class DeckWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func performClose(_ sender: Any?) { orderOut(sender) }
}

private final class DragStrip: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
}

/// The same bundled, offline controls drive the native window and the interactive
/// skin board. Only the main, local document can call the recorder bridge.
@MainActor final class RecorderWindow: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    let window: DeckWindow
    let web: WKWebView
    private let previewView = NSView(frame: NSRect(x: 70, y: 317, width: 112, height: 112))
    let preview = AVSampleBufferDisplayLayer()
    private var hasOverlay = false
    private var previewActive = false
    private let page: URL
    var action: ((String, [String: Any]) -> Void)?
    private(set) var ready = false
    private(set) var compact = false

    override init() {
        let folder = Bundle.main.resourceURL!.appendingPathComponent("UI", isDirectory: true)
        page = folder.appendingPathComponent("index.html")
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let frame = NSRect(x: 0, y: 0, width: 500, height: 500)
        web = WKWebView(frame: frame, configuration: config)
        window = DeckWindow(
            contentRect: frame, styleMask: [.borderless, .miniaturizable],
            backing: .buffered, defer: false)
        super.init()
        window.title = "FastTime"
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.tabbingMode = .disallowed
        window.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        let root = NSView(frame: frame)
        window.contentView = root
        web.setValue(false, forKey: "drawsBackground")
        web.underPageBackgroundColor = .clear
        web.autoresizingMask = [.width, .height]
        web.navigationDelegate = self
        web.configuration.userContentController.add(self, name: "fastTime")
        root.addSubview(web)
        previewView.wantsLayer = true
        previewView.isHidden = true
        previewView.autoresizingMask = [.minYMargin]
        preview.frame = previewView.bounds
        preview.cornerRadius = 56
        preview.masksToBounds = true
        preview.borderWidth = 2
        preview.borderColor = NSColor.white.withAlphaComponent(0.88).cgColor
        preview.backgroundColor = NSColor.black.cgColor
        preview.videoGravity = .resizeAspectFill
        preview.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1))
        previewView.layer?.addSublayer(preview)
        root.addSubview(previewView)
        let drag = DragStrip(frame: NSRect(x: 85, y: 454, width: 320, height: 46))
        drag.autoresizingMask = [.minYMargin]
        root.addSubview(drag)
        window.center()
        window.setFrameAutosaveName("FastTimeRecorder")
        web.loadFileURL(page, allowingReadAccessTo: folder)
    }

    func show() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func setCompact(_ value: Bool) {
        let height: CGFloat = value ? 146 : 500
        compact = value
        var rect = window.frame
        rect.origin.y = rect.maxY - height
        rect.size = CGSize(width: 500, height: height)
        if let visible = window.screen?.visibleFrame {
            rect.origin.y = max(visible.minY, min(rect.minY, visible.maxY - height))
            rect.origin.x = max(visible.minX, min(rect.minX, visible.maxX - rect.width))
        }
        window.setFrame(rect, display: true)
        window.level = value ? .floating : .normal
        window.invalidateShadow()
        refreshPreview()
    }

    private func refreshPreview() { previewView.isHidden = !previewActive || compact || hasOverlay }

    func showWebcam(_ enabled: Bool) {
        previewActive = enabled
        refreshPreview()
    }

    func send(_ message: [String: Any]) {
        guard ready else { return }
        web.callAsyncJavaScript(
            "window.FastTime.receive(update)", arguments: ["update": message],
            in: nil, in: .page, completionHandler: nil)
    }

    func userContentController(
        _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
    ) {
        guard message.frameInfo.isMainFrame, message.webView === web,
            message.frameInfo.request.url?.standardizedFileURL == page.standardizedFileURL,
            let data = message.body as? [String: Any], let name = data["action"] as? String
        else { return }
        if name == "ready" {
            ready = true
            setCompact(compact)
        }
        if name == "overlay" {
            hasOverlay = data["value"] as? Bool ?? false
            refreshPreview()
            return
        }
        action?(name, data)
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        let url = navigationAction.request.url
        decisionHandler(
            url?.standardizedFileURL == page.standardizedFileURL
                && navigationAction.targetFrame?.isMainFrame == true ? .allow : .cancel)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        ready = false
        hasOverlay = false
        webView.reload()
    }
}
