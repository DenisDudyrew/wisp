import SwiftUI

/// Левая колонка: одна огромная кнопка + статус.
struct ConnectView: View {
    @EnvironmentObject var state: AppState
    @State private var pulse = false

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            bigButton
            statusBlock
            Spacer()
            if let cfg = state.selectedConfig {
                HStack(spacing: 8) {
                    Circle().fill(Lime.acid).frame(width: 6, height: 6)
                    Text(cfg.name)
                        .font(.subheadline)
                        .foregroundStyle(Lime.textMuted)
                    Text(cfg.protocolLabel)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Lime.chipBg, in: Capsule())
                        .overlay(Capsule().stroke(Lime.chipBorder))
                        .foregroundStyle(Lime.chipText)
                }
            } else {
                Text("Добавь первую точку справа →")
                    .font(.subheadline)
                    .foregroundStyle(Lime.textFaint)
            }
        }
        .padding(32)
    }

    private var bigButton: some View {
        let on = state.vpn.state == .on
        let busy = state.vpn.state == .connecting || state.vpn.state == .disconnecting
        return Button {
            Task { await state.vpn.toggle() }
        } label: {
            ZStack {
                Circle()
                    .fill(on ? Lime.acid : Color.clear)
                    .overlay(
                        Circle().stroke(Lime.acid, lineWidth: on ? 0 : 2)
                    )
                    .shadow(color: Lime.acid.opacity(on || busy ? 0.5 : 0.25),
                            radius: pulse ? 28 : 14)
                if busy {
                    ProgressView()
                        .controlSize(.large)
                        .tint(Lime.acid)
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "power")
                            .font(.system(size: 34, weight: .bold))
                        Text(on ? "Ты в сети" : "Тапни — и ты в сети")
                            .font(.system(size: 13, weight: .semibold))
                            .multilineTextAlignment(.center)
                    }
                    .foregroundStyle(on ? Lime.acidDeep : Lime.acid)
                }
            }
            .frame(width: 180, height: 180)
            .scaleEffect(pulse ? 1.02 : 1.0)
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .onAppear {
            withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }

    private var statusBlock: some View {
        Group {
            switch state.vpn.state {
            case .on:
                Text("Подключено")
                    .font(.title3.weight(.bold)).tracking(-0.3)
                    .foregroundStyle(Lime.acid)
            case .connecting:
                Text("Подбираю лучшую точку…")
                    .font(.title3.weight(.bold)).tracking(-0.3)
                    .foregroundStyle(Lime.amb)
            case .disconnecting:
                Text("Отключаю…")
                    .font(.title3.weight(.bold)).tracking(-0.3)
                    .foregroundStyle(Lime.textMuted)
            case .off:
                Text("Сейчас ты без VPN")
                    .font(.title3.weight(.bold)).tracking(-0.3)
                    .foregroundStyle(Lime.textMuted)
            case .error(let msg):
                Text(msg)
                    .font(.callout)
                    .foregroundStyle(Color(hex: 0xF0B2A9))
                    .multilineTextAlignment(.center)
            }
        }
    }
}
