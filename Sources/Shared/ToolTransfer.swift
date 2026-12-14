import Foundation

/// Moves Koine, Earwise, Claude Remote and Prompter Cam data from Pocket (where those tools used to live)
/// into the separate Tools app. The two apps can't see each other's storage, so Pocket writes one file into
/// its Files-app folder and Tools imports it.
enum ToolTransfer {
    static let fileName = "Tools transfer.plist"
    private static let keys = ["earwise-v1", "earwise", "prefs", "seeded", "cr.hosts", "cr.fontSize", "cr.lastCwd"]
    private static let prefixes = ["pos_"]

    private static var docs: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    private static var support: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0] }

    private static var files: [(root: String, base: URL, rel: String)] {
        var out: [(String, URL, String)] = [("support", support, "koine-progress.json")]
        let scripts = docs.appendingPathComponent("scripts")
        for f in (try? FileManager.default.contentsOfDirectory(atPath: scripts.path)) ?? [] {
            out.append(("documents", docs, "scripts/" + f))
        }
        return out
    }

    /// Is there any tool data here worth moving?
    static var hasData: Bool {
        let d = UserDefaults.standard
        if keys.contains(where: { d.object(forKey: $0) != nil && $0 != "seeded" }) { return true }
        return FileManager.default.fileExists(atPath: support.appendingPathComponent("koine-progress.json").path)
            || FileManager.default.fileExists(atPath: docs.appendingPathComponent("scripts/index.json").path)
    }

    /// Pocket: write the transfer file into Documents (Files › On My iPhone › Pocket).
    static func export() throws -> URL {
        var fileMap: [String: Data] = [:]
        for f in files {
            if let data = try? Data(contentsOf: f.base.appendingPathComponent(f.rel)) { fileMap[f.root + "/" + f.rel] = data }
        }
        var defs: [String: Any] = [:]
        for (k, v) in UserDefaults.standard.dictionaryRepresentation()
        where keys.contains(k) || prefixes.contains(where: { k.hasPrefix($0) }) {
            defs[k] = v
        }
        let plist: [String: Any] = ["version": 1, "files": fileMap, "defaults": defs]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        let url = docs.appendingPathComponent(fileName)
        try data.write(to: url, options: .atomic)
        return url
    }

    /// Tools: restore everything from a transfer file. Returns how many items were restored.
    @discardableResult
    static func importFile(_ url: URL) throws -> Int {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var n = 0
        for (path, blob) in plist["files"] as? [String: Data] ?? [:] {
            let parts = path.split(separator: "/", maxSplits: 1).map(String.init)
            guard parts.count == 2, !parts[1].contains("..") else { continue }
            let base = parts[0] == "support" ? support : docs
            let dest = base.appendingPathComponent(parts[1])
            try? FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try blob.write(to: dest, options: .atomic)
            n += 1
        }
        for (k, v) in plist["defaults"] as? [String: Any] ?? [:]
        where keys.contains(k) || prefixes.contains(where: { k.hasPrefix($0) }) {
            UserDefaults.standard.set(v, forKey: k)
            n += 1
        }
        return n
    }
}
