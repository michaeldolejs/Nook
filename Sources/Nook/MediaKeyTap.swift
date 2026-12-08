import AppKit

/// Intercepts the keyboard's volume keys so Nook can change the volume itself
/// and the system overlay never appears. Needs the Accessibility permission.
final class MediaKeyTap {
    enum Key: Int {
        case volumeUp = 0
        case volumeDown = 1
        case mute = 7
    }

    /// Return true to swallow the key. Called for key-down and key-up alike.
    var handler: ((Key, _ isDown: Bool, NSEvent.ModifierFlags) -> Bool)?

    private var tap: CFMachPort?
    private static let systemDefined = CGEventType(rawValue: 14)!

    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func requestTrust() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
    }

    var isRunning: Bool { tap != nil }

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let this = Unmanaged<MediaKeyTap>.fromOpaque(refcon).takeUnretainedValue()
            return this.handle(type: type, event: event)
        }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask(1) << CGEventMask(Self.systemDefined.rawValue),
            callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        tap = port
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        // Media keys arrive as system-defined events with subtype 8; the key
        // code and its up/down state are packed into data1.
        guard type == Self.systemDefined, let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8,
              let key = Key(rawValue: (ns.data1 & 0xFFFF0000) >> 16) else {
            return Unmanaged.passUnretained(event)
        }
        let isDown = (ns.data1 & 0xFF00) >> 8 == 0xA
        return handler?(key, isDown, ns.modifierFlags) == true ? nil : Unmanaged.passUnretained(event)
    }
}
