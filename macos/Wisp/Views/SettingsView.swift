import SwiftUI

private struct SettingsAction: FocusedValueKey {
    typealias Value = () -> Void
}

extension FocusedValues {
    var wispSettings: (() -> Void)? {
        get { self[SettingsAction.self] }
        set { self[SettingsAction.self] = newValue }
    }
}

struct OpenSettingsCommand: View {
    @FocusedValue(\.wispSettings) private var openSettings

    var body: some View {
        Button("Настройки…") { openSettings?() }
            .keyboardShortcut(",", modifiers: .command)
            .disabled(openSettings == nil)
    }
}

struct WispSignature: View {
    var body: some View {
        HStack(spacing: 5) {
            if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
                Text("v \(version)  ·").font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(Lime.textMuted)
            }
            Text("created by denisdudyrew").font(.custom("SnellRoundhand", size: 14))
                .foregroundStyle(Lime.chipText)
        }
        .lineLimit(1).minimumScaleFactor(0.85).padding(.bottom, 4)
    }
}

private struct RouteMode: Identifiable {
    let id: String
    let title: String
    let hint: String

    static let options = [
        RouteMode(id: "all", title: "Весь трафик через VPN",
                  hint: "Все сайты открываются через VPN. Списки доменов не применяются."),
        RouteMode(id: "russia", title: "Российские ресурсы напрямую",
                  hint: "Российские сайты и IP идут напрямую, остальные — через VPN."),
        RouteMode(id: "selected", title: "Только выбранные через VPN",
                  hint: "Через VPN идут сайты из списка. Все остальные публичные сайты открываются напрямую."),
        RouteMode(id: "custom", title: "Свои правила",
                  hint: "Укажи сайты для прямого доступа. Остальные идут через VPN.")
    ]
}

private struct RoutingDraft: Equatable {
    var mode: String
    var lan: Bool
    var direct: String
    var proxy: String

    init() {
        let defaults = SharedConfig.sharedDefaults
        direct = defaults.string(forKey: SharedConfig.DefaultsKey.directDomains) ?? ""
        proxy = defaults.string(forKey: SharedConfig.DefaultsKey.proxyDomains) ?? ""
        mode = defaults.string(forKey: SharedConfig.DefaultsKey.routingMode) ??
            (direct.isEmpty && proxy.isEmpty ? "all" : "custom")
        lan = defaults.bool(forKey: SharedConfig.DefaultsKey.allowLAN)
    }

    func policy(region: String) -> RoutingPolicy {
        func domains(_ text: String) -> [String] {
            text.split { $0.isWhitespace || $0 == "," || $0 == ";" }.map(String.init)
        }
        return RoutingPolicy(mode: mode, allowLan: lan, directDomains: domains(direct),
                             proxyDomains: domains(proxy), region: mode == "russia" ? region : "")
    }
}

struct SettingsView: View {
    @EnvironmentObject private var updates: ReleaseChecker
    @AppStorage("showMenuRate") private var showMenuRate = false
    var back: () -> Void = {}
    @State private var choosingMode = false
    @State private var checkDomain = false
    @State private var discard = false
    @State private var saving = false
    @EnvironmentObject private var state: AppState
    @State private var draft = RoutingDraft()
    @State private var saved = RoutingDraft()
    @State private var domain = ""
    @State private var region = ""
    @State private var error: String?
    @State private var conflict: String?
    @State private var prediction = ""
    @State private var validated: RoutingDraft?
    @State private var feedback = ""

    private var canSave: Bool {
        !saving && draft != saved && validated == draft && state.canChangeConnectionSettings
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    if draft == saved { back() } else { discard = true }
                } label: {
                    Label("К точкам", systemImage: "chevron.left").font(.callout.weight(.medium))
                        .foregroundStyle(Lime.acid).frame(minHeight: 32)
                }.buttonStyle(.plain).keyboardShortcut(.cancelAction)
                Spacer()
                Text("Настройки").font(.title3.bold())
            }
            .padding(.horizontal, 14).padding(.vertical, 6).background(Lime.ink)
            Divider().overlay(Lime.line)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    connection
                    security
                    section("Приложение", "app") {
                        DisclosureGroup("Smart Engine · последние переключения") {
                            if state.switches.isEmpty { Text("Переключений пока нет") }
                            ForEach(Array(state.switches.enumerated()), id: \.offset) { item in Text(item.element).font(.caption) }
                            Button("Сбросить статистику всех сетей") {
                                QualityHistoryStore.shared.reset()
                                state.switches = []
                                UserDefaults.standard.removeObject(forKey: "smartSwitches")
                                state.showToast("Статистика сброшена")
                            }
                        }
                        Toggle("Скорость загрузки в строке меню", isOn: $showMenuRate)
                        Toggle("Уведомлять о смене точки", isOn: $state.failoverNotifications)
                    }
                    section("О приложении", "info.circle") {
                        Text("Wisp \(updates.version) · сборка \(updates.build)")
                        Link("GitHub", destination: ReleaseChecker.repository).foregroundStyle(Lime.acid)
                        Button(updates.busy ? "Проверяем…" : "Проверить обновления") {
                            Task { await updates.check(manual: true) }
                        }.disabled(updates.busy)
                    }
                    section("Поддержка", "questionmark.circle") {
                        Link("Задать вопрос или оставить отзыв", destination: URL(string: "https://github.com/DenisDudyrew/wisp/issues/new")!)
                            .foregroundStyle(Lime.acid)
                    }
                }
                .frame(maxWidth: 620, alignment: .leading).padding(14).frame(maxWidth: .infinity)
            }
            if draft != saved {
                Divider().overlay(Lime.line)
                VStack(spacing: 6) {
                    if !feedback.isEmpty { Text(feedback).font(.caption).foregroundStyle(Lime.amb) }
                    Button { Task { await save() } } label: {
                        Text(state.vpn.state.canDisconnect ? "Сохранить и переподключить" : "Сохранить")
                            .fontWeight(.bold).multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity).padding(.vertical, 10)
                            .foregroundStyle(canSave ? Lime.ink : Lime.chipText)
                            .background(canSave ? Lime.acid : Lime.chipBg, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain).disabled(!canSave)
                    Button("Отменить изменения") { draft = saved }
                        .buttonStyle(.plain).foregroundStyle(Lime.chipText)
                }.padding(10)
            }
        }
        .disabled(saving)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Lime.ink)
        .foregroundStyle(Lime.text)
        .toggleStyle(.switch)
        .environment(\.colorScheme, .dark)
        .tint(Lime.acid)
        .alert("Закрыть без сохранения?", isPresented: $discard) {
            Button("Закрыть", role: .destructive, action: back)
            Button("Остаться", role: .cancel) {}
        } message: { Text("Изменения маршрутизации будут потеряны.") }
        .onAppear { saved = RoutingDraft(); draft = saved; feedback = "" }
        .onChange(of: draft) { _, _ in feedback = "" }
        .task(id: draft.mode) {
            region = draft.mode == "russia" ? await RussianLists.cached() : ""
        }
        .task(id: [draft.mode, String(draft.lan), draft.direct, draft.proxy, domain, region]) {
            validated = nil
            prediction = ""
            conflict = nil
            error = nil
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let policy = draft.policy(region: region)
            do {
                conflict = try routingConflict(policy: policy)
                validated = draft
            } catch {
                self.error = draft.mode == "selected" && policy.proxyDomains.isEmpty ?
                    "Добавь хотя бы один домен для VPN." : "Проверь список доменов. Нужны имена без https:// и путей."
                return
            }
            guard !domain.isEmpty else { return }
            guard let route = try? previewDomain(policy: policy, domain: domain) else {
                prediction = "Введи домен без пути и протокола."
                return
            }
            let rule = route.matched.isEmpty ? "по умолчанию" : route.matched
            prediction = (route.throughVpn ? "Через VPN" : "Напрямую") + " · " + rule
                + (route.dependsOnIp ? " · маршрут может измениться после проверки IP" : "")
        }
    }

    private func section<Content: View>(_ title: String, _ symbol: String,
                                          @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol).font(.headline).foregroundStyle(Lime.text)
            VStack(alignment: .leading, spacing: 10) { content() }
                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                .background(Lime.panel, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Lime.line))
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(Lime.chipText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var connection: some View {
        section("Подключение", "arrow.triangle.branch") {
            ForEach(RouteMode.options) { option in
                let selected = option.id == draft.mode
                if choosingMode || selected {
                    Button {
                        if choosingMode { draft.mode = option.id }
                        choosingMode.toggle()
                    } label: {
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(option.title).font(.body.bold()).foregroundStyle(selected ? Lime.acid : Lime.text)
                                    .fixedSize(horizontal: false, vertical: true)
                                hint(option.hint)
                            }
                            Spacer(minLength: 0)
                            if !choosingMode || selected {
                                Image(systemName: choosingMode ? "checkmark" : "chevron.down")
                                    .foregroundStyle(Lime.acid)
                            }
                        }
                        .multilineTextAlignment(.leading).padding(10)
                        .background(selected ? Lime.chipBg : Lime.segmentBg, in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            if draft.mode != "all" {
                let policy = draft.policy(region: region)
                let count = (draft.mode == "custom" ? policy.directDomains.count : 0) + policy.proxyDomains.count
                Text("Доменных правил: \(count)").font(.caption).foregroundStyle(Lime.textMuted)
                if draft.mode == "custom" {
                    editor("Напрямую", "Эти сайты увидят IP твоей сети. Например, bank.ru.", text: $draft.direct)
                }
                editor("Всегда через VPN", draft.mode == "selected" ? "Добавь сайты для VPN, например example.org." :
                    "VPN в приоритете, даже если домен входит в прямые правила.", text: $draft.proxy)
                hint("Вводи домены через запятую или с новой строки. Поддомены тоже учитываются.")
                if draft.mode == "russia" {
                    hint(region.isEmpty ? "Списки загрузятся при подключении. Пока прогноз учитывает .ru, .su и .рф." :
                        "Списки MetaCubeX обновляются при подключении раз в сутки.")
                }
            }
            if let error { Text(error).foregroundStyle(Lime.amb) }
            if let conflict { Text("Для \(conflict) совпали два правила. Приоритет у «Всегда через VPN».").foregroundStyle(Lime.amb) }
            Divider().overlay(Lime.line)
            Toggle("Локальная сеть", isOn: $draft.lan)
            hint("Подключайся к принтеру или роутеру напрямую, не отключая VPN.")
        }
    }

    private var security: some View {
        section("Безопасность", "shield") {
            if draft.mode != "all" {
                Text("При прямом подключении сайт видит публичный IP твоей сети.")
                    .font(.callout).foregroundStyle(Lime.amb)
            }
            DisclosureGroup("Проверить маршрут сайта", isExpanded: $checkDomain) {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("Домен", text: $domain, prompt: Text("example.org")).textFieldStyle(.roundedBorder)
                    if !prediction.isEmpty { Text(prediction).foregroundStyle(Lime.acid) }
                }.padding(.top, 6)
            }
        }
    }

    private func editor(_ title: String, _ description: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.body.weight(.semibold))
            TextField(title, text: text, prompt: Text("example.org"), axis: .vertical)
                .labelsHidden().lineLimit(1...5).textFieldStyle(.plain).autocorrectionDisabled()
                .padding(9).background(Lime.ink, in: RoundedRectangle(cornerRadius: 8))
            hint(description)
        }
    }

    private func save() async {
        guard canSave else { return }
        saving = true
        defer { saving = false }
        let next = draft
        let policy = next.policy(region: region)
        let applied = await state.applyRouting(policy)
        if applied {
            saved = next
            state.showToast("Настройки сохранены")
            back()
        } else {
            feedback = "Не удалось применить правила"
        }
    }
}
