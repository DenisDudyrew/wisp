# Wisp — архитектура

## Стек (MVP: Android + macOS Apple Silicon)

| Слой | Android | macOS |
|------|---------|-------|
| UI | Kotlin + Jetpack Compose | SwiftUI + menu bar app |
| VPN-туннель | VpnService | NetworkExtension (Packet Tunnel) |
| Proxy-ядро | sing-box (gomobile .aar) | sing-box (XCFramework / Go FFI) |
| Хранилище | DataStore + EncryptedSharedPreferences | SwiftData + Keychain |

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
Wisp/
├── App/            # SwiftUI: главное окно + menu bar
├── Core/           # парсеры конфигов, модели, хранилище
├── SmartEngine/    # пробы, скоринг, auto-failover
├── Tunnel/         # NetworkExtension target, мост к sing-box
└── Shared/         # общий код app <-> extension (App Group)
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
- Конфиги в защищённом хранилище
- Нет телеметрии по умолчанию
- Аудит зависимостей (proxy-ядро = критичная поверхность)
- macOS: notarization + hardened runtime для раздачи dmg
