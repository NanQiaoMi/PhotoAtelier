import XCTest
import Foundation
import Darwin
@testable import PhotoCore

/// Drives `DeliveryServer` over raw sockets, because URLSession normalises the
/// paths and hides the disconnects these tests are about.
final class DeliveryServerTests: XCTestCase {
    private var tempDir: URL!
    private var site: URL!
    private var server: DeliveryServer!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DeliveryServer-\(UUID().uuidString)", isDirectory: true)
        site = tempDir.appendingPathComponent("site", isDirectory: true)
        try FileManager.default.createDirectory(at: site, withIntermediateDirectories: true)
        try Data("HOME".utf8).write(to: site.appendingPathComponent("index.html"))
    }

    override func tearDownWithError() throws {
        server?.stop()
        if let tempDir { try? FileManager.default.removeItem(at: tempDir) }
        try super.tearDownWithError()
    }

    private func startServer(clientTimeout: TimeInterval = 10) throws {
        server = DeliveryServer(clientTimeout: clientTimeout)
        try server.start(directory: site, preferredPort: 18900)
    }

    /// Reads time out after `timeout` so a stuck server fails the test instead of hanging it.
    private func connectClient(timeout: Int = 3) throws -> Int32 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        var limit = timeval(tv_sec: timeout, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = server.port.bigEndian
        inet_pton(AF_INET, "127.0.0.1", &address.sin_addr)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        XCTAssertEqual(result, 0)
        return fd
    }

    private func write(_ text: String, to fd: Int32) {
        _ = text.withCString { send(fd, $0, strlen($0), 0) }
    }

    private func readAll(_ fd: Int32) -> Data {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = recv(fd, &buffer, buffer.count, 0)
            guard count > 0 else { return data }
            data.append(contentsOf: buffer[0..<count])
        }
    }

    private func get(_ path: String) throws -> String {
        let fd = try connectClient()
        defer { close(fd) }
        write("GET \(path) HTTP/1.1\r\nHost: x\r\n\r\n", to: fd)
        return String(decoding: readAll(fd), as: UTF8.self)
    }

    func testSiblingFolderSharingTheNamePrefixIsForbidden() throws {
        let sibling = tempDir.appendingPathComponent("site-private", isDirectory: true)
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)
        try Data("SECRET".utf8).write(to: sibling.appendingPathComponent("a.txt"))
        try startServer()
        for path in ["/../site-private/a.txt", "/%2e%2e/site-private/a.txt", "/..%2Fsite-private%2Fa.txt"] {
            let response = try get(path)
            XCTAssertTrue(response.contains("403 Forbidden"), path)
            XCTAssertFalse(response.contains("SECRET"), path)
        }
    }

    func testSymlinkLeavingTheFolderIsForbidden() throws {
        let secret = tempDir.appendingPathComponent("secret.txt")
        try Data("SECRET".utf8).write(to: secret)
        try FileManager.default.createSymbolicLink(at: site.appendingPathComponent("link.txt"),
                                                   withDestinationURL: secret)
        try startServer()
        let response = try get("/link.txt")
        XCTAssertTrue(response.contains("403 Forbidden"))
        XCTAssertFalse(response.contains("SECRET"))
    }

    func testNormalFilesAreStillServed() throws {
        let images = site.appendingPathComponent("图片 1", isDirectory: true)
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        try Data("PHOTO".utf8).write(to: images.appendingPathComponent("a.jpg"))
        try startServer()
        XCTAssertTrue(try get("/").hasSuffix("HOME"))
        XCTAssertTrue(try get("/%E5%9B%BE%E7%89%87%201/a.jpg?v=1").hasSuffix("PHOTO"))
        XCTAssertTrue(try get("/missing.jpg").contains("404 Not Found"))
    }

    func testRequestSplitAcrossPacketsIsServed() throws {
        try startServer()
        let fd = try connectClient()
        defer { close(fd) }
        write("GET /ind", to: fd)
        usleep(100_000)
        write("ex.html HTTP/1.1\r\n\r\n", to: fd)
        XCTAssertTrue(String(decoding: readAll(fd), as: UTF8.self).hasSuffix("HOME"))
    }

    func testClientLeavingDuringDownloadDoesNotStopTheServer() throws {
        let size = 16 * 1024 * 1024
        try Data(repeating: 7, count: size).write(to: site.appendingPathComponent("big.jpg"))
        try startServer()
        for _ in 0..<5 {
            let fd = try connectClient()
            write("GET /big.jpg HTTP/1.1\r\n\r\n", to: fd)
            var byte: UInt8 = 0
            XCTAssertEqual(recv(fd, &byte, 1, 0), 1)
            close(fd)
        }
        usleep(200_000)
        let fd = try connectClient()
        defer { close(fd) }
        write("GET /big.jpg HTTP/1.1\r\n\r\n", to: fd)
        XCTAssertGreaterThan(readAll(fd).count, size)
    }

    func testSilentConnectionsDoNotBlockOthers() throws {
        try startServer()
        let silent = try (0..<4).map { _ in try connectClient() }
        defer { silent.forEach { close($0) } }
        usleep(100_000)
        XCTAssertTrue(try get("/").hasSuffix("HOME"))
    }

    func testSilentAndTricklingClientsAreDisconnected() throws {
        try startServer(clientTimeout: 0.5)
        let silent = try connectClient()
        defer { close(silent) }
        var byte: UInt8 = 0
        XCTAssertEqual(recv(silent, &byte, 1, 0), 0, "服务端应主动断开空连接")

        let trickling = try connectClient()
        defer { close(trickling) }
        for _ in 0..<8 { write("G", to: trickling); usleep(150_000) }
        let count = recv(trickling, &byte, 1, 0)
        let lastError = count < 0 ? errno : 0
        XCTAssertLessThanOrEqual(count, 0)
        XCTAssertNotEqual(lastError, EAGAIN, "总时限到达后应断开，而不是继续等待")
    }

    func testRequestCompletedAfterTheDeadlineIsRejected() throws {
        try startServer(clientTimeout: 1)
        let fd = try connectClient()
        defer { close(fd) }
        usleep(700_000)
        write("GET / HTTP/1.1\r\n", to: fd)
        // 1.4 s in total: past the deadline, but within a full timeout of the last bytes.
        usleep(700_000)
        write("\r\n", to: fd)
        XCTAssertTrue(readAll(fd).isEmpty, "总时限之后补全的请求不应被处理")
    }

    func testStopDisconnectsClientsAndAllowsRestart() throws {
        try startServer()
        let fd = try connectClient()
        defer { close(fd) }
        usleep(100_000)
        server.stop()
        var byte: UInt8 = 0
        XCTAssertEqual(recv(fd, &byte, 1, 0), 0)
        try server.start(directory: site, preferredPort: 18900)
        XCTAssertTrue(try get("/").hasSuffix("HOME"))
    }
}
