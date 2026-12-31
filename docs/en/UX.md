# Interface and Lime design system

[Русский](../UX.md) · [Documentation](README.md)

The round power button sits at the top of the server list. As you scroll, a compact action appears in the header. The add button stays at the bottom. On macOS you can also use the menu bar. Android offers widgets and a Quick Settings tile.

## Windows 1.5.1

Right-click the tray icon to change mode. In automatic modes clicking a server opens its actions. Choose Manual to change the active server. Closing the window keeps the tunnel running. Use **Выход из Wisp** in the tray to quit. [Main window and tray screenshots](../../windows/README.md#controls)

Windows uses its own title bar with the logo and minimise, maximise and hide-to-tray buttons. The embedded Onest font, session traffic graph, smooth speed counters and other motion follow the Windows animation setting; when animations are disabled the indicators stay static.

## Reading the connection state

| State | What to expect |
| --- | --- |
| Off | Choose a profile or add a server to begin. |
| Starting or searching | Wisp checks traffic and shows progress. Motion is reduced when system animations are disabled. |
| Connected | A steady glow, the current exit, upload and download rates and session time. |
| Recovering | Amber status and text explain the retry. You can still disconnect. |

## Server list in 1.0.7

Servers are grouped by subscription. Manually added servers form a separate group. A lime outline and **Активная точка** mark the active exit. A checkmark records the saved choice. Selecting another server in an automatic mode does not move traffic to it.

Provider names can include cities. Android recognizes explicit country labels for flags. Tap the protocol to reveal address, port, transport and measurement time. A dash means no measurement. **Нет связи** indicates a failed check. Sort by name or latency within each group. Unmeasured entries sort last by latency.

On Mac use **⌘F** to search server names, addresses, protocols and provider names. Matching groups open temporarily. Clearing the search restores the previous collapsed groups. The minimum window width is 230 points. Narrow windows use a mode menu.

On Android tap the mode button for Auto, Speed, Stability or Manual. Tap the next refresh time for provider details. Long announcements and warnings expand independently.

## Visual references

[Android direction](../mockups/android.png) · [Mac window study](../mockups/macos.png) · [Menu bar concept](../mockups/menu.png) · [List studies](../mockups/mac.html) · [Interactive prototypes](PROTOTYPES.md)

The Mac layout retains the 1.0.6 window behavior. The [theme source](../../macos/Shared/LimeTheme.swift) defines the palette. System typography uses monospaced digits for rates and time.

| Token | Color | Role |
| --- | --- | --- |
| ink | #111310 | Background |
| panel | #1A1D18 | Cards |
| line | #30352C | Dividers |
| acid | #D4F58A | Primary action and active state |
| acidDeep | #243313 | Text on lime |
| amb | #E9C17C | Warnings |
| text | #EFF1E9 | Primary text |
| textMuted | #8E9588 | Secondary text |

Latency thresholds are 40, 80 and 130 ms. Text accompanies connection colors.
