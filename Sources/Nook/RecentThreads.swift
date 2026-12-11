import Foundation

/// The most recent Claude and Codex threads, read from the apps' own records:
/// Claude keeps one file per Code session, Codex an index of thread names.
/// Read in the background, newest files first, so it stays cheap.
enum RecentThreads {
    static let limit = 10

    static func load() -> [AgentSession] {
        let all = claude() + codex()
        return Array(all.sorted { $0.updated > $1.updated }.prefix(limit))
    }

    private static func claude() -> [AgentSession] {
        let root = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        var files: [(URL, Date)] = []
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys)
        while let url = enumerator?.nextObject() as? URL {
            guard url.lastPathComponent.hasPrefix("local_"), url.pathExtension == "json",
                  let date = (try? url.resourceValues(forKeys: Set(keys)))?.contentModificationDate else { continue }
            files.append((url, date))
        }
        // A session's file changes whenever it is used, so the newest files hold
        // the newest sessions; a few extra make up for archived ones. Files
        // that did not change since the last look are not read again.
        let newest = files.sorted { $0.1 > $1.1 }.prefix(limit + 6)
        lock.lock(); defer { lock.unlock() }
        var next: [URL: (Date, AgentSession?)] = [:]
        let threads = newest.compactMap { url, date -> AgentSession? in
            let thread = cache[url].flatMap { $0.0 == date ? $0.1 : nil } ?? read(url, modified: date)
            next[url] = (date, thread)
            return thread
        }
        cache = next
        return threads
    }

    private static var cache: [URL: (Date, AgentSession?)] = [:]
    private static let lock = NSLock()

    private static func read(_ url: URL, modified date: Date) -> AgentSession? {
        guard let data = try? Data(contentsOf: url),
              let record = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              record["isArchived"] as? Bool != true,
              let cli = record["cliSessionId"] as? String, !cli.isEmpty else { return nil }
        let activity = (record["lastActivityAt"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) } ?? date
        // The app opens a turn when it starts working and marks its edge when
        // the turn ends: an open turn is a busy session. One quiet for long
        // was cut off (the app closed), not busy.
        let opened = record["turnOpenAt"] as? Double ?? 0
        let edge = record["lastTurnEdgeAt"] as? Double ?? 0
        let busy = opened > edge && Date().timeIntervalSince(activity) < 15 * 60
        let cwd = record["cwd"] as? String ?? ""
        return AgentSession(source: "claude", session: cli,
                            folder: cwd.isEmpty ? "" : URL(fileURLWithPath: cwd).lastPathComponent,
                            title: record["title"] as? String ?? "", state: busy ? .working : .done, updated: activity)
    }

    private static func codex() -> [AgentSession] {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/session_index.jsonl")
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        // Only the tail: the index grows by a line per rename or update.
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > 65_536 ? size - 65_536 : 0)
        let text = String(decoding: handle.readDataToEndOfFile(), as: UTF8.self)
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var latest: [String: AgentSession] = [:]
        for line in text.split(separator: "\n") {
            guard let json = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  let id = json["id"] as? String,
                  let date = (json["updated_at"] as? String).flatMap(parser.date) else { continue }
            if let known = latest[id], known.updated >= date { continue }
            latest[id] = AgentSession(source: "codex", session: id, title: json["thread_name"] as? String ?? "",
                                      state: .done, updated: date)
        }
        return Array(latest.values)
    }
}
