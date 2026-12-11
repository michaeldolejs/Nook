import Foundation

/// Settings keys. Everything tunable lives here in one place.
enum Prefs {
    static let openOnHover = "openOnHover"
    static let openDelay = "openDelay"
    static let closeDelay = "closeDelay"
    static let displayMode = "displayMode"          // "main" | "notch"
    static let fakeNotchWidth = "fakeNotchWidth"
    static let fakeActiveWidth = "fakeActiveWidth"
    static let outline = "outline"
    static let showDockIcon = "showDockIcon"
    static let hideOnCapture = "hideOnCapture"
    static let hideDuringCalls = "hideDuringCalls"
    static let hideFromScreenshots = "hideFromScreenshots"
    static let hideInMissionControl = "hideInMissionControl"
    static let showDuringRemoteDesktop = "showDuringRemoteDesktop"

    static let showMedia = "showMedia"
    static let musicSource = "musicSource"          // "spotify" | "music" | "both"
    static let mediaIdle = "mediaIdle"
    static let showTrackChange = "showTrackChange"
    static let hoverTitleOnly = "hoverTitleOnly"
    static let showVolume = "showVolume"
    static let volumeDuration = "volumeDuration"
    static let showBattery = "showBattery"
    static let showDevice = "showDevice"
    static let noticeDuration = "noticeDuration"
    static let showAgents = "showAgents"
    static let agentSound = "agentSound"
    static let showAgentDone = "showAgentDone"
    static let showWorking = "showWorking"
    static let shareAcrossMacs = "shareAcrossMacs"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            openOnHover: true,
            openDelay: 0.25,
            closeDelay: 0.35,
            displayMode: "main",
            fakeNotchWidth: 150.0,
            fakeActiveWidth: 260.0,
            outline: true,
            showDockIcon: false,
            hideOnCapture: true,
            hideDuringCalls: false,
            hideFromScreenshots: false,
            hideInMissionControl: true,
            showDuringRemoteDesktop: true,
            showMedia: true,
            musicSource: "spotify",
            mediaIdle: 3.0,
            showTrackChange: true,
            hoverTitleOnly: true,
            showVolume: false,
            volumeDuration: 1.0,
            showBattery: true,
            showDevice: true,
            noticeDuration: 3.0,
            showAgents: true,
            agentSound: false,
            showAgentDone: true,
            showWorking: true,
            shareAcrossMacs: true,
        ])
    }

    static func bool(_ key: String) -> Bool { UserDefaults.standard.bool(forKey: key) }
    static func double(_ key: String) -> Double { UserDefaults.standard.double(forKey: key) }
    static func string(_ key: String) -> String { UserDefaults.standard.string(forKey: key) ?? "" }
}
