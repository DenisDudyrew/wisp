# Wisp — дизайн-прототип v0.2 (lime)

[English](../docs/en/PROTOTYPES.md)

Кликабельный интерактивный прототип UI для Android и macOS. Эталон дизайн-системы: `../docs/UX.md`.

## Запуск

```bash
npm install
npm run dev
```

Сборка: `npm run build` → `dist/`.

## Что кликабельно

- Онбординг (3 слайда) → главный экран
- Большая кнопка: off → connecting (имитация проверки точек) → connected
- Кнопка «Обрыв» в шапке — симуляция failover
- Список точек: режимы Авто/Скорость/Стабильность, ручной выбор, импорт конфига
- Переключатель Android / macOS

## Стек

React 19 + Vite + Tailwind CSS 3 + lucide-react. Шрифт Inter.

## Структура

```
src/
├── pages/Home.tsx          # страница прототипа: шапка, рамки устройств, заметки
├── components/wisp/
│   ├── useWisp.ts          # стейт-машина: подключение, пробы, failover, импорт
│   ├── data.ts             # точки, режимы, скоринг, шаги проб
│   ├── bits.tsx            # UI-примитивы: кнопка, тост, список, модалка, онбординг
│   ├── AndroidApp.tsx      # экран Android
│   └── MacApp.tsx          # окно macOS
└── index.css               # шрифты, keyframes, ::selection
```
