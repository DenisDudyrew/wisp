import SwiftUI

struct ConnectView: View {
    @EnvironmentObject var state: AppState

    enum Layout { case expanded, compact }

    let layout: Layout
    let showsAction: Bool
    let narrow: Bool

    private var vpnState: VPNManager.State { state.vpn.state }
    private var isConnected: Bool { vpnState == .on }
    private var isBusy: Bool { vpnState == .connecting || vpnState == .disconnecting }

    var body: some View {
        switch layout {
        case .expanded: expanded
        case .compact: compact
        }
    }

    private var expanded: some View {
        VStack(spacing: 10) {
            roundButton
            VStack(spacing: 4) {
                statusLabel
                    .font(.subheadline.weight(.semibold))
                if let point = vpnState.canDisconnect ? state.activeConfig : state.selectedConfig {
                    Text(point.name)
                        .font(.caption)
                        .foregroundStyle(Lime.textMuted)
                        .lineLimit(1)
                        .help(point.name)
                }
            }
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
        .padding(.horizontal, 12)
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
                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Lime.acid)
                } else {
                    Image(systemName: "power")
                        .font(.system(size: 32, weight: .medium))
                        .foregroundStyle(isConnected ? Lime.acidDeep : Lime.acid)
                }
            }
            .frame(width: narrow ? 76 : 92, height: narrow ? 76 : 92)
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

    private var compact: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("Wisp")
                    .font(.title3.bold())
                Group {
                    if narrow {
                        Text(statusTitle)
                            .foregroundStyle(statusColor)
                    } else {
                        statusLabel
                    }
                }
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
            }
            .frame(height: 32)

            if case .error(let message) = vpnState {
                connectionMessageArea(message, color: Color(hex: 0xF0B2A9))
            } else if case .degraded(let message) = vpnState {
                connectionMessageArea(message, color: Lime.amb)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }

    private var statusLabel: some View {
        Label(statusTitle, systemImage: isConnected ? "circle.fill" : "circle")
            .foregroundStyle(statusColor)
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

    private var statusTitle: String {
        switch vpnState {
        case .off:
            state.configs.isEmpty ? "Добавьте точку для подключения" : "Не подключено"
        case .connecting: "Подключение…"
        case .verifying: "Проверка трафика…"
        case .on: "Подключено"
        case .degraded: "Сбой VPN"
        case .disconnecting: "Отключение…"
        case .error: narrow ? "Ошибка VPN" : "Ошибка подключения"
        }
    }

    private var statusColor: Color {
        switch vpnState {
        case .on: Lime.acid
        case .connecting, .verifying, .degraded, .disconnecting: Lime.amb
        case .off: Lime.textMuted
        case .error: Color(hex: 0xF0B2A9)
        }
    }

    private var actionTitle: String {
        switch vpnState {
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
