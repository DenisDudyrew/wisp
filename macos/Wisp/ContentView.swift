import SwiftUI

struct ContentView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("lastOpenedVersion") private var lastVersion = ""
    @StateObject private var updates = ReleaseChecker()
    @State private var width: CGFloat = 540
    private var narrow: Bool { width < 345 }

    var body: some View {
        PointsView(narrow: narrow, wide: width >= 760)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { newWidth in
            width = newWidth
        }
        .background(
            ZStack {
                Lime.ink
                RadialGradient(
                    colors: [Lime.acid.opacity(0.09), .clear],
                    center: .topLeading,
                    startRadius: 0,
                    endRadius: 420
                )
                RadialGradient(
                    colors: [Lime.acidDeep.opacity(0.6), .clear],
                    center: .bottomTrailing,
                    startRadius: 0,
                    endRadius: 480
                )
            }
        )
        .foregroundStyle(Lime.text)
        .overlay(alignment: .bottom) {
            if let message = state.toastMessage {
                Text(message)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Lime.acid)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Lime.toastBg, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(Lime.toastBorder, lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
                    .padding(.bottom, 64)
                    .allowsHitTesting(false)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8), value: state.toastMessage)
        .environmentObject(updates)
        .task {
            let upgrading = lastVersion.isEmpty
                ? UserDefaults.standard.bool(forKey: "didFinishOnboarding")
                : lastVersion != updates.version
            lastVersion = updates.version
            if upgrading && updates.version == "1.4.0" {
                updates.notice = .init(title: "Что нового в Wisp 1.4.0",
                    body: "Wisp теперь проверяет обновления автоматически. Проверить вручную можно в настройках в разделе «О приложении». Добавить первую подписку можно прямо на приветственном экране.", isWhatsNew: true)
            } else {
                await updates.check(manual: false)
            }
        }
        .alert(item: $updates.notice) { notice in
            let title = Text(notice.title)
            let message = Text(notice.body)
            guard let url = notice.url else {
                return Alert(title: title, message: message, dismissButton: .default(Text("Закрыть")) {
                    if notice.isWhatsNew { Task { await updates.check(manual: false) } }
                })
            }
            return Alert(title: title, message: message,
                         primaryButton: .default(Text(url.pathExtension == "pkg" ? "Скачать" : "Открыть релиз")) {
                             NSWorkspace.shared.open(url)
                         }, secondaryButton: .cancel(Text("Позже")))
        }
    }
}

struct StableRelease: Decodable {
    struct Asset: Decodable { let name: String }
    let tag_name: String
    let body: String?
    let draft: Bool
    let prerelease: Bool
    let assets: [Asset]

    func newerVersion(than current: String) throws -> String? {
        func parts(_ value: String) throws -> [Int] {
            let numbers = value.components(separatedBy: ".").compactMap(Int.init)
            guard numbers.count == 3, numbers.allSatisfy({ $0 >= 0 }),
                  numbers.map(String.init).joined(separator: ".") == value else {
                throw URLError(.cannotParseResponse)
            }
            return numbers
        }
        guard !draft, !prerelease else { throw URLError(.badServerResponse) }
        let version = tag_name.hasPrefix("v") ? String(tag_name.dropFirst()) : tag_name
        return try parts(current).lexicographicallyPrecedes(parts(version)) ? version : nil
    }

    func download(in repository: URL, version: String, arch: String) -> URL {
        let prefix = "Wisp-macOS-\(version)-build"
        let suffix = "-\(arch).pkg"
        let matches = assets.filter { asset in
            let number = asset.name.dropFirst(prefix.count).dropLast(suffix.count)
            return asset.name.hasPrefix(prefix) && asset.name.hasSuffix(suffix)
                && !number.isEmpty && number.allSatisfy { $0.isASCII && $0.isNumber }
        }
        guard matches.count == 1 else { return repository.appendingPathComponent("releases/tag/\(tag_name)") }
        return repository.appendingPathComponent("releases/download/\(tag_name)/\(matches[0].name)")
    }
}

@MainActor
final class ReleaseChecker: ObservableObject {
    struct Notice: Identifiable {
        let id = UUID()
        let title: String
        let body: String
        var url: URL? = nil
        var isWhatsNew = false
    }

    static let repository = URL(string: "https://github.com/DenisDudyrew/wisp")!
    let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
    let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
    @Published var notice: Notice?
    @Published private(set) var busy = false

    func check(manual: Bool) async {
        guard !busy else { return }
        let defaults = UserDefaults.standard
        if !manual, let last = defaults.object(forKey: "release-check") as? Date,
           (0..<86400).contains(Date().timeIntervalSince(last)) { return }
        busy = true
        defer { busy = false }
        do {
            var request = URLRequest(url: URL(string: "https://api.github.com/repos/DenisDudyrew/wisp/releases/latest")!,
                                     cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
            request.setValue("Wisp/\(version)", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let release = try JSONDecoder().decode(StableRelease.self, from: data)
            if let next = try release.newerVersion(than: version) {
                #if arch(arm64)
                let arch = "arm64"
                #else
                let arch = "x86_64"
                #endif
                let notes = (release.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                notice = Notice(title: "Доступна Wisp \(next)",
                                body: notes.isEmpty ? "Доступна новая версия Wisp." : String(notes.prefix(500)),
                                url: release.download(in: Self.repository, version: next, arch: arch))
            } else if manual {
                notice = Notice(title: "Wisp", body: "Установлена последняя версия.")
            }
            defaults.set(Date(), forKey: "release-check")
        } catch {
            if manual && !Task.isCancelled {
                notice = Notice(title: "Не удалось проверить обновления", body: "Проверь подключение и повтори позже.")
            }
        }
    }
}
