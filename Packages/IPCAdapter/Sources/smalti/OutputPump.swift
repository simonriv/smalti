import Darwin
import SmaltiCore

/// One of the child's outputs on its way to the pane: read, masked, written. A tail that could still be a secret
/// waits at most `holdLimit` for the byte that decides.
struct OutputPump {
    static let holdLimit: Duration = .milliseconds(30)

    let source: Int32
    let destination: Int32
    private var masker: OutputMasker
    private var heldSince: ContinuousClock.Instant?
    private(set) var isOpen = true

    init(source: Int32, destination: Int32, patterns: [MaskPattern]) {
        self.source = source
        self.destination = destination
        masker = OutputMasker(patterns: patterns)
    }

    var replacements: Int { masker.replacements }

    /// When the held tail must be released, if any.
    var releaseAt: ContinuousClock.Instant? { heldSince.map { $0 + Self.holdLimit } }

    /// Reads what is there; `false` at the end of the stream (or EIO once the child's terminal closes).
    @discardableResult
    mutating func pump() -> Bool {
        var buffer = [UInt8](repeating: 0, count: 65_536)
        let count = read(source, &buffer, buffer.count)
        if count < 0, errno == EINTR || errno == EAGAIN { return true }
        guard count > 0 else {
            isOpen = false
            return false
        }
        emit(masker.feed(Array(buffer.prefix(count))))
        heldSince = masker.heldCount > 0 ? (heldSince ?? .now) : nil
        return true
    }

    mutating func releaseIfDue(_ now: ContinuousClock.Instant) {
        guard let releaseAt, now >= releaseAt else { return }
        emit(masker.flushHeld())
        heldSince = nil
    }

    mutating func finish() {
        emit(masker.finish())
        heldSince = nil
    }

    private func emit(_ bytes: [UInt8]) {
        Self.writeAll(bytes, to: destination)
    }

    static func writeAll(_ bytes: [UInt8], to fd: Int32) {
        var offset = 0
        while offset < bytes.count {
            let written = bytes[offset...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            if written > 0 {
                offset += written
            } else if written < 0, errno == EINTR || errno == EAGAIN {
                var target = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                _ = poll(&target, 1, 100)
            } else {
                return
            }
        }
    }
}
