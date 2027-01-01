#if os(macOS)
import Darwin
import Foundation

/// Messages between programs of this user on this Mac, over a socket file only they can open. The system's distributed
/// notifications, used before, are readable by every program and can be sent by any.
public final class LocalSocket: @unchecked Sendable {
    private let queue = DispatchQueue(label: "quorum.socket")
    private let path: String
    private let accepts: @Sendable (pid_t) -> Bool
    private let receive: @Sendable (Data) -> Void
    private var source: DispatchSourceRead?
    /// Files not closed yet.
    private let open = DispatchGroup()
    /// Only used on `queue`.
    private var connections: [Int32: (source: DispatchSourceRead, data: Data)] = [:]
    private static let longest = 1 << 20

    /// `accepts` looks at the process at the other end before anything it says is read.
    public init(path: String, accepts: @escaping @Sendable (pid_t) -> Bool, receive: @escaping @Sendable (Data) -> Void) throws {
        (self.path, self.accepts, self.receive) = (path, accepts, receive)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        // One that a crashed run left behind.
        unlink(path)
        // Nobody can connect before `listen`, so there is no moment in which the file is open to others.
        guard fd >= 0, Self.address(path, { bind(fd, $0, $1) }) == 0, chmod(path, 0o600) == 0, listen(fd, 8) == 0 else {
            let problem = String(cString: strerror(errno))
            if fd >= 0 { close(fd) }
            throw ServiceError(problem)
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.welcome(accept(fd, nil, nil)) }
        open.enter()
        source.setCancelHandler { [open] in
            close(fd)
            open.leave()
        }
        source.resume()
        self.source = source
    }

    public func stop() {
        queue.sync {
            source?.cancel()
            connections.values.forEach { $0.source.cancel() }
            connections = [:]
        }
        // Until the files are closed, the other end believes that it is heard.
        open.wait()
        unlink(path)
    }

    /// The program a process runs.
    public static func program(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self) : nil
    }

    private func welcome(_ fd: Int32) {
        guard fd >= 0 else { return }
        var pid: pid_t = 0, size = socklen_t(MemoryLayout<pid_t>.size), hello: UInt8 = 1
        Self.quiet(fd)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0, accepts(pid), write(fd, &hello, 1) == 1 else {
            close(fd)
            return
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.read(fd) }
        open.enter()
        source.setCancelHandler { [open] in
            close(fd)
            open.leave()
        }
        connections[fd] = (source, Data())
        source.resume()
    }

    private func read(_ fd: Int32) {
        var buffer = [UInt8](repeating: 0, count: 65_536)
        let count = Darwin.read(fd, &buffer, buffer.count)
        guard count > 0 else { return end(fd) }
        connections[fd]?.data.append(contentsOf: buffer[..<count])
        while let data = connections[fd]?.data, data.count >= 4 {
            let length = Int(data.prefix(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
            guard length <= Self.longest else { return end(fd) }
            guard data.count >= 4 + length else { return }
            connections[fd]?.data = Data(data.dropFirst(4 + length))
            receive(Data(data.dropFirst(4).prefix(length)))
        }
    }

    private func end(_ fd: Int32) { connections.removeValue(forKey: fd)?.source.cancel() }

    /// A program that is gone must not end this one.
    private static func quiet(_ fd: Int32) {
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    private static func address(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            errno = ENAMETOOLONG
            return -1
        }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    /// The other end: connects with the first message, and again after the app was restarted.
    public final class Client {
        public enum Answer { case sent, nobodyThere, refused }
        private let path: String
        private var fd: Int32 = -1
        public init(path: String) { self.path = path }
        deinit { if fd >= 0 { close(fd) } }

        public func send(_ message: Data) -> Answer {
            var frame = withUnsafeBytes(of: UInt32(message.count)) { Data($0) }
            frame.append(message)
            if fd >= 0, write(frame) { return .sent }
            let answer = connect()
            guard answer == .sent else { return answer }
            return write(frame) ? .sent : .nobodyThere
        }

        private func connect() -> Answer {
            if fd >= 0 { close(fd) }
            fd = socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0, LocalSocket.address(path, { Darwin.connect(fd, $0, $1) }) == 0 else { return drop(.nobodyThere) }
            LocalSocket.quiet(fd)
            var hello: UInt8 = 0
            return Darwin.read(fd, &hello, 1) == 1 ? .sent : drop(.refused)
        }

        private func drop(_ answer: Answer) -> Answer {
            if fd >= 0 { close(fd) }
            fd = -1
            return answer
        }

        private func write(_ data: Data) -> Bool {
            data.withUnsafeBytes { bytes in
                var at = 0
                while at < bytes.count {
                    let n = Darwin.write(fd, bytes.baseAddress! + at, bytes.count - at)
                    if n <= 0 { return false }
                    at += n
                }
                return true
            }
        }
    }
}
#endif
