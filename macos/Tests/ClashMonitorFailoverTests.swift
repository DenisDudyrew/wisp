import Foundation

private final class ClashStub: URLProtocol, @unchecked Sendable {
    struct State {
        var active = "a"
        var members = ["a", "b", "c"]
        var down: Set<String> = []
        var cloudflareOnly: Set<String> = []
        var rejectedSelections: Set<String> = []
        var selectionAttempts: [String] = []
        var checked: [String] = []
        var switched: [String] = []
        var latencyOnly = false
    }

    static let lock = NSLock()
    nonisolated(unsafe) static var state = State()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let (status, body): (Int, Data) = Self.lock.withLock {
            if url.host != "127.0.0.1" {
                precondition(!Self.state.latencyOnly, "A delay check must not probe system traffic")
                let active = Self.state.active
                let working = !Self.state.down.contains(active)
                let allowed = !Self.state.cloudflareOnly.contains(active) || url.host == "cp.cloudflare.com"
                return (working && allowed ? 204 : 503, Data())
            }

            precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
            switch url.path {
            case "/proxies":
                let final = Self.state.members.isEmpty ? Self.state.active : "wisp-ranked"
                var proxies: [String: [String: Any]] = [
                    "GLOBAL": ["now": final],
                    "wisp-ranked": ["now": Self.state.active, "all": Self.state.members],
                ]
                for tag in Self.state.members + [Self.state.active] { proxies[tag] = [:] }
                let body = try! JSONSerialization.data(withJSONObject: ["proxies": proxies])
                return (200, body)
            case "/proxies/wisp-ranked":
                precondition(request.httpMethod == "PUT")
                let body = try! JSONDecoder().decode([String: String].self, from: requestBody())
                let candidate = body["name"]!
                precondition(Self.state.members.contains(candidate))
                Self.state.selectionAttempts.append(candidate)
                guard !Self.state.rejectedSelections.contains(candidate) else { return (500, Data()) }
                Self.state.active = candidate
                Self.state.switched.append(candidate)
                return (204, Data())
            default:
                let path = url.pathComponents
                guard path.count == 4, path[3] == "delay" else { return (404, Data()) }
                let tag = path[2]
                precondition(Self.state.latencyOnly || tag == Self.state.active,
                             "Traffic verification requires selecting the point first")
                let target = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                    .first(where: { $0.name == "url" })?.value
                let host = URL(string: target ?? "")?.host ?? "unknown"
                Self.state.checked.append("\(tag)/\(host)")
                return Self.state.down.contains(tag) ? (504, Data()) : (200, Data(#"{"delay":42}"#.utf8))
            }
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !body.isEmpty { client?.urlProtocol(self, didLoad: body) }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private func requestBody() -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var buffer = [UInt8](repeating: 0, count: 256)
        var data = Data()
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { return data }
            data.append(contentsOf: buffer.prefix(count))
        }
    }
}

@MainActor
@main
enum ClashMonitorFailoverTests {
    static func main() async throws {
        try await rankedSearch()
        try await skipsRejectedSelection()
        try await reconnectAndResume()
        try await networkChangeDuringSearch()
        try await allDownAndCancel()
        try await manualAndStability()
        try await measuresInactivePointWithoutSwitching()
        print("Ranked Smart Engine checks passed")
    }

    private static func measuresInactivePointWithoutSwitching() async throws {
        try await withEngine(.init(latencyOnly: true)) { _, stats, _, _ in
            let delay = await stats.measureDelay("b")
            precondition(delay == 42)
            let state = snapshot()
            precondition(state.checked == ["b/www.gstatic.com"])
            precondition(state.active == "a" && state.selectionAttempts.isEmpty)
        }
    }

    private static func rankedSearch() async throws {
        try await withEngine(.init(active: "a", members: ["c", "b", "a"], down: ["a"], cloudflareOnly: ["b"])) { engine, _, history, directory in
            var healthy = false
            var phases: [SmartEngine.Phase] = []
            let progress = engine.$phase.compactMap { $0 }.sink { phases.append($0) }
            defer { progress.cancel() }
            let task = Task { await engine.run(token: "fixture", interval: .seconds(60)) { healthy = $0 } }
            defer { task.cancel() }
            await waitUntil { healthy }

            let state = snapshot()
            precondition(state.checked == ["a/www.gstatic.com", "a/cp.cloudflare.com", "a/www.gstatic.com",
                                           "a/cp.cloudflare.com", "b/www.gstatic.com", "b/cp.cloudflare.com"])
            precondition(state.switched == ["b"])
            precondition(phases == [.preparing, .candidate(tag: "a", index: 1, total: 3, retrying: false),
                                    .candidate(tag: "a", index: 1, total: 3, retrying: true),
                                    .candidate(tag: "b", index: 2, total: 3, retrying: false)])
            precondition(history.ordered(["a", "b", "c"], on: "wifi") == ["c", "b", "a"])
            precondition(history.ordered(["a", "b", "c"], on: "mobile") == ["a", "b", "c"])
            let reloaded = QualityHistoryStore(directory: directory)
            precondition(reloaded.ordered(["a", "b", "c"], on: "wifi") == ["c", "b", "a"])
            precondition(rating("a", on: "wifi", in: directory) == 4)
        }
    }

    private static func skipsRejectedSelection() async throws {
        try await withEngine(.init(down: ["a"], rejectedSelections: ["b"])) { engine, _, _, directory in
            var healthy = false
            let task = Task { await engine.run(token: "fixture", interval: .seconds(60)) { healthy = $0 } }
            defer { task.cancel() }
            await waitUntil { healthy }

            let state = snapshot()
            precondition(state.selectionAttempts == ["b", "c"])
            precondition(state.active == "c")
            precondition(rating("a", on: "wifi", in: directory) == 4)
            precondition(rating("b", on: "wifi", in: directory) == nil)
        }
    }

    private static func reconnectAndResume() async throws {
        try await withEngine(.init(active: "a")) { engine, _, _, directory in
            var recovered = false
            let task = Task {
                await engine.run(token: "fixture", interval: .milliseconds(50)) { healthy in
                    guard healthy else { return }
                    ClashStub.lock.withLock {
                        if ClashStub.state.active == "a" {
                            ClashStub.state.down = ["a"]
                        } else {
                            recovered = true
                        }
                    }
                }
            }
            defer { task.cancel() }
            await waitUntil { recovered }
            precondition(snapshot().switched == ["b"])
            precondition(rating("a", on: "wifi", in: directory) == 4)
        }
    }

    private static func networkChangeDuringSearch() async throws {
        var network = "wifi"
        try await withEngine(.init(down: ["a"]), networkKey: { network }) { engine, _, _, directory in
            var healthy = false
            let progress = engine.$phase.sink { phase in
                if case .candidate(tag: "b", index: _, total: _, retrying: false) = phase {
                    network = "mobile"
                    ClashStub.lock.withLock { ClashStub.state.down = [] }
                }
            }
            defer { progress.cancel() }
            let task = Task { await engine.run(token: "fixture", interval: .seconds(60)) { healthy = $0 } }
            defer { task.cancel() }
            await waitUntil { healthy }
            precondition(snapshot().switched == ["b", "a"])
            precondition(rating("a", on: "wifi", in: directory) == 3)
            precondition(rating("a", on: "mobile", in: directory) == 3)
        }
    }

    private static func allDownAndCancel() async throws {
        try await withEngine(.init(members: ["a", "b"], down: ["a", "b"])) { engine, stats, _, directory in
            let task = Task { await engine.run(token: "fixture", interval: .seconds(60)) { precondition(!$0) } }
            await waitUntil { engine.phase == .waiting }
            let checks = snapshot().checked
            task.cancel()
            stats.stop()
            engine.reset()
            await task.value
            precondition(engine.phase == nil && stats.activeTag == nil)
            precondition(snapshot().checked == checks)
            precondition(rating("a", on: "wifi", in: directory) == 3)
            precondition(rating("b", on: "wifi", in: directory) == 3)
        }
    }

    private static func manualAndStability() async throws {
        try await withEngine(.init(active: "manual", members: []), stabilityWindow: .zero) { engine, _, history, directory in
            var successes = 0
            let task = Task {
                await engine.run(token: "fixture", interval: .milliseconds(30)) { healthy in
                    if healthy {
                        successes += 1
                        if successes == 1 { precondition(rating("manual", on: "wifi", in: directory) == 3) }
                    }
                }
            }
            defer { task.cancel() }
            await waitUntil { successes >= 3 }
            precondition(snapshot().switched.isEmpty)
            precondition(rating("manual", on: "wifi", in: directory) == 2)

            let session = QualityHistoryStore.opaqueKey("fixture")
            history.rewardStability("manual", on: "wifi", session: session)
            precondition(rating("manual", on: "wifi", in: directory) == 2)
            history.rewardStability("manual", on: "wifi", session: "new session")
            history.rewardStability("manual", on: "wifi", session: "another session")
            precondition(rating("manual", on: "wifi", in: directory) == 1)
        }
    }

    private static func withEngine(
        _ initial: ClashStub.State, networkKey: @escaping () -> String? = { "wifi" },
        stabilityWindow: Duration = .seconds(60),
        _ body: (SmartEngine, ClashMonitor, QualityHistoryStore, URL) async -> Void
    ) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("wisp-ratings-\(UUID())")
        let history = QualityHistoryStore(directory: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        ClashStub.lock.withLock { ClashStub.state = initial }
        let local = URLSessionConfiguration.ephemeral
        local.protocolClasses = [ClashStub.self]
        let traffic = URLSessionConfiguration.ephemeral
        traffic.protocolClasses = [ClashStub.self]
        let stats = ClashMonitor(port: 1, sessionConfiguration: local, trafficConfiguration: traffic)
        let engine = SmartEngine(stats: stats, history: history, networkKey: networkKey, stabilityWindow: stabilityWindow)
        stats.start(secret: "fixture")
        defer { stats.stop() }
        await body(engine, stats, history, directory)
    }

    private static func snapshot() -> ClashStub.State { ClashStub.lock.withLock { ClashStub.state } }

    private static func waitUntil(_ done: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(6)
        while !done(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        precondition(done(), "Smart Engine did not reach expected state")
    }

    private static func rating(_ tag: String, on network: String, in directory: URL) -> Int? {
        let data = try? Data(contentsOf: directory.appendingPathComponent("point-ratings.json"))
        let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let networks = json?["networks"] as? [String: [String: [String: Any]]]
        return networks?[network]?[tag]?["rating"] as? Int
    }
}
