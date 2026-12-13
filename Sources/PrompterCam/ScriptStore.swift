import Foundation
import Observation

struct Script: Identifiable, Codable, Hashable {
    let id: UUID
    var title: String
    var updated: Date
}

/// Scripts live as plain text files plus a small JSON index in Documents/scripts
/// (visible in the Files app, so .txt files can be dropped in or copied out).
@Observable
final class ScriptStore {
    private(set) var scripts: [Script] = []
    private let dir: URL

    init() {
        dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("scripts", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        load()
        if scripts.isEmpty && !UserDefaults.standard.bool(forKey: "seeded") {
            create(title: "Welcome", text: Self.sample)
            UserDefaults.standard.set(true, forKey: "seeded")
        }
    }

    private var indexURL: URL { dir.appendingPathComponent("index.json") }
    private func textURL(_ id: UUID) -> URL { dir.appendingPathComponent("\(id.uuidString).txt") }

    private func load() {
        guard let d = try? Data(contentsOf: indexURL),
              let list = try? JSONDecoder().decode([Script].self, from: d) else { return }
        scripts = list.sorted { $0.updated > $1.updated }
    }

    private func saveIndex() {
        if let d = try? JSONEncoder().encode(scripts) { try? d.write(to: indexURL, options: .atomic) }
    }

    func text(_ id: UUID) -> String {
        (try? String(contentsOf: textURL(id), encoding: .utf8)) ?? ""
    }

    func preview(_ id: UUID) -> String {
        let t = text(id).prefix(200)
        return t.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    @discardableResult
    func create(title: String, text: String = "") -> Script {
        let s = Script(id: UUID(), title: title, updated: Date())
        try? text.write(to: textURL(s.id), atomically: true, encoding: .utf8)
        scripts.insert(s, at: 0)
        saveIndex()
        return s
    }

    func save(_ id: UUID, title: String, text: String) {
        try? text.write(to: textURL(id), atomically: true, encoding: .utf8)
        if let i = scripts.firstIndex(where: { $0.id == id }) {
            scripts[i].title = title
            scripts[i].updated = Date()
        } else {
            scripts.append(Script(id: id, title: title, updated: Date()))
        }
        scripts.sort { $0.updated > $1.updated }
        saveIndex()
    }

    func delete(_ id: UUID) {
        try? FileManager.default.removeItem(at: textURL(id))
        scripts.removeAll { $0.id == id }
        saveIndex()
    }

    static let sample = """
    Welcome to Prompter Cam.

    Press record and this text scrolls by itself, or switch on voice follow and it moves along as you speak.

    Keep your eyes on the line next to the orange marker. It sits as close to the camera as the screen allows, so you look like you're talking straight down the lens.

    Tap the text to pause. Drag it to jump around. Use the speed and size buttons to make it comfortable.

    Camera settings, like 4K, frame rate, HDR and the grid, are behind the gear button.
    """
}
