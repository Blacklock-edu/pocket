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

    var body: some Scene {
        WindowGroup {
            RootView()
                .onOpenURL { url in
                    // Audio files shared to Pocket ("Open in…" / Share sheet) go straight into the music library.
                    Task { await MusicLibrary.shared.importItems([url]) }
                }
        }
    }
}

enum AppTab: Hashable { case videos, music, ear, settings }

struct RootView: View {
    @State private var tab: AppTab = {
        switch UserDefaults.standard.string(forKey: "tab") {
        case "music": return .music
        case "ear": return .ear
        case "settings": return .settings
        default: return .videos
        }
    }()
    private var engine: PlayerEngine { .shared }
    private var settings: AppSettings { .shared }

    var body: some View {
        TabView(selection: $tab) {
            TubeView().withMiniPlayer()
                .tabItem { Label("Videos", systemImage: "play.rectangle.fill") }.tag(AppTab.videos)
            MusicView().withMiniPlayer()
                .tabItem { Label("Music", systemImage: "music.note") }.tag(AppTab.music)
            EarView()
                .tabItem { Label("Ear", systemImage: "ear") }.tag(AppTab.ear)
            SettingsView().withMiniPlayer()
                .tabItem { Label("Settings", systemImage: "gearshape") }.tag(AppTab.settings)
        }
        .onChange(of: tab) { _, t in
            UserDefaults.standard.set(String(describing: t), forKey: "tab")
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
    }
}
