import AppKit
import SwiftUI

@MainActor
final class WispAppDelegate: NSObject, NSApplicationDelegate {
    private var quitting = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !quitting else { return .terminateLater }
        quitting = true
        Task {
            await VPNManager.shared.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

@main
struct WispApp: App {
    @NSApplicationDelegateAdaptor(WispAppDelegate.self) private var delegate
    @StateObject private var state = AppState()

    var body: some Scene {
        WindowGroup("Wisp", id: "main") {
            ContentView()
                .environmentObject(state)
                .frame(minWidth: 230, minHeight: 480)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 540, height: 620)

        .commands {
            CommandGroup(replacing: .appSettings) { OpenSettingsCommand() }
        }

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
            .symbolRenderingMode(.palette)
            .foregroundStyle(filled ? Lime.acid : .white)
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
            if let cfg = state.vpn.state.canDisconnect ? state.activeConfig : state.selectedConfig {
                Text(cfg.name)
                    .font(.subheadline)
                    .foregroundStyle(Lime.textMuted)
                    .lineLimit(1)
            }
            Button(action: { Task { await state.toggleConnection() } }) {
                Text(buttonTitle)
                    .font(.system(.body, weight: .bold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Lime.acid)
            .controlSize(.large)
            .disabled(!state.canToggleConnection)
            if state.configs.isEmpty && !state.vpn.state.canDisconnect {
                Text("Добавьте точку в Wisp для подключения")
                    .font(.caption)
                    .foregroundStyle(Lime.textMuted)
            }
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
        case .connecting: ("Подключение…", Lime.amb)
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
