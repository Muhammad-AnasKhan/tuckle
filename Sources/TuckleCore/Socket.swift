import Foundation

public struct SocketError: Error, CustomStringConvertible {
    public let description: String
    init(_ call: String) { description = "\(call): \(String(cString: strerror(errno)))" }
    init(message: String) { description = message }
}

public enum TuckleSocket {
    public static var defaultPath: String {
        ProcessInfo.processInfo.environment["TUCKLE_SOCKET"]
            ?? NSHomeDirectory() + "/Library/Application Support/Tuckle/tuckle.sock"
    }

    public static func send(_ message: Message, path: String = defaultPath, timeout: Int = 1) throws -> Reply {
        let fd = try makeSocket(timeout: timeout)
        defer { close(fd) }
        guard try withAddress(path, { connect(fd, $0, $1) }) == 0 else { throw SocketError("connect") }
        try writeLine(JSONEncoder().encode(message), to: fd)
        return try JSONDecoder().decode(Reply.self, from: readLine(from: fd))
    }

    /// Binds the socket and answers each request on its own thread. A handler that waits for the user
    /// can call the closure it is given to find out whether the client is still there.
    public static func serve(path: String = defaultPath,
                             handler: @escaping (Message, () -> Bool) -> Reply) throws {
        let directory = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)

        let probe = try makeSocket()
        let inUse = try withAddress(path) { connect(probe, $0, $1) } == 0
        close(probe)
        if inUse { throw SocketError(message: "Tuckle is already running") }

        let fd = try makeSocket()
        unlink(path) // left behind by a crash; nothing is listening on it
        let previousMask = umask(0o177) // owner-only socket
        let bound = try withAddress(path) { bind(fd, $0, $1) }
        umask(previousMask)
        guard bound == 0 else { throw SocketError("bind") }
        // Several agents can report at the same moment, and a full queue refuses them.
        guard listen(fd, 128) == 0 else { throw SocketError("listen") }

        Thread.detachNewThread {
            while true {
                let client = accept(fd, nil, nil)
                guard client >= 0 else {
                    usleep(100_000)
                    continue
                }
                Thread.detachNewThread { answer(client, handler) }
            }
        }
    }

    private static func answer(_ client: Int32, _ handler: (Message, () -> Bool) -> Reply) {
        defer { close(client) }
        configure(client, timeout: 1)
        let reply: Reply
        do {
            let message = try JSONDecoder().decode(Message.self, from: readLine(from: client))
            reply = handler(message) {
                var byte: UInt8 = 0
                let count = recv(client, &byte, 1, MSG_PEEK | MSG_DONTWAIT)
                return count > 0 || (count < 0 && (errno == EAGAIN || errno == EINTR))
            }
        } catch {
            reply = Reply(error: "bad request: \(error)")
        }
        if let data = try? JSONEncoder().encode(reply) { try? writeLine(data, to: client) }
    }

    private static func makeSocket(timeout: Int = 1) throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw SocketError("socket") }
        configure(fd, timeout: timeout)
        return fd
    }

    private static func configure(_ fd: Int32, timeout seconds: Int) {
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        // A stuck peer must never hang a build or the app.
        var timeout = timeval(tv_sec: seconds, tv_usec: 0)
        let size = socklen_t(MemoryLayout<timeval>.size)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, size)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, size)
    }

    private static func withAddress<T>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) throws -> T {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            throw SocketError(message: "socket path is too long: \(path)")
        }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }

    private static func writeLine(_ data: Data, to fd: Int32) throws {
        let line = [UInt8](data) + [10]
        var sent = 0
        while sent < line.count {
            let count = line[sent...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            guard count > 0 else { throw SocketError("write") }
            sent += count
        }
    }

    private static func readLine(from fd: Int32) throws -> Data {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while data.last != 10 {
            let count = read(fd, &buffer, buffer.count)
            guard count >= 0 else { throw SocketError("read") }
            if count == 0 { break }
            data.append(contentsOf: buffer[..<count])
            guard data.count <= 1 << 20 else { throw SocketError(message: "message is too large") }
        }
        return data
    }
}
