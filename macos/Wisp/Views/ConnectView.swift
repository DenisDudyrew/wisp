import SwiftUI

struct ConnectView: View {
    @EnvironmentObject var state: AppState

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum Layout { case expanded, compact }

    let layout: Layout
    let showsAction: Bool
    let narrow: Bool
    var wide = false
    var openSettings: (() -> Void)?

    private var vpnState: VPNManager.State { state.vpn.state }
    private var isConnected: Bool { vpnState == .on }
    private var isBusy: Bool { vpnState == .connecting || vpnState == .disconnecting }
    private var isChecking: Bool {
        vpnState == .verifying || state.engine.phase.map { $0 != .waiting } == true
    }

    var body: some View {
        switch layout {
        case .expanded: expanded
        case .compact: compact
        }
    }

    private var expanded: some View {
        let layout = wide ? AnyLayout(HStackLayout(spacing: 24)) : AnyLayout(VStackLayout(spacing: 10))
        return layout {
            roundButton
            VStack(alignment: wide ? .leading : .center, spacing: 6) {
                statusLabel
                    .font(.subheadline.weight(.semibold))
                pointLabel
                if isConnected, let startedAt = state.vpn.connectedAt {
                    TimelineView(.periodic(from: startedAt, by: 1)) { context in
                        let statisticsLayout = narrow
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                            : AnyLayout(HStackLayout(spacing: 14))
                        statisticsLayout {
                            stat("Приём", value: rate(state.stats.downMbps), icon: "arrow.down")
                            stat("Отправка", value: rate(state.stats.upMbps), icon: "arrow.up")
                            stat("В сети", value: uptime(from: startedAt, to: context.date), icon: "timer")
                        }
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Lime.textMuted)
                    }
                }
            }
            if wide { Spacer(minLength: 0) }
        }
        .padding(.horizontal, wide ? 24 : 12)
        .padding(.vertical, narrow ? 12 : 16)
        .frame(maxWidth: .infinity)
        .background {
            let shape = RoundedRectangle(cornerRadius: 18)
            shape
                .fill(Lime.ink)
                .overlay {
                    shape.fill(RadialGradient(
                        colors: [Lime.acid.opacity(isConnected ? 0.19 : 0.09), .clear],
                        center: .init(x: 0.5, y: 0.37),
                        startRadius: 10,
                        endRadius: 145
                    ))
                }
                .overlay { shape.strokeBorder(Lime.line) }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }

    private var roundButton: some View {
        Button(action: toggle) {
            ZStack {
                Circle()
                    .fill(isConnected ? AnyShapeStyle(Lime.connectGradient) : AnyShapeStyle(Lime.chipBg))
                    .overlay { Circle().strokeBorder(Lime.acid.opacity(isConnected ? 0.4 : 0.27)) }
                    .shadow(color: Lime.acid.opacity(isConnected ? 0.22 : 0.08), radius: 16)
                if isChecking {
                    TimelineView(.animation(paused: reduceMotion)) { tick in
                        Circle().trim(from: 0, to: 0.72)
                            .stroke(statusColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(reduceMotion ? -90 : tick.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2) * 180))
                    }
                }
                if isBusy && !reduceMotion {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Lime.acid)
                } else {
                    Image(systemName: "power")
                    .font(.system(size: wide ? 40 : 32, weight: .medium))
                        .foregroundStyle(isConnected ? Lime.acidDeep : Lime.acid)
                }
            }
            .frame(width: buttonSize, height: buttonSize)
            .contentShape(Circle())
        }
        .buttonStyle(PowerButtonStyle())
        .disabled(!state.canToggleConnection || !showsAction)
        .accessibilityLabel(actionTitle)
        .accessibilityHidden(!showsAction)
        .allowsHitTesting(showsAction)
        .help(actionTitle)
        .opacity(showsAction ? 1 : 0)
    }

    private var buttonSize: CGFloat { wide ? 112 : (narrow ? 76 : 92) }

    private var compact: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("Wisp")
                    .font(.title3.bold())
                statusLabel
                .font(.caption)
                .lineLimit(1)
                .help(statusTitle)
                .opacity(showsAction ? 1 : 0)
                .accessibilityHidden(!showsAction)
                Spacer(minLength: 0)
                Button(action: toggle) {
                    Group {
                        if narrow {
                            Image(systemName: "power")
                        } else {
                            Label(actionTitle, systemImage: "power")
                        }
                    }
                    .font(.system(.body, weight: .semibold))
                    .padding(.horizontal, 3)
                }
                .buttonStyle(.borderedProminent)
                .tint(vpnState.canDisconnect ? Lime.chipBg : Lime.acid)
                .foregroundStyle(vpnState.canDisconnect ? Lime.text : Lime.acidDeep)
                .controlSize(.regular)
                .disabled(!state.canToggleConnection || !showsAction)
                .allowsHitTesting(showsAction)
                .accessibilityHidden(!showsAction)
                .accessibilityLabel(actionTitle)
                .help(actionTitle)
                .opacity(showsAction ? 1 : 0)
                if let openSettings {
                    Button(action: openSettings) {
                        Image(systemName: "gearshape")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(Lime.acid)
                            .frame(width: 28, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Настройки").help("Настройки (⌘,)")
                }
            }
            .frame(height: 32)

            if showsAction, vpnState.canDisconnect { pointLabel }
            if case .error(let message) = vpnState {
                connectionMessageArea(message, color: Color(hex: 0xF0B2A9))
            } else if case .degraded(let message) = vpnState, state.engine.phase == nil {
                connectionMessageArea(message, color: Lime.amb)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }

    private var statusLabel: some View {
        HStack(spacing: 5) {
            if isChecking && !reduceMotion {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
                Text(statusTitle)
            } else {
                Label(statusTitle, systemImage: isConnected ? "circle.fill" : "circle")
            }
        }
        .foregroundStyle(statusColor)
    }

    @ViewBuilder
    private var pointLabel: some View {
        let candidate = state.engine.phase?.tag
        let point = if let candidate {
            state.configs.first { $0.outboundTag == candidate }
        } else if isConnected {
            state.activeConfig
        } else if !vpnState.canDisconnect && !isBusy {
            state.selectedConfig
        } else {
            nil as ConfigStore.StoredConfig?
        }
        if let point {
            let latency = state.pings[point.outboundTag].map { " · \($0) мс" } ?? ""
            let title = isConnected && candidate == nil ? "Выход VPN: \(point.name)\(latency)" : point.name
            Text(title)
                .font(.caption)
                .foregroundStyle(Lime.textMuted)
                .lineLimit(1)
                .help(title)
        }
    }

    private func toggle() {
        Task { await state.toggleConnection() }
    }

    @ViewBuilder
    private func connectionMessageArea(_ message: String, color: Color) -> some View {
        if narrow {
            ViewThatFits(in: .vertical) {
                connectionMessage(message, color: color)
                ScrollView { connectionMessage(message, color: color) }
            }
            .frame(maxHeight: 105)
        } else {
            connectionMessage(message, color: color)
        }
    }

    private func connectionMessage(_ message: String, color: Color) -> some View {
        Text(message)
            .font(.callout)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Lime.panel, in: RoundedRectangle(cornerRadius: 10))
            .textSelection(.enabled)
    }

    private var statusTitle: String { state.connectionTitle(narrow: narrow) }
    private var statusColor: Color { state.connectionColor }

    private var actionTitle: String {
        if state.isApplyingConnectionSettings, vpnState == .connecting { return "Переподключение…" }
        return switch vpnState {
        case .connecting: "Подключение…"
        case .disconnecting: "Отключение…"
        default: vpnState.canDisconnect ? "Отключить VPN" : "Подключить VPN"
        }
    }

    private func stat(_ label: String, value: String, icon: String) -> some View {
        Label(value, systemImage: icon)
            .accessibilityLabel(label)
            .accessibilityValue(value)
            .help(label)
    }

    private func rate(_ value: Double?) -> String {
        value.map { "\($0.formatted(.number.precision(.fractionLength(1)))) Мбит/с" } ?? "— Мбит/с"
    }

    private func uptime(from start: Date, to end: Date) -> String {
        let seconds = max(0, Int(end.timeIntervalSince(start)))
        return String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }
}

private struct PowerButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isEnabled ? (configuration.isPressed ? 0.77 : 1) : 0.48)
    }
}

extension AppState {
    func connectionTitle(narrow: Bool) -> String {
        if isApplyingConnectionSettings, vpn.state == .connecting { return "Переподключение…" }
        switch engine.phase {
        case .preparing: return "Проверка туннеля…"
        case .candidate(_, let index, let total, let retrying):
            return retrying ? "Повтор \(index) из \(total)…" : "Поиск \(index) из \(total)…"
        case .verifying(_, let retrying):
            return retrying ? "Повтор проверки трафика…" : "Проверка трафика…"
        case .waiting: return "Пауза перед повтором"
        case nil: break
        }
        return switch vpn.state {
        case .off:
            configs.isEmpty ? "Добавьте точку для подключения" : "Не подключено"
        case .connecting: "Подключение…"
        case .verifying: "Проверка трафика…"
        case .on: "Подключено"
        case .degraded: "Сбой VPN"
        case .disconnecting: "Отключение…"
        case .error: narrow ? "Ошибка VPN" : "Ошибка подключения"
        }
    }

    var connectionColor: Color {
        if engine.phase != nil { return Lime.amb }
        return switch vpn.state {
        case .on: Lime.acid
        case .connecting, .verifying, .degraded, .disconnecting: Lime.amb
        case .off: Lime.textMuted
        case .error: Color(hex: 0xF0B2A9)
        }
    }
}
