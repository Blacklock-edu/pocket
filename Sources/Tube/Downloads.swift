import Foundation
import AVFoundation
import UIKit
import Observation

struct DownloadItem: Codable, Identifiable, Hashable {
    enum State: String, Codable { case queued, downloading, done, failed }
    var id: String { video.id + (audioOnly ? ":a" : ":v") }
    var video: Video
    var audioOnly: Bool
    var quality: String
    var state: State = .queued
    var progress: Double = 0
    var relPath: String?
    var error: String?
    var bytes: Int64 = 0
    var added = Date()

    /// Downloads are stored relative to the app's home directory, which changes between installs/updates.
    var fileURL: URL? { relPath.map { URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent($0) } }
    var thumbFile: URL { Paths.thumbs.appendingPathComponent(video.id + ".jpg") }
}

/// Saves YouTube videos (or just their audio) for offline playback using iOS's own HLS downloader,
/// which keeps going in the background and when the app is closed.
@Observable final class Downloads: NSObject, AVAssetDownloadDelegate {
    static let shared = Downloads()

    var items: [DownloadItem] = Disk.load("downloads.json", as: [DownloadItem].self) ?? []
    @ObservationIgnored private var session: AVAssetDownloadURLSession!
    @ObservationIgnored private var tasks: [String: AVAssetDownloadTask] = [:]
    @ObservationIgnored var backgroundCompletion: (() -> Void)?

    private override init() {
        super.init()
        let cfg = URLSessionConfiguration.background(withIdentifier: "edu.blacklock.pocket.downloads")
        cfg.isDiscretionary = false
        cfg.sessionSendsLaunchEvents = true
        session = AVAssetDownloadURLSession(configuration: cfg, assetDownloadDelegate: self, delegateQueue: .main)
        // Reattach to downloads that kept running while the app was closed.
        session.getAllTasks { [weak self] all in
            DispatchQueue.main.async {
                guard let self else { return }
                for t in all { if let a = t as? AVAssetDownloadTask, let id = a.taskDescription { self.tasks[id] = a } }
                for i in self.items.indices where self.items[i].state == .downloading || self.items[i].state == .queued {
                    if self.tasks[self.items[i].id] == nil {
                        self.items[i].state = .failed
                        self.items[i].error = "Interrupted. Tap to retry."
                    }
                }
                self.save()
            }
        }
    }

    private func save() { Disk.save(items, "downloads.json") }
    private func index(_ id: String) -> Int? { items.firstIndex { $0.id == id } }

    func item(for videoId: String) -> DownloadItem? {
        items.first { $0.video.id == videoId && $0.state == .done && !$0.audioOnly }
            ?? items.first { $0.video.id == videoId && $0.state == .done }
    }

    func state(_ videoId: String) -> DownloadItem? { items.first { $0.video.id == videoId } }

    var totalBytes: Int64 { items.reduce(0) { $0 + $1.bytes } }

    func start(_ v: Video, quality: DownloadQuality = AppSettings.shared.downloadQuality) {
        let audioOnly = quality == .audio
        var it = DownloadItem(video: v, audioOnly: audioOnly, quality: quality.rawValue)
        if let i = index(it.id) {
            guard items[i].state == .failed else { return }
            items.remove(at: i)
        }
        it.state = .queued
        items.insert(it, at: 0)
        save()
        let id = it.id
        Task { @MainActor in
            do {
                // Thumbnail for offline lists and the lock screen.
                if let res = try? await URLSession.shared.data(from: v.bigThumb) { try? res.0.write(to: it.thumbFile) }
                let stream = try await InnerTube.shared.stream(v.id)
                let url = audioOnly ? try await InnerTube.shared.audioPlaylist(stream.hls) : stream.hls
                let asset = AVURLAsset(url: url)
                var opts: [String: Any] = [:]
                if let size = quality.size { opts[AVAssetDownloadTaskMinimumRequiredPresentationSizeKey] = NSValue(cgSize: size) }
                guard let task = session.makeAssetDownloadTask(asset: asset, assetTitle: v.title.fileSafe,
                                                               assetArtworkData: try? Data(contentsOf: it.thumbFile), options: opts) else {
                    throw YTError.msg("Couldn't start the download")
                }
                task.taskDescription = id
                tasks[id] = task
                if let i = index(id) { items[i].state = .downloading }
                task.resume()
                Log.add("download started \(v.id) \(quality.rawValue)")
            } catch {
                fail(id, error.localizedDescription)
            }
        }
    }

    func retry(_ it: DownloadItem) { start(it.video, quality: DownloadQuality(rawValue: it.quality) ?? .p720) }

    func cancel(_ it: DownloadItem) {
        tasks[it.id]?.cancel()
        tasks[it.id] = nil
        delete(it)
    }

    func delete(_ it: DownloadItem) {
        tasks[it.id]?.cancel()
        if let u = it.fileURL { try? FileManager.default.removeItem(at: u) }
        if !items.contains(where: { $0.video.id == it.video.id && $0.id != it.id }) { try? FileManager.default.removeItem(at: it.thumbFile) }
        items.removeAll { $0.id == it.id }
        save()
    }

    private func fail(_ id: String, _ msg: String) {
        Log.add("download failed \(id): \(msg)")
        if let i = index(id) { items[i].state = .failed; items[i].error = msg }
        tasks[id] = nil
        save()
    }

    // MARK: AVAssetDownloadDelegate (delivered on the main queue)

    func urlSession(_ session: URLSession, assetDownloadTask: AVAssetDownloadTask, didLoad timeRange: CMTimeRange,
                    totalTimeRangesLoaded loaded: [NSValue], timeRangeExpectedToLoad expected: CMTimeRange) {
        guard let id = assetDownloadTask.taskDescription, let i = index(id) else { return }
        let done = loaded.reduce(0.0) { $0 + $1.timeRangeValue.duration.seconds }
        let total = expected.duration.seconds
        if total > 0 { items[i].progress = min(1, done / total) }
        items[i].state = .downloading
    }

    func urlSession(_ session: URLSession, assetDownloadTask: AVAssetDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = assetDownloadTask.taskDescription, let i = index(id) else { return }
        let p = location.path
        items[i].relPath = p.range(of: "/Library/").map { "Library/" + p[$0.upperBound...] } ?? location.relativePath
        save()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let id = task.taskDescription, let i = index(id) else { return }
        tasks[id] = nil
        if let error {
            if (error as NSError).code == NSURLErrorCancelled { return }
            if let u = items[i].fileURL { try? FileManager.default.removeItem(at: u) }
            items[i].relPath = nil
            fail(id, error.localizedDescription)
            return
        }
        items[i].state = .done
        items[i].progress = 1
        if let u = items[i].fileURL { items[i].bytes = Paths.size(of: u) }
        Log.add("download done \(id) \(fmtBytes(items[i].bytes))")
        save()
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        backgroundCompletion?()
        backgroundCompletion = nil
    }
}
