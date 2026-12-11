import AppKit
import Combine

/// A short notice shown for a moment in the collapsed notch.
enum HUD: Equatable {
    case volume(Float, muted: Bool)
    case charging(level: Int, pluggedIn: Bool)
    case device(String)
    /// An agent finished its turn: shown briefly, never kept.
    case done(String)
}

final class NotchModel: ObservableObject {
    /// Radius of the top "ears" that make the shape wider than its body.
    static let ear: CGFloat = 9
    static let expandedWidth: CGFloat = 330
    static let alertRowHeight: CGFloat = 38
    static let panelSize = CGSize(width: 460, height: 260)

    @Published var expanded = false
    /// Pointer is over the collapsed notch; it swells slightly as a hint.
    @Published var hovering = false
    /// Player controls state (kept here instead of `@State`, see SettingsState).
    @Published var seekFraction: Double?
    @Published var progressHovered = false
    @Published var hoveredControl: String?
    @Published var hud: HUD?
    /// Size of the real (or simulated) notch.
    @Published var baseSize = NotchModel.standardNotch
    @Published var hasPhysicalNotch = false
    @Published var mediaVisible = false
    /// Alerts from Claude and Codex that are still waiting for the user.
    @Published var alerts: [AgentAlert] = []
    /// Title of a song that just started, shown under a real notch for a moment.
    @Published var peekTitle: String?
    /// Agent threads seen on this Mac (key: `AgentSession.id`) and on the other Mac.
    @Published var sessions: [String: AgentSession] = [:]
    @Published var remoteSessions: [String: [AgentSession]] = [:]
    /// What the expanded notch shows.
    @Published var panel: Panel = .player

    enum Panel { case player, agents }

    /// Every known thread, the one that needs the user first, then busy, then idle.
    var threads: [AgentSession] {
        guard Prefs.bool(Prefs.showWorking) else { return [] }
        let everything: [AgentSession] = Array(sessions.values) + remoteSessions.values.flatMap { $0 }
        let all = everything.filter { thread in
            guard let seenAt = seen[thread.id] else { return true }
            return thread.updated > seenAt
        }
        return all.map { thread in
            var thread = thread
            let waiting = alerts.contains { $0.source == thread.source && $0.session == thread.session && $0.host == thread.host }
            if waiting { thread.state = .waiting } else if thread.state == .waiting { thread.state = .done }
            return thread
        }
        .sorted { ($0.state.rank, $1.updated) < ($1.state.rank, $0.updated) }
    }

    var workingCount: Int { threads.filter { $0.state == .working }.count }
    /// Who is at work, for the label: "Claude", "Codex" or "Agents".
    var workingName: String {
        let sources = Set(threads.filter { $0.state == .working }.map(\.source))
        if sources.count == 1, let one = sources.first { return AgentBridge.displayName(for: one) }
        return "Agents"
    }
    static let peekHeight: CGFloat = 20

    private var hudTimer: Timer?

    /// Notch size on a MacBook. Displays without a notch draw one of the same size
    /// so Nook looks the same everywhere.
    static let standardNotch = CGSize(width: 185, height: 32)

    /// Space kept free at the top of the expanded panel. A real notch needs its
    /// full height for the camera; without one the content can start higher.
    var topInset: CGFloat { hasPhysicalNotch ? baseSize.height : 8 }

    static let threadRowHeight: CGFloat = 36

    var expandedSize: CGSize {
        if panel == .agents {
            let rows = CGFloat(max(1, min(threads.count, 6)))
            return CGSize(width: Self.expandedWidth, height: topInset + 10 + rows * Self.threadRowHeight + 10)
        }
        return CGSize(width: Self.expandedWidth,
               height: topInset + (hasPhysicalNotch ? 100 : 110) + (alerts.isEmpty ? 0 : Self.alertRowHeight))
    }

    /// True when the collapsed notch has something to show.
    var isActive: Bool { hud != nil || mediaVisible || !alerts.isEmpty || workingCount > 0 }

    /// Width of one side slot next to the centre when collapsed.
    var sideWidth: CGFloat {
        guard isActive else { return 0 }
        // Without a camera in the way the centre carries the content, so the
        // side slots only hold an icon.
        guard hasPhysicalNotch else { return baseSize.height + 4 }
        switch hud {
        case .device: return 76
        case .done: return 58
        case .volume, .charging: return 56
        case nil:
            if !alerts.isEmpty { return 58 }
            if mediaVisible { return baseSize.height + (workingCount > 0 ? 10 : 0) }
            return 40
        }
    }

    /// Width of the middle part: the real notch, or usable space on other displays.
    var centerWidth: CGFloat {
        guard !hasPhysicalNotch, isActive else { return baseSize.width }
        return max(baseSize.width, Prefs.double(Prefs.fakeActiveWidth)) - 2 * sideWidth
    }

    var collapsedSize: CGSize {
        CGSize(width: centerWidth + 2 * sideWidth + 2 * Self.ear + (hovering ? 10 : 0),
               height: baseSize.height + (hovering ? 4 : 0) + (showsPeek ? Self.peekHeight : 0))
    }

    var showsPeek: Bool {
        peekTitle != nil && hasPhysicalNotch && mediaVisible && alerts.isEmpty && hud == nil
    }

    var currentSize: CGSize { expanded ? expandedSize : collapsedSize }

    /// Screen area the notch currently covers (AppKit coordinates).
    func hitRect(on screen: NSScreen) -> CGRect {
        let size = currentSize
        let pad: CGFloat = expanded ? 10 : 0
        return CGRect(
            x: screen.frame.midX - size.width / 2 - pad,
            y: screen.frame.maxY - size.height - pad,
            width: size.width + 2 * pad,
            height: size.height + pad + 4
        )
    }

    /// Where hovering opens the player: the top part of the collapsed notch,
    /// without the flared ears.
    func openZone(on screen: NSScreen) -> CGRect {
        let width = collapsedSize.width - 2 * Self.ear
        let height = baseSize.height * 0.6
        return CGRect(x: screen.frame.midX - width / 2, y: screen.frame.maxY - height,
                      width: width, height: height + 1)
    }

    /// What hovering at a point would open. The notch is split in two halves:
    /// the left one (the artwork) opens the player, the right one (the agent
    /// status) the thread list. With only one of them around, it takes all.
    func hoverTarget(at point: CGPoint, on screen: NSScreen) -> Panel? {
        guard openZone(on: screen).contains(point) else { return nil }
        // Beside music the right half belongs to the agents only while one works
        // (that is when it shows them); otherwise the waveform is the player's.
        // The player is the default; the thread list only while an agent works.
        let hasThreads = workingCount > 0
        switch (mediaVisible, hasThreads) {
        case (true, true): return point.x < screen.frame.midX ? .player : .agents
        case (false, true): return .agents
        default: return .player
        }
    }

    func show(_ hud: HUD) {
        self.hud = hud
        hudTimer?.invalidate()
        let duration: Double
        switch hud {
        case .volume: duration = Prefs.double(Prefs.volumeDuration)
        case .charging, .device, .done: duration = Prefs.double(Prefs.noticeDuration)
        }
        hudTimer = Timer.scheduledTimer(withTimeInterval: max(0.5, duration), repeats: false) { [weak self] _ in
            self?.hud = nil
        }
    }

    func add(_ alert: AgentAlert) {
        alerts.removeAll { $0.source == alert.source && $0.session == alert.session && $0.host == alert.host }
        alerts.insert(alert, at: 0)
        hud = nil
    }

    /// Alerts from another Mac the user closed here, so the next sync does
    /// not bring them back ("host|source|session").
    private var dismissedRemote = Set<String>()

    func dismiss(_ alert: AgentAlert) {
        if !alert.host.isEmpty { dismissedRemote.insert("\(alert.host)|\(alert.source)|\(alert.session)") }
        alerts.removeAll { $0.id == alert.id }
    }

    /// Drops every alert from one source, e.g. once the agent carries on.
    /// An empty session resolves everything from that source, and an alert
    /// without a session (a manual one) goes with any activity from its source.
    func resolve(source: String, session: String = "") {
        alerts.removeAll { $0.host.isEmpty && $0.source == source && (session.isEmpty || $0.session.isEmpty || $0.session == session) }
    }

    /// Records what a thread is doing. Empty details keep what was known.
    func note(source: String, session: String, state: AgentSession.State, folder: String = "", prompt: String = "") {
        guard !session.isEmpty else { return }
        let id = "|\(source)|\(session)"
        var thread = sessions[id] ?? AgentSession(source: source, session: session, state: state, updated: Date())
        thread.state = state
        thread.updated = Date()
        if !folder.isEmpty { thread.folder = folder }
        if !prompt.isEmpty { thread.prompt = prompt }
        sessions[id] = thread
    }

    /// Threads the user already looked at, until they say something new.
    private var seen: [String: Date] = [:]

    /// A finished thread the user opened leaves the list; it comes back with
    /// its next activity.
    func forget(_ thread: AgentSession) {
        guard thread.state == .done else { return }
        seen[thread.id] = thread.updated
        if thread.host.isEmpty { sessions[thread.id] = nil }
        else { remoteSessions[thread.host]?.removeAll { $0.id == thread.id } }
    }

    /// Without a word for a long time a busy thread is no longer busy, and an
    /// idle one leaves the list.
    func pruneSessions() {
        var pruned = sessions
        for (id, thread) in sessions {
            let age = Date().timeIntervalSince(thread.updated)
            if thread.state == .working, age > 600 { pruned[id]?.state = .done }
            if thread.state != .working, age > 45 * 60,
               !alerts.contains(where: { $0.host.isEmpty && $0.session == thread.session }) { pruned[id] = nil }
        }
        if pruned != sessions { sessions = pruned }
    }

    /// Replaces the alerts that came from another Mac.
    func setRemote(_ incoming: [AgentAlert], from host: String) {
        let remote = incoming.filter { !dismissedRemote.contains("\(host)|\($0.source)|\($0.session)") }
        let current = alerts.filter { $0.host == host }
        // Keep alerts that did not change, so nothing animates for nothing.
        let same = current.map { [$0.source, $0.session, $0.message] } == remote.map { [$0.source, $0.session, $0.message] }
        guard !same else { return }
        alerts.removeAll { $0.host == host }
        alerts.append(contentsOf: remote)
        if !remote.isEmpty { hud = nil }
    }

    func updateGeometry(for screen: NSScreen) {
        let inset = screen.safeAreaInsets.top
        if inset > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            hasPhysicalNotch = true
            baseSize = CGSize(width: screen.frame.width - left.width - right.width, height: inset)
        } else {
            hasPhysicalNotch = false
            let width = Prefs.double(Prefs.fakeNotchWidth)
            // A real notch is exactly as tall as the menu bar, so match it here too.
            let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
            baseSize = CGSize(width: width > 0 ? width : Self.standardNotch.width,
                              height: menuBar >= 24 ? menuBar : Self.standardNotch.height)
        }
    }
}
