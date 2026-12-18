import CryptoKit
import Darwin
import Foundation
import SystemConfiguration

/// Persists verified outcomes by outbound tag and local network.
@MainActor
final class QualityHistoryStore {
    enum Outcome: String, Codable { case reachable, inconclusive, failed, stable }

    struct Sample: Codable {
        let date: Date
        let ping: Int?
        let seconds: Int?
    }

    struct Entry: Codable {
        static let defaultRating = 3

        var rating = Self.defaultRating
        var checkedAt = Date.distantPast
        var outcome: Outcome?
        var samples: [Sample]?

        mutating func add(_ date: Date, _ ping: Int?, seconds: Int? = nil) {
            samples = Array(((samples ?? []) + [Sample(date: date, ping: ping, seconds: seconds)]).suffix(64))
        }

        func recent(_ now: Date) -> [Sample] {
            (samples ?? []).filter { (0..<604800).contains(now.timeIntervalSince($0.date)) }
        }

        func score(_ mode: String, now: Date) -> Double {
            let data = recent(now)
            guard !data.isEmpty else { return 0.5 }
            let weights: [Double]
            switch mode {
            case "speed": weights = [20, 5, 65, 10]
            case "stability": weights = [40, 40, 5, 15]
            default: weights = [30, 25, 20, 10]
            }
            var sum = 0.0, total = 0.0
            var previous: Int?
            for sample in data {
                let age = exp(-now.timeIntervalSince(sample.date) / 172800)
                func add(_ index: Int, _ quality: Double) {
                    sum += weights[index] * age * quality
                    total += weights[index] * age
                }
                add(0, sample.ping == nil ? 0 : 1)
                if let seconds = sample.seconds { add(1, min(1, Double(seconds) / 600)) }
                if let ping = sample.ping {
                    add(2, 100 / (100 + Double(ping)))
                    if let previous { add(3, 30 / (30 + Double(abs(previous - ping)))) }
                    previous = ping
                } else { previous = nil }
            }
            return (sum + 15) / (total + 30)
        }
    }

    private struct Store: Codable {
        var networks: [String: [String: Entry]] = [:]
        var lastRewardedSession: String?
    }

    static let shared = QualityHistoryStore(
        directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Wisp", isDirectory: true)
    )

    private let file: URL
    private var store = Store()

    init(directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        file = directory.appendingPathComponent("point-ratings.json")
        hardenStoragePermissions(directory: directory, file: file)
        if storageIsPrivate(file: file), let data = try? Data(contentsOf: file),
           let saved = try? JSONDecoder().decode(Store.self, from: data) {
            store = saved
        }
    }

    func ordered(_ tags: [String], on network: String?, mode: String = "auto", preferred: String? = nil) -> [String] {
        let entries = network.flatMap { store.networks[$0] } ?? [:]
        let now = Date()
        let scores = entries.mapValues { $0.score(mode, now: now) }
        func priority(_ tag: String) -> Int {
            if let last = entries[tag]?.samples?.last, last.ping == nil,
               (0..<300).contains(now.timeIntervalSince(last.date)) { return 2 }
            return mode == "auto" && tag == preferred ? 0 : 1
        }
        return tags.sorted { left, right in
            if priority(left) != priority(right) { return priority(left) < priority(right) }
            let a = scores[left] ?? 0.5, b = scores[right] ?? 0.5
            if a != b { return a > b }
            let lhs = entries[left] ?? Entry()
            let rhs = entries[right] ?? Entry()
            return (lhs.rating, lhs.checkedAt, left) < (rhs.rating, rhs.checkedAt, right)
        }
    }

    func record(_ tag: String, outcome: Outcome, ping: Int? = nil, seconds: Int? = nil, on network: String, at now: Date = Date()) {
        var entry = store.networks[network]?[tag] ?? Entry()
        entry.checkedAt = now
        entry.outcome = outcome
        if let ping { entry.add(now, ping, seconds: seconds) }
        store.networks[network, default: [:]][tag] = entry
        save()
    }

    func confirmFailures(_ failed: Set<String>, except tag: String, on network: String) {
        guard !failed.isEmpty else { return }
        for failedTag in failed where failedTag != tag {
            var entry = store.networks[network]?[failedTag] ?? Entry()
            entry.rating = min(5, entry.rating + 1)
            entry.outcome = .failed
            entry.add(Date(), nil, seconds: 0)
            store.networks[network, default: [:]][failedTag] = entry
        }
        save()
    }

    func recordBackgroundCheck(reachable: Set<String>, failed: Set<String>, delays: [String: Int] = [:], on network: String, at now: Date = Date()) {
        guard !reachable.isEmpty || !failed.isEmpty else { return }
        var entries = store.networks[network, default: [:]]
        for tag in reachable {
            var entry = entries[tag] ?? Entry()
            entry.checkedAt = now
            entry.outcome = .reachable
            if let ping = delays[tag] { entry.add(now, ping) }
            if entry.rating > Entry.defaultRating { entry.rating -= 1 }
            entries[tag] = entry
        }
        for tag in failed {
            var entry = entries[tag] ?? Entry()
            entry.checkedAt = now
            if reachable.isEmpty {
                entry.outcome = .inconclusive
            } else {
                entry.rating = min(5, entry.rating + 1)
                entry.outcome = .failed
                entry.add(now, nil, seconds: 0)
            }
            entries[tag] = entry
        }
        store.networks[network] = entries
        save()
    }

    func rewardStability(_ tag: String, on network: String, session: String, at now: Date = Date()) {
        var entry = store.networks[network]?[tag] ?? Entry()
        entry.checkedAt = now
        if store.lastRewardedSession != session {
            entry.rating = max(1, entry.rating - 1)
            entry.outcome = .stable
            store.lastRewardedSession = session
        }
        store.networks[network, default: [:]][tag] = entry
        save()
    }

    func reset() {
        store = Store()
        save()
    }

    func summary(_ tag: String) -> String? {
        guard let key = Self.networkKey(), let data = store.networks[key]?[tag]?.recent(Date()), data.count >= 5 else { return nil }
        return "Успешные проверки за 7 дней: \(data.filter { $0.ping != nil }.count * 100 / data.count)% из \(data.count)"
    }

    static func networkKey() -> String? {
        // The global primary service identifies the underlying Wi-Fi, Ethernet,
        // or mobile service on macOS, separately from Wisp's utun interface.
        for family in ["IPv4", "IPv6"] {
            guard let primary = SCDynamicStoreCopyValue(nil, "State:/Network/Global/\(family)" as CFString) as? [String: Any],
                  let service = primary["PrimaryService"] as? String,
                  let interface = primary["PrimaryInterface"] as? String,
                  !interface.hasPrefix("utun") else { continue }
            let router = primary["Router"] as? String ?? ""
            return opaqueKey("\(service)|\(interface)|\(router)")
        }
        return nil
    }

    static func opaqueKey(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func save() {
        guard storageIsPrivate(file: file), let data = try? JSONEncoder().encode(store) else { return }
        try? data.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    private func hardenStoragePermissions(directory: URL, file: URL) {
        guard isOwnedDirectory(directory.path, requirePrivateMode: false) else { return }
        _ = chmod(directory.path, 0o700)
        var info = stat()
        if lstat(file.path, &info) == 0, info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFREG {
            _ = chmod(file.path, 0o600)
        }
    }

    private func storageIsPrivate(file: URL) -> Bool {
        guard isOwnedDirectory(file.deletingLastPathComponent().path) else { return false }
        var info = stat()
        let result = lstat(file.path, &info)
        if result != 0 && errno == ENOENT { return true }
        return result == 0 && info.st_uid == getuid()
            && info.st_mode & S_IFMT == S_IFREG
            && info.st_mode & 0o077 == 0
    }

    private func isOwnedDirectory(_ path: String, requirePrivateMode: Bool = true) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_uid == getuid(),
              info.st_mode & S_IFMT == S_IFDIR else { return false }
        return !requirePrivateMode || info.st_mode & 0o077 == 0
    }
}
