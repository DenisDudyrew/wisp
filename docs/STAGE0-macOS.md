# Этап 0 (macOS) — статус и что осталось

Дата: 2026-12-01. Ветка решений: **единое ядро на Rust**, Android — в далёкие планы.

> 2026-12-01: NetworkExtension заменён на **privileged helper + sing-box CLI**
> (причины и схема — в ARCHITECTURE.md). Секции ниже обновлены под новую архитектуру.

## Что сделано

### 1. Rust-ядро `core/` (wisp-core)
Единый код, который позже переедет и на другие платформы.

- Парсеры share-ссылок: `vless://` (вкл. Reality), `vmess://` (base64-JSON), `trojan://`, `ss://` (SIP002, plain userinfo, legacy full-base64), `hysteria2://`/`hy2://`, `tuic://`
- Парсер подписок: plain-список или base64-блоб, мусорные строки пропускаются
- Генерация sing-box outbound JSON + минимального полного конфига (tun-in с `auto_route` + outbound) для standalone sing-box
- FFI для Swift через uniffi 0.33: `parseConfig`, `parseSubscriptionContent`, `singboxFullConfig`, `coreVersion`
- **15/15 тестов зелёные** (`cargo test`)

### 2. Сборка ядра — `scripts/build-core.sh`
`cargo build --release` (aarch64-apple-darwin) → `macos/Frameworks/libwisp_core.a` + module map; uniffi-bindgen → `macos/Generated/wisp_core.swift`. Работает без Xcode.

### 3. macOS-приложение `macos/` (XcodeGen)
- `project.yml` → `Wisp.xcodeproj`: таргеты **Wisp** (SwiftUI app) + **WispHelper** (privileged daemon, эмбедится в app)
- UI по дизайн-системе Lime: окно 2-колонки (гигантская кнопка | точки), MenuBarExtra с иконкой статуса
- Хранилище конфигов — JSON-файлы `~/Library/Application Support/Wisp/` (0600): raw URI с секретами доступны только процессам пользователя. Keychain не используется — при ad-hoc подписи он запрашивает пароль связки по каждой записи после каждой пересборки (см. IMPLEMENTATION_STATUS)
- `WispHelper`: launchd daemon через `SMAppService.daemon`, XPC-сервер (`MachServices`), проверка клиента по bundle id; по команде приложения пишет конфиг в `/Library/Application Support/Wisp/` (0600) и запускает `sing-box run` от root — sing-box сам поднимает utun и маршруты
- `VPNManager`: регистрация helper'а, генерация smart-конфига через Rust FFI, старт/стоп по XPC, поллинг статуса раз в 3с
- Исходники Swift **проходят `swiftc -frontend -parse`**. Полный `xcodebuild`/typecheck требует Xcode; установленный Command Line Tools собран с несовпадающей версией Swift.

### 4. Сборка sing-box — `scripts/build-singbox.sh`
Клонирует sing-box v1.14.6 в `vendor/`, `go build` (darwin/arm64, теги with_clash_api и пр.) → `macos/Frameworks/sing-box`. `scripts/build-libbox.sh` (gomobile/XCFramework) оставлен как legacy — пригодится для Android.

## Что осталось

Полная сборка приложения требует macOS SDK и Xcode toolchain. Устанавливать Xcode на рабочий Mac не обязательно: workflow `.github/workflows/macos.yml` выполняет сборку на macOS runner GitHub Actions, где Xcode уже установлен. Он тестирует Rust-ядро, собирает Rust и sing-box CLI, генерирует Xcode-проект, затем собирает неподписанное приложение и прикладывает DMG к запуску workflow.

1. Отправить изменения в GitHub и проверить первый запуск workflow **macOS Build**. До успешной сборки этап 0 остаётся непроверенным на полном цикле.
2. При необходимости локальной сборки открыть `macos/Wisp.xcodeproj` (сгенерировать его командой `cd macos && xcodegen`). Для проверки сборки в CI Team ID не нужен: используется `CODE_SIGNING_ALLOWED=NO`.
3. Живой прогон на машине с Xcode: регистрация helper'а (одобрение в «Объектах входа»), старт туннеля, статистика ↓/↑, failover.
4. Developer ID / notarization не нужны вообще: ad-hoc подписи достаточно, ограниченных entitlements в проекте больше нет.

## Структура

```
core/                  # Rust: парсеры, sing-box JSON, uniffi FFI
macos/
├── project.yml        # XcodeGen-спека (источник правды для проекта)
├── Wisp/              # SwiftUI app: UI (Lime), AppState, VPNManager, HelperClient
├── Helper/            # privileged daemon: XPC-сервер, SingBoxRunner, launchd plist
├── Shared/            # Lime-токены, XPC-протокол, файловый ConfigStore
├── Generated/         # uniffi Swift-биндинги (генерятся)
└── Frameworks/        # libwisp_core.a, sing-box CLI (генерятся)
scripts/
├── build-core.sh      # Rust → staticlib + Swift bindings
├── build-singbox.sh   # sing-box → CLI бинарь для helper'а
└── build-libbox.sh    # legacy: sing-box → Libbox.xcframework (для будущего Android)
vendor/sing-box/       # pinned sing-box v1.14.6
app/                   # дизайн-прототип (React) из репо wisp
```

## Известные допущения

- IPv6 в share-ссылках через url crate нормализован (http-схема); экзотика вроде unicode-хостов отдаётся в punycode.
- Clash/YAML-подписки не парсим (только URI-списки) — сознательно, на этап 1+.
- QR: декодинг картинки — платформенная задача (Vision), ядру достаточно строки; добавим в UI позже.
- DNS в full-config: DoH 8.8.8.8 через прокси + local fallback, ipv4_only.
- Helper проверяет XPC-клиента по bundle identifier; ad-hoc подпись не привязана к сертификату, поэтому это защита от случайных процессов, а не от целевой подделки. При переходе на Developer ID добавить `anchor apple generic` + Team ID в requirement.
