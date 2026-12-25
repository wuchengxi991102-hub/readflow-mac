import AppKit
import Carbon
import Foundation

/// Global hotkey manager strictly scoped to the physical LEFT Option key.
/// Uses Carbon RegisterEventHotKey permanently so it works WITHOUT Accessibility
/// or Input Monitoring permissions, and NEVER intercepts holding Right Option alone (闪电说).
final class LeftOptionHotKeyManager {
    static let signature: OSType = 0x5246_4C57 // "RFLW"

    var onPlayPause: (() -> Void)?
    var onSpeedDelta: ((Double) -> Void)?
    var onPrev: (() -> Void)?
    var onNext: (() -> Void)?
    var onSelectZone: (() -> Void)?

    private var eventHandlerRef: EventHandlerRef?
    private var registeredRefs: [EventHotKeyRef] = []

    private static weak var sharedInstance: LeftOptionHotKeyManager?

    /// Strictly checks that physical LEFT Option is pressed and RIGHT Option is not,
    /// while ignoring Caps Lock / NumLock / Fn so Chinese/English switching never breaks shortcuts.
    static func isPureLeftOption(_ flags: NSEvent.ModifierFlags) -> Bool {
        let mainMods = flags.intersection([.command, .control, .option, .shift])
        guard mainMods == [.option] else { return false }

        let leftPhys = CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_Option))
        let rightPhys = CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_RightOption))
        if leftPhys || rightPhys {
            return leftPhys && !rightPhys
        }

        let raw = flags.rawValue
        let leftDown = (raw & UInt(NX_DEVICELALTKEYMASK)) != 0
        let rightDown = (raw & UInt(NX_DEVICERALTKEYMASK)) != 0
        return leftDown && !rightDown
    }

    static func isPhysicalLeftOptionOnlyDown() -> Bool {
        let leftPhys = CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_Option))
        let rightPhys = CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_RightOption))
        return leftPhys && !rightPhys
    }

    func start() {
        stop()
        LeftOptionHotKeyManager.sharedInstance = self

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, _ -> OSStatus in
                guard let event, let mgr = LeftOptionHotKeyManager.sharedInstance else {
                    return noErr
                }
                var hotKeyID = EventHotKeyID()
                let err = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard err == noErr, hotKeyID.signature == LeftOptionHotKeyManager.signature else {
                    return noErr
                }
                // Hardware check: strictly require physical Left Option (never Right Option).
                guard LeftOptionHotKeyManager.isPhysicalLeftOptionOnlyDown() else {
                    return noErr
                }
                let actionID = hotKeyID.id
                DispatchQueue.main.async {
                    mgr.dispatch(id: actionID)
                }
                return noErr
            },
            1,
            &eventType,
            nil,
            &eventHandlerRef
        )
        _ = status

        let bindings: [(UInt32, UInt32)] = [
            (1, UInt32(kVK_Space)),
            (2, UInt32(kVK_UpArrow)),
            (3, UInt32(kVK_DownArrow)),
            (4, UInt32(kVK_LeftArrow)),
            (5, UInt32(kVK_RightArrow)),
            (6, UInt32(kVK_ANSI_R)),
        ]

        for (id, keyCode) in bindings {
            var ref: EventHotKeyRef?
            let hkID = EventHotKeyID(signature: LeftOptionHotKeyManager.signature, id: id)
            let err = RegisterEventHotKey(
                keyCode,
                UInt32(optionKey),
                hkID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if err == noErr, let ref {
                registeredRefs.append(ref)
            }
        }
    }

    func stop() {
        for ref in registeredRefs {
            UnregisterEventHotKey(ref)
        }
        registeredRefs.removeAll()
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
        if LeftOptionHotKeyManager.sharedInstance === self {
            LeftOptionHotKeyManager.sharedInstance = nil
        }
    }

    private func dispatch(id: UInt32) {
        switch id {
        case 1: onPlayPause?()
        case 2: onSpeedDelta?(0.1)
        case 3: onSpeedDelta?(-0.1)
        case 4: onPrev?()
        case 5: onNext?()
        case 6: onSelectZone?()
        default: break
        }
    }
}
