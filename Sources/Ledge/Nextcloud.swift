import SwiftUI
import Security
import UniformTypeIdentifiers

enum CloudKey {
    static let mode = "cloudMode"           // "server" or "folder"
    static let server = "cloudServer"
    static let user = "cloudUser"
    static let folder = "cloudFolder"       // folder on the server
    static let localFolder = "cloudLocalFolder"
}

/// The app password lives in the Keychain, never in the settings file.
enum CloudPassword {
    private static let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                              kSecAttrService as String: "local.ledge.nextcloud",
                                              kSecAttrAccount as String: "app-password"]

    /// The password is stored with the server and user it belongs to, and only handed out for that pair.
    private struct Saved: Codable { let server, user, password: String }

    private static var owner: (server: String, user: String) {
        let d = UserDefaults.standard
        return ((d.string(forKey: CloudKey.server) ?? "").trimmingCharacters(in: .whitespaces),
                d.string(forKey: CloudKey.user) ?? "")
    }

    static func read() -> String {
        var query = base
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data,
              let saved = try? JSONDecoder().decode(Saved.self, from: data),
              saved.server == owner.server, saved.user == owner.user else { return "" }
        return saved.password
    }

    static func save(_ password: String) {
        SecItemDelete(base as CFDictionary)
        guard !password.isEmpty else { return }
        var item = base
        item[kSecValueData as String] = try? JSONEncoder().encode(
            Saved(server: owner.server, user: owner.user, password: password))
        SecItemAdd(item as CFDictionary, nil)
    }
}

/// Sends dropped files where you chose: to your server, or into a folder that the Nextcloud client syncs.
final class CloudStore: ObservableObject {
    @Published private(set) var current: Transfer?
    @Published private(set) var message = ""
    @Published private(set) var failed = false
    @Published private(set) var recent: [String] = []
    var onDone: (String) -> Void = { _ in }
    var onError: (String) -> Void = { _ in }

    private var queue: [URL] = []
    private var working = false

    private var defaults: UserDefaults { .standard }
    var usesFolder: Bool { defaults.string(forKey: CloudKey.mode) == "folder" }

    var isConfigured: Bool {
        usesFolder ? !(defaults.string(forKey: CloudKey.localFolder) ?? "").isEmpty
            : !(defaults.string(forKey: CloudKey.server) ?? "").isEmpty && !(defaults.string(forKey: CloudKey.user) ?? "").isEmpty
    }

    var destination: String {
        if usesFolder {
            return ((defaults.string(forKey: CloudKey.localFolder) ?? "") as NSString).abbreviatingWithTildeInPath
        }
        let folder = NextcloudClient.pathParts(defaults.string(forKey: CloudKey.folder) ?? "").joined(separator: "/")
        return folder.isEmpty ? "the top folder" : folder
    }

    static func account() -> NextcloudClient.Account? {
        var address = (UserDefaults.standard.string(forKey: CloudKey.server) ?? "").trimmingCharacters(in: .whitespaces)
        if !address.contains("://") { address = "https://" + address }
        let user = UserDefaults.standard.string(forKey: CloudKey.user) ?? ""
        let password = CloudPassword.read()
        guard let url = URL(string: address), url.host != nil, !user.isEmpty, !password.isEmpty else { return nil }
        return .init(server: url, user: user, password: password,
                     folder: UserDefaults.standard.string(forKey: CloudKey.folder) ?? "")
    }

    func add(providers: [NSItemProvider]) -> Bool {
        let usable = providers.filter { $0.canLoadObject(ofClass: URL.self) }
        for provider in usable {
            _ = provider.loadObject(ofClass: URL.self) { [weak self] url, _ in
                guard let url, url.isFileURL else { return }
                DispatchQueue.main.async { self?.send([url.standardizedFileURL]) }
            }
        }
        return !usable.isEmpty
    }

    func send(_ files: [URL]) {
        guard isConfigured else { return fail("Set up Nextcloud in Ledge's Settings first.") }
        queue += files
        next()
    }

    private func next() {
        guard !working, !queue.isEmpty else { return }
        let file = queue.removeFirst()
        let name = file.lastPathComponent
        working = true
        failed = false
        message = "Sending \(name)…"
        current = Transfer(name: name, fraction: 0)

        let folderMode = usesFolder, local = defaults.string(forKey: CloudKey.localFolder) ?? ""
        let account = folderMode ? nil : Self.account()
        Task.detached { [weak self] in
            var problem: String?
            do {
                if folderMode {
                    try Self.copy(file, into: URL(fileURLWithPath: local))
                } else if let account {
                    var last = 0.0
                    try await NextcloudClient(account: account).upload(file) { fraction in
                        let rounded = (fraction * 100).rounded() / 100
                        guard rounded != last else { return }
                        last = rounded
                        DispatchQueue.main.async { self?.current = Transfer(name: name, fraction: rounded) }
                    }
                } else {
                    problem = "Check the address, user name and app password in Settings."
                }
            } catch { problem = error.localizedDescription }
            await self?.finished(name, problem)
        }
    }

    @MainActor private func finished(_ name: String, _ problem: String?) {
        working = false
        current = nil
        if let problem {
            queue = []
            fail(problem)
        } else {
            message = ""
            recent = Array(([name] + recent).prefix(3))
            onDone(name)
            next()
        }
    }

    private func fail(_ problem: String) {
        failed = true
        message = problem
        onError(problem)
    }

    private static func copy(_ file: URL, into folder: URL) throws {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else {
            throw NextcloudClient.Failure.unreachable("The destination folder doesn't exist.")
        }
        var n = 1, target = folder.appendingPathComponent(file.lastPathComponent)
        while FileManager.default.fileExists(atPath: target.path) {
            n += 1
            target = folder.appendingPathComponent(NextcloudClient.numbered(file.lastPathComponent, n))
        }
        try FileManager.default.copyItem(at: file, to: target)
    }
}

struct NextcloudView: View {
    @ObservedObject var cloud: CloudStore
    let openSettings: () -> Void
    @State private var targeted = false
    @Environment(\.cornerScale) private var cornerScale

    var body: some View {
        ZStack {
            Rounded(radius: 20, scale: cornerScale).fill(targeted ? Theme.cyan.opacity(0.18) : Theme.card)
            Rounded(radius: 20, scale: cornerScale)
                .strokeBorder(targeted ? Theme.cyan : .white.opacity(0.18), style: StrokeStyle(lineWidth: 1.5, dash: [7, 5]))
            content.padding(10)
        }
        .scaleEffect(targeted ? 1.015 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: targeted)
        .onDrop(of: [.fileURL], isTargeted: $targeted) { cloud.add(providers: $0) }
    }

    @ViewBuilder
    private var content: some View {
        if !cloud.isConfigured {
            VStack(spacing: 7) {
                Image(systemName: "cloud.fill").font(.system(size: 22)).foregroundStyle(Theme.cyan)
                Text("Drop files into Nextcloud").font(Theme.font(12, .semibold))
                Button("Set up", action: openSettings).buttonStyle(ChipButtonStyle(tint: Theme.cyan))
            }
        } else {
            VStack(spacing: 5) {
                if let transfer = cloud.current {
                    ProgressRing(fraction: transfer.fraction).frame(width: 30, height: 30)
                } else {
                    Image(systemName: cloud.failed ? "exclamationmark.triangle.fill" : "arrow.up.circle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(cloud.failed ? Color.orange : Theme.cyan)
                }
                Text(cloud.message.isEmpty ? "Drop files to send them" : cloud.message)
                    .font(Theme.font(12, .semibold)).multilineTextAlignment(.center).lineLimit(3)
                Text(cloud.recent.first.map { "Sent \($0)" } ?? "To \(cloud.destination)")
                    .font(Theme.font(10)).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle)
            }
        }
    }
}
