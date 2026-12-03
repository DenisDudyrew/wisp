import AppKit
import SwiftUI

@main
struct WispApp: App {
    @StateObject private var state = AppState()

    var body: some Scene {
        WindowGroup("Wisp", id: "main") {
            ContentView()
                .environmentObject(state)
                .frame(minWidth: 720, minHeight: 480)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 820, height: 540)

        MenuBarExtra {
            MenuBarView()
                .environmentObject(state)
        } label: {
            MenuBarIcon(state: state.vpn.state)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Иконка в меню-баре: контурная точка, залитая лаймом при подключении.
struct MenuBarIcon: View {
    let state: VPNManager.State

    var body: some View {
        let filled = state == .on
        Image(systemName: filled ? "circle.fill" : "circle")
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(state == .off ? .secondary : .primary)
            .accessibilityLabel(filled ? "Wisp: подключено" : "Wisp")
    }
}

struct MenuBarView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Wisp").font(.headline).tracking(-0.5)
                Spacer()
                statusText
            }
            if let cfg = state.activeConfig ?? state.selectedConfig {
                Text(cfg.name)
                    .font(.subheadline)
                    .foregroundStyle(Lime.textMuted)
                    .lineLimit(1)
            }
            Button(action: { Task { await state.vpn.toggle() } }) {
                Text(buttonTitle)
                    .font(.system(.body, weight: .bold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Lime.acid)
            .controlSize(.large)
            .disabled(state.vpn.state == .connecting || state.vpn.state == .disconnecting)
            Button("Открыть Wisp") {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "main")
            }
            .buttonStyle(.plain)
            .foregroundStyle(Lime.acidDim)
            Button("Вопрос или отзыв") {
                NSWorkspace.shared.open(URL(string: "https://github.com/DenisDudyrew/wisp/issues/new")!)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Lime.textMuted)
        }
        .padding(14)
        .frame(width: 260)
        .background(Lime.ink)
    }

    private var statusText: some View {
        let (text, color): (String, Color) = switch state.vpn.state {
        case .on: ("Подключено", Lime.acid)
        case .connecting: ("Думаю…", Lime.amb)
        case .verifying: ("Проверяю трафик…", Lime.amb)
        case .degraded: ("Сбой VPN", Lime.amb)
        case .disconnecting: ("Отключаю…", Lime.amb)
        case .off: ("Не в сети", Lime.textMuted)
        case .error: ("Ошибка", Color(hex: 0xF0B2A9))
        }
        return Text(text).font(.caption).foregroundStyle(color)
    }

    private var buttonTitle: String {
        state.vpn.state.canDisconnect ? "Отключить" : "Подключить"
    }
}
