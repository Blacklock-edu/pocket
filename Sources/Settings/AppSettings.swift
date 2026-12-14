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

/// Streaming quality. Heights cap the picture (the player still drops lower if the connection can't keep up);
/// .audio plays YouTube's sound-only stream (no video data at all).
enum VideoQuality: String, Codable, CaseIterable, Identifiable {
    case auto = "Auto", p2160 = "2160p", p1440 = "1440p", p1080 = "1080p", p720 = "720p", p480 = "480p",
         p360 = "360p", p240 = "240p", p144 = "144p", audio = "Sound only"
    var id: String { rawValue }
    var height: Int? { rawValue.hasSuffix("p") ? Int(rawValue.dropLast()) : nil }
    var size: CGSize {
        guard let h = height else { return .zero }
        return CGSize(width: (CGFloat(h) * 16 / 9).rounded(), height: CGFloat(h))
    }
    var label: String { self == .audio ? "Sound only" : rawValue }
    var icon: String { self == .audio ? "headphones" : "sparkles.tv" }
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
    var qualityWifi: VideoQuality { didSet { d.set(qualityWifi.rawValue, forKey: "qWifi") } }
    var qualityCellular: VideoQuality { didSet { d.set(qualityCellular.rawValue, forKey: "qCell") } }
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
        qualityWifi = VideoQuality(rawValue: d.string(forKey: "qWifi") ?? "") ?? .auto
        qualityCellular = VideoQuality(rawValue: d.string(forKey: "qCell") ?? "") ?? .auto
        let saved = (d.dictionary(forKey: "sb") as? [String: String]) ?? [:]
        var m: [String: SBMode] = [:]
        for c in sbCategories { m[c.id] = SBMode(rawValue: saved[c.id] ?? "") ?? c.def }
        sb = m
    }
}
