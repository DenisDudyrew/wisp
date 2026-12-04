import Foundation

private final class ClashStub: URLProtocol, @unchecked Sendable {
    enum Scenario {
        case cachedBackup
        case quickSearch
        case fullSearch
        case allDown
        case manual
        case systemProbeOnly
    }

    struct State {
        var scenario = Scenario.cachedBackup
        var selected = "primary"
        var groupTimeouts: [String] = []
    }

    static let lock = NSLock()
    nonisolated(unsafe) static var state = State()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let (status, body): (Int, Data) = Self.lock.withLock {
            let automatic = Self.state.scenario != .manual
            switch url.path {
            case "/proxies":
                let final = automatic ? "wisp-auto" : "primary"
                let proxies = [
                    "GLOBAL": ["now": final],
                    "wisp-auto": ["now": Self.state.selected],
                    "primary": [:],
                    "backup": [:],
                ]
                let body = try! JSONSerialization.data(withJSONObject: ["proxies": proxies])
                return (200, body)
            case "/proxies/primary/delay":
                if Self.state.scenario == .systemProbeOnly { return (200, Data()) }
                if Self.state.scenario == .cachedBackup { Self.state.selected = "backup" }
                return (504, Data())
            case "/proxies/backup/delay":
                return (200, Data())
            case "/group/wisp-auto/delay":
                if let timeout = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "timeout" })?.value {
                    Self.state.groupTimeouts.append(timeout)
                    if Self.state.scenario == .quickSearch || (Self.state.scenario == .fullSearch && timeout == "35000") {
                        Self.state.selected = "backup"
                    }
                }
                return (200, Data())
            default:
                return (404, Data())
            }
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !body.isEmpty { client?.urlProtocol(self, didLoad: body) }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@MainActor
@main
enum ClashMonitorFailoverTests {
    static func main() async {
        await check(.cachedBackup, expectedGroupTimeouts: [], recovers: true)
        await check(.quickSearch, expectedGroupTimeouts: ["6000"], recovers: true)
        await check(.fullSearch, expectedGroupTimeouts: ["6000", "35000"], recovers: true)
        await check(.allDown, expectedGroupTimeouts: ["6000", "35000"], recovers: false)
        await check(.manual, expectedGroupTimeouts: [], recovers: false)
        await check(.systemProbeOnly, expectedGroupTimeouts: [], recovers: false)
        print("ClashMonitor failover checks passed")
    }

    private static func check(
        _ scenario: ClashStub.Scenario, expectedGroupTimeouts: [String], recovers: Bool
    ) async {
        ClashStub.lock.withLock { ClashStub.state = .init(scenario: scenario) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ClashStub.self]
        let monitor = ClashMonitor(port: 1, sessionConfiguration: config)
        monitor.start(secret: "fixture")
        defer { monitor.stop() }
        var failedTags: [String] = []
        var searches = 0
        let result = await monitor.verifyTunnel(
            probeSystemTraffic: { scenario != .systemProbeOnly },
            onOutboundFailure: { failedTags.append($0) },
            onSearching: { searches += 1 }
        )
        precondition(result?.healthy == recovers, "Unexpected health for \(scenario)")
        precondition(result?.automatic == (scenario != .manual), "Unexpected route for \(scenario)")
        precondition(failedTags == (scenario == .systemProbeOnly ? [] : ["primary"]))
        precondition(searches == (recovers || scenario == .allDown ? 1 : 0))
        precondition(result?.searching == (scenario == .allDown))
        let timeouts = ClashStub.lock.withLock { ClashStub.state.groupTimeouts }
        precondition(timeouts == expectedGroupTimeouts, "Unexpected group checks for \(scenario): \(timeouts)")
    }
}
