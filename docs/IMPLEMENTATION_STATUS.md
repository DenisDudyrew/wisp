# Реализация и проверки

Обновлено 2026-12-03. Сводный статус — в [STATUS.md](STATUS.md). Модель угроз — в [SECURITY.md](SECURITY.md). Последовательность работ до релиза — в [PLAN.md](PLAN.md).

## Rust-ядро

- Поддерживаемые ссылки: VLESS (включая Reality), VMess, Trojan, Shadowsocks, Hysteria2/Hy2, TUIC, SOCKS4/4a/5, HTTP/HTTPS, WireGuard, AnyTLS и Naive HTTPS/QUIC.
- Поддерживаются списки share-URI в plain-тексте или Base64.
- Генерируется конфигурация sing-box с TUN, DNS, правилами доменов, Clash API и автоматической `urltest`-группой.
- Парсеры и сериализация используются через UniFFI в Swift и Kotlin; Windows вызывает ядро через CLI.
- Локальный прогон 2026-12-03 прошёл 31 тест `wisp-core`, включая приоритет VPN при пересечении доменов, явный порт 80 и отчёт о пропуске профилей.

## macOS

Реализованы SwiftUI-приложение, меню строки состояния, импорт URI и HTTPS-подписок, хранилище, настройки выбора, доменные правила, привилегированный helper, XPC-клиент, запуск sing-box, Clash API и статистика.

Статус «Подключено» выставляется после проверки HTTPS-трафика и активного выхода sing-box. Запущенный туннель с ошибкой проверки можно отключить. Локальные тесты используют тестовый дочерний процесс и подмену XPC-клиента, чтобы проверить быстрое переподключение, сохранение ошибки завершения и обработку запоздавшего результата проверки.

Уровень защиты, отражённый в текущем коде:

- пользовательские данные хранятся в закрытом каталоге; активные конфиги и логи helper доступны root;
- XPC передаёт ограниченные параметры профиля; privileged helper генерирует конфиг Rust-ядром и проверяет результат до запуска;
- локальный Clash API получает случайный токен на запуск;
- загрузка подписок ограничена по объёму/числу профилей; все DNS-ответы проверяются на публичную маршрутизируемость, а системный curl закрепляет каждый HTTPS-запрос за проверенным IP с исходным TLS hostname. Прокси отключён, редиректы только same-origin и повторно разрешаются/проверяются;
- Rust API ограничивает ссылку 64 КиБ, импорт 4 МиБ и подписку 512 профилями; Swift helper применяет лимиты payload/profile до сборки root-конфига;
- история качества хранит до 72 измерений на точку, не сохраняя исходные URI и endpoints.

Это не завершённый аудит безопасности. Ad-hoc подпись не подтверждает издателя, а PKG не notarized. Релизный PKG кладёт приложение и helper в root-owned расположения; XPC принимает только приложение из `/Applications/Wisp.app`. Сценарий установки/обновления и этот XPC-контракт ещё нужно подтвердить на чистой системе. Реальное обновление HTTPS-подписки с DNS pinning и разрешёнными/запрещёнными редиректами также требует живой проверки.

## Smart Engine

- Автоматический выбор выполняет `urltest` sing-box с HTTPS-пробами через узлы и переключением активных соединений.
- Режимы меняют tolerance и интервал повторных проб.
- При выключенном туннеле `LatencyProbe` измеряет прямой TCP-handshake до узла. Это не задержка полного прокси-маршрута.
- `QualityHistoryStore` сохраняет недавние результаты, а `AppState` использует скор для выбора/сортировки точки в интерфейсе. Эта оценка пока не управляет выбором внутри `urltest`.
- Зафиксирован отдельный smoke-тест sing-box: рабочая точка выбрана, HTTPS-запрос вернул 200. Это не заменяет тест на чистой системе и для разных сетей.

## Прототипы v2

- Android: UI импортирует профили, шифрует локальные данные ключом Android Keystore и формирует конфигурацию. Реального VPN-туннеля нет.
- Windows: WPF-клиент использует Rust CLI, DPAPI, `sing-box check` и sing-box с TUN. Процесс приложения требует повышения прав; runtime-проверка на чистой Windows-системе не зафиксирована.

## CI и сборки

- macOS workflow: тесты Rust, Node 24-совместимые GitHub Actions, pinned Rust `1.100.1` и Go `1.27.4`, сборка Rust и sing-box `v1.14.6`, генерация Xcode-проекта, arm64 Release app, ad-hoc подпись, root-owned PKG с лицензиями Wisp и зависимостей, locked Rust/sing-box/Wisp source archives и SHA-256. Тег запускает сборку; публикация GitHub Release требует отдельного ручного запуска с подтверждающим input. Изменённый workflow ещё должен успешно пройти на GitHub Actions.
- Android workflow: debug APK.
- Windows workflow: тестовый x64 bundle.

Wisp source is licensed under MIT. The release workflow includes sing-box's upstream license, pins its source commit, and attaches the corresponding source archive, plus a cargo-about inventory of Rust dependency licenses for the macOS arm64 target. The Go dependency license-graph check (`go-licenses check/save`) was removed: sagernet forks and sing-anytls ship short GPL notice headers that the classifier cannot identify, so the step failed the build; sing-box's GPL license text and pinned source archive are bundled instead. The workflow still needs a successful GitHub run before the generated artifacts can be confirmed.

В текущем рабочем дереве `project.yml`, helper Info.plist, launchd plist и XPC используют identity `.v5`; workflow проверяет её при подписи. Новый установщик размещает системный launchd plist в `/Library/LaunchDaemons` и helper внутри root-owned `/Applications/Wisp.app`. Сборка не notarized и требует ручного подтверждения Gatekeeper.

Конфигурация workflow присутствует в репозитории, но её наличие не подтверждает состояние последнего удалённого запуска CI. Стабильная публикация должна идти отдельным версионированным процессом по тегу.

## Проверки, записанные ранее

- 2026-12-03: на финальной сборке исправлений прошли 31 Rust-тест, 3 набора Swift-проверок и 12 проверок конфигураций `sing-box check`. Локальный тест с реальным sing-box подтвердил выбор прямого маршрута для обычного поддомена и VPN-маршрута для пересекающегося правила. Тест работал на loopback без TUN. Процессы завершились, список сетевых интерфейсов совпал до и после. macOS Release с пересобранным Rust-ядром прошёл проверку ad-hoc подписи, собран тестовый PKG и проверено его содержимое. PKG в этом прогоне не устанавливался.
- 19 Rust-тестов проходят; Swift-исходники проходят `swiftc -frontend -parse`.
- Свежая локальная macOS arm64 Release-сборка прошла. Временный app bundle был ad-hoc подписан и прошёл `codesign --verify --deep --strict`; пакет не устанавливался и туннель не запускался.
- DNS/IP/redirect policy тесты `SubscriptionFetcherSecurityTests` прошли. Системный curl config smoke подтвердил, что `--resolve`, ограничения протокола/размера, маркеры HTTP-ответа и отключение proxy разбираются установленной версией curl.
- Workflow YAML, plist и shell-скрипты прошли синтаксическую проверку; структура каталога лицензий проверена packaging smoke-test.
- Из закреплённого sing-box commit `a713aee3058f97f3facc98e85244a3e73c82dca1` штатным скриптом собран macOS arm64 CLI с теми же Go tags, что в CI; Go использовал версию `1.27.4`. Бинарь и встроенная копия сообщают `v1.14.6` и тот же commit SHA. Это не заменяет удалённый workflow и проверку его артефактов.
- 2026-12-02: локальный прогон релизного pipeline на macOS 26 (Xcode 27.2): 22 Rust-теста, Swift policy-тесты, `build-core.sh`, xcodegen + Release build, ad-hoc подпись с `codesign --verify --deep --strict` (в `/tmp`, вне iCloud-xattrs), тестовый `pkgbuild` с payload из 43 файлов. Найдены и исправлены три дефекта CI: `setup-android@v3` несовместим с cmdline-tools 16.0 (пакет `tools` удалён), `sdkmanager` вне PATH на ubuntu-latest, `dtolnay/rust-toolchain@1.100.1` использовал версию toolchain как тег action. Убран шаг `go-licenses check/save`: у sagernet/anytls короткие GPL notice-заголовки, которые классификатор не распознаёт. Проверка AppleDouble перенесена с payload (куда pkgbuild всегда сериализует xattrs как `._`, включая неснимаемый `com.apple.provenance`) на staging-дерево. Удалённые запуски: PR #10.
- Конфигурации sing-box для тестовой подписки проходили `sing-box check`; был выполнен smoke-тест failover.
- Полный установочный прогон helper на чистой системе, одобрение фонового компонента, корректная очистка маршрутов, сон/пробуждение и переустановка ещё требуют подтверждения.

Перед стабильной публикацией повторить проверки из [этапов 1–5 плана](PLAN.md) на конкретном релизном commit и сохранить результаты вместе с версией macOS и артефактами.
