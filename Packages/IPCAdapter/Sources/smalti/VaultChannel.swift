import Darwin
import Foundation
import SmaltiIPCProtocol

/// The `vault` connection to the app (spec F11): it stays open while the child runs and closes with the child's
/// end, so the app's audit always learns how the run finished.
struct VaultChannel {
    /// The app waits up to 120 s (Touch ID included); a little more here so its own answer wins.
    static let answerTimeout = 130
    private let fd: Int32

    enum Failure: Error {
        case unreachable
    }

    /// Connects, asks and reads the one-line answer.
    static func open(_ request: VaultWire.Request, socket path: String) throws(Failure) -> (
        VaultChannel, VaultWire.Response
    ) {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw .unreachable }
        let channel = VaultChannel(fd: fd)
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var send = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &send, socklen_t(MemoryLayout<timeval>.size))
        var receive = timeval(tv_sec: answerTimeout, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &receive, socklen_t(MemoryLayout<timeval>.size))
        guard connect(fd, to: path),
            let line = try? IPCCodec.encode(VaultWire.ipcRequest(request)),
            channel.write(line),
            let answer = channel.readLine(),
            let response = try? VaultWire.decode(VaultWire.Response.self, from: answer)
        else {
            close(fd)
            throw .unreachable
        }
        return (channel, response)
    }

    /// Tells the app how the child ended (`nil`: it never started) and closes.
    func finish(_ end: VaultWire.End?) {
        if let end, let line = try? VaultWire.line(end) { _ = write(line) }
        close(fd)
    }

    private func write(_ data: Data) -> Bool {
        data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, data.count) } == data.count
    }

    private func readLine() -> Data? {
        var line = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while line.count <= IPCLimits.maxMessageBytes {
            let count = read(fd, &buffer, buffer.count)
            guard count > 0 else { return nil }
            line.append(contentsOf: buffer.prefix(count))
            if let end = line.firstIndex(of: UInt8(ascii: "\n")) { return line.prefix(upTo: end) }
        }
        return nil
    }

    private static func connect(_ fd: Int32, to path: String) -> Bool {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return false }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        } == 0
    }
}
