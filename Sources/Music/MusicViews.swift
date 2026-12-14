import SwiftUI
import UniformTypeIdentifiers

struct MusicView: View {
    @State private var pickFiles = false
    @State private var pickFolder = false
    @State private var filter = ""
    @State private var scanResult: String?
    private var lib: MusicLibrary { .shared }
    private var engine: PlayerEngine { .shared }

    private let cols = [GridItem(.adaptive(minimum: 150), spacing: 14)]

    var body: some View {
        NavigationStack {
            ScrollView {
                if let msg = lib.importing ?? scanResult {
                    Text(msg).font(.caption).foregroundStyle(.secondary).padding(.top, 4)
                }
                if lib.albums.isEmpty {
                    EmptyNote(icon: "music.note.list", title: "No music yet",
                              detail: "Tap + to import files or whole album folders. You can also copy folders into Files › On My iPhone › Pocket › Import, or share audio files to Pocket from any app.")
                } else if filter.isEmpty {
                    LazyVGrid(columns: cols, spacing: 18) {
                        ForEach(lib.albums) { a in
                            NavigationLink(value: a.name) { AlbumTile(album: a) }.buttonStyle(.plain)
                                .contextMenu {
                                    Button { engine.playTracks(a.tracks.map(\.id), shuffle: false) } label: { Label("Play", systemImage: "play") }
                                    Button { engine.playTracks(a.tracks.map(\.id), start: Int.random(in: 0..<a.tracks.count), shuffle: true) } label: { Label("Shuffle", systemImage: "shuffle") }
                                }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                } else {
                    let hits = lib.tracks.filter {
                        $0.title.localizedCaseInsensitiveContains(filter) || $0.artist.localizedCaseInsensitiveContains(filter) || $0.album.localizedCaseInsensitiveContains(filter)
                    }
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(hits) { t in
                            Button { engine.playTracks(hits.map(\.id), start: hits.firstIndex(of: t) ?? 0) } label: {
                                HStack(spacing: 12) {
                                    AlbumArt(album: t.album).frame(width: 40, height: 40).clipShape(RoundedRectangle(cornerRadius: 4))
                                    VStack(alignment: .leading) {
                                        Text(t.title).lineLimit(1)
                                        Text([t.artist, t.album].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 16).padding(.vertical, 6).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle("Music")
            .searchable(text: $filter, prompt: "Songs, artists, albums")
            .navigationDestination(for: String.self) { AlbumView(name: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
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
            }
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
}

struct AlbumTile: View {
    var album: Album
    var body: some View {
        let playing = PlayerEngine.shared.currentTrack?.album == album.name
        VStack(alignment: .leading, spacing: 4) {
            AlbumArt(album: album.name)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(playing ? AppSettings.shared.accent : .clear, lineWidth: 2))
            Text(album.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                .foregroundStyle(playing ? AppSettings.shared.accent : .primary)
            Text("\(album.tracks.count) tracks · \(ago(MusicLibrary.shared.lastPlayed[album.name]))")
                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

struct AlbumView: View {
    var name: String
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss
    private var lib: MusicLibrary { .shared }
    private var engine: PlayerEngine { .shared }

    var body: some View {
        if let a = lib.album(name) {
            List {
                VStack(spacing: 12) {
                    AlbumArt(album: a.name).frame(width: 220, height: 220).clipShape(RoundedRectangle(cornerRadius: 10))
                    Text(a.name).font(.title3.weight(.bold)).multilineTextAlignment(.center)
                    Text([a.artist, "\(a.tracks.count) tracks", fmtTime(a.duration)].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        Button { engine.playTracks(a.tracks.map(\.id), shuffle: false) } label: {
                            Label("Play", systemImage: "play.fill").frame(maxWidth: .infinity)
                                .foregroundStyle(AppSettings.shared.accent.ink)
                        }.buttonStyle(.borderedProminent)
                        Button { engine.playTracks(a.tracks.map(\.id), start: Int.random(in: 0..<a.tracks.count), shuffle: true) } label: {
                            Label("Shuffle", systemImage: "shuffle").frame(maxWidth: .infinity)
                        }.buttonStyle(.bordered)
                    }
                    .foregroundStyle(Color.primary)
                }
                .frame(maxWidth: .infinity)
                .listRowSeparator(.hidden)
                .padding(.vertical, 8)

                ForEach(Array(a.tracks.enumerated()), id: \.element.id) { i, t in
                    let cur = engine.currentTrack?.id == t.id
                    Button { engine.playTracks(a.tracks.map(\.id), start: i) } label: {
                        HStack(spacing: 12) {
                            Group {
                                if cur { Image(systemName: engine.isPlaying ? "speaker.wave.2.fill" : "speaker.fill") }
                                else { Text("\(t.trackNo ?? i + 1)") }
                            }
                            .font(.footnote.monospacedDigit()).foregroundStyle(cur ? AppSettings.shared.accent : .secondary).frame(width: 26)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(t.title).foregroundStyle(cur ? AppSettings.shared.accent : .primary).lineLimit(1)
                                if !t.artist.isEmpty && t.artist != a.artist { Text(t.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                            }
                            Spacer()
                            Text(fmtTime(t.duration)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        Button(role: .destructive) { lib.delete([t]) } label: { Image(systemName: "trash") }
                    }
                }
            }
            .listStyle(.plain)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Menu {
                    Button { newName = a.name; renaming = true } label: { Label("Rename album", systemImage: "pencil") }
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Delete album", systemImage: "trash") }
                } label: { Image(systemName: "ellipsis.circle") }
            }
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

struct NowPlayingView: View {
    @State private var showQueue = false
    private var engine: PlayerEngine { .shared }
    private var settings: AppSettings { .shared }

    var body: some View {
        let t = engine.currentTrack
        VStack(spacing: 20) {
            Capsule().fill(Color.secondary.opacity(0.5)).frame(width: 40, height: 5).padding(.top, 8)
            if showQueue {
                queueList
            } else {
                Spacer(minLength: 0)
                NowArt(item: engine.current, corner: 12)
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: 360)
                    .shadow(color: .black.opacity(0.5), radius: 20, y: 10)
                    .scaleEffect(engine.isPlaying ? 1 : 0.9)
                    .animation(.spring(duration: 0.35), value: engine.isPlaying)
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(t?.title ?? "Nothing playing").font(.title3.weight(.bold)).lineLimit(1)
                Text([t?.artist, t?.album].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Scrubber()
            HStack {
                Button { engine.setShuffle(!settings.shuffle) } label: {
                    Image(systemName: "shuffle").foregroundStyle(settings.shuffle ? settings.accent : .secondary)
                }
                Spacer()
                Button { engine.previous() } label: { Image(systemName: "backward.fill").font(.title) }
                Spacer()
                Button { engine.toggle() } label: {
                    Image(systemName: engine.isPlaying ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 68))
                }
                Spacer()
                Button { engine.next() } label: { Image(systemName: "forward.fill").font(.title) }
                Spacer()
                Button { engine.cycleRepeat() } label: {
                    Image(systemName: settings.repeatMode == .one ? "repeat.1" : "repeat")
                        .foregroundStyle(settings.repeatMode == .off ? .secondary : settings.accent)
                }
            }
            .font(.title3)
            .foregroundStyle(.primary)
            HStack {
                RoutePicker().frame(width: 40, height: 40)
                Spacer()
                Text("\(engine.index + 1) of \(engine.queue.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Button { withAnimation { showQueue.toggle() } } label: {
                    Image(systemName: "list.bullet").foregroundStyle(showQueue ? settings.accent : .secondary)
                }
                .frame(width: 40, height: 40)
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
        .background(alignment: .center) {
            NowArt(item: engine.current, corner: 0).blur(radius: 60).opacity(0.35).ignoresSafeArea()
        }
        .background(Color.black.ignoresSafeArea())
    }

    private var queueList: some View {
        ScrollViewReader { proxy in
            List {
                ForEach(Array(engine.queue.enumerated()), id: \.offset) { i, q in
                    let tr = q.trackID.flatMap { MusicLibrary.shared.byId[$0] }
                    Button { engine.jump(to: i) } label: {
                        HStack {
                            Text(tr?.title ?? q.video?.title ?? "?").lineLimit(1)
                                .foregroundStyle(i == engine.index ? settings.accent : (i < engine.index ? .secondary : .primary))
                            Spacer()
                            Text(fmtTime(tr?.duration ?? 0)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    .id(i)
                    .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .onAppear { proxy.scrollTo(engine.index, anchor: .center) }
        }
    }
}
