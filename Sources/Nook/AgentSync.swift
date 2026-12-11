import Foundation

/// Shares agent alerts and busy sessions between Macs through the synced
/// project folder (`state/agents-<Mac>.json`, next to `logs/`). Each Mac writes
/// only its own file and reads the others, so Dropbox never has to merge.
final class AgentSync {
    /// Alerts and the number of busy sessions on another Mac.
    var onRemote: ((_ host: String, _ alerts: [AgentAlert], _ threads: [AgentSession]) -> Void)?

    private let directory: URL?
    private let host = AgentSync.shortName(Host.current().localizedName ?? "Mac")
    private var timer: Timer?
    private var lastWritten = Data()
    private var lastWriteDate = Date.distantPast
    private var knownHosts = Set<String>()

    /// A Mac that has not written for this long is asleep or off.
    private static let staleAfter: TimeInterval = 15 * 60
    /// Even a live Mac's alert stops counting after a while.
    private static let alertLifetime: TimeInterval = 6 * 3600

    init() {
        let logs = (Bundle.main.object(forInfoDictionaryKey: "NookLogDirectory") as? String).map { URL(fileURLWithPath: $0) }
        directory = logs?.deletingLastPathComponent().appendingPathComponent("state")
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.read() }
        read()
    }

    /// Writes this Mac's state. Unchanged state is rewritten once a minute as
    /// a heartbeat, so the other Mac can tell this one is still awake.
    func publish(alerts: [AgentAlert], threads: [AgentSession]) {
        guard let directory else { return }
        let enabled = Prefs.bool(Prefs.shareAcrossMacs)
        let entries = enabled ? alerts.filter { $0.host.isEmpty }.map {
            ["source": $0.source, "message": $0.message, "session": $0.session,
             "created": $0.created.timeIntervalSince1970] as [String: Any]
        } : []
        let shared = enabled ? threads.filter { $0.host.isEmpty }.map {
            ["source": $0.source, "session": $0.session, "folder": $0.folder, "prompt": $0.prompt,
             "state": $0.state.rawValue, "updated": $0.updated.timeIntervalSince1970] as [String: Any]
        } : []
        let body: [String: Any] = ["alerts": entries, "threads": shared]
        guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]) else { return }
        guard data != lastWritten || Date().timeIntervalSince(lastWriteDate) > 60 else { return }
        var stamped = body
        stamped["updated"] = Date().timeIntervalSince1970
        guard let out = try? JSONSerialization.data(withJSONObject: stamped, options: [.sortedKeys]) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? out.write(to: file(for: host), options: .atomic)
        lastWritten = data
        lastWriteDate = Date()
    }

    private func read() {
        guard let directory else { return }
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        var seen = Set<String>()
        for url in files where url.lastPathComponent.hasPrefix("agents-") && url.pathExtension == "json" {
            let name = String(url.deletingPathExtension().lastPathComponent.dropFirst("agents-".count))
            guard name != host else { continue }
            seen.insert(name)
            guard Prefs.bool(Prefs.shareAcrossMacs),
                  let data = try? Data(contentsOf: url),
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let updated = json["updated"] as? Double,
                  Date().timeIntervalSince1970 - updated < Self.staleAfter
            else {
                onRemote?(name, [], [])
                continue
            }
            let alerts = (json["alerts"] as? [[String: Any]] ?? []).compactMap { entry -> AgentAlert? in
                guard let source = entry["source"] as? String else { return nil }
                let created = Date(timeIntervalSince1970: entry["created"] as? Double ?? updated)
                guard Date().timeIntervalSince(created) < Self.alertLifetime else { return nil }
                var alert = AgentAlert(source: source, message: entry["message"] as? String ?? "Needs you",
                                       session: entry["session"] as? String ?? "")
                alert.host = name
                alert.created = created
                return alert
            }
            let threads = (json["threads"] as? [[String: Any]] ?? []).compactMap { entry -> AgentSession? in
                guard let source = entry["source"] as? String, let session = entry["session"] as? String,
                      let state = AgentSession.State(rawValue: entry["state"] as? String ?? "") else { return nil }
                return AgentSession(source: source, session: session, host: name,
                                    folder: entry["folder"] as? String ?? "", prompt: entry["prompt"] as? String ?? "",
                                    state: state, updated: Date(timeIntervalSince1970: entry["updated"] as? Double ?? updated))
            }
            onRemote?(name, alerts, threads)
        }
        // A Mac whose file disappeared takes its alerts with it.
        for gone in knownHosts.subtracting(seen) { onRemote?(gone, [], []) }
        knownHosts = seen
    }

    private func file(for host: String) -> URL {
        directory!.appendingPathComponent("agents-\(host).json")
    }

    /// "Michael’s Mac Studio" → "Mac Studio", "MichDol's MacBook Air" → "MacBook Air".
    static func shortName(_ name: String) -> String {
        for mark in ["’s ", "'s "] {
            if let range = name.range(of: mark) { return String(name[range.upperBound...]) }
        }
        return name
    }
}
