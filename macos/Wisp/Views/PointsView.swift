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

struct PointsView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var controlActiveState
    @AppStorage(SharedConfig.DefaultsKey.pointSortOrder) private var sortOrder = PointSortOrder.name
    @State private var showImport = false
    @State private var showRoutes = false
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

    private var shouldRefreshPings: Bool { controlActiveState == .key && state.canMeasurePings }

    private enum ScrollSpace { case points }

    /// Точки группируются по подпискам (как в Happ): у каждой подписки своя
    /// карточка провайдера, вручную добавленные точки — отдельной группой.
    private struct PointGroup: Identifiable {
        let id: String
        let subscription: ConfigStore.StoredSubscription?
        let configs: [ConfigStore.StoredConfig]
    }

    private var pointGroups: [PointGroup] {
        let sorted = sortOrder.sorted(state.configs, pings: state.pings)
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
        guard !query.isEmpty else { return groups }
        return groups.compactMap { group in
            let matches = group.configs.filter { point in
                [point.name, point.server, point.protocolLabel, group.subscription?.name ?? ""]
                    .contains { $0.localizedStandardContains(query) }
            }
            return matches.isEmpty ? nil : PointGroup(id: group.id, subscription: group.subscription, configs: matches)
        }
    }

    private func toggleGroup(_ id: String) {
        guard query.isEmpty else { return }
        if collapsedGroups.contains(id) {
            collapsedGroups.remove(id)
        } else {
            collapsedGroups.insert(id)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ConnectView(layout: .compact, showsAction: showCompactConnection, narrow: narrow)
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
                        list
                    }
                }
            }
            .coordinateSpace(name: ScrollSpace.points)
            if let warning = state.selectionWarning {
                Text(warning).font(.caption).foregroundStyle(Lime.amb).padding(8)
            }
            if let message = state.importError ?? state.importWarning {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(state.importError == nil ? Lime.amb : Color(hex: 0xF0B2A9))
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Lime.panel)
            }
            addButton
        }
        .background(Lime.panel)
        .task(id: shouldRefreshPings) {
            guard shouldRefreshPings else { return }
            while !Task.isCancelled {
                await state.refreshPings()
                try? await Task.sleep(for: .seconds(60))
            }
        }
        .sheet(isPresented: $showImport) {
            importSheet
        }
        .sheet(isPresented: $showRoutes) {
            routesSheet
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

    private func closeSearch() {
        search = ""
        showSearch = false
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
            Menu {
                Picker("Сортировка точек", selection: $sortOrder) {
                    ForEach(PointSortOrder.allCases, id: \.self) { order in
                        Text(order.title).tag(order)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.arrow.down")
                    if !narrow { Text(sortOrder.title) }
                }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Lime.textMuted)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(state.configs.isEmpty)
            .accessibilityLabel("Сортировка точек")
            .help(sortOrder.title)
            Button {
                Task { await state.refreshPings() }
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
            .accessibilityLabel("Проверить задержку точек")
            .help(state.vpn.state.canDisconnect ? "Проверить задержку через точки" : "Измерить TCP-задержку до серверов")
            .disabled(!state.canMeasurePings || state.isMeasuringPings)
            Menu {
                Button("Из буфера обмена") { state.importFromClipboard() }
                    .disabled(state.isRefreshingSubscriptions)
                Button("Вставить вручную…") { showImport = true }
                Button("Маршруты доменов…") { showRoutes = true }
                if narrow, !state.configs.isEmpty, state.smartMode != .manual {
                    Toggle("Уведомлять о смене активной точки", isOn: $state.failoverNotifications)
                }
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
            if !narrow, state.smartMode != .manual {
                Toggle("Уведомлять о смене активной точки", isOn: Binding(
                    get: { state.failoverNotifications },
                    set: { state.failoverNotifications = $0 }
                ))
                .toggleStyle(.checkbox)
                .font(.system(size: 11.5))
                .foregroundStyle(Lime.textMuted)
                .padding(.horizontal, 4)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var modeHint: String {
        switch state.smartMode {
        case .auto: "Режим «Авто»: Wisp ищет рабочую точку по локальному рейтингу."
        case .speed: "Режим «Скорость»: Wisp чаще проверяет трафик активной точки."
        case .stability: "Режим «Стабильность»: Wisp реже проверяет трафик активной точки."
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

    private var list: some View {
        let pings = state.pings
        let groups = pointGroups
        let activeId = state.activeConfig?.id
        return LazyVStack(spacing: 14) {
            if !query.isEmpty && groups.isEmpty { Text("Точки не найдены").font(.caption) }
            ForEach(groups) { group in
                VStack(spacing: 8) {
                    if let subscription = group.subscription {
                        SubscriptionProviderCard(
                            subscription: subscription,
                            pointsCount: group.configs.count,
                            collapsed: query.isEmpty && collapsedGroups.contains(group.id),
                            refreshing: state.isRefreshingSubscriptions,
                            narrow: narrow,
                            onToggle: { toggleGroup(group.id) },
                            onRefresh: { Task { await state.refreshSubscription(subscription) } },
                            onDelete: {
                                deletion = Deletion(id: subscription.id, title: "Удалить подписку «\(subscription.name)»?",
                                    last: state.configs.allSatisfy { $0.subscriptionId == subscription.id }) {
                                    state.deleteSubscription(subscription)
                                }
                            }
                        )
                    } else {
                        manualGroupHeader(count: group.configs.count, id: group.id)
                    }
                    if !query.isEmpty || !collapsedGroups.contains(group.id) {
                        ForEach(group.configs) { cfg in
                            PointRow(
                                config: cfg,
                                ping: pings[cfg.outboundTag],
                                checkedAt: state.checkedAt(cfg.outboundTag),
                                isSelected: cfg.id == state.selectedId,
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
                Image(systemName: query.isEmpty && collapsedGroups.contains(id) ? "chevron.right" : "chevron.down")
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

    private var routesSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Маршруты доменов").font(.headline)
            Text("Один домен в строке. При пересечении правил приоритет у «Всегда через VPN». Изменения применятся при следующем подключении.")
                .font(.caption).foregroundStyle(Lime.textMuted)
            Text("Напрямую, мимо VPN").font(.subheadline.weight(.semibold))
            TextEditor(text: $state.directDomainsText)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 90)
                .scrollContentBackground(.hidden)
                .background(Lime.ink)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            Text("Всегда через VPN").font(.subheadline.weight(.semibold))
            TextEditor(text: $state.proxyDomainsText)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 90)
                .scrollContentBackground(.hidden)
                .background(Lime.ink)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            HStack {
                Spacer()
                Button("Готово") { showRoutes = false }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(Lime.acid)
            }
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
        Button(action: onSelect) {
            HStack(spacing: 10) {
                ProtocolTile(label: config.protocolLabel, active: isActive)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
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
    let pointsCount: Int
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

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button(action: onToggle) {
                    HStack(spacing: 8) {
                        Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                            .font(.system(size: 10, weight: .bold))
                        Text(subscription.name)
                            .font(.system(size: 13, weight: .bold))
                            .lineLimit(1)
                            .help(subscription.name)
                        Text("\(pointsCount)")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(Lime.textFaint)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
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
                Button(action: onRefresh) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Lime.chipText)
                .disabled(refreshing)
                .help("Обновить подписку")
                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Lime.amb)
                .help("Удалить подписку и все её точки")
            }

            metadataLayout {
                if let updatedAt = subscription.updatedAt {
                    Text("Обновлено: \(Self.updatedFormatter.string(from: updatedAt))")
                }
                if let hours = subscription.updateIntervalHours {
                    Text(narrow ? "Автообновление: \(hours) ч" : "· Автообновление: \(hours) ч")
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(Lime.textFaint)

            Text("Следующее обновление: \(Self.updatedFormatter.string(from: subscription.nextRefresh))")
                .font(.caption).foregroundStyle(Lime.textMuted)
            if let failure = subscription.lastFailure {
                Text(failure).font(.caption).foregroundStyle(Lime.amb)
            }

            if let used = subscription.usedBytes {
                metadataLayout {
                    if !narrow {
                        Image(systemName: "info.circle")
                            .font(.system(size: 11))
                    }
                    if let total = subscription.totalBytes, total > 0 {
                        ProgressView(value: Double(used), total: Double(total))
                            .tint(Lime.acid)
                        Text("\(Self.formatBytes(used)) / \(Self.formatBytes(total))")
                    } else {
                        // total = 0 у панелей означает «безлимит».
                        Text("\(Self.formatBytes(used)) / ∞")
                    }
                    if !narrow { Spacer() }
                    if let expiresAt = subscription.expiresAt {
                        Text("Истекает: \(Self.expiryFormatter.string(from: expiresAt))")
                            .foregroundStyle(expiresAt < Date() ? Color(hex: 0xF0B2A9) : Lime.textMuted)
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(Lime.textMuted)
            } else if let expiresAt = subscription.expiresAt {
                Text("Истекает: \(Self.expiryFormatter.string(from: expiresAt))")
                    .font(.system(size: 11))
                    .foregroundStyle(expiresAt < Date() ? Color(hex: 0xF0B2A9) : Lime.textMuted)
            }

            if let announce = subscription.announce {
                Text(announce)
                    .font(.system(size: 11))
                    .foregroundStyle(Lime.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let warning = subscription.importWarning {
                Text(warning)
                    .font(.system(size: 11))
                    .foregroundStyle(Lime.amb)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(Lime.chipBg, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Lime.chipBorder))
    }
}
