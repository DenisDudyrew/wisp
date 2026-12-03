import Foundation

/// Живые метрики из Clash API sing-box, запущенного privileged helper'ом
/// (127.0.0.1:19090, с одноразовым токеном). WebSocket /traffic даёт байты/сек,
/// /proxies — задержку активного outbound.
@MainActor
final class ClashMonitor: ObservableObject {
    @Published private(set) var downMbps: Double?
    @Published private(set) var upMbps: Double?
    @Published private(set) var activeDelayMs: Int?
    /// Тег фактически активного outbound (поле `now` группы wisp-auto).
    /// Может отличаться от выбранного в UI: группу переключает сам sing-box.
    @Published private(set) var activeTag: String?

    private let base = "127.0.0.1:19090"
    private var webSocketTask: URLSessionWebSocketTask?
    private var pollTask: Task<Void, Never>?
    private var running = false
    private var secret: String?
    private var automaticGroup = false

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        return URLSession(configuration: config)
    }()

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
        automaticGroup = false
    }

    // MARK: - Проверка активного маршрута

    /// The delay endpoint dials through the configured outbound. A normal
    /// URLSession request could pass through a user's direct routing rule.
    func checkActiveOutbound() async -> Bool {
        guard let secret, let proxies = await fetchProxies(),
              let tag = proxies["GLOBAL"]?["now"] as? String,
              tag != "direct", tag != "block", proxies[tag] != nil,
              let url = URL(string: "http://\(base)/proxies/\(tag)/delay?timeout=5000") else { return false }
        var request = URLRequest(url: url)
        request.timeoutInterval = 7
        request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
        do {
            let (_, response) = try await session.data(for: request)
            return self.secret == secret && (response as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }

    func forceGroupRecheck() async {
        guard automaticGroup, let secret,
              let url = URL(string: "http://\(base)/group/wisp-auto/delay?timeout=15000") else { return }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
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
              let finalTag = proxies["GLOBAL"]?["now"] as? String else { return }
        let tag = (proxies[finalTag]?["now"] as? String) ?? finalTag
        activeTag = tag.isEmpty ? nil : tag
        let history = proxies[tag]?["history"] as? [[String: Any]]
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
            automaticGroup = proxies["GLOBAL"]?["now"] as? String == "wisp-auto"
            return proxies
        } catch {
            return nil
        }
    }
}
