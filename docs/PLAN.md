# Wisp — роадмап

> Текущий статус macOS-реализации и результаты проверок: [IMPLEMENTATION_STATUS.md](IMPLEMENTATION_STATUS.md).

## Платформы
- **MVP: Android + macOS (Apple Silicon)**
- Далёкие планы: iOS, Windows

## Этап 0. Фундамент (1–2 недели)
- [ ] Android: Kotlin + Jetpack Compose, VpnService
- [ ] macOS: SwiftUI + privileged helper (sing-box CLI, TUN) — раздача DMG без Apple Developer Program
- [ ] Интеграция sing-box core: gomobile (Android), CLI через launchd daemon (macOS)
- [ ] Парсер конфигов: subscription links, vless://, vmess://, trojan://, ss://, hysteria2://, QR
- [ ] Локальное хранилище конфигов (EncryptedSharedPreferences на Android / JSON-файл 0600 на macOS)

## Этап 1. MVP подключения (2–3 недели)
- [ ] Ручной выбор конфига + подключение (tun-режим)
- [ ] Индикатор состояния, базовая статистика (up/down speed)
- [ ] Импорт по подписке с автообновлением

## Этап 2. Smart Engine — главная фича (3–4 недели)
- [ ] Пробник: TCP handshake + HTTPS-запрос через каждый конфиг (параллельно, с таймаутами)
- [ ] Скоринг: latency, успешность, jitter, история стабильности, время суток
- [ ] Режимы: «Авто» (по умолчанию), «Скорость», «Стабильность», ручной
- [ ] Auto-failover: мониторинг живого соединения, бесшовное переключение
- [ ] Кэширование результатов проб, фоновое перевзвешивание

## Этап 3. Zoomer UX (параллельно с этапом 2)
- [ ] Дизайн-система: dark neon / glassmorphism, одна главная кнопка
- [ ] Микроанимации подключения, haptics (Android)
- [ ] Onboarding в 3 свайпа
- [ ] Android: виджет + Quick Settings tile; macOS: menu bar app

## Этап 4. Полировка
- [ ] Split tunneling (по приложениям/доменам)
- [ ] Per-app rules, кастомные маршруты
- [ ] Beta (Google Play closed track / прямая раздача dmg), сбор фидбека

## Далёкие планы
- iOS (SwiftUI + NetworkExtension)
- Windows
- Своя подписка/серверы, монетизация

## Открытые вопросы
- Монетизация: бесплатно + свои конфиги / своя подписка позже?
- Единый код для SmartEngine на Rust/Go с биндингами на обе платформы?
