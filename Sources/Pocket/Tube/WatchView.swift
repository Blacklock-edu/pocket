import SwiftUI

struct WatchView: View {
    @State private var info: WatchInfo?
    @State private var infoFor: String?
    @State private var infoError: String?
    @State private var showDesc = false
    @State private var comments: [Comment] = []
    @State private var commentsNext: String?
    @State private var newestToken: String?
    @State private var topToken: String?
    @State private var commentSort = 0
    @State private var commentsLoading = false
    @State private var path = NavigationPath()
    @Environment(\.dismiss) private var dismiss

    private var engine: PlayerEngine { .shared }
    private var store: TubeStore { .shared }
    private var settings: AppSettings { .shared }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                if let v = engine.currentVideo {
                    playerArea(v)
                    ScrollView {
                        details(v).padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 40)
                    }
                    .task(id: v.id) { await loadInfo(v) }
                } else {
                    EmptyNote(icon: "play.rectangle", title: "Nothing playing")
                    Spacer()
                }
            }
            .background(Color.black)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Channel.self) { ChannelView(channel: $0) }
        }
        .presentationDragIndicator(.visible)
    }

    // MARK: player

    @ViewBuilder private func playerArea(_ v: Video) -> some View {
        ZStack {
            if engine.hasVideo {
                VideoSurface()
            } else {
                Thumb(video: v).overlay(Color.black.opacity(0.35)).overlay {
                    Button { engine.toggle() } label: {
                        Image(systemName: engine.isPlaying ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 56))
                    }
                }.clipped()
            }
            if engine.loading && engine.player.currentItem == nil { ProgressView().controlSize(.large) }
            if let e = engine.error {
                VStack(spacing: 10) {
                    Text(e).font(.footnote).multilineTextAlignment(.center)
                    Button { engine.playVideo(v) } label: { Text("Retry").foregroundStyle(settings.accent.ink) }.buttonStyle(.borderedProminent)
                }
                .padding().frame(maxWidth: .infinity, maxHeight: .infinity).background(.black.opacity(0.8))
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .background(Color.black)
        .overlay(alignment: .bottomTrailing) {
            if let s = engine.skipOffer {
                Button {
                    engine.seek(s.end)
                } label: {
                    Label("Skip \(sbCategories.first { $0.id == s.cat }?.label.lowercased() ?? s.cat)", systemImage: "forward.end.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(settings.accent.ink)
                }
                .buttonStyle(.borderedProminent)
                .padding(10)
                .padding(.bottom, 36)
            }
        }
        if !engine.hasVideo {
            Scrubber(segments: engine.segments).padding(.horizontal, 14).padding(.top, 8)
        }
    }

    // MARK: details

    @ViewBuilder private func details(_ v: Video) -> some View {
        let i = info?.title.isEmpty == false && infoFor == v.id ? info : nil
        VStack(alignment: .leading, spacing: 14) {
            Text(i?.title ?? v.title).font(.headline)
            Text([i?.views, i?.date].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ").ifEmpty(v.meta))
                .font(.caption).foregroundStyle(.secondary)

            channelRow(v, i)
            actions(v)

            if let i, !i.chapters.isEmpty { chapters(i.chapters) }

            if let d = i?.description, !d.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(d).font(.footnote).lineLimit(showDesc ? nil : 3).textSelection(.enabled)
                    Button(showDesc ? "Less" : "More") { withAnimation { showDesc.toggle() } }.font(.footnote.weight(.semibold))
                }
                .padding(12)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
            }
            if let infoError, i == nil {
                Text(Downloads.shared.item(for: v.id) != nil ? "Offline: showing saved details." : infoError)
                    .font(.caption).foregroundStyle(.secondary)
            }

            if let i, !i.related.isEmpty {
                Text("Up next").font(.headline).padding(.top, 6)
                ForEach(i.related.prefix(20)) { r in
                    Button { engine.playVideo(r) } label: { VideoRow(video: r) }
                        .buttonStyle(.plain)
                        .contextMenu { VideoMenu(video: r) { path.append($0) } }
                }
            }

            if i?.commentsToken != nil { commentsSection(i!) }
        }
    }

    private func channelRow(_ v: Video, _ i: WatchInfo?) -> some View {
        let cid = i?.channelId ?? v.channelId
        let name = (i?.channel).flatMap { $0.isEmpty ? nil : $0 } ?? v.channel
        return HStack(spacing: 10) {
            Button {
                if let cid { path.append(Channel(id: cid, name: name)) }
            } label: {
                HStack(spacing: 10) {
                    AsyncImage(url: i?.avatar) { p in
                        if let img = p.image { img.resizable().scaledToFill() } else { Image(systemName: "person.crop.circle.fill").resizable() }
                    }
                    .frame(width: 36, height: 36).clipShape(Circle()).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        if let s = i?.subscribers, !s.isEmpty { Text(s).font(.caption2).foregroundStyle(.secondary) }
                    }
                }
            }
            .buttonStyle(.plain)
            Spacer()
            if let cid {
                let on = store.isFollowing(cid)
                Button(on ? "Following" : "Follow") {
                    on ? store.unfollow(cid) : store.follow(Channel(id: cid, name: name))
                }
                .buttonStyle(.bordered)
                .tint(on ? .secondary : settings.accent)
                .controlSize(.small)
            }
        }
    }

    private func actions(_ v: Video) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                pill(store.isLater(v.id) ? "Saved" : "Later", store.isLater(v.id) ? "clock.fill" : "clock") { store.toggleLater(v) }
                downloadPill(v)
                Menu {
                    ForEach([0.75, 1, 1.25, 1.5, 1.75, 2] as [Float], id: \.self) { r in
                        Button { engine.setSpeed(r) } label: {
                            if settings.videoSpeed == r { Label(speedLabel(r), systemImage: "checkmark") } else { Text(speedLabel(r)) }
                        }
                    }
                } label: { pillLabel(speedLabel(settings.videoSpeed), "gauge.with.dots.needle.50percent") }
                qualityMenu
                ShareLink(item: v.watchURL) { pillLabel("Share", "square.and.arrow.up") }
                RoutePicker().frame(width: 36, height: 32)
            }
        }
    }

    @ViewBuilder private func downloadPill(_ v: Video) -> some View {
        if let d = Downloads.shared.state(v.id) {
            switch d.state {
            case .done: pill(d.audioOnly ? "Audio saved" : "Saved", "checkmark.circle.fill") {}
            case .downloading, .queued: pill("\(Int(d.progress * 100))%", "arrow.down.circle.dotted") {}
            case .failed: pill("Retry", "exclamationmark.circle") { Downloads.shared.retry(d) }
            }
        } else {
            Menu {
                ForEach(DownloadQuality.allCases) { q in Button(q.rawValue) { Downloads.shared.start(v, quality: q) } }
            } label: { pillLabel("Download", "arrow.down.circle") }
        }
    }

    @ViewBuilder private var qualityMenu: some View {
        if !engine.playingDownload {
            let offered = engine.heights
            let options = VideoQuality.allCases.filter { q in
                guard let h = q.height else { return true }
                return offered.isEmpty ? q.height! <= 1080 : offered.contains(h)
            }
            Menu {
                ForEach(options) { q in
                    Button { engine.setQuality(q) } label: {
                        if engine.quality == q { Label(q.label, systemImage: "checkmark") } else { Text(q.label) }
                    }
                }
            } label: { pillLabel(engine.quality.label, engine.quality.icon) }
        }
    }

    private func speedLabel(_ r: Float) -> String { r == 1 ? "1×" : String(format: "%g×", r) }

    private func pill(_ t: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { pillLabel(t, icon) }
    }

    private func pillLabel(_ t: String, _ icon: String) -> some View {
        Label(t, systemImage: icon).font(.footnote.weight(.medium))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Color.white.opacity(0.1), in: Capsule())
            .foregroundStyle(.primary)
    }

    private func chapters(_ cs: [Chapter]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Chapters").font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(cs, id: \.self) { c in
                        let active = engine.time >= c.start && (cs.first { $0.start > c.start }.map { engine.time < $0.start } ?? true)
                        Button { engine.seek(c.start) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(fmtTime(c.start)).font(.caption2.monospacedDigit()).foregroundStyle(active ? settings.accent : .secondary)
                                Text(c.title).font(.caption).lineLimit(2).frame(width: 130, alignment: .leading)
                            }
                            .padding(8)
                            .background(Color.white.opacity(active ? 0.16 : 0.07), in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: comments

    private func commentsSection(_ i: WatchInfo) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Comments").font(.headline)
                if !i.commentCount.isEmpty { Text(i.commentCount).font(.subheadline).foregroundStyle(.secondary) }
                Spacer()
                if newestToken != nil || commentSort == 1 {
                    Picker("Sort", selection: $commentSort) { Text("Top").tag(0); Text("Newest").tag(1) }
                        .pickerStyle(.segmented).frame(width: 140)
                        .onChange(of: commentSort) { _, s in
                            comments = []
                            Task { await loadComments(s == 0 ? topToken : newestToken, reset: true) }
                        }
                }
            }
            .padding(.top, 8)
            if comments.isEmpty && !commentsLoading {
                Button("Load comments") { Task { topToken = i.commentsToken; await loadComments(i.commentsToken, reset: true) } }
                    .buttonStyle(.bordered)
            }
            ForEach(comments) { c in
                HStack(alignment: .top, spacing: 10) {
                    AsyncImage(url: c.avatar) { p in
                        if let img = p.image { img.resizable().scaledToFill() } else { Color.white.opacity(0.1) }
                    }
                    .frame(width: 28, height: 28).clipShape(Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(c.author)  ·  \(c.when)").font(.caption2).foregroundStyle(.secondary)
                        Text(c.text).font(.footnote).textSelection(.enabled)
                        HStack(spacing: 12) {
                            if !c.likes.isEmpty { Label(c.likes, systemImage: "hand.thumbsup") }
                            if !c.replies.isEmpty && c.replies != "0" { Label(c.replies, systemImage: "bubble.left") }
                        }
                        .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            if commentsLoading { ProgressView().frame(maxWidth: .infinity) }
            else if commentsNext != nil && !comments.isEmpty {
                Color.clear.frame(height: 1).task { await loadComments(commentsNext, reset: false) }
            }
        }
    }

    private func loadComments(_ token: String?, reset: Bool) async {
        guard let token, !commentsLoading else { return }
        commentsLoading = true
        defer { commentsLoading = false }
        do {
            let r = try await InnerTube.shared.comments(token)
            comments = reset ? r.items : comments + r.items
            commentsNext = r.next
            if let n = r.newest, newestToken == nil { newestToken = n }
        } catch {
            Log.add("comments: \(error.localizedDescription)")
        }
    }

    private func loadInfo(_ v: Video) async {
        guard infoFor != v.id else { return }
        info = nil; infoError = nil; comments = []; commentsNext = nil; newestToken = nil; commentSort = 0; showDesc = false
        do {
            let w = try await InnerTube.shared.watch(v.id)
            guard engine.currentVideo?.id == v.id else { return }
            info = w; infoFor = v.id
        } catch {
            infoError = error.localizedDescription
        }
    }
}

extension String {
    func ifEmpty(_ s: String) -> String { isEmpty ? s : self }
}
