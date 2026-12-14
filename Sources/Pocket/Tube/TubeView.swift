import SwiftUI

enum TubeSection: String, CaseIterable, Identifiable {
    case subs = "Subs", home = "Home", later = "Later", downloads = "Saved", history = "History"
    var id: String { rawValue }
}

struct TubeView: View {
    @State private var section: TubeSection = TubeSection(rawValue: UserDefaults.standard.string(forKey: "tubeSection") ?? "") ?? .subs
    @State private var query = ""
    @State private var searching = false
    @State private var results: [Video] = []
    @State private var resultsToken: String?
    @State private var searchError: String?
    @State private var home: [Video] = []
    @State private var homeToken: String?
    @State private var homeError: String?
    @State private var path = NavigationPath()

    private var store: TubeStore { .shared }
    private var engine: PlayerEngine { .shared }
    private var settings: AppSettings { .shared }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if searching || !results.isEmpty || searchError != nil {
                    searchResults
                } else {
                    Picker("Section", selection: $section) {
                        ForEach(TubeSection.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowSeparator(.hidden)
                    sectionContent
                }
            }
            .listStyle(.plain)
            .navigationTitle(searching || !results.isEmpty ? "Search" : "Videos")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Search YouTube")
            .onSubmit(of: .search) { Task { await search() } }
            .onChange(of: query) { _, q in if q.isEmpty { results = []; resultsToken = nil; searchError = nil } }
            .refreshable { await refresh() }
            .navigationDestination(for: Channel.self) { ChannelView(channel: $0) }
            .onChange(of: section) { _, s in
                UserDefaults.standard.set(s.rawValue, forKey: "tubeSection")
                Task { await loadIfNeeded() }
            }
            .task { await loadIfNeeded() }
            .onChange(of: store.pageId) { _, _ in
                home = []; homeToken = nil; homeError = nil
                Task { await loadIfNeeded() }
            }
        }
    }

    // MARK: sections

    @ViewBuilder private var sectionContent: some View {
        switch section {
        case .subs:
            if store.feed.isEmpty {
                if store.feedLoading { ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden) }
                else {
                    EmptyNote(icon: "person.2", title: "No subscriptions yet",
                              detail: "Sign in to YouTube or follow channels in Settings › YouTube. You can also import a Google Takeout subscriptions.csv.")
                        .listRowSeparator(.hidden)
                }
            } else {
                if let u = store.feedUpdated {
                    Text("Updated \(ago(u))").font(.caption).foregroundStyle(.secondary).listRowSeparator(.hidden)
                }
                videoList(store.feed.filter { !settings.hideWatched || !store.watched.contains($0.id) })
            }
        case .home:
            if store.signedIn && store.sessionExpired {
                EmptyNote(icon: "person.crop.circle.badge.exclamationmark", title: "YouTube signed you out", detail: "Settings › YouTube account › Sign in again.").listRowSeparator(.hidden)
            } else if !store.signedIn {
                EmptyNote(icon: "house", title: "Sign in for your home page", detail: "Settings › YouTube account.").listRowSeparator(.hidden)
            } else if let homeError {
                EmptyNote(icon: "exclamationmark.triangle", title: "Couldn't load home", detail: homeError).listRowSeparator(.hidden)
            } else if home.isEmpty {
                ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden)
            } else {
                videoList(home)
                if homeToken != nil {
                    ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden)
                        .task { await moreHome() }
                }
            }
        case .later:
            if store.later.isEmpty {
                EmptyNote(icon: "clock", title: "Nothing saved for later", detail: "Long-press any video › Watch later.").listRowSeparator(.hidden)
            } else {
                videoList(store.later)
            }
        case .downloads:
            DownloadsSection()
        case .history:
            if store.history.isEmpty {
                EmptyNote(icon: "clock.arrow.circlepath", title: "No history yet").listRowSeparator(.hidden)
            } else {
                videoList(store.history)
            }
        }
    }

    @ViewBuilder private var searchResults: some View {
        if let searchError {
            EmptyNote(icon: "exclamationmark.triangle", title: "Search failed", detail: searchError).listRowSeparator(.hidden)
        } else if searching && results.isEmpty {
            ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden)
        } else {
            videoList(results)
            if resultsToken != nil {
                ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden)
                    .task { await moreResults() }
            }
        }
    }

    private func videoList(_ vids: [Video]) -> some DynamicViewContent {
        ForEach(vids) { v in
            Button {
                engine.playVideo(v)
                engine.showWatch = true
            } label: { VideoRow(video: v) }
            .buttonStyle(.plain)
            .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
            .listRowSeparator(.hidden)
            .contextMenu { VideoMenu(video: v) { path.append($0) } }
            .swipeActions(edge: .trailing) {
                Button { store.toggleLater(v) } label: { Image(systemName: store.isLater(v.id) ? "clock.badge.xmark" : "clock") }.tint(.indigo)
                Button { Downloads.shared.start(v) } label: { Image(systemName: "arrow.down") }.tint(.blue)
            }
            .swipeActions(edge: .leading) {
                Button { store.setWatched(v.id, !store.watched.contains(v.id)) } label: { Image(systemName: "eye") }.tint(.gray)
            }
        }
    }

    // MARK: loading

    private func loadIfNeeded() async {
        switch section {
        case .subs:
            if store.feed.isEmpty || (store.feedUpdated.map { Date().timeIntervalSince($0) > 15 * 60 } ?? true) { await store.refreshFeed() }
        case .home:
            if home.isEmpty && store.signedIn { await loadHome() }
        default: break
        }
    }

    private func refresh() async {
        if !results.isEmpty { await search(); return }
        switch section {
        case .subs: await store.refreshFeed()
        case .home: await loadHome()
        default: break
        }
    }

    private func loadHome() async {
        do {
            let p = try await InnerTube.shared.browse("FEwhat_to_watch")
            home = p.videos; homeToken = p.token; homeError = nil
        } catch { homeError = error.localizedDescription }
    }

    private func moreHome() async {
        guard let t = homeToken else { return }
        let p = try? await InnerTube.shared.browse("FEwhat_to_watch", token: t)
        let seen = Set(home.map(\.id))
        home += (p?.videos ?? []).filter { !seen.contains($0.id) }
        homeToken = p?.token
    }

    private func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        searching = true; searchError = nil; results = []
        defer { searching = false }
        // A pasted YouTube link plays directly.
        if let id = Self.videoId(fromLink: q) {
            engine.playVideo(Video(id: id, title: "Loading…"))
            engine.showWatch = true
            return
        }
        do {
            let p = try await InnerTube.shared.search(q)
            results = p.videos; resultsToken = p.token
        } catch { searchError = error.localizedDescription }
    }

    private func moreResults() async {
        guard let t = resultsToken else { return }
        let p = try? await InnerTube.shared.search(query, token: t)
        let seen = Set(results.map(\.id))
        results += (p?.videos ?? []).filter { !seen.contains($0.id) }
        resultsToken = p?.token
    }

    static func videoId(fromLink s: String) -> String? {
        guard s.contains("youtu"), let c = URLComponents(string: s) else { return nil }
        if let v = c.queryItems?.first(where: { $0.name == "v" })?.value { return v }
        if c.host?.contains("youtu.be") == true { return String(c.path.dropFirst()) }
        if let r = c.path.range(of: #"/(shorts|live|embed)/"#, options: .regularExpression) { return String(c.path[r.upperBound...]) }
        return nil
    }
}

struct DownloadsSection: View {
    private var dl: Downloads { .shared }
    private var engine: PlayerEngine { .shared }

    var body: some View {
        if dl.items.isEmpty {
            EmptyNote(icon: "arrow.down.circle", title: "No downloads",
                      detail: "Long-press a video, or swipe left on it, to save it for offline viewing. Downloads keep going with the app closed.")
                .listRowSeparator(.hidden)
        } else {
            Text("\(dl.items.filter { $0.state == .done }.count) saved · \(fmtBytes(dl.totalBytes))")
                .font(.caption).foregroundStyle(.secondary).listRowSeparator(.hidden)
            ForEach(dl.items) { it in
                Button {
                    switch it.state {
                    case .done: engine.playVideo(it.video); engine.showWatch = true
                    case .failed: dl.retry(it)
                    default: break
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        VideoRow(video: it.video)
                        HStack {
                            Text(it.quality).font(.caption2.weight(.semibold))
                            switch it.state {
                            case .queued: Text("Waiting…")
                            case .downloading: ProgressView(value: it.progress).frame(maxWidth: 160); Text("\(Int(it.progress * 100))%")
                            case .done: Text(fmtBytes(it.bytes))
                            case .failed: Text(it.error ?? "Failed").foregroundStyle(.red).lineLimit(2)
                            }
                        }
                        .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                .listRowSeparator(.hidden)
                .swipeActions {
                    Button(role: .destructive) { dl.delete(it) } label: { Image(systemName: "trash") }
                }
            }
        }
    }
}

struct ChannelView: View {
    var channel: Channel
    @State private var name = ""
    @State private var avatar: URL?
    @State private var videos: [Video] = []
    @State private var token: String?
    @State private var error: String?
    @State private var loaded = false
    private var store: TubeStore { .shared }
    private var engine: PlayerEngine { .shared }

    var body: some View {
        List {
            HStack(spacing: 14) {
                AsyncImage(url: avatar) { p in
                    if let i = p.image { i.resizable().scaledToFill() } else { Image(systemName: "person.crop.circle.fill").resizable() }
                }
                    .frame(width: 56, height: 56).clipShape(Circle()).foregroundStyle(.secondary)
                VStack(alignment: .leading) {
                    Text(name.isEmpty ? channel.name : name).font(.title3.weight(.semibold))
                    Button(store.isFollowing(channel.id) ? "Following" : "Follow") {
                        store.isFollowing(channel.id) ? store.unfollow(channel.id) : store.follow(Channel(id: channel.id, name: name.isEmpty ? channel.name : name))
                    }
                    .buttonStyle(.bordered)
                    .tint(store.isFollowing(channel.id) ? .secondary : AppSettings.shared.accent)
                }
            }
            .listRowSeparator(.hidden)
            if let error { Text(error).foregroundStyle(.red).listRowSeparator(.hidden) }
            if !loaded { ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden) }
            ForEach(videos) { v in
                Button { engine.playVideo(v); engine.showWatch = true } label: { VideoRow(video: v, showChannel: false) }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                    .listRowSeparator(.hidden)
                    .contextMenu { VideoMenu(video: v) }
            }
            if token != nil {
                ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden).task { await more() }
            }
        }
        .listStyle(.plain)
        .navigationTitle(name.isEmpty ? channel.name : name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard !loaded else { return }
            do {
                let r = try await InnerTube.shared.channel(channel.id)
                name = r.name; avatar = r.avatar; videos = r.page.videos; token = r.page.token
            } catch {
                // Fall back to the RSS feed (latest ~15 uploads).
                videos = await RSSParser.fetch(channel.id)
                if videos.isEmpty { self.error = error.localizedDescription }
            }
            loaded = true
        }
    }

    private func more() async {
        guard let t = token else { return }
        let r = try? await InnerTube.shared.channel(channel.id, token: t)
        let seen = Set(videos.map(\.id))
        videos += (r?.page.videos ?? []).filter { !seen.contains($0.id) }.map { var v = $0; v.channel = name; v.channelId = channel.id; return v }
        token = r?.page.token
    }
}
