import Foundation

/// The Claude desktop app keeps its own record of every Code session, under
/// an id of its own (`local_…`) that its `claude://code/continue` link expects,
/// next to the id Claude Code's hooks report, and with the session's title.
enum ClaudeSessions {
    struct Entry {
        let id: String
        let title: String
    }

    private static let root = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")
    /// Hook session id → the file describing it.
    private static var files: [String: URL] = [:]
    private static var lastScan = Date.distantPast
    private static let lock = NSLock()

    static func entry(for cliSession: String) -> Entry? {
        guard !cliSession.isEmpty else { return nil }
        lock.lock(); defer { lock.unlock() }
        if files[cliSession] == nil, Date().timeIntervalSince(lastScan) > 5 { scan() }
        guard let file = files[cliSession], let record = read(file),
              record["cliSessionId"] as? String == cliSession || record["lastAssistantCliSessionId"] as? String == cliSession,
              let id = record["sessionId"] as? String
        else { return nil }
        return Entry(id: id, title: record["title"] as? String ?? "")
    }

    private static func scan() {
        lastScan = Date()
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            guard url.lastPathComponent.hasPrefix("local_"), url.pathExtension == "json",
                  let record = read(url) else { continue }
            for key in ["cliSessionId", "lastAssistantCliSessionId"] {
                if let cli = record[key] as? String, !cli.isEmpty { files[cli] = url }
            }
        }
    }

    private static func read(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}
