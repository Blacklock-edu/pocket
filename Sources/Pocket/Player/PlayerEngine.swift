import Foundation
import AVFoundation
import Network
import MediaPlayer
import UIKit
import Observation

/// One thing in the play queue: a music track or a YouTube video (streamed or downloaded).
struct QueueItem: Codable, Identifiable, Hashable {
    enum Source: Codable, Hashable {
        case track(UUID)
        case tube(Video)
    }
    var source: Source
    var id: String {
        switch source {
        case .track(let u): return u.uuidString
        case .tube(let v): return "yt:" + v.id
        }
    }
    var isTube: Bool { if case .tube = source { return true }; return false }
    var video: Video? { if case .tube(let v) = source { return v }; return nil }
    var trackID: UUID? { if case .track(let u) = source { return u }; return nil }
}

/// The single player for the whole app. Music and video share it, so there is only ever one
/// Now Playing session, one set of lock-screen controls, and playback carries on with the screen off.
@Observable final class PlayerEngine {
    static let shared = PlayerEngine()

    @ObservationIgnored let player = AVPlayer()

    var queue: [QueueItem] = []
    var baseQueue: [QueueItem] = []   // unshuffled order
    var index = -1
    var isPlaying = false
    var time: Double = 0
    var duration: Double = 0
    var loading = false
    var error: String?
    var hasVideo = false
    /// Quality of the current video, and the picture heights its stream offers.
    var quality: VideoQuality = .auto
    var heights: [Int] = []
    var playingDownload = false
    /// Picture in Picture is showing the video (set by the player view).
    @ObservationIgnored var pipActive = false
    /// Lowest stream variant that still carries full-quality (AAC-LC) audio: used while nobody can see the video.
    @ObservationIgnored private var backgroundPeak: Double = 0
    @ObservationIgnored private var lean = false
    private let net = NWPathMonitor()
    private var expensiveNetwork = false

    var segments: [Segment] = []
    var skipOffer: Segment?
    var toast: String?

    var showWatch = false
    var showNowPlaying = false

    var current: QueueItem? { queue[safe: index] }
    var currentTrack: Track? { current?.trackID.flatMap { MusicLibrary.shared.byId[$0] } }
    var currentVideo: Video? { current?.video }
    var currentDownload: DownloadItem? { currentVideo.flatMap { Downloads.shared.item(for: $0.id) } }

    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var statusObs: NSKeyValueObservation?
    @ObservationIgnored private var itemObs: NSKeyValueObservation?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var artwork: MPMediaItemArtwork?
    @ObservationIgnored private var lastSave = Date.distantPast
    @ObservationIgnored private var markedWatched = false
    @ObservationIgnored private var skippedSegments = Set<Double>()
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    private var settings: AppSettings { .shared }

    private init() {
        startNetworkMonitor()
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .default)
        try? s.setActive(true)
        // Keep video items playing (as audio) when the app is in the background or the screen is locked.
        player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        player.allowsExternalPlayback = true

        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] t in
            self?.tick(t.seconds)
        }
        statusObs = player.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                let playing = p.timeControlStatus != .paused
                if playing != self.isPlaying { self.isPlaying = playing; self.updateNowPlaying(); self.saveResume() }
                self.loading = p.timeControlStatus == .waitingToPlayAtSpecifiedRate && p.reasonForWaitingToPlay != nil
            }
        }
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.setLean(true)
        }
        nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.setLean(false)
        }
        nc.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] n in
            guard let self, (n.object as? AVPlayerItem) === self.player.currentItem else { return }
            self.ended()
        }
        nc.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: nil, queue: .main) { [weak self] n in
            let e = n.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            Log.add("failed to play to end: \(e?.localizedDescription ?? "?")")
            self?.error = e?.localizedDescription
        }
        nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            if type == .ended, let o = n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt,
               AVAudioSession.InterruptionOptions(rawValue: o).contains(.shouldResume) {
                Log.add("interruption ended → resume")
                self.play()
            } else {
                Log.add("interruption \(type == .began ? "began" : "ended")")
            }
        }
        nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.saveResume(force: true)
        }
        setupRemote()
    }

    // MARK: starting playback

    func playTracks(_ ids: [UUID], start: Int = 0, shuffle: Bool? = nil) {
        guard !ids.isEmpty else { return }
        if let shuffle { settings.shuffle = shuffle }
        baseQueue = ids.map { QueueItem(source: .track($0)) }
        if settings.shuffle {
            let first = baseQueue[min(start, ids.count - 1)]
            queue = [first] + baseQueue.filter { $0 != first }.shuffled()
            load(at: 0)
        } else {
            queue = baseQueue
            load(at: start)
        }
    }

    func playVideo(_ v: Video, at seconds: Double? = nil) {
        if current?.video?.id == v.id {
            if let seconds { seek(seconds) }
            play()
            return
        }
        quality = defaultQuality
        queue = [QueueItem(source: .tube(v))]
        baseQueue = queue
        load(at: 0, seek: seconds)
    }

    private func load(at i: Int, seek: Double? = nil, autoplay: Bool = true) {
        guard let item = queue[safe: i] else { return }
        saveResume(force: true)
        loadTask?.cancel()
        index = i
        error = nil
        segments = []; skipOffer = nil; skippedSegments = []; markedWatched = false
        time = seek ?? 0
        duration = 0
        artwork = nil
        updateRemoteCommands()

        switch item.source {
        case .track(let id):
            // Music is local: swap the item synchronously so lock-screen skips are instant and never stall.
            guard let t = MusicLibrary.shared.byId[id] else { error = "Missing track"; return }
            hasVideo = false
            MusicLibrary.shared.markPlayed(t.album)
            let pi = AVPlayerItem(url: t.url)
            player.replaceCurrentItem(with: pi)
            duration = t.duration
            if let s = seek, s > 0 { player.seek(to: CMTime(seconds: s, preferredTimescale: 600)) }
            player.defaultRate = 1
            if autoplay { player.play() }
            if let img = ArtStore.shared.loadNow(MusicLibrary.shared.artKey(t), px: 600) { artwork = MPMediaItemArtwork(boundsSize: img.size) { _ in img } }
            updateNowPlaying()

        case .tube(let v):
            backgroundPeak = 0
            let dl = Downloads.shared.item(for: v.id)
            hasVideo = dl.map { !$0.audioOnly } ?? (quality != .audio)
            TubeStore.shared.addHistory(v)
            player.replaceCurrentItem(with: nil)
            loading = true
            updateNowPlaying()
            let resumeAt = seek ?? {
                let p = TubeStore.shared.progress[v.id] ?? 0
                return p > 20 ? p - 3 : 0
            }()
            loadTask = Task { @MainActor in
                do {
                    let asset: AVURLAsset
                    if let dl, let u = dl.fileURL, FileManager.default.fileExists(atPath: u.path) {
                        asset = AVURLAsset(url: u)
                        self.playingDownload = true
                        self.heights = []
                        Log.add("play local \(v.id)")
                    } else {
                        self.playingDownload = false
                        let s = try await InnerTube.shared.stream(v.id)
                        if Task.isCancelled { return }
                        if self.quality == .audio {
                            asset = AVURLAsset(url: try await InnerTube.shared.audioPlaylist(s.hls))
                            self.hasVideo = false
                        } else {
                            asset = AVURLAsset(url: s.hls)
                        }
                        Task { @MainActor in
                            if let m = try? await InnerTube.shared.get(s.hls), self.current?.video?.id == v.id {
                                self.heights = Self.parseHeights(m)
                                self.backgroundPeak = Self.leanBandwidth(m)
                                if UIApplication.shared.applicationState == .background { self.setLean(true) }
                            }
                        }
                        if s.length > 0 { self.duration = s.length }
                        // Fill in details for videos opened from a pasted link.
                        if v.title.isEmpty || v.title == "Loading…", let i = self.queue.firstIndex(where: { $0.video?.id == v.id }) {
                            var nv = v
                            nv.title = s.title; nv.channel = s.author; nv.channelId = s.channelId
                            self.queue[i] = QueueItem(source: .tube(nv))
                            self.baseQueue = self.queue
                            TubeStore.shared.addHistory(nv)
                        }
                    }
                    let pi = AVPlayerItem(asset: asset)
                    pi.preferredForwardBufferDuration = 30
                    pi.preferredMaximumResolution = self.quality.size
                    self.lean = false
                    self.player.replaceCurrentItem(with: pi)
                    if resumeAt > 0 { await self.player.seek(to: CMTime(seconds: resumeAt, preferredTimescale: 600)) }
                    if Task.isCancelled { return }
                    self.player.defaultRate = self.settings.videoSpeed
                    if autoplay { self.player.play() }
                    self.loading = false
                    self.updateNowPlaying()
                } catch {
                    if Task.isCancelled { return }
                    self.loading = false
                    self.error = error.localizedDescription
                    Log.add("load \(v.id) failed: \(error.localizedDescription)")
                }
            }
            Task { @MainActor in
                let segs = await SponsorBlock.segments(v.id)
                if self.current?.video?.id == v.id { self.segments = segs }
            }
            Task { @MainActor in
                var img = UIImage(contentsOfFile: Paths.thumbs.appendingPathComponent(v.id + ".jpg").path)
                if img == nil, let res = try? await URLSession.shared.data(from: v.bigThumb) { img = UIImage(data: res.0) }
                if let img, self.current?.video?.id == v.id {
                    self.artwork = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
                    self.updateNowPlaying()
                }
            }
        }
    }

    // MARK: quality

    var defaultQuality: VideoQuality {
        expensiveNetwork ? settings.qualityCellular : settings.qualityWifi
    }

    func startNetworkMonitor() {
        net.pathUpdateHandler = { [weak self] p in
            DispatchQueue.main.async { self?.expensiveNetwork = p.isExpensive }
        }
        net.start(queue: .global(qos: .utility))
    }

    /// Change the current video's quality. Switching to or from sound only swaps the stream at the same spot.
    func setQuality(_ q: VideoQuality) {
        let swap = (q == .audio) != (quality == .audio)
        quality = q
        guard current?.isTube == true, !playingDownload else { return }
        if swap {
            let wasPlaying = isPlaying
            load(at: index, seek: time, autoplay: wasPlaying)
        } else {
            player.currentItem?.preferredMaximumResolution = q.size
        }
    }

    /// Screen off / app in the background (and no Picture in Picture): drop to the smallest video stream that
    /// keeps full-quality audio, so the radio and decoder do almost nothing; restore on return.
    private func setLean(_ on: Bool) {
        let want = on && !pipActive && current?.isTube == true && !playingDownload && quality != .audio && backgroundPeak > 0
        guard want != lean, let item = player.currentItem else { lean = want; return }
        lean = want
        if want {
            item.preferredPeakBitRate = backgroundPeak + 1
            item.preferredMaximumResolution = .zero
            item.preferredForwardBufferDuration = 120
        } else {
            item.preferredPeakBitRate = 0
            item.preferredMaximumResolution = quality.size
            item.preferredForwardBufferDuration = 30
        }
        Log.add(want ? "background: lean stream" : "foreground: full stream")
    }

    /// From the HLS master playlist: the cheapest variant whose audio is AAC-LC (not the low-bitrate HE-AAC).
    private static func leanBandwidth(_ master: String) -> Double {
        var best = Double.infinity, any = Double.infinity
        for line in master.components(separatedBy: .newlines) where line.hasPrefix("#EXT-X-STREAM-INF") {
            guard let r = line.range(of: #"BANDWIDTH=(\d+)"#, options: .regularExpression),
                  let bw = Double(line[r].dropFirst("BANDWIDTH=".count)) else { continue }
            any = min(any, bw)
            if line.contains("mp4a.40.2") { best = min(best, bw) }
        }
        let v = best.isFinite ? best : any
        return v.isFinite ? v : 0
    }

    private static func parseHeights(_ master: String) -> [Int] {
        let re = try! NSRegularExpression(pattern: "RESOLUTION=\\d+x(\\d+)")
        let ns = master as NSString
        let hs = re.matches(in: master, range: NSRange(location: 0, length: ns.length))
            .compactMap { Int(ns.substring(with: $0.range(at: 1))) }
        return Array(Set(hs)).sorted(by: >)
    }

    // MARK: transport

    func play() {
        if player.currentItem == nil, current != nil { load(at: index, seek: time); return }
        player.play()
    }
    func pause() { player.pause() }
    func toggle() { isPlaying ? pause() : play() }

    func seek(_ s: Double) {
        let target = max(0, duration > 0 ? min(s, duration - 0.5) : s)
        time = target
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async { self?.updateNowPlaying() }
        }
    }
    func skip(_ by: Double) { seek(time + by) }

    func next() {
        guard current != nil else { return }
        if current?.isTube == true { skip(15); return }
        if index + 1 < queue.count { load(at: index + 1) }
        else if settings.repeatMode != .off { load(at: 0) }
    }

    func previous() {
        guard current != nil else { return }
        if current?.isTube == true { skip(-15); return }
        if settings.smartPrev && time > 3 { seek(0); return }
        load(at: index > 0 ? index - 1 : max(0, queue.count - 1))
    }

    func jump(to i: Int) { load(at: i) }

    /// Spotify-style queueing: right after the current song, or at the end.
    func playNext(_ id: UUID) { enqueue(id, next: true) }
    func addToQueue(_ id: UUID) { enqueue(id, next: false) }

    private func enqueue(_ id: UUID, next: Bool) {
        guard let cur = current, !cur.isTube else { playTracks([id]); return }
        let item = QueueItem(source: .track(id))
        if next { queue.insert(item, at: index + 1) } else { queue.append(item) }
        if let bi = baseQueue.firstIndex(of: cur) {
            if next { baseQueue.insert(item, at: bi + 1) } else { baseQueue.append(item) }
        }
        saveResume(force: true)
        flash(next ? "Playing next" : "Added to queue")
    }

    func setShuffle(_ on: Bool) {
        settings.shuffle = on
        guard let cur = current, !cur.isTube else { return }
        if on { queue = [cur] + baseQueue.filter { $0 != cur }.shuffled(); index = 0 }
        else { queue = baseQueue; index = queue.firstIndex(of: cur) ?? 0 }
        saveResume(force: true)
    }

    func cycleRepeat() {
        let next: [RepeatMode: RepeatMode] = [.all: .one, .one: .off, .off: .all]
        settings.repeatMode = next[settings.repeatMode] ?? .all
    }

    func setSpeed(_ r: Float) {
        settings.videoSpeed = r
        if current?.isTube == true {
            player.defaultRate = r
            if isPlaying { player.rate = r }
            updateNowPlaying()
        }
    }

    func stop() {
        saveResume(force: true)
        loadTask?.cancel()
        player.pause()
        player.replaceCurrentItem(with: nil)
        queue = []; baseQueue = []; index = -1
        time = 0; duration = 0; hasVideo = false; segments = []
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        UserDefaults.standard.removeObject(forKey: "resumeState")
    }

    func removeTracks(_ ids: Set<UUID>) {
        if let t = current?.trackID, ids.contains(t) { stop(); return }
        let cur = current
        queue.removeAll { q in q.trackID.map { ids.contains($0) } ?? false }
        baseQueue.removeAll { q in q.trackID.map { ids.contains($0) } ?? false }
        index = cur.flatMap { queue.firstIndex(of: $0) } ?? -1
    }

    private func ended() {
        if let v = currentVideo {
            TubeStore.shared.setWatched(v.id)
            isPlaying = false
            updateNowPlaying()
            return
        }
        switch settings.repeatMode {
        case .one: seek(0); player.play()
        case .off where index == queue.count - 1: Log.add("end of queue"); seek(0); pause()
        default: next()
        }
    }

    // MARK: ticking: time, SponsorBlock, resume

    private func tick(_ t: Double) {
        guard t.isFinite else { return }
        // Only publish the clock when someone can see it (no SwiftUI work with the screen off).
        if UIApplication.shared.applicationState != .background || abs(t - time) > 5 { time = t } else { _time = t }
        if let d = player.currentItem?.duration.seconds, d.isFinite, d > 0 { duration = d }
        if let v = currentVideo {
            handleSegments(t)
            if Date().timeIntervalSince(lastSave) > 15, isPlaying {
                lastSave = Date()
                if duration > 0 && t > duration * 0.9 {
                    if !markedWatched {
                        markedWatched = true
                        TubeStore.shared.setWatched(v.id)
                        if settings.syncHistory { Task { await InnerTube.shared.markWatched(v.id) } }
                    }
                } else if t > 20 {
                    TubeStore.shared.progress[v.id] = t
                }
                saveResume()
            }
        } else if Date().timeIntervalSince(lastSave) > 30, isPlaying {
            lastSave = Date()
            saveResume()
        }
    }

    private func handleSegments(_ t: Double) {
        var offer: Segment?
        for s in segments where s.action == "skip" && t >= s.start && t < s.end - 0.5 {
            switch settings.sb[s.cat] ?? .off {
            case .skip:
                guard !skippedSegments.contains(s.start) else { continue }
                skippedSegments.insert(s.start)
                seek(s.end)
                flash("Skipped \(sbCategories.first { $0.id == s.cat }?.label.lowercased() ?? s.cat)")
                return
            case .button: offer = s
            case .off: break
            }
        }
        if offer != skipOffer { skipOffer = offer }
    }

    func flash(_ msg: String) {
        toast = msg
        toastTask?.cancel()
        toastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if !Task.isCancelled { self.toast = nil }
        }
    }

    // MARK: resume on launch

    private struct ResumeState: Codable { var queue: [QueueItem]; var base: [QueueItem]; var index: Int; var time: Double }

    func saveResume(force: Bool = false) {
        guard current != nil else { return }
        let st = ResumeState(queue: queue, base: baseQueue, index: index, time: time)
        if let d = try? JSONEncoder().encode(st) { UserDefaults.standard.set(d, forKey: "resumeState") }
    }

    func restore() {
        guard settings.resume, current == nil, let d = UserDefaults.standard.data(forKey: "resumeState"),
              let st = try? JSONDecoder().decode(ResumeState.self, from: d) else { return }
        let lib = MusicLibrary.shared
        let ok: (QueueItem) -> Bool = { $0.trackID.map { lib.byId[$0] != nil } ?? true }
        queue = st.queue.filter(ok)
        baseQueue = st.base.filter(ok)
        guard let target = st.queue[safe: st.index], let i = queue.firstIndex(of: target) else { queue = []; return }
        if target.isTube {
            // Don't hit the network at launch; load lazily when play is pressed.
            index = i; time = st.time; hasVideo = true
            updateRemoteCommands(); updateNowPlaying()
        } else {
            load(at: i, seek: st.time, autoplay: false)
        }
        Log.add("restored \(target.id) @ \(fmtTime(st.time))")
    }

    // MARK: lock screen / Control Center / headphones

    private func setupRemote() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in self?.play(); return .success }
        c.pauseCommand.addTarget { [weak self] _ in self?.pause(); return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in self?.toggle(); return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in Log.add("remote: next"); self?.next(); return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in Log.add("remote: previous"); self?.previous(); return .success }
        c.skipForwardCommand.preferredIntervals = [15]
        c.skipBackwardCommand.preferredIntervals = [15]
        c.skipForwardCommand.addTarget { [weak self] _ in self?.skip(15); return .success }
        c.skipBackwardCommand.addTarget { [weak self] _ in self?.skip(-15); return .success }
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.seek(e.positionTime); return .success
        }
    }

    private func updateRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        let tube = current?.isTube == true
        // Music: next/previous track. Video: ±15 s skips (shown instead of track buttons).
        c.nextTrackCommand.isEnabled = !tube
        c.previousTrackCommand.isEnabled = !tube
        c.skipForwardCommand.isEnabled = tube
        c.skipBackwardCommand.isEnabled = tube
        c.changePlaybackPositionCommand.isEnabled = true
    }

    func updateNowPlaying() {
        guard let item = current else { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil; return }
        var info: [String: Any] = [:]
        switch item.source {
        case .track:
            let t = currentTrack
            info[MPMediaItemPropertyTitle] = t?.title ?? ""
            info[MPMediaItemPropertyArtist] = t?.artist ?? ""
            info[MPMediaItemPropertyAlbumTitle] = t?.album ?? ""
            info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.audio.rawValue
        case .tube(let v):
            info[MPMediaItemPropertyTitle] = v.title
            info[MPMediaItemPropertyArtist] = v.channel
            info[MPNowPlayingInfoPropertyMediaType] = (hasVideo ? MPNowPlayingInfoMediaType.video : .audio).rawValue
        }
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        info[MPMediaItemPropertyPlaybackDuration] = duration
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = time
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? Double(player.rate) : 0.0
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = Double(player.defaultRate)
        if !item.isTube {
            info[MPNowPlayingInfoPropertyPlaybackQueueIndex] = index
            info[MPNowPlayingInfoPropertyPlaybackQueueCount] = queue.count
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
