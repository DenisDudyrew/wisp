# Устройство прототипа Wisp

[Запуск](README.md) · [English](../docs/en/PROTOTYPES.md)

- [Home.tsx](src/pages/Home.tsx) переключает макеты Android и macOS.
- [useWisp.ts](src/components/wisp/useWisp.ts) моделирует подключение и смену выхода.
- [Компоненты Wisp](src/components/wisp/) содержат экраны и тестовые данные.
- [package.json](package.json) задаёт команды Vite, TypeScript и ESLint. Точные версии зависимостей зафиксированы в [package-lock.json](package-lock.json).

Поведение нативных клиентов описано в [архитектуре](../docs/ARCHITECTURE.md).
