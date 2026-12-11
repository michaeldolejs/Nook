import Foundation

/// The Nook project folder in Dropbox (sources, logs, shared state). The path is
/// set at build time; if that folder was renamed or moved since, Nook finds
/// its sources again one level down in Dropbox, so it never writes into a
/// folder that no longer exists (which Dropbox would bring back to life).
enum ProjectFolder {
    static let url: URL? = locate()

    private static func locate() -> URL? {
        let fm = FileManager.default
        let built = (Bundle.main.object(forInfoDictionaryKey: "NookLogDirectory") as? String)
            .map { URL(fileURLWithPath: $0).deletingLastPathComponent() }
        if let built, fm.fileExists(atPath: built.appendingPathComponent("Package.swift").path) { return built }
        let dropbox = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/CloudStorage/Dropbox")
        let folders = (try? fm.contentsOfDirectory(at: dropbox, includingPropertiesForKeys: nil)) ?? []
        for folder in folders {
            let candidate = folder.appendingPathComponent("Nook")
            if fm.fileExists(atPath: candidate.appendingPathComponent("Package.swift").path),
               fm.fileExists(atPath: candidate.appendingPathComponent("Sources/Nook").path) { return candidate }
        }
        return nil
    }
}
