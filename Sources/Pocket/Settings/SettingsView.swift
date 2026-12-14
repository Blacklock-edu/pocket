import SwiftUI
import WebKit
import UniformTypeIdentifiers

struct SettingsView: View {
    @State private var signIn = false
    @State private var pickCookies = false
    @State private var confirmWipe = false
    @State private var musicBytes: Int64 = 0
    @State private var note: String?
    private var settings: AppSettings { .shared }
    private var store: TubeStore { .shared }

    static let accents = ["#FFFFFF", "#8D8D8D", "#E06C75", "#E5C07B", "#98C379", "#56B6C2", "#61AFEF", "#C678DD"]

    var body: some View {
        @Bindable var s = settings
        NavigationStack {
            Form {
                Section("Appearance") {
                    HStack(spacing: 10) {
                        ForEach(Self.accents, id: \.self) { h in
                            Circle().fill(Color(hex: h)).frame(width: 30, height: 30)
                                .overlay(Circle().stroke(Color.primary, lineWidth: settings.accentHex == h ? 2 : 0).padding(-3))
                                .onTapGesture { settings.accentHex = h }
                        }
                        ColorPicker("", selection: Binding(get: { settings.accent }, set: { settings.accentHex = $0.hex }), supportsOpacity: false)
                            .labelsHidden()
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    Toggle("Resume on launch", isOn: $s.resume)
                    Toggle("Smart previous", isOn: $s.smartPrev)
                } header: { Text("Music") } footer: { Text("Smart previous restarts the song if you're more than 3 seconds in.") }

                Section {
                    Picker("Default speed", selection: $s.videoSpeed) {
                        ForEach([0.75, 1, 1.25, 1.5, 1.75, 2] as [Float], id: \.self) { Text(String(format: "%g×", $0)).tag($0) }
                    }
                    Toggle("Picture in Picture on swipe home", isOn: $s.autoPiP)
                    Toggle("Hide watched in Subs", isOn: $s.hideWatched)
                    Picker("Quality on Wi-Fi", selection: $s.qualityWifi) {
                        ForEach(VideoQuality.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Quality on mobile data", selection: $s.qualityCellular) {
                        ForEach(VideoQuality.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Download quality", selection: $s.downloadQuality) {
                        ForEach(DownloadQuality.allCases) { Text($0.rawValue).tag($0) }
                    }
                    NavigationLink("SponsorBlock") { SponsorBlockSettings() }
                } header: { Text("Videos") } footer: {
                    Text("Quality applies to each new video; change it for the current one from the player. A resolution is the most it will use; Sound only streams just the audio, which saves data. Videos keep playing as audio when the screen is off or you leave the app. Lock-screen controls skip ±15 s.")
                }

                Section {
                    if store.signedIn && store.sessionExpired {
                        Label("YouTube signed this session out", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Button("Sign in again") { signIn = true }
                    } else if store.signedIn {
                        Label("Signed in", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        NavigationLink {
                            ChannelPicker()
                        } label: {
                            LabeledContent("Channel", value: store.channelName ?? "Main channel")
                        }
                        Toggle("Add to YouTube watch history", isOn: $s.syncHistory)
                        Button("Sign out", role: .destructive) { store.signOut() }
                    } else {
                        Button("Sign in to YouTube") { signIn = true }
                        Button("Import cookies.txt") { pickCookies = true }
                    }
                    NavigationLink("Followed channels (\(store.follows.count))") { FollowsView() }
                } header: { Text("YouTube account") } footer: {
                    Text("Signing in gives you your home page and subscriptions feed. Pick a channel to use a brand account's subscriptions and recommendations. Your cookies stay on this iPhone and are only sent to youtube.com. Playback never uses your account. If Google blocks the in-app sign-in, export cookies.txt from a desktop browser and import it here.")
                }

                Section("Storage") {
                    LabeledContent("Music", value: fmtBytes(musicBytes))
                    LabeledContent("Video downloads", value: fmtBytes(Downloads.shared.totalBytes))
                    Button("Delete all music", role: .destructive) { confirmWipe = true }
                }

                if ToolTransfer.hasData {
                    Section {
                        Button("Prepare data") {
                            do { _ = try ToolTransfer.export(); note = "Saved “\(ToolTransfer.fileName)” in Files › On My iPhone › Pocket. Now open Tools and tap Import." }
                            catch { note = "Couldn't write the file: \(error.localizedDescription)" }
                        }
                    } header: { Text("Tools app") } footer: {
                        Text("Koine, Earwise, Claude Remote and Prompter Cam are now in the separate Tools app. This packs your progress, scripts and hosts into one file that Tools can import. Prompter Cam takes stay in Files › Pocket › Takes.")
                    }
                }

                Section {
                    NavigationLink("Debug log") { LogView() }
                    LabeledContent("Version", value: (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") + " (" + (Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") + ")")
                }
            }
            .navigationTitle("Settings")
            .task { musicBytes = MusicLibrary.shared.totalBytes }
            .sheet(isPresented: $signIn) { SignInSheet { cookies in store.signIn(cookies: cookies); signIn = false } }
            .fileImporter(isPresented: $pickCookies, allowedContentTypes: [.plainText, .data]) { r in
                guard case .success(let u) = r else { return }
                let scoped = u.startAccessingSecurityScopedResource()
                defer { if scoped { u.stopAccessingSecurityScopedResource() } }
                let c = InnerTube.parseCookiesTxt((try? String(contentsOf: u)) ?? "")
                if c["SAPISID"] != nil || c["__Secure-3PAPISID"] != nil { store.signIn(cookies: c); note = "Signed in from cookies.txt" }
                else { note = "No YouTube login found in that file" }
            }
            .alert(note ?? "", isPresented: Binding(get: { note != nil }, set: { if !$0 { note = nil } })) { Button("OK") {} }
            .confirmationDialog("Delete every imported track from this iPhone?", isPresented: $confirmWipe, titleVisibility: .visible) {
                Button("Delete all music", role: .destructive) {
                    MusicLibrary.shared.delete(MusicLibrary.shared.tracks)
                    musicBytes = MusicLibrary.shared.totalBytes
                }
            }
        }
    }
}

struct SponsorBlockSettings: View {
    var body: some View {
        @Bindable var s = AppSettings.shared
        Form {
            Section {
                ForEach(sbCategories, id: \.id) { c in
                    Picker(c.label, selection: Binding(get: { s.sb[c.id] ?? c.def }, set: { s.sb[c.id] = $0 })) {
                        Text("Auto skip").tag(SBMode.skip)
                        Text("Button").tag(SBMode.button)
                        Text("Off").tag(SBMode.off)
                    }
                }
            } footer: {
                Text("Segments come from the community SponsorBlock database. Lookups are k-anonymous: only a 4-character hash prefix of the video id is sent.")
            }
        }
        .navigationTitle("SponsorBlock")
    }
}

struct FollowsView: View {
    @State private var input = ""
    @State private var busy = false
    @State private var error: String?
    @State private var pickCSV = false
    private var store: TubeStore { .shared }

    var body: some View {
        List {
            Section {
                HStack {
                    TextField("@handle, channel URL or ID", text: $input)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onSubmit { add() }
                    if busy { ProgressView() } else { Button("Add", action: add).disabled(input.isEmpty) }
                }
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
                Button("Import Google Takeout subscriptions.csv") { pickCSV = true }
            }
            Section("\(store.follows.count) channels") {
                ForEach(store.follows) { c in
                    NavigationLink(c.name) { ChannelView(channel: c) }
                }
                .onDelete { idx in idx.map { store.follows[$0].id }.forEach(store.unfollow) }
            }
        }
        .navigationTitle("Followed channels")
        .fileImporter(isPresented: $pickCSV, allowedContentTypes: [.commaSeparatedText, .plainText, .data]) { r in
            guard case .success(let u) = r else { return }
            let scoped = u.startAccessingSecurityScopedResource()
            defer { if scoped { u.stopAccessingSecurityScopedResource() } }
            let n = store.importTakeout((try? String(contentsOf: u)) ?? "")
            error = n == 0 ? "No channels found. Expected Takeout's subscriptions.csv." : nil
            Task { await store.refreshFeed() }
        }
    }

    private func add() {
        let t = input
        busy = true; error = nil
        Task {
            do {
                store.follow(try await InnerTube.shared.resolveChannel(t))
                input = ""
                await store.refreshFeed()
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}

struct LogView: View {
    @State private var lines: [String] = Array(Log.all.reversed())
    var body: some View {
        List(lines, id: \.self) { Text($0).font(.caption2.monospaced()).textSelection(.enabled) }
            .listStyle(.plain)
            .navigationTitle("Debug log")
            .toolbar {
                ShareLink(item: Log.all.joined(separator: "\n"))
                Button("Clear") { Log.clear(); lines = [] }
            }
    }
}

/// In-app Google sign-in. Cookies are read from a throwaway web view and saved once YouTube's login cookie appears.
struct SignInSheet: View {
    var done: ([String: String]) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            SignInWeb(done: done)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("Sign in")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Cancel") { dismiss() } }
        }
    }
}

private struct SignInWeb: UIViewRepresentable {
    var done: ([String: String]) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    func makeUIView(context: Context) -> WKWebView {
        // The account's persistent web store (YTWebSession keeps it fresh later), emptied for a clean sign-in.
        let session = YTWebSession.shared
        let wv = WKWebView(frame: .zero, configuration: session.configuration())
        wv.customUserAgent = YTWebSession.mobileUA
        wv.navigationDelegate = context.coordinator
        let coord = context.coordinator
        coord.web = wv
        Task { @MainActor in
            await session.clear()
            session.dataStore.httpCookieStore.add(coord)
            wv.load(URLRequest(url: URL(string: "https://accounts.google.com/ServiceLogin?service=youtube&passive=true&continue=https%3A%2F%2Fwww.youtube.com%2Fsignin%3Faction_handle_signin%3Dtrue%26next%3D%252F")!))
        }
        return wv
    }
    func updateUIView(_ wv: WKWebView, context: Context) {}
    static func dismantleUIView(_ wv: WKWebView, coordinator: Coordinator) {
        YTWebSession.shared.dataStore.httpCookieStore.remove(coordinator)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKHTTPCookieStoreObserver {
        let done: ([String: String]) -> Void
        weak var web: WKWebView?
        var finished = false
        init(done: @escaping ([String: String]) -> Void) { self.done = done }

        func webView(_ wv: WKWebView, didFinish navigation: WKNavigation!) { check() }
        func cookiesDidChange(in cookieStore: WKHTTPCookieStore) { check() }

        /// Done once YouTube's login cookie exists (Google sets it on .youtube.com at the end of sign-in).
        private func check() {
            guard !finished else { return }
            Task { @MainActor in
                let out = await YTWebSession.shared.cookies()
                guard out["SAPISID"] != nil || out["__Secure-3PAPISID"] != nil, !self.finished else { return }
                self.finished = true
                Log.add("signed in (\(out.count) cookies)")
                self.done(out)
            }
        }
    }
}

/// Lists the channels (main + brand accounts) of the signed-in Google account.
struct ChannelPicker: View {
    @State private var items: [InnerTube.Identity] = []
    @State private var error: String?
    @State private var loading = true
    @Environment(\.dismiss) private var dismiss
    private var store: TubeStore { .shared }

    var body: some View {
        List {
            if loading || store.switching { ProgressView().frame(maxWidth: .infinity) }
            if let error { Text(error).foregroundStyle(.secondary) }
            ForEach(items) { i in
                Button {
                    Task {
                        let ok = await store.useChannel(i)
                        if ok { dismiss() } else { error = "YouTube didn't confirm the switch to \(i.name). Using it anyway; if the feeds don't change, sign out and in again." }
                    }
                } label: {
                    HStack(spacing: 12) {
                        AsyncImage(url: i.photo) { $0.resizable() } placeholder: { Color.gray.opacity(0.3) }
                            .frame(width: 36, height: 36).clipShape(Circle())
                        VStack(alignment: .leading) {
                            Text(i.name).foregroundStyle(.primary)
                            if !i.handle.isEmpty { Text(i.handle).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        if (store.pageId ?? "") == i.id { Image(systemName: "checkmark").foregroundStyle(.primary) }
                    }
                }
            }
        }
        .navigationTitle("Channel")
        .task {
            await YTWebSession.shared.refresh()
            do { items = try await InnerTube.shared.identities(); Log.add("channels: \(items.count)"); if items.isEmpty { error = "No channels found for this account." } }
            catch { self.error = error.localizedDescription }
            loading = false
        }
    }
}
