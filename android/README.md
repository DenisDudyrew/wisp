# Wisp для Android

[English](../docs/en/Android.md) · [Документация](../docs/README.md)

Пакет `com.denisdudyrew.wisp` рассчитан на Android 8.0 и новее, ABI `arm64-v8a` и `x86_64`. Системный туннель работает в foreground-сервисе и переживает закрытие экрана приложения.

## Установка и обновление

Скачай APK и соответствующую контрольную сумму из [стабильного релиза 1.0.6](https://github.com/DenisDudyrew/wisp/releases/tag/v1.0.6). Сверь SHA-256, открой APK и подтверди установку. Для обновления поверх существующего приложения нужны тот же сертификат и больший versionCode. У 1.0.7 номер сборки 6.

Добавь ссылку или подписку и разреши Android создать VPN. При нажатии на режим откроется меню. В 1.0.7 галочка показывает сохранённый выбор, а подпись «Активная точка» — текущий выход. Нажми на протокол для подробностей.

Фоновое задание JobScheduler учитывает интервал провайдера и сохраняется после перезагрузки. Без интервала Wisp использует 12 часов. При ошибке сохраняется рабочая копия, повтор назначается через 10 минут. Android может отложить запуск из-за ограничений сети или энергосбережения. Нажми на время обновления, чтобы увидеть сведения о подписке.

## Сборка

Нужны JDK 17 или 21, Gradle 8.13, Android SDK 36, Build Tools 36.0.0, NDK 28.2.13676358, Go 1.26.11 и Rust с Android-таргетами.

```bash
export ANDROID_NDK_HOME="$ANDROID_HOME/ndk/28.2.13676358"
rustup target add aarch64-linux-android x86_64-linux-android
cargo install uniffi --version 0.33.0 --locked --features cli
go install github.com/sagernet/gomobile/cmd/gomobile@v0.1.12 github.com/sagernet/gomobile/cmd/gobind@v0.1.12
gradle --no-daemon -p android :app:lintRelease :app:assembleRelease
```

Неподписанный файл появится в `android/app/build/outputs/apk/release/app-release-unsigned.apk`. Для release-подписи используй `zipalign -P 16` перед `apksigner sign`. Подписывай обновления одним ключом. Для проверки запусти `apksigner verify --verbose --print-certs` и `zipalign -c -P 16 4` на итоговом APK.

## Уведомления

Постоянное уведомление VPN и сообщения о событиях подключения создаёт само приложение. На Android 13 и новее выдай Wisp разрешение на уведомления.

Для удалённых пушей положи Firebase-конфиг для `com.denisdudyrew.wisp` в `android/app/google-services.json` перед сборкой. Затем включи «Пуши Wisp» в настройках приложения. Клиент подписывается на тему `wisp-announcements`. Отправляй из Firebase в эту тему. Для сообщений с данными клиент читает поля `title` и `body`.

## Быстрый доступ к VPN

В настройках Wisp можно добавить компактный или широкий виджет на главный экран, а также плитку Wisp в быстрые настройки Android. Виджет показывает состояние соединения, широкий вариант показывает и активную точку. Кнопка питания в виджете и плитка переключают VPN. При первом подключении Android запросит разрешение.

Виджеты также доступны в списке виджетов лаунчера. Плитку можно добавить вручную через «Изменить» в шторке. Цвет активной плитки задаёт тема Android.

## Исходники движка

Android использует встроенный libbox из закреплённого upstream sing-box v1.14.6. Точный коммит и теги сборки указаны в [build-android-libbox.sh](../scripts/build-android-libbox.sh). [Лицензии сторонних компонентов](../docs/THIRD_PARTY_NOTICES.md)
