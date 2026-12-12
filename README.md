# Wisp

**Русский** · [English](README.en.md) · [Документация](docs/README.md)

Wisp — VPN-клиент для macOS и Android. Добавь свои серверы или подписку, и Wisp выберет рабочую точку и переключится при сбое.

**[Скачать для macOS](https://github.com/DenisDudyrew/wisp/releases/download/v1.0.6/Wisp-v1.0.6.pkg)** · **[Скачать для Android](https://github.com/DenisDudyrew/wisp/releases/download/v1.0.6/Wisp-Android-1.0.6-build5.apk)** · [Релиз 1.0.6 и SHA-256](https://github.com/DenisDudyrew/wisp/releases/tag/v1.0.6)

**В разработке — [1.0.7](docs/RELEASE_NOTES_v1.0.7.md).** В этой ветке Wisp обновляет активный туннель вместе со списком точек, показывает время следующего обновления и предупреждает об удалении последнего выхода. Кнопки загрузки выше ведут на стабильную 1.0.6.

Для Mac с Apple Silicon нужна macOS 14 или новее и права администратора. APK поддерживает Android 8 и новее на arm64-v8a и x86_64. Версия для Windows пока экспериментальная.

[Установка на Mac](docs/INSTALL-macOS.md) · [Android](android/README.md) · [Статус платформ](docs/STATUS.md) · [План развития](docs/PLAN.md)

## Что умеет Wisp

- Импортирует отдельные ссылки и HTTPS-подписки со списком ссылок в тексте или Base64. При частичном импорте показывает причины пропуска и номера строк.
- Поддерживает VLESS с REALITY, VMess, Trojan, Shadowsocks, Hysteria2, TUIC, SOCKS4/4a/5, HTTP(S), AnyTLS, Naive HTTPS/QUIC и WireGuard. Для явного выбора WireGuard используй ручной режим.
- Показывает протокол, адрес и порт каждой точки. В 1.0.7 нажми на протокол, чтобы увидеть подробности. Список сортируется по имени или задержке внутри каждой подписки и группы ручных точек.
- На macOS и Android режимы «Авто», «Скорость» и «Стабильность» проверяют точки по локальному рейтингу при подключении и после сбоя. Режимы задают частоту проверки активного выхода. Ручной режим использует выбранную точку.
- На Mac управляет TUN из приложения и строки меню. На Android доступны виджеты и плитка быстрых настроек. Показывает активную точку и скорость трафика. Статус «Подключено» появляется после проверки системного HTTPS-запроса и активного выхода sing-box.
- Позволяет направлять домены напрямую или через VPN. При совпадении обоих правил приоритет у «Всегда через VPN».

Импорт ограничен поддерживаемыми URI. Подписки Clash/YAML, внутренние ссылки `v2rayn://`, файлы WireGuard `.conf` и транспорты XHTTP, mKCP и legacy QUIC для VLESS/VMess/Trojan вне текущей поддержки. [Подробности архитектуры](docs/ARCHITECTURE.md)

## Разработка

```bash
cargo test --manifest-path core/Cargo.toml --locked
```

[Сборка и проверки macOS](docs/STAGE0-macOS.md) · [Модель безопасности](docs/SECURITY.md) · [Интерфейс](docs/UX.md)

### Версия приложения

Одна ветка с PR для изменений приложения получает одну версию. Включи Git-хук один раз в своём клоне:

```bash
git config --local core.hooksPath .githooks
```

Начинай ветку от актуального `main`. Первый коммит с правками кода или сборки увеличит patch в [Version.xcconfig](Version.xcconfig). Следующие коммиты в этой ветке сохранят тот же номер. Правки только документации и настроек GitHub Actions версию не меняют. Для намеренного повышения minor или major внеси нужный номер в `Version.xcconfig` и добавь файл в коммит. Если параллельные PR получили одинаковый номер, обнови номер второй ветки перед мержем.

| Каталог | Назначение |
| --- | --- |
| [core/](core/) | Rust-парсеры, модели, генерация sing-box JSON и UniFFI API |
| [macos/](macos/) | SwiftUI-клиент, локальное хранилище и привилегированный launchd-helper |
| [android/](android/) и [windows/](windows/) | Kotlin/Compose с Android VpnService и WPF-клиент на общем Rust-ядре |
| [scripts/](scripts/), [packaging/](packaging/) и [.github/workflows/](.github/workflows/) | Локальная сборка и упаковка, ручные сборки GitHub Actions |
| [design-prototype/](design-prototype/) и [app/](app/) | Веб-прототипы интерфейса |

Код Wisp распространяется под [MIT License](LICENSE). Условия распространения sing-box и место хранения лицензий описаны в [уведомлениях о сторонних компонентах](docs/THIRD_PARTY_NOTICES.md).

## Системный анализ

### Компоненты и границы доверия на macOS

Пользовательское приложение импортирует профили и управляет подключением. Системные маршруты меняет sing-box, запущенный через root-helper. Rust-ядро встроено в клиент и helper. Провайдер подписки поставляет конфигурации, а сервер выбранной точки пропускает трафик.

```mermaid
flowchart LR
    Feed["HTTPS-провайдер подписки"]
    Node["Сервер выбранной точки"]
    Site["Сайт или сервис"]
    Apps["Приложения macOS"]
    Core["wisp-core · Rust и UniFFI"]

    subgraph UserSpace["Пользовательская учётная запись"]
        UI["Wisp · SwiftUI"]
        Store[("Профили и настройки")]
    end

    subgraph System["Системные процессы"]
        Helper["launchd-helper · root"]
        Box["sing-box · TUN и маршруты"]
    end

    Feed -->|"Список URI"| UI
    UI <-->|"Чтение и запись"| Store
    UI -->|"Парсинг"| Core
    UI <-->|"Проверяемый XPC"| Helper
    Helper -->|"Генерация JSON"| Core
    Helper -->|"Запуск и остановка"| Box
    Box -->|"Метрики и пробы · loopback с токеном"| UI
    Apps --> Box
    Box -->|"VPN-маршрут"| Node --> Site
    Box -->|"Прямое правило"| Site
```

### Подключение и отказ

```mermaid
sequenceDiagram
    actor User as Пользователь
    participant App as Wisp
    participant Helper as Root-helper
    participant Tunnel as sing-box

    User->>App: Подключиться
    App->>Helper: XPC с профилями, режимом и доменными правилами
    Helper->>Helper: Проверить параметры и сгенерировать JSON
    Helper->>Tunnel: Запустить процесс с TUN
    alt Ошибка запуска
        Helper-->>App: Ошибка
        App-->>User: Показать ошибку
    else Процесс запущен
        Helper-->>App: Сессия и токен локального API
        par Проверка выхода
            App->>Tunnel: Проверить активный выход через Clash API
        and Проверка системного трафика
            App->>App: Выполнить HTTPS-запрос
        end
        alt Обе проверки прошли
            App-->>User: Подключено
        else Проверка трафика не прошла
            App-->>User: Сбой VPN, отключение доступно
        end
        User->>App: Отключить
        App->>Helper: Остановить сессию
        Helper->>Tunnel: SIGTERM
        opt Процесс завершился
            Helper-->>App: Активный конфиг очищен
        end
    end
```

### Импорт профилей

```mermaid
flowchart TD
    Input["Ссылка на точку, список URI или HTTPS-подписка"] --> IsURL{"URL подписки?"}
    IsURL -->|"Да"| Fetch["Проверить DNS и загрузить по HTTPS"]
    IsURL -->|"Нет"| Parse["Разобрать ссылку или декодировать список"]
    Fetch --> Parse
    Fetch -->|"Ошибка загрузки"| Keep["Показать ошибку, сохранить предыдущие данные"]
    Parse --> Usable{"Есть поддерживаемые профили?"}
    Usable -->|"Да"| Save["Сохранить точки и показать причины пропуска"]
    Usable -->|"Нет"| Keep
    Save --> Changed{"Изменился набор URI при активном VPN?"}
    Changed -->|"Нет"| Same["Оставить сессию"]
    Changed -->|"Да"| Choice{"Остались точки и доступен ручной выбор, если он нужен?"}
    Choice -->|"Да"| Restart["Применить новый список и проверить выход"]
    Choice -->|"Нет"| Stop["Отключить VPN и предложить выбрать точку"]
```

### Ограничения

Состояние «Подключено» зависит от доступности контрольных HTTPS-адресов. Оно не гарантирует, что конкретный сайт откроется. На macOS подпись ad-hoc и SHA-256 помогают проверить целостность сборки. Пакет распространяется без Developer ID и нотариализации. [Архитектура проверок](docs/ARCHITECTURE.md) · [Модель безопасности](docs/SECURITY.md)
