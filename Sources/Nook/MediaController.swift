import AppKit

/// What is playing in Spotify or Music.
/// Changes arrive through both apps' distributed notifications; control and artwork use AppleScript.
final class MediaController: ObservableObject {
    enum Source: String {
        case spotify = "Spotify"
        case music = "Music"

        var bundleID: String { self == .spotify ? "com.spotify.client" : "com.apple.Music" }
        var notification: Notification.Name {
            Notification.Name(self == .spotify ? "com.spotify.client.PlaybackStateChanged" : "com.apple.Music.playerInfo")
        }
        /// Whether the user wants this app followed at all.
        var isEnabled: Bool {
            let choice = Prefs.string(Prefs.musicSource)
            return choice == "both" || choice == (self == .spotify ? "spotify" : "music")
        }
        var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }
    }

    @Published var title = ""
    @Published var artist = ""
    @Published var isPlaying = false
    @Published var artwork: NSImage?
    @Published var source: Source?
    /// Track length in seconds, and the last known position with the time it was valid.
    @Published var duration: Double = 0
    @Published private var anchorPosition: Double = 0
    @Published private var anchorDate = Date()

    var hasTrack: Bool { !title.isEmpty }

    private let queue = DispatchQueue(label: "nook.media.script")
    private var artworkKey = ""

    func start() {
        for src in [Source.spotify, .music] {
            DistributedNotificationCenter.default().addObserver(
                forName: src.notification, object: nil, queue: .main
            ) { [weak self] note in
                self?.handle(note.userInfo ?? [:], from: src)
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let self, let src = self.source,
                  let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == src.bundleID else { return }
            self.clear()
        }
        // Re-read when the chosen source changes in settings.
        NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            let choice = Prefs.string(Prefs.musicSource)
            guard choice != self.lastSourceChoice else { return }
            self.lastSourceChoice = choice
            if let current = self.source, !current.isEnabled { self.clear() }
            self.refresh()
        }
        lastSourceChoice = Prefs.string(Prefs.musicSource)
        refresh()
    }

    private var lastSourceChoice = ""

    func position(at date: Date) -> Double {
        let elapsed = isPlaying ? date.timeIntervalSince(anchorDate) : 0
        return min(max(0, anchorPosition + elapsed), max(duration, 0))
    }

    func seek(to seconds: Double) {
        guard let src = source, src.isRunning, duration > 0 else { return }
        let target = min(max(0, seconds), duration)
        setPosition(target)
        run("tell application \"\(src.rawValue)\" to set player position to \(Int(target))") { _ in }
    }

    private func setPosition(_ seconds: Double) {
        anchorPosition = seconds
        anchorDate = Date()
    }

    private func queryPosition(_ src: Source) {
        run("tell application \"\(src.rawValue)\" to return player position") { [weak self] out in
            guard let self, self.source == src,
                  let value = Double((out ?? "").replacingOccurrences(of: ",", with: ".")) else { return }
            self.setPosition(value)
        }
    }

    // MARK: Control

    func playPause() { command("playpause") }
    func next() { command("next track") }
    func previous() { command("previous track") }

    func openSourceApp() {
        guard let src = source,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: src.bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    private func command(_ cmd: String) {
        guard let src = source, src.isRunning else { return }
        run("tell application \"\(src.rawValue)\" to \(cmd)") { _ in }
    }

    // MARK: State

    private func handle(_ info: [AnyHashable: Any], from src: Source) {
        guard src.isEnabled else { return }
        let state = info["Player State"] as? String ?? ""
        if state == "Stopped" {
            if source == src { clear() }
            return
        }
        let playing = state == "Playing"
        // A paused player does not take over from one that is playing.
        if !playing, let current = source, current != src, isPlaying { return }

        source = src
        isPlaying = playing
        // Spotify sends the length as "Duration", Music as "Total Time", both in milliseconds.
        let millis = (info["Duration"] as? NSNumber ?? info["Total Time"] as? NSNumber)?.doubleValue ?? 0
        if millis > 0 { duration = millis / 1000 }
        setPosition(position(at: Date()))
        queryPosition(src)
        title = info["Name"] as? String ?? ""
        artist = info["Artist"] as? String ?? ""
        loadArtwork(for: src, key: "\(src.rawValue)|\(title)|\(artist)|\(info["Album"] as? String ?? "")")
    }

    private func clear() {
        title = ""
        artist = ""
        isPlaying = false
        artwork = nil
        source = nil
        artworkKey = ""
        duration = 0
        setPosition(0)
    }

    /// One-off load at launch, only from apps that are already running.
    private func refresh() {
        for src in [Source.spotify, .music] where src.isEnabled && src.isRunning {
            let script = """
            tell application "\(src.rawValue)"
                if player state is stopped then return ""
                return (name of current track) & tab & (artist of current track) & tab & (album of current track) & tab & (player state as string) & tab & (duration of current track)
            end tell
            """
            run(script) { [weak self] out in
                guard let self, let out, !out.isEmpty else { return }
                let parts = out.components(separatedBy: "\t")
                guard parts.count >= 4 else { return }
                self.handle([
                    "Name": parts[0], "Artist": parts[1], "Album": parts[2],
                    "Player State": parts[3] == "playing" ? "Playing" : "Paused",
                    "Duration": NSNumber(value: Self.millis(parts.count > 4 ? parts[4] : "", from: src)),
                ], from: src)
            }
        }
    }

    /// Spotify returns the length in milliseconds, Music in seconds.
    private static func millis(_ text: String, from src: Source) -> Double {
        let value = Double(text.replacingOccurrences(of: ",", with: ".")) ?? 0
        return src == .spotify ? value : value * 1000
    }

    // MARK: Artwork

    private func loadArtwork(for src: Source, key: String) {
        guard key != artworkKey else { return }
        artworkKey = key
        switch src {
        case .spotify:
            run("tell application \"Spotify\" to return artwork url of current track") { [weak self] out in
                guard let self, let out, let url = URL(string: out) else { return }
                URLSession.shared.dataTask(with: url) { data, _, _ in
                    guard let data, let image = NSImage(data: data) else { return }
                    DispatchQueue.main.async { if self.artworkKey == key { self.artwork = image } }
                }.resume()
            }
        case .music:
            let path = NSTemporaryDirectory() + "nook-artwork"
            let script = """
            tell application "Music"
                if (count of artworks of current track) is 0 then return ""
                set d to raw data of artwork 1 of current track
            end tell
            set f to open for access POSIX file "\(path)" with write permission
            set eof f to 0
            write d to f
            close access f
            return "ok"
            """
            run(script) { [weak self] out in
                guard let self, self.artworkKey == key else { return }
                self.artwork = out == "ok" ? NSImage(contentsOfFile: path) : nil
            }
        }
    }

    // MARK: AppleScript

    private func run(_ script: String, completion: @escaping (String?) -> Void) {
        queue.async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = Pipe()
            do { try process.run() } catch {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let out = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let ok = process.terminationStatus == 0
            DispatchQueue.main.async { completion(ok ? out : nil) }
        }
    }
}
