import Foundation

/// Keeps both Macs on the same Nook. The sources live in Dropbox, so a change
/// made on one Mac arrives on the other; once the synced files have settled,
/// Nook rebuilds and restarts itself through `tools/launch.sh`. A failed build
/// leaves the running copy alone and is not retried until the sources change again.
final class AutoUpdater {
    private let project: URL?
    private var timer: Timer?
    private var attempted: Date?
    /// Dropbox writes files one by one; wait until it has been quiet this long.
    private static let settle: TimeInterval = 30

    init() {
        let logs = (Bundle.main.object(forInfoDictionaryKey: "NookLogDirectory") as? String).map { URL(fileURLWithPath: $0) }
        project = logs?.deletingLastPathComponent()
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.check() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in self?.check() }
    }

    private func check() {
        guard let project, let binary = Bundle.main.executableURL,
              let built = modified(binary), let newest = newestSource(in: project),
              newest > built, Date().timeIntervalSince(newest) > Self.settle, attempted != newest
        else { return }
        attempted = newest
        AgentBridge.log("sources changed since this build, rebuilding")
        let script = project.appendingPathComponent("tools/launch.sh").path
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        // Detached, so the build outlives this process when it restarts Nook.
        process.arguments = ["-c", "NOOK_QUIET=1 nohup /bin/zsh \(shellQuoted(script)) >/dev/null 2>&1 &"]
        try? process.run()
    }

    private func newestSource(in project: URL) -> Date? {
        var dates: [Date] = []
        for name in ["Package.swift", "build.sh"] {
            if let date = modified(project.appendingPathComponent(name)) { dates.append(date) }
        }
        for folder in ["Sources", "Resources"] {
            let enumerator = FileManager.default.enumerator(
                at: project.appendingPathComponent(folder), includingPropertiesForKeys: [.contentModificationDateKey])
            while let url = enumerator?.nextObject() as? URL {
                if let date = modified(url) { dates.append(date) }
            }
        }
        return dates.max()
    }

    private func modified(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    private func shellQuoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
