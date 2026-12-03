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
                let leftPing = pings[left.id] ?? Int.max
                let rightPing = pings[right.id] ?? Int.max
                if leftPing != rightPing { return leftPing < rightPing }
            }
            let order = left.name.localizedStandardCompare(right.name)
            return order == .orderedSame ? left.id < right.id : order == .orderedAscending
        }
    }
}

/// Правая колонка: точки (конфиги) с выбором, импортом, удалением.
struct PointsView: View {
    @EnvironmentObject var state: AppState
    @AppStorage(SharedConfig.DefaultsKey.pointSortOrder) private var sortOrder = PointSortOrder.name
    @State private var showImport = false
    @State private var showRoutes = false
    @State private var importText = ""
    @State private var collapsedGroups: Set<String> = []
    @State private var subscriptionPendingDeletion: ConfigStore.StoredSubscription?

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
        return groups
    }

    private func toggleGroup(_ id: String) {
        if collapsedGroups.contains(id) {
            collapsedGroups.remove(id)
        } else {
            collapsedGroups.insert(id)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Lime.line)
            modePicker
            if state.configs.isEmpty {
                emptyState
            } else {
                list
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
        .sheet(isPresented: $showImport) {
            importSheet
        }
        .sheet(isPresented: $showRoutes) {
            routesSheet
        }
        .alert(item: $subscriptionPendingDeletion) { subscription in
            Alert(
                title: Text("Удалить подписку «\(subscription.name)»?"),
                message: Text("Вместе с ней удалятся все её точки (\(subscription.configIds.count)). Добавить снова можно той же ссылкой."),
                primaryButton: .destructive(Text("Удалить")) {
                    state.deleteSubscription(subscription)
                },
                secondaryButton: .cancel(Text("Отмена"))
            )
        }
    }

    private var header: some View {
        HStack {
            Text("Точки")
                .font(.headline).tracking(-0.3)
            Spacer()
            Menu {
                Picker("Сортировка точек", selection: $sortOrder) {
                    ForEach(PointSortOrder.allCases, id: \.self) { order in
                        Text(order.title).tag(order)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Label(sortOrder.title, systemImage: "arrow.up.arrow.down")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Lime.textMuted)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(state.configs.isEmpty)
            Menu {
                Button("Из буфера обмена") { state.importFromClipboard() }
                Button("Вставить вручную…") { showImport = true }
                Button("Маршруты доменов…") { showRoutes = true }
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
        .padding(.vertical, 12)
    }

    private var modePicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            ModeSegmented(selection: Binding(
                get: { state.smartMode },
                set: { state.smartMode = $0 }
            ))
            Text(modeHint)
                .font(.system(size: 11.5))
                .foregroundStyle(Lime.textFaint)
                .padding(.horizontal, 4)
            if state.smartMode != .manual {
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
        .disabled(state.configs.isEmpty)
    }

    private var modeHint: String {
        switch state.smartMode {
        case .auto: "Режим «Авто»: Wisp сам выбирает лучшую точку и переключает без тебя."
        case .speed: "Режим «Скорость»: приоритет — минимальный отклик."
        case .stability: "Режим «Стабильность»: реже переключаемся между точками."
        case .manual: "Режим «Вручную»: используется только выбранная точка."
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: "antenna.radiowaves.left.and.right.slash")
                .font(.system(size: 28))
                .foregroundStyle(Lime.textFaint)
            Text("Пока пусто")
                .font(.callout.weight(.semibold))
            Text("Кинь ссылку vless:// или подписку —\nразберём сами")
                .font(.caption)
                .foregroundStyle(Lime.textFaint)
                .multilineTextAlignment(.center)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                ForEach(pointGroups) { group in
                    VStack(spacing: 8) {
                        if let subscription = group.subscription {
                            SubscriptionProviderCard(
                                subscription: subscription,
                                pointsCount: group.configs.count,
                                collapsed: collapsedGroups.contains(group.id),
                                refreshing: state.isRefreshingSubscriptions,
                                onToggle: { toggleGroup(group.id) },
                                onRefresh: { Task { await state.refreshSubscription(subscription) } },
                                onDelete: { subscriptionPendingDeletion = subscription }
                            )
                        } else {
                            manualGroupHeader(count: group.configs.count, id: group.id)
                        }
                        if !collapsedGroups.contains(group.id) {
                            ForEach(group.configs) { cfg in
                                PointRow(
                                    config: cfg,
                                    ping: state.pings[cfg.id],
                                    isSelected: cfg.id == state.selectedId,
                                    onSelect: { state.selectedId = cfg.id },
                                    // Точки подписки по одному не удаляем:
                                    // удаляется вся подписка из её карточки.
                                    onDelete: group.subscription == nil ? { state.delete(cfg) } : nil
                                )
                            }
                        }
                    }
                }
            }
            .padding(12)
        }
    }

    private func manualGroupHeader(count: Int, id: String) -> some View {
        Button { toggleGroup(id) } label: {
            HStack(spacing: 8) {
                Image(systemName: collapsedGroups.contains(id) ? "chevron.right" : "chevron.down")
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
                Text("Добавить конфиг / подписку")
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
            HStack {
                Button("Отмена", role: .cancel) { showImport = false }
                    .keyboardShortcut(.cancelAction)
                Spacer()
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
        }
        .padding(20)
        .frame(width: 420)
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
        .padding(20)
        .frame(width: 420)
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
    let isSelected: Bool
    let onSelect: () -> Void
    let onDelete: (() -> Void)?
    @State private var hover = false

    private var host: String {
        config.server.contains(":") && !config.server.hasPrefix("[")
            ? "[\(config.server)]"
            : config.server
    }

    private var details: String {
        "\(config.protocolLabel) · \(host):\(config.port)"
    }

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 10) {
                ProtocolTile(label: config.protocolLabel, active: isSelected)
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
                        Text(ping.map { "\($0) мс" } ?? "—")
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Lime.pingColor(ping))
                            .fixedSize()
                        PingBars(ping: ping)
                        if isSelected {
                            Circle()
                                .fill(Lime.acid)
                                .shadow(color: Lime.acid, radius: 5)
                                .frame(width: 8, height: 8)
                        }
                    }
                    ViewThatFits(in: .horizontal) {
                        Text(details).fixedSize()
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(config.protocolLabel) · порт \(String(config.port))")
                            Text(host).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(Lime.textMuted)
                    .help(details)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(isSelected ? Lime.acid.opacity(0.08) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(isSelected ? Lime.acid.opacity(0.5) : Lime.line, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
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

            HStack(spacing: 6) {
                if let updatedAt = subscription.updatedAt {
                    Text("Обновлено: \(Self.updatedFormatter.string(from: updatedAt))")
                }
                if let hours = subscription.updateIntervalHours {
                    Text("· Автообновление: \(hours) ч")
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(Lime.textFaint)

            if let used = subscription.usedBytes {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 11))
                    if let total = subscription.totalBytes, total > 0 {
                        ProgressView(value: Double(used), total: Double(total))
                            .tint(Lime.acid)
                        Text("\(Self.formatBytes(used)) / \(Self.formatBytes(total))")
                    } else {
                        // total = 0 у панелей означает «безлимит».
                        Text("\(Self.formatBytes(used)) / ∞")
                    }
                    Spacer()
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
