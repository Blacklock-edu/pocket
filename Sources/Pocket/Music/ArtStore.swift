import SwiftUI
import UIKit
import ImageIO
import CryptoKit

/// Which picture to show: a song's own embedded art (by content hash), or its album's cover.
enum ArtKey: Hashable {
    case song(String)
    case album(String)
    /// Any image file (video thumbnails saved with downloads).
    case file(String)
    case missing
}

/// Artwork files, decoded at the size they're shown (ImageIO thumbnails, off the main thread) and kept in a
/// memory cache, plus each picture's dominant colour for Spotify-style backgrounds.
final class ArtStore: @unchecked Sendable {
    static let shared = ArtStore()

    let songDir = Paths.dir(Paths.art.appendingPathComponent("songs"))
    private let cache = NSCache<NSString, UIImage>()
    private let colors = NSCache<NSString, UIColor>()
    private let queue = DispatchQueue(label: "art", qos: .userInitiated, attributes: .concurrent)

    private init() { cache.totalCostLimit = 60 << 20 }

    func url(_ key: ArtKey) -> URL? {
        switch key {
        case .song(let h): return songDir.appendingPathComponent(h + ".jpg")
        case .album(let a): return Paths.art.appendingPathComponent(a.fileSafe + ".jpg")
        case .file(let p): return URL(fileURLWithPath: p)
        case .missing: return nil
        }
    }

    func exists(_ key: ArtKey) -> Bool { url(key).map { FileManager.default.fileExists(atPath: $0.path) } ?? false }

    private func cacheKey(_ key: ArtKey, _ px: Int) -> NSString { "\(key)|\(px)" as NSString }

    /// Already decoded? (No disk access: safe to call while laying out.)
    func cached(_ key: ArtKey, px: Int) -> UIImage? { cache.object(forKey: cacheKey(key, px)) }

    /// Decode at `px` pixels on the longest side.
    func load(_ key: ArtKey, px: Int) async -> UIImage? {
        if let i = cached(key, px: px) { return i }
        guard let u = url(key) else { return nil }
        return await withCheckedContinuation { c in
            queue.async {
                let img = Self.thumbnail(u, px: px)
                if let img { self.cache.setObject(img, forKey: self.cacheKey(key, px), cost: Int(img.size.width * img.size.height * img.scale * img.scale * 4)) }
                c.resume(returning: img)
            }
        }
    }

    /// Synchronous variant for the lock screen.
    func loadNow(_ key: ArtKey, px: Int) -> UIImage? {
        if let i = cached(key, px: px) { return i }
        guard let u = url(key), let img = Self.thumbnail(u, px: px) else { return nil }
        cache.setObject(img, forKey: cacheKey(key, px))
        return img
    }

    static func thumbnail(_ url: URL, px: Int) -> UIImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: px,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    /// Dominant colour, toned for a dark background.
    func color(_ key: ArtKey) async -> Color? {
        let k = "\(key)" as NSString
        if let c = colors.object(forKey: k) { return Color(c) }
        guard let img = await load(key, px: 64), let cg = img.cgImage else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        let ok = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        guard ok else { return nil }
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(red: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255, blue: CGFloat(px[2]) / 255, alpha: 1)
            .getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        let c = UIColor(hue: h, saturation: min(1, s * 1.15), brightness: min(max(b, 0.32), 0.5), alpha: 1)
        colors.setObject(c, forKey: k)
        return Color(c)
    }

    /// Store embedded art once per distinct picture; returns its key.
    func saveSongArt(_ data: Data) -> String? {
        let h = Insecure.SHA1.hash(data: data).prefix(10).map { String(format: "%02x", $0) }.joined()
        let dest = songDir.appendingPathComponent(h + ".jpg")
        if FileManager.default.fileExists(atPath: dest.path) { return h }
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 900,
                                     kCGImageSourceCreateThumbnailWithTransform: true]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary),
              let jpg = UIImage(cgImage: cg).jpegData(compressionQuality: 0.85) else { return nil }
        try? jpg.write(to: dest, options: .atomic)
        return h
    }

    func forget(_ key: ArtKey) {
        for px in [96, 160, 300, 600, 900] { cache.removeObject(forKey: cacheKey(key, px)) }
        colors.removeObject(forKey: "\(key)" as NSString)
    }
}

/// Artwork view: shows a cached decode immediately, otherwise decodes in the background.
struct ArtImage: View {
    var key: ArtKey
    var px: Int = 300
    @State private var img: UIImage?
    @State private var loadedKey: ArtKey?

    var body: some View {
        let shown = loadedKey == key ? img : ArtStore.shared.cached(key, px: px)
        ZStack {
            if let shown {
                Image(uiImage: shown).resizable().scaledToFill()
            } else if case .file = key {
                Color(white: 0.1)
            } else {
                LinearGradient(colors: [Color(white: 0.16), Color(white: 0.08)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note").font(.system(size: CGFloat(px) / 12, weight: .light)).foregroundStyle(Color(white: 0.4))
            }
        }
        .task(id: "\(key)|\(MusicLibrary.shared.artVersion)") {
            img = await ArtStore.shared.load(key, px: px)
            loadedKey = key
        }
    }
}

struct AlbumArt: View {
    var album: String
    var px: Int = 300
    var body: some View { ArtImage(key: MusicLibrary.shared.albumArtKey(album), px: px) }
}

struct TrackArt: View {
    var track: Track?
    var px: Int = 160
    var body: some View { ArtImage(key: track.map { MusicLibrary.shared.artKey($0) } ?? .missing, px: px) }
}
