import Foundation

/// Точка входа privileged helper'а Wisp.
///
/// Helper — launchd daemon (root), устанавливаемый системным PKG вместе
/// с приложением. Он строит sing-box конфиг из пользовательских параметров и запускает/останавливает
/// `sing-box run` от root. sing-box сам создаёт utun-интерфейс и маршруты
/// (auto_route). Открытый ad-hoc пакет не требует Apple Developer, но macOS
/// не показывает подтверждённого издателя и не проверяет notarization.
///
/// Логи: /Library/Application Support/Wisp/helper.log, sing-box.log.
final class HelperDelegate: NSObject, NSXPCListenerDelegate {
    private let runner = SingBoxRunner()

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard ClientValidator.isAllowed(connection) else {
            HelperLog.write("отклонено XPC-соединение: подпись клиента не приложение Wisp")
            return false
        }
        connection.exportedInterface = NSXPCInterface(with: WispHelperProtocol.self)
        connection.exportedObject = runner
        connection.invalidationHandler = {}
        connection.resume()
        return true
    }
}

enum HelperLog {
    private static let logURL = URL(fileURLWithPath: "/Library/Application Support/Wisp/helper.log")

    static func write(_ message: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        try? FileManager.default.createDirectory(
            at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try? FileManager.default.setAttributes([.posixPermissions: 0o700],
                                                ofItemAtPath: logURL.deletingLastPathComponent().path)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: logURL.path)
        if let handle = try? FileHandle(forWritingTo: logURL) {
            if let size = try? handle.seekToEnd(), size > 262_144 {
                try? handle.truncate(atOffset: 0)
            }
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            FileManager.default.createFile(atPath: logURL.path, contents: data,
                                           attributes: [.posixPermissions: 0o600])
        }
    }
}

let listener = NSXPCListener(machServiceName: kWispHelperMachService)
let delegate = HelperDelegate()
listener.delegate = delegate
HelperLog.write("helper запущен (uid=\(getuid()))")
listener.resume()
RunLoop.main.run()
