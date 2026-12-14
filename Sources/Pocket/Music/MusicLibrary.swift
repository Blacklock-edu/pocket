import Foundation
import AVFoundation
import UIKit
import ImageIO
import UniformTypeIdentifiers
import Observation

struct Track: Codable, Identifiable, Hashable {
    var id = UUID()
    var file: String          // path relative to Documents/Music
    var title: String
    var artist: String = ""
    var album: String
    var trackNo: Int?
    var duration: Double = 0
    var added = Date()
    /// Hash key of this song's own embedded artwork (ArtStore), if it has any.
    var art: String?
    /// Embedded artwork has been looked for (older libraries are scanned once in the background).
    var artChecked: Bool?

    var url: URL { Paths.music.appendingPathComponent(file) }
}

struct Artist: Identifiable, Hashable {
    var name: String
    var tracks: [Track]
    var id: String { name }
}

struct Album: Identifiable, Hashable {
    var name: String
    var tracks: [Track]
    var id: String { name }
    var artist: String {
        let a = Set(tracks.map(\.artist).filter { !$0.isEmpty })
        return a.count == 1 ? a.first! : (a.isEmpty ? "" : "Various artists")
    }
    var duration: Double { tracks.reduce(0) { $0 + $1.duration } }
}

/// Music lives as real files in Documents/Music/<album>/ (visible in the Files app), with a JSON index alongside.
@Observable final class MusicLibrary {
    static let shared = MusicLibrary()
    static let singles = "Singles"

    var tracks: [Track] { didSet { Disk.save(tracks, "library.json"); rebuild() } }
    var lastPlayed: [String: Date] { didSet { Disk.save(lastPlayed, "lastPlayed.json") } }
    private(set) var albums: [Album] = []
    private(set) var byId: [UUID: Track] = [:]
    var importing: String?
    /// Bumped when artwork changes so art views reload.
    private(set) var artVersion = 0
    private(set) var albumKeys: [String: ArtKey] = [:]
    /// Songs by artist, artists sorted by name.
    private(set) var artists: [Artist] = []

    private init() {
        tracks = Disk.load("library.json", as: [Track].self) ?? []
        lastPlayed = Disk.load("lastPlayed.json", as: [String: Date].self) ?? [:]
        rebuild()
    }

    private static func cmp(_ a: String, _ b: String) -> Bool { a.localizedStandardCompare(b) == .orderedAscending }

    private func rebuild() {
        byId = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        let groups = Dictionary(grouping: tracks, by: \.album)
        albums = groups.map { name, list in
            Album(name: name, tracks: list.sorted {
                switch ($0.trackNo, $1.trackNo) {
                case let (a?, b?) where a != b: return a < b
                default: return Self.cmp(($0.file as NSString).lastPathComponent, ($1.file as NSString).lastPathComponent)
                }
            })
        }
        .sorted {
            let a = lastPlayed[$0.name] ?? .distantPast, b = lastPlayed[$1.name] ?? .distantPast
            return a != b ? a > b : Self.cmp($0.name, $1.name)
        }
        rebuildArtKeys()
        artists = Dictionary(grouping: tracks.filter { !$0.artist.isEmpty }, by: \.artist)
            .map { Artist(name: $0.key, tracks: $0.value.sorted { Self.cmp($0.title, $1.title) }) }
            .sorted { Self.cmp($0.name, $1.name) }
    }

    private func rebuildArtKeys() {
        var keys: [String: ArtKey] = [:]
        for a in albums {
            if ArtStore.shared.exists(.album(a.name)) { keys[a.name] = .album(a.name) }
            else if let h = a.tracks.first(where: { $0.art != nil })?.art { keys[a.name] = .song(h) }
            else { keys[a.name] = ArtKey.missing }
        }
        albumKeys = keys
    }

    func album(_ name: String) -> Album? { albums.first { $0.name == name } }

    func markPlayed(_ album: String) {
        lastPlayed[album] = Date()
        // Re-sort without touching tracks (so the library isn't rewritten on every song).
        albums.sort {
            let a = lastPlayed[$0.name] ?? .distantPast, b = lastPlayed[$1.name] ?? .distantPast
            return a != b ? a > b : Self.cmp($0.name, $1.name)
        }
    }

    /// Songs, newest first.
    var recentlyAdded: [Track] { tracks.sorted { $0.added > $1.added } }

    // MARK: artwork

    private func artFile(_ album: String) -> URL { Paths.art.appendingPathComponent(album.fileSafe + ".jpg") }

    func albumArtKey(_ album: String) -> ArtKey { albumKeys[album] ?? .missing }
    func artKey(_ t: Track) -> ArtKey { t.art.map { .song($0) } ?? albumArtKey(t.album) }

    func setArt(_ album: String, data: Data) {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 900,
                                     kCGImageSourceCreateThumbnailWithTransform: true]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return }
        try? UIImage(cgImage: cg).jpegData(compressionQuality: 0.85)?.write(to: artFile(album), options: .atomic)
        ArtStore.shared.forget(.album(album))
        rebuildArtKeys()
        artVersion += 1
    }

    /// Libraries imported before per-song artwork: pull each song's embedded picture once, in the background.
    func backfillSongArt() async {
        let todo = tracks.filter { $0.artChecked == nil }
        guard !todo.isEmpty else { return }
        var found: [UUID: String?] = [:]
        for t in todo {
            let data = await Self.embeddedArt(t.url)
            found[t.id] = data.flatMap { ArtStore.shared.saveSongArt($0) }
        }
        await MainActor.run {
            tracks = tracks.map { t in
                var t = t
                if let f = found[t.id] { t.art = f; t.artChecked = true }
                return t
            }
            artVersion += 1
        }
        Log.add("song art: checked \(todo.count), found \(found.values.compactMap { $0 }.count)")
    }

    private static func embeddedArt(_ url: URL) async -> Data? {
        let asset = AVURLAsset(url: url)
        guard let items = try? await asset.load(.commonMetadata) else { return nil }
        for it in items where it.commonKey == .commonKeyArtwork {
            if let d = try? await it.load(.dataValue) { return d }
        }
        return nil
    }

    // MARK: import

    static let audioExt: Set<String> = ["mp3", "m4a", "aac", "flac", "wav", "alac", "aif", "aiff", "caf", "m4b", "mp4", "opus", "ogg"]
    static let imageExt: Set<String> = ["jpg", "jpeg", "png", "webp"]

    /// Imports files and/or folders picked in the Files app. Folders become albums named after the folder.
    func importItems(_ urls: [URL], move: Bool = false) async {
        var jobs: [(src: URL, album: String?, cover: URL?)] = []
        for u in urls {
            let scoped = u.startAccessingSecurityScopedResource()
            defer { if scoped { u.stopAccessingSecurityScopedResource() } }
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir)
            if isDir.boolValue {
                // Each folder that directly holds audio becomes an album.
                var folders: [URL: [URL]] = [:]
                var images: [URL: [URL]] = [:]
                let e = FileManager.default.enumerator(at: u, includingPropertiesForKeys: nil)
                while let f = e?.nextObject() as? URL {
                    let ext = f.pathExtension.lowercased()
                    let parent = f.deletingLastPathComponent()
                    if Self.audioExt.contains(ext) { folders[parent, default: []].append(f) }
                    if Self.imageExt.contains(ext) { images[parent, default: []].append(f) }
                }
                for (dir, files) in folders {
                    let imgs = images[dir] ?? []
                    let cover = imgs.first { $0.lastPathComponent.lowercased().range(of: #"^(cover|folder|front|album|artwork)"#, options: .regularExpression) != nil }
                        ?? (imgs.count == 1 ? imgs[0] : nil)
                    let tmp = try? copyToTemp(files + (cover.map { [$0] } ?? []))
                    for f in files { jobs.append((tmp?[f] ?? f, dir.lastPathComponent, cover.flatMap { tmp?[$0] })) }
                }
            } else if Self.audioExt.contains(u.pathExtension.lowercased()) {
                if let tmp = try? copyToTemp([u]), let t = tmp[u] { jobs.append((t, nil, nil)) }
            }
            if move { try? FileManager.default.removeItem(at: u) }
        }
        await importFiles(jobs)
    }

    /// Security-scoped URLs only work inside the access window, so copy to a temp dir first.
    private func copyToTemp(_ files: [URL]) throws -> [URL: URL] {
        let dir = Paths.dir(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var map: [URL: URL] = [:]
        for f in files {
            let d = dir.appendingPathComponent(UUID().uuidString + "-" + f.lastPathComponent)
            try FileManager.default.copyItem(at: f, to: d)
            map[f] = d
        }
        return map
    }

    private func importFiles(_ jobs: [(src: URL, album: String?, cover: URL?)]) async {
        guard !jobs.isEmpty else { return }
        var added: [Track] = []
        let existing = Set(tracks.map { $0.album + "|" + ($0.file as NSString).lastPathComponent })
        for (n, j) in jobs.enumerated() {
            importing = "Importing \(n + 1) of \(jobs.count)"
            let name = j.src.lastPathComponent.replacingOccurrences(of: #"^[0-9A-F-]{36}-"#, with: "", options: .regularExpression)
            let md = await Self.metadata(j.src)
            let album = (j.album ?? md.album ?? Self.singles).trimmingCharacters(in: .whitespaces)
            if existing.contains(album + "|" + name) { try? FileManager.default.removeItem(at: j.src); continue }
            let dir = Paths.dir(Paths.music.appendingPathComponent(album.fileSafe))
            var dest = dir.appendingPathComponent(name)
            var k = 2
            while FileManager.default.fileExists(atPath: dest.path) {
                dest = dir.appendingPathComponent("\((name as NSString).deletingPathExtension) \(k).\((name as NSString).pathExtension)"); k += 1
            }
            do { try FileManager.default.moveItem(at: j.src, to: dest) } catch {
                Log.add("import failed \(name): \(error.localizedDescription)"); continue
            }
            let base = (name as NSString).deletingPathExtension
            let numMatch = base.range(of: #"^\d{1,3}"#, options: .regularExpression).flatMap { Int(base[$0]) }
            let cleanTitle = base.replacingOccurrences(of: #"^\d{1,3}[\s._-]+"#, with: "", options: .regularExpression)
            added.append(Track(file: album.fileSafe + "/" + dest.lastPathComponent, title: md.title ?? cleanTitle,
                               artist: md.artist ?? "", album: album, trackNo: md.trackNo ?? numMatch, duration: md.duration,
                               art: md.art.flatMap { ArtStore.shared.saveSongArt($0) }, artChecked: true))
            if !ArtStore.shared.exists(.album(album)) {
                if let c = j.cover, let d = try? Data(contentsOf: c) { setArt(album, data: d) }
                else if let d = md.art { setArt(album, data: d) }
            }
        }
        importing = nil
        tracks += added
        Log.add("imported \(added.count) of \(jobs.count) files")
    }

    /// Imports everything dropped into the Import folder (Files app › On My iPhone › Pocket › Import).
    func scanImportFolder() async -> Int {
        let items = (try? FileManager.default.contentsOfDirectory(at: Paths.importDir, includingPropertiesForKeys: nil)) ?? []
        let before = tracks.count
        await importItems(items, move: true)
        return tracks.count - before
    }

    struct Meta { var title, artist, album: String?; var trackNo: Int?; var duration: Double = 0; var art: Data? }

    static func metadata(_ url: URL) async -> Meta {
        var m = Meta()
        let asset = AVURLAsset(url: url)
        if let d = try? await asset.load(.duration) { m.duration = d.seconds.isFinite ? d.seconds : 0 }
        guard let items = try? await asset.load(.commonMetadata) else { return m }
        for it in items {
            switch it.commonKey {
            case .commonKeyTitle?: m.title = try? await it.load(.stringValue)
            case .commonKeyArtist?: m.artist = try? await it.load(.stringValue)
            case .commonKeyAlbumName?: m.album = try? await it.load(.stringValue)
            case .commonKeyArtwork?: m.art = try? await it.load(.dataValue)
            default: break
            }
        }
        if m.title?.isEmpty == true { m.title = nil }
        if m.album?.isEmpty == true { m.album = nil }
        return m
    }

    // MARK: edit

    func delete(_ list: [Track]) {
        let ids = Set(list.map(\.id))
        PlayerEngine.shared.removeTracks(ids)
        for t in list { try? FileManager.default.removeItem(at: t.url) }
        let albumsGone = Set(list.map(\.album)).filter { a in !tracks.contains { $0.album == a && !ids.contains($0.id) } }
        for a in albumsGone {
            try? FileManager.default.removeItem(at: artFile(a))
            ArtStore.shared.forget(.album(a))
            let dir = Paths.music.appendingPathComponent(a.fileSafe)
            if (try? FileManager.default.contentsOfDirectory(atPath: dir.path))?.isEmpty == true { try? FileManager.default.removeItem(at: dir) }
        }
        tracks.removeAll { ids.contains($0.id) }
    }

    func rename(album old: String, to new: String) {
        let n = new.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, n != old else { return }
        if FileManager.default.fileExists(atPath: artFile(old).path) && !FileManager.default.fileExists(atPath: artFile(n).path) {
            try? FileManager.default.moveItem(at: artFile(old), to: artFile(n))
        }
        ArtStore.shared.forget(.album(old))
        lastPlayed[n] = lastPlayed[old]
        lastPlayed[old] = nil
        tracks = tracks.map { var t = $0; if t.album == old { t.album = n }; return t }
    }

    var totalBytes: Int64 { Paths.size(of: Paths.music) }
}
