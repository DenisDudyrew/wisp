import Foundation

@main
enum ConfigStoreImportTests {
    static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = ConfigStore(directory: directory)
        defer { try? FileManager.default.removeItem(at: directory) }

        for (file, count) in [("mihomo.yaml", 11), ("sing-box.json", 13), ("xray.json", 8)] {
            let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .appendingPathComponent("../../core/tests/subscriptions/\(file)").standardizedFileURL
            let data = try Data(contentsOf: fixture)
            let sandbox = directory.appendingPathComponent(file)
            let testStore = ConfigStore(directory: sandbox)
            let direct = try testStore.importUri(String(decoding: data, as: UTF8.self))
            precondition(direct.addedCount == count)
            let encoded = try testStore.importUri(data.base64EncodedString())
            precondition(encoded.addedCount == 0)
            let refreshed = try await testStore.refreshSubscription(url: "https://provider.example/test") {
                .init(data: data, finalURL: $0, provider: nil)
            }
            precondition(refreshed.configIds.count == count)
            let saved = ConfigStore(directory: sandbox).loadAll()
            precondition(saved.count == 2 * count)
        }

        let multi = ConfigStore(directory: directory.appendingPathComponent("variants"))
        let merged = try await multi.refreshSubscription(url: "https://arbitrary.example/feed") {
            .init(data: Data("socks5://example.org:1080#Main".utf8), finalURL: $0, provider: nil,
                  alternatives: [Data("proxies: [broken".utf8),
                                 Data("socks://example.org:1080#OtherName\nsocks://example.org:1081#Second".utf8)])
        }
        precondition(merged.configIds.count == 2)
        precondition(Set(multi.loadAll().map(\.name)) == ["Main", "Second"])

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

        let original = store.loadAll()
        precondition(subscription.nextRefresh.timeIntervalSince(subscription.updatedAt!) == 43_200)
        do {
            _ = try await store.refreshSubscription(url: url, existingOnly: true) {
                .init(data: Data(), finalURL: $0, provider: nil)
            }
            preconditionFailure("An empty response replaced the working copy")
        } catch {
            store.recordFailure(id: subscription.id, reason: "Не удалось обновить")
        }
        let failed = store.loadSubscriptions()[0]
        precondition(failed.lastFailure != nil && (590...601).contains(failed.nextRefresh.timeIntervalSinceNow))
        precondition(failed.updatedAt == subscription.updatedAt && store.loadAll() == original)
        let renamed = try await store.refreshSubscription(url: url, existingOnly: true) {
            .init(data: feed, finalURL: $0, provider: .init(title: "New", updateIntervalHours: 3))
        }
        precondition(renamed.lastFailure == nil && renamed.retryAt == nil)
        precondition(renamed.nextRefresh.timeIntervalSince(renamed.updatedAt!) == 10_800)
        precondition(renamed.configIds == subscription.configIds)
        let replacement = try await store.refreshSubscription(url: url, existingOnly: true) {
            .init(data: Data(beta.utf8), finalURL: $0, provider: nil)
        }
        precondition(Set(store.loadAll().map(\.id)) == manualIDs.union(replacement.configIds))

        // A provider can rotate only the VLESS UUID, keeping the endpoint and label.
        let oldURI = "vless://11111111-1111-4111-8111-111111111111@nl.example:8443?security=tls&type=tcp&flow=xtls-rprx-vision#NL"
        let newURI = oldURI.replacingOccurrences(of: "11111111-", with: "22222222-")
        for uri in [oldURI, newURI] {
            let refreshed = try await store.refreshSubscription(url: url, existingOnly: true) {
                .init(data: Data(uri.utf8), finalURL: $0, provider: nil)
            }
            let persisted = ConfigStore(directory: directory).loadAll()
            let profiles = persisted.filter { $0.subscriptionId == subscription.id }
            precondition(profiles.map(\.rawUri) == [uri])
            precondition(profiles.map(\.id) == refreshed.configIds)
            precondition(Set(persisted.map(\.id)) == manualIDs.union(refreshed.configIds))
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
