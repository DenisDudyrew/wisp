# Wisp — архитектура

## Стек (MVP: Android + macOS Apple Silicon)

| Слой | Android | macOS |
|------|---------|-------|
| UI | Kotlin + Jetpack Compose | SwiftUI + menu bar app |
| VPN-туннель | VpnService | Privileged helper (launchd daemon, root) + sing-box TUN/utun |
| Proxy-ядро | sing-box (gomobile .aar) | sing-box CLI (запускается helper'ом от root) |
| Хранилище | DataStore + EncryptedSharedPreferences | JSON-файлы `~/Library/Application Support/Wisp/` (0600) |

### Почему на macOS не NetworkExtension

Entitlement `packet-tunnel-provider` — ограниченный: он должен быть авторизован provisioning profile, а его выдаёт только платный Apple Developer Program ($99/год). Ad-hoc подписанный Network Extension запустить нельзя: приложение откроется, но `NETunnelProviderManager` откажется сохранять конфигурацию. Плюс для раздачи вне App Store провайдер обязан быть system extension с Developer ID + notarization.

Поэтому — подход Clash Verge / v2rayN: приложение через `SMAppService` регистрирует launchd daemon (`com.denisdudyrew.wisp.helper`), тот от root запускает `sing-box run` с конфигом, где `tun` inbound с `auto_route`/`strict_route` сам создаёт utun-интерфейс и маршруты. Пользователь один раз разрешает фоновый компонент в Системных настройках. Управление — по XPC (Mach service), helper принимает соединения только от процесса с bundle id приложения.

## Модули (Android)

```
app/
├── ui/             # Compose: экраны, дизайн-система
├── core/           # парсеры конфигов, модели, хранилище
├── smartengine/    # пробы, скоринг, auto-failover  ← ядро продукта
├── tunnel/         # VpnService, мост к sing-box
└── data/           # подписки, импорт, обновления
```

## Модули (macOS)

```
macos/
├── Wisp/           # SwiftUI app: окно + menu bar, AppState, VPNManager, XPC-клиент
├── Helper/         # privileged daemon: XPC-сервер, запуск/стоп sing-box CLI
├── Shared/         # общий код app ↔ helper (XPC-протокол), файловый ConfigStore
└── Frameworks/     # libwisp_core.a (Rust FFI), sing-box CLI (генерятся)
```

## SmartEngine — как выбирает конфиг

1. **Probe**: параллельно по всем конфигам — handshake + HTTPS-запрос к реперным точкам (204 endpoint), таймаут ~3с
2. **Score**: `score = w1·(1/latency) + w2·success_rate + w3·stability_history + w4·recency`
3. **Connect**: лучший по скору; в фоне продолжаем мониторить
4. **Failover**: при деградации (packet loss, рост latency, обрыв) — переключение на следующий по скору без разрыва

Пользователь видит только: «Подключено · быстрый сервер · 23 мс».

## Кандидат на общий код
SmartEngine и парсеры конфигов — переносимая логика. Вариант: вынести в Rust/Go библиотеку с биндингами (унификация поведения Android/macOS), решить на этапе 0.

## Безопасность
- Конфиги в `~/Library/Application Support/Wisp/*.json` с правами 0600 (Keychain не используется: при ad-hoc подписи cdhash меняется каждую сборку, и macOS спрашивает пароль связки по каждой записи после каждого обновления), активный sing-box конфиг helper пишет в `/Library/Application Support/Wisp/` с правами 0600 root
- Helper проверяет подпись XPC-клиента (designated requirement по bundle id; при переходе на Developer ID добавить `anchor apple generic` + Team ID)
- Нет телеметрии по умолчанию
- Аудит зависимостей (proxy-ядро = критичная поверхность)
- macOS: ad-hoc подпись в CI без notarization — осознанно, опенсорс-раздача через GitHub Releases
