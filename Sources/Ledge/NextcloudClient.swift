import Foundation

/// Uploads files to a Nextcloud server over WebDAV. It never overwrites: a taken name gets a number.
struct NextcloudClient {
    struct Account {
        var server: URL
        var user: String
        var password: String
        /// Where dropped files land, relative to your files, e.g. "Inbox/From Mac". Empty is the top level.
        var folder: String
    }

    enum Failure: LocalizedError {
        case insecure, login, status(Int), noSpace, unreachable(String)
        var errorDescription: String? {
            switch self {
            case .insecure: "Use an https:// address, so your password isn't sent in the clear."
            case .login: "Nextcloud rejected the user name or app password."
            case .noSpace: "Your Nextcloud is out of space."
            case .status(let code): "Nextcloud answered with error \(code)."
            case .unreachable(let why): why
            }
        }
    }

    let account: Account
    private let session: URLSession

    init(account: Account) {
        self.account = account
        session = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
    }

    /// Following a redirect could hand the password to another host.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private func request(_ url: URL, _ method: String) throws -> URLRequest {
        let local = ["localhost", "127.0.0.1", "::1"].contains(url.host ?? "")
        guard url.scheme == "https" || (url.scheme == "http" && local) else { throw Failure.insecure }
        var request = URLRequest(url: url)
        request.httpMethod = method
        let login = Data("\(account.user):\(account.password)".utf8).base64EncodedString()
        request.setValue("Basic \(login)", forHTTPHeaderField: "Authorization")
        request.setValue("true", forHTTPHeaderField: "OCS-APIRequest")
        return request
    }

    private func send(_ request: URLRequest) async throws -> (Data, Int) {
        do {
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch { throw Failure.unreachable(error.localizedDescription) }
    }

    /// The account's internal ID, which the file address needs and which can differ from the login name.
    func userID() async throws -> String {
        var parts = URLComponents(url: account.server.appendingPathComponent("ocs/v1.php/cloud/user"),
                                  resolvingAgainstBaseURL: false)!
        parts.queryItems = [URLQueryItem(name: "format", value: "json")]
        let (data, status) = try await send(request(parts.url!, "GET"))
        if status == 401 || status == 403 { throw Failure.login }
        guard status == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ocs = root["ocs"] as? [String: Any], let info = ocs["data"] as? [String: Any],
              let id = info["id"] as? String else { throw Failure.status(status) }
        return id
    }

    static func pathParts(_ folder: String) -> [String] {
        folder.split(separator: "/").map(String.init).filter { $0 != "." && $0 != ".." }
    }

    private func filesRoot(_ id: String) -> URL {
        account.server.appendingPathComponent("remote.php/dav/files").appendingPathComponent(id)
    }

    /// Creates the folder and its parents; existing ones are left alone.
    private func makeFolder(_ parts: [String], under root: URL) async throws -> URL {
        var url = root
        for part in parts {
            url.appendPathComponent(part)
            let (_, status) = try await send(request(url, "MKCOL"))
            if status == 401 { throw Failure.login }
            guard [201, 405].contains(status) else { throw Failure.status(status) }
        }
        return url
    }

    /// Returns the destination folder, creating it if needed. Used to test the settings.
    @discardableResult
    func prepare() async throws -> (id: String, folder: URL) {
        let id = try await userID()
        return (id, try await makeFolder(Self.pathParts(account.folder), under: filesRoot(id)))
    }

    /// Uploads a file, or a folder with everything in it. `progress` runs from 0 to 1.
    func upload(_ item: URL, progress: @escaping (Double) -> Void) async throws {
        let (_, folder) = try await prepare()
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: item.path, isDirectory: &isFolder) else { return }
        guard isFolder.boolValue else {
            try await put(item, into: folder, name: item.lastPathComponent, progress: progress)
            return
        }
        let base = item.standardizedFileURL.pathComponents.count
        var files: [URL] = []
        let walker = FileManager.default.enumerator(at: item, includingPropertiesForKeys: [.isRegularFileKey],
                                                    options: .skipsHiddenFiles)
        while let file = walker?.nextObject() as? URL {
            if (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { files.append(file) }
        }
        let top = try await makeFolder([item.lastPathComponent], under: folder)
        for (index, file) in files.enumerated() {
            let parts = Array(file.standardizedFileURL.pathComponents.dropFirst(base))
            let parent = try await makeFolder(Array(parts.dropLast()), under: top)
            try await put(file, into: parent, name: parts.last!) { progress((Double(index) + $0) / Double(files.count)) }
        }
        progress(1)
    }

    static func numbered(_ name: String, _ n: Int) -> String {
        guard n > 1 else { return name }
        let ext = (name as NSString).pathExtension, stem = (name as NSString).deletingPathExtension
        return ext.isEmpty ? "\(name) (\(n))" : "\(stem) (\(n)).\(ext)"
    }

    private func put(_ file: URL, into folder: URL, name: String, progress: @escaping (Double) -> Void) async throws {
        for n in 1...50 {
            let target = folder.appendingPathComponent(Self.numbered(name, n))
            // Ask first, so a large file isn't sent only to be refused; If-None-Match still guards the race.
            let (_, exists) = try await send(request(target, "HEAD"))
            if exists == 200 { continue }
            var upload = try request(target, "PUT")
            upload.setValue("*", forHTTPHeaderField: "If-None-Match")
            upload.timeoutInterval = 120
            let watcher = Watcher(progress: progress)
            let status: Int
            do {
                let (_, response) = try await session.upload(for: upload, fromFile: file, delegate: watcher)
                status = (response as? HTTPURLResponse)?.statusCode ?? 0
            } catch { throw Failure.unreachable(error.localizedDescription) }
            switch status {
            case 200, 201, 204: return
            case 412: continue
            case 401: throw Failure.login
            case 507: throw Failure.noSpace
            default: throw Failure.status(status)
            }
        }
        throw Failure.status(412)
    }

    private final class Watcher: NSObject, URLSessionTaskDelegate {
        let progress: (Double) -> Void
        init(progress: @escaping (Double) -> Void) { self.progress = progress }
        func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                        totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
            if totalBytesExpectedToSend > 0 { progress(Double(totalBytesSent) / Double(totalBytesExpectedToSend)) }
        }
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
