import Foundation
import SwiftUI
import UIKit

enum Paths {
    static let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    static let support = dir(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0])
    /// Imported music lives here (visible in the Files app under On My iPhone › Pocket › Music).
    static let music = dir(docs.appendingPathComponent("Music"))
    /// Drop audio files or album folders here from the Files app, then tap "Scan Import folder".
    static let importDir = dir(docs.appendingPathComponent("Import"))
    static let art = dir(support.appendingPathComponent("Artwork"))
    static let thumbs = dir(support.appendingPathComponent("Thumbs"))

    @discardableResult
    static func dir(_ u: URL) -> URL {
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    static func size(of url: URL) -> Int64 {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            return Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        var total: Int64 = 0
        if let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let f as URL in e {
                total += Int64((try? f.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            }
        }
        return total
    }
}

/// Small JSON-file persistence in Application Support.
enum Disk {
    static func load<T: Decodable>(_ name: String, as type: T.Type) -> T? {
        let u = Paths.support.appendingPathComponent(name)
        guard let d = try? Data(contentsOf: u) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }

    static func save<T: Encodable>(_ value: T, _ name: String) {
        let u = Paths.support.appendingPathComponent(name)
        do {
            let d = try JSONEncoder().encode(value)
            try d.write(to: u, options: [.atomic])
        } catch {
            Log.add("save \(name) failed: \(error.localizedDescription)")
        }
    }
}

/// Persistent debug log (readable in Settings › Debug log), so you can see what happened while the screen was off.
enum Log {
    private static let lock = NSLock()
    private static var lines: [String] = UserDefaults.standard.stringArray(forKey: "log") ?? []
    private static let df: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f }()

    static func add(_ s: String) {
        let state: String
        if Thread.isMainThread {
            state = UIApplication.shared.applicationState == .background ? "bg" : "fg"
        } else { state = "--" }
        lock.lock()
        lines.append("\(df.string(from: Date())) [\(state)] \(s)")
        if lines.count > 400 { lines.removeFirst(lines.count - 400) }
        let copy = lines
        lock.unlock()
        UserDefaults.standard.set(copy, forKey: "log")
        print(s)
    }

    static var all: [String] { lock.lock(); defer { lock.unlock() }; return lines }
    static func clear() { lock.lock(); lines = []; lock.unlock(); UserDefaults.standard.set([String](), forKey: "log") }
}

func fmtTime(_ s: Double) -> String {
    guard s.isFinite, s >= 0 else { return "0:00" }
    let t = Int(s)
    if t >= 3600 { return String(format: "%d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60) }
    return String(format: "%d:%02d", t / 60, t % 60)
}

func fmtBytes(_ b: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: b, countStyle: .file)
}

func ago(_ d: Date?) -> String {
    guard let d else { return "never" }
    let f = RelativeDateTimeFormatter()
    f.unitsStyle = .short
    return f.localizedString(for: d, relativeTo: Date())
}

extension Color {
    /// Black or white, whichever reads on top of this colour.
    var ink: Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.299 * r + 0.587 * g + 0.114 * b > 0.6 ? .black : .white
    }

    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        let n = UInt64(s, radix: 16) ?? 0xFFFFFF
        self.init(red: Double((n >> 16) & 255) / 255, green: Double((n >> 8) & 255) / 255, blue: Double(n & 255) / 255)
    }

    var hex: String {
        let c = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(max(0, min(1, r)) * 255), Int(max(0, min(1, g)) * 255), Int(max(0, min(1, b)) * 255))
    }
}

extension String {
    var fileSafe: String {
        let bad = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let s = components(separatedBy: bad).joined(separator: "_").trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? "Untitled" : s
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
