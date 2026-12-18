import AVFoundation
import AppKit
import SwiftUI

@MainActor final class PlayerWindowController: NSObject, NSWindowDelegate {
    let window: NSWindow
    let model: PlayerModel
    var onClose: (() -> Void)?

    init(_ project: MovieProject, skin: String) {
        model = PlayerModel(project, skin: skin)
        let width: CGFloat = model.inspector ? 1160 : 940
        let host = NSHostingController(rootView: PlayerView(model: model))
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 716),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.delegate = self
        model.window = window
        window.contentViewController = host
        window.appearance = NSAppearance(named: .darkAqua)
        window.title = project.files.movie.lastPathComponent
        window.representedURL = project.files.movie
        window.contentMinSize = CGSize(width: 845, height: 470)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1280, height: 850)
        window.setContentSize(CGSize(width: min(width, screen.width - 54), height: min(716, screen.height - 65)))
        window.center()
    }

    func show() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if model.exportProgress != nil {
            model.errorText = "Wait for the export or cancel it before closing the window."
            return false
        }
        return true
    }
    func windowWillClose(_ notification: Notification) {
        model.close()
        onClose?()
    }
}

@main @MainActor final class Application: NSObject, NSApplicationDelegate {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let application = Application()
        app.delegate = application
        withExtendedLifetime(application) { app.run() }
    }

    private(set) var recorder: Recorder!
    private var players: [URL: PlayerWindowController] = [:]
    private var pending: [URL] = []
    private var keyboard: Any?
    private var recordItem: NSMenuItem!
    private var pauseItem: NSMenuItem!
    private var compactItem: NSMenuItem!
    private var skinItems: [NSMenuItem] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let testing = CommandLine.arguments.contains("--smoke")
        let defaults = testing ? UserDefaults(suiteName: "local.fasttime.test.\(UUID().uuidString)")! : .standard
        recorder = Recorder(defaults: defaults)
        recorder.access = testing ? .disabled : .normal
        recorder.library.open = { [weak self] url in self?.play(url) }
        recorder.changed = { [weak self] in self?.reflect() }
        menus()
        reflect()
        observeKeys()
        if testing {
            Task { await smoke() }
        } else if pending.isEmpty {
            recorder.present()
        } else {
            pending.forEach(play)
            pending = []
        }
    }

    func application(_ sender: NSApplication, open urls: [URL]) {
        if recorder == nil { pending.append(contentsOf: urls) } else { urls.forEach(play) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        recorder.present()
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if let exporting = players.values.first(where: { $0.model.exportProgress != nil }) {
            exporting.show()
            exporting.model.errorText = "Wait for the export or cancel it before quitting FastTime."
            return .terminateCancel
        }
        if recorder.phase != .idle {
            recorder.finishForQuit()
            return .terminateLater
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let keyboard { NSEvent.removeMonitor(keyboard) }
        for editor in players.values { editor.model.close() }
    }

    private var current: PlayerModel? {
        let active = NSApp.keyWindow
        return players.values.first { $0.window === active }?.model
    }

    func play(_ url: URL) {
        guard url.isFileURL else { return }
        if let player = players[url] {
            player.show()
            return
        }
        Task { [self] in
            do {
                let project = try await MovieProject.open(url)
                if let player = players[url] {
                    player.show()
                    return
                }
                let editor = PlayerWindowController(project, skin: recorder.skin)
                players[url] = editor
                editor.onClose = { [weak self] in self?.players[url] = nil }
                editor.show()
            } catch {
                recorder.problem("Couldn’t open " + url.lastPathComponent, detail: error.localizedDescription)
            }
        }
    }

    private func observeKeys() {
        keyboard = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let model = self.current, NSApp.keyWindow?.attachedSheet == nil else { return event }
            let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if modifiers == .command && event.charactersIgnoringModifiers == "z" {
                model.undo()
                return nil
            }
            guard modifiers.isEmpty else { return event }
            switch event.keyCode {
            case 49: model.playPause()
            case 123: model.seek(model.time - 5)
            case 124: model.seek(model.time + 5)
            case 51 where model.selected != nil: model.removeSelected()
            case 53 where model.adding: model.adding = false
            default: return event
            }
            return nil
        }
    }

    @objc private func showRecorder() { recorder.present() }
    @objc private func openFile() { recorder.library.openFile() }
    @objc private func example() { recorder.library.example() }
    @objc private func recordings() { recorder.recordings() }
    @objc private func settings() { recorder.settings() }
    @objc private func record() { recorder.toggle() }
    @objc private func pause() { recorder.pause() }
    @objc private func compact() {
        recorder.present()
        recorder.handle("compact", ["value": !recorder.deck.compact])
    }
    @objc private func changeSkin(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        recorder.setSkin(key)
    }

    private func reflect() {
        let phase = recorder.phase
        recordItem.title =
            phase.active ? "Stop & Save" : phase == .countdown ? "Cancel Countdown" : "Start Recording"
        recordItem.isEnabled = phase.active || phase == .idle || phase == .countdown
        pauseItem.title = phase == .paused ? "Resume Recording" : "Pause Recording"
        pauseItem.isEnabled = phase.active
        compactItem.state = recorder.deck.compact ? .on : .off
        for item in skinItems { item.state = item.representedObject as? String == recorder.skin ? .on : .off }
    }

    private func menus() {
        let main = NSMenu()
        func section(_ title: String) -> NSMenu {
            let item = main.addItem(withTitle: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            item.submenu = menu
            return menu
        }
        @discardableResult
        func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String = "", target: AnyObject? = nil)
            -> NSMenuItem
        {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.target = target
            return item
        }
        let app = section("FastTime")
        add(app, "About FastTime", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        app.addItem(.separator())
        add(app, "Recording Settings…", #selector(settings), ",", target: self)
        app.addItem(.separator())
        add(app, "Hide FastTime", #selector(NSApplication.hide(_:)), "h")
        add(app, "Quit FastTime", #selector(NSApplication.terminate(_:)), "q")
        let file = section("File")
        add(file, "Open File…", #selector(openFile), "o", target: self)
        add(file, "Recordings", #selector(recordings), "l", target: self)
        add(file, "Try the Demo", #selector(example), target: self)
        file.addItem(.separator())
        add(file, "Close Window", #selector(NSWindow.performClose(_:)), "w")
        let capture = section("Record")
        capture.autoenablesItems = false
        recordItem = add(capture, "Start Recording", #selector(record), "r", target: self)
        pauseItem = add(capture, "Pause Recording", #selector(pause), "p", target: self)
        let view = section("View")
        add(view, "Show Recorder", #selector(showRecorder), "1", target: self)
        compactItem = add(view, "Compact Recorder", #selector(compact), "2", target: self)
        view.addItem(.separator())
        for style in Recorder.skins {
            let entry = add(view, style.capitalized, #selector(changeSkin(_:)), target: self)
            entry.representedObject = style
            skinItems.append(entry)
        }
        let window = section("Window")
        add(window, "Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")
        add(window, "Bring All to Front", #selector(NSApplication.arrangeInFront(_:)))
        NSApp.windowsMenu = window
        NSApp.mainMenu = main
    }
}
