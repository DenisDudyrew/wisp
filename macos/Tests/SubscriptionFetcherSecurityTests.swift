import Foundation

@main
enum SubscriptionFetcherSecurityTests {
    static func main() async {
        check(SubscriptionFetcher.isPublicIPv4([8, 8, 8, 8]), "public IPv4 was rejected")
        for address: [UInt8] in [
            [0, 0, 0, 0], [10, 1, 2, 3], [100, 64, 0, 1], [127, 0, 0, 1],
            [169, 254, 1, 1], [172, 16, 0, 1], [192, 0, 2, 1], [192, 168, 1, 1],
            [198, 18, 0, 1], [203, 0, 113, 1], [224, 0, 0, 1], [240, 0, 0, 1],
        ] {
            check(!SubscriptionFetcher.isPublicIPv4(address), "reserved IPv4 was accepted: \(address)")
        }

        check(SubscriptionFetcher.isPublicIPv6([0x20, 0x01, 0x48, 0x60] + Array(repeating: 0, count: 11) + [0x88]),
              "global IPv6 was rejected")
        check(SubscriptionFetcher.isPublicIPv6(Array(repeating: 0, count: 10) + [0xff, 0xff, 8, 8, 8, 8]),
              "public IPv4-mapped IPv6 was rejected")
        for address: [UInt8] in [
            [0xfc] + Array(repeating: 0, count: 15),
            [0xfe, 0x80] + Array(repeating: 0, count: 14),
            [0xff, 0x02] + Array(repeating: 0, count: 14),
            [0x20, 0x01, 0x0d, 0xb8] + Array(repeating: 0, count: 12),
            [0x20, 0x01, 0x00, 0x00] + Array(repeating: 0, count: 12),
            [0x20, 0x01, 0x00, 0x02] + Array(repeating: 0, count: 12),
            [0x20, 0x02] + Array(repeating: 0, count: 14),
            [0x3f, 0xff] + Array(repeating: 0, count: 14),
            Array(repeating: 0, count: 10) + [0xff, 0xff, 127, 0, 0, 1],
        ] {
            check(!SubscriptionFetcher.isPublicIPv6(address), "reserved IPv6 was accepted: \(address)")
        }

        let origin = URL(string: "https://example.com:8443/subscription")!
        check(SubscriptionFetcher.validHTTPSURL(origin), "valid HTTPS URL was rejected")
        check(!SubscriptionFetcher.validHTTPSURL(URL(string: "http://example.com")!), "HTTP URL was accepted")
        check(!SubscriptionFetcher.validHTTPSURL(URL(string: "https://user:pass@example.com")!), "URL credentials were accepted")
        check(!SubscriptionFetcher.validHTTPSURL(URL(string: "https://127.0.0.1")!), "IP literal was accepted")
        check(!SubscriptionFetcher.validHTTPSURL(URL(string: "https://0x7f000001")!), "noncanonical IP literal was accepted")
        check(!SubscriptionFetcher.validHTTPSURL(URL(string: "https://internal")!), "single-label DNS name was accepted")
        check(!SubscriptionFetcher.validHTTPSURL(URL(string: "https://example..com")!), "empty DNS label was accepted")
        check(!SubscriptionFetcher.validHTTPSURL(URL(string: "https://-bad.example")!), "invalid DNS label was accepted")
        check(!SubscriptionFetcher.validHTTPSURL(URL(string: "https://localhost")!), "localhost was accepted")

        check(SubscriptionFetcher.isAllowedRedirect(URL(string: "https://example.com:8443/new")!, from: origin),
              "same-origin redirect was rejected")
        check(!SubscriptionFetcher.isAllowedRedirect(URL(string: "https://other.example:8443/new")!, from: origin),
              "cross-host redirect was accepted")
        check(!SubscriptionFetcher.isAllowedRedirect(URL(string: "https://example.com/new")!, from: origin),
              "cross-port redirect was accepted")
        check(!SubscriptionFetcher.isAllowedRedirect(URL(string: "http://example.com:8443/new")!, from: origin),
              "HTTP redirect was accepted")

        let curlConfig = SubscriptionFetcher.makeCurlConfig(
            url: origin,
            host: "example.com",
            address: "8.8.8.8",
            bodyURL: URL(fileURLWithPath: "/private/tmp/wisp-subscription-test/body"),
            timeout: 12
        )
        check(curlConfig.contains("resolve = \"example.com:8443:8.8.8.8\""),
              "curl request was not pinned to the validated IP")
        check(curlConfig.contains("url = \"https://example.com:8443/subscription\""),
              "original hostname was not retained for TLS")
        check(curlConfig.contains("proxy = \"\""), "environment proxy was not disabled")
        let agents = curlConfig.split(separator: "\n").filter { $0.hasPrefix("user-agent = ") }
        check(agents.count == 1 && agents[0].hasPrefix("user-agent = \"Wisp") &&
              agents[0].hasSuffix(" (macOS)\""), "subscription request must identify Wisp on macOS")
        check(curlConfig.contains("globoff"), "URL glob expansion was not disabled")
        check(curlConfig.contains("disallow-username-in-url"), "curl URL credentials were not disabled")
        check(curlConfig.contains("max-filesize = 4194304"), "curl size limit is missing")
        check(curlConfig.contains("max-time = 12"), "curl timeout is missing")

        do {
            _ = try SubscriptionFetcher.resolvePublicAddresses(for: "localhost")
            fatalError("localhost DNS resolution was accepted")
        } catch SubscriptionFetcher.FetchError.unsafeAddress {
            // Expected: every localhost address is private or loopback.
        } catch {
            fatalError("localhost resolution failed for an unexpected reason: \(error)")
        }

        do {
            _ = try await SubscriptionFetcher.fetch(URL(string: "https://127.0.0.1/subscription")!)
            fatalError("literal loopback URL was fetched")
        } catch SubscriptionFetcher.FetchError.invalidURL {
            // Expected: IP literals are rejected before launching curl.
        } catch {
            fatalError("loopback URL failed for an unexpected reason: \(error)")
        }

        check(curlConfig.contains("WISP_H_USERINFO:%header{subscription-userinfo}"),
              "provider headers are not captured in curl write-out")

        // Заголовки провайдера: разбор subscription-userinfo и соседних полей.
        let provider = SubscriptionFetcher.parseProviderInfo(
            userinfo: "upload=1073741824; download=2147483648; total=1099511627776; expire=1798675200",
            title: "Velvet VPN",
            updateInterval: "12",
            announce: "Плановые работы в ночь на пятницу",
            supportURL: "https://t.me/velvet_support"
        )
        check(provider?.title == "Velvet VPN", "profile-title was not parsed")
        check(provider?.uploadBytes == 1_073_741_824, "upload bytes were not parsed")
        check(provider?.downloadBytes == 2_147_483_648, "download bytes were not parsed")
        check(provider?.totalBytes == 1_099_511_627_776, "total bytes were not parsed")
        check(provider?.expiresAt == Date(timeIntervalSince1970: 1_798_675_200), "expire was not parsed")
        check(provider?.updateIntervalHours == 12, "profile-update-interval was not parsed")
        check(provider?.announce?.contains("Плановые работы") == true, "announce was not parsed")
        check(provider?.supportURL == "https://t.me/velvet_support", "support-url was not parsed")

        let base64Title = Data("StealthSurf VPN".utf8).base64EncodedString()
        check(SubscriptionFetcher.parseProviderInfo(
            userinfo: nil, title: "base64:\(base64Title)", updateInterval: nil,
            announce: nil, supportURL: nil
        )?.title == "StealthSurf VPN", "base64 profile-title was not decoded")

        let unlimited = SubscriptionFetcher.parseProviderInfo(
            userinfo: "upload=0; download=0; total=0; expire=0",
            title: nil, updateInterval: nil, announce: nil, supportURL: nil
        )
        check(unlimited?.totalBytes == 0, "unlimited total was not preserved")
        check(unlimited?.expiresAt == nil, "expire=0 must mean no expiry date")

        check(SubscriptionFetcher.parseProviderInfo(
            userinfo: "garbage", title: nil, updateInterval: "abc",
            announce: nil, supportURL: "http://insecure.example"
        ) == nil, "meaningless or unsafe headers must yield nil")

        let announceText = "ℹ️ Если перестал работать VPN или вы его обновили, то нажмите 🔄 для применения новых настроек."
        let base64Announce = Data(announceText.utf8).base64EncodedString()
        check(SubscriptionFetcher.parseProviderInfo(
            userinfo: nil, title: nil, updateInterval: nil,
            announce: "base64:\(base64Announce)", supportURL: nil
        )?.announce == announceText, "base64 announce was not decoded")

        check(SubscriptionFetcher.parseProviderInfo(
            userinfo: nil, title: nil, updateInterval: nil,
            announce: "base64:%%%not-base64%%%", supportURL: nil
        )?.announce == "base64:%%%not-base64%%%", "invalid base64 announce must fall back to raw text")

        let longTitle = String(repeating: "x", count: 500)
        check(SubscriptionFetcher.parseProviderInfo(
            userinfo: nil, title: longTitle, updateInterval: nil,
            announce: nil, supportURL: nil
        )?.title?.count == 200, "oversized profile-title was not truncated")

        print("SubscriptionFetcher security checks passed")
    }

    private static func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else { fatalError(message) }
    }
}
