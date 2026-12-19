import Combine
import Foundation

/// Runs one ranked search at a time for the lifetime of an active tunnel.
@MainActor
final class SmartEngine: ObservableObject {
    enum Phase: Equatable {
        case preparing
        case candidate(tag: String, index: Int, total: Int, retrying: Bool)
        case verifying(tag: String, retrying: Bool)
        case waiting

        var tag: String? {
            switch self {
            case .candidate(let tag, _, _, _), .verifying(let tag, _): tag
            case .preparing, .waiting: nil
            }
        }
    }

    private struct Pass {
        let tags: [String]
        var next = 0
        var failed: Set<String> = []
    }

    private struct WorkingPoint {
        let tag: String
        let since: ContinuousClock.Instant
        var successes = 1
    }

    @Published private(set) var phase: Phase?

    private let stats: ClashMonitor
    private let history: QualityHistoryStore
    private let networkKey: () -> String?
    private let stabilityWindow: Duration
    private let now: () -> ContinuousClock.Instant
    private static let backgroundInterval: Duration = .seconds(6 * 60 * 60)

    init(stats: ClashMonitor, history: QualityHistoryStore, networkKey: @escaping () -> String?,
         stabilityWindow: Duration = .seconds(60), now: @escaping () -> ContinuousClock.Instant = { .now }) {
        self.stats = stats
        self.history = history
        self.networkKey = networkKey
        self.stabilityWindow = stabilityWindow
        self.now = now
    }

    private(set) var reason = ""
    func reset() { phase = nil }

    func run(token: String, interval: Duration, keepCurrent: Bool = false, mode: String = "auto", onHealth: (Bool) -> Void) async {
        let session = QualityHistoryStore.opaqueKey(token)
        var network = networkKey()
        var pass: Pass?
        var working: WorkingPoint?
        var rewarded = false
        var resumeCurrent = keepCurrent
        var nextBackgroundCheck = now() + Self.backgroundInterval
        var backgroundCheck: Task<Void, Never>?
        var isCheckingPoints = false
        defer { backgroundCheck?.cancel() }
        phase = .preparing

        while !Task.isCancelled {
            let route = await stats.route()
            guard !Task.isCancelled else { return }

            let currentNetwork = networkKey()
            if currentNetwork != network {
                // A network change breaks the stability window and invalidates unconfirmed failures.
                backgroundCheck?.cancel()
                network = currentNetwork
                working = nil
                pass = nil
            }

            guard let route else {
                backgroundCheck?.cancel()
                working = nil
                phase = .preparing
                onHealth(false)
                try? await Task.sleep(for: .seconds(1))
                continue
            }
            if let workingTag = working?.tag, workingTag != route.active {
                backgroundCheck?.cancel()
                working = nil
            }

            let ranked = !route.selectable.isEmpty
            if pass == nil, ranked {
                var tags = history.ordered(route.selectable, on: network, mode: mode, preferred: UserDefaults.standard.string(forKey: "autoPreferred"))
                if resumeCurrent, let index = tags.firstIndex(of: route.active) {
                    tags.remove(at: index)
                    tags.insert(route.active, at: 0)
                }
                pass = Pass(tags: tags)
            }
            resumeCurrent = false

            let tag: String
            if working != nil || !ranked {
                tag = route.active
                if working == nil { phase = .verifying(tag: tag, retrying: false) }
            } else if let current = pass, current.next < current.tags.count {
                tag = current.tags[current.next]
                pass?.next += 1
                phase = .candidate(tag: tag, index: current.next + 1, total: current.tags.count, retrying: false)
                if route.active != tag {
                    let switched = await stats.select(tag)
                    guard !Task.isCancelled else { return }
                    if !switched {
                        // Skip this candidate for the current pass without penalizing its rating.
                        onHealth(false)
                        continue
                    }
                }
            } else {
                phase = .waiting
                onHealth(false)
                try? await Task.sleep(for: .seconds(5))
                pass = nil
                continue
            }

            let wasWorking = working != nil
            var result = await stats.probe(tag)
            guard !Task.isCancelled else { return }
            guard network == networkKey() else {
                backgroundCheck?.cancel()
                continue
            }
            if result == .failed {
                // A failed observation breaks the continuous stability window even if the retry succeeds.
                backgroundCheck?.cancel()
                working = nil
                if case .candidate(let tag, let index, let total, _) = phase {
                    phase = .candidate(tag: tag, index: index, total: total, retrying: true)
                } else {
                    phase = .verifying(tag: tag, retrying: true)
                }
                if !wasWorking { onHealth(false) }
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                guard network == networkKey() else { continue }
                result = await stats.probe(tag)
                guard !Task.isCancelled else { return }
                guard network == networkKey() else { continue }
            }

            if case .reachable(let ping) = result {
                let now = ContinuousClock.now
                if let network {
                    history.record(tag, outcome: .reachable, ping: ping,
                                   seconds: working.map { Int($0.since.duration(to: now).components.seconds) }, on: network)
                    // Another point working on this same network is evidence for the failed outbounds.
                    history.confirmFailures(pass?.failed ?? [], except: tag, on: network)
                }
                pass?.failed.removeAll()
                if working == nil {
                    switch mode {
                    case "manual": reason = "Выбрана вручную"
                    case "speed": reason = "Скорость · приоритет низкого пинга"
                    case "stability": reason = "Стабильность · приоритет долгих сессий"
                    default: reason = tag == UserDefaults.standard.string(forKey: "autoPreferred")
                        ? "Авто · предпочтительная точка" : "Авто · баланс пинга и надёжности"
                    }
                    if (pass?.next ?? 0) > 1 { reason += " · после повторной проверки других точек" }
                    reason += " · при выборе \(ping) мс"
                    working = WorkingPoint(tag: tag, since: now)
                } else {
                    working?.successes += 1
                }
                if !rewarded, let network, let working, working.successes >= 2,
                   working.since.duration(to: now) >= stabilityWindow {
                    history.rewardStability(tag, on: network, session: session)
                    rewarded = true
                }
                phase = nil
                onHealth(true)
                let checkTime = self.now()
                if !Task.isCancelled, !isCheckingPoints, checkTime >= nextBackgroundCheck,
                   let network, !route.isLegacyAutomatic, !route.points.isEmpty {
                    nextBackgroundCheck = checkTime + Self.backgroundInterval
                    isCheckingPoints = true
                    backgroundCheck = Task {
                        defer { isCheckingPoints = false }
                        await checkPoints(route.points, on: network, token: token)
                    }
                }
                try? await Task.sleep(for: interval)
                continue
            }

            backgroundCheck?.cancel()
            working = nil
            if wasWorking, ranked, result == .unavailable {
                // A local API timeout is not evidence that the exit failed.
                // Recheck this route before attempting a different one.
                pass = nil
                resumeCurrent = true
            } else if wasWorking, ranked {
                onHealth(false)
                // Include changes to the rating made since the last search.
                pass = Pass(tags: history.ordered(route.selectable.filter { $0 != tag }, on: network, mode: mode, preferred: UserDefaults.standard.string(forKey: "autoPreferred")))
            }
            if result == .failed {
                if let network { history.record(tag, outcome: .inconclusive, on: network) }
                pass?.failed.insert(tag)
            }
            if !ranked || result == .unavailable {
                phase = nil
                onHealth(false)
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    // Refill each slot immediately, without waiting for the slowest peer in a batch.
    static func scan<Point>(_ points: [Point], limit: Int, valid: () -> Bool,
                            probe: @escaping @MainActor (Point) async -> ClashMonitor.Probe,
                            record: (Point, ClashMonitor.Probe) -> Void) async {
        guard !Task.isCancelled, valid() else { return }
        await withTaskGroup(of: (Int, ClashMonitor.Probe).self) { group in
            var next = 0
            func enqueue() {
                guard next < points.count else { return }
                let index = next
                next += 1
                group.addTask { (index, await probe(points[index])) }
            }
            for _ in 0..<min(limit, points.count) { enqueue() }
            for await (index, result) in group {
                guard !Task.isCancelled, valid() else {
                    group.cancelAll()
                    return
                }
                record(points[index], result)
                enqueue()
            }
        }
    }

    private func checkPoints(_ points: [String], on network: String, token: String) async {
        let tags = Set(points).sorted()
        let parallelism = 4
        var delays = [String: Int]()
        var reachable = Set<String>()
        var failed = Set<String>()
        await Self.scan(tags, limit: parallelism, valid: {
            self.isBackgroundCheckCurrent(on: network, token: token)
        }, probe: { tag in
            await self.checkPoint(tag, on: network, token: token)
        }) { tag, result in
            stats.recordBackgroundProbe(result, for: tag)
            switch result {
            case .reachable(let ping): reachable.insert(tag); delays[tag] = ping
            case .failed: failed.insert(tag)
            case .unavailable: break
            }
        }
        guard isBackgroundCheckCurrent(on: network, token: token) else { return }
        history.recordBackgroundCheck(reachable: reachable, failed: failed, delays: delays, on: network)
    }

    private func checkPoint(_ tag: String, on network: String, token: String) async -> ClashMonitor.Probe {
        let isCurrent = { self.isBackgroundCheckCurrent(on: network, token: token) }
        let result = await stats.probeOutbound(tag, while: isCurrent)
        guard result == .failed else { return result }
        return await stats.probeOutbound(tag, while: isCurrent)
    }

    private func isBackgroundCheckCurrent(on network: String, token: String) -> Bool {
        stats.isCurrent(token) && networkKey() == network
    }
}
