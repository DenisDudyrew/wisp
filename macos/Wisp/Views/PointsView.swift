import SwiftUI

/// Правая колонка: точки (конфиги) с выбором, импортом, удалением.
struct PointsView: View {
    @EnvironmentObject var state: AppState
    @State private var showImport = false
    @State private var showRoutes = false
    @State private var importText = ""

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
            if let error = state.importError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(Color(hex: 0xF0B2A9))
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Lime.panel)
            }
            if state.didImport {
                Text("Точка добавлена ✨")
                    .font(.caption)
                    .foregroundStyle(Lime.acid)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Lime.toastBg)
                    .task {
                        try? await Task.sleep(for: .seconds(2))
                        state.didImport = false
                    }
            }
        }
        .background(Lime.panel)
        .sheet(isPresented: $showImport) {
            importSheet
        }
        .sheet(isPresented: $showRoutes) {
            routesSheet
        }
    }

    private var header: some View {
        HStack {
            Text("Точки")
                .font(.headline).tracking(-0.3)
            Spacer()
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
                Image(systemName: state.isRefreshingSubscriptions ? "arrow.clockwise" : "plus")
                    .font(.system(size: 13, weight: .bold))
                    .frame(width: 24, height: 24)
                    .background(Lime.acid, in: Circle())
                    .foregroundStyle(Lime.acidDeep)
            }
            .menuStyle(.borderlessButton)
            .frame(width: 24)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private var modePicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Режим подключения")
                .font(.caption2.weight(.medium))
                .foregroundStyle(Lime.textFaint)
            Picker("Режим подключения", selection: $state.smartMode) {
                ForEach(AppState.SmartMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .disabled(state.configs.isEmpty)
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
            Button("Импорт из буфера") { state.importFromClipboard() }
                .buttonStyle(.borderedProminent)
                .tint(Lime.acid)
                .padding(.top, 6)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(state.configs) { cfg in
                    PointRow(
                        config: cfg,
                        isSelected: cfg.id == state.selectedId,
                        onSelect: { state.selectedId = cfg.id },
                        onDelete: { state.delete(cfg) }
                    )
                }
            }
            .padding(12)
        }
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
            HStack {
                Button("Отмена", role: .cancel) { showImport = false }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Добавить") {
                    state.importText(importText)
                    if state.importError == nil {
                        importText = ""
                        showImport = false
                    }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tint(Lime.acid)
                .disabled(importText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
        .background(Lime.panel)
    }

    private var routesSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Маршруты доменов").font(.headline)
            Text("Один домен в строке. Правила применятся при следующем подключении.")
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

struct PointRow: View {
    let config: ConfigStore.StoredConfig
    let isSelected: Bool
    let onSelect: () -> Void
    let onDelete: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 10) {
                Circle()
                    .fill(isSelected ? Lime.acid : Lime.line)
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(config.name)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(Lime.text)
                        .lineLimit(1)
                    Text("\(config.server):\(config.port)")
                        .font(.caption2)
                        .foregroundStyle(Lime.textFaint)
                        .lineLimit(1)
                }
                Spacer()
                if hover {
                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .font(.caption)
                            .foregroundStyle(Lime.amb)
                    }
                    .buttonStyle(.plain)
                }
                Text(config.protocolLabel)
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(isSelected ? Lime.acid : Lime.chipBg, in: Capsule())
                    .foregroundStyle(isSelected ? Lime.acidDeep : Lime.chipText)
                    .overlay(Capsule().stroke(Lime.chipBorder).opacity(isSelected ? 0 : 1))
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(isSelected ? Lime.chipBg.opacity(0.6) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(isSelected ? Lime.acid.opacity(0.5) : Lime.line, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}
