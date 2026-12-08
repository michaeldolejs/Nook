import AppKit
import Darwin
import AudioToolbox
import CoreAudio
import Foundation
import IOKit.ps

/// Watches the default output volume. Needs no permissions.
final class VolumeMonitor {
    var onChange: ((Float, Bool) -> Void)?
    /// Called when the default output changes (for example when headphones connect).
    var onDeviceChange: ((String) -> Void)?

    private var device = AudioDeviceID(0)
    private var volumeAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain)
    private var muteAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyMute,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain)
    private var defaultAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)

    private lazy var deviceListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.emit() }
    private lazy var defaultListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        guard let self else { return }
        let previous = self.device
        self.attach()
        if self.device != previous, let name = self.deviceName() { self.onDeviceChange?(name) }
    }

    func start() {
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &defaultAddress, .main, defaultListener)
        attach()
    }

    private func attach() {
        if device != 0 {
            AudioObjectRemovePropertyListenerBlock(device, &volumeAddress, .main, deviceListener)
            AudioObjectRemovePropertyListenerBlock(device, &muteAddress, .main, deviceListener)
        }
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &defaultAddress, 0, nil, &size, &id)
        device = id
        guard device != 0 else { return }
        AudioObjectAddPropertyListenerBlock(device, &volumeAddress, .main, deviceListener)
        AudioObjectAddPropertyListenerBlock(device, &muteAddress, .main, deviceListener)
    }

    private func deviceName() -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr else { return nil }
        return name?.takeRetainedValue() as String?
    }

    // MARK: Direct control, used when Nook handles the volume keys itself

    /// False for outputs with a fixed level (many monitors over DisplayPort or HDMI).
    var canSetVolume: Bool {
        var settable = DarwinBoolean(false)
        return device != 0
            && AudioObjectHasProperty(device, &volumeAddress)
            && AudioObjectIsPropertySettable(device, &volumeAddress, &settable) == noErr
            && settable.boolValue
    }

    var volume: Float {
        get {
            var value = Float32(0)
            var size = UInt32(MemoryLayout<Float32>.size)
            AudioObjectGetPropertyData(device, &volumeAddress, 0, nil, &size, &value)
            return value
        }
        set {
            var value = Float32(min(max(newValue, 0), 1))
            AudioObjectSetPropertyData(device, &volumeAddress, 0, nil, UInt32(MemoryLayout<Float32>.size), &value)
        }
    }

    var isMuted: Bool {
        get {
            var value = UInt32(0)
            var size = UInt32(MemoryLayout<UInt32>.size)
            AudioObjectGetPropertyData(device, &muteAddress, 0, nil, &size, &value)
            return value != 0
        }
        set {
            var value = UInt32(newValue ? 1 : 0)
            AudioObjectSetPropertyData(device, &muteAddress, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
        }
    }

    private func emit() {
        var volume = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(device, &volumeAddress, 0, nil, &size, &volume) == noErr else { return }
        var muted = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(device, &muteAddress, 0, nil, &size, &muted)
        onChange?(volume, muted != 0)
    }
}

/// Battery state and charger connection. On a Mac without a battery `hasBattery` stays false.
final class BatteryMonitor: ObservableObject {
    @Published var hasBattery = false
    @Published var level = 0
    @Published var isPluggedIn = false
    @Published var isCharging = false

    var onPlugChange: ((Int, Bool) -> Void)?
    private var runLoopSource: CFRunLoopSource?

    func start() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        runLoopSource = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            Unmanaged<BatteryMonitor>.fromOpaque(context).takeUnretainedValue().refresh(notify: true)
        }, context)?.takeRetainedValue()
        if let runLoopSource {
            CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .defaultMode)
        }
        refresh(notify: false)
    }

    private func refresh(notify: Bool) {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return }
        for source in list {
            guard let info = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  info[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            let current = info[kIOPSCurrentCapacityKey] as? Int ?? 0
            let maximum = info[kIOPSMaxCapacityKey] as? Int ?? 100
            let plugged = info[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            let wasPlugged = isPluggedIn
            let hadBattery = hasBattery

            hasBattery = true
            level = maximum > 0 ? current * 100 / maximum : 0
            isPluggedIn = plugged
            isCharging = info[kIOPSIsChargingKey] as? Bool ?? false
            if notify, hadBattery, plugged != wasPlugged { onPlugChange?(level, plugged) }
            return
        }
        hasBattery = false
    }
}

/// Detects that the screen is being recorded or shared.
///
/// During any capture the system draws its own windows on the topmost
/// Window Server layer (a status indicator, often a cursor overlay too). A
/// screenshot, Cmd+Shift+4 included, lights them for a few seconds just like
/// the start of a recording, and microphone use lights the indicator as well.
/// So a capture only counts once it has lasted past a grace period, and during
/// calls only if the user asked for that. Screenshots never hide Nook.
final class CaptureWatcher {
    var onChange: ((Bool) -> Void)?
    private(set) var capturing = false
    private var indicatorSince: Date?
    private var timer: Timer?
    private static let indicatorLayer = 2_147_483_630
    private static let screenshotGrace: TimeInterval = 6

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.check() }
        check()
    }

    private func check() {
        var now = false
        if Prefs.bool(Prefs.hideOnCapture) {
            let windows = indicatorWindows()
            diagnose(indicators: windows)
            let indicatorCounts = windows > 0 && (Prefs.bool(Prefs.hideDuringCalls) || !microphoneInUse())
            if indicatorCounts {
                if indicatorSince == nil { indicatorSince = Date() }
            } else {
                indicatorSince = nil
            }
            let lingering = indicatorSince.map { Date().timeIntervalSince($0) >= Self.screenshotGrace } ?? false
            now = lingering
        } else {
            indicatorSince = nil
        }
        // A Chrome Remote Desktop session is the user working from elsewhere,
        // not a recording, so Nook stays visible for it.
        if now, Prefs.bool(Prefs.showDuringRemoteDesktop), remoteDesktopSession() { now = false }
        // An agent driving the computer (ChatGPT/Codex Computer Use) captures the
        // screen to see it. That is not the user recording, so Nook stays.
        if now, agentComputerUse() { now = false }
        guard now != capturing else { return }
        capturing = now
        onChange?(now)
        AgentBridge.log(now ? "capture started, windows: \(captureOwners())" : "capture ended")
    }

    /// Writes what the remote-desktop detection sees, every few seconds while
    /// anything is capturing, so a failed detection can be diagnosed from the log.
    private var lastDiagnostic = Date.distantPast
    private func diagnose(indicators: Int) {
        guard indicators > 0, Date().timeIntervalSince(lastDiagnostic) > 10 else { return }
        lastDiagnostic = Date()
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let owners = Set(list.compactMap { $0[kCGWindowOwnerName as String] as? String }).sorted()
        let processes = Self.processNames().filter { $0.lowercased().contains("remot") }
        AgentBridge.log("indicators: \(indicators), crd window: \(remoteDesktopSession()), owners: \(owners.joined(separator: ", ")), remote apps: \(processes.joined(separator: ", "))")
    }

    /// While a client is connected, the Chrome Remote Desktop host shows its
    /// own "desktop is shared" window. The idle host has no windows at all.
    private func remoteDesktopSession() -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.contains { window in
            let owner = window[kCGWindowOwnerName as String] as? String ?? ""
            return owner.hasPrefix("remoting_") || owner.contains("Remote Desktop") || owner == "RemoteAssistanceHost"
        }
    }

    /// Computer-use agents show their own overlay window while they work.
    private func agentComputerUse() -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.contains { ($0[kCGWindowOwnerName as String] as? String ?? "").contains("Computer Use") }
    }

    /// Names of all running processes, helpers without an app bundle included.
    static func processNames() -> [String] {
        var count = proc_listallpids(nil, 0)
        var pids = [pid_t](repeating: 0, count: Int(count) * 2)
        count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var names = Set<String>()
        var buffer = [CChar](repeating: 0, count: 1024)
        for pid in pids.prefix(Int(max(count, 0))) where pid > 0 {
            if proc_name(pid, &buffer, UInt32(buffer.count)) > 0 { names.insert(String(cString: buffer)) }
        }
        return names.sorted()
    }

    /// Owners of on-screen windows outside the normal app layer, for the log.
    private func captureOwners() -> String {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let owners = list.compactMap { window -> String? in
            guard (window[kCGWindowLayer as String] as? Int ?? 0) != 0 else { return nil }
            return window[kCGWindowOwnerName as String] as? String
        }
        return Array(Set(owners)).sorted().joined(separator: ", ")
    }

    private func indicatorWindows() -> Int {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.filter { window in
            window[kCGWindowOwnerName as String] as? String == "Window Server"
                && window[kCGWindowLayer as String] as? Int == Self.indicatorLayer
        }.count
    }

    private func microphoneInUse() -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != 0 else { return false }
        address.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
        var running = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running)
        return running != 0
    }
}
