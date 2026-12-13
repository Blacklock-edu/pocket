import SwiftUI
import UniformTypeIdentifiers

struct ScriptListView: View {
    var close: (() -> Void)? = nil
    @Environment(ScriptStore.self) private var store
    @State private var editing: Script?
    @State private var recording: Script?
    @State private var importing = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.scripts) { s in
                    Button { recording = s } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(s.title.isEmpty ? "Untitled" : s.title)
                                .font(.headline)
                                .foregroundStyle(.primary)
                            Text(store.preview(s.id))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                            Text(s.updated, style: .date)
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 4)
                    }
                    .swipeActions {
                        Button(role: .destructive) { store.delete(s.id) } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        Button { editing = s } label: {
                            Label("Edit", systemImage: "pencil")
                        }
                        .tint(.blue)
                    }
                    .contextMenu {
                        Button { recording = s } label: { Label("Record", systemImage: "record.circle") }
                        Button { editing = s } label: { Label("Edit", systemImage: "pencil") }
                        Button(role: .destructive) { store.delete(s.id) } label: { Label("Delete", systemImage: "trash") }
                    }
                }
            }
            .overlay {
                if store.scripts.isEmpty {
                    ContentUnavailableView("No scripts", systemImage: "text.alignleft",
                                           description: Text("Tap + to write one, or import a text file."))
                }
            }
            .navigationTitle("Scripts")
            .toolbar {
                if let close { ToolbarItem(placement: .topBarLeading) { Button("Close", action: close) } }
                ToolbarItem(placement: .topBarLeading) {
                    Button { importing = true } label: { Image(systemName: "square.and.arrow.down") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { editing = store.create(title: "") } label: { Image(systemName: "plus") }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .text],
                          allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result else { return }
                for url in urls {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    if let t = try? String(contentsOf: url, encoding: .utf8) {
                        store.create(title: url.deletingPathExtension().lastPathComponent, text: t)
                    }
                }
            }
            .sheet(item: $editing) { s in EditorView(script: s) }
            .fullScreenCover(item: $recording) { s in RecordView(script: s) }
        }
    }
}

struct EditorView: View {
    let script: Script
    @Environment(ScriptStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var text = ""
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TextField("Title", text: $title)
                    .font(.title3.bold())
                    .padding()
                Divider()
                TextEditor(text: $text)
                    .font(.body)
                    .padding(.horizontal, 12)
            }
            .navigationTitle("Edit script")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { save(); dismiss() }
                }
            }
            .onAppear {
                guard !loaded else { return }
                title = script.title
                text = store.text(script.id)
                loaded = true
            }
            .onDisappear(perform: save)
        }
    }

    private func save() {
        guard loaded else { return }
        store.save(script.id, title: title, text: text)
    }
}
