import AppKit

/// A separate transparent overlay on each monitor keeps the selected source
/// rectangle in that monitor's local points, including non-Retina displays.
@MainActor final class AreaPicker {
    private var overlays: [NSWindow] = []
    private var completion: ((CaptureTarget?) -> Void)?

    func choose(_ completion: @escaping (CaptureTarget?) -> Void) {
        self.completion = completion
        for screen in NSScreen.screens {
            let panel = OverlayWindow(
                contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false
            panel.level = .screenSaver
            panel.isReleasedWhenClosed = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            let view = RegionView(frame: CGRect(origin: .zero, size: screen.frame.size))
            let id = screen.captureID
            view.selected = { [weak self] rect in self?.end(rect.map { .area(id, region: $0) }) }
            panel.contentView = view
            panel.makeKeyAndOrderFront(nil)
            panel.makeFirstResponder(view)
            overlays.append(panel)
        }
        if overlays.isEmpty { end(nil) }
    }

    func end(_ selection: CaptureTarget?) {
        guard let completion else { return }
        self.completion = nil
        for overlay in overlays { overlay.close() }
        overlays = []
        completion(selection)
    }
}

final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

private final class RegionView: NSView {
    var selected: ((CGRect?) -> Void)?
    private var start: CGPoint?
    private var rect = CGRect.zero
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { selected?(nil) }
    }
    override func rightMouseDown(with event: NSEvent) { selected?(nil) }
    override func mouseDown(with event: NSEvent) {
        start = convert(event.locationInWindow, from: nil)
        rect = .zero
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let p = convert(event.locationInWindow, from: nil)
        rect = CGRect(
            x: min(p.x, start.x), y: min(p.y, start.y), width: abs(p.x - start.x), height: abs(p.y - start.y)
        )
        .integral.intersection(bounds)
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        if rect.width >= 24 && rect.height >= 24 {
            selected?(rect)
        } else {
            rect = .zero
            start = nil
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.38).setFill()
        bounds.fill()
        if !rect.isEmpty {
            NSColor.clear.setFill()
            rect.fill(using: .copy)
            NSColor.white.setStroke()
            let stroke = NSBezierPath(rect: rect.insetBy(dx: -1, dy: -1))
            stroke.lineWidth = 2
            stroke.stroke()
        }
        let text =
            rect.isEmpty
            ? "Drag to select an area    ·    Esc to cancel"
            : "\(Int(rect.width)) × \(Int(rect.height))    ·    Release to select"
        let options: [NSAttributedString.Key: Any] = [
            .foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
        ]
        let size = text.size(withAttributes: options)
        let x = rect.isEmpty ? bounds.midX : rect.midX
        let origin = CGPoint(
            x: max(14, min(bounds.width - size.width - 14, x - size.width / 2)),
            y: rect.isEmpty ? bounds.midY - 8 : max(10, rect.minY - 40))
        NSColor.black.withAlphaComponent(0.8).setFill()
        NSBezierPath(
            roundedRect: CGRect(origin: origin, size: size).insetBy(dx: -13, dy: -8), xRadius: 10, yRadius: 10
        ).fill()
        text.draw(at: origin, withAttributes: options)
    }
}
