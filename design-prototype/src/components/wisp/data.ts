export type WispServer = {
  id: string
  city: string
  cc: string
  ping: number
  load: number // %
  hue: number // градиентная «флаго-точка» (legacy, с v0.2 чипы однотонные)
}

export const initialServers: WispServer[] = [
  { id: 'nl2', city: 'Амстердам', cc: 'NL', ping: 24, load: 31, hue: 265 },
  { id: 'de1', city: 'Франкфурт', cc: 'DE', ping: 31, load: 44, hue: 210 },
  { id: 'fi1', city: 'Хельсинки', cc: 'FI', ping: 47, load: 18, hue: 190 },
  { id: 'tr1', city: 'Стамбул', cc: 'TR', ping: 68, load: 57, hue: 330 },
  { id: 'jp1', city: 'Токио', cc: 'JP', ping: 142, load: 36, hue: 150 },
  { id: 'us1', city: 'Нью-Йорк', cc: 'US', ping: 118, load: 72, hue: 25 },
]

export type WispMode = 'auto' | 'speed' | 'stable'

export const modeMeta: Record<WispMode, { label: string; hint: string }> = {
  auto: { label: 'Авто', hint: 'Wisp решает сам' },
  speed: { label: 'Скорость', hint: 'минимальный пинг' },
  stable: { label: 'Стабильность', hint: 'наименьшая нагрузка' },
}

export function pickBest(servers: WispServer[], mode: WispMode, excludeId?: string): WispServer {
  const pool = servers.filter((s) => s.id !== excludeId)
  const score = (s: WispServer) =>
    mode === 'speed' ? s.ping : mode === 'stable' ? s.load : s.ping * 0.7 + s.load * 0.6
  return pool.reduce((a, b) => (score(b) < score(a) ? b : a))
}

export const probeSteps = [
  'Сканируем точки…',
  'NL · Амстердам — 24 мс ✓',
  'DE · Франкфурт — 31 мс ✓',
  'FI · Хельсинки — 47 мс ✓',
  'Выбрали лучший ✨',
]
