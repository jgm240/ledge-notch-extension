import Combine
import SwiftUI

/// Runs your macOS Shortcuts. Widgets run Shortcuts rather than shell commands, so that nothing which can
/// write Ledge's settings can make it execute code of its own.
enum Shortcuts {
    static func run(_ name: String, output: Bool = false, completion: @escaping (Bool, String) -> Void = { _, _ in }) {
        DispatchQueue.global(qos: .userInitiated).async {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("ledge-\(UUID().uuidString).txt")
            defer { try? FileManager.default.removeItem(at: file) }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = ["run", name] + (output ? ["--output-path", file.path, "--output-type", "public.plain-text"] : [])
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            var ok = false
            if (try? process.run()) != nil {
                process.waitUntilExit()
                ok = process.terminationStatus == 0
            }
            let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            DispatchQueue.main.async { completion(ok, String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))) }
        }
    }

    static func list() -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        process.arguments = ["list"]
        let out = Pipe()
        process.standardOutput = out
        guard (try? process.run()) != nil else { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init).sorted()
    }
}

/// The rounded card every custom widget sits on.
private struct Tile<Content: View>: View {
    var highlighted = false
    @ViewBuilder var content: Content
    @Environment(\.cornerScale) private var cornerScale

    var body: some View {
        content
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Rounded(radius: 18, scale: cornerScale).fill(.white.opacity(highlighted ? 0.15 : 0.07)))
            .overlay(Rounded(radius: 18, scale: cornerScale).strokeBorder(Theme.stroke))
            .contentShape(Rectangle())
    }
}

private struct ButtonTile: View {
    let symbol: String
    let title: String
    var tint = Theme.cyan
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Tile(highlighted: hovering) {
                VStack(spacing: 7) {
                    Image(systemName: symbol).font(.system(size: 24, weight: .semibold)).foregroundStyle(tint)
                        .frame(height: 30)
                    Text(title).font(Theme.font(11, .semibold)).lineLimit(2).multilineTextAlignment(.center)
                }
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

struct ShortcutWidget: View {
    let widget: Widget
    @State private var state = 0       // 0 idle, 1 running, 2 done, 3 failed

    var body: some View {
        ButtonTile(symbol: state == 2 ? "checkmark" : state == 3 ? "exclamationmark.triangle.fill"
                        : state == 1 ? "ellipsis" : widget.icon,
                   title: widget.title.isEmpty ? (widget.text.isEmpty ? "Pick a Shortcut" : widget.text) : widget.title,
                   tint: state == 3 ? .orange : state == 2 ? .green : Theme.pink) {
            guard !widget.text.isEmpty, state != 1 else { return }
            state = 1
            Shortcuts.run(widget.text) { ok, _ in
                state = ok ? 2 : 3
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { state = 0 }
            }
        }
    }
}

/// Shows the text a Shortcut returns, fetched again every few minutes while visible.
struct ValueWidget: View {
    let widget: Widget
    private static var cache: [UUID: (text: String, name: String, at: Date)] = [:]
    @State private var value = ""
    private let tick = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        Tile {
            VStack(alignment: .leading, spacing: 4) {
                Label(widget.title.isEmpty ? widget.text : widget.title, systemImage: widget.icon)
                    .font(Theme.font(10, .bold)).foregroundStyle(Theme.cyan).lineLimit(1)
                Text(value.isEmpty ? "–" : value).font(Theme.font(value.count > 12 ? 13 : 22, .bold))
                    .minimumScaleFactor(0.5).lineLimit(5)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear(perform: refresh)
        .onReceive(tick) { _ in refresh() }
        .onTapGesture { Self.cache[widget.id] = nil; refresh() }
        .help("Click to refresh")
    }

    private func refresh() {
        guard !widget.text.isEmpty else { value = "Pick a Shortcut"; return }
        if let hit = Self.cache[widget.id], hit.name == widget.text {
            value = hit.text
            if Date().timeIntervalSince(hit.at) < Double(max(widget.minutes, 1) * 60) { return }
        }
        Self.cache[widget.id] = (value, widget.text, Date())      // one fetch at a time
        Shortcuts.run(widget.text, output: true) { ok, text in
            value = ok ? text : "Failed"
            Self.cache[widget.id] = (value, widget.text, Date())
        }
    }
}

struct LinkWidget: View {
    let widget: Widget

    var body: some View {
        ButtonTile(symbol: widget.icon, title: widget.title.isEmpty ? fallback : widget.title) {
            guard let url = Self.url(widget.text) else { return }
            NSWorkspace.shared.open(url)
        }
    }

    private var fallback: String {
        guard let url = Self.url(widget.text) else { return "Set a link" }
        return url.isFileURL ? url.lastPathComponent : url.host ?? widget.text
    }

    static func url(_ text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return nil }
        if t.hasPrefix("/") || t.hasPrefix("~") { return URL(fileURLWithPath: (t as NSString).expandingTildeInPath) }
        return URL(string: t.contains(":") ? t : "https://" + t)
    }
}

/// Launch buttons for apps you pick: one app gets a big button, several form a grid.
struct AppsWidget: View {
    let widget: Widget

    var body: some View {
        Tile {
            if widget.apps.isEmpty {
                Text("Pick apps in Settings → Sections").font(Theme.font(11)).foregroundStyle(Theme.secondary)
                    .multilineTextAlignment(.center)
            } else if widget.apps.count == 1 {
                button(widget.apps[0], size: 54, named: true)
            } else {
                let columns = widget.apps.count <= 4 ? 2 : widget.apps.count <= 6 ? 3 : 4
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns), spacing: 8) {
                    ForEach(widget.apps.prefix(8), id: \.self) { path in
                        button(path, size: columns == 2 ? 40 : columns == 3 ? 36 : 30, named: false)
                    }
                }
            }
        }
    }

    private func button(_ path: String, size: CGFloat, named: Bool) -> some View {
        let name = FileManager.default.displayName(atPath: path).replacingOccurrences(of: ".app", with: "")
        return Button {
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: .init())
        } label: {
            VStack(spacing: 5) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: size, height: size)
                if named { Text(name).font(Theme.font(11, .semibold)).lineLimit(1) }
            }
        }
        .buttonStyle(LaunchStyle())
        .help(name)
    }

    private struct LaunchStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.scaleEffect(configuration.isPressed ? 0.88 : 1)
                .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
        }
    }
}

struct NoteWidget: View {
    let widget: Widget

    var body: some View {
        Tile {
            VStack(alignment: .leading, spacing: 5) {
                Label(widget.title.isEmpty ? "Note" : widget.title, systemImage: widget.icon)
                    .font(Theme.font(10, .bold)).foregroundStyle(.orange).lineLimit(1)
                ScrollView(showsIndicators: false) {
                    Text(widget.text).font(Theme.font(12)).frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
            }
        }
    }
}

struct ClockWidget: View {
    let widget: Widget

    var body: some View {
        Tile {
            TimelineView(.everyMinute) { context in
                VStack(spacing: 2) {
                    Text(context.date.formatted(date: .omitted, time: .shortened))
                        .font(Theme.font(28, .bold).monospacedDigit()).minimumScaleFactor(0.5).lineLimit(1)
                    Text(widget.title.isEmpty ? context.date.formatted(.dateTime.weekday(.wide).day().month()) : widget.title)
                        .font(Theme.font(10, .medium)).foregroundStyle(Theme.secondary).lineLimit(2)
                        .multilineTextAlignment(.center)
                }
            }
        }
    }
}

/// A section's widgets side by side. Widgets with a fixed width keep it while another one can stretch.
struct SectionView: View {
    let section: PanelSection
    @ObservedObject var model: NotchModel

    var body: some View {
        if section.widgets.isEmpty {
            Text("This section is empty. Add widgets in Settings → Sections.")
                .font(Theme.font(12)).foregroundStyle(Theme.secondary)
        } else {
            let stretches = section.widgets.contains { $0.kind.fixedWidth == nil }
            HStack(spacing: PanelSection.spacing) {
                ForEach(section.widgets) { widget in
                    view(for: widget)
                        .frame(width: stretches ? widget.kind.fixedWidth : nil)
                        .frame(maxWidth: .infinity)
                        .fixedSize(horizontal: stretches && widget.kind.fixedWidth != nil, vertical: false)
                        .frame(maxHeight: .infinity)
                }
            }
        }
    }

    @ViewBuilder
    private func view(for widget: Widget) -> some View {
        switch widget.kind {
        case .nowPlaying: MediaView(media: model.media).frame(maxWidth: .infinity, alignment: .leading)
        case .calendar: CalendarView(service: model.calendar)
        case .assistant:
            AssistantView(assistant: model.assistant,
                          isTyping: Binding(get: { model.isTyping }, set: { model.isTyping = $0 }))
        case .watch: WatchView(watch: model.watch)
        case .focus: FocusView(focus: model.focus)
        case .shelf: ShelfView(shelf: model.shelf, cloud: model.cloud, isDropTargeted: model.isDropTargeted)
        case .mirror: MirrorView()
        case .nextcloud: NextcloudView(cloud: model.cloud, openSettings: model.openSettings)
        case .apps: AppsWidget(widget: widget)
        case .shortcut: ShortcutWidget(widget: widget)
        case .value: ValueWidget(widget: widget)
        case .link: LinkWidget(widget: widget)
        case .note: NoteWidget(widget: widget)
        case .clock: ClockWidget(widget: widget)
        }
    }
}
