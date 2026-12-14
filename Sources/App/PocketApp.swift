import SwiftUI

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        URLCache.shared = URLCache(memoryCapacity: 50 << 20, diskCapacity: 300 << 20)
        _ = PlayerEngine.shared
        _ = Downloads.shared
        application.beginReceivingRemoteControlEvents()
        Log.add("launch")
        return true
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        Downloads.shared.backgroundCompletion = completionHandler
    }
}

@main
struct PocketApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    // Prompter Cam state lives for the whole app so scripts/prefs survive tab switches.
    @State private var scripts = ScriptStore()
    @State private var prompterSettings = PrompterSettings()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(scripts)
                .environment(prompterSettings)
                .onOpenURL { url in
                    // Audio files shared to Pocket ("Open in…" / Share sheet) go straight into the music library.
                    Task { await MusicLibrary.shared.importItems([url]) }
                }
        }
    }
}

enum AppTab: String, Hashable { case videos, music, more }

struct RootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: AppTab = AppTab(rawValue: UserDefaults.standard.string(forKey: "tab") ?? "") ?? .videos
    private var engine: PlayerEngine { .shared }
    private var settings: AppSettings { .shared }

    var body: some View {
        TabView(selection: $tab) {
            TubeView().withMiniPlayer()
                .tabItem { Label("Videos", systemImage: "play.rectangle.fill") }.tag(AppTab.videos)
            MusicView().withMiniPlayer()
                .tabItem { Label("Music", systemImage: "music.note") }.tag(AppTab.music)
            MoreView().withMiniPlayer()
                .tabItem { Label("More", systemImage: "square.grid.2x2") }.tag(AppTab.more)
        }
        .onChange(of: tab) { _, t in
            UserDefaults.standard.set(t.rawValue, forKey: "tab")
        }
        .sheet(isPresented: Binding(get: { engine.showWatch }, set: { engine.showWatch = $0 })) {
            WatchView().tint(settings.accent)
        }
        .sheet(isPresented: Binding(get: { engine.showNowPlaying }, set: { engine.showNowPlaying = $0 })) {
            NowPlayingView().tint(settings.accent)
        }
        .overlay(alignment: .top) {
            if let t = engine.toast { Toast(text: t) }
        }
        .animation(.easeOut(duration: 0.2), value: engine.toast)
        .tint(settings.accent)
        .preferredColorScheme(.dark)
        .task { engine.restore() }
        .task { await YTWebSession.shared.refreshIfStale() }
        .onChange(of: scenePhase) { _, p in
            if p == .active { Task { await YTWebSession.shared.refreshIfStale() } }
        }
    }
}

/// Fifth tab: the apps that don't fit in the tab bar, plus Settings.
struct MoreView: View {
    enum Item: String, Identifiable { case koine, earwise, remote, prompter, settings; var id: String { rawValue } }
    @AppStorage("moreOpen") private var reopen = ""
    @State private var cover: Item?
    @State private var settings = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    row("Koine", "Learn New Testament Greek", "character.book.closed") { open(.koine) }
                    row("Earwise", "Ear training: notes, intervals, chords, scales", "ear") { open(.earwise) }
                    row("Claude Remote", "Your Claude Code tmux sessions over Tailscale", "terminal") { open(.remote) }
                    row("Prompter Cam", "Teleprompter camera with voice follow", "video") { open(.prompter) }
                }
                Section {
                    row("Settings", "Videos, music, SponsorBlock, storage", "gearshape") { settings = true }
                }
            }
            .navigationTitle("More")
        }
        .fullScreenCover(item: $cover, onDismiss: { reopen = "" }) { item in
            switch item {
            case .koine: KoineRoot(close: { cover = nil })
            case .earwise: EarwiseRoot(close: { cover = nil })
            case .remote: RemoteRoot(close: { cover = nil })
            case .prompter: ScriptListView(close: { cover = nil })
            case .settings: EmptyView()
            }
        }
        .sheet(isPresented: $settings) { SettingsView() }
        .onAppear { if let i = Item(rawValue: reopen), cover == nil { cover = i } }
    }

    private func open(_ i: Item) { reopen = i.rawValue; cover = i }

    private func row(_ title: String, _ sub: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.title2).frame(width: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    Text(sub).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 4)
        }
    }
}
