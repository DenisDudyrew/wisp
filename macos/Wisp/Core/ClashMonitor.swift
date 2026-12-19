import Combine
import Foundation

/// Метрики и управление выходом через локальный Clash API sing-box.
@MainActor
final class ClashMonitor: ObservableObject {
    struct Route {
        let active: String
        let selectable: [String]
        let points: [String]
        let isLegacyAutomatic: Bool
    }

    enum Probe: Equatable {
        case reachable(Int)
        case failed
        case unavailable
    }

    @Published private(set) var downMbps: Double?
    @Published private(set) var upMbps: Double?
    @Published private(set) var activeTag: String?
    @Published private(set) var checkedAt: [String: Date] = [:]
    @Published private(set) var delays: [String: Int] = [:]

    private let base: URL
    private var webSocketTask: URLSessionWebSocketTask?
    private var running = false
    private var secret: String?
    private let session: URLSession
    private let trafficSession: URLSession

    // Distinct operators. HTTPS and the exact 204 response are required.
    private static let probeURLs = [
        URL(string: "https://www.gstatic.com/generate_204")!,
        URL(string: "https://cp.cloudflare.com/generate_204")!
    ]

    init(port: Int = 19090, sessionConfiguration: URLSessionConfiguration = .ephemeral,
         trafficConfiguration: URLSessionConfiguration = .ephemeral) {
        base = URL(string: "http://127.0.0.1:\(port)")!
        sessionConfiguration.connectionProxyDictionary = [:]
        session = URLSession(configuration: sessionConfiguration)
        trafficConfiguration.connectionProxyDictionary = [:]
        trafficConfiguration.timeoutIntervalForRequest = 4
        trafficConfiguration.timeoutIntervalForResource = 5
        trafficSession = URLSession(configuration: trafficConfiguration, delegate: NoRedirect(), delegateQueue: nil)
    }

    func start(secret: String) {
        guard !running else { return }
        self.secret = secret
        running = true
        openWebSocket(attempt: 0)
    }

    func stop() {
        running = false
        secret = nil
        webSocketTask?.cancel()
        webSocketTask = nil
        downMbps = nil
        upMbps = nil
        activeTag = nil
        delays = [:]
        checkedAt = [:]
    }

    func route() async -> Route? {
        guard let (data, status) = await request(base.appendingPathComponent("proxies")),
              status == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let proxies = root["proxies"] as? [String: [String: Any]],
              let final = proxies["GLOBAL"]?["now"] as? String else { return nil }

        let ranked = final == "wisp-ranked"
        // A running session from an earlier release may still use urltest.
        let group = ranked || final == "wisp-auto"
        let active = group ? proxies[final]?["now"] as? String : final
        guard let active, active != "direct", active != "block", proxies[active] != nil else { return nil }
        let members = ranked ? proxies[final]?["all"] as? [String] ?? [] : []
        let advertised = proxies["GLOBAL"]?["all"] as? [String] ?? members + [active]
        let points = advertised.filter { tag in
            guard tag != "GLOBAL", tag != "direct", tag != "block", let proxy = proxies[tag] else { return false }
            return proxy["all"] == nil
        }
        if activeTag != active { activeTag = active }
        return Route(active: active, selectable: members, points: points, isLegacyAutomatic: final == "wisp-auto")
    }

    func select(_ tag: String) async -> Bool {
        guard let body = try? JSONEncoder().encode(["name": tag]),
              let (_, status) = await request(base.appendingPathComponent("proxies/wisp-ranked"), body: body),
              status == 204 else { return false }
        if activeTag != tag { activeTag = tag }
        return true
    }

    func probe(_ tag: String) async -> Probe {
        guard let secret else { return .unavailable }
        // A slow check endpoint should not hold up an otherwise healthy tunnel.
        // Match the system and outbound checks for the same URL before accepting it.
        let result = await withTaskGroup(of: Probe?.self, returning: Probe.self) { group in
            group.addTask { await self.verify(tag, target: Self.probeURLs[0], token: secret) }
            group.addTask {
                try? await Task.sleep(for: .milliseconds(400))
                return nil
            }
            var startedBackup = false
            var uncertain = false
            var completed = 0
            for await answer in group {
                guard isCurrent(secret) else { group.cancelAll(); return .unavailable }
                if let answer {
                    if case .reachable = answer { group.cancelAll(); return answer }
                    if answer == .unavailable { uncertain = true }
                    completed += 1
                    if completed == Self.probeURLs.count { group.cancelAll(); break }
                }
                if !startedBackup {
                    startedBackup = true
                    group.addTask { await self.verify(tag, target: Self.probeURLs[1], token: secret) }
                }
            }
            return uncertain ? .unavailable : .failed
        }
        guard isCurrent(secret) else { return .unavailable }
        if result != .unavailable {
            checkedAt[tag] = Date()
            if case .reachable(let delay) = result {
                if delays[tag] != delay { delays[tag] = delay }
            } else {
                delays[tag] = nil
            }
        }
        return result
    }

    private func verify(_ tag: String, target: URL, token: String) async -> Probe {
        guard isCurrent(token) else { return .unavailable }
        async let systemReachable = checkTraffic(target)
        let outbound = await checkOutbound(tag, target: target)
        guard case .reachable = outbound else { return outbound }
        return await systemReachable ? outbound : .failed
    }

    func recordBackgroundProbe(_ result: Probe, for tag: String) {
        guard tag != activeTag else { return }
        switch result {
        case .reachable(let delay): delays[tag] = delay
        case .failed: delays[tag] = nil
        case .unavailable: return
        }
        checkedAt[tag] = Date()
    }

    func measureDelay(_ tag: String) async -> Int? {
        if case .reachable(let delay) = await probeOutbound(tag) { return delay }
        return nil
    }

    func probeOutbound(_ tag: String, while isValid: () -> Bool = { true }) async -> Probe {
        guard let secret else { return .unavailable }
        var uncertain = false
        for target in Self.probeURLs {
            guard isCurrent(secret), isValid() else { return .unavailable }
            let result = await checkOutbound(tag, target: target)
            guard isCurrent(secret), isValid() else { return .unavailable }
            if case .reachable = result { return result }
            if result == .unavailable { uncertain = true }
        }
        return uncertain ? .unavailable : .failed
    }

    private func checkTraffic(_ url: URL) async -> Bool {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "HEAD"
        guard let (_, response) = try? await trafficSession.data(for: request),
              response.url == url else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 204
    }

    private func checkOutbound(_ tag: String, target: URL) async -> Probe {
        var url = URLComponents(url: base.appendingPathComponent("proxies").appendingPathComponent(tag)
            .appendingPathComponent("delay"), resolvingAgainstBaseURL: false)!
        url.queryItems = [URLQueryItem(name: "url", value: target.absoluteString), URLQueryItem(name: "timeout", value: "4000")]
        guard let address = url.url, let (data, status) = await request(address, timeout: 5) else { return .unavailable }
        if status == 503 || status == 504 { return .failed }
        guard status == 200, let delay = try? JSONDecoder().decode([String: Int].self, from: data)["delay"],
              delay > 0 else { return .unavailable }
        return .reachable(delay)
    }

    func isCurrent(_ token: String) -> Bool { !Task.isCancelled && secret == token }

    private func request(_ url: URL, timeout: TimeInterval = 2, body: Data? = nil) async -> (Data, Int)? {
        guard let secret else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "PUT"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        guard let (data, response) = try? await session.data(for: request),
              isCurrent(secret), let response = response as? HTTPURLResponse else { return nil }
        return (data, response.statusCode)
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    // MARK: - WebSocket /traffic

    private func openWebSocket(attempt: Int) {
        guard running, let url = URL(string: "ws://\(base.host!):\(base.port!)/traffic") else { return }
        var request = URLRequest(url: url)
        if let secret { request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization") }
        let task = session.webSocketTask(with: request)
        webSocketTask = task
        task.resume()
        receive(task, attempt: attempt)
        // Проверяем, что соединение живое: если за 2с ни одного сообщения
        // и сокет уже закрыт — переподключаемся ниже в receive.
    }

    private func receive(_ task: URLSessionWebSocketTask, attempt: Int) {
        task.receive { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self, self.running, self.webSocketTask === task else { return }
                switch result {
                case .success(let message):
                    if case .string(let text) = message {
                        self.handleTraffic(text)
                    }
                    self.receive(task, attempt: attempt)
                case .failure:
                    self.scheduleReconnect(attempt: attempt)
                }
            }
        }
    }

    private func scheduleReconnect(attempt: Int) {
        guard running, let secret, attempt < 10 else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, self.secret == secret else { return }
            self.openWebSocket(attempt: attempt + 1)
        }
    }

    private func handleTraffic(_ text: String) {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if let up = json["up"] as? Double {
            upMbps = (up * 8 / 1_000_000 * 10).rounded() / 10
        }
        if let down = json["down"] as? Double {
            downMbps = (down * 8 / 1_000_000 * 10).rounded() / 10
        }
    }

}
