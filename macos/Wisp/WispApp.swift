import AppKit
import SwiftUI

@MainActor
final class WispAppDelegate: NSObject, NSApplicationDelegate {
    private var quitting = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { try? await HelperInstaller.shared.ensureRegistered() }
    }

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
    @AppStorage("showMenuRate") private var showMenuRate = false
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
            if showMenuRate, state.vpn.state == .on, let down = state.stats.downMbps {
                Text("↓ " + menuRate(down))
            } else {
                MenuBarIcon(state: state.vpn.state)
            }
        }
        .menuBarExtraStyle(.window)
    }
}

struct MenuBarIcon: View {
    let state: VPNManager.State

    var body: some View {
        let filled = state == .on
        Image(systemName: filled ? "circle.fill" : "circle")
            .symbolRenderingMode(.palette)
            .foregroundStyle(filled ? Lime.acid : Color.primary)
            .accessibilityLabel(filled ? "Wisp: подключено" : "Wisp")
    }
}

private func menuRate(_ mbps: Double?) -> String {
    mbps.map { "\($0.formatted(.number.precision(.fractionLength(1)))) Мбит/с" } ?? "— Мбит/с"
}

struct MenuBarView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.openWindow) private var openWindow
    @State private var choosingPoint = false
    @State private var hovered: String?
    private var connected: Bool { state.vpn.state == .on }

    var body: some View {
        Group {
            if choosingPoint { pointList } else { actions }
        }
        .onDisappear { choosingPoint = false }
        .buttonStyle(.plain)
        .foregroundStyle(Lime.text)
        .padding(9)
        .frame(width: 264)
        .background(Lime.ink)
        .environment(\.colorScheme, .dark)
    }

    private var actions: some View {
        VStack(spacing: 0) {
            connection.padding(.bottom, 6)
            Button(action: showModes) {
                row("sparkle", "Режим", state.smartMode.title, submenu: true)
            }
            .disabled(!state.canChangeConnectionSettings)
            Button { choosingPoint = true } label: {
                row("globe", "Сменить точку", submenu: true)
            }
            .disabled(state.configs.isEmpty || !state.canChangeConnectionSettings)
            Divider().overlay(Lime.line).padding(.horizontal, 6).padding(.vertical, 5)
            Button { openMain() } label: { row("arrow.up.right.square", "Открыть Wisp") }
            Button {
                state.settingsRequested = true
                openMain()
            } label: { row("gearshape", "Настройки", "⌘,") }
            .keyboardShortcut(",", modifiers: .command)
            Button { NSApp.terminate(nil) } label: { row("rectangle.portrait.and.arrow.right", "Выйти", "⌘Q") }
            .keyboardShortcut("q", modifiers: .command)
        }
    }

    private func showModes() {
        let menu = NSMenu()
        for mode in AppState.SmartMode.allCases {
            menu.addItem(FilterAction(mode.title, checked: state.smartMode == mode) {
                Task { await state.changeMode(mode) }
            })
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    private var pointList: some View {
        let current = state.vpn.state.canDisconnect ? state.activeConfig : state.selectedConfig
        return VStack(spacing: 4) {
            Button { choosingPoint = false } label: {
                row("chevron.left", "Назад", "Точек: \(state.configs.count)")
            }.keyboardShortcut(.cancelAction)
            Divider().overlay(Lime.line)
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(state.configs, id: \.id) { point in
                            Button {
                                choosingPoint = false
                                Task {
                                    if state.vpn.state.canDisconnect {
                                        await state.connectManually(point.id)
                                    } else {
                                        await state.selectPoint(point.id)
                                        await state.changeMode(.manual)
                                    }
                                }
                            } label: {
                                row(point.id == current?.id ? "checkmark" : "circle", point.name)
                                    .lineLimit(1).help(point.name)
                            }
                            .disabled(!state.canChangeConnectionSettings)
                            .id(point.id)
                        }
                    }
                    .padding(.trailing, 8)
                }
                .frame(height: CGFloat(min(7, state.configs.count)) * 27)
                .onAppear {
                    if let id = current?.id { reader.scrollTo(id, anchor: .center) }
                }
            }
        }
    }

    private func openMain() {
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: "main")
    }

    private func row(_ icon: String, _ title: String, _ detail: String = "", submenu: Bool = false) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 13)).foregroundStyle(Lime.acidDim).frame(width: 17)
            Text(title)
            Spacer()
            Text(detail).font(.caption).foregroundStyle(Lime.textMuted)
            if submenu { Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Lime.textMuted) }
        }
        .font(.callout.weight(.medium))
        .padding(.horizontal, 7).frame(height: 27)
        .background(Lime.chipBg.opacity(hovered == title ? 1 : 0), in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
        .onHover { inside in hovered = inside ? title : nil }
    }

    private var connection: some View {
        let candidate = state.engine.phase?.tag
        let point = candidate.flatMap { tag in state.configs.first { $0.outboundTag == tag } }
            ?? (state.vpn.state.canDisconnect ? state.activeConfig : state.selectedConfig)
        let title = state.connectionTitle(narrow: false)
        let name = point?.name ?? (state.configs.isEmpty ? "Добавьте точку в Wisp" : "Автовыбор")
        let action = state.vpn.state.canDisconnect ? "Отключить VPN" : "Подключить VPN"
        let shape = RoundedRectangle(cornerRadius: 13)
        return HStack(spacing: 11) {
            Button { Task { await state.toggleConnection() } } label: {
                Image(systemName: "power")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(connected ? Lime.acidDeep : Lime.acid)
                    .frame(width: 44, height: 44)
                    .background(connected ? AnyShapeStyle(Lime.connectGradient) : AnyShapeStyle(Lime.chipBg), in: Circle())
                    .overlay { Circle().strokeBorder(Lime.acid.opacity(0.3)) }
                    .contentShape(Circle())
            }
            .disabled(!state.canToggleConnection)
            .accessibilityLabel(action).help(action)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("Wisp").font(.title3.bold()).fixedSize()
                    Spacer(minLength: 0)
                    Circle().fill(state.connectionColor).frame(width: 6, height: 6)
                    Text(title).font(.caption.weight(.medium)).foregroundStyle(state.connectionColor)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.trailing).help(title)
                }
                HStack(spacing: 4) {
                    Text(name).font(.callout.weight(.medium)).help(name)
                    Spacer(minLength: 0)
                    if connected, let tag = point?.outboundTag, let ping = state.pings[tag] {
                        Text("\(ping) мс").font(.caption.monospacedDigit()).foregroundStyle(Lime.acidDim).fixedSize()
                    }
                }
                if connected {
                    HStack(spacing: 8) {
                        Text("↓ " + menuRate(state.stats.downMbps))
                        Text("↑ " + menuRate(state.stats.upMbps))
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Lime.textMuted).minimumScaleFactor(0.8)
                }
            }
            .lineLimit(1)
        }
        .padding(11)
        .frame(minHeight: 76)
        .background {
            shape.fill(Lime.ink)
                .overlay {
                    shape.fill(RadialGradient(colors: [Lime.acid.opacity(connected ? 0.18 : 0.08), .clear],
                                              center: .init(x: 0.14, y: 0.5), startRadius: 8, endRadius: 110))
                }
                .overlay { shape.strokeBorder(Lime.line) }
        }
    }
}
