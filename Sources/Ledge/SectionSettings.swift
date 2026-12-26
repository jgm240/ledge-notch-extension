import SwiftUI
import UniformTypeIdentifiers

/// A symbol name with a live preview and a grid of common choices.
struct SymbolField: View {
    let label: String
    @Binding var name: String
    let fallback: String
    @State private var picking = false

    var body: some View {
        HStack {
            TextField(label, text: $name, prompt: Text(fallback))
            Button { picking.toggle() } label: {
                Image(systemName: Symbols.valid(name) ? name : fallback).frame(width: 20)
            }
            .help("Choose a symbol")
            .popover(isPresented: $picking) {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(30)), count: 8), spacing: 6) {
                        ForEach(Symbols.common, id: \.self) { symbol in
                            Button { name = symbol; picking = false } label: {
                                Image(systemName: symbol).font(.system(size: 14)).frame(width: 28, height: 28)
                            }
                            .buttonStyle(.borderless)
                            .help(symbol)
                        }
                    }
                    .padding(10)
                }
                .frame(width: 310, height: 250)
            }
        }
        if !name.isEmpty && !Symbols.valid(name) {
            Text(Symbols.isReserved(name) ? "That symbol is reserved for Apple's own products."
                                          : "No symbol with that name, so the default is shown.")
                .font(.caption).foregroundStyle(.orange)
        }
    }
}

struct SectionSettings: View {
    @ObservedObject var store: SectionStore
    @State private var expanded: Set<UUID> = []
    @State private var shortcuts: [String] = []

    var body: some View {
        Form {
            ForEach($store.sections) { $section in
                Section {
                    DisclosureGroup(isExpanded: Binding(
                        get: { expanded.contains(section.id) },
                        set: { if $0 { expanded.insert(section.id) } else { expanded.remove(section.id) } })) {
                        TextField("Name", text: $section.name)
                        SymbolField(label: "SF Symbol", name: $section.symbol, fallback: "square.dashed")
                        ForEach($section.widgets) { $widget in editor($widget, in: $section) }
                        Menu("Add widget") {
                            ForEach(WidgetKind.allCases, id: \.self) { kind in
                                Button(kind.title) { section.widgets.append(Widget(kind: kind)) }
                                    .disabled(!section.hasRoom(for: kind))
                            }
                        }
                        HStack {
                            Button("Move up") { move(section.id, by: -1) }.disabled(store.sections.first?.id == section.id)
                            Button("Move down") { move(section.id, by: 1) }.disabled(store.sections.last?.id == section.id)
                            Spacer()
                            Button("Delete section", role: .destructive) { store.sections.removeAll { $0.id == section.id } }
                                .disabled(store.sections.count == 1)
                        }
                    } label: {
                        Label(section.name.isEmpty ? "Untitled" : section.name, systemImage: section.icon)
                    }
                }
            }
            Section {
                Button("Add section") {
                    let section = PanelSection(name: "New section", symbol: "star.fill", widgets: [])
                    store.sections.append(section)
                    expanded.insert(section.id)
                }
                Button("Restore the default sections", role: .destructive) { store.sections = PanelSection.defaults }
            } footer: {
                Text("A widget is greyed out when the section has no room for it. Custom widgets never appear on the lock screen.")
            }
        }
        .formStyle(.grouped)
        .onAppear {
            // Development aid for snapshots.
            if CommandLine.arguments.contains("--expand-first"), let first = store.sections.first { expanded.insert(first.id) }
            DispatchQueue.global().async {
                let names = Shortcuts.list()
                DispatchQueue.main.async { shortcuts = names }
            }
        }
    }

    private func move(_ id: UUID, by offset: Int) {
        guard let i = store.sections.firstIndex(where: { $0.id == id }),
              store.sections.indices.contains(i + offset) else { return }
        store.sections.swapAt(i, i + offset)
    }

    @ViewBuilder
    private func editor(_ widget: Binding<Widget>, in section: Binding<PanelSection>) -> some View {
        let w = widget.wrappedValue
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(w.kind.title, systemImage: w.icon).font(.headline)
                Spacer()
                Button { shift(w.id, in: section, by: -1) } label: { Image(systemName: "arrow.left") }
                    .disabled(section.wrappedValue.widgets.first?.id == w.id)
                Button { section.wrappedValue.widgets.removeAll { $0.id == w.id } } label: { Image(systemName: "trash") }
            }
            if w.kind.isCustom {
                if w.kind != .apps { TextField("Title", text: widget.title) }
                if w.kind != .apps && w.kind != .clock {
                    SymbolField(label: "SF Symbol", name: widget.symbol, fallback: w.kind.symbol)
                }
                switch w.kind {
                case .shortcut, .value:
                    Picker("Shortcut", selection: widget.text) {
                        Text("Choose…").tag("")
                        ForEach(shortcuts, id: \.self) { Text($0).tag($0) }
                        if !w.text.isEmpty && !shortcuts.contains(w.text) { Text(w.text).tag(w.text) }
                    }
                    if w.kind == .value {
                        Stepper("Refresh every \(w.minutes) min", value: widget.minutes, in: 1...240)
                    }
                case .link:
                    HStack {
                        TextField("Address or path", text: widget.text, prompt: Text("example.com or ~/Projects"))
                        Button("Choose…") { choose(folders: true) { widget.wrappedValue.text = $0[0] } }
                    }
                case .note:
                    TextField("Text", text: widget.text, axis: .vertical).lineLimit(2...6)
                case .apps:
                    ForEach(w.apps, id: \.self) { path in
                        HStack {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 18, height: 18)
                            Text(FileManager.default.displayName(atPath: path))
                            Spacer()
                            Button { widget.wrappedValue.apps.removeAll { $0 == path } } label: { Image(systemName: "minus.circle") }
                        }
                    }
                    Button("Add apps…") {
                        choose(folders: false) { paths in
                            let new = paths.filter { !widget.wrappedValue.apps.contains($0) }
                            widget.wrappedValue.apps = Array((widget.wrappedValue.apps + new).prefix(8))
                        }
                    }
                    .disabled(w.apps.count >= 8)
                default: EmptyView()
                }
            }
        }
    }

    private func shift(_ id: UUID, in section: Binding<PanelSection>, by offset: Int) {
        var widgets = section.wrappedValue.widgets
        guard let i = widgets.firstIndex(where: { $0.id == id }), widgets.indices.contains(i + offset) else { return }
        widgets.swapAt(i, i + offset)
        section.wrappedValue.widgets = widgets
    }

    private func choose(folders: Bool, done: @escaping ([String]) -> Void) {
        let panel = NSOpenPanel()
        if folders {
            panel.canChooseDirectories = true
        } else {
            panel.allowedContentTypes = [.application]
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
            panel.allowsMultipleSelection = true
        }
        if panel.runModal() == .OK, !panel.urls.isEmpty { done(panel.urls.map(\.path)) }
    }
}

struct NextcloudSettings: View {
    @AppStorage(CloudKey.mode) private var mode = "server"
    @AppStorage(CloudKey.server) private var server = ""
    @AppStorage(CloudKey.user) private var user = ""
    @AppStorage(CloudKey.folder) private var folder = "Ledge"
    @AppStorage(CloudKey.localFolder) private var localFolder = ""
    @State private var password = ""
    @State private var result = ""
    @State private var testing = false

    var body: some View {
        Form {
            Picker("Send dropped files", selection: $mode) {
                Text("To my server").tag("server")
                Text("Into a synced folder").tag("folder")
            }
            .pickerStyle(.segmented)
            if mode == "server" {
                Section {
                    TextField("Server", text: $server, prompt: Text("cloud.example.com"))
                    TextField("User name", text: $user)
                    SecureField("App password", text: $password)
                        .onChange(of: password) { old, value in
                            let saved = CloudPassword.read()
                            if value != saved && (!value.isEmpty || old == saved) { CloudPassword.save(value) }
                        }
                    TextField("Files land in", text: $folder, prompt: Text("top folder"))
                    HStack {
                        Button(testing ? "Testing…" : "Test connection", action: test).disabled(testing)
                        Text(result).font(.caption).foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("Create an app password in Nextcloud under Settings → Security. It is kept in your Keychain. "
                         + "The folder is created if it doesn't exist, and existing files are never overwritten.")
                }
            } else {
                Section {
                    HStack {
                        Text(localFolder.isEmpty ? "No folder chosen" : (localFolder as NSString).abbreviatingWithTildeInPath)
                        Spacer()
                        Button("Choose…", action: chooseFolder)
                    }
                } footer: {
                    Text("Files are copied there. Pick a folder inside your Nextcloud sync folder and the desktop client uploads them.")
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { password = CloudPassword.read() }
        .onChange(of: server) { _, _ in password = CloudPassword.read() }
        .onChange(of: user) { _, _ in password = CloudPassword.read() }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { localFolder = url.path }
    }

    private func test() {
        guard let account = CloudStore.account() else {
            result = "Fill in server, user name and app password."
            return
        }
        testing = true
        result = ""
        Task {
            do {
                try await NextcloudClient(account: account).prepare()
                result = "Connected. Files will land there."
            } catch { result = error.localizedDescription }
            testing = false
        }
    }
}
