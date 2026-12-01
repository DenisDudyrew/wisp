import Foundation

/// Точка входа privileged helper'а Wisp.
///
/// Helper — launchd daemon (root), регистрируется из приложения через
/// SMAppService.daemon. Он делает ровно одну вещь: по команде приложения
/// записывает сгенерированный sing-box конфиг и запускает/останавливает
/// `sing-box run` от root. sing-box сам создаёт utun-интерфейс и маршруты
/// (auto_route), поэтому NetworkExtension и платный Apple Developer
/// аккаунт не нужны — так же работают Clash Verge / v2rayN на macOS.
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
        if let handle = try? FileHandle(forWritingTo: logURL) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? FileManager.default.createDirectory(
                at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: logURL.path, contents: data)
        }
    }
}

let listener = NSXPCListener(machServiceName: kWispHelperMachService)
let delegate = HelperDelegate()
listener.delegate = delegate
HelperLog.write("helper запущен (uid=\(getuid()))")
listener.resume()
RunLoop.main.run()
