import AppKit
import Combine
import SwiftUI

/// Transparent window above the menu bar that never takes focus from the app below.
final class NotchPanel: NSPanel {
    init() {
        super.init(
            contentRect: CGRect(origin: .zero, size: NotchModel.panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .mainMenu + 3
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Debug-only switches, enabled by environment variables when launched from a terminal.
enum Debug {
    static let capturable = ProcessInfo.processInfo.environment["NOOK_DEBUG_CAPTURE"] != nil
    static let startExpanded = ProcessInfo.processInfo.environment["NOOK_DEBUG_EXPANDED"] != nil
    /// NOOK_DEBUG_EXPANDED=agents opens the thread list instead of the player.
    static let startWithThreads = ProcessInfo.processInfo.environment["NOOK_DEBUG_EXPANDED"] == "agents"
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = NotchModel()
    private let media = MediaController()
    private let battery = BatteryMonitor()
    private let volume = VolumeMonitor()
    private let capture = CaptureWatcher()
    private let mediaKeys = MediaKeyTap()
    private var askedForAccessibility = false
    private var mediaIdleWork: DispatchWorkItem?
    private let panel = NotchPanel()

    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var monitors: [Any] = []
    private var cancellables = Set<AnyCancellable>()
    private var openWork: DispatchWorkItem?
    private var closeWork: DispatchWorkItem?
    /// The player opened by itself for a new song; it closes again on its own.
    private var peekWork: DispatchWorkItem?
    /// Which half of the notch the pending hover-open is for.
    private var openTarget: NotchModel.Panel?
    private let sync = AgentSync()
    private let updater = AutoUpdater()

    func applicationDidFinishLaunching(_ notification: Notification) {
        Prefs.registerDefaults()
        setUpMainMenu()
        applyDockIcon()

        panel.contentView = NSHostingView(rootView: NotchView(model: model, media: media, battery: battery))
        applySharingType()
        layout()
        panel.orderFrontRegardless()
        model.panel = Debug.startWithThreads ? .agents : .player
        model.expanded = Debug.startExpanded

        media.start()
        battery.start()
        volume.start()

        volume.onChange = { [weak self] value, muted in
            guard Prefs.bool(Prefs.showVolume) else { return }
            self?.model.show(.volume(value, muted: muted))
        }
        volume.onDeviceChange = { [weak self] name in
            guard Prefs.bool(Prefs.showDevice) else { return }
            self?.model.show(.device(name))
        }
        battery.onPlugChange = { [weak self] level, pluggedIn in
            guard Prefs.bool(Prefs.showBattery) else { return }
            self?.model.show(.charging(level: level, pluggedIn: pluggedIn))
        }
        capture.onChange = { [weak self] capturing in
            guard let self else { return }
            if capturing { self.panel.orderOut(nil) } else { self.panel.orderFrontRegardless() }
        }
        capture.start()
        mediaKeys.handler = { [weak self] key, isDown, modifiers in
            self?.handleVolumeKey(key, isDown: isDown, modifiers: modifiers) ?? false
        }
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.updateMediaKeyTap() }
        Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            self?.model.pruneSessions()
            self?.publishAgents()
        }
        sync.onRemote = { [weak self] host, alerts, threads in
            guard let self else { return }
            self.model.setRemote(Prefs.bool(Prefs.showAgents) ? alerts : [], from: host)
            if self.model.remoteSessions[host] ?? [] != threads { self.model.remoteSessions[host] = threads }
        }
        model.$alerts.combineLatest(model.$sessions)
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.publishAgents() }
            .store(in: &cancellables)
        sync.start()
        updater.start()
        updateMediaKeyTap()
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(agentNotified(_:)), name: AgentBridge.notification,
            object: nil, suspensionBehavior: .deliverImmediately)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(agentFinished(_:)), name: AgentBridge.finished,
            object: nil, suspensionBehavior: .deliverImmediately)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(agentCleared(_:)), name: AgentBridge.cleared,
            object: nil, suspensionBehavior: .deliverImmediately)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(openSettings), name: settingsRequest,
            object: nil, suspensionBehavior: .deliverImmediately)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appActivated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        media.$isPlaying
            .sink { [weak self] playing in self?.updateMediaVisibility(playing: playing) }
            .store(in: &cancellables)
        // Only a switch from one song to another counts; the first song read
        // at launch, or after nothing was playing, does not.
        media.$title
            .removeDuplicates()
            .scan(("", "")) { ($0.1, $1) }
            .sink { [weak self] old, new in if !old.isEmpty, !new.isEmpty { self?.peekTrack(new) } }
            .store(in: &cancellables)

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(layout), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        center.addObserver(self, selector: #selector(openSettings), name: .nookOpenSettings, object: nil)
        center.addObserver(self, selector: #selector(prefsChanged), name: UserDefaults.didChangeNotification, object: nil)

        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] _ in self?.mouseMoved() }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            self?.mouseMoved()
            return event
        }) {
            monitors.append(local)
        }

        setUpStatusItem()
    }

    // MARK: Placement

    /// Always a single display: the main one (with the menu bar) or the one with a notch.
    private var screen: NSScreen? {
        if Prefs.string(Prefs.displayMode) == "notch",
           let notched = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) {
            return notched
        }
        return NSScreen.screens.first
    }

    /// Screenshots show Nook unless the user opts out. Recording and sharing are
    /// handled separately by `CaptureWatcher`, which hides the window entirely.
    private func applySharingType() {
        let hidden = Prefs.bool(Prefs.hideFromScreenshots) && !Debug.capturable
        let type: NSWindow.SharingType = hidden ? .none : .readOnly
        if panel.sharingType != type { panel.sharingType = type }
    }

    @objc private func layout() {
        guard let screen else { return }
        model.updateGeometry(for: screen)
        let size = NotchModel.panelSize
        panel.setFrame(CGRect(
            x: screen.frame.midX - size.width / 2,
            y: screen.frame.maxY - size.height,
            width: size.width, height: size.height), display: true)
    }

    @objc private func prefsChanged() {
        updateMediaKeyTap()
        applyDockIcon()
        applySharingType()
        layout()
        if !Prefs.bool(Prefs.showMedia) { updateMediaVisibility(playing: false) }
        else if media.isPlaying { setMediaVisible(true) }
    }

    /// Beside a real notch the collapsed view has no room for the song, so a
    /// new song shows its title under the notch for a moment. Elsewhere the
    /// title is already in the collapsed notch.
    private func peekTrack(_ title: String) {
        guard model.hasPhysicalNotch, Prefs.bool(Prefs.showMedia), Prefs.bool(Prefs.showTrackChange),
              model.alerts.isEmpty, !model.expanded else { return }
        peekWork?.cancel()
        model.peekTitle = title
        peekWork = schedule(after: max(1, Prefs.double(Prefs.noticeDuration))) { [weak self] in
            self?.peekWork = nil
            self?.model.peekTitle = nil
        }
    }

    /// After pausing, playback stays visible in the notch for a moment.
    private func updateMediaVisibility(playing: Bool) {
        mediaIdleWork?.cancel()
        mediaIdleWork = nil
        guard Prefs.bool(Prefs.showMedia) else { return setMediaVisible(false) }
        if playing { return setMediaVisible(true) }
        guard model.mediaVisible else { return }
        mediaIdleWork = schedule(after: Prefs.double(Prefs.mediaIdle)) { [weak self] in
            self?.setMediaVisible(false)
        }
    }

    private func setMediaVisible(_ visible: Bool) {
        if model.mediaVisible != visible { model.mediaVisible = visible }
    }

    private func noteThread(_ note: Notification, state: AgentSession.State) {
        let info = note.userInfo ?? [:]
        model.note(source: info["source"] as? String ?? "", session: info["session"] as? String ?? "", state: state,
                   folder: info["folder"] as? String ?? "", prompt: info["prompt"] as? String ?? "")
    }

    private func publishAgents() {
        sync.publish(alerts: model.alerts, threads: Array(model.sessions.values))
    }

    func applicationWillTerminate(_ notification: Notification) {
        sync.publish(alerts: [], threads: [])
    }

    /// A finished turn shows for a moment, unless something more pressing is up.
    @objc private func agentFinished(_ note: Notification) {
        guard let source = note.userInfo?["source"] as? String else { return }
        noteThread(note, state: .done)
        guard Prefs.bool(Prefs.showAgents), Prefs.bool(Prefs.showAgentDone), model.alerts.isEmpty else { return }
        model.show(.done(AgentBridge.displayName(for: source)))
    }

    @objc private func agentCleared(_ note: Notification) {
        guard let source = note.userInfo?["source"] as? String else { return }
        let session = note.userInfo?["session"] as? String ?? ""
        model.resolve(source: source, session: session)
        // A prompt sent or a tool finished: the agent is at work.
        noteThread(note, state: .working)
    }

    /// Codex has no "carried on" hook, so switching to its app counts as resolving.
    @objc private func appActivated(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let id = app.bundleIdentifier else { return }
        for alert in model.alerts where alert.host.isEmpty && alert.source == "codex" && alert.bundleIDs.contains(id) {
            model.dismiss(alert)
        }
    }

    @objc private func agentNotified(_ note: Notification) {
        noteThread(note, state: .waiting)
        guard Prefs.bool(Prefs.showAgents), let alert = AgentBridge.alert(from: note) else { return }
        model.add(alert)
        if Prefs.bool(Prefs.agentSound) { NSSound(named: "Glass")?.play() }
    }

    // MARK: Mouse

    private func mouseMoved() {
        guard let screen, !capture.capturing, !Debug.startExpanded else { return }
        let inside = model.hitRect(on: screen).contains(NSEvent.mouseLocation)
        // Outside the notch the window ignores the mouse, so clicks reach whatever is below.
        panel.ignoresMouseEvents = !inside
        if model.hovering != inside { model.hovering = inside }

        if inside {
            closeWork?.cancel()
            closeWork = nil
            // With an alert waiting, hovering does not pull the player open.
            guard !model.expanded, model.alerts.isEmpty, Prefs.bool(Prefs.openOnHover) else { return }
            // Only the pointer up in the menu-bar strip opens it, so passing
            // just below the notch does not. The left half opens the player,
            // the right half the agent threads.
            guard let target = model.hoverTarget(at: NSEvent.mouseLocation, on: screen) else {
                openWork?.cancel()
                openWork = nil
                return
            }
            guard openWork == nil || openTarget != target else { return }
            openWork?.cancel()
            openTarget = target
            openWork = schedule(after: Prefs.double(Prefs.openDelay)) { [weak self] in
                self?.openWork = nil
                self?.model.panel = target
                self?.model.expanded = true
            }
        } else {
            openWork?.cancel()
            openWork = nil
            guard model.expanded, closeWork == nil else { return }
            closeWork = schedule(after: Prefs.double(Prefs.closeDelay)) { [weak self] in
                self?.closeWork = nil
                self?.model.expanded = false
            }
        }
    }

    private func schedule(after delay: Double, _ block: @escaping () -> Void) -> DispatchWorkItem {
        let work = DispatchWorkItem(block: block)
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay), execute: work)
        return work
    }

    // MARK: Volume keys

    /// The tap can only start once the user has granted Accessibility, which
    /// may happen any time after launch, so this is retried on a timer.
    private func updateMediaKeyTap() {
        guard Prefs.bool(Prefs.showVolume), !mediaKeys.isRunning else { return }
        if MediaKeyTap.isTrusted {
            mediaKeys.start()
        } else if !askedForAccessibility {
            askedForAccessibility = true
            MediaKeyTap.requestTrust()
        }
    }

    /// Changes the volume itself and swallows the key, so the system overlay
    /// stays away. Returns false to let the system handle the key as usual.
    private func handleVolumeKey(_ key: MediaKeyTap.Key, isDown: Bool, modifiers: NSEvent.ModifierFlags) -> Bool {
        guard Prefs.bool(Prefs.showVolume), volume.canSetVolume else { return false }
        guard isDown else { return true }
        // Option+Shift gives quarter steps, as it does in macOS.
        let fine = modifiers.contains(.option) && modifiers.contains(.shift)
        let step: Float = fine ? 1.0 / 64 : 1.0 / 16
        switch key {
        case .volumeUp:
            volume.isMuted = false
            volume.volume += step
        case .volumeDown:
            volume.isMuted = false
            volume.volume -= step
        case .mute:
            volume.isMuted.toggle()
        }
        model.show(.volume(volume.volume, muted: volume.isMuted))
        return true
    }

    // MARK: Menu and settings

    /// With the Dock icon on, Nook is a regular app; clicking the icon opens settings.
    private func applyDockIcon() {
        let policy: NSApplication.ActivationPolicy = Prefs.bool(Prefs.showDockIcon) ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return }
        let settingsOpen = settingsWindow?.isVisible == true
        NSApp.setActivationPolicy(policy)
        if settingsOpen {
            NSApp.activate(ignoringOtherApps: true)
            settingsWindow?.makeKeyAndOrderFront(nil)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return false
    }

    private func setUpMainMenu() {
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Nook", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let windowItem = NSMenuItem()
        windowItem.submenu = windowMenu
        let main = NSMenu()
        main.addItem(appItem)
        main.addItem(windowItem)
        NSApp.mainMenu = main
    }

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "Nook")
        let menu = NSMenu()
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Nook", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            // The content runs under the transparent title bar, so drop the safe area.
            let hosting = NSHostingView(rootView: SettingsView(state: SettingsState()))
            hosting.safeAreaRegions = []
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 680, height: 500),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.contentView = hosting
            window.title = "Nook Settings"
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}

// `Nook --settings` asks the running app to open its settings window.
let settingsRequest = Notification.Name("local.nook.settings")
if CommandLine.arguments.dropFirst().first == "--settings" {
    DistributedNotificationCenter.default().postNotificationName(
        settingsRequest, object: nil, userInfo: nil, deliverImmediately: true)
    exit(0)
}
if AgentBridge.handleCommandLine(CommandLine.arguments) { exit(0) }

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
