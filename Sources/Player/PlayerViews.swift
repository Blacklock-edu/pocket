import SwiftUI
import AVKit
import MediaPlayer

/// Native iOS video player (fullscreen, AirPlay, Picture in Picture) bound to the shared engine.
struct VideoSurface: UIViewControllerRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.player = PlayerEngine.shared.player
        vc.allowsPictureInPicturePlayback = true
        vc.canStartPictureInPictureAutomaticallyFromInline = AppSettings.shared.autoPiP
        vc.updatesNowPlayingInfoCenter = false   // the engine owns Now Playing and the lock-screen controls
        vc.entersFullScreenWhenPlaybackBegins = false
        vc.exitsFullScreenWhenPlaybackEnds = false
        vc.videoGravity = .resizeAspect
        vc.view.backgroundColor = .black
        vc.delegate = context.coordinator
        context.coordinator.vc = vc
        return vc
    }

    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {
        vc.canStartPictureInPictureAutomaticallyFromInline = AppSettings.shared.autoPiP
    }

    final class Coordinator: NSObject, AVPlayerViewControllerDelegate {
        weak var vc: AVPlayerViewController?
        var pip = false

        override init() {
            super.init()
            let nc = NotificationCenter.default
            // Belt and braces for screen-off playback: detach the video layer in the background
            // (unless Picture in Picture is showing it) so iOS treats the item as audio.
            nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self, !self.pip else { return }
                self.vc?.player = nil
            }
            nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
                self?.vc?.player = PlayerEngine.shared.player
            }
        }

        func playerViewControllerWillStartPictureInPicture(_ vc: AVPlayerViewController) { pip = true }
        func playerViewControllerDidStopPictureInPicture(_ vc: AVPlayerViewController) { pip = false }
        func playerViewController(_ vc: AVPlayerViewController,
                                  restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void) {
            PlayerEngine.shared.showWatch = true
            done(true)
        }
    }
}

struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = .secondaryLabel
        v.activeTintColor = UIColor(AppSettings.shared.accent)
        v.prioritizesVideoDevices = false
        return v
    }
    func updateUIView(_ v: AVRoutePickerView, context: Context) {}
}

/// Artwork for whatever is playing: album art for music, the thumbnail for YouTube.
struct NowArt: View {
    var item: QueueItem?
    var corner: CGFloat = 6

    var body: some View {
        Group {
            if let t = item?.trackID.flatMap({ MusicLibrary.shared.byId[$0] }) {
                AlbumArt(album: t.album)
            } else if let v = item?.video {
                Thumb(video: v)
            } else {
                AlbumArt(album: "")
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: corner))
    }
}

struct MiniPlayer: View {
    private var engine: PlayerEngine { .shared }

    var body: some View {
        if let item = engine.current {
            let tube = item.isTube
            VStack(spacing: 0) {
                GeometryReader { g in
                    Rectangle().fill(AppSettings.shared.accent)
                        .frame(width: engine.duration > 0 ? g.size.width * min(1, engine.time / engine.duration) : 0)
                }
                .frame(height: 2)
                HStack(spacing: 12) {
                    NowArt(item: item, corner: 4)
                        .aspectRatio(tube ? 16 / 9 : 1, contentMode: .fill)
                        .frame(width: tube ? 64 : 40, height: 40)
                        .clipped()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title(item)).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(engine.error ?? subtitle(item)).font(.caption).foregroundStyle(engine.error == nil ? Color.secondary : Color.red).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if engine.loading {
                        ProgressView().frame(width: 36, height: 36)
                    } else {
                        Button { engine.toggle() } label: {
                            Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill").font(.title3).frame(width: 36, height: 36)
                        }
                    }
                    Button { engine.next() } label: {
                        Image(systemName: tube ? "goforward.15" : "forward.fill").font(.body).frame(width: 32, height: 36)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .foregroundStyle(.primary)
            .background(.ultraThinMaterial)
            .contentShape(Rectangle())
            .onTapGesture {
                if tube { engine.showWatch = true } else { engine.showNowPlaying = true }
            }
            .gesture(DragGesture(minimumDistance: 20).onEnded { g in
                if g.translation.height < -30 { if tube { engine.showWatch = true } else { engine.showNowPlaying = true } }
            })
            .contextMenu {
                Button(role: .destructive) { engine.stop() } label: { Label("Stop and clear", systemImage: "xmark") }
            }
        }
    }

    private func title(_ i: QueueItem) -> String { i.video?.title ?? engine.currentTrack?.title ?? "" }
    private func subtitle(_ i: QueueItem) -> String {
        if let v = i.video { return v.channel }
        let t = engine.currentTrack
        return [t?.artist, t?.album].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

extension View {
    /// Mini player docked above the tab bar on every tab.
    func withMiniPlayer() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { MiniPlayer() }
    }
}

/// A scrubber that doesn't fight the playhead while you drag it.
struct Scrubber: View {
    private var engine: PlayerEngine { .shared }
    @State private var dragging: Double?
    var segments: [Segment] = []

    var body: some View {
        let d = max(engine.duration, 1)
        let shown = dragging ?? engine.time
        VStack(spacing: 4) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.18)).frame(height: 4)
                    ForEach(segments, id: \.self) { s in
                        Rectangle().fill(Color.green.opacity(0.7))
                            .frame(width: max(2, g.size.width * (s.end - s.start) / d), height: 4)
                            .offset(x: g.size.width * s.start / d)
                    }
                    Capsule().fill(AppSettings.shared.accent).frame(width: g.size.width * min(1, shown / d), height: 4)
                    Circle().fill(AppSettings.shared.accent).frame(width: dragging == nil ? 10 : 18)
                        .offset(x: g.size.width * min(1, shown / d) - (dragging == nil ? 5 : 9))
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in dragging = max(0, min(1, v.location.x / g.size.width)) * d }
                    .onEnded { _ in if let t = dragging { engine.seek(t) }; dragging = nil })
            }
            .frame(height: 24)
            HStack {
                Text(fmtTime(shown))
                Spacer()
                Text("-" + fmtTime(max(0, d - shown)))
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }
}
