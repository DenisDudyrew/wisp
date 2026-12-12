# Wisp для Windows

[English](../windows/README.md) · [Статус](STATUS.md)

Экспериментальный WPF-клиент для Windows 10 и 11 x64. Импортирует отдельные ссылки, списки URI в тексте или Base64 и HTTPS-подписки. Профили шифруются через DPAPI текущего пользователя. Rust CLI генерирует конфигурацию, приложение проверяет её через `sing-box check` и управляет процессом.

## Сборка

Установи Rust stable и .NET 8 SDK. Укажи путь к официальному sing-box для Windows x64. Запусти из корня проекта в PowerShell.

```powershell
$env:SING_BOX_EXE = 'C:\tools\sing-box.exe'
.\windows\build.ps1
```

Запускай `Wisp.exe` из `windows/dist`, оставив рядом `sing-box.exe` и `wisp-windows-core.exe`. Для установки маршрутов нужны права администратора. Установщик и отдельная системная служба пока в плане. Работа реального туннеля на Windows требует проверки.
