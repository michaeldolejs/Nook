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
    static let peekHeight: CGFloat = 20

    private var hudTimer: Timer?

    /// Notch size on a MacBook. Displays without a notch draw one of the same size
    /// so Nook looks the same everywhere.
    static let standardNotch = CGSize(width: 185, height: 32)

    /// Space kept free at the top of the expanded panel. A real notch needs its
    /// full height for the camera; without one the content can start higher.
    var topInset: CGFloat { hasPhysicalNotch ? baseSize.height : 8 }

    var expandedSize: CGSize {
        CGSize(width: Self.expandedWidth,
               height: topInset + (hasPhysicalNotch ? 100 : 110) + (alerts.isEmpty ? 0 : Self.alertRowHeight))
    }

    /// True when the collapsed notch has something to show.
    var isActive: Bool { hud != nil || mediaVisible || !alerts.isEmpty }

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
        case nil: return alerts.isEmpty ? baseSize.height : 58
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
        alerts.removeAll { $0.source == alert.source && $0.session == alert.session }
        alerts.insert(alert, at: 0)
        hud = nil
    }

    func dismiss(_ alert: AgentAlert) {
        alerts.removeAll { $0.id == alert.id }
    }

    /// Drops every alert from one source, e.g. once the agent carries on.
    /// An empty session resolves everything from that source, and an alert
    /// without a session (a manual one) goes with any activity from its source.
    func resolve(source: String, session: String = "") {
        alerts.removeAll { $0.source == source && (session.isEmpty || $0.session.isEmpty || $0.session == session) }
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
