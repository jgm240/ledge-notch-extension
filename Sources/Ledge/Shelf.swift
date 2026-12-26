import SwiftUI
import UniformTypeIdentifiers

/// A temporary holding place for files. It stores references only; files never move.
final class ShelfStore: ObservableObject {
    @Published private(set) var files: [URL] = []
    private let key = "shelfFiles"

    init() {
        files = (UserDefaults.standard.stringArray(forKey: key) ?? [])
            .map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    func add(providers: [NSItemProvider]) -> Bool {
        let usable = providers.filter { $0.canLoadObject(ofClass: URL.self) }
        for provider in usable {
            _ = provider.loadObject(ofClass: URL.self) { [weak self] url, _ in
                guard let url, url.isFileURL else { return }
                DispatchQueue.main.async { self?.add(url.standardizedFileURL) }
            }
        }
        return !usable.isEmpty
    }

    func add(_ url: URL) {
        guard !files.contains(url) else { return }
        files.append(url)
        save()
    }

    func remove(_ url: URL) {
        files.removeAll { $0 == url }
        save()
    }

    func clear() {
        files = []
        save()
    }

    func airDrop() {
        NSSharingService(named: .sendViaAirDrop)?.perform(withItems: files)
    }

    private func save() {
        UserDefaults.standard.set(files.map(\.path), forKey: key)
    }
}

struct ShelfView: View {
    @ObservedObject var shelf: ShelfStore
    let cloud: CloudStore
    let isDropTargeted: Bool
    @State private var hovered: URL?
    @Environment(\.cornerScale) private var cornerScale

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Rounded(radius: 20, scale: cornerScale)
                    .fill(isDropTargeted ? Theme.cyan.opacity(0.16) : Theme.card)
                Rounded(radius: 20, scale: cornerScale)
                    .strokeBorder(isDropTargeted ? Theme.cyan : .white.opacity(0.18),
                                  style: StrokeStyle(lineWidth: 1.5, dash: shelf.files.isEmpty || isDropTargeted ? [7, 5] : []))
                if shelf.files.isEmpty {
                    VStack(spacing: 7) {
                        Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 24))
                            .foregroundStyle(LinearGradient(colors: [Theme.cyan, Theme.violet], startPoint: .top, endPoint: .bottom))
                        Text("Drop files here").font(Theme.font(13, .semibold))
                        Text("They wait until you drag them out again").font(Theme.font(11)).foregroundStyle(Theme.secondary)
                    }
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(shelf.files, id: \.self) { url in item(url) }
                        }
                        .padding(.horizontal, 12)
                    }
                }
            }
            .scaleEffect(isDropTargeted ? 1.015 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isDropTargeted)
            VStack(spacing: 8) {
                action("AirDrop", "dot.radiowaves.left.and.right", Theme.cyan, shelf.airDrop)
                if cloud.isConfigured { action("Cloud", "cloud.fill", Theme.violet) { cloud.send(shelf.files) } }
                action("Clear", "trash.fill", Theme.pink, shelf.clear)
            }
            .disabled(shelf.files.isEmpty)
            .opacity(shelf.files.isEmpty ? 0.4 : 1)
        }
    }

    private func item(_ url: URL) -> some View {
        VStack(spacing: 5) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 52, height: 52)
            Text(url.lastPathComponent).font(Theme.font(10, .medium)).lineLimit(2)
                .multilineTextAlignment(.center).truncationMode(.middle)
        }
        .padding(.top, 8)
        .frame(width: 80, height: 100, alignment: .top)
        .background(Rounded(radius: 14, scale: cornerScale)
            .fill(.white.opacity(hovered == url ? 0.12 : 0)))
        .overlay(alignment: .topTrailing) {
            if hovered == url {
                Button { shelf.remove(url) } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 14))
                        .symbolRenderingMode(.palette).foregroundStyle(.black, .white)
                }
                .buttonStyle(.plain)
                .padding(3)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? url : (hovered == url ? nil : hovered) }
        .onDrag { NSItemProvider(object: url as NSURL) }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
        .help(url.path)
        .contextMenu {
            Button("Open") { NSWorkspace.shared.open(url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("Remove from Shelf") { shelf.remove(url) }
        }
    }

    private func action(_ title: String, _ symbol: String, _ tint: Color, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(tint)
                Text(title).font(Theme.font(10, .semibold))
            }
            .frame(width: 66)
            .frame(maxHeight: .infinity)
            .background(Rounded(radius: 16, scale: cornerScale).fill(Theme.card))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
