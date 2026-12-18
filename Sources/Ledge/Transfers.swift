import Foundation

struct Transfer: Equatable {
    var name: String
    /// Nil when only a half-written file is visible, so there is nothing to measure against.
    var fraction: Double?
}

/// File copies and downloads. Finder and most browsers publish an `NSProgress` for the file they are writing;
/// for those that don't, a growing partial file in Downloads still shows that something is happening.
final class TransferMonitor: ObservableObject {
    @Published private(set) var current: Transfer?
    var onFinish: (String) -> Void = { _ in }

    private var published: [ObjectIdentifier: Progress] = [:]
    private var subscribers: [Any] = []
    private var partials: [String: Date] = [:]
    private var timer: Timer?
    private let downloads: URL
    private static let partialExtensions: Set = ["crdownload", "download", "duckload", "part"]

    /// `folders` are where published progress is listened for; `downloads` is also checked for partial files.
    init(downloads: URL = URL(fileURLWithPath: NSHomeDirectory() + "/Downloads"), folders: [URL]? = nil) {
        self.downloads = downloads
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let folders = folders ?? [downloads, home.appendingPathComponent("Desktop"), home.appendingPathComponent("Documents"),
                                  home.appendingPathComponent("Movies"), URL(fileURLWithPath: "/Volumes")]
        for folder in folders {
            subscribers.append(Progress.addSubscriber(forFileURL: folder) { [weak self] progress in
                let id = ObjectIdentifier(progress)
                DispatchQueue.main.async { self?.published[id] = progress }
                return {
                    DispatchQueue.main.async { self?.finish(id) }
                }
            })
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.poll() }
        timer?.tolerance = 0.1
    }

    private func finish(_ id: ObjectIdentifier) {
        guard let progress = published.removeValue(forKey: id) else { return }
        // Unpublishing also happens on cancel, so only a full bar counts as done.
        if progress.isFinished || progress.fractionCompleted > 0.98 { onFinish(name(of: progress)) }
        poll()
    }

    private func name(of progress: Progress) -> String {
        // A progress published by another process doesn't always fill in `fileURL` on this side.
        let published = progress.fileURL ?? progress.userInfo[.fileURLKey] as? URL
        let file = published?.lastPathComponent ?? "File"
        let url = URL(fileURLWithPath: file)
        return Self.partialExtensions.contains(url.pathExtension) ? url.deletingPathExtension().lastPathComponent : file
    }

    private func poll() {
        let active = published.values.filter { !$0.isFinished && !$0.isCancelled }
        var next: Transfer?
        if let progress = active.min(by: { $0.fractionCompleted < $1.fractionCompleted }) {
            next = Transfer(name: name(of: progress),
                            fraction: progress.isIndeterminate ? nil : (progress.fractionCompleted * 100).rounded() / 100)
        }
        let partial = scanPartials()
        if next == nil, published.isEmpty, let partial { next = Transfer(name: partial, fraction: nil) }
        if next != current { current = next }
    }

    /// Returns the name of a partial download that is still growing.
    private func scanPartials() -> String? {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .creationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: downloads, includingPropertiesForKeys: keys,
                                                                  options: .skipsHiddenFiles)) ?? []
        var found: [String: Date] = [:]
        for file in files where Self.partialExtensions.contains(file.pathExtension) {
            found[file.path] = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                ?? .distantPast
        }
        // A partial that was being written and has gone, with a new file in its place, has finished.
        let gone = partials.filter { found[$0.key] == nil && Date().timeIntervalSince($0.value) < 10 }
        if !gone.isEmpty, published.isEmpty {
            let arrived = files.first {
                !Self.partialExtensions.contains($0.pathExtension) &&
                Date().timeIntervalSince((try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast) < 15
            }
            if let arrived { onFinish(arrived.lastPathComponent) }
        }
        partials = found
        guard let growing = found.first(where: { Date().timeIntervalSince($0.value) < 6 }) else { return nil }
        return URL(fileURLWithPath: growing.key).deletingPathExtension().lastPathComponent
    }
}
