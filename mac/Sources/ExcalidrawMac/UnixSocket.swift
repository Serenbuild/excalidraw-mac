import Foundation

/// Small POSIX helpers for the local socket between `Excalidraw --mcp` and
/// the running app. Messages are single-line JSON objects.
enum UnixSocket {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    private static func address(_ path: String) throws -> sockaddr_un {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard bytes.count < capacity else {
            throw Failure(description: "socket path too long: \(path)")
        }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: bytes)
            buffer[bytes.count] = 0
        }
        return address
    }

    private static func withSockaddr<T>(_ address: inout sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }

    /// A socket that does not raise SIGPIPE when the other side is gone.
    private static func makeSocket() throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure(description: "socket() failed: \(errno)") }
        noSigPipe(fd)
        return fd
    }

    static func noSigPipe(_ fd: Int32) {
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    /// Listens at `path` (replacing a stale socket file), readable by the user only.
    static func listen(at path: String) throws -> Int32 {
        var address = try address(path)
        unlink(path)
        let fd = try makeSocket()
        let bound = withSockaddr(&address) { bind(fd, $0, $1) }
        guard bound == 0 else {
            close(fd)
            throw Failure(description: "bind(\(path)) failed: \(String(cString: strerror(errno)))")
        }
        chmod(path, 0o600)
        guard Darwin.listen(fd, 16) == 0 else {
            close(fd)
            throw Failure(description: "listen() failed: \(errno)")
        }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        return fd
    }

    /// Connects to `path`; nil if nobody is listening.
    static func connect(to path: String, timeout seconds: Int) -> Int32? {
        guard var address = try? address(path), let fd = try? makeSocket() else { return nil }
        let connected = withSockaddr(&address) { Darwin.connect(fd, $0, $1) }
        guard connected == 0 else {
            close(fd)
            return nil
        }
        var timeout = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        return fd
    }

    @discardableResult
    static func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { raw -> Bool in
            guard var pointer = raw.baseAddress else { return true }
            var remaining = raw.count
            while remaining > 0 {
                let written = write(fd, pointer, remaining)
                if written < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                pointer += written
                remaining -= written
            }
            return true
        }
    }

    /// Sends one JSON object as a line.
    static func send(_ fd: Int32, _ object: Any) -> Bool {
        guard var data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) else {
            return false
        }
        data.append(0x0A)
        return writeAll(fd, data)
    }

    /// Blocking read of one line (without the newline); nil on EOF, error or timeout.
    static func readLine(_ fd: Int32) -> Data? {
        var line = Data()
        var chunk = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = read(fd, &chunk, chunk.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return nil }
            if let newline = chunk[0..<count].firstIndex(of: 0x0A) {
                line.append(contentsOf: chunk[0..<newline])
                return line
            }
            line.append(contentsOf: chunk[0..<count])
        }
    }
}
