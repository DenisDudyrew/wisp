# Wisp

[Русский](README.md) · **English**

Wisp is an open-source VPN client for macOS and Android. Add a subscription and Wisp picks a server for you. If the connection drops, it tries another server from your list.

**You’ll need your own server link or a subscription from a provider.** Wisp doesn’t supply servers.

## Download and install

Open the [latest Wisp release](https://github.com/DenisDudyrew/wisp/releases/latest) and look under **Assets**.

| Device | Download | Installation |
| --- | --- | --- |
| Apple silicon Mac running macOS 14 or later | `.pkg` | [Mac guide](docs/en/INSTALL-macOS.md) · requires administrator access |
| Phone or tablet running Android 8 or later | `.apk` | [Android guide](docs/en/Android.md) |

## Connect for the first time

1. Copy your server link or subscription URL from your provider.
2. Select **Вставить из буфера** (Paste from clipboard) on the welcome screen or enter the link manually. On Android you can also photograph a QR code or choose an image from your gallery.
3. If the import dialog opens, review the link and select **Добавить** (Add). Servers will appear in the list of points.
4. Leave **Авто** (Auto) selected and press the power button. Approve the system VPN prompt if it appears.
5. Wait for **Подключено** (Connected). Press the power button again to disconnect.

Wisp checks GitHub for updates at launch once a day. To check manually, open **Настройки → О приложении → Проверить обновления** (Settings → About → Check for updates). You control the download and installation.

## Choose a mode

| Mode | When to use it |
| --- | --- |
| **Авто** (Auto) | Everyday use. Wisp remembers how servers performed on your current network. |
| **Скорость** (Speed) | Games and calls where low latency matters. |
| **Стабильность** (Stability) | Long sessions where you want to avoid interruptions. |
| **Вручную** (Manual) | When you need a specific country or server. Select a server in the list and switch to this mode. |

## More ways to use Wisp

- **Set rules for websites.** Open your bank’s website directly and always use the VPN for your work portal. Sites you access directly can see your usual public IP address.
- **Compare servers.** Sort the list by latency. A lower number in milliseconds means a quicker response.
- **On Mac**, control the VPN from the menu bar. Closing the window keeps you connected. Quitting Wisp disconnects the VPN.
- **On Android**, add a home screen widget or a Wisp tile in Quick Settings.

### Why are some servers missing?

Wisp reads link lists, Clash/Mihomo YAML, sing-box JSON and Xray JSON. It imports compatible endpoints and keeps its own DNS and routing settings. [Supported formats and limitations](docs/en/DEVELOPMENT.md#profiles-and-routing)

[Release notes](docs/en/release-notes/) · [Documentation](docs/en/README.md) · [Report an issue](https://github.com/DenisDudyrew/wisp/issues) · [MIT license](LICENSE)
