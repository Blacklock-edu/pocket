import Foundation
import SwiftUI
import Observation

enum RepeatMode: String, Codable, CaseIterable { case all, one, off }
enum SBMode: String, Codable, CaseIterable { case skip, button, off }
enum DownloadQuality: String, Codable, CaseIterable, Identifiable {
    case p480 = "480p", p720 = "720p", p1080 = "1080p", audio = "Audio only"
    var id: String { rawValue }
    var size: CGSize? {
        switch self {
        case .p480: return CGSize(width: 854, height: 480)
        case .p720: return CGSize(width: 1280, height: 720)
        case .p1080: return CGSize(width: 1920, height: 1080)
        case .audio: return nil
        }
    }
}

let sbCategories: [(id: String, label: String, def: SBMode)] = [
    ("sponsor", "Sponsor", .skip), ("selfpromo", "Self-promotion", .button), ("interaction", "Interaction reminder", .skip),
    ("intro", "Intro", .button), ("outro", "Outro / end cards", .button), ("preview", "Preview / recap", .off),
    ("music_offtopic", "Non-music in music video", .skip), ("filler", "Filler", .off),
]

/// App-wide settings, stored in UserDefaults.
@Observable final class AppSettings {
    static let shared = AppSettings()
    private let d = UserDefaults.standard

    var accentHex: String { didSet { d.set(accentHex, forKey: "accent") } }
    var resume: Bool { didSet { d.set(resume, forKey: "resume") } }
    var smartPrev: Bool { didSet { d.set(smartPrev, forKey: "smartPrev") } }
    var shuffle: Bool { didSet { d.set(shuffle, forKey: "shuffle") } }
    var repeatMode: RepeatMode { didSet { d.set(repeatMode.rawValue, forKey: "repeat") } }
    var videoSpeed: Float { didSet { d.set(videoSpeed, forKey: "videoSpeed") } }
    var autoPiP: Bool { didSet { d.set(autoPiP, forKey: "autoPiP") } }
    var syncHistory: Bool { didSet { d.set(syncHistory, forKey: "syncHistory") } }
    var hideWatched: Bool { didSet { d.set(hideWatched, forKey: "hideWatched") } }
    var downloadQuality: DownloadQuality { didSet { d.set(downloadQuality.rawValue, forKey: "dlQuality") } }
    var sb: [String: SBMode] { didSet { d.set(sb.mapValues(\.rawValue), forKey: "sb") } }

    var accent: Color { Color(hex: accentHex) }

    private init() {
        d.register(defaults: ["accent": "#FFFFFF", "resume": true, "smartPrev": true, "shuffle": false, "repeat": "all",
                              "videoSpeed": 1.0, "autoPiP": true, "syncHistory": true, "hideWatched": false, "dlQuality": "720p"])
        accentHex = d.string(forKey: "accent") ?? "#FFFFFF"
        resume = d.bool(forKey: "resume")
        smartPrev = d.bool(forKey: "smartPrev")
        shuffle = d.bool(forKey: "shuffle")
        repeatMode = RepeatMode(rawValue: d.string(forKey: "repeat") ?? "") ?? .all
        videoSpeed = d.float(forKey: "videoSpeed")
        autoPiP = d.bool(forKey: "autoPiP")
        syncHistory = d.bool(forKey: "syncHistory")
        hideWatched = d.bool(forKey: "hideWatched")
        downloadQuality = DownloadQuality(rawValue: d.string(forKey: "dlQuality") ?? "") ?? .p720
        let saved = (d.dictionary(forKey: "sb") as? [String: String]) ?? [:]
        var m: [String: SBMode] = [:]
        for c in sbCategories { m[c.id] = SBMode(rawValue: saved[c.id] ?? "") ?? c.def }
        sb = m
    }
}
