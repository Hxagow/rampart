import Darwin
import Foundation

public struct UnixSocketError: LocalizedError {
    public let message: String
    public var errorDescription: String? { message }

    static func system(_ call: String) -> UnixSocketError {
        UnixSocketError(message: "\(call): \(String(cString: strerror(errno)))")
    }
}

/// Minimal transport: one JSON message per connection, terminated by "\n".
public enum UnixSocket {
    static let maxMessageSize = 8 << 20

    static func address(_ path: String) throws -> sockaddr_un {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: addr.sun_path)
        guard bytes.count < capacity else {
            throw UnixSocketError(message: "Socket path too long: \(path)")
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { buffer in
            for (i, byte) in bytes.enumerated() { buffer[i] = byte }
        }
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return addr
    }

    static func configure(_ fd: Int32, timeout: TimeInterval) {
        var tv = timeval(tv_sec: Int(timeout), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    }

    public static func request(path: String, payload: Data, timeout: TimeInterval) throws -> Data {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw UnixSocketError.system("socket") }
        defer { close(fd) }
        configure(fd, timeout: timeout)

        var addr = try address(path)
        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else { throw UnixSocketError.system("connect") }
        try writeAll(fd, payload + [0x0A])
        return try readMessage(fd)
    }

    public static func writeAll(_ fd: Int32, _ data: Data) throws {
        try data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            guard let base = buffer.baseAddress else { return }
            var offset = 0
            while offset < buffer.count {
                let n = write(fd, base + offset, buffer.count - offset)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw UnixSocketError.system("write")
                }
                offset += n
            }
        }
    }

    /// Reads up to the first "\n" or until the connection closes.
    public static func readMessage(_ fd: Int32) throws -> Data {
        var data = Data()
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let n = read(fd, &chunk, chunk.count)
            if n < 0 {
                if errno == EINTR { continue }
                if errno == EAGAIN { throw UnixSocketError(message: "Timed out") }
                throw UnixSocketError.system("read")
            }
            if n == 0 { break }
            if let newline = chunk[0..<n].firstIndex(of: 0x0A) {
                data.append(contentsOf: chunk[0..<newline])
                break
            }
            data.append(contentsOf: chunk[0..<n])
            if data.count > maxMessageSize { throw UnixSocketError(message: "Message too large") }
        }
        return data
    }
}

public final class UnixSocketServer {
    public let path: String
    private var fd: Int32 = -1

    public init(path: String) {
        self.path = path
    }

    /// Listens on a dedicated thread. `handler` is called on a global queue.
    public func start(handler: @escaping (Data) -> Data) throws {
        unlink(path)
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw UnixSocketError.system("socket") }

        var addr = try UnixSocket.address(path)
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0 else { throw UnixSocketError.system("bind") }
        // Any local session can talk to the daemon: it only accepts requests
        // that make a block stricter or schedule one.
        chmod(path, 0o666)
        guard listen(fd, 16) == 0 else { throw UnixSocketError.system("listen") }

        let listener = fd
        let thread = Thread {
            while true {
                let client = accept(listener, nil, nil)
                if client < 0 {
                    if errno != EINTR { usleep(100_000) }
                    continue
                }
                DispatchQueue.global().async {
                    defer { close(client) }
                    UnixSocket.configure(client, timeout: 30)
                    guard let message = try? UnixSocket.readMessage(client), !message.isEmpty else { return }
                    let response = handler(message)
                    try? UnixSocket.writeAll(client, response + [0x0A])
                }
            }
        }
        thread.name = "rempart.socket"
        thread.start()
    }
}
