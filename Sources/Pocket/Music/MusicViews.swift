import SwiftUI
import UniformTypeIdentifiers

enum MusicRoute: Hashable {
    case album(String)
    case artist(String)
}

enum MusicFilter: String, CaseIterable, Identifiable {
    case all = "All", albums = "Albums", songs = "Songs", artists = "Artists"
    var id: String { rawValue }
}

extension Color {
    static let spotifyGreen = Color(red: 0.12, green: 0.84, blue: 0.38)
    /// "Now playing" highlight: the accent, unless it's plain white (then the familiar green).
    static var playing: Color {
        AppSettings.shared.accentHex.uppercased() == "#FFFFFF" ? .spotifyGreen : AppSettings.shared.accent
    }
}

// MARK: - Home

struct MusicView: View {
    @State private var path: [MusicRoute] = []
    @State private var pickFiles = false
    @State private var pickFolder = false
    @State private var query = ""
    @State private var scanResult: String?
    @AppStorage("musicFilter") private var filter: MusicFilter = .all
    private var lib: MusicLibrary { .shared }
    private var engine: PlayerEngine { .shared }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: []) {
                    if let msg = lib.importing ?? scanResult {
                        Text(msg).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.bottom, 6)
                    }
                    if lib.tracks.isEmpty {
                        EmptyNote(icon: "music.note.list", title: "No music yet",
                                  detail: "Tap + to import files or whole album folders. You can also copy folders into Files › On My iPhone › Pocket › Import, or share audio files to Pocket from any app.")
                    } else if !query.isEmpty {
                        searchResults
                    } else {
                        chips.padding(.bottom, 14)
                        switch filter {
                        case .all: home
                        case .albums: albumList
                        case .songs: songList
                        case .artists: artistList
                        }
                    }
                }
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.immediately)
            .background(Color.black)
            .navigationTitle("Music")
            .searchable(text: $query, prompt: "Songs, artists, albums")
            .navigationDestination(for: MusicRoute.self) { r in
                switch r {
                case .album(let n): AlbumView(name: n, nav: nav)
                case .artist(let n): ArtistView(name: n, nav: nav)
                }
            }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { addMenu } }
            .background {
                Color.clear.fileImporter(isPresented: $pickFiles, allowedContentTypes: [.audio], allowsMultipleSelection: true) { r in
                    if case .success(let urls) = r { Task { await lib.importItems(urls) } }
                }
                Color.clear.fileImporter(isPresented: $pickFolder, allowedContentTypes: [.folder], allowsMultipleSelection: true) { r in
                    if case .success(let urls) = r { Task { await lib.importItems(urls) } }
                }
            }
        }
    }

    private func nav(_ r: MusicRoute) { path.append(r) }

    private var addMenu: some View {
        Menu {
            Button { pickFiles = true } label: { Label("Import files", systemImage: "doc.badge.plus") }
            Button { pickFolder = true } label: { Label("Import album folder", systemImage: "folder.badge.plus") }
            Button {
                Task {
                    let n = await lib.scanImportFolder()
                    scanResult = n == 0 ? "Import folder is empty" : "Imported \(n) tracks"
                }
            } label: { Label("Scan Import folder", systemImage: "tray.and.arrow.down") }
            if !lib.tracks.isEmpty {
                Divider()
                Button { engine.playTracks(lib.tracks.map(\.id).shuffled(), shuffle: true) } label: { Label("Shuffle everything", systemImage: "shuffle") }
            }
        } label: { Image(systemName: "plus") }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(MusicFilter.allCases) { f in
                    Button { filter = f } label: {
                        Text(f.rawValue).font(.footnote.weight(.semibold))
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .background(filter == f ? Color.playing : Color(white: 0.16), in: Capsule())
                            .foregroundStyle(filter == f ? Color.black : Color.white)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    // MARK: All

    @ViewBuilder private var home: some View {
        let recent = Array(lib.albums.prefix(6))
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
            ForEach(recent) { a in
                Button { nav(.album(a.name)) } label: { RecentTile(album: a) }.buttonStyle(.plain)
                    .contextMenu { AlbumMenu(album: a) }
            }
        }
        .padding(.horizontal, 16)

        if lib.albums.count > 6 {
            shelfTitle("Jump back in")
            shelf(Array(lib.albums.dropFirst(6).prefix(20))) { a in
                Button { nav(.album(a.name)) } label: { AlbumCard(album: a) }.buttonStyle(.plain)
                    .contextMenu { AlbumMenu(album: a) }
            }
        }

        let added = Array(lib.recentlyAdded.prefix(20))
        shelfTitle("Recently added")
        shelf(added) { t in
            Button { engine.playTracks(added.map(\.id), start: added.firstIndex(of: t) ?? 0) } label: { SongCard(track: t) }
                .buttonStyle(.plain)
                .contextMenu { SongMenu(track: t, nav: nav) }
        }

        if !lib.artists.isEmpty {
            shelfTitle("Your artists")
            shelf(Array(lib.artists.prefix(20)), id: \.name) { a in
                Button { nav(.artist(a.name)) } label: { ArtistCard(name: a.name, track: a.tracks.first) }.buttonStyle(.plain)
            }
        }
    }

    private func shelfTitle(_ t: String) -> some View {
        Text(t).font(.title2.weight(.bold)).padding(.horizontal, 16).padding(.top, 26).padding(.bottom, 12)
    }

    private func shelf<T: Identifiable, V: View>(_ items: [T], @ViewBuilder _ cell: @escaping (T) -> V) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 14) { ForEach(items) { cell($0) } }.padding(.horizontal, 16)
        }
    }

    private func shelf<T, ID: Hashable, V: View>(_ items: [T], id: KeyPath<T, ID>, @ViewBuilder _ cell: @escaping (T) -> V) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 14) { ForEach(items, id: id) { cell($0) } }.padding(.horizontal, 16)
        }
    }

    // MARK: lists

    private var albumList: some View {
        ForEach(lib.albums) { a in
            Button { nav(.album(a.name)) } label: {
                LibraryRow(key: lib.albumArtKey(a.name), title: a.name,
                           subtitle: ["Album", a.artist].filter { !$0.isEmpty }.joined(separator: " • "),
                           active: engine.currentTrack?.album == a.name)
            }
            .buttonStyle(.plain)
            .contextMenu { AlbumMenu(album: a) }
        }
    }

    @ViewBuilder private var songList: some View {
        let all = lib.tracks.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        HStack {
            Text("\(all.count) songs").font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            PlayCircle(size: 48, playing: false) { engine.playTracks(all.map(\.id).shuffled(), shuffle: true) }
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "shuffle").font(.system(size: 11, weight: .bold)).padding(4)
                        .background(Circle().fill(Color.black)).foregroundStyle(Color.playing).offset(x: 4, y: 4)
                }
        }
        .padding(.horizontal, 16).padding(.bottom, 8)
        ForEach(Array(all.enumerated()), id: \.element.id) { i, t in
            SongRow(track: t, nav: nav) { engine.playTracks(all.map(\.id), start: i) }
        }
    }

    private var artistList: some View {
        ForEach(lib.artists, id: \.name) { a in
            Button { nav(.artist(a.name)) } label: {
                LibraryRow(key: a.tracks.first.map { lib.artKey($0) } ?? .none, title: a.name, subtitle: "Artist",
                           active: engine.currentTrack?.artist == a.name, round: true)
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder private var searchResults: some View {
        let q = query
        let songs = lib.tracks.filter {
            $0.title.localizedCaseInsensitiveContains(q) || $0.artist.localizedCaseInsensitiveContains(q) || $0.album.localizedCaseInsensitiveContains(q)
        }
        let albums = lib.albums.filter { $0.name.localizedCaseInsensitiveContains(q) || $0.artist.localizedCaseInsensitiveContains(q) }
        let artists = lib.artists.filter { $0.name.localizedCaseInsensitiveContains(q) }
        ForEach(artists.prefix(3), id: \.name) { a in
            Button { nav(.artist(a.name)) } label: {
                LibraryRow(key: a.tracks.first.map { lib.artKey($0) } ?? .none, title: a.name, subtitle: "Artist", active: false, round: true)
            }.buttonStyle(.plain)
        }
        ForEach(albums.prefix(4)) { a in
            Button { nav(.album(a.name)) } label: {
                LibraryRow(key: lib.albumArtKey(a.name), title: a.name, subtitle: ["Album", a.artist].filter { !$0.isEmpty }.joined(separator: " • "), active: false)
            }.buttonStyle(.plain)
        }
        ForEach(Array(songs.prefix(200).enumerated()), id: \.element.id) { i, t in
            SongRow(track: t, nav: nav) { engine.playTracks(songs.map(\.id), start: i) }
        }
        if songs.isEmpty && albums.isEmpty && artists.isEmpty {
            EmptyNote(icon: "magnifyingglass", title: "No results for “\(q)”")
        }
    }
}

// MARK: - Cells

private struct RecentTile: View {
    var album: Album
    var body: some View {
        let playing = PlayerEngine.shared.currentTrack?.album == album.name
        HStack(spacing: 8) {
            AlbumArt(album: album.name, px: 160).frame(width: 56, height: 56).clipped()
            Text(album.name).font(.caption.weight(.bold)).lineLimit(2)
                .foregroundStyle(playing ? Color.playing : .white)
            Spacer(minLength: 4)
            if playing && PlayerEngine.shared.isPlaying {
                Image(systemName: "waveform").font(.caption).foregroundStyle(Color.playing).padding(.trailing, 8)
            }
        }
        .frame(height: 56)
        .background(Color(white: 0.13))
        .clipShape(RoundedRectangle(cornerRadius: 5))
    }
}

private struct AlbumCard: View {
    var album: Album
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            AlbumArt(album: album.name, px: 300).frame(width: 150, height: 150).clipShape(RoundedRectangle(cornerRadius: 4))
            Text(album.name).font(.footnote.weight(.semibold)).lineLimit(1)
            Text(album.artist.isEmpty ? "Album" : album.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: 150, alignment: .leading)
    }
}

private struct SongCard: View {
    var track: Track
    var body: some View {
        let cur = PlayerEngine.shared.currentTrack?.id == track.id
        VStack(alignment: .leading, spacing: 6) {
            TrackArt(track: track, px: 300).frame(width: 130, height: 130).clipShape(RoundedRectangle(cornerRadius: 4))
            Text(track.title).font(.footnote.weight(.semibold)).lineLimit(1).foregroundStyle(cur ? Color.playing : .white)
            Text(track.artist.isEmpty ? track.album : track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: 130, alignment: .leading)
    }
}

private struct ArtistCard: View {
    var name: String
    var track: Track?
    var body: some View {
        VStack(spacing: 8) {
            TrackArt(track: track, px: 300).frame(width: 120, height: 120).clipShape(Circle())
            Text(name).font(.footnote.weight(.semibold)).lineLimit(1)
        }
        .frame(width: 120)
    }
}

struct LibraryRow: View {
    var key: ArtKey
    var title: String
    var subtitle: String
    var active: Bool
    var round = false
    var body: some View {
        HStack(spacing: 12) {
            ArtImage(key: key, px: 160).frame(width: 60, height: 60)
                .clipShape(round ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 3)))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.medium)).lineLimit(1).foregroundStyle(active ? Color.playing : .white)
                Text(subtitle).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 5)
        .contentShape(Rectangle())
    }
}

/// A song: its own artwork, title (green while playing), artist, and a ••• menu.
struct SongRow: View {
    var track: Track
    var subtitle: String?
    var nav: ((MusicRoute) -> Void)?
    var play: () -> Void

    var body: some View {
        let engine = PlayerEngine.shared
        let cur = engine.currentTrack?.id == track.id
        HStack(spacing: 12) {
            Button(action: play) {
                HStack(spacing: 12) {
                    TrackArt(track: track, px: 160).frame(width: 48, height: 48).clipShape(RoundedRectangle(cornerRadius: 3))
                        .overlay {
                            if cur && engine.isPlaying {
                                Color.black.opacity(0.45)
                                Image(systemName: "waveform").font(.callout.weight(.semibold)).foregroundStyle(Color.playing)
                                    .symbolEffect(.variableColor.iterative, isActive: true)
                            }
                        }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.title).font(.body).lineLimit(1).foregroundStyle(cur ? Color.playing : .white)
                        Text(subtitle ?? [track.artist, track.album].filter { !$0.isEmpty }.joined(separator: " • "))
                            .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Menu { SongMenu(track: track, nav: nav) } label: {
                Image(systemName: "ellipsis").font(.body).foregroundStyle(.secondary).frame(width: 32, height: 44).contentShape(Rectangle())
            }
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 4)
        .contextMenu { SongMenu(track: track, nav: nav) }
    }
}

struct SongMenu: View {
    var track: Track
    var nav: ((MusicRoute) -> Void)?
    var body: some View {
        let engine = PlayerEngine.shared
        Button { engine.playNext(track.id) } label: { Label("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") }
        Button { engine.addToQueue(track.id) } label: { Label("Add to queue", systemImage: "text.line.last.and.arrowtriangle.forward") }
        if let nav {
            Button { nav(.album(track.album)) } label: { Label("Go to album", systemImage: "square.stack") }
            if !track.artist.isEmpty {
                Button { nav(.artist(track.artist)) } label: { Label("Go to artist", systemImage: "person") }
            }
        }
        Button(role: .destructive) { MusicLibrary.shared.delete([track]) } label: { Label("Delete from iPhone", systemImage: "trash") }
    }
}

struct AlbumMenu: View {
    var album: Album
    var body: some View {
        let engine = PlayerEngine.shared
        Button { engine.playTracks(album.tracks.map(\.id), shuffle: false) } label: { Label("Play", systemImage: "play") }
        Button { engine.playTracks(album.tracks.map(\.id), start: Int.random(in: 0..<album.tracks.count), shuffle: true) } label: { Label("Shuffle", systemImage: "shuffle") }
        Button { for t in album.tracks.reversed() { engine.playNext(t.id) } } label: { Label("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") }
    }
}

/// Big round play/pause button.
struct PlayCircle: View {
    var size: CGFloat = 56
    var playing: Bool
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.system(size: size * 0.4, weight: .bold))
                .offset(x: playing ? 0 : size * 0.03)
                .frame(width: size, height: size)
                .background(Circle().fill(Color.playing))
                .foregroundStyle(.black)
        }
        .buttonStyle(.plain)
    }
}

/// Dominant colour of a picture, faded into black: the backdrop for album, artist and Now Playing screens.
struct ArtBackdrop: View {
    var key: ArtKey
    var height: CGFloat? = 420
    @State private var color: Color = Color(white: 0.2)
    var body: some View {
        LinearGradient(colors: [color, color.opacity(0.55), .black], startPoint: .top, endPoint: .bottom)
            .frame(height: height)
            .frame(maxHeight: .infinity, alignment: .top)
            .task(id: "\(key)") { if let c = await ArtStore.shared.color(key) { withAnimation(.easeOut(duration: 0.4)) { color = c } } }
    }
}

// MARK: - Album

struct AlbumView: View {
    var name: String
    var nav: (MusicRoute) -> Void
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss
    private var lib: MusicLibrary { .shared }
    private var engine: PlayerEngine { .shared }

    var body: some View {
        if let a = lib.album(name) {
            let ids = a.tracks.map(\.id)
            let isThis = engine.currentTrack?.album == a.name
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    AlbumArt(album: a.name, px: 600)
                        .frame(width: 240, height: 240).clipShape(RoundedRectangle(cornerRadius: 4))
                        .shadow(color: .black.opacity(0.6), radius: 24, y: 12)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8).padding(.bottom, 20)
                    Text(a.name).font(.title2.weight(.bold)).lineLimit(2)
                    if !a.artist.isEmpty {
                        Button { if a.artist != "Various artists" { nav(.artist(a.artist)) } } label: {
                            HStack(spacing: 8) {
                                TrackArt(track: a.tracks.first, px: 96).frame(width: 24, height: 24).clipShape(Circle())
                                Text(a.artist).font(.footnote.weight(.bold))
                            }
                        }
                        .buttonStyle(.plain).padding(.top, 8)
                    }
                    Text("Album • \(a.tracks.count) songs • \(fmtTime(a.duration))").font(.caption).foregroundStyle(.secondary).padding(.top, 6)
                    HStack(spacing: 22) {
                        Menu {
                            Button { newName = a.name; renaming = true } label: { Label("Rename album", systemImage: "pencil") }
                            Button { for t in a.tracks.reversed() { engine.playNext(t.id) } } label: { Label("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") }
                            Button(role: .destructive) { confirmDelete = true } label: { Label("Delete album", systemImage: "trash") }
                        } label: { Image(systemName: "ellipsis").font(.title3).foregroundStyle(.secondary).frame(height: 44) }
                        Spacer()
                        Button { engine.setShuffle(!AppSettings.shared.shuffle) } label: {
                            Image(systemName: "shuffle").font(.title3)
                                .foregroundStyle(AppSettings.shared.shuffle ? Color.playing : .secondary)
                        }
                        .buttonStyle(.plain)
                        PlayCircle(playing: isThis && engine.isPlaying) {
                            if isThis { engine.toggle() } else { engine.playTracks(ids, start: AppSettings.shared.shuffle ? Int.random(in: 0..<ids.count) : 0) }
                        }
                    }
                    .padding(.top, 8)
                }
                .padding(.horizontal, 16)

                LazyVStack(spacing: 0) {
                    ForEach(Array(a.tracks.enumerated()), id: \.element.id) { i, t in
                        SongRow(track: t, subtitle: t.artist.isEmpty ? a.artist : t.artist, nav: nav) { engine.playTracks(ids, start: i) }
                    }
                }
                .padding(.top, 8).padding(.bottom, 30)
            }
            .background(alignment: .top) { ArtBackdrop(key: lib.albumArtKey(a.name)).ignoresSafeArea() }
            .background(Color.black)
            .navigationTitle(a.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .alert("Rename album", isPresented: $renaming) {
                TextField("Name", text: $newName)
                Button("Cancel", role: .cancel) {}
                Button("Rename") { lib.rename(album: a.name, to: newName); dismiss() }
            }
            .confirmationDialog("Delete \(a.name) (\(a.tracks.count) tracks) from this iPhone?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { lib.delete(a.tracks); dismiss() }
            }
        } else {
            EmptyNote(icon: "music.note", title: "Album not found")
        }
    }
}

// MARK: - Artist

struct ArtistView: View {
    var name: String
    var nav: (MusicRoute) -> Void
    private var lib: MusicLibrary { .shared }
    private var engine: PlayerEngine { .shared }

    var body: some View {
        let songs = lib.artists.first { $0.name == name }?.tracks ?? []
        let albums = lib.albums.filter { a in a.tracks.contains { $0.artist == name } }
        let ids = songs.map(\.id)
        let isThis = engine.currentTrack?.artist == name
        let key = songs.first.map { lib.artKey($0) } ?? .none
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ArtImage(key: key, px: 600).frame(width: 200, height: 200).clipShape(Circle())
                    .shadow(color: .black.opacity(0.6), radius: 24, y: 12)
                    .frame(maxWidth: .infinity).padding(.top, 8).padding(.bottom, 18)
                Text(name).font(.largeTitle.weight(.bold)).lineLimit(2).minimumScaleFactor(0.6)
                HStack {
                    Text("\(songs.count) songs").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button { engine.setShuffle(!AppSettings.shared.shuffle) } label: {
                        Image(systemName: "shuffle").font(.title3).foregroundStyle(AppSettings.shared.shuffle ? Color.playing : .secondary)
                    }
                    .buttonStyle(.plain).padding(.trailing, 14)
                    PlayCircle(playing: isThis && engine.isPlaying) {
                        if isThis { engine.toggle() } else { engine.playTracks(ids, start: AppSettings.shared.shuffle ? Int.random(in: 0..<max(1, ids.count)) : 0) }
                    }
                }
                .padding(.top, 8)
                Text("Songs").font(.title3.weight(.bold)).padding(.top, 18).padding(.bottom, 6)
            }
            .padding(.horizontal, 16)
            LazyVStack(spacing: 0) {
                ForEach(Array(songs.enumerated()), id: \.element.id) { i, t in
                    SongRow(track: t, subtitle: t.album, nav: nav) { engine.playTracks(ids, start: i) }
                }
            }
            if !albums.isEmpty {
                Text("Albums").font(.title3.weight(.bold)).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.top, 22).padding(.bottom, 10)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(albums) { a in
                            Button { nav(.album(a.name)) } label: { AlbumCard(album: a) }.buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            Spacer(minLength: 30)
        }
        .background(alignment: .top) { ArtBackdrop(key: key).ignoresSafeArea() }
        .background(Color.black)
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
    }
}

// MARK: - Now Playing

struct NowPlayingView: View {
    @State private var showQueue = false
    @Environment(\.dismiss) private var dismiss
    private var engine: PlayerEngine { .shared }
    private var settings: AppSettings { .shared }

    var body: some View {
        let t = engine.currentTrack
        let key = t.map { MusicLibrary.shared.artKey($0) } ?? .none
        VStack(spacing: 0) {
            header(t)
            if showQueue {
                queueList.padding(.top, 8)
            } else {
                Spacer(minLength: 12)
                TrackArt(track: t, px: 900)
                    .aspectRatio(1, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .shadow(color: .black.opacity(0.5), radius: 30, y: 14)
                    .frame(maxWidth: 380)
                Spacer(minLength: 12)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(t?.title ?? "Nothing playing").font(.title2.weight(.bold)).lineLimit(1)
                Text(t?.artist.isEmpty == false ? t!.artist : (t?.album ?? "")).font(.body).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 20)
            Scrubber(tint: .white).padding(.top, 14)
            controls.padding(.top, 6)
            HStack {
                RoutePicker().frame(width: 36, height: 36)
                Spacer()
                Button { withAnimation(.spring(duration: 0.3)) { showQueue.toggle() } } label: {
                    Image(systemName: "list.bullet").font(.body.weight(.semibold))
                        .foregroundStyle(showQueue ? Color.playing : .white.opacity(0.8))
                        .frame(width: 36, height: 36)
                }
            }
            .padding(.top, 14)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 10)
        .foregroundStyle(.white)
        .background { ArtBackdrop(key: key, height: nil).ignoresSafeArea() }
        .background(Color.black.ignoresSafeArea())
        .presentationDragIndicator(.hidden)
    }

    private func header(_ t: Track?) -> some View {
        HStack {
            Button { dismiss() } label: { Image(systemName: "chevron.down").font(.title3.weight(.semibold)).frame(width: 36, height: 36) }
            Spacer()
            VStack(spacing: 2) {
                Text("PLAYING FROM ALBUM").font(.caption2.weight(.medium)).kerning(0.8).foregroundStyle(.white.opacity(0.7))
                Text(t?.album ?? "").font(.caption.weight(.bold)).lineLimit(1)
            }
            Spacer()
            Menu {
                if let t {
                    Button { MusicLibrary.shared.delete([t]) } label: { Label("Delete from iPhone", systemImage: "trash") }
                }
                Button(role: .destructive) { engine.stop(); dismiss() } label: { Label("Stop and clear queue", systemImage: "xmark") }
            } label: { Image(systemName: "ellipsis").font(.title3.weight(.semibold)).frame(width: 36, height: 36) }
        }
        .padding(.top, 10)
    }

    private var controls: some View {
        HStack {
            Button { engine.setShuffle(!settings.shuffle) } label: {
                Image(systemName: "shuffle").font(.title3)
                    .foregroundStyle(settings.shuffle ? Color.playing : .white)
                    .overlay(alignment: .bottom) { if settings.shuffle { Circle().fill(Color.playing).frame(width: 4, height: 4).offset(y: 10) } }
            }
            Spacer()
            Button { engine.previous() } label: { Image(systemName: "backward.end.fill").font(.system(size: 30)) }
            Spacer()
            Button { engine.toggle() } label: {
                Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 28, weight: .bold))
                    .offset(x: engine.isPlaying ? 0 : 2)
                    .frame(width: 68, height: 68)
                    .background(Circle().fill(Color.white))
                    .foregroundStyle(.black)
            }
            Spacer()
            Button { engine.next() } label: { Image(systemName: "forward.end.fill").font(.system(size: 30)) }
            Spacer()
            Button { engine.cycleRepeat() } label: {
                Image(systemName: settings.repeatMode == .one ? "repeat.1" : "repeat").font(.title3)
                    .foregroundStyle(settings.repeatMode == .off ? .white : Color.playing)
                    .overlay(alignment: .bottom) { if settings.repeatMode != .off { Circle().fill(Color.playing).frame(width: 4, height: 4).offset(y: 10) } }
            }
        }
        .buttonStyle(.plain)
    }

    private var queueList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Text("Now playing").font(.headline).padding(.bottom, 8)
                    ForEach(Array(engine.queue.enumerated()), id: \.offset) { i, q in
                        if i == engine.index + 1 { Text("Next up").font(.headline).padding(.top, 14).padding(.bottom, 8) }
                        if i >= engine.index { queueRow(i, q).id(i) }
                    }
                }
            }
            .onAppear { proxy.scrollTo(engine.index, anchor: .top) }
        }
    }

    private func queueRow(_ i: Int, _ q: QueueItem) -> some View {
        let tr = q.trackID.flatMap { MusicLibrary.shared.byId[$0] }
        return Button { engine.jump(to: i) } label: {
            HStack(spacing: 12) {
                TrackArt(track: tr, px: 160).frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 3))
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr?.title ?? q.video?.title ?? "?").lineLimit(1).foregroundStyle(i == engine.index ? Color.playing : .white)
                    Text(tr?.artist ?? "").font(.caption).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                }
                Spacer()
            }
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
