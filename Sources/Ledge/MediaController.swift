import SwiftUI

struct Track: Equatable {
    var bundleID: String
    var title: String
    var artist: String
    var isPlaying: Bool
    var position: Double
    /// Zero when the player reports none, as for live streams.
    var duration: Double
    var fetchedAt = Date()

    func elapsed(at date: Date) -> Double {
        let extra = isPlaying ? date.timeIntervalSince(fetchedAt) : 0
        return min(max(position + extra, 0), duration > 0 ? duration : .greatestFiniteMagnitude)
    }

    var appURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }
    var appName: String {
        appURL.map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? ""
    }
}

/// The system Now Playing feed, so anything that shows up in the system media controls shows up here.
/// The reading is done by a small helper process: see Helper/nowplaying.m.
final class MediaController: ObservableObject {
    @Published private(set) var track: Track?
    @Published private(set) var artwork: NSImage? {
        didSet { accent = artwork.flatMap(Theme.accent(of:)).map { Color(nsColor: $0) } ?? Theme.pink }
    }
    /// Colour drawn from the cover, used to tint the panel.
    @Published private(set) var accent = Theme.pink
    @Published private(set) var unavailable = false

    private var helper: Process?
    private var input: FileHandle?
    private var buffer = Data()
    private var quickExits = 0
    private var artworkTitle = ""

    init() {
        signal(SIGPIPE, SIG_IGN)        // writing to a helper that just died must not kill the app
        start()
    }

    func playPause() {
        send("toggle")
        track?.position = track?.elapsed(at: .now) ?? 0
        track?.fetchedAt = .now
        track?.isPlaying.toggle()
    }
    func next() { send("next") }
    func previous() { send("previous") }
    func seek(to seconds: Double) {
        send("seek \(max(0, seconds))")
        track?.position = seconds
        track?.fetchedAt = .now
    }

    func openPlayer() {
        if let url = track?.appURL { NSWorkspace.shared.openApplication(at: url, configuration: .init()) }
    }

    private func send(_ command: String) {
        try? input?.write(contentsOf: Data((command + "\n").utf8))
    }

    private func start() {
        guard let script = Bundle.main.url(forResource: "nowplaying", withExtension: "pl"),
              let library = Bundle.main.url(forResource: "nowplaying", withExtension: "dylib")
        else { unavailable = true; return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = [script.path, library.path]
        let out = Pipe(), inp = Pipe()
        process.standardOutput = out
        process.standardInput = inp

        let started = Date()
        buffer = Data()
        out.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            DispatchQueue.main.async { self?.receive(data) }
        }
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.quickExits = Date().timeIntervalSince(started) < 10 ? self.quickExits + 1 : 0
                self.track = nil
                self.artwork = nil
                if self.quickExits >= 3 { self.unavailable = true; return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.start() }
            }
        }
        do {
            try process.run()
            helper = process
            input = inp.fileHandleForWriting
        } catch { unavailable = true }
    }

    private struct Message: Decodable {
        var title: String?
        var artist: String?
        var app: String?
        var playing: Bool?
        var elapsed: Double?
        var duration: Double?
        var artwork: String?
    }

    private func receive(_ data: Data) {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 10) {
            let line = buffer.subdata(in: buffer.startIndex..<newline)
            buffer.removeSubrange(buffer.startIndex...newline)
            if let message = try? JSONDecoder().decode(Message.self, from: line) { apply(message) }
        }
    }

    private func apply(_ message: Message) {
        guard let title = message.title else {
            if track != nil { track = nil }
            if artwork != nil { artwork = nil }
            artworkTitle = ""
            return
        }
        let new = Track(bundleID: message.app ?? "", title: title, artist: message.artist ?? "",
                        isPlaying: message.playing ?? false, position: message.elapsed ?? 0,
                        duration: message.duration ?? 0)
        // The helper reports every second; only redraw for a real change or if the clock has drifted.
        if let old = track, old.title == new.title, old.artist == new.artist, old.bundleID == new.bundleID,
           old.isPlaying == new.isPlaying, old.duration == new.duration,
           abs(old.elapsed(at: new.fetchedAt) - new.position) < 1.5 {
        } else {
            track = new
        }
        if let encoded = message.artwork, let data = Data(base64Encoded: encoded) {
            artwork = NSImage(data: data)
            artworkTitle = title
        } else if title != artworkTitle, artwork != nil {
            artwork = nil       // a new item whose cover hasn't arrived
        }
    }
}
