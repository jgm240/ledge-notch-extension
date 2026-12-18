import AppKit

struct AssistantTimer: Equatable {
    let id: String
    let label: String
    let end: Date
}

/// Talks to the OpenVA app over its local bridge socket (see OpenVA's app/LedgeBridge.swift).
final class OpenVAClient: ObservableObject {
    enum Activity: Equatable { case idle, loading, listening, thinking, speaking }

    @Published private(set) var connected = false
    @Published private(set) var activity = Activity.idle
    @Published private(set) var question = ""
    @Published private(set) var answer = ""
    @Published private(set) var needsApproval = false
    @Published private(set) var timers: [AssistantTimer] = []

    static let socketPath = NSHomeDirectory() + "/Library/Application Support/OpenVA/bridge.sock"

    private var descriptor: Int32 = -1
    private var reader: DispatchSourceRead?
    private var buffer = Data()
    private var retry: Timer?

    var busy: Bool { activity == .listening || activity == .thinking || activity == .speaking }

    init() {
        connect()
        retry = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.connect() }
        retry?.tolerance = 1
    }

    func ask(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard connected, !text.isEmpty else { return }
        question = text
        answer = ""
        activity = .thinking
        send(["cmd": "type", "text": text])
    }
    func listen() { send(["cmd": "listen"]) }
    func stop() { send(["cmd": "stop"]); activity = .idle }
    func showWindow() { send(["cmd": "open"]) }

    func launch() {
        let workspace = NSWorkspace.shared
        let local = URL(fileURLWithPath: NSHomeDirectory() + "/OpenVA/OpenVA.app")
        let url = workspace.urlForApplication(withBundleIdentifier: "dev.openva.app") ?? local
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = ["--background"]
        configuration.activates = false
        workspace.openApplication(at: url, configuration: configuration)
    }

    private func connect() {
        guard !connected, FileManager.default.fileExists(atPath: Self.socketPath) else { return }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard Self.socketPath.utf8.count < capacity else { close(fd); return }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Self.socketPath.utf8) }
        let status = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard status == 0 else { close(fd); return }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))

        descriptor = fd
        connected = true
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in self?.receive() }
        source.setCancelHandler { close(fd) }
        reader = source
        source.resume()
    }

    private func disconnect() {
        reader?.cancel()
        reader = nil
        descriptor = -1
        buffer = Data()
        connected = false
        activity = .idle
        needsApproval = false
        timers = []
    }

    private func receive() {
        var chunk = [UInt8](repeating: 0, count: 4096)
        let count = read(descriptor, &chunk, chunk.count)
        guard count > 0 else { return disconnect() }
        buffer.append(contentsOf: chunk[0..<count])
        while let newline = buffer.firstIndex(of: 10) {
            let line = buffer.subdata(in: buffer.startIndex..<newline)
            buffer.removeSubrange(buffer.startIndex...newline)
            if let event = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { handle(event) }
        }
    }

    private func handle(_ event: [String: Any]) {
        let text = event["text"] as? String ?? ""
        switch event["state"] as? String {
        case "loading": activity = .loading
        case "idle": activity = .idle
        case "listening", "followup": activity = .listening
        case "thinking":
            activity = .thinking
            if let heard = event["heard"] as? String { question = heard; answer = "" }
        case "delta": answer += text
        case "speaking": activity = .speaking; answer = text
        case "reply":
            activity = .idle
            answer = text
            if let query = event["query"] as? String { question = query }
        case "action": answer = text
        case "approval": needsApproval = true
        case "approvalDone": needsApproval = false
        case "refused": activity = .idle; answer = text
        case "timers":
            timers = (event["list"] as? [[String: Any]] ?? []).compactMap {
                guard let id = $0["id"] as? String, let end = $0["end"] as? Double else { return nil }
                return AssistantTimer(id: id, label: $0["label"] as? String ?? "", end: Date(timeIntervalSince1970: end))
            }.sorted { $0.end < $1.end }
        default: break
        }
    }

    private func send(_ command: [String: String]) {
        guard connected, var data = try? JSONSerialization.data(withJSONObject: command) else { return }
        data.append(10)
        let written = data.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
        if written != data.count { disconnect() }
    }
}
