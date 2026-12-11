import SwiftUI

/// Notch shape: flares outward at the top, rounded at the bottom.
struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set { topRadius = newValue.first; bottomRadius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        let tr = topRadius, br = min(bottomRadius, h / 2)
        // Cubic curves with the handles pulled well past a circular arc, so the
        // outline eases into each corner instead of turning abruptly.
        let k: CGFloat = 0.72
        var p = Path()
        p.move(to: CGPoint(x: 0, y: 0))
        p.addCurve(to: CGPoint(x: tr, y: tr),
                   control1: CGPoint(x: tr * k, y: 0), control2: CGPoint(x: tr, y: tr * (1 - k)))
        p.addLine(to: CGPoint(x: tr, y: h - br))
        p.addCurve(to: CGPoint(x: tr + br, y: h),
                   control1: CGPoint(x: tr, y: h - br * (1 - k)), control2: CGPoint(x: tr + br * (1 - k), y: h))
        p.addLine(to: CGPoint(x: w - tr - br, y: h))
        p.addCurve(to: CGPoint(x: w - tr, y: h - br),
                   control1: CGPoint(x: w - tr - br * (1 - k), y: h), control2: CGPoint(x: w - tr, y: h - br * (1 - k)))
        p.addLine(to: CGPoint(x: w - tr, y: tr))
        p.addCurve(to: CGPoint(x: w, y: 0),
                   control1: CGPoint(x: w - tr, y: tr * (1 - k)), control2: CGPoint(x: w - tr * k, y: 0))
        p.closeSubpath()
        return p
    }
}

struct NotchView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var media: MediaController
    @ObservedObject var battery: BatteryMonitor
    @AppStorage(Prefs.outline) private var outline = true

    var body: some View {
        let size = model.currentSize
        let shape = NotchShape(topRadius: NotchModel.ear, bottomRadius: model.expanded ? 30 : 14)

        ZStack(alignment: .top) {
            shape.fill(.black)
            if model.expanded, model.panel == .agents {
                ThreadList(model: model)
                    .transition(.asymmetric(
                        insertion: .blurFade.combined(with: .scale(scale: 0.9, anchor: .top))
                            .animation(.spring(response: 0.42, dampingFraction: 0.86).delay(0.07)),
                        removal: .blurFade.animation(.easeOut(duration: 0.12))))
            } else if model.expanded {
                ExpandedContent(model: model, media: media, battery: battery)
                    .transition(.asymmetric(
                        insertion: .blurFade.combined(with: .scale(scale: 0.9, anchor: .top))
                            .animation(.spring(response: 0.42, dampingFraction: 0.86).delay(0.07)),
                        removal: .blurFade.animation(.easeOut(duration: 0.12))))
            } else {
                CollapsedContent(model: model, media: media)
                    .transition(.asymmetric(
                        insertion: .blurFade.animation(.easeOut(duration: 0.22).delay(0.16)),
                        removal: .opacity.animation(.easeOut(duration: 0.08))))
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .overlay(shape.stroke(.white.opacity(outline ? 0.14 : 0), lineWidth: 1))
        .shadow(color: .black.opacity(model.expanded ? 0.35 : 0), radius: 14, y: 6)
        .contentShape(Rectangle())
        .onTapGesture {
            guard !model.expanded else { return }
            // A waiting alert takes the click straight to the agent.
            if let alert = model.alerts.first { alert.openApp() } else {
                model.panel = model.mediaVisible || model.workingCount == 0 ? .player : .agents
                model.expanded = true
            }
        }
        .contextMenu {
            Button("Settings…") { NotificationCenter.default.post(name: .nookOpenSettings, object: nil) }
            Divider()
            Button("Quit Nook") { NSApp.terminate(nil) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Opening has a little bounce; closing settles faster and without overshoot.
        .animation(model.expanded
                   ? .spring(response: 0.44, dampingFraction: 0.74)
                   : .spring(response: 0.34, dampingFraction: 0.9), value: model.expanded)
        .animation(.spring(response: 0.26, dampingFraction: 0.7), value: model.hovering)
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: model.collapsedSize)
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: model.alerts)
        .preferredColorScheme(.dark)
    }
}

/// Fades content in and out through a soft blur instead of a plain cross-fade.
private struct BlurFade: ViewModifier {
    let amount: CGFloat
    func body(content: Content) -> some View {
        content.blur(radius: amount).opacity(amount > 0 ? 0 : 1)
    }
}

extension AnyTransition {
    static var blurFade: AnyTransition {
        .modifier(active: BlurFade(amount: 8), identity: BlurFade(amount: 0))
    }
}

extension Notification.Name {
    static let nookOpenSettings = Notification.Name("nookOpenSettings")
}

// MARK: Collapsed

private struct CollapsedContent: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var media: MediaController

    /// On a real notch the middle is the camera, so content sits in the side slots.
    private var usesCenter: Bool { !model.hasPhysicalNotch }

    /// The left icon sits near the edge, mirroring the label on the right.
    /// Only the artwork beside a real notch keeps its slot centred.
    private var iconHugsEdge: Bool { usesCenter || model.hud != nil || !model.alerts.isEmpty }

    /// Music beside a real notch: the cover sits as far from the side as from
    /// the bottom, and the right side mirrors it.
    private var mediaSlots: Bool {
        !usesCenter && model.mediaVisible && model.hud == nil && model.alerts.isEmpty
    }
    private var artworkSize: CGFloat { (model.baseSize.height - 10) * 0.9 }
    private var mediaInset: CGFloat { (model.baseSize.height - artworkSize) / 2 }

    var body: some View {
        VStack(spacing: 0) {
            slots
            if model.showsPeek, let title = model.peekTitle {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, NotchModel.ear + 12)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .frame(height: NotchModel.peekHeight, alignment: .top)
                    .transition(.blurFade)
            }
        }
    }

    private var slots: some View {
        HStack(spacing: 0) {
            // Fixed slots, so an empty one still holds its place and the centre
            // stays centred. Slot content hugs the outer edge.
            Color.clear.frame(width: model.sideWidth)
                .overlay(alignment: mediaSlots ? .leading : iconHugsEdge ? .leading : .center) {
                    left.padding(.leading, mediaSlots ? mediaInset : iconHugsEdge ? 7 : 0)
                }
            center.frame(width: model.centerWidth)
            Color.clear.frame(width: model.sideWidth)
                .overlay(alignment: mediaSlots ? .trailing : usesCenter ? .trailing : .center) {
                    right.padding(.trailing, mediaSlots ? mediaInset : usesCenter ? 7 : 0)
                }
        }
        .padding(.horizontal, NotchModel.ear)
        .frame(height: model.baseSize.height)
    }

    private func symbol(_ name: String, color: Color = .white, value: Double? = nil) -> some View {
        Image(systemName: name, variableValue: value)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(color)
    }

    private func label(_ text: String, color: Color = .white) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold).monospacedDigit())
            .foregroundStyle(color)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 6)
    }

    /// Two-tone line for the centre: a strong lead and a quieter rest.
    private func line(_ lead: String, _ rest: String = "") -> some View {
        (Text(lead).foregroundColor(.white) + Text(rest.isEmpty ? "" : "  " + rest).foregroundColor(.white.opacity(0.55)))
            .font(.system(size: 11, weight: .medium))
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.horizontal, 4)
    }

    @ViewBuilder private var left: some View {
        switch model.hud {
        case .volume(let value, let muted):
            symbol(muted || value == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill", value: Double(value))
        case .charging(_, let pluggedIn):
            symbol(pluggedIn ? "bolt.fill" : "bolt.slash.fill", color: pluggedIn ? .green : .white)
        case .device:
            symbol("headphones")
        case .done:
            symbol("checkmark.circle.fill", color: .green)
        case nil:
            if !model.alerts.isEmpty {
                // The other Mac's alert shows that Mac; this one's the sparkle.
                symbol(model.alerts.first?.host.isEmpty == false ? "desktopcomputer" : "sparkle", color: .orange)
            } else if model.mediaVisible {
                let size = artworkSize
                Artwork(image: media.artwork, size: size, radius: 5)
                    .overlay {
                        // With the agents on the right, the waveform moves onto
                        // the cover; a click on it plays or pauses.
                        if model.agentAppRunning {
                            ZStack {
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(.black.opacity(media.isPlaying ? 0.35 : 0.5))
                                if media.isPlaying {
                                    PlayingBars(active: true).frame(width: size * 0.5, height: size * 0.45)
                                } else {
                                    Image(systemName: "pause.fill")
                                        .font(.system(size: size * 0.38, weight: .bold))
                                        .foregroundStyle(.white.opacity(0.85))
                                }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { media.playPause() }
                        }
                    }
            } else if model.workingCount > 0 {
                WorkingSparkle()
            }
        }
    }

    @ViewBuilder private var center: some View {
        if usesCenter {
            switch model.hud {
            case .volume(let value, let muted):
                LevelBar(value: muted ? 0 : CGFloat(value))
                    .frame(height: 5)
                    .padding(.horizontal, 6)
            case .charging(let level, let pluggedIn):
                line(pluggedIn ? "Charging" : "On battery", "\(level) %")
            case .device(let name):
                line(name)
            case .done(let name):
                line(name, "Done")
            case nil:
                if let alert = model.alerts.first {
                    line(alert.title, alert.message)
                } else if model.mediaVisible {
                    line(media.title, media.artist)
                } else if model.workingCount > 0 {
                    line(model.workingName, "Working")
                }
            }
        } else {
            Color.clear
        }
    }

    @ViewBuilder private var right: some View {
        switch model.hud {
        case .volume(let value, let muted):
            if !usesCenter {
                LevelBar(value: muted ? 0 : CGFloat(value)).frame(width: 36, height: 5)
            }
        case .charging(let level, _):
            if !usesCenter { label("\(level) %") }
        case .device(let name):
            if !usesCenter { label(name) }
        case .done(let name):
            if !usesCenter { label(name) }
        case nil:
            if let alert = model.alerts.first {
                if usesCenter || model.alerts.count > 1 {
                    CountBadge(count: model.alerts.count)
                } else {
                    // From the other Mac the label names that Mac instead.
                    label(alert.host.isEmpty ? alert.displayName : alert.host)
                }
            } else if model.mediaVisible {
                // Beside the music, the right side tells how the agents are doing.
                // With Claude or Codex open the right side shows the agents;
                // otherwise the waveform.
                if model.agentAppRunning {
                    AgentStatus(working: model.workingCount, threads: model.workingCount)
                } else {
                    PlayPauseBars(media: media)
                        .frame(width: 16, height: 12)
                }
            } else if model.workingCount > 0 {
                Text("\(model.workingCount)")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(.horizontal, 6)
            }
        }
    }
}

// MARK: Expanded

private struct ExpandedContent: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var media: MediaController
    @ObservedObject var battery: BatteryMonitor

    var body: some View {
        VStack(spacing: 8) {
            if let alert = model.alerts.first {
                AlertRow(alert: alert, extra: model.alerts.count - 1) {
                    // The alert clears itself once the agent carries on.
                    alert.openApp()
                } dismiss: {
                    model.dismiss(alert)
                }
                .frame(height: NotchModel.alertRowHeight - 8)
                .padding(.horizontal, -4)
            }
            player
        }
        // Under a real notch the content tucks right up against the camera area.
        .padding(.top, model.topInset + (model.hasPhysicalNotch ? 0 : 4))
        .padding(.horizontal, model.hasPhysicalNotch ? 20 : 18)
        .padding(.bottom, 6)
        .frame(width: model.expandedSize.width, height: model.expandedSize.height, alignment: .top)
    }

    private var player: some View {
        VStack(spacing: 5) {
            HStack(spacing: 10) {
                Artwork(image: media.artwork, size: 40, radius: 9)
                    .onTapGesture { media.openSourceApp() }
                VStack(alignment: .leading, spacing: 1) {
                    Text(media.hasTrack ? media.title : "Nothing playing")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(media.hasTrack ? media.artist : "Spotify or Music")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
                // The song's name opens the player app, just like the cover.
                .contentShape(Rectangle())
                .onTapGesture { media.openSourceApp() }
                Spacer(minLength: 8)
                PlayPauseBars(media: media)
                    .frame(width: 16, height: 14)
                    .opacity(media.hasTrack ? 1 : 0)
            }

            ProgressRow(media: media, model: model)

            HStack(spacing: 4) {
                ControlButton(model: model, symbol: "backward.fill", size: 14) { media.previous() }
                ControlButton(model: model, symbol: media.isPlaying ? "pause.fill" : "play.fill", size: 19) { media.playPause() }
                ControlButton(model: model, symbol: "forward.fill", size: 14) { media.next() }
            }
            .disabled(!media.hasTrack)
            .opacity(media.hasTrack ? 1 : 0.35)
        }
    }
}

/// Track progress with times and a knob that can be dragged to seek.
private struct ProgressRow: View {
    @ObservedObject var media: MediaController
    /// Holds the drag fraction and hover state; the track follows the drag live.
    @ObservedObject var model: NotchModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let played = media.duration > 0 ? media.position(at: context.date) / media.duration : 0
            let fraction = model.seekFraction ?? played
            let position = fraction * media.duration
            let active = model.progressHovered || model.seekFraction != nil
            HStack(spacing: 10) {
                time(position)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        LevelBar(value: CGFloat(fraction))
                            .frame(height: active ? 6 : 4)
                        Circle()
                            .fill(.white)
                            .frame(width: 11, height: 11)
                            .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                            .offset(x: CGFloat(fraction) * geo.size.width - 5.5)
                            .scaleEffect(active ? 1 : 0.01)
                            .opacity(active ? 1 : 0)
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { drag in
                            model.seekFraction = min(max(0, Double(drag.location.x / geo.size.width)), 1)
                        }
                        .onEnded { _ in
                            if let target = model.seekFraction { media.seek(to: target * media.duration) }
                            model.seekFraction = nil
                        })
                    .onHover { model.progressHovered = $0 }
                    .animation(.spring(response: 0.25, dampingFraction: 0.8), value: active)
                }
                time(media.duration > 0 ? position - media.duration : 0)
            }
            .frame(height: 12)
        }
    }

    /// Each label sits in a column as wide as the artwork, centred, so the
    /// elapsed time is centred under the cover and the bar starts under the title.
    private func time(_ seconds: Double) -> some View {
        let total = Int(abs(seconds).rounded(.down))
        let text = String(format: "%@%d:%02d", seconds < 0 ? "-" : "", total / 60, total % 60)
        return Text(text)
            .font(.system(size: 10, weight: .medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.5))
            .frame(width: 40)
    }
}

// MARK: Components

private struct AlertRow: View {
    let alert: AgentAlert
    let extra: Int
    let open: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkle")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.orange)
            Text(alert.title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
            Text(alert.message)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.65))
                .lineLimit(1)
            Spacer(minLength: 4)
            if extra > 0 {
                Text("+\(extra)")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.orange)
            }
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(.white.opacity(0.1)))
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
    }
}

/// How many alerts are waiting for the user.
private struct CountBadge: View {
    let count: Int

    var body: some View {
        Text("\(count)")
            .font(.system(size: 10.5, weight: .bold).monospacedDigit())
            .foregroundStyle(.black)
            .padding(.horizontal, 5)
            .frame(minWidth: 16, minHeight: 16)
            .background(Capsule().fill(.orange))
    }
}

private struct Artwork: View {
    let image: NSImage?
    let size: CGFloat
    let radius: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color.white.opacity(0.1)
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.4))
                        .foregroundStyle(.white.opacity(0.4))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

private struct ControlButton: View {
    @ObservedObject var model: NotchModel
    let symbol: String
    let size: CGFloat
    var tint: Color = .white
    let action: () -> Void

    var body: some View {
        let hovering = model.hoveredControl == symbol
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 36, height: 28)
                .background(Circle().fill(.white.opacity(hovering ? 0.12 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { model.hoveredControl = symbol } else if hovering { model.hoveredControl = nil }
        }
    }
}

private struct LevelBar: View {
    let value: CGFloat

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.2))
                Capsule().fill(.white).frame(width: max(0, min(1, value)) * geo.size.width)
            }
        }
    }
}

private struct PlayingBars: View {
    let active: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !active)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2.5) {
                ForEach(0..<4, id: \.self) { index in
                    Capsule()
                        .fill(Color.white.opacity(active ? 0.6 : 0.3))
                        .frame(width: 1.5)
                        .scaleEffect(y: scale(index, at: time), anchor: .center)
                }
            }
        }
    }

    private func scale(_ index: Int, at time: Double) -> CGFloat {
        guard active else { return 0.3 }
        let i = Double(index)
        let phase: Double = sin(time * (2.4 + i * 0.6) + i * 1.7)
        return CGFloat(0.35 + 0.65 * abs(phase))
    }
}

/// The waveform doubles as a play/pause switch: a click stops the music,
/// another starts it again. Paused, the bars lie flat.
private struct PlayPauseBars: View {
    @ObservedObject var media: MediaController

    var body: some View {
        PlayingBars(active: media.isPlaying)
            .padding(6)
            .contentShape(Rectangle())
            .onTapGesture { media.playPause() }
            .padding(-6)
            .help(media.isPlaying ? "Pause" : "Play")
    }
}

/// An agent is at work: a slowly breathing orange sparkle.
private struct WorkingSparkle: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            Image(systemName: "sparkle")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.orange)
                .opacity(0.55 + 0.45 * (0.5 + 0.5 * sin(t * 2.2)))
                .rotationEffect(.degrees(t.truncatingRemainder(dividingBy: 8) * 45))
        }
    }
}

/// Agent status beside the music: a sparkle that breathes orange while an
/// agent works (faint when all is quiet) and how many threads there are.
private struct AgentStatus: View {
    let working: Int
    let threads: Int

    var body: some View {
        HStack(spacing: 3) {
            if working > 0 {
                WorkingSparkle()
            } else {
                Image(systemName: "sparkle")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.3))
            }
            if threads > 0 {
                Text("\(threads)")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(working > 0 ? Color.orange : Color.white.opacity(0.5))
            }
        }
        .animation(.easeOut(duration: 0.2), value: working)
    }
}

// MARK: Threads

/// Expanded list of Claude and Codex threads: what each one is doing.
private struct ThreadList: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        let threads = model.threads
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 0) {
                if threads.isEmpty {
                    Text("No threads yet")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.5))
                        .frame(height: NotchModel.threadRowHeight)
                }
                ForEach(threads) { thread in
                    ThreadRow(model: model, thread: thread)
                }
            }
        }
        .frame(height: CGFloat(max(1, min(threads.count, 6))) * NotchModel.threadRowHeight)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .padding(.top, model.topInset + 8)
        .padding(.horizontal, model.hasPhysicalNotch ? 14 : 12)
        .padding(.bottom, 10)
        .frame(width: model.expandedSize.width, height: model.expandedSize.height, alignment: .top)
    }
}

private struct ThreadRow: View {
    @ObservedObject var model: NotchModel
    let thread: AgentSession

    private var title: String {
        // The thread's own title reads best; the project folder stands in for it.
        [thread.displayName, thread.title.isEmpty ? thread.folder : thread.title, thread.host]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var detail: String {
        switch thread.state {
        case .waiting:
            return model.alerts.first { $0.session == thread.session && $0.host == thread.host }?.message ?? "Needs you"
        case .working: return thread.prompt.isEmpty ? "Working…" : thread.prompt
        // An idle thread: what it was last asked, or at least where it works.
        case .done: return thread.prompt.isEmpty ? (thread.folder.isEmpty ? "Idle" : thread.folder) : thread.prompt
        }
    }

    private var age: String {
        let seconds = Int(Date().timeIntervalSince(thread.updated))
        if seconds < 60 { return "now" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        return "\(seconds / 3600)h"
    }

    @ViewBuilder private var icon: some View {
        switch thread.state {
        case .working: WorkingSparkle()
        case .waiting:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.orange)
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.green.opacity(0.8))
        }
    }

    var body: some View {
        let hovered = model.hoveredControl == thread.id
        HStack(spacing: 9) {
            icon.frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(thread.state == .done ? 0.45 : 0.65))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 6)
            Text(age)
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.4))
        }
        .padding(.horizontal, 8)
        .frame(height: NotchModel.threadRowHeight)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white.opacity(hovered ? 0.1 : 0)))
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { model.hoveredControl = thread.id } else if model.hoveredControl == thread.id { model.hoveredControl = nil }
        }
        .onTapGesture { thread.open() }
    }
}
