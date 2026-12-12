# Interactive prototypes

[Русский](../../design-prototype/README.md) · [Interface guide](UX.md)

The [Lime prototype](../../design-prototype/) and [alternate web project](../../app/) simulate the Android and macOS interfaces. Use fictional data. They demonstrate onboarding, connecting, switching modes, importing profiles and recovering after a simulated outage. They do not create a VPN tunnel.

| Directory | Install | Run | Build |
| --- | --- | --- | --- |
| `design-prototype` | `npm install` | `npm run dev` | `npm run build` |
| `app` | `npm ci` | `npm run dev` | `npm run build` |

Run commands inside the selected directory. Both projects use React, TypeScript and Vite and produce a local `dist/` directory. In `app`, run `npm run lint` for ESLint.

Start with [Home.tsx](../../app/src/pages/Home.tsx) for the device switcher and [useWisp.ts](../../app/src/components/wisp/useWisp.ts) for the simulated connection state. The [Lime components](../../design-prototype/src/components/wisp/) contain the Android and Mac views, sample data and UI controls.
