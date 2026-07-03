import Foundation
import Darwin

/// A POSIX/termios serial-port reader for macOS `/dev/cu.*` callout devices.
///
/// Opens the device in raw 8N1 mode and exposes incoming text as an
/// `AsyncStream<String>` of newline-delimited lines, read on a background queue.
public final class SerialPort: @unchecked Sendable {

    public enum SerialError: LocalizedError {
        case openFailed(String)
        case configureFailed(String)

        public var errorDescription: String? {
            switch self {
            case .openFailed(let s): return "Could not open serial port: \(s)"
            case .configureFailed(let s): return "Could not configure serial port: \(s)"
            }
        }
    }

    private var fd: Int32 = -1
    private let queue = DispatchQueue(label: "com.aura.serial.read", qos: .utility)
    private var keepReading = false
    private let lock = NSLock()

    public init() {}

    /// Callout serial devices, e.g. `/dev/cu.usbmodem1101`. Excludes the Mac's
    /// own non-sensor ports so they never appear as connection candidates.
    public static func availablePorts() -> [String] {
        let excluded: Set<String> = ["cu.Bluetooth-Incoming-Port", "cu.debug-console"]
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: "/dev")) ?? []
        return entries
            .filter { $0.hasPrefix("cu.") && !excluded.contains($0) }
            .map { "/dev/\($0)" }
            .sorted()
    }

    /// Open and configure the port. Throws on failure.
    public func open(path: String, baud: Int = 115200) throws {
        let handle = path.withCString { Darwin.open($0, O_RDWR | O_NOCTTY | O_NONBLOCK) }
        guard handle >= 0 else {
            throw SerialError.openFailed(String(cString: strerror(errno)))
        }

        // Clear O_NONBLOCK now that the port is open (callout devices don't block on DCD).
        if fcntl(handle, F_SETFL, 0) == -1 {
            Darwin.close(handle)
            throw SerialError.configureFailed(String(cString: strerror(errno)))
        }

        var tty = termios()
        guard tcgetattr(handle, &tty) == 0 else {
            let msg = String(cString: strerror(errno))
            Darwin.close(handle)
            throw SerialError.configureFailed("tcgetattr: \(msg)")
        }

        cfmakeraw(&tty)                                  // raw mode, 8N1, no flow control
        cfsetspeed(&tty, speed_t(baud))
        tty.c_cflag |= tcflag_t(CLOCAL) | tcflag_t(CREAD)

        // VMIN = 0, VTIME = 10 (1.0s): read() returns at least every second so the
        // read loop can observe cancellation; real disconnects surface as errors.
        setControlChar(&tty, VMIN, 0)
        setControlChar(&tty, VTIME, 10)

        guard tcsetattr(handle, TCSANOW, &tty) == 0 else {
            let msg = String(cString: strerror(errno))
            Darwin.close(handle)
            throw SerialError.configureFailed("tcsetattr: \(msg)")
        }

        lock.lock(); fd = handle; lock.unlock()
    }

    private func setControlChar(_ tty: inout termios, _ index: Int32, _ value: cc_t) {
        withUnsafeMutablePointer(to: &tty.c_cc) { ptr in
            ptr.withMemoryRebound(to: cc_t.self, capacity: Int(NCCS)) { cc in
                cc[Int(index)] = value
            }
        }
    }

    public func close() {
        lock.lock()
        keepReading = false
        if fd >= 0 { Darwin.close(fd); fd = -1 }
        lock.unlock()
    }

    /// Write a command string to the device (commands are newline-terminated).
    public func write(_ string: String) {
        lock.lock(); let f = fd; lock.unlock()
        guard f >= 0 else { return }
        let bytes = Array(string.utf8)
        bytes.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < raw.count {
                let n = Darwin.write(f, base.advanced(by: offset), raw.count - offset)
                if n < 0 {
                    // Retry an interrupted write at the same offset instead of
                    // dropping the remainder and sending a truncated command.
                    if errno == EINTR { continue }
                    break
                }
                if n == 0 { break }
                offset += n
            }
        }
    }

    /// Stream of trimmed, non-empty lines. Finishes on close / EOF / disconnect.
    public func lines() -> AsyncStream<String> {
        AsyncStream { continuation in
            queue.async { [weak self] in
                guard let self else { continuation.finish(); return }
                self.lock.lock(); self.keepReading = true; self.lock.unlock()

                var buffer = [UInt8]()
                let chunkSize = 4096
                var chunk = [UInt8](repeating: 0, count: chunkSize)

                while true {
                    self.lock.lock(); let go = self.keepReading; let cur = self.fd; self.lock.unlock()
                    if !go || cur < 0 { break }

                    let n = read(cur, &chunk, chunkSize)
                    // If close() ran during the blocking read, `cur` may now be a
                    // stale/reused descriptor; drop whatever it returned.
                    self.lock.lock(); let stillReading = self.keepReading; self.lock.unlock()
                    if !stillReading { break }
                    if n > 0 {
                        buffer.append(contentsOf: chunk[0..<n])
                        while let nl = buffer.firstIndex(of: 0x0A) {
                            let lineBytes = Array(buffer[buffer.startIndex..<nl])
                            buffer.removeSubrange(buffer.startIndex...nl)
                            if let s = String(bytes: lineBytes, encoding: .utf8) {
                                let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !trimmed.isEmpty { continuation.yield(trimmed) }
                            }
                        }
                    } else if n == 0 {
                        continue            // VTIME timeout, no data yet
                    } else {
                        if errno == EINTR { continue }
                        break               // real error / device disconnected
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { [weak self] _ in
                self?.close()
            }
        }
    }
}
