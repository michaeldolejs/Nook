import ServiceManagement
import SwiftUI

/// View state for the settings window. It lives in an object owned by the app
/// rather than in `@State`: on Command Line Tools without Xcode, `@State` is a
/// macro whose plugin is missing, so it does not compile there.
final class SettingsState: ObservableObject {
    @Published var pane: SettingsView.Pane = .general
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
}

struct SettingsView: View {
    @ObservedObject var state: SettingsState
    @AppStorage(Prefs.openOnHover) private var openOnHover = true
    @AppStorage(Prefs.openDelay) private var openDelay = 0.25
    @AppStorage(Prefs.closeDelay) private var closeDelay = 0.35
    @AppStorage(Prefs.displayMode) private var displayMode = "main"
    @AppStorage(Prefs.fakeNotchWidth) private var fakeNotchWidth = 150.0
    @AppStorage(Prefs.fakeActiveWidth) private var fakeActiveWidth = 260.0
    @AppStorage(Prefs.outline) private var outline = true
    @AppStorage(Prefs.showDockIcon) private var showDockIcon = false
    @AppStorage(Prefs.hideOnCapture) private var hideOnCapture = true
    @AppStorage(Prefs.hideDuringCalls) private var hideDuringCalls = false
    @AppStorage(Prefs.hideFromScreenshots) private var hideFromScreenshots = false
    @AppStorage(Prefs.hideInMissionControl) private var hideInMissionControl = true
    @AppStorage(Prefs.showDuringRemoteDesktop) private var showDuringRemoteDesktop = true

    @AppStorage(Prefs.showMedia) private var showMedia = true
    @AppStorage(Prefs.musicSource) private var musicSource = "spotify"
    @AppStorage(Prefs.mediaIdle) private var mediaIdle = 3.0
    @AppStorage(Prefs.showTrackChange) private var showTrackChange = true
    @AppStorage(Prefs.hoverTitleOnly) private var hoverTitleOnly = true
    @AppStorage(Prefs.showVolume) private var showVolume = false
    @AppStorage(Prefs.volumeDuration) private var volumeDuration = 1.0
    @AppStorage(Prefs.showBattery) private var showBattery = true
    @AppStorage(Prefs.showDevice) private var showDevice = true
    @AppStorage(Prefs.noticeDuration) private var noticeDuration = 3.0
    @AppStorage(Prefs.showAgents) private var showAgents = true
    @AppStorage(Prefs.agentSound) private var agentSound = false
    @AppStorage(Prefs.showAgentDone) private var showAgentDone = true
    @AppStorage(Prefs.showWorking) private var showWorking = true
    @AppStorage(Prefs.shareAcrossMacs) private var shareAcrossMacs = true



    /// Sidebar entries, each with its own tile colour.
    enum Pane: String, CaseIterable, Identifiable {
        case general = "General"
        case notifications = "Notifications"
        case playing = "Now Playing"
        case agents = "Claude & Codex"

        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .general: return "gearshape.fill"
            case .notifications: return "bell.fill"
            case .playing: return "play.fill"
            case .agents: return "sparkle"
            }
        }
        var color: Color {
            switch self {
            case .general: return .gray
            case .notifications: return .purple
            case .playing: return .pink
            case .agents: return .orange
            }
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Tile(pane: state.pane, size: 26)
                    Text(state.pane.rawValue).font(.system(size: 17, weight: .semibold))
                }
                .padding(.horizontal, 22)
                .padding(.top, 18)
                .padding(.bottom, 2)

                Group {
                    switch state.pane {
                    case .general: general
                    case .notifications: notices
                    case .playing: playing
                    case .agents: agents
                    }
                }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: 680, height: 500)
        .background(.regularMaterial)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Pane.allCases) { item in
                Button { state.pane = item } label: {
                    HStack(spacing: 9) {
                        Tile(pane: item, size: 22)
                        Text(item.rawValue).font(.system(size: 13, weight: .medium))
                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(state.pane == item ? 0.1 : 0)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
            }
            Spacer()
            Text("Nook 0.1")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 8)
        }
        .padding(.horizontal, 10)
        .padding(.top, 46)
        .padding(.bottom, 14)
        .frame(width: 190)
    }

    private struct Tile: View {
        let pane: Pane
        let size: CGFloat

        var body: some View {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(pane.color.gradient)
                .frame(width: size, height: size)
                .overlay(Image(systemName: pane.symbol)
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(.white))
        }
    }

    private var general: some View {
        Form {
            Section {
                Toggle("Launch at login", isOn: $state.launchAtLogin)
                    .onChange(of: state.launchAtLogin) { _, enabled in
                        do {
                            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        } catch {
                            state.launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
                Toggle("Show icon in Dock", isOn: $showDockIcon)
                Picker("Display on", selection: $displayMode) {
                    Text("Main display").tag("main")
                    Text("Display with notch").tag("notch")
                }
                Toggle("Contrast outline", isOn: $outline)
            }
            Section("Opening") {
                Toggle("Open on hover", isOn: $openOnHover)
                if openOnHover {
                    slider("Open delay", value: $openDelay, range: 0...1, unit: "s")
                }
                slider("Close delay", value: $closeDelay, range: 0.1...1.5, unit: "s")
            }
            Section("Displays without a notch") {
                slider("Idle width", value: $fakeNotchWidth, range: 100...260, unit: "pt", digits: 0)
                slider("Active width", value: $fakeActiveWidth, range: 180...420, unit: "pt", digits: 0)
            }
            Section {
                Toggle("Hide while sharing or recording", isOn: $hideOnCapture)
                if hideOnCapture {
                    Toggle("Also hide during calls without sharing", isOn: $hideDuringCalls)
                    Toggle("Keep showing during Chrome Remote Desktop", isOn: $showDuringRemoteDesktop)
                }
                Toggle("Hide from screenshots", isOn: $hideFromScreenshots)
                Toggle("Hide in Mission Control", isOn: $hideInMissionControl)
            } header: {
                Text("Screen capture")
            } footer: {
                Text("While the microphone is on, the system cannot tell a call with sharing from one without. The second option therefore hides Nook during every call.")
            }
        }
    }

    private var notices: some View {
        Form {
            Section {
                Toggle("Show volume changes", isOn: $showVolume)
                slider("Duration", value: $volumeDuration, range: 0.5...4, unit: "s", digits: 1)
                if showVolume && !MediaKeyTap.isTrusted {
                    LabeledContent("Accessibility permission needed to replace the system overlay") {
                        Button("Open Settings") {
                            MediaKeyTap.requestTrust()
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                        }
                    }
                }
            } header: {
                Text("Sound")
            } footer: {
                Text("With this on, Nook handles the volume keys itself and the system volume overlay stays hidden.")
            }
            Section("Battery and devices") {
                Toggle("Charger connected and disconnected", isOn: $showBattery)
                Toggle("Audio output changes (headphones)", isOn: $showDevice)
                slider("Duration", value: $noticeDuration, range: 1...8, unit: "s", digits: 1)
            }
        }
    }

    private var playing: some View {
        Form {
            Section {
                Picker("Source", selection: $musicSource) {
                    Text("Spotify").tag("spotify")
                    Text("Music").tag("music")
                    Text("Spotify and Music").tag("both")
                }
                Toggle("Show what is playing when collapsed", isOn: $showMedia)
                slider("Hide after pausing for", value: $mediaIdle, range: 0...30, unit: "s", digits: 0)
                Toggle("Show a new song’s title under the notch", isOn: $showTrackChange)
                Toggle("On a notch, hovering shows only the song’s title (a click opens the player)", isOn: $hoverTitleOnly)
            } footer: {
                Text("Nook only follows the chosen music app. Video in a browser, Netflix, YouTube or any other player never appears.")
            }
        }
    }

    private var agents: some View {
        Form {
            Section {
                Toggle("Show when Claude or Codex needs something", isOn: $showAgents)
                Toggle("Briefly show when they finish", isOn: $showAgentDone)
                Toggle("Show while they are working", isOn: $showWorking)
                Toggle("Share alerts with my other Mac (via Dropbox)", isOn: $shareAcrossMacs)
                Toggle("Play sound", isOn: $agentSound)
            } footer: {
                Text("An alert takes the place of music in the notch and stays until it is resolved: the agent carries on, you click the alert, or you dismiss it. Alerts are sent by hooks, see hooks/README.md in the project folder.")
            }
            Section {
                Button("Send a test alert") {
                    DistributedNotificationCenter.default().postNotificationName(
                        AgentBridge.notification, object: nil,
                        userInfo: ["source": "claude", "message": "Test alert"],
                        deliverImmediately: true)
                }
            }
        }
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, unit: String, digits: Int = 2) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: value, in: range)
                    .controlSize(.small)
                Text("\(value.wrappedValue, specifier: "%.\(digits)f") \(unit)")
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 52, alignment: .trailing)
            }
            .frame(width: 200)
        }
    }
}
