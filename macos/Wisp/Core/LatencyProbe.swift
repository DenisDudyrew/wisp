import Foundation
import Network

/// Лёгкий пробник задержки: измеряет TCP-handshake до server:port с таймаутом.
/// Работает, пока туннель выключен; при поднятом VPN задержку меряет sing-box.
enum LatencyProbe {
    static func measure(host: String, port: UInt16, timeout: TimeInterval = 3) async -> Int? {
        await withCheckedContinuation { continuation in
            let box = ResumeBox(continuation)
            let connection = NWConnection(
                host: NWEndpoint.Host(host),
                port: NWEndpoint.Port(rawValue: port) ?? 443,
                using: .tcp
            )
            let start = DispatchTime.now()
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let elapsed = DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds
                    box.resume(returning: Int(elapsed / 1_000_000))
                    connection.cancel()
                case .failed, .cancelled:
                    box.resume(returning: nil)
                default:
                    break
                }
            }
            connection.start(queue: .global(qos: .userInitiated))
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeout) {
                box.resume(returning: nil)
                connection.cancel()
            }
        }
    }

    /// The lock ensures only one callback resumes the continuation.
    private final class ResumeBox: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Int?, Never>?

        init(_ continuation: CheckedContinuation<Int?, Never>) {
            self.continuation = continuation
        }

        func resume(returning value: Int?) {
            let pending = lock.withLock {
                defer { continuation = nil }
                return continuation
            }
            pending?.resume(returning: value)
        }
    }
}
