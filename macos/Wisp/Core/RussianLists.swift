import Foundation

/// Runs in the app. The privileged helper receives data only and validates it again.
enum RussianLists {
    static func cached() async -> String {
        let cache = URL.applicationSupportDirectory.appending(path: "Wisp/ru-routes-v1.json")
        guard let text = try? String(contentsOf: cache, encoding: .utf8),
              validRussianLists(region: text) else { return "" }
        return text
    }

    static func load() async -> String {
        let directory = URL.applicationSupportDirectory.appending(path: "Wisp")
        let cache = directory.appending(path: "ru-routes-v1.json")
        let previous = (try? String(contentsOf: cache, encoding: .utf8)).flatMap {
            validRussianLists(region: $0) ? $0 : nil
        }
        if let previous, let date = try? cache.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
           (0..<86400).contains(-date.timeIntervalSinceNow) { return previous }
        do {
            async let sites = download("geosite/category-ru")
            async let networks = download("geoip/ru")
            let next = try await compileRussianLists(domains: sites, addresses: networks)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try next.write(to: cache, atomically: true, encoding: .utf8)
            return next
        } catch {
            return previous ?? ""
        }
    }

    private static func download(_ path: String) async throws -> String {
        let url = URL(string: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/\(path).json")!
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 8
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.url == url else {
            throw URLError(.badServerResponse)
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 1_048_576 else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        guard let text = String(data: data, encoding: .utf8) else { throw URLError(.cannotDecodeContentData) }
        return text
    }
}
