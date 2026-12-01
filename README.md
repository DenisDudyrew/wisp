# Wisp

VPN-клиент нового поколения: импортируешь конфиги — дальше приложение само выбирает, что работает лучше всего. Никакого копания в протоколах, туннелях и прокси.

## Философия

- **One tap. Done.** Пользователь жмёт одну кнопку — Wisp сам подбирает оптимальную и доступную конфигурацию.
- **Умный движок выбора** вместо ручного перебора: реальные пробы подключения, скоринг, auto-failover.
- **Zoomer-friendly UX**: дизайн-система Lime (тёмный графит + кислотный лайм), микроанимации, ноль жаргона.

## Платформы

- **MVP: Android + macOS (Apple Silicon) + Windows x64**
- Далёкие планы: iOS

## Ключевые фичи

- Импорт конфигов: ссылка-подписка, QR-код, буфер обмена, файл
- Поддержка протоколов через sing-box core: VLESS, VMess, Trojan, Shadowsocks, Hysteria2, TUIC и др.
- Smart Select: параллельные пробы (latency, handshake success, реальная скорость), скоринг, история стабильности
- Auto-failover: если конфиг умер — бесшовное переключение без разрыва сессии
- Понятные названия городов вместо сырых адресов
- Статистика скорости в реальном времени

## Установка (macOS)

1. Скачай DMG из [GitHub релизов](../../releases) и перетащи Wisp в «Программы».
2. При первом запуске Gatekeeper предупредит о неподписанном приложении: **правый клик по Wisp.app → «Открыть»** и подтверди запуск. Либо в терминале: `xattr -cr /Applications/Wisp.app`.
3. При первом подключении macOS один раз попросит разрешить фоновый компонент Wisp: **Системные настройки → Основные → «Объекты входа и расширения» → Wisp**. Включи и нажми «Подключить» ещё раз — дальше всё работает без вопросов.

**Почему фоновый компонент, а не «VPN» в настройках системы.** Туннель поднимает sing-box, запущенный от root небольшим launchd-helper'ом (тот же подход, что у Clash Verge и v2rayN на macOS). Альтернатива — NetworkExtension — требует платный Apple Developer Program ($99/год): entitlement `packet-tunnel-provider` выдаётся только через provisioning profile, который бесплатный аккаунт получить не может. Wisp опенсорсный и раздаётся ad-hoc через GitHub, поэтому выбран путь без платного аккаунта.

## Тестовые сборки Android и Windows

- Android APK и Windows x64 bundle собираются отдельными GitHub Actions workflow и публикуются как workflow artifacts.
- Android-клиент в текущем проходе покрывает импорт и генерацию Smart Engine-конфига; VPN tunnel пока не включён.
- Windows-клиент запускает sing-box с TUN-конфигом и запросит права администратора. Это тестовая сборка без инсталлятора.

## Структура репозитория

- `core/` — общее Rust-ядро: парсинг профилей, конфиги sing-box, Smart Engine.
- `macos/` — нативный macOS клиент: SwiftUI-приложение + privileged helper (launchd daemon, запускает sing-box CLI с TUN).
- `android/` — Android клиент на Kotlin/Compose.
- `windows/` — Windows x64 клиент на WPF, Rust helper и sing-box.
- `scripts/` и `.github/workflows/` — сборка ядра, sing-box CLI и DMG.
- `design-prototype/` — кликабельный дизайн-прототип v0.2 (React + Vite + Tailwind, `npm i && npm run dev`)
- `docs/PLAN.md` — роадмап и этапы
- `docs/ARCHITECTURE.md` — архитектура и стек
- `docs/UX.md` — дизайн-система Lime и UX-принципы
- `docs/IMPLEMENTATION_STATUS.md` — выполненные macOS части, ограничения и результаты тестирования
