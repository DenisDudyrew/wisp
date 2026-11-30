# Wisp — архитектура

## Стек (рекомендация для MVP)

| Слой | Технология | Почему |
|------|-----------|--------|
| UI | SwiftUI | Нативная плавность, Live Activity, виджеты из коробки |
| VPN-туннель | NetworkExtension (Packet Tunnel Provider) | Единственный легальный способ на iOS |
| Proxy-ядро | sing-box (Go, gomobile bind) | Все современные протоколы, активно развивается |
| Хранилище | SwiftData + Keychain | Конфиги — чувствительные данные |

## Модули

```
Wisp/
├── App/            # SwiftUI: экраны, дизайн-система
├── Core/           # парсеры конфигов, модели, хранилище
├── SmartEngine/    # пробы, скоринг, auto-failover  ← ядро продукта
├── Tunnel/         # NetworkExtension target, мост к sing-box
└── Shared/         # общий код app <-> extension (App Group)
```

## SmartEngine — как выбирает конфиг

1. **Probe**: параллельно по всем конфигам — handshake + HTTPS-запрос к реперным точкам (204 endpoint), таймаут ~3с
2. **Score**: `score = w1·(1/latency) + w2·success_rate + w3·stability_history + w4·recency`
3. **Connect**: лучший по скору; в фоне продолжаем мониторить
4. **Failover**: при деградации (packet loss, рост latency, обрыв) — переключение на следующий по скору без разрыва (пересоздание сессии внутри tunnel)

Пользователь видит только: «Подключено · быстрый сервер · 23 мс».

## Безопасность
- Конфиги в Keychain / App Group с защитой
- Нет телеметрии по умолчанию
- Аудит зависимостей (proxy-ядро = критичная поверхность)
