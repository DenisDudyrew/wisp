import Foundation
import Security

/// Проверка, что XPC-клиент — это приложение Wisp, а не произвольный процесс.
///
/// MVP: проверяем bundle identifier по designated requirement. Ad-hoc подпись
/// не привязана к сертификату, поэтому любой бинарь с тем же identifier пройдёт
/// проверку — осознанный компромисс для неподписанной open-source раздачи.
/// При переходе на Developer ID добавить в requirement `anchor apple generic`
/// и `certificate leaf[subject.OU] = TEAMID`.
enum ClientValidator {
    static func isAllowed(_ connection: NSXPCConnection) -> Bool {
        var token = connection.auditToken
        let attrs = [kSecGuestAttributeAudit: NSData(bytes: &token, length: MemoryLayout<audit_token_t>.size)] as CFDictionary
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, attrs, [], &code) == errSecSuccess, let code else {
            return false
        }
        var requirement: SecRequirement?
        let text = "identifier \"\(kWispAppBundleId)\"" as CFString
        guard SecRequirementCreateWithString(text, [], &requirement) == errSecSuccess, let requirement else {
            return false
        }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }
}
