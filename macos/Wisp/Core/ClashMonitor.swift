import Combine
import Foundation

/// Живые метрики из Clash API sing-box, запущенного privileged helper'ом
/// (127.0.0.1:19090, с одноразовым токеном). WebSocket /traffic даёт байты/сек,
/// /proxies — задержку активного outbound.
@MainActor
final class ClashMonitor: ObservableObject {
    struct ActiveRoute {
        let tag: String
        let hasAutomaticGroup: Bool

        init?(proxies: [String: [String: Any]]) {
            guard let finalTag = proxies["GLOBAL"]?["now"] as? String else { return nil }
            hasAutomaticGroup = finalTag == "wisp-auto"
            let tag = hasAutomaticGroup ? proxies[finalTag]?["now"] as? String : finalTag
            guard let tag, !tag.isEmpty, tag != "direct", tag != "block", proxies[tag] != nil else {
                return nil
            }
            self.tag = tag
        }
    }

    struct TunnelHealth {
        let healthy: Bool
        let automatic: Bool
        let searching: Bool
    }

    @Published private(set) var downMbps: Double?
    @Published private(set) var upMbps: Double?
    @Published private(set) var activeDelayMs: Int?
    /// Тег фактически активного outbound (поле `now` группы wisp-auto).
    /// Может отличаться от выбранного в UI: группу переключает сам sing-box.
    @Published private(set) var activeTag: String?

    private let base: String
    private var webSocketTask: URLSessionWebSocketTask?
    private var pollTask: Task<Void, Never>?
    private var running = false
    private var secret: String?

    private let session: URLSession

    init(port: Int = 19090, sessionConfiguration: URLSessionConfiguration = .ephemeral) {
        base = "127.0.0.1:\(port)"
        sessionConfiguration.connectionProxyDictionary = [:]
        session = URLSession(configuration: sessionConfiguration)
    }

    func start(secret: String?) {
        guard !running else { return }
        self.secret = secret
        running = true
        openWebSocket(attempt: 0)
        startDelayPolling()
    }

    func stop() {
        running = false
        webSocketTask?.cancel()
        webSocketTask = nil
        pollTask?.cancel()
        pollTask = nil
        downMbps = nil
        upMbps = nil
        activeDelayMs = nil
        activeTag = nil
        secret = nil
    }

    // MARK: - Проверка активного маршрута

    func verifyTunnel(
        probeSystemTraffic: () async -> Bool,
        onOutboundFailure: (String) -> Void,
        onSearching: () -> Void
    ) async -> TunnelHealth? {
        guard let secret else { return nil }
        func isCurrent() -> Bool { !Task.isCancelled && self.secret == secret }

        var probe = await probeTunnel(probeSystemTraffic)
        guard isCurrent() else { return nil }
        if !probe.healthy {
            if !probe.outboundHealthy, let route = probe.route {
                onOutboundFailure(route.tag)
            }
            if probe.outboundHealthy || probe.route?.hasAutomaticGroup != true {
                // Give a transient system or manual-route failure one retry.
                try? await Task.sleep(for: .seconds(2))
                guard isCurrent() else { return nil }
                probe = await probeTunnel(probeSystemTraffic)
                guard isCurrent() else { return nil }
            }
            if !probe.outboundHealthy, let failed = probe.route, failed.hasAutomaticGroup {
                onSearching()
                let selected = await activeRoute()
                guard isCurrent() else { return nil }
                if let selected, selected.tag != failed.tag {
                    // The single-outbound check already promoted a cached backup.
                    probe = await probeTunnel(probeSystemTraffic)
                    guard isCurrent() else { return nil }
                }
                if !probe.outboundHealthy {
                    let failedTag = probe.route?.tag ?? failed.tag
                    // Keep the successful samples even if some points are still timing out.
                    await forceGroupRecheck(timeoutMs: 6_000)
                    guard isCurrent() else { return nil }
                    let selected = await activeRoute()
                    guard isCurrent() else { return nil }
                    if let selected, selected.tag != failedTag {
                        probe = await probeTunnel(probeSystemTraffic)
                        guard isCurrent() else { return nil }
                    }
                    if !probe.outboundHealthy {
                        // Larger groups may need more than one batch of probes.
                        await forceGroupRecheck(timeoutMs: 35_000)
                        guard isCurrent() else { return nil }
                        probe = await probeTunnel(probeSystemTraffic)
                        guard isCurrent() else { return nil }
                    }
                }
            }
        }
        let automatic = probe.route?.hasAutomaticGroup == true
        return TunnelHealth(healthy: probe.healthy, automatic: automatic, searching: automatic && !probe.outboundHealthy)
    }

    private func probeTunnel(_ probeSystemTraffic: () async -> Bool) async
        -> (route: ActiveRoute?, outboundHealthy: Bool, healthy: Bool) {
        async let systemTrafficWorks = probeSystemTraffic()
        let outbound = await checkActiveOutbound()
        // Leaving scope cancels the concurrent system probe when the outbound is down.
        guard outbound.healthy else { return (outbound.route, false, false) }
        return (outbound.route, true, await systemTrafficWorks)
    }

    private func activeRoute() async -> ActiveRoute? {
        guard let proxies = await fetchProxies() else { return nil }
        return ActiveRoute(proxies: proxies)
    }

    /// Проверяем конкретную точку: Clash API обновляет её историю и выбор
    /// группы после пробы. Системный запрос может идти по правилу direct.
    private func checkActiveOutbound() async -> (route: ActiveRoute?, healthy: Bool) {
        guard let secret, let route = await activeRoute(),
              let url = URL(string: "http://\(base)/proxies/\(route.tag)/delay?timeout=5000") else {
            return (nil, false)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 7
        request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
        do {
            let (_, response) = try await session.data(for: request)
            guard self.secret == secret, !Task.isCancelled else { return (nil, false) }
            return (route, (response as? HTTPURLResponse)?.statusCode == 200)
        } catch {
            return (route, false)
        }
    }

    private func forceGroupRecheck(timeoutMs: Int) async {
        guard let secret,
              let url = URL(string: "http://\(base)/group/wisp-auto/delay?timeout=\(timeoutMs)") else { return }
        var request = URLRequest(url: url)
        request.timeoutInterval = TimeInterval(timeoutMs) / 1_000 + 5
        request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
        _ = try? await session.data(for: request)
    }

    // MARK: - WebSocket /traffic

    private func openWebSocket(attempt: Int) {
        guard running, let url = URL(string: "ws://\(base)/traffic") else { return }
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

    // MARK: - /proxies polling

    private func startDelayPolling() {
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.pollDelay()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func pollDelay() async {
        guard let proxies = await fetchProxies(),
              let route = ActiveRoute(proxies: proxies) else { return }
        activeTag = route.tag
        let history = proxies[route.tag]?["history"] as? [[String: Any]]
        activeDelayMs = history?.last?["delay"] as? Int
    }

    private func fetchProxies() async -> [String: [String: Any]]? {
        guard let secret, let url = URL(string: "http://\(base)/proxies") else { return nil }
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 3
            request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
            let (data, response) = try await session.data(for: request)
            guard !Task.isCancelled, self.secret == secret,
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let proxies = root["proxies"] as? [String: [String: Any]] else { return nil }
            return proxies
        } catch {
            return nil
        }
    }
}
