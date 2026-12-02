import Foundation
import Security
import Darwin
import SystemConfiguration

/// Accept only the Wisp executable installed in the same app bundle as this
/// helper. Stable release packages install the bundle root-owned, so an
/// unprivileged process cannot replace either side of this XPC relationship.
/// Debug builds relax the ownership check for local development only.
enum ClientValidator {
    static func isAllowed(_ connection: NSXPCConnection) -> Bool {
        let installedAppExecutable = "/Applications/Wisp.app/Contents/MacOS/Wisp"
        let pid = connection.processIdentifier
        guard pid > 0,
              connection.effectiveUserIdentifier == consoleUserID(),
              let executablePath = executablePath(for: pid),
              canonicalPath(executablePath) == installedAppExecutable,
              expectedClientExecutable == installedAppExecutable,
              bundleIsProtectedForRelease else { return false }

        let attrs = [kSecGuestAttributePid: NSNumber(value: Int(pid))] as CFDictionary
        var clientCode: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, attrs, [], &clientCode) == errSecSuccess,
              let clientCode else { return false }

        var helperCode: SecCode?
        guard SecCodeCopySelf([], &helperCode) == errSecSuccess,
              let helperCode,
              isValid(helperCode, identifier: kWispHelperBundleId),
              isValid(clientCode, identifier: kWispAppBundleId) else { return false }
        return true
    }

    private static var expectedClientExecutable: String {
        appBundle.appendingPathComponent("Contents/MacOS/Wisp").path
    }

    private static var appBundle: URL {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        var size = UInt32(buffer.count)
        _ = _NSGetExecutablePath(&buffer, &size)
        let helper = URL(fileURLWithPath: String(cString: buffer)).resolvingSymlinksInPath()
        return helper.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
    }

    private static var bundleIsProtectedForRelease: Bool {
        #if DEBUG
        return true
        #else
        let contents = appBundle.appendingPathComponent("Contents", isDirectory: true)
        let launchServices = contents.appendingPathComponent("Library/LaunchServices", isDirectory: true)
        let protectedDirectories = [appBundle, contents,
                                    contents.appendingPathComponent("MacOS", isDirectory: true),
                                    contents.appendingPathComponent("Library", isDirectory: true),
                                    launchServices]
        let protectedExecutables = [
            appBundle.appendingPathComponent("Contents/MacOS/Wisp"),
            launchServices.appendingPathComponent("com.denisdudyrew.wisp.helper"),
            launchServices.appendingPathComponent("sing-box"),
        ]
        return protectedDirectories.allSatisfy { isRootOwnedAndNotWritable(at: $0.path, directory: true) }
            && protectedExecutables.allSatisfy { isRootOwnedAndNotWritable(at: $0.path, directory: false) }
        #endif
    }

    private static func isRootOwnedAndNotWritable(at path: String, directory: Bool) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0,
              info.st_uid == 0,
              info.st_mode & (S_IWGRP | S_IWOTH) == 0 else { return false }
        let fileType = info.st_mode & S_IFMT
        return directory ? fileType == S_IFDIR : fileType == S_IFREG
    }

    private static func isValid(_ code: SecCode, identifier: String) -> Bool {
        var requirement: SecRequirement?
        let text = "identifier \"\(identifier)\"" as CFString
        guard SecRequirementCreateWithString(text, [], &requirement) == errSecSuccess,
              let requirement else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }

    private static func canonicalPath(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
    }

    private static func executablePath(for pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }

    private static func consoleUserID() -> uid_t {
        var uid: uid_t = uid_t.max
        guard SCDynamicStoreCopyConsoleUser(nil, &uid, nil) != nil else { return uid_t.max }
        return uid
    }
}
