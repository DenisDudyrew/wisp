import AppKit
import SwiftUI

private enum PointSortOrder: String, CaseIterable {
    case name, latency

    var title: String {
        switch self {
        case .name: "По имени"
        case .latency: "По задержке"
        }
    }

    func sorted(_ configs: [ConfigStore.StoredConfig], pings: [String: Int]) -> [ConfigStore.StoredConfig] {
        configs.sorted { left, right in
            if self == .latency {
                let leftPing = pings[left.outboundTag] ?? Int.max
                let rightPing = pings[right.outboundTag] ?? Int.max
                if leftPing != rightPing { return leftPing < rightPing }
            }
            let order = left.name.localizedStandardCompare(right.name)
            return order == .orderedSame ? left.id < right.id : order == .orderedAscending
        }
    }
}

enum PointCountry {
    static let codes: [String: String] = {
        var result: [String: String] = [:]
        for code in Locale.Region.isoRegions.map(\.identifier) where code.count == 2 {
            for language in ["en", "ru"] {
                if let name = Locale(identifier: language).localizedString(forRegionCode: code) {
                    result[name.lowercased()] = code
                }
            }
            result[code.lowercased()] = code
        }
        return result
    }()

    static func code(_ name: String) -> String? {
        let flags = name.unicodeScalars.filter { (0x1F1E6...0x1F1FF).contains($0.value) }.prefix(2)
        let prefix = name.components(separatedBy: CharacterSet(charactersIn: "|·,/–—"))
            .first?.components(separatedBy: " - ").first?.trimmingCharacters(in: CharacterSet(charactersIn: " []")).lowercased() ?? ""
        return flags.count == 2 ? flags.map { String(UnicodeScalar($0.value - 0x1F1E6 + 65)!) }.joined() : codes[prefix]
    }

    static func label(_ name: String) -> String {
        guard let code = code(name) else { return "Не указана" }
        return Locale(identifier: "ru").localizedString(forRegionCode: code) ?? code
    }
}

struct PointsView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SharedConfig.DefaultsKey.pointSortOrder) private var sortOrder = PointSortOrder.name
    @State private var collection = ""
    @State private var country = ""
    @State private var transport = ""
    @State private var availability = ""
    private var filtering: Bool { !collection.isEmpty || !country.isEmpty || !transport.isEmpty || !availability.isEmpty }
    @State private var showSettings = false
    @State private var showImport = false
    @State private var importText = ""
    @State private var collapsedGroups: Set<String> = []
    @State private var deletion: Deletion?
    @State private var showSearch = false
    @State private var search = ""
    @FocusState private var searching: Bool
    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    private struct Deletion: Identifiable {
        let id: String
        let title: String
        let last: Bool
        let confirm: () -> Void
    }
    @State private var showCompactConnection = false

    let narrow: Bool
    let wide: Bool


    private enum ScrollSpace { case points }

    /// Точки группируются по подпискам (как в Happ): у каждой подписки своя
    /// карточка провайдера, вручную добавленные точки — отдельной группой.
    private struct PointGroup: Identifiable {
        let id: String
        let subscription: ConfigStore.StoredSubscription?
        let configs: [ConfigStore.StoredConfig]
    }

    private var pointGroups: [PointGroup] {
        let pings = state.pings
        let filtered = state.configs.filter { point in
            let tag = point.outboundTag
            let status = pings[tag] != nil ? "Доступны" : state.checkedAt(tag) == nil ? "Без замера" : "Недоступны"
            return (collection.isEmpty || (collection == "Избранное" ? state.favorites.contains(tag) : state.recent.contains(tag)))
                && (country.isEmpty || PointCountry.label(point.name) == country)
                && (transport.isEmpty || point.protocolLabel == transport)
                && (availability.isEmpty || availability == status)
        }
        let sorted = sortOrder.sorted(filtered, pings: pings).sorted { a, b in
            if collection == "Недавние" {
                return (state.recent.firstIndex(of: a.outboundTag) ?? 10) < (state.recent.firstIndex(of: b.outboundTag) ?? 10)
            }
            return state.pinned.contains(a.outboundTag) && !state.pinned.contains(b.outboundTag)
        }
        let bySubscription = Dictionary(grouping: sorted, by: \.subscriptionId)
        var groups = state.subscriptions.map { subscription in
            PointGroup(
                id: subscription.id,
                subscription: subscription,
                configs: bySubscription[subscription.id] ?? []
            )
        }
        let knownIds = Set(state.subscriptions.map(\.id))
        let manual = sorted.filter {
            guard let subscriptionId = $0.subscriptionId else { return true }
            return !knownIds.contains(subscriptionId)
        }
        if !manual.isEmpty || groups.isEmpty {
            groups.append(PointGroup(id: "manual", subscription: nil, configs: manual))
        }
        guard !query.isEmpty || filtering else { return groups }
        return groups.compactMap { group in
            let matches = group.configs.filter { point in
                query.isEmpty || [point.name, point.server, point.protocolLabel, state.aliases[group.id] ?? group.subscription?.name ?? ""]
                    .contains { $0.localizedStandardContains(query) }
            }
            return matches.isEmpty ? nil : PointGroup(id: group.id, subscription: group.subscription, configs: matches)
        }
    }

    private func toggleGroup(_ id: String) {
        guard query.isEmpty && !filtering else { return }
        if collapsedGroups.contains(id) {
            collapsedGroups.remove(id)
        } else {
            collapsedGroups.insert(id)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ConnectView(layout: .compact, showsAction: showCompactConnection, narrow: narrow, openSettings: openSettings)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: showCompactConnection)
                .background(Lime.ink)
            Divider().overlay(Lime.line)
            if showSearch {
                HStack {
                    TextField("Поиск по точкам", text: $search)
                        .focused($searching)
                        .onAppear { searching = true }
                        .onExitCommand { closeSearch() }
                    Button(action: closeSearch) { Image(systemName: "xmark.circle") }
                        .buttonStyle(.plain)
                }.padding(8)
            }
            ScrollView {
                VStack(spacing: 0) {
                    if state.configs.isEmpty && state.subscriptions.isEmpty {
                        OnboardingView {
                            state.importError = nil
                            showImport = true
                        }
                    } else {
                        ConnectView(layout: .expanded, showsAction: !showCompactConnection, narrow: narrow, wide: wide)
                            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: showCompactConnection)
                            .onGeometryChange(for: Bool.self) { geometry in
                                geometry.frame(in: .named(ScrollSpace.points)).minY <= -42
                            } action: { isScrolled in
                                showCompactConnection = isScrolled
                            }
                        header
                        if state.configs.isEmpty {
                            emptyState
                        } else {
                            modePicker
                            if filtering {
                                Button { resetFilters() } label: {
                                    Label([collection, country, transport, availability].filter { !$0.isEmpty }.joined(separator: " · "),
                                          systemImage: "xmark.circle.fill")
                                }.buttonStyle(.plain).font(.caption).foregroundStyle(Lime.acid).padding(.top, 6)
                            }
                            list
                        }
                    }
                    if narrow { WispSignature() }
                }
            }
            .coordinateSpace(name: ScrollSpace.points)
            if let warning = state.selectionWarning {
                Text(warning).font(.caption).foregroundStyle(Lime.amb).padding(8)
            }
            if !state.configs.isEmpty || !state.subscriptions.isEmpty { addButton }
            if !narrow { WispSignature() }
        }
        .background(Lime.panel)
        .disabled(showSettings)
        .accessibilityHidden(showSettings)
        .overlay {
            if showSettings { SettingsView { showSettings = false } }
        }
        .onAppear { handleSettingsRequest() }
        .onChange(of: state.settingsRequested) { handleSettingsRequest() }
        .focusedSceneValue(\.wispSettings, openSettings)
        .sheet(isPresented: $showImport) {
            importSheet
        }
        .alert(item: $deletion) { item in
            Alert(
                title: Text(item.title),
                message: Text(item.last
                    ? (state.vpn.state.canDisconnect ? "Точек больше не останется. VPN отключится."
                        : "Точек больше не останется. Для подключения придётся добавить новую.")
                    : "Все точки этого источника будут удалены."),
                primaryButton: .destructive(Text("Удалить"), action: item.confirm),
                secondaryButton: .cancel(Text("Отмена"))
            )
        }
    }

    private func handleSettingsRequest() {
        guard state.settingsRequested else { return }
        state.settingsRequested = false
        openSettings()
    }

    private func openSettings() {
        guard !showImport, deletion == nil else { return }
        searching = false
        showSettings = true
    }

    private func closeSearch() {
        search = ""
        showSearch = false
    }

    private func resetFilters() {
        collection = ""; country = ""; transport = ""; availability = ""
    }

    // AppKit tracks one immutable menu per click. Traffic samples can refresh
    // SwiftUI while a submenu is open without rebuilding its highlighted rows.
    private func showFilters() {
        let menu = NSMenu()
        func addFilter(_ title: String, _ selection: Binding<String>, _ values: [String]) {
            let item = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: title)
            for value in [""] + values {
                submenu.addItem(FilterAction(value.isEmpty ? "Все" : value, checked: selection.wrappedValue == value) {
                    selection.wrappedValue = value
                })
            }
            item.submenu = submenu
        }
        addFilter("Подборка", $collection, ["Избранное", "Недавние"])
        addFilter("Страна", $country, Set(state.configs.map { PointCountry.label($0.name) }).sorted())
        addFilter("Протокол", $transport, Set(state.configs.map(\.protocolLabel)).sorted())
        addFilter("Доступность", $availability, ["Доступны", "Недоступны", "Без замера"])
        if filtering { menu.addItem(FilterAction("Сбросить фильтры", action: resetFilters)) }
        menu.addItem(.separator())
        for order in PointSortOrder.allCases {
            menu.addItem(FilterAction(order.title, checked: sortOrder == order) { sortOrder = order })
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    private var header: some View {
        HStack {
            Text("Точки")
                .font(.headline).tracking(-0.3)
            Spacer()
            Button {
                showSearch = true
                searching = true
            } label: { Image(systemName: "magnifyingglass") }
            .keyboardShortcut("f", modifiers: .command)
            .buttonStyle(.plain)
            .help("Поиск по точкам (⌘F)")
            Button(action: showFilters) {
                HStack(spacing: 4) {
                    Image(systemName: "line.3.horizontal.decrease")
                    if !narrow { Text("Фильтры") }
                    Image(systemName: "chevron.down").font(.caption2)
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(filtering ? Lime.acid : Lime.chipText)
                .frame(minHeight: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .disabled(state.configs.isEmpty)
            .accessibilityLabel("Фильтры и сортировка")
            .help("Фильтры и сортировка")
            Button {
                state.togglePingMeasurement()
            } label: {
                ZStack {
                    Circle()
                        .fill(Lime.chipBg)
                        .overlay(Circle().stroke(Lime.chipBorder))
                    if state.isMeasuringPings {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "waveform.path")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Lime.chipText)
                    }
                }
                .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(state.isMeasuringPings ? "Остановить проверку" : "Проверить задержку точек")
            .help(state.isMeasuringPings ? "Остановить проверку" : (state.vpn.state.canDisconnect ? "Измерить время HTTPS-запроса через точки" : "Измерить время TCP-подключения до серверов"))
            .disabled(!state.canMeasurePings && !state.isMeasuringPings)
            Menu {
                Button("Из буфера обмена") { state.importFromClipboard() }
                    .disabled(state.isRefreshingSubscriptions)
                Button("Вставить вручную…") { showImport = true }
                if !state.subscriptions.isEmpty {
                    Button("Обновить подписки") {
                        Task { await state.refreshSubscriptions() }
                    }
                    .disabled(state.isRefreshingSubscriptions)
                }
            } label: {
                Image(systemName: state.isRefreshingSubscriptions ? "arrow.clockwise" : "ellipsis")
                    .font(.system(size: 13, weight: .bold))
                    .frame(width: 32, height: 28)
                    .background(Lime.chipBg, in: Circle())
                    .overlay(Circle().stroke(Lime.chipBorder))
                    .foregroundStyle(Lime.chipText)
            }
            .menuStyle(.borderlessButton)
            // The borderless macOS menu style adds its own chevron. Keep enough
            // room for it so it doesn't collide with the ellipsis icon.
            .frame(width: 44, height: 32)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, narrow ? 6 : 12)
    }

    private var modePicker: some View {
        let selection = Binding(get: { state.smartMode }, set: { mode in
            Task { await state.changeMode(mode) }
        })
        return VStack(alignment: .leading, spacing: 6) {
            if narrow {
                Picker("Режим", selection: selection) {
                    ForEach(AppState.SmartMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .help(modeHint)
                .disabled(!state.canChangeConnectionSettings)
            } else {
                ModeSegmented(selection: selection)
                    .disabled(!state.canChangeConnectionSettings)
                Text(modeHint)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Lime.textFaint)
                    .padding(.horizontal, 4)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var modeHint: String {
        switch state.smartMode {
        case .auto: "Режим «Авто»: баланс задержки и надёжности."
        case .speed: "Режим «Скорость»: приоритет низкой задержки."
        case .stability: "Режим «Стабильность»: приоритет долгих сессий без сбоев."
        case .manual: "Режим «Вручную»: используется только выбранная точка."
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "antenna.radiowaves.left.and.right.slash")
                .font(.system(size: 28))
                .foregroundStyle(Lime.textFaint)
            Text("Нет точек")
                .font(.callout.weight(.semibold))
            Text("Добавьте ссылку на точку или подписку")
                .font(.caption)
                .foregroundStyle(Lime.textFaint)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }

    private func availabilityText(_ subscription: ConfigStore.StoredSubscription, pings: [String: Int]) -> String? {
        let measured = state.configs.filter { $0.subscriptionId == subscription.id && state.checkedAt($0.outboundTag) != nil }
        guard !measured.isEmpty else { return nil }
        return "Доступно \(measured.filter { pings[$0.outboundTag] != nil }.count) из \(measured.count) проверенных"
    }

    private var list: some View {
        let pings = state.pings
        let groups = pointGroups
        let activeId = state.activeConfig?.id
        return LazyVStack(spacing: 14) {
            if groups.isEmpty { Text("Точки не найдены").font(.caption) }
            ForEach(groups) { group in
                VStack(spacing: 8) {
                    if let subscription = group.subscription {
                        SubscriptionProviderCard(
                            subscription: subscription,
                            pointsCount: group.configs.count,
                            available: availabilityText(subscription, pings: pings),
                            collapsed: query.isEmpty && !filtering && collapsedGroups.contains(group.id),
                            refreshing: state.isRefreshingSubscriptions,
                            narrow: narrow,
                            onToggle: { toggleGroup(group.id) },
                            onRefresh: { Task { await state.refreshSubscription(subscription) } },
                            onDelete: {
                                deletion = Deletion(id: subscription.id, title: "Удалить подписку «\(state.aliases[subscription.id] ?? subscription.name)»?",
                                    last: state.configs.allSatisfy { $0.subscriptionId == subscription.id }) {
                                    state.deleteSubscription(subscription)
                                }
                            }
                        )
                    } else {
                        manualGroupHeader(count: group.configs.count, id: group.id)
                    }
                    if filtering || !query.isEmpty || !collapsedGroups.contains(group.id) {
                        ForEach(group.configs) { cfg in
                            PointRow(
                                config: cfg,
                                ping: pings[cfg.outboundTag],
                                checkedAt: state.checkedAt(cfg.outboundTag),
                                isSelected: state.smartMode == .manual && cfg.id == state.selectedId,
                                isActive: state.vpn.state == .on && cfg.id == activeId,
                                isChecking: cfg.outboundTag == state.engine.phase?.tag,
                                narrow: narrow,
                                onSelect: { Task { await state.selectPoint(cfg.id) } },
                                // Точки подписки по одному не удаляем:
                                // удаляется вся подписка из её карточки.
                                onDelete: group.subscription == nil ? {
                                    deletion = Deletion(id: cfg.id, title: "Удалить точку «\(cfg.name)»?",
                                        last: state.configs.count == 1) { state.delete(cfg) }
                                } : nil
                            )
                            .disabled(!state.canChangeConnectionSettings)
                        }
                    }
                }
            }
        }
        .padding(12)
    }

    private func manualGroupHeader(count: Int, id: String) -> some View {
        Button { toggleGroup(id) } label: {
            HStack(spacing: 8) {
                Image(systemName: query.isEmpty && !filtering && collapsedGroups.contains(id) ? "chevron.right" : "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                Text("Добавленные вручную")
                    .font(.system(size: 12, weight: .semibold))
                Text("\(count)")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Lime.textFaint)
                Spacer()
            }
            .foregroundStyle(Lime.textMuted)
            .padding(.horizontal, 4)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var addButton: some View {
        Button { showImport = true } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .bold))
                Text(narrow ? "Добавить точку" : "Добавить точку или подписку")
                    .font(.system(size: 13, weight: .bold))
            }
            .foregroundStyle(Lime.acidDim)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(Lime.acid.opacity(0.04), in: RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    .foregroundStyle(Color(hex: 0x536B32))
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Добавить точку или подписку")
        .padding(12)
    }

    private var importSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Импорт")
                .font(.headline)
            Text("Ссылка на точку, список конфигов или HTTPS URL подписки")
                .font(.caption)
                .foregroundStyle(Lime.textMuted)
            TextEditor(text: $importText)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 120)
                .scrollContentBackground(.hidden)
                .background(Lime.ink)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            Text("VLESS, VMess, Trojan, Shadowsocks, Hysteria2, TUIC, SOCKS, HTTP(S), WireGuard, AnyTLS и Naive. WireGuard выбирается вручную.")
                .font(.system(size: 11.5))
                .foregroundStyle(Lime.textFaint)
            if let error = state.importError {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundStyle(Color(hex: 0xF0B2A9))
                    .fixedSize(horizontal: false, vertical: true)
            }
            let actions = narrow ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 8)) : AnyLayout(HStackLayout())
            actions {
                Button("Отмена", role: .cancel) { showImport = false }
                    .keyboardShortcut(.cancelAction)
                if !narrow { Spacer() }
                Button("Импортировать") {
                    Task {
                        if await state.importText(importText) {
                            importText = ""
                            showImport = false
                        }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tint(Lime.acid)
                .disabled(importText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || state.isRefreshingSubscriptions)
                if state.isRefreshingSubscriptions {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(narrow ? 14 : 20)
        .frame(width: narrow ? 228 : 420)
        .background(Lime.panel)
    }


}

/// Сегмент режимов в стиле прототипа: кислотная заливка активного.
private struct ModeSegmented: View {
    @Binding var selection: AppState.SmartMode

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AppState.SmartMode.allCases) { mode in
                let active = selection == mode
                Button { selection = mode } label: {
                    Text(mode.title)
                        .font(.system(size: 13, weight: active ? .bold : .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                        .foregroundStyle(active ? Lime.acidDeep : Lime.textMuted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(
                            active ? Lime.acid : Color.clear,
                            in: RoundedRectangle(cornerRadius: 10)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Lime.segmentBg, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Lime.line))
    }
}

private struct PointRow: View {
    @EnvironmentObject private var state: AppState
    @State private var showActions = false
    @AppStorage("autoPreferred") private var preferred = ""
    private var tag: String { config.outboundTag }
    @ViewBuilder private var actions: some View {
        Button(preferred == tag ? "Убрать предпочтение в Авто" : "Предпочитать в режиме Авто") {
            preferred = preferred == tag ? "" : tag
            if preferred == tag { state.showToast("Авто начнёт с этой точки. При сбое выберет другую.") }
        }
        Button("Подключиться вручную") { Task { await state.connectManually(config.id) } }
        Button(state.favorites.contains(tag) ? "Убрать из избранного" : "В избранное") {
            if !state.favorites.insert(tag).inserted { state.favorites.remove(tag) }
        }
        Button(state.pinned.contains(tag) ? "Открепить" : "Закрепить") {
            if !state.pinned.insert(tag).inserted { state.pinned.remove(tag) }
        }
        Button(expanded ? "Скрыть подробности" : "Подробнее") { expanded.toggle() }
    }

    let config: ConfigStore.StoredConfig
    let ping: Int?
    let checkedAt: Date?
    @State private var expanded = false
    let isSelected: Bool
    let isActive: Bool
    let isChecking: Bool
    let narrow: Bool
    let onSelect: () -> Void
    let onDelete: (() -> Void)?
    @State private var hover = false

    private var host: String {
        config.server.contains(":") && !config.server.hasPrefix("[")
            ? "[\(config.server)]"
            : config.server
    }

    private var latency: String {
        ping.map { "\($0) мс" } ?? (checkedAt == nil ? "—" : "Нет связи")
    }

    private var transport: String {
        guard let json = try? parseConfig(input: config.rawUri).singboxOutbound,
              let data = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { return "—" }
        return (data["transport"] as? [String: Any])?["type"] as? String
            ?? (["WireGuard", "TUIC", "Hysteria2"].contains(config.protocolLabel) ? "UDP" : "TCP")
    }

    var body: some View {
        Button {
            if state.smartMode == .manual { onSelect() } else { showActions = true }
        } label: {
            HStack(spacing: 10) {
                ProtocolTile(label: config.protocolLabel, active: isActive)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        if state.pinned.contains(tag) { Image(systemName: "pin.fill").foregroundStyle(Lime.acid) }
                        if state.favorites.contains(tag) { Image(systemName: "star.fill").foregroundStyle(Lime.amb) }
                        Text(config.name)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Lime.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .layoutPriority(1)
                        Spacer(minLength: 0)
                        if hover, let onDelete {
                            Button(action: onDelete) {
                                Image(systemName: "trash")
                                    .font(.caption)
                                    .foregroundStyle(Lime.amb)
                            }
                            .buttonStyle(.plain)
                        }
                        if !narrow {
                            Text(latency)
                                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                .foregroundStyle(Lime.pingColor(ping))
                                .fixedSize()
                            PingBars(ping: ping)
                        }
                        if isSelected {
                            Image(systemName: "checkmark").foregroundStyle(Lime.textMuted).help("Ручной выбор")
                        }
                    }
                    Button { expanded.toggle() } label: {
                        Label(config.protocolLabel, systemImage: expanded ? "chevron.down" : "chevron.right")
                            .font(.caption).foregroundStyle(Lime.textMuted)
                    }.buttonStyle(.plain).help("Подробности точки")
                    if narrow { Text(latency).font(.caption.monospacedDigit()) }
                    if expanded {
                        Text("\(host):\(String(config.port)) · \(transport)")
                            .font(.caption).foregroundStyle(Lime.textMuted)
                        if let summary = QualityHistoryStore.shared.summary(tag) { Text(summary) }
                        if preferred == tag { Text("Предпочтительная точка в Авто") }
                        if isActive { Text(state.choiceReason) }
                        Text(checkedAt.map { "Замер: \($0.formatted())" } ?? "Нет замера")
                            .font(.caption2).foregroundStyle(Lime.textFaint)
                    }
                    if isChecking {
                        Label("Проверяется", systemImage: "ellipsis.circle")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Lime.amb)
                    } else if isActive {
                        Label("Активная точка", systemImage: "circle.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Lime.acid)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(isActive ? Lime.acid.opacity(0.08) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(isActive ? Lime.acid.opacity(0.5) : Lime.line, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contextMenu { actions }
        .confirmationDialog(config.name, isPresented: $showActions, titleVisibility: .visible) { actions }
        .onHover { hover = $0 }
    }
}

/// Однотонный чип с короткой меткой протокола (аналог FlagDot из прототипа).
private struct ProtocolTile: View {
    let label: String
    let active: Bool

    private var short: String {
        switch label.lowercased() {
        case let s where s.contains("vless"): return "VL"
        case let s where s.contains("vmess"): return "VM"
        case let s where s.contains("trojan"): return "TR"
        case let s where s.contains("hysteria") || s.contains("hy2"): return "H2"
        case let s where s.contains("tuic"): return "TU"
        case let s where s.contains("wireguard"): return "WG"
        case let s where s.contains("anytls"): return "AT"
        case let s where s.contains("naive"): return "NA"
        case let s where s.contains("shadowsocks"): return "SS"
        case let s where s.contains("socks"): return "SK"
        case let s where s.contains("http"): return "HT"
        default: return String(label.prefix(2)).uppercased()
        }
    }

    var body: some View {
        Text(short)
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(active ? Lime.acidDeep : Lime.chipText)
            .frame(width: 40, height: 40)
            .background(active ? Lime.acid : Lime.chipBg, in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(active ? Lime.acid : Lime.chipBorder)
            )
    }
}

/// Пинг-бары по семантике Lime.pingColor (<40 / <80 / <130 мс).
private struct PingBars: View {
    let ping: Int?

    private var level: Int {
        guard let ping else { return 0 }
        switch ping {
        case ..<40: return 4
        case 40..<80: return 3
        case 80..<130: return 2
        default: return 1
        }
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(0..<4, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(i < level ? Lime.pingColor(ping) : Lime.text.opacity(0.12))
                    .frame(width: 3, height: [6.5, 9.5, 12, 14][i])
            }
        }
        .frame(height: 14)
    }
}


/// Карточка подписки/провайдера над группой его точек: название, время
/// обновления, израсходованный трафик, срок окончания и объявление —
/// данные из заголовков подписки (profile-title, subscription-userinfo, …).
private struct SubscriptionProviderCard: View {
    let subscription: ConfigStore.StoredSubscription
    @EnvironmentObject private var state: AppState
    @State private var details = false
    private var name: String { state.aliases[subscription.id] ?? subscription.name }
    let pointsCount: Int
    let available: String?
    let collapsed: Bool
    let refreshing: Bool
    let narrow: Bool
    let onToggle: () -> Void
    let onRefresh: () -> Void
    let onDelete: () -> Void

    private static let updatedFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "dd.MM.yyyy HH:mm"
        return formatter
    }()

    private static let expiryFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "dd.MM.yyyy"
        return formatter
    }()

    private static func formatBytes(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .file)
    }

    private var metadataLayout: AnyLayout {
        narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
    }

    private var visible: Bool { details && !collapsed }

    private var disclosure: some View {
        let title = visible ? "Свернуть сведения о подписке" : "Развернуть сведения о подписке"
        return Button { details.toggle() } label: {
            Image(systemName: visible ? "chevron.up" : "ellipsis")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Lime.acid)
                .frame(width: 38, height: 20)
                .background(Lime.ink.opacity(0.5), in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(title).accessibilityLabel(title)
    }

    var body: some View {
        let announcement = subscription.announce?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let notice: String? = (collapsed || announcement.isEmpty ? nil : announcement)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Button(action: onToggle) {
                    HStack(spacing: 6) {
                        Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                            .font(.system(size: 10, weight: .bold))
                        Text(name).font(.system(size: 13, weight: .bold)).lineLimit(1).help(name)
                        Text("\(pointsCount)").font(.caption.monospacedDigit()).foregroundStyle(Lime.chipText)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
                if !collapsed && notice == nil && !visible { disclosure }
                Button(action: onRefresh) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Lime.chipText)
                .disabled(refreshing)
                .help("Обновить подписку")
            }

            if let available { Text(available).font(.caption).foregroundStyle(Lime.chipText) }
            if let expiry = subscription.expiresAt {
                let days = Int(ceil(expiry.timeIntervalSinceNow / 86400))
                if visible || days <= 3 {
                    Label(days <= 0 ? "Подписка истекла" : "Осталось дней: \(days) · до \(Self.expiryFormatter.string(from: expiry))",
                          systemImage: days <= 3 ? "exclamationmark.triangle" : "calendar")
                        .font(.caption).foregroundStyle(days <= 3 ? Lime.amb : Lime.textMuted)
                }
            }
            if let notice {
                Text(notice)
                    .font(.caption).foregroundStyle(Lime.chipText)
                    .lineLimit(visible ? nil : 2).fixedSize(horizontal: false, vertical: true)
            }
            if visible {
                HStack(spacing: 12) {
                    Text("Подписка").font(.caption.weight(.semibold))
                    Spacer()
                    if let supportURL = subscription.supportURL, let url = URL(string: supportURL) {
                        Button { NSWorkspace.shared.open(url) } label: {
                            Image(systemName: "paperplane")
                                .font(.system(size: 12))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Lime.chipText)
                        .help("Поддержка провайдера")
                    }
                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Lime.amb)
                    .help("Удалить подписку и все её точки")
                }.padding(.vertical, 4)
                if let used = subscription.usedBytes {
                    if let total = subscription.totalBytes, total > 0 {
                        Text("\(Self.formatBytes(used)) / \(Self.formatBytes(total))").font(.caption.monospacedDigit())
                        ProgressView(value: Double(min(used, total)), total: Double(total)).tint(Lime.acid)
                    } else {
                        Text(Self.formatBytes(used) + (subscription.totalBytes == 0 ? " / ∞" : "")).font(.caption)
                    }
                } else if let total = subscription.totalBytes, total > 0 {
                    Text("Лимит: \(Self.formatBytes(total))").font(.caption)
                }
                if let date = subscription.updatedAt {
                    metadataLayout {
                        Text("Обновлено: \(Self.updatedFormatter.string(from: date))")
                        if let hours = subscription.updateIntervalHours { Text("Интервал: \(hours) ч") }
                    }.font(.caption).foregroundStyle(Lime.textMuted)
                    Text("Следующее обновление: \(Self.updatedFormatter.string(from: subscription.nextRefresh))")
                        .font(.caption).foregroundStyle(Lime.textMuted)
                }
            }
            if !collapsed && (notice != nil || visible) {
                disclosure.frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Lime.chipBg, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Lime.chipBorder))
    }
}

final class FilterAction: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, checked: Bool = false, action: @escaping () -> Void) {
        handler = action
        super.init(title: title, action: #selector(selectItem), keyEquivalent: "")
        target = self
        state = checked ? .on : .off
    }

    required init(coder: NSCoder) { fatalError("Programmatic menu item") }

    @objc private func selectItem() { handler() }
}
