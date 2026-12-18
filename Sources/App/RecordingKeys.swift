import AppKit
import Carbon.HIToolbox

/// Only register two specific shortcuts while capturing. No key event
/// monitoring, keyboard logs or Accessibility permission are needed.
@MainActor final class RecordingKeys {
    enum Action: UInt32 {
        case pause = 1
        case stop = 2
    }
    private static let signature: OSType = 0x4654_5331  // FTS1
    private var handler: EventHandlerRef?
    private var keys: [Action: EventHotKeyRef] = [:]
    private var callback: ((Action) -> Void)?

    var pauseHint: String { keys[.pause] == nil ? "" : "    ⌃⌥⌘P" }
    var stopHint: String { keys[.stop] == nil ? "" : "    ⌃⌥⌘R" }

    func install(_ action: @escaping (Action) -> Void) {
        uninstall()
        callback = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var command = EventHotKeyID()
                let result = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &command)
                guard result == noErr else { return OSStatus(eventNotHandledErr) }
                let owner = Unmanaged<RecordingKeys>.fromOpaque(context).takeUnretainedValue()
                return MainActor.assumeIsolated {
                    guard command.signature == RecordingKeys.signature, let kind = Action(rawValue: command.id)
                    else {
                        return OSStatus(eventNotHandledErr)
                    }
                    owner.callback?(kind)
                    return noErr
                }
            }, 1, &spec, context, &handler)
        guard status == noErr else { return }
        let modifiers = UInt32(controlKey | optionKey | cmdKey)
        for (kind, keyCode) in [(Action.pause, kVK_ANSI_P), (Action.stop, kVK_ANSI_R)] {
            let id = EventHotKeyID(signature: Self.signature, id: kind.rawValue)
            var key: EventHotKeyRef?
            if RegisterEventHotKey(UInt32(keyCode), modifiers, id, GetApplicationEventTarget(), 0, &key) == noErr {
                keys[kind] = key
            }
        }
    }

    func uninstall() {
        for key in keys.values { UnregisterEventHotKey(key) }
        keys.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
        callback = nil
    }
}
