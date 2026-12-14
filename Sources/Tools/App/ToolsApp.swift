import SwiftUI
import UniformTypeIdentifiers

@main
struct ToolsApp: App {
    // Prompter Cam state lives for the whole app so scripts/prefs survive tab switches.
    @State private var scripts = ScriptStore()
    @State private var prompterSettings = PrompterSettings()
    @State private var generation = 0

    var body: some Scene {
        WindowGroup {
            ToolsRoot(reload: reload)
                .id(generation)
                .environment(scripts)
                .environment(prompterSettings)
        }
    }

    /// After importing data, rebuild every tool so it reads the new state.
    private func reload() {
        scripts = ScriptStore()
        prompterSettings = PrompterSettings()
        generation += 1
    }
}

enum ToolTab: String, Hashable { case koine, earwise, remote, prompter }

struct ToolsRoot: View {
    var reload: () -> Void
    @AppStorage("toolsTab") private var tab: ToolTab = .koine
    @AppStorage("transferAsked") private var transferAsked = false
    @State private var offer = false

    var body: some View {
        TabView(selection: $tab) {
            KoineRoot()
                .tabItem { Label("Koine", systemImage: "character.book.closed") }.tag(ToolTab.koine)
            EarwiseRoot()
                .tabItem { Label("Earwise", systemImage: "ear") }.tag(ToolTab.earwise)
            RemoteRoot()
                .tabItem { Label("Remote", systemImage: "terminal") }.tag(ToolTab.remote)
            ScriptListView()
                .tabItem { Label("Prompter", systemImage: "video") }.tag(ToolTab.prompter)
        }
        .preferredColorScheme(.dark)
        .onAppear { if !transferAsked { offer = true } }
        .sheet(isPresented: $offer) { TransferSheet(done: { imported in
            transferAsked = true
            offer = false
            if imported { reload() }
        }) }
    }
}

/// First launch: bring over progress, scripts and hosts from Pocket.
struct TransferSheet: View {
    var done: (Bool) -> Void
    @State private var picking = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("Koine, Earwise, Claude Remote and Prompter Cam used to live in Pocket. To bring your progress, scripts and hosts over:")
                VStack(alignment: .leading, spacing: 8) {
                    Text("1. In Pocket, open Settings › Tools app › Prepare data.")
                    Text("2. Come back here and tap Import, then pick “\(ToolTransfer.fileName)” in On My iPhone › Pocket.")
                }
                .font(.callout).foregroundStyle(.secondary)
                if let error { Text(error).foregroundStyle(.red).font(.callout) }
                Spacer()
                Button { picking = true } label: { Text("Import").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black).controlSize(.large)
                Button { done(false) } label: { Text("Start fresh").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered).tint(.white).controlSize(.large)
            }
            .padding(20)
            .navigationTitle("Move data from Pocket")
            .navigationBarTitleDisplayMode(.inline)
            .fileImporter(isPresented: $picking, allowedContentTypes: [.propertyList, .data]) { r in
                guard case .success(let u) = r else { return }
                do { try ToolTransfer.importFile(u); done(true) }
                catch { self.error = "Couldn't read that file: \(error.localizedDescription)" }
            }
        }
        .interactiveDismissDisabled()
    }
}
