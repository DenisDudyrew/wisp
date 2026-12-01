# Этап 0 (macOS) — статус и что осталось

Дата: 2026-12-01. Ветка решений: **единое ядро на Rust**, Android — в далёкие планы.

## Что сделано

### 1. Rust-ядро `core/` (wisp-core)
Единый код, который позже переедет и на другие платформы.

- Парсеры share-ссылок: `vless://` (вкл. Reality), `vmess://` (base64-JSON), `trojan://`, `ss://` (SIP002, plain userinfo, legacy full-base64), `hysteria2://`/`hy2://`, `tuic://`
- Парсер подписок: plain-список или base64-блоб, мусорные строки пропускаются
- Генерация sing-box outbound JSON + минимального полного конфига (tun-in + outbound) для libbox
- FFI для Swift через uniffi 0.33: `parseConfig`, `parseSubscriptionContent`, `singboxFullConfig`, `coreVersion`
- **15/15 тестов зелёные** (`cargo test`)

### 2. Сборка ядра — `scripts/build-core.sh`
`cargo build --release` (aarch64-apple-darwin) → `macos/Frameworks/libwisp_core.a` + module map; uniffi-bindgen → `macos/Generated/wisp_core.swift`. Работает без Xcode.

### 3. macOS-приложение `macos/` (XcodeGen)
- `project.yml` → `Wisp.xcodeproj`: таргеты **Wisp** (SwiftUI app) + **WispTunnel** (packet-tunnel extension, эмбедится в app)
- UI по дизайн-системе Lime: окно 2-колонки (гигантская кнопка | точки), MenuBarExtra с иконкой статуса
- Хранилище конфигов — Keychain (shared access group, raw URI с секретами наружу не торчат)
- App Group `group.com.denisdudyrew.wisp` для app ↔ extension
- `PacketTunnelProvider`: Libbox CommandServer + ExtensionPlatformInterface (OpenTun → NEPacketTunnelNetworkSettings + fd packetFlow)
- Исходники Swift **проходят `swiftc -frontend -parse`**. Полный `xcodebuild`/typecheck требует Xcode; установленный Command Line Tools собран с несовпадающей версией Swift.

### 4. Сборка sing-box — `scripts/build-libbox.sh`
Клонирует sing-box v1.14.6 в `vendor/`, ставит gomobile, `gomobile bind -target=macos/arm64` → `macos/Frameworks/Libbox.xcframework`.

## Что осталось

Полная сборка приложения и Libbox требует macOS SDK и Xcode toolchain. Устанавливать Xcode на рабочий Mac не обязательно: workflow `.github/workflows/macos.yml` выполняет сборку на macOS runner GitHub Actions, где Xcode уже установлен. Он тестирует Rust-ядро, собирает Rust и Libbox, генерирует Xcode-проект, затем собирает неподписанное приложение и прикладывает DMG к запуску workflow.

1. Отправить изменения в GitHub и проверить первый запуск workflow **macOS Build**. До успешной сборки этап 0 остаётся непроверенным на полном цикле.
2. При необходимости локальной сборки открыть `macos/Wisp.xcodeproj` (сгенерировать его командой `cd macos && xcodegen`). Для проверки сборки в CI Team ID не нужен: используется `CODE_SIGNING_ALLOWED=NO`.
3. Первая сборка на runner должна подтвердить совместимость Swift-кода с реальными gomobile-биндингами `Libbox.xcframework`; до неё их сигнатуры подтверждены только по исходникам sing-box v1.14.6.
4. Для распространяемого подписанного DMG позже понадобятся Apple Developer Team и notarization (`hardened runtime` + `xcrun notarytool`); это относится к этапу 4.

## Структура

```
core/                  # Rust: парсеры, sing-box JSON, uniffi FFI
macos/
├── project.yml        # XcodeGen-спека (источник правды для проекта)
├── Wisp/              # SwiftUI app: UI (Lime), AppState, VPNManager
├── WispTunnel/        # NetworkExtension: provider + platform interface
├── Shared/            # Lime-токены, App Group, Keychain ConfigStore
├── Generated/         # uniffi Swift-биндинги (генерятся)
└── Frameworks/        # libwisp_core.a, Libbox.xcframework (генерятся)
scripts/
├── build-core.sh      # Rust → staticlib + Swift bindings
└── build-libbox.sh    # sing-box → Libbox.xcframework (macOS SDK/Xcode toolchain)
vendor/sing-box/       # pinned sing-box v1.14.6
app/                   # дизайн-прототип (React) из репо wisp
```

## Известные допущения

- IPv6 в share-ссылках через url crate нормализован (http-схема); экзотика вроде unicode-хостов отдаётся в punycode.
- Clash/YAML-подписки не парсим (только URI-списки) — сознательно, на этап 1+.
- QR: декодинг картинки — платформенная задача (Vision), ядру достаточно строки; добавим в UI позже.
- DNS в full-config: DoH 8.8.8.8 через прокси + local fallback, ipv4_only.
