# Разработка и сборка для macOS

Целевая сборка — Apple Silicon, macOS 14.0 и новее. Используй Xcode, XcodeGen, Rust с таргетом `aarch64-apple-darwin`, Go и UniFFI bindgen. Источник версий CI и параметров релизной сборки — [macOS workflow](../.github/workflows/macos.yml).

## Локальная Release-сборка

Из корня репозитория:

```bash
cargo test --manifest-path core/Cargo.toml --locked
cargo install uniffi --version 0.33.0 --locked --features cli
./scripts/build-core.sh
./scripts/build-singbox.sh
./scripts/check-protocol-configs.sh

cd macos
xcodegen
xcodebuild -project Wisp.xcodeproj -scheme Wisp -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO build
```

Результат — `macos/build/Build/Products/Release/Wisp.app`. Команды собирают приложение без установки системной службы. Для подписанного bundle, архивов исходников, SHA-256 и PKG используй шаги релизного workflow.

## Публикация

Тег `v1.x.y` запускает сборку. Для публикации нужно отдельно запустить macOS workflow на этом теге с параметром `publish_release=true`. По завершении проверь список файлов релиза и SHA-256 скачанного PKG.

## Правило очистки dev- и тестовых запусков

- После теста с активным TUN отключи тестовый туннель штатно и дождись завершения его sing-box.
- Проверь отсутствие созданных тестом `utun`, маршрутов и DNS-настроек. Убирай только регистрации helper и временные файлы, созданные этим тестом.
- Зафиксируй в отчёте процессы и маршруты до и после теста. Диагностические записи не должны содержать URI профилей или токены.

[Сценарии приёмки](PLAN.md) · [Результаты проверок](IMPLEMENTATION_STATUS.md)
