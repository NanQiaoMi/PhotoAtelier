import Foundation
import Darwin

/// A lightweight, embedded offline HTTP server designed for local and LAN client proofing.
/// It serves static files from a local delivery folder (HTML, JPEG, PDF, JSON, CSS)
/// with zero external dependencies and zero cloud connections.
public final class DeliveryServer {
    public private(set) var isRunning: Bool = false
    public private(set) var port: UInt16 = 0
    public private(set) var rootDirectory: URL?
    public private(set) var localURL: URL?
    public private(set) var lanURL: URL?

    private var clients: ClientRegistry?
    private var readSource: DispatchSourceRead?
    private let serverQueue = DispatchQueue(label: "PhotoAtelier.DeliveryServer", qos: .utility)
    /// Clients are served concurrently so that one silent connection (browsers
    /// open spare ones) cannot hold up everybody else.
    private let clientQueue = DispatchQueue(label: "PhotoAtelier.DeliveryServer.clients",
                                            qos: .utility, attributes: .concurrent)
    private let clientTimeout: TimeInterval
    private static let maximumClients = 32
    private static let maximumRequestBytes = 16 * 1024

    /// - Parameter clientTimeout: how long a client may take to send its request,
    ///   and how long a response may make no progress, before it is disconnected.
    public init(clientTimeout: TimeInterval = 10) {
        self.clientTimeout = clientTimeout
    }

    deinit {
        stop()
    }

    /// Resolves the primary local IPv4 address on the Wi-Fi/Ethernet interface (e.g. en0).
    public static func localIPAddress() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var address: String?
        for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
            let interface = ptr.pointee
            let addrFamily = interface.ifa_addr.pointee.sa_family
            if addrFamily == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                if name.starts(with: "en") {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    getnameinfo(interface.ifa_addr, socklen_t(interface.ifa_addr.pointee.sa_len),
                                &hostname, socklen_t(hostname.count),
                                nil, socklen_t(0), NI_NUMERICHOST)
                    let ip = String(cString: hostname)
                    if !ip.starts(with: "127.") && !ip.isEmpty {
                        address = ip
                        if name == "en0" { break }
                    }
                }
            }
        }
        return address
    }

    /// Starts serving the specified directory. Tries ports starting from `preferredPort` up to `preferredPort + 10`.
    public func start(directory: URL, preferredPort: UInt16 = 8080) throws {
        stop()

        guard directory.isFileURL else {
            throw AtelierError.invalidConfiguration("交付服务器根目录必须是本地文件夹。")
        }
        let standardizedRoot = directory.standardizedFileURL
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: standardizedRoot.path, isDirectory: &isDir), isDir.boolValue else {
            throw AtelierError.invalidConfiguration("交付服务器根目录不存在或不是目录。")
        }

        var boundPort: UInt16?
        var fd: Int32 = -1

        for candidatePort in preferredPort...(preferredPort + 10) {
            fd = socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { continue }

            var yes: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

            var addr = sockaddr_in()
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = in_port_t(candidatePort).bigEndian
            addr.sin_addr.s_addr = in_addr_t(0) // INADDR_ANY: listen on all interfaces

            let bindRes = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }

            if bindRes == 0 && listen(fd, 16) == 0 {
                boundPort = candidatePort
                break
            } else {
                close(fd)
                fd = -1
            }
        }

        guard let activePort = boundPort, fd >= 0 else {
            throw AtelierError.imageWrite("无法在端口 \(preferredPort)...\(preferredPort + 10) 上启动本地预览服务。")
        }

        // A client may vanish between the readiness event and accept(); that must
        // not block the accept queue.
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        let clients = ClientRegistry(limit: Self.maximumClients)
        self.clients = clients
        self.port = activePort
        self.rootDirectory = standardizedRoot
        self.localURL = URL(string: "http://127.0.0.1:\(activePort)/")
        if let lanIP = Self.localIPAddress() {
            self.lanURL = URL(string: "http://\(lanIP):\(activePort)/")
        } else {
            self.lanURL = nil
        }
        self.isRunning = true

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: serverQueue)
        source.setEventHandler { [clientQueue, clientTimeout] in
            Self.acceptConnection(on: fd, root: standardizedRoot, clients: clients,
                                  queue: clientQueue, timeout: clientTimeout)
        }
        source.setCancelHandler {
            close(fd)
        }
        self.readSource = source
        source.resume()
    }

    public func stop() {
        if isRunning {
            readSource?.cancel()
            readSource = nil
            clients?.disconnectAll()
            clients = nil
            isRunning = false
            port = 0
            rootDirectory = nil
            localURL = nil
            lanURL = nil
        }
    }

    /// Sockets currently being served, so that stopping the server ends them too.
    private final class ClientRegistry {
        private let lock = NSLock()
        private let limit: Int
        private var sockets: Set<Int32> = []
        private var stopped = false

        init(limit: Int) { self.limit = limit }

        func add(_ fd: Int32) -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard !stopped, sockets.count < limit else { return false }
            sockets.insert(fd)
            return true
        }

        /// Closing under the lock keeps `disconnectAll` away from a reused descriptor.
        func close(_ fd: Int32) {
            lock.lock(); defer { lock.unlock() }
            sockets.remove(fd)
            Darwin.close(fd)
        }

        func disconnectAll() {
            lock.lock(); defer { lock.unlock() }
            stopped = true
            sockets.forEach { shutdown($0, SHUT_RDWR) }
        }
    }

    private static func acceptConnection(on serverSocket: Int32, root: URL, clients: ClientRegistry,
                                         queue: DispatchQueue, timeout: TimeInterval) {
        let clientFd = accept(serverSocket, nil, nil)
        guard clientFd >= 0 else { return }

        // Accepted sockets inherit O_NONBLOCK; clients use blocking calls with timeouts.
        _ = fcntl(clientFd, F_SETFL, fcntl(clientFd, F_GETFL) & ~O_NONBLOCK)
        // Without this, writing to a client that already left raises SIGPIPE,
        // which terminates the whole app.
        var yes: Int32 = 1
        let noSignal = setsockopt(clientFd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        guard noSignal == 0,
              setTimeout(timeout, option: SO_SNDTIMEO, on: clientFd),
              clients.add(clientFd) else {
            close(clientFd)
            return
        }

        queue.async {
            defer { clients.close(clientFd) }
            serve(clientFd, root: root, timeout: timeout)
        }
    }

    private static func serve(_ clientFd: Int32, root: URL, timeout: TimeInterval) {
        guard let request = readRequestHead(from: clientFd, timeout: timeout) else { return }

        func fail(_ status: Int, _ statusText: String, _ message: String) {
            sendResponse(clientFd: clientFd, status: status, statusText: statusText,
                         body: Data(message.utf8), contentType: "text/plain; charset=utf-8")
        }

        let firstLine = request.components(separatedBy: "\r\n").first ?? ""
        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET" else {
            return fail(405, "Method Not Allowed", "仅支持 GET 请求。")
        }

        let rawPath = String(parts[1])
        let cleanPath = rawPath.components(separatedBy: "?").first ?? rawPath
        let decodedPath = cleanPath.removingPercentEncoding ?? cleanPath
        guard !decodedPath.contains("\0") else { return fail(400, "Bad Request", "请求路径无效。") }
        let relPath = (decodedPath == "/" || decodedPath.isEmpty) ? "index.html" : decodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        // Path traversal defense, first on the path as written…
        let targetURL = root.appendingPathComponent(relPath).standardizedFileURL
        guard isPath(targetURL.path, inside: root.path) else {
            return fail(403, "Forbidden", "禁止访问目录外的资源。")
        }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: targetURL.path, isDirectory: &isDir), !isDir.boolValue else {
            return fail(404, "Not Found", "文件未找到。")
        }

        // …then on the real location, because a symlink can point outside the folder.
        guard let realRoot = realPath(root.path), let realTarget = realPath(targetURL.path),
              isPath(realTarget, inside: realRoot) else {
            return fail(403, "Forbidden", "禁止访问目录外的资源。")
        }

        guard let fileData = try? Data(contentsOf: URL(fileURLWithPath: realTarget), options: .mappedIfSafe) else {
            return fail(500, "Internal Server Error", "无法读取文件。")
        }
        sendResponse(clientFd: clientFd, status: 200, statusText: "OK", body: fileData,
                     contentType: mimeType(for: targetURL.pathExtension))
    }

    /// Reads up to the blank line that ends the headers. Returns nil when the client
    /// leaves, stays silent, trickles bytes past the deadline, or sends too much.
    private static func readRequestHead(from clientFd: Int32, timeout: TimeInterval) -> String? {
        let deadline = DispatchTime.now() + timeout
        let terminator = Data("\r\n\r\n".utf8)
        var request = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while request.count < maximumRequestBytes {
            // Each read may only wait for what is left of the total, not start over.
            let now = DispatchTime.now()
            guard now < deadline else { return nil }
            let remaining = Double(deadline.uptimeNanoseconds - now.uptimeNanoseconds) / 1_000_000_000
            guard setTimeout(remaining, option: SO_RCVTIMEO, on: clientFd) else { return nil }
            let count = recv(clientFd, &buffer, buffer.count, 0)
            if count < 0 && errno == EINTR { continue }
            guard count > 0, DispatchTime.now() < deadline else { return nil }
            request.append(contentsOf: buffer[0..<count])
            if request.range(of: terminator) != nil { return String(decoding: request, as: UTF8.self) }
        }
        return nil
    }

    private static func setTimeout(_ seconds: TimeInterval, option: Int32, on fd: Int32) -> Bool {
        // Zero would mean "wait forever", so never go below a millisecond.
        let microseconds = Int(max(seconds, 0.001) * 1_000_000)
        var limit = timeval(tv_sec: microseconds / 1_000_000, tv_usec: Int32(microseconds % 1_000_000))
        return setsockopt(fd, SOL_SOCKET, option, &limit, socklen_t(MemoryLayout<timeval>.size)) == 0
    }

    /// Compares whole path components: "/a/site-private" is not inside "/a/site".
    private static func isPath(_ path: String, inside root: String) -> Bool {
        path == root || path.hasPrefix(root.hasSuffix("/") ? root : root + "/")
    }

    private static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    private static func mimeType(for ext: String) -> String {
        switch ext.lowercased() {
        case "html", "htm": return "text/html; charset=utf-8"
        case "jpg", "jpeg": return "image/jpeg"
        case "png": return "image/png"
        case "pdf": return "application/pdf"
        case "json": return "application/json; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "js": return "application/javascript"
        default: return "application/octet-stream"
        }
    }

    private static func sendResponse(clientFd: Int32, status: Int, statusText: String, body: Data, contentType: String) {
        let headers = """
        HTTP/1.1 \(status) \(statusText)\r
        Content-Type: \(contentType)\r
        Content-Length: \(body.count)\r
        Connection: close\r
        Server: PhotoAtelier/1.0\r
        Access-Control-Allow-Origin: *\r
        \r\n
        """
        if sendAll(Data(headers.utf8), to: clientFd) { _ = sendAll(body, to: clientFd) }
    }

    /// Returns false once the client is gone or stops reading for the send timeout.
    private static func sendAll(_ data: Data, to clientFd: Int32) -> Bool {
        data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return true }
            var offset = 0
            while offset < bytes.count {
                let sent = send(clientFd, base + offset, bytes.count - offset, 0)
                if sent < 0 && errno == EINTR { continue }
                guard sent > 0 else { return false }
                offset += sent
            }
            return true
        }
    }
}
