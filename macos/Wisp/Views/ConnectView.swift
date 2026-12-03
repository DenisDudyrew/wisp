import SwiftUI

/// Левая колонка: одна огромная кнопка + статус (design-prototype MacApp).
struct ConnectView: View {
    @EnvironmentObject var state: AppState
    @State private var glow = false
    @State private var spin = false
    @State private var stepIdx = 0
    @State private var uptimeNow = Date()

    private var vpnState: VPNManager.State { state.vpn.state }

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            connectButton
            statusLine
                .frame(height: 22)
            statsGrid
            Spacer()
        }
        .padding(32)
        .onAppear {
            withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) {
                glow = true
            }
            withAnimation(.linear(duration: 1.2).repeatForever(autoreverses: false)) {
                spin = true
            }
        }
        .onReceive(Timer.publish(every: 0.9, on: .main, in: .common).autoconnect()) { _ in
            guard vpnState == .connecting else { return }
            stepIdx = (stepIdx + 1) % max(connectSteps.count, 1)
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { now in
            guard vpnState == .on else { return }
            uptimeNow = now
        }
    }

    // MARK: - Кнопка

    private var connectButton: some View {
        let on = vpnState == .on
        let connecting = vpnState == .connecting || vpnState == .verifying
        let busy = vpnState == .connecting || vpnState == .disconnecting
        return Button {
            Task { await state.vpn.toggle() }
        } label: {
            ZStack {
                // свечение
                Circle()
                    .fill(Lime.acid.opacity(on ? 0.35 : connecting ? 0.28 : 0.12))
                    .blur(radius: 34)
                    .frame(width: 260, height: 260)
                    .scaleEffect(glow ? 1.05 : 0.95)
                // кольца сканирования
                if connecting {
                    ScanRing(delay: 0)
                    ScanRing(delay: 0.7)
                }
                // тело
                Circle()
                    .fill(on ? AnyShapeStyle(Lime.acidGradient) : AnyShapeStyle(Lime.acid.opacity(0.07)))
                    .overlay(
                        Circle().stroke(
                            on ? Color.white.opacity(0.45) : Lime.acid.opacity(0.35),
                            lineWidth: 1
                        )
                    )
                    .shadow(color: Lime.acid.opacity(on ? 0.35 : 0), radius: 30)
                    .frame(width: 188, height: 188)
                // вращающийся дуговой бордер
                if connecting {
                    Circle()
                        .stroke(
                            AngularGradient(
                                colors: [.clear, .clear, Lime.acid, .clear],
                                center: .center
                            ),
                            lineWidth: 3
                        )
                        .rotationEffect(.degrees(spin ? 360 : 0))
                        .frame(width: 176, height: 176)
                }
                if busy {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(Lime.acid)
                        .scaleEffect(2.4)
                        .transition(.opacity.combined(with: .scale(scale: 0.6)))
                } else {
                    Image(systemName: "power")
                        .font(.system(size: 56, weight: .semibold))
                        .foregroundStyle(on ? Lime.acidDeep : Lime.acid)
                        .shadow(color: on ? .clear : Lime.acid.opacity(0.45), radius: 12)
                        .transition(.opacity.combined(with: .scale(scale: 0.6)))
                }
            }
            .frame(width: 260, height: 260)
            .contentShape(Circle())
            .animation(.easeInOut(duration: 0.25), value: busy)
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .accessibilityLabel(vpnState.canDisconnect ? "Отключить VPN" : "Подключить VPN")
    }

    private struct ScanRing: View {
        let delay: Double
        @State private var animate = false

        var body: some View {
            Circle()
                .stroke(Lime.acid.opacity(0.5), lineWidth: 1)
                .frame(width: 188, height: 188)
                .scaleEffect(animate ? 1.4 : 1)
                .opacity(animate ? 0 : 0.7)
                .onAppear {
                    withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false).delay(delay)) {
                        animate = true
                    }
                }
        }
    }

    // MARK: - Панель статов

    private func fmtMbps(_ value: Double?) -> String {
        String(format: "%.1f", value ?? 0)
    }

    private func fmtUptime(_ interval: TimeInterval) -> String {
        let s = max(0, Int(interval))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    private var statsGrid: some View {
        let on = vpnState == .on
        let uptime = state.vpn.connectedAt.map { uptimeNow.timeIntervalSince($0) } ?? 0
        return HStack(spacing: 8) {
            statCell(icon: "arrow.down", value: fmtMbps(state.stats.downMbps), caption: "Мбит/с")
            statCell(icon: "arrow.up", value: fmtMbps(state.stats.upMbps), caption: "Мбит/с")
            statCell(icon: "timer", value: fmtUptime(uptime), caption: "в сети")
        }
        .frame(maxWidth: .infinity)
        .opacity(on ? 1 : 0)
        .offset(y: on ? 0 : 8)
        .allowsHitTesting(on)
        .animation(.easeOut(duration: 0.3), value: on)
    }

    private func statCell(icon: String, value: String, caption: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(Lime.acid.opacity(0.8))
            Text(value)
                .font(.system(size: 15, weight: .bold).monospacedDigit())
                .foregroundStyle(Lime.text)
            Text(caption)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Lime.textFaint)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Lime.panel)
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Lime.line, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    // MARK: - Статус

    private var connectSteps: [String] {
        var steps = ["Сканирую точки…"]
        steps += state.configs.prefix(4).map { cfg in
            if let ms = state.pings[cfg.id] {
                return "\(cfg.name) — \(ms) мс ✓"
            }
            return "\(cfg.name)…"
        }
        steps.append("Выбираю лучшую ✨")
        return steps
    }

    @ViewBuilder
    private var statusLine: some View {
        switch vpnState {
        case .connecting:
            Text(connectSteps[min(stepIdx, connectSteps.count - 1)])
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Lime.acid.opacity(0.9))
                .id(stepIdx)
                .transition(.opacity)
                .animation(.easeInOut(duration: 0.25), value: stepIdx)
        case .on:
            if let cfg = state.activeConfig {
                let delay = state.stats.activeDelayMs ?? state.pings[cfg.id]
                let ping = delay.map { " · \($0) мс" } ?? ""
                Text("\(cfg.name)\(ping) · ты в сети ✨")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Lime.text)
            } else {
                Text("Подключено")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Lime.acid)
            }
        case .verifying:
            Text("Проверяю трафик через VPN…")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Lime.acid)
        case .disconnecting:
            Text("Отключаю…")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Lime.textMuted)
        case .off:
            Text("Тапни — и ты в сети")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(Lime.textFaint)
        case .degraded(let message), .error(let message):
            Text(message)
                .font(.callout)
                .foregroundStyle(Color(hex: 0xF0B2A9))
                .multilineTextAlignment(.center)
        }
    }
}
