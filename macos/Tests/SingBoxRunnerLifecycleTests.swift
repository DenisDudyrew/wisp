import Foundation

// Keep the helper's runtime test entirely in a temporary directory.
enum HelperLog {
    static func write(_ message: String) {}
}

@main
enum SingBoxRunnerLifecycleTests {
    static func main() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("wisp-runner-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let executable = directory.appendingPathComponent("sing-box-stub")
        try """
            #!/bin/sh
            if /usr/bin/grep -q 'exit.example' "$3"; then
                exit 42
            fi
            exec /bin/sleep 15
            """.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        let owner = directory.appendingPathComponent("Wisp")
        try FileManager.default.createDirectory(at: owner, withIntermediateDirectories: false)
        var pid = getpid()
        weak var lease: NSObject?
        let runner = SingBoxRunner(workDir: directory, executableOverride: executable, appURL: owner, ownerPID: { pid }) { _ in
            let session = NSObject()
            lease = session
            return session
        }
        defer { runner.stopTunnel { _ in } }
        let config = directory.appendingPathComponent("active-config.json")
        let rejecting = SingBoxRunner(workDir: directory, executableOverride: executable, appURL: owner, ownerPID: { pid }) { _ in
            throw SingBoxRunner.HelperError.dnsUnavailable
        }
        do {
            _ = try start(rejecting, host: "first.example")
            throw Failure(message: "DNS activation failure must abort startup")
        } catch let error as Failure {
            try expect(error.message == SingBoxRunner.HelperError.dnsUnavailable.localizedDescription,
                       "DNS activation error must reach the client")
        }
        rejecting.status { precondition($0["running"] as? Bool == false) }
        try expect(!FileManager.default.fileExists(atPath: config.path), "Failed DNS setup must clean up")
        for mode in ["auto", "speed", "stability"] {
            _ = try start(runner, host: "first.example", mode: mode)
            try expect(lease != nil, "Running tunnel must own a DNS session")
            let root = try JSONSerialization.jsonObject(with: Data(contentsOf: config)) as? [String: Any]
            let route = root?["route"] as? [String: Any]
            try expect(route?["final"] as? String == "wisp-ranked", "\(mode) must start a ranked tunnel")
            try stop(runner)
            try expect(lease == nil, "Stopping must release DNS")
        }
        do {
            _ = try start(runner, host: "first.example", mode: "invalid")
            throw Failure(message: "An unknown XPC mode must be rejected")
        } catch let error as Failure {
            try expect(error.message == SingBoxRunner.HelperError.invalidConfig.localizedDescription,
                       "An unknown mode must fail input validation")
        }

        var token = try start(runner, host: "first.example")
        for _ in 0..<12 {
            try stop(runner)
            let nextToken = try start(runner, host: "next.example")
            try expect(nextToken != token, "A new start must have a new API token")
            token = nextToken
            Thread.sleep(forTimeInterval: 0.1)
            var status: NSDictionary = [:]
            runner.status { status = $0 }
            try expect(status["running"] as? Bool == true && status["apiToken"] as? String == token,
                       "A previous exit must not clear the running process or its token")
            try expect(FileManager.default.fileExists(atPath: config.path), "The current config must survive previous exits")
        }
        try stop(runner)
        try expect(!FileManager.default.fileExists(atPath: config.path), "A successful stop must remove the active config")

        _ = try start(runner, host: "exit.example")
        let deadline = ContinuousClock.now + .seconds(3)
        var status: NSDictionary = [:]
        repeat {
            runner.status { status = $0 }
            if status["running"] as? Bool == false { break }
            Thread.sleep(forTimeInterval: 0.025)
        } while ContinuousClock.now < deadline
        try expect(status["running"] as? Bool == false, "A crashed child must stop being reported as running")
        try expect(status["apiToken"] == nil, "A crashed child must lose its API token")
        try expect((status["lastError"] as? String)?.contains("42") == true, "Polling must preserve the exit code")
        try expect(!FileManager.default.fileExists(atPath: config.path), "A crash must remove the active config")
        try expect(lease == nil, "Child crash must release DNS")
        func expectCleanup() throws {
            let stopDeadline = ContinuousClock.now + .seconds(4)
            repeat {
                Thread.sleep(forTimeInterval: 0.05)
                runner.status { status = $0 }
            } while status["running"] as? Bool == true && ContinuousClock.now < stopDeadline
            try expect(status["running"] as? Bool == false && lease == nil, "Owner loss must release tunnel and DNS")
            try expect(!FileManager.default.fileExists(atPath: config.path), "Owner loss must unblock updates")
        }
        _ = try start(runner, host: "owner.example")
        try FileManager.default.moveItem(at: owner, to: directory.appendingPathComponent("Trash"))
        try expectCleanup()

        try FileManager.default.createDirectory(at: owner, withIntermediateDirectories: false)
        let client = Process()
        client.executableURL = URL(fileURLWithPath: "/bin/sleep")
        client.arguments = ["15"]
        try client.run()
        defer { if client.isRunning { client.terminate() } }
        pid = client.processIdentifier
        _ = try start(runner, host: "crash.example")
        client.terminate()
        client.waitUntilExit()
        try expectCleanup()
        print("SingBoxRunner lifecycle checks passed")
    }

    private static func start(_ runner: SingBoxRunner, host: String, mode: String = "manual") throws -> String {
        let uri = "socks5://\(host):1080"
        let uris = mode == "manual" ? [uri] : [uri, "socks5://other.example:1080"]
        var token: String?
        var error: String?
        runner.startTunnel(uris, selectedRawURI: uri, mode: mode, directDomains: [], proxyDomains: [],
                           routingMode: "all", allowLAN: false, region: "") {
            error = $0
            token = $2
        }
        guard error == nil, let token else { throw Failure(message: error ?? "Missing API token") }
        return token
    }

    private static func stop(_ runner: SingBoxRunner) throws {
        var error: String?
        runner.stopTunnel { error = $0 }
        try expect(error == nil, error ?? "Stop failed")
    }

    private static func expect(_ condition: Bool, _ message: String) throws {
        if !condition { throw Failure(message: message) }
    }

    private struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }
}
