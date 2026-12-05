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

    init(stats: ClashMonitor, history: QualityHistoryStore, networkKey: @escaping () -> String?,
         stabilityWindow: Duration = .seconds(60)) {
        self.stats = stats
        self.history = history
        self.networkKey = networkKey
        self.stabilityWindow = stabilityWindow
    }

    func reset() { phase = nil }

    func run(token: String, interval: Duration, keepCurrent: Bool = false, onHealth: (Bool) -> Void) async {
        let session = QualityHistoryStore.opaqueKey(token)
        var network = networkKey()
        var pass: Pass?
        var working: WorkingPoint?
        var rewarded = false
        var resumeCurrent = keepCurrent
        phase = .preparing

        while !Task.isCancelled {
            let route = await stats.route()
            guard !Task.isCancelled else { return }

            let currentNetwork = networkKey()
            if currentNetwork != network {
                // A network change breaks the stability window and invalidates unconfirmed failures.
                network = currentNetwork
                working = nil
                pass = nil
            }

            guard let route else {
                working = nil
                phase = .preparing
                onHealth(false)
                try? await Task.sleep(for: .seconds(1))
                continue
            }
            if working?.tag != route.active { working = nil }

            let ranked = !route.selectable.isEmpty
            if pass == nil, ranked {
                var tags = history.ordered(route.selectable, on: network)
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

            var result = await stats.probe(tag)
            guard !Task.isCancelled else { return }
            guard network == networkKey() else { continue }
            if result == .failed {
                // A failed observation breaks the continuous stability window even if the retry succeeds.
                working = nil
                if case .candidate(let tag, let index, let total, _) = phase {
                    phase = .candidate(tag: tag, index: index, total: total, retrying: true)
                } else {
                    phase = .verifying(tag: tag, retrying: true)
                }
                onHealth(false)
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                guard network == networkKey() else { continue }
                result = await stats.probe(tag)
                guard !Task.isCancelled else { return }
                guard network == networkKey() else { continue }
            }

            if case .reachable = result {
                let now = ContinuousClock.now
                if let network {
                    history.record(tag, outcome: .reachable, on: network)
                    // Another point working on this same network is evidence for the failed outbounds.
                    history.confirmFailures(pass?.failed ?? [], except: tag, on: network)
                }
                pass?.failed.removeAll()
                if working == nil {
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
                try? await Task.sleep(for: interval)
                continue
            }

            working = nil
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
}
