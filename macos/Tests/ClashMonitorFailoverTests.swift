import Foundation

private final class ClashStub: URLProtocol, @unchecked Sendable {
    struct State {
        var active = "a"
        var members = ["a", "b", "c"]
        var points: [String]?
        var legacyAutomatic = false
        var down: Set<String> = []
        var unavailable: Set<String> = []
        var slow: Set<String> = []
        var slowPrimary = false
        var cloudflareOnly: Set<String> = []
        var rejectedSelections: Set<String> = []
        var selectionAttempts: [String] = []
        var checked: [String] = []
        var switched: [String] = []
        var latencyOnly = false
        var allowsBackgroundChecks = false
    }

    static let lock = NSLock()
    nonisolated(unsafe) static var state = State()
    private var delayedResponse: DispatchWorkItem?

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
                let group = Self.state.legacyAutomatic ? "wisp-auto" : "wisp-ranked"
                let final = Self.state.members.isEmpty ? Self.state.active : group
                let points = Self.state.points ?? Self.state.members + [Self.state.active]
                var proxies: [String: [String: Any]] = [
                    "GLOBAL": ["now": final, "all": points + [group]],
                    group: ["now": Self.state.active, "all": Self.state.members],
                ]
                for tag in points { proxies[tag] = [:] }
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
                precondition(Self.state.latencyOnly || Self.state.allowsBackgroundChecks || tag == Self.state.active,
                             "Traffic verification requires selecting the point first")
                let target = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                    .first(where: { $0.name == "url" })?.value
                let host = URL(string: target ?? "")?.host ?? "unknown"
                Self.state.checked.append("\(tag)/\(host)")
                if Self.state.unavailable.contains(tag) { return (500, Data()) }
                return Self.state.down.contains(tag) ? (504, Data()) : (200, Data(#"{"delay":42}"#.utf8))
            }
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        let send = { [weak self] in
            guard let self else { return }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if !body.isEmpty { client?.urlProtocol(self, didLoad: body) }
            client?.urlProtocolDidFinishLoading(self)
        }
        let path = url.pathComponents
        let stalled = path.count == 4 && url.absoluteString.contains("www.gstatic.com") &&
            Self.lock.withLock { Self.state.slowPrimary }
        if stalled || (path.count == 4 && Self.lock.withLock({ Self.state.slow.contains(path[2]) })) {
            let work = DispatchWorkItem(block: send)
            delayedResponse = work
            DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(stalled ? 1500 : 500), execute: work)
        } else {
            send()
        }
    }

    override func stopLoading() { delayedResponse?.cancel() }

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
        try await withEngine(.init(slowPrimary: true)) { _, stats, _, _ in
            let start = ContinuousClock.now
            let result = await stats.probe("a")
            let elapsed = start.duration(to: .now)
            print("Slow primary, fast backup:", elapsed)
            precondition(result == .reachable(42) && checks(of: "a") == 2 && elapsed < .seconds(1.4))
        }
        await boundedScan()
        try await localTimeout()
        try await transientFailure()
        try await manualFailure()
        try await rankedSearch()
        try await skipsRejectedSelection()
        try await reconnectAndResume()
        try await networkChangeDuringSearch()
        try await allDownAndCancel()
        try await manualAndStability()
        try await measuresInactivePointWithoutSwitching()
        try await schedulesBackgroundChecks()
        try await allPointsDownDuringBackgroundCheck()
        try await cancelsBackgroundCheckOnNetworkChange()
        try await cancelsBackgroundCheckOnFailover()
        try await usesBackgroundRatingForFailover()
        try await skipsBackgroundChecksInLegacyMode()
        print("Smart Engine failover and background checks passed")
    }

    private static func boundedScan() async {
        var running = 0
        var peak = 0
        var completed = Set<Int>()
        var firstFinished = false
        var refilled = false
        await SmartEngine.scan(Array(0..<300), limit: 4, valid: { true }, probe: { index in
            running += 1
            peak = max(peak, running)
            defer { running -= 1 }
            if index == 0 {
                try? await Task.sleep(for: .milliseconds(100))
                firstFinished = true
            } else if index >= 4 && !firstFinished {
                refilled = true
            }
            await Task.yield()
            return .reachable(index)
        }) { index, result in
            precondition(result == .reachable(index) && completed.insert(index).inserted)
        }
        precondition(peak <= 4 && running == 0 && refilled && completed.count == 300)

        var valid = true
        var recorded = 0
        await SmartEngine.scan(Array(0..<300), limit: 4, valid: { valid },
                               probe: { _ in .failed }) { _, _ in
            recorded += 1
            valid = false
        }
        precondition(recorded == 1)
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

    private static func localTimeout() async throws {
        try await withEngine(.init()) { engine, _, _, _ in
            var successes = 0
            let task = Task {
                await engine.run(token: "fixture", interval: .milliseconds(50)) { healthy in
                    if healthy { successes += 1 }
                    ClashStub.lock.withLock {
                        ClashStub.state.unavailable = healthy ? ["a"] : []
                    }
                }
            }
            defer { task.cancel() }
            await waitUntil { successes >= 2 }
            precondition(snapshot().selectionAttempts.isEmpty && checks(of: "a") >= 4)
        }
    }

    private static func transientFailure() async throws {
        try await withEngine(.init()) { engine, _, _, _ in
            var successes = 0
            let task = Task {
                await engine.run(token: "fixture", interval: .milliseconds(50)) { healthy in
                    precondition(healthy, "A single failed check must not mark a working tunnel down")
                    successes += 1
                    if successes == 1 { ClashStub.lock.withLock { ClashStub.state.down = ["a"] } }
                }
            }
            defer { task.cancel() }
            await waitUntil { engine.phase == .verifying(tag: "a", retrying: true) }
            ClashStub.lock.withLock { ClashStub.state.down = [] }
            await waitUntil { successes >= 2 }
            precondition(snapshot().selectionAttempts.isEmpty && engine.phase == nil)
        }
    }

    private static func manualFailure() async throws {
        try await withEngine(.init(members: [], points: ["a", "b"])) { engine, _, _, _ in
            var failed = false
            let task = Task {
                await engine.run(token: "fixture", interval: .milliseconds(50)) { healthy in
                    if healthy { ClashStub.lock.withLock { ClashStub.state.down = ["a"] } }
                    else { failed = true }
                }
            }
            defer { task.cancel() }
            await waitUntil { failed }
            precondition(checks(of: "a") == 5 && checks(of: "b") == 0)
            precondition(snapshot().selectionAttempts.isEmpty && engine.phase == nil)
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
            precondition(history.ordered(["a", "b", "c"], on: "wifi") == ["b", "c", "a"])
            for _ in 0..<6 {
                history.record("fast", outcome: .reachable, ping: 20, seconds: 10, on: "test")
                history.record("steady", outcome: .reachable, ping: 150, seconds: 800, on: "test")
            }
            let pair = ["steady", "fast"]
            precondition(history.ordered(pair, on: "test", mode: "speed").first == "fast")
            precondition(history.ordered(pair, on: "test", mode: "stability").first == "steady")
            precondition(history.ordered(pair, on: "test", preferred: "fast").first == "fast")
            history.confirmFailures(["fast"], except: "steady", on: "test")
            precondition(history.ordered(pair, on: "test", preferred: "fast").first == "steady")
            precondition(history.ordered(["a", "b", "c"], on: "mobile") == ["a", "b", "c"])
            let reloaded = QualityHistoryStore(directory: directory)
            precondition(reloaded.ordered(["a", "b", "c"], on: "wifi") == ["b", "c", "a"])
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

    private static func schedulesBackgroundChecks() async throws {
        let start = ContinuousClock.now
        var now = start
        let initial = ClashStub.State(members: [], points: ["a", "b", "b", "c", "d"], down: ["c"],
                                      unavailable: ["d"], allowsBackgroundChecks: true)
        try await withEngine(initial, now: { now }) { engine, _, history, directory in
            history.record("b", outcome: .reachable, on: "wifi")
            history.confirmFailures(["b"], except: "a", on: "wifi")
            history.confirmFailures(["b"], except: "a", on: "wifi")
            var heartbeats = 0
            let task = Task { await engine.run(token: "fixture", interval: .milliseconds(20)) { _ in heartbeats += 1 } }
            defer { task.cancel() }

            await waitUntil { heartbeats >= 1 }
            now = start + .seconds(21_599)
            await waitUntil { heartbeats >= 3 }
            precondition(checks(of: "b") == 0)
            now = start + .seconds(21_600)
            await waitUntil { rating("c", on: "wifi", in: directory) == 4 }
            precondition(rating("b", on: "wifi", in: directory) == 4)
            precondition(rating("d", on: "wifi", in: directory) == nil)
            precondition(checks(of: "b") == 1 && checks(of: "c") == 4)

            now = start + .seconds(43_199)
            let beforeDeadline = heartbeats
            await waitUntil { heartbeats >= beforeDeadline + 3 }
            precondition(checks(of: "b") == 1)
            now = start + .seconds(43_200)
            await waitUntil { rating("c", on: "wifi", in: directory) == 5 }
            let afterScan = heartbeats
            await waitUntil { heartbeats >= afterScan + 3 }
            precondition(checks(of: "b") == 2 && checks(of: "c") == 8)
            precondition(rating("b", on: "wifi", in: directory) == 3)
            precondition(snapshot().active == "a" && snapshot().selectionAttempts.isEmpty)
        }
    }

    private static func allPointsDownDuringBackgroundCheck() async throws {
        let start = ContinuousClock.now
        var now = start
        try await withEngine(.init(members: ["a", "b"], allowsBackgroundChecks: true), now: { now }) { engine, _, _, directory in
            let task = Task {
                await engine.run(token: "fixture", interval: .seconds(60)) { healthy in
                    precondition(healthy)
                    ClashStub.lock.withLock { ClashStub.state.down = ["a", "b"] }
                    now = start + .seconds(21_600)
                }
            }
            defer { task.cancel() }
            await waitUntil { rating("b", on: "wifi", in: directory) != nil }
            precondition(rating("a", on: "wifi", in: directory) == 3)
            precondition(rating("b", on: "wifi", in: directory) == 3)
            precondition(checks(of: "b") == 4 && snapshot().selectionAttempts.isEmpty)
        }
    }

    private static func cancelsBackgroundCheckOnNetworkChange() async throws {
        let start = ContinuousClock.now
        var now = start
        var network = "wifi"
        let initial = ClashStub.State(members: [], points: ["a", "b", "c"], slow: ["c"], allowsBackgroundChecks: true)
        try await withEngine(initial, networkKey: { network }, now: { now }) { engine, _, _, directory in
            let task = Task {
                await engine.run(token: "fixture", interval: .milliseconds(20)) { healthy in
                    precondition(healthy)
                    now = start + .seconds(21_600)
                }
            }
            defer { task.cancel() }
            await waitUntil { checks(of: "c") == 1 }
            network = "mobile"
            await waitUntil { rating("a", on: "mobile", in: directory) != nil }
            network = "wifi"
            try? await Task.sleep(for: .milliseconds(600))
            for tag in ["b", "c"] {
                precondition(rating(tag, on: "wifi", in: directory) == nil)
                precondition(rating(tag, on: "mobile", in: directory) == nil)
            }
            precondition(snapshot().selectionAttempts.isEmpty)
        }
    }

    private static func cancelsBackgroundCheckOnFailover() async throws {
        let start = ContinuousClock.now
        var now = start
        let initial = ClashStub.State(slow: ["c"], allowsBackgroundChecks: true)
        try await withEngine(initial, now: { now }) { engine, _, _, directory in
            var recovered = false
            let task = Task {
                await engine.run(token: "fixture", interval: .milliseconds(20)) { healthy in
                    now = start + .seconds(21_600)
                    recovered = healthy && snapshot().active == "b"
                }
            }
            defer { task.cancel() }
            await waitUntil { checks(of: "c") == 1 }
            ClashStub.lock.withLock { ClashStub.state.down.formUnion(["a"]) }
            await waitUntil { recovered }
            precondition(rating("c", on: "wifi", in: directory) == nil)
            precondition(snapshot().selectionAttempts == ["b"])
        }
    }

    private static func usesBackgroundRatingForFailover() async throws {
        let start = ContinuousClock.now
        var now = start
        try await withEngine(.init(down: ["c"], allowsBackgroundChecks: true), now: { now }) { engine, _, history, directory in
            history.record("b", outcome: .reachable, on: "wifi")
            history.confirmFailures(["b"], except: "a", on: "wifi")
            let task = Task {
                await engine.run(token: "fixture", interval: .milliseconds(20)) { _ in now = start + .seconds(21_600) }
            }
            defer { task.cancel() }
            await waitUntil { rating("c", on: "wifi", in: directory) == 4 }
            precondition(rating("b", on: "wifi", in: directory) == 3)
            ClashStub.lock.withLock { ClashStub.state.down.formUnion(["a"]) }
            await waitUntil { snapshot().active == "b" && checks(of: "b") >= 2 }
            precondition(snapshot().selectionAttempts == ["b"])
        }
    }

    private static func skipsBackgroundChecksInLegacyMode() async throws {
        let start = ContinuousClock.now
        var now = start
        try await withEngine(.init(legacyAutomatic: true), now: { now }) { engine, _, _, _ in
            var heartbeats = 0
            let task = Task {
                await engine.run(token: "fixture", interval: .milliseconds(20)) { healthy in
                    precondition(healthy)
                    now = start + .seconds(21_600)
                    heartbeats += 1
                }
            }
            defer { task.cancel() }
            await waitUntil { heartbeats >= 3 }
            precondition(checks(of: "a") >= 3 && checks(of: "b") == 0 && checks(of: "c") == 0)
        }
    }

    private static func withEngine(
        _ initial: ClashStub.State, networkKey: @escaping () -> String? = { "wifi" },
        stabilityWindow: Duration = .seconds(60), now: @escaping () -> ContinuousClock.Instant = { .now },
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
        let engine = SmartEngine(stats: stats, history: history, networkKey: networkKey,
                                 stabilityWindow: stabilityWindow, now: now)
        stats.start(secret: "fixture")
        defer { stats.stop() }
        await body(engine, stats, history, directory)
    }

    private static func snapshot() -> ClashStub.State { ClashStub.lock.withLock { ClashStub.state } }

    private static func checks(of tag: String) -> Int { snapshot().checked.filter { $0.hasPrefix("\(tag)/") }.count }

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
