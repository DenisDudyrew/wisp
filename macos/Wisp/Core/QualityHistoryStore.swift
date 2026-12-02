import Foundation
import Darwin

/// Local, privacy-preserving quality history for Smart Engine.  It stores no
/// endpoints, credentials, or traffic metadata: only recent probe outcomes by
/// the opaque configuration ID.
final class QualityHistoryStore {
    struct Sample: Codable {
        let at: Date
        let latencyMs: Int?
    }

    private struct Store: Codable { var samples: [String: [Sample]] = [:] }
    static let shared = QualityHistoryStore()

    private let queue = DispatchQueue(label: "com.denisdudyrew.wisp.quality-history")
    private let file: URL
    private let maxSamples = 72

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let directory = base.appendingPathComponent("Wisp", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        file = directory.appendingPathComponent("quality-history.json")
        hardenStoragePermissions(directory: directory, file: file)
    }

    func record(_ measurements: [(id: String, latencyMs: Int?)]) {
        queue.sync {
            var store = load()
            let now = Date()
            for (id, latency) in measurements {
                var values = store.samples[id, default: []]
                values.append(Sample(at: now, latencyMs: latency))
                store.samples[id] = Array(values.suffix(maxSamples))
            }
            save(store)
        }
    }

    /// Higher is better. A recent success rate dominates; latency and jitter
    /// decide among healthy points. Samples from the current hour receive a
    /// small bonus because route quality changes by time of day.
    func score(for id: String, at now: Date = Date()) -> Double? {
        queue.sync {
            let values = load().samples[id, default: []]
            guard !values.isEmpty else { return nil }
            let successes = values.compactMap(\.latencyMs)
            let rate = Double(successes.count) / Double(values.count)
            guard !successes.isEmpty else { return -1_000 }
            let sorted = successes.sorted()
            let median = Double(sorted[sorted.count / 2])
            let mean = Double(successes.reduce(0, +)) / Double(successes.count)
            let jitter = sqrt(successes.map { pow(Double($0) - mean, 2) }.reduce(0, +) / Double(successes.count))
            let hour = Calendar.current.component(.hour, from: now)
            let recentHour = values.filter { Calendar.current.component(.hour, from: $0.at) == hour }
            let hourRate = recentHour.isEmpty ? rate : Double(recentHour.compactMap(\.latencyMs).count) / Double(recentHour.count)
            let base = rate * 700 + hourRate * 100 - median * 1.2 - jitter * 0.8
            // Серия свежих сбоев (TCP отвечает, а трафик не идёт, или точка
            // вообще упала) резко опускает точку: каждый подряд идущий с конца
            // сбой делит итог пополам. Один старый сбой среди успехов почти не
            // влияет, два свежих — точка проигрывает любой рабочей.
            var tailFailures = 0
            for sample in values.reversed() {
                if sample.latencyMs == nil { tailFailures += 1 } else { break }
            }
            return base * pow(0.5, Double(min(tailFailures, 8)))
        }
    }

    private func load() -> Store {
        guard storageIsPrivate(file: file) else { return Store() }
        guard let data = try? Data(contentsOf: file), let store = try? JSONDecoder().decode(Store.self, from: data) else { return Store() }
        return store
    }

    private func save(_ store: Store) {
        guard storageIsPrivate(file: file) else { return }
        guard let data = try? JSONEncoder().encode(store) else { return }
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
