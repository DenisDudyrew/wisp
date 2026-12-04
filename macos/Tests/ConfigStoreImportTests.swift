import Foundation

@main
enum ConfigStoreImportTests {
    static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = ConfigStore(directory: directory)
        defer { try? FileManager.default.removeItem(at: directory) }

        let alpha = "socks://127.0.0.1:19081#Alpha"
        let beta = "socks://127.0.0.1:19082#Beta"
        let first = try store.importUri(alpha)
        let mixed = try store.importUri("\(alpha)\n\(beta)")
        let repeated = try store.importUri(beta)
        precondition(first.addedCount == 1 && mixed.addedCount == 1 && repeated.addedCount == 0)
        let manualIDs = Set(store.loadAll().map(\.id))

        let url = "https://provider.example/subscription"
        let feed = Data("socks://127.0.0.1:19083#Provider".utf8)
        let subscription = try await store.refreshSubscription(url: url) {
            .init(data: feed, finalURL: $0, provider: nil)
        }

        let (started, signalStart) = AsyncStream<Void>.makeStream()
        let (resume, signalResume) = AsyncStream<Void>.makeStream()
        let refreshing = Task {
            try await store.refreshSubscription(url: url, existingOnly: true) { url in
                signalStart.yield()
                for await _ in resume { break }
                return .init(data: feed, finalURL: url, provider: nil)
            }
        }
        var startEvents = started.makeAsyncIterator()
        _ = await startEvents.next()
        try store.deleteSubscription(id: subscription.id)
        signalResume.yield()
        do {
            _ = try await refreshing.value
            preconditionFailure("An in-flight refresh restored the deleted subscription")
        } catch is CancellationError {
            precondition(store.loadSubscriptions().isEmpty)
            precondition(Set(store.loadAll().map(\.id)) == manualIDs)
        }

        _ = try await store.refreshSubscription(url: url) {
            .init(data: feed, finalURL: $0, provider: nil)
        }
        precondition(store.loadSubscriptions().count == 1, "Explicit reimport must still work")
        print("ConfigStore import and subscription deletion checks passed")
    }
}
