import SwiftUI

private let rAccent = Color(red: 0.85, green: 0.47, blue: 0.34)

struct RemoteRoot: View {
    var close: (() -> Void)? = nil
    @State private var store = RemoteHosts()
    @State private var lists: [String: Result<[RSession], Error>] = [:]
    @State private var showSettings = false
    @State private var newFor: RHost?
    @State private var open: OpenSession?
    @State private var killing: (RHost, String)?
    @Environment(\.scenePhase) private var phase

    struct OpenSession: Identifiable, Hashable { let host: RHost; let name: String; var id: String { host.url + "/" + name } }

    var body: some View {
        NavigationStack {
            List {
                if store.hosts.isEmpty {
                    Section {
                        Text("No computers yet. Tap the gear and enter your computer's Tailscale address (for example https://desktop.your-tailnet.ts.net). Other computers of yours running claude-remote are found automatically.")
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(store.hosts) { h in
                    Section {
                        switch lists[h.url] {
                        case nil: HStack { ProgressView(); Text("loading").foregroundStyle(.secondary) }
                        case .failure(let e): Text("unreachable · \(e.localizedDescription)").foregroundStyle(.secondary)
                        case .success(let ss) where ss.isEmpty: Text("no sessions").foregroundStyle(.secondary)
                        case .success(let ss):
                            ForEach(ss) { s in
                                Button { open = OpenSession(host: h, name: s.name) } label: { row(s) }
                                    .swipeActions {
                                        Button("Kill", role: .destructive) { killing = (h, s.name) }
                                    }
                            }
                        }
                    } header: {
                        HStack {
                            Circle().fill(dot(h)).frame(width: 8, height: 8)
                            Text(h.name)
                            Spacer()
                            Button("New") { newFor = h }.font(.caption.weight(.semibold))
                        }
                    }
                }
            }
            .refreshable { await refresh() }
            .navigationTitle("Claude Remote")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let close { ToolbarItem(placement: .topBarLeading) { Button("Close", action: close) } }
                ToolbarItem(placement: .topBarTrailing) { Button { showSettings = true } label: { Image(systemName: "gearshape") } }
            }
            .task { await store.discover(); await refresh() }
            .onChange(of: phase) { _, p in if p == .active && open == nil { Task { await store.discover(); await refresh() } } }
            .sheet(isPresented: $showSettings, onDismiss: { Task { await refresh() } }) { RemoteSettings(store: store) }
            .sheet(item: $newFor) { h in NewSessionSheet(host: h) { name in DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { open = OpenSession(host: h, name: name) } } }
            .fullScreenCover(item: $open, onDismiss: { Task { await refresh() } }) { o in TerminalScreen(host: o.host, session: o.name) }
            .confirmationDialog("Kill session \"\(killing?.1 ?? "")\"?", isPresented: Binding(get: { killing != nil }, set: { if !$0 { killing = nil } }),
                                titleVisibility: .visible) {
                Button("Kill", role: .destructive) {
                    guard case let (h, name)? = killing else { return }
                    Task {
                        let _: RemoteHosts.OK? = try? await RemoteHosts.call(h, "/api/sessions/" + (name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name), method: "DELETE")
                        await refresh()
                    }
                }
            }
        }
        .tint(rAccent)
    }

    private func dot(_ h: RHost) -> Color {
        switch lists[h.url] { case .success: .green; case .failure: .red; case nil: .yellow }
    }

    private func row(_ s: RSession) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(s.name).font(.body.monospaced()).foregroundStyle(.primary)
                Text("\(s.cmd) · \(s.cwd)").font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if s.attached > 0 { Text("open").font(.caption2).padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().stroke(.secondary)) }
            Text(ago(s.activity)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    private func ago(_ ms: Double) -> String {
        let s = Date().timeIntervalSince1970 - ms / 1000
        if s < 60 { return "now" }
        if s < 3600 { return "\(Int(s / 60))m" }
        if s < 86400 { return "\(Int(s / 3600))h" }
        return "\(Int(s / 86400))d"
    }

    private func refresh() async {
        await withTaskGroup(of: (String, Result<[RSession], Error>, String?).self) { g in
            for h in store.hosts {
                g.addTask {
                    do {
                        let r: RemoteHosts.Sessions = try await RemoteHosts.call(h, "/api/sessions")
                        return (h.url, .success(r.sessions), r.name)
                    } catch { return (h.url, .failure(error), nil) }
                }
            }
            for await (url, r, name) in g {
                lists[url] = r
                if let name, let i = store.hosts.firstIndex(where: { $0.url == url }), store.hosts[i].name != name { store.hosts[i].name = name }
            }
        }
    }
}

private struct RemoteSettings: View {
    let store: RemoteHosts
    @State private var input = ""
    @State private var err: String?
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Computers") {
                    if store.hosts.isEmpty { Text("none").foregroundStyle(.secondary) }
                    ForEach(store.hosts) { h in
                        VStack(alignment: .leading) { Text(h.name); Text(h.url).font(.caption).foregroundStyle(.secondary) }
                    }
                    .onDelete { store.hosts.remove(atOffsets: $0) }
                }
                Section {
                    TextField("https://computer.tailnet.ts.net", text: $input)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button(busy ? "Adding…" : "Add") { Task { await add() } }.disabled(busy || input.isEmpty)
                    if let err { Text(err).foregroundStyle(.red).font(.footnote) }
                } header: { Text("Add a computer") } footer: {
                    Text("Tailscale must be on. A pairing link (…/#t=TOKEN) also works for computers outside your tailnet.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func add() async {
        guard let p = RemoteHosts.parse(input) else { err = "Expected an address like https://host.tailnet.ts.net"; return }
        busy = true; err = nil
        defer { busy = false }
        do { try await store.add(url: p.url, token: p.token); input = ""; await store.discover() }
        catch { err = error.localizedDescription }
    }
}

private struct NewSessionSheet: View {
    let host: RHost
    let started: (String) -> Void
    @State private var name = "claude-" + String(UUID().uuidString.prefix(4)).lowercased()
    @AppStorage("cr.lastCwd") private var cwd = "~/Work"
    @State private var cmd = "claude"
    @State private var err: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                TextField("name", text: $name)
                TextField("folder", text: $cwd)
                TextField("command", text: $cmd)
                if let err { Text(err).foregroundStyle(.red) }
            }
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .font(.body.monospaced())
            .navigationTitle("New session · \(host.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Start") { Task { await start() } } }
            }
        }
    }

    private func start() async {
        guard name.range(of: #"^[\w.-]{1,64}$"#, options: .regularExpression) != nil else { err = "name: letters, digits, . _ - only"; return }
        do {
            let _: RemoteHosts.OK = try await RemoteHosts.call(host, "/api/sessions", method: "POST",
                                                                body: ["name": name, "cwd": cwd.isEmpty ? "~" : cwd, "cmd": cmd.isEmpty ? "claude" : cmd])
            dismiss()
            started(name)
        } catch { err = error.localizedDescription }
    }
}
