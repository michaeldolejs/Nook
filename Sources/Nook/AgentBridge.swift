import AppKit

/// An alert from Claude or Codex that it needs something.
struct AgentAlert: Identifiable, Equatable {
    let id = UUID()
    let source: String
    let message: String
    /// Agent session the alert belongs to, so several sessions count separately.
    var session = ""
    /// The other Mac the alert comes from; empty for this Mac.
    var host = ""
    var created = Date()

    /// Name with the other Mac added when the alert is not from this one.
    var title: String { host.isEmpty ? displayName : "\(displayName) · \(host)" }

    var displayName: String {
        switch source {
        case "claude": return "Claude"
        case "codex": return "Codex"
        default: return source.capitalized
        }
    }

    /// Apps to bring forward when the alert is clicked.
    var bundleIDs: [String] {
        switch source {
        case "claude": return ["com.anthropic.claudefordesktop"]
        case "codex": return ["com.openai.codex", "com.openai.chat"]
        default: return []
        }
    }

    /// Opens the agent where it is waiting: Claude's own `claude://code/continue`
    /// link (or its list of sessions waiting for input), Codex's `codex://threads/`
    /// link. An alert from the other Mac can only bring the app forward here.
    func openApp() {
        if host.isEmpty, source == "codex", UUID(uuidString: session) != nil,
           let url = URL(string: "codex://threads/\(session.lowercased())"), NSWorkspace.shared.open(url) { return }
        if host.isEmpty, source == "claude" {
            // The app's link wants its own session id, not the one hooks report.
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
            let desktop = ClaudeSessions.entry(for: session)?.id ?? ""
            let path = desktop.isEmpty || desktop.rangeOfCharacter(from: allowed.inverted) != nil
                ? "needs-input?source=nook"
                : "continue?session=\(desktop)&source=nook"
            if let url = URL(string: "claude://code/\(path)"), NSWorkspace.shared.open(url) { return }
        }
        for id in bundleIDs {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                NSWorkspace.shared.openApplication(at: url, configuration: configuration)
                return
            }
        }
    }
}

/// One Claude or Codex thread and what it is doing.
struct AgentSession: Identifiable, Equatable {
    enum State: String {
        case waiting, working, done
        var rank: Int { self == .waiting ? 0 : self == .working ? 1 : 2 }
    }

    let source: String
    let session: String
    var host = ""
    var folder = ""
    var prompt = ""
    /// The thread's title in the Claude app, when it has one.
    var title = ""
    var state: State
    var updated: Date

    var id: String { "\(host)|\(source)|\(session)" }
    var displayName: String { AgentBridge.displayName(for: source) }

    func open() {
        var alert = AgentAlert(source: source, message: "", session: session)
        alert.host = host
        alert.openApp()
    }
}

/// Bridge between the command line (Claude and Codex hooks) and the running app.
///
///     Nook --hook claude            hook JSON arrives on standard input
///     Nook --hook codex '{…}'       JSON arrives as the last argument
///     Nook --notify <source> <text>  manual alert
///     Nook --clear <source>          the agent no longer needs the user
///     Nook --done <source>           the agent finished a turn (brief notice)
enum AgentBridge {
    static let notification = Notification.Name("local.nook.agent")
    static let cleared = Notification.Name("local.nook.agent.cleared")
    static let finished = Notification.Name("local.nook.agent.finished")

    /// Returns true when this was a command-line call and the process should exit.
    static func handleCommandLine(_ args: [String]) -> Bool {
        guard args.count >= 3 else { return false }
        log(args.dropFirst().joined(separator: " "))
        switch args[1] {
        case "--notify":
            post(source: args[2].lowercased(), message: args.dropFirst(3).joined(separator: " "))
            return true
        case "--clear":
            // Called from a hook, the session arrives as JSON on standard input.
            let json = parse(readStandardInput())
            DistributedNotificationCenter.default().postNotificationName(
                cleared, object: nil,
                userInfo: details(from: json).merging(["source": args[2].lowercased(), "session": session(from: json)]) { $1 },
                deliverImmediately: true)
            return true
        case "--done":
            let json = parse(readStandardInput())
            postFinished(source: args[2].lowercased(), json: json)
            return true
        case "--hook":
            let source = args[2].lowercased()
            let json = args.count > 3 ? parse(Data(args[3].utf8)) : parse(readStandardInput())
            // A finished turn is only a brief notice; everything else waits for the user.
            if json["type"] as? String == "agent-turn-complete" || json["hook_event_name"] as? String == "Stop" {
                postFinished(source: source, json: json)
            } else {
                post(source: source, message: message(from: json, source: source), session: session(from: json),
                     extra: details(from: json))
            }
            return true
        default:
            return false
        }
    }

    /// Hook calls and capture events go to `logs/nook-<Mac>.log` in the project
    /// folder (set at build time), so a log from either Mac can be read on the other.
    static func log(_ line: String) {
        let fallback = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Nook")
        let dir = ProjectFolder.url?.appendingPathComponent("logs") ?? fallback
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let host = Host.current().localizedName?.replacingOccurrences(of: " ", with: "-") ?? "Mac"
        let file = dir.appendingPathComponent("nook-\(host).log")
        let entry = "\(ISO8601DateFormatter().string(from: Date()))  \(line)\n"
        if let handle = try? FileHandle(forWritingTo: file) {
            handle.seekToEndOfFile()
            handle.write(Data(entry.utf8))
            try? handle.close()
        } else {
            try? Data(entry.utf8).write(to: file)
        }
    }

    /// Hooks pipe JSON in and close the pipe. A manual call from a shell may
    /// leave standard input open with nothing coming, so never wait long.
    private static func readStandardInput() -> Data {
        guard isatty(STDIN_FILENO) == 0 else { return Data() }
        var result = Data()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            result = FileHandle.standardInput.readDataToEndOfFile()
            done.signal()
        }
        return done.wait(timeout: .now() + 1) == .success ? result : Data()
    }

    private static func parse(_ data: Data) -> [String: Any] {
        if let text = String(data: data, encoding: .utf8), !text.isEmpty { log("  json: " + text.prefix(400)) }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    private static func message(from json: [String: Any], source: String) -> String {
        if let text = json["message"] as? String, !text.isEmpty { return text }
        let event = json["hook_event_name"] as? String
        let tool = json["tool_name"] as? String ?? ""
        if event == "PreToolUse" {
            switch tool {
            case "AskUserQuestion": return "Has a question for you"
            case "ExitPlanMode": return "Plan ready for review"
            default: break
            }
        }
        if event == "PreToolUse" || event == "PermissionRequest" {
            switch tool {
            case "AskUserQuestion": return "Has a question for you"
            case "ExitPlanMode": return "Plan ready for review"
            case "": return "Needs your permission"
            default: if event == "PermissionRequest" { return "Wants to use \(tool)" }
            }
        }
        // Codex `notify` types.
        switch json["type"] as? String {
        case "approval-requested": return "Needs your approval"
        case "plan-mode-prompt": return "Plan ready for review"
        case "async-question": return "Has a question for you"
        default: break
        }
        return "Needs you"
    }

    private static func session(from json: [String: Any]) -> String {
        json["session_id"] as? String ?? json["thread-id"] as? String ?? ""
    }

    private static func postFinished(source: String, json: [String: Any]) {
        DistributedNotificationCenter.default().postNotificationName(
            finished, object: nil,
            userInfo: details(from: json).merging(["source": source, "session": session(from: json)]) { $1 },
            deliverImmediately: true)
    }

    /// Where the agent works and what it was last asked, for the thread list.
    private static func details(from json: [String: Any]) -> [String: String] {
        var out: [String: String] = [:]
        if let cwd = json["cwd"] as? String, !cwd.isEmpty { out["folder"] = URL(fileURLWithPath: cwd).lastPathComponent }
        // Claude: the prompt just sent. Codex: the last message the user typed.
        let prompt = json["prompt"] as? String ?? (json["input-messages"] as? [String])?.last ?? ""
        let line = prompt.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        if !line.isEmpty { out["prompt"] = String(line.prefix(160)) }
        return out
    }

    static func displayName(for source: String) -> String {
        AgentAlert(source: source, message: "").displayName
    }

    private static func post(source: String, message: String, session: String = "", extra: [String: String] = [:]) {
        DistributedNotificationCenter.default().postNotificationName(
            notification, object: nil,
            userInfo: extra.merging(["source": source, "message": message, "session": session]) { $1 },
            deliverImmediately: true)
    }

    static func alert(from note: Notification) -> AgentAlert? {
        guard let source = note.userInfo?["source"] as? String else { return nil }
        let message = (note.userInfo?["message"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Needs you"
        return AgentAlert(source: source, message: message, session: note.userInfo?["session"] as? String ?? "")
    }
}
