import SwiftUI

struct AlbumArt: View {
    var album: String
    var body: some View {
        if let img = MusicLibrary.shared.art(album) {
            Image(uiImage: img).resizable().scaledToFill()
        } else {
            ZStack {
                LinearGradient(colors: [Color(white: 0.14), Color(white: 0.06)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note").font(.system(size: 28, weight: .light)).foregroundStyle(Color(white: 0.35))
            }
        }
    }
}

struct Thumb: View {
    var video: Video
    var body: some View {
        let local = Paths.thumbs.appendingPathComponent(video.id + ".jpg")
        if let img = UIImage(contentsOfFile: local.path) {
            Image(uiImage: img).resizable().scaledToFill()
        } else {
            AsyncImage(url: video.thumb) { p in
                if let i = p.image { i.resizable().scaledToFill() } else { Color(white: 0.1) }
            }
        }
    }
}

struct VideoRow: View {
    var video: Video
    var showChannel = true
    private var store: TubeStore { .shared }

    var body: some View {
        let watched = store.watched.contains(video.id)
        let prog = store.progress[video.id]
        let dl = Downloads.shared.state(video.id)
        HStack(alignment: .top, spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                Thumb(video: video)
                    .frame(width: 150, height: 84)
                    .clipped()
                if !video.length.isEmpty {
                    Text(video.length).font(.caption2.monospacedDigit().weight(.semibold))
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 3))
                        .padding(4)
                }
                if let prog, let len = seconds(video.length), len > 0 {
                    GeometryReader { g in
                        Rectangle().fill(Color.red).frame(width: g.size.width * min(1, prog / len), height: 3)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                    }
                }
            }
            .frame(width: 150, height: 84)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 3) {
                Text(video.title).font(.subheadline.weight(.medium)).lineLimit(3)
                if showChannel && !video.channel.isEmpty {
                    Text(video.channel).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                HStack(spacing: 6) {
                    if !video.meta.isEmpty { Text(video.meta).lineLimit(1) }
                    if let dl {
                        switch dl.state {
                        case .done: Image(systemName: dl.audioOnly ? "headphones" : "arrow.down.circle.fill")
                        case .downloading, .queued: Image(systemName: "arrow.down.circle.dotted")
                        case .failed: Image(systemName: "exclamationmark.circle")
                        }
                    }
                }
                .font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .opacity(watched ? 0.45 : 1)
        .contentShape(Rectangle())
    }

    private func seconds(_ s: String) -> Double? {
        let p = s.split(separator: ":").compactMap { Double($0) }
        guard !p.isEmpty, p.count == s.split(separator: ":").count else { return nil }
        return p.reduce(0) { $0 * 60 + $1 }
    }
}

/// Shared context-menu actions for any video.
struct VideoMenu: View {
    var video: Video
    var onChannel: ((Channel) -> Void)?
    private var store: TubeStore { .shared }

    var body: some View {
        Button { store.toggleLater(video) } label: {
            store.isLater(video.id) ? Label("Remove from Watch later", systemImage: "clock.badge.xmark")
                                    : Label("Watch later", systemImage: "clock")
        }
        if let d = Downloads.shared.state(video.id), d.state != .failed {
            Button(role: .destructive) { Downloads.shared.delete(d) } label: { Label("Delete download", systemImage: "trash") }
        } else {
            Menu {
                ForEach(DownloadQuality.allCases) { q in
                    Button(q.rawValue) { Downloads.shared.start(video, quality: q) }
                }
            } label: { Label("Download", systemImage: "arrow.down.circle") }
        }
        Button {
            store.setWatched(video.id, !store.watched.contains(video.id))
        } label: {
            store.watched.contains(video.id) ? Label("Mark unwatched", systemImage: "eye.slash") : Label("Mark watched", systemImage: "eye")
        }
        if let cid = video.channelId, let onChannel {
            Button { onChannel(Channel(id: cid, name: video.channel)) } label: { Label("Go to channel", systemImage: "person.crop.square") }
        }
        ShareLink(item: video.watchURL) { Label("Share", systemImage: "square.and.arrow.up") }
    }
}

struct Toast: View {
    var text: String
    var body: some View {
        Text(text).font(.footnote.weight(.semibold))
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.ultraThickMaterial, in: Capsule())
            .padding(.top, 8)
            .transition(.move(edge: .top).combined(with: .opacity))
    }
}

struct EmptyNote: View {
    var icon: String
    var title: String
    var detail: String = ""
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.largeTitle).foregroundStyle(.tertiary)
            Text(title).font(.headline)
            if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center) }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
        .padding(.horizontal, 24)
    }
}
