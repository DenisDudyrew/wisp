import { Power, Plus, X, Radar, Zap, Repeat2, ChevronRight } from 'lucide-react'
import { useState } from 'react'
import { modeMeta, probeSteps, type WispMode, type WispServer } from './data'
import type { ConnState } from './useWisp'

/* ---------- флаго-точка ---------- */
export function FlagDot({ cc, size = 40, active = false }: { cc: string; size?: number; active?: boolean }) {
  return (
    <div
      className="flex shrink-0 items-center justify-center rounded-xl font-bold"
      style={{
        width: size,
        height: size,
        fontSize: size * 0.3,
        background: active ? '#d4f58a' : '#293323',
        border: `1px solid ${active ? '#d4f58a' : '#3a482e'}`,
        color: active ? '#243313' : '#aebe9c',
      }}
    >
      {cc}
    </div>
  )
}

/* ---------- пинг-бары ---------- */
export function PingBars({ ping }: { ping: number }) {
  const level = ping < 40 ? 4 : ping < 80 ? 3 : ping < 130 ? 2 : 1
  const color = ping < 40 ? '#d4f58a' : ping < 80 ? '#c9e29b' : ping < 130 ? '#e9c17c' : '#f0b2a9'
  return (
    <div className="flex items-end gap-[3px]" aria-label={`пинг ${ping} мс`}>
      {[0.45, 0.65, 0.85, 1].map((h, i) => (
        <span
          key={i}
          className="w-[3px] rounded-full"
          style={{
            height: 14 * h,
            background: i < level ? color : 'rgba(239,241,233,0.12)',
          }}
        />
      ))}
    </div>
  )
}

/* ---------- главная кнопка ---------- */
export function ConnectButton({
  conn,
  onClick,
  size = 216,
}: {
  conn: ConnState
  onClick: () => void
  size?: number
}) {
  const on = conn === 'on'
  const connecting = conn === 'connecting'
  return (
    <button
      onClick={onClick}
      aria-label={on ? 'Отключиться' : 'Подключиться'}
      className="group relative grid cursor-pointer place-items-center rounded-full transition-transform duration-200 ease-out outline-none active:scale-95 focus-visible:ring-4 focus-visible:ring-acid/50"
      style={{ width: size, height: size }}
    >
      {/* свечение */}
      <span
        className="absolute inset-[-18%] rounded-full blur-3xl transition-opacity duration-500"
        style={{
          opacity: on ? 0.4 : connecting ? 0.28 : 0.12,
          background: 'radial-gradient(circle, #d4f58a 0%, transparent 65%)',
        }}
      />
      {/* кольца сканирования */}
      {connecting && (
        <>
          <span className="wisp-ring absolute inset-0 rounded-full border border-acid/50" />
          <span className="wisp-ring absolute inset-0 rounded-full border border-acid/30 [animation-delay:0.7s]" />
        </>
      )}
      {/* тело */}
      <span
        className="absolute inset-0 rounded-full transition-all duration-300"
        style={{
          background: on
            ? 'linear-gradient(150deg, #e0ffa2 0%, #d4f58a 45%, #a9cf5e 100%)'
            : 'linear-gradient(150deg, rgba(212,245,138,0.10), rgba(212,245,138,0.04))',
          border: on ? '1px solid rgba(255,255,255,0.45)' : '1px solid rgba(212,245,138,0.35)',
          boxShadow: on
            ? '0 0 60px rgba(212,245,138,0.35), inset 0 1px 0 rgba(255,255,255,0.5)'
            : 'inset 0 0 24px rgba(212,245,138,0.10)',
          backdropFilter: 'blur(8px)',
        }}
      />
      {/* вращающийся конический бордер при connecting */}
      {connecting && (
        <span
          className="wisp-spin absolute inset-[6px] rounded-full"
          style={{
            background: 'conic-gradient(from 0deg, transparent 0 70%, #d4f58a 85%, transparent 100%)',
            mask: 'radial-gradient(farthest-side, transparent calc(100% - 3px), #000 calc(100% - 2px))',
            WebkitMask: 'radial-gradient(farthest-side, transparent calc(100% - 3px), #000 calc(100% - 2px))',
          }}
        />
      )}
      <Power
        className="relative transition-all duration-300"
        style={{
          width: size * 0.3,
          height: size * 0.3,
          color: on ? '#243313' : '#d4f58a',
          filter: on ? undefined : 'drop-shadow(0 0 12px rgba(212,245,138,0.45))',
        }}
        strokeWidth={2.2}
      />
    </button>
  )
}

/* ---------- сегмент режимов ---------- */
export function ModeSegmented({
  mode,
  onChange,
}: {
  mode: WispMode
  onChange: (m: WispMode) => void
}) {
  const modes: WispMode[] = ['auto', 'speed', 'stable']
  return (
    <div
      role="radiogroup"
      aria-label="Режим выбора сервера"
      className="flex rounded-2xl border border-line bg-[#151812] p-1"
    >
      {modes.map((m) => (
        <button
          key={m}
          role="radio"
          aria-checked={mode === m}
          onClick={() => onChange(m)}
          title={modeMeta[m].hint}
          className={`flex-1 cursor-pointer rounded-xl px-3 py-2 text-[13px] font-semibold transition-all duration-200 outline-none focus-visible:ring-2 focus-visible:ring-acid/60 ${
            mode === m
              ? 'bg-acid font-bold text-[#243313] shadow-[0_2px_16px_rgba(212,245,138,0.18)]'
              : 'text-[#8e9588] hover:text-[#eff1e9]'
          }`}
        >
          {modeMeta[m].label}
        </button>
      ))}
    </div>
  )
}

/* ---------- строка сервера ---------- */
export function ServerRow({
  server,
  active,
  onSelect,
}: {
  server: WispServer
  active: boolean
  onSelect: (s: WispServer) => void
}) {
  return (
    <button
      onClick={() => onSelect(server)}
      className={`flex w-full cursor-pointer items-center gap-3 rounded-2xl border px-3 py-3 text-left transition-all duration-200 outline-none focus-visible:ring-2 focus-visible:ring-acid/60 ${
        active
          ? 'border-acid/50 bg-acid/[0.08]'
          : 'border-line bg-panel hover:border-[#4a5739] hover:bg-[#20241c]'
      }`}
    >
      <FlagDot cc={server.cc} active={active} />
      <div className="min-w-0 flex-1">
        <div className="truncate text-[14px] font-bold text-[#eff1e9]">{server.city}</div>
        <div className="text-[12px] text-[#8e9588]">нагрузка {server.load}%</div>
      </div>
      <div className="flex items-center gap-2">
        <span className="text-[12px] font-semibold tabular-nums text-[#a3ae96]">{server.ping} мс</span>
        <PingBars ping={server.ping} />
      </div>
      {active && <span className="h-2 w-2 rounded-full bg-acid shadow-[0_0_10px_#d4f58a]" />}
    </button>
  )
}

/* ---------- тост ---------- */
export function Toast({ msg }: { msg: string | null }) {
  if (!msg) return null
  return (
    <div className="wisp-toast pointer-events-none absolute top-4 right-4 left-4 z-40 flex justify-center">
      <div className="rounded-xl border border-[#627e47] bg-[#303f25]/95 px-4 py-2.5 text-[13px] font-semibold text-acid shadow-2xl shadow-black/50 backdrop-blur-xl">
        {msg}
      </div>
    </div>
  )
}

/* ---------- список серверов ---------- */
export function ServerPanel({
  servers,
  current,
  mode,
  onMode,
  onSelect,
  onAdd,
}: {
  servers: WispServer[]
  current: WispServer | null
  mode: WispMode
  onMode: (m: WispMode) => void
  onSelect: (s: WispServer) => void
  onAdd: () => void
}) {
  return (
    <div className="flex min-h-0 flex-1 flex-col gap-3">
      <ModeSegmented mode={mode} onChange={onMode} />
      <p className="px-1 text-[11.5px] leading-snug text-[#77816c]">
        {mode === 'auto'
          ? 'Режим «Авто»: Wisp сам выбирает лучшую точку и переключает без тебя.'
          : `Режим «${modeMeta[mode].label}»: приоритет — ${modeMeta[mode].hint}.`}
      </p>
      <div className="flex min-h-0 flex-1 flex-col gap-2 overflow-y-auto pr-0.5">
        {servers.map((s) => (
          <ServerRow key={s.id} server={s} active={current?.id === s.id} onSelect={onSelect} />
        ))}
      </div>
      <button
        onClick={onAdd}
        className="flex cursor-pointer items-center justify-center gap-2 rounded-2xl border border-dashed border-[#536b32] bg-acid/[0.04] py-3 text-[13px] font-bold text-acid-dim transition-all duration-200 outline-none hover:border-acid/60 hover:bg-acid/[0.09] hover:text-acid focus-visible:ring-2 focus-visible:ring-acid/60"
      >
        <Plus size={16} strokeWidth={2.5} /> Добавить конфиг / подписку
      </button>
    </div>
  )
}

/* ---------- модалка импорта ---------- */
export function AddConfigModal({
  open,
  onClose,
  onAdd,
}: {
  open: boolean
  onClose: () => void
  onAdd: (link: string) => void
}) {
  const [value, setValue] = useState('vless://a1b2c3@nl-2.wisp.example:443')
  if (!open) return null
  return (
    <div
      className="absolute inset-0 z-50 grid place-items-center bg-[#070d04]/80 p-5 backdrop-blur-sm"
      onClick={onClose}
      role="dialog"
      aria-modal="true"
      aria-label="Импорт конфига"
    >
      <div
        className="wisp-pop w-full max-w-[340px] rounded-3xl border border-[#4c6339] bg-[#1b2514] p-5 shadow-2xl"
        onClick={(e) => e.stopPropagation()}
      >
        <div className="mb-3 flex items-center justify-between">
          <h3 className="text-[15px] font-bold text-[#eff1e9]">Импорт конфига</h3>
          <button
            onClick={onClose}
            aria-label="Закрыть"
            className="cursor-pointer rounded-lg p-1.5 text-[#8e9588] transition-colors outline-none hover:bg-white/10 hover:text-white focus-visible:ring-2 focus-visible:ring-acid/60"
          >
            <X size={16} />
          </button>
        </div>
        <input
          value={value}
          onChange={(e) => setValue(e.target.value)}
          placeholder="vless://… или ссылка-подписка"
          className="mb-1 w-full rounded-xl border border-[#445932] bg-[#10180b] px-3 py-2.5 font-mono text-[12px] text-[#e3f0d7] outline-none placeholder:text-[#657c51] focus:border-acid/70"
        />
        <p className="mb-4 text-[11.5px] text-[#77816c]">
          Поддерживаем: vless://, vmess://, trojan://, ss://, hysteria2://, подписки и QR.
        </p>
        <button
          onClick={() => value.trim() && onAdd(value.trim())}
          className="w-full cursor-pointer rounded-xl bg-acid py-2.5 text-[13.5px] font-bold text-[#243313] transition-all duration-150 outline-none hover:bg-[#e0ffa2] active:scale-[0.98] focus-visible:ring-2 focus-visible:ring-acid/70"
        >
          Импортировать
        </button>
      </div>
    </div>
  )
}

/* ---------- онбординг ---------- */
const slides = [
  {
    icon: Zap,
    title: 'Одна кнопка. Всё.',
    text: 'Никаких «туннелей», «прокси» и «протоколов». Тапнул — и ты в сети.',
  },
  {
    icon: Radar,
    title: 'Wisp выбирает за тебя',
    text: 'Мы в реальном времени меряем все точки и подключаем к самой быстрой и живой.',
  },
  {
    icon: Repeat2,
    title: 'Упало? Не заметил.',
    text: 'Если сервер отвалился, Wisp переключит тебя на лету. Сессия не рвётся.',
  },
]

export function Onboarding({ onDone }: { onDone: () => void }) {
  const [idx, setIdx] = useState(0)
  const last = idx === slides.length - 1
  const Icon = slides[idx].icon
  return (
    <div className="flex h-full flex-col items-center justify-between px-7 py-8">
      <div className="flex w-full justify-end">
        <button
          onClick={onDone}
          className="cursor-pointer rounded-full px-3 py-1.5 text-[12.5px] font-semibold text-[#77816c] transition-colors outline-none hover:text-[#eff1e9] focus-visible:ring-2 focus-visible:ring-acid/60"
        >
          Пропустить
        </button>
      </div>
      <div key={idx} className="wisp-pop flex flex-col items-center text-center">
        <div
          className="mb-7 grid h-24 w-24 place-items-center rounded-[1.75rem]"
          style={{
            background: '#242d1b',
            border: '1px solid #536b32',
            boxShadow: '0 0 50px rgba(212,245,138,0.12)',
          }}
        >
          <Icon size={40} className="text-acid" strokeWidth={1.8} />
        </div>
        <h2 className="font-display mb-3 text-[24px] leading-tight text-[#eff1e9]">
          {slides[idx].title}
        </h2>
        <p className="max-w-[260px] text-[13.5px] leading-relaxed text-[#8e9588]">{slides[idx].text}</p>
      </div>
      <div className="flex w-full flex-col items-center gap-5">
        <div className="flex gap-2">
          {slides.map((_, i) => (
            <button
              key={i}
              onClick={() => setIdx(i)}
              aria-label={`Слайд ${i + 1}`}
              className={`h-1.5 cursor-pointer rounded-full transition-all duration-300 outline-none focus-visible:ring-2 focus-visible:ring-acid/60 ${
                i === idx ? 'w-6 bg-acid' : 'w-1.5 bg-[#414c36] hover:bg-[#5a6a46]'
              }`}
            />
          ))}
        </div>
        <button
          onClick={() => (last ? onDone() : setIdx(idx + 1))}
          className="flex w-full cursor-pointer items-center justify-center gap-1.5 rounded-2xl bg-acid py-3.5 text-[14.5px] font-bold text-[#243313] transition-all duration-200 outline-none hover:bg-[#e0ffa2] active:scale-[0.98] focus-visible:ring-2 focus-visible:ring-acid/70"
        >
          {last ? 'Погнали' : 'Дальше'} <ChevronRight size={17} strokeWidth={2.5} />
        </button>
      </div>
    </div>
  )
}

/* ---------- статус под кнопкой ---------- */
export function StatusLine({ conn, stepIdx, current }: { conn: ConnState; stepIdx: number; current: WispServer | null }) {
  if (conn === 'connecting') {
    return (
      <p key={stepIdx} className="wisp-fade text-center text-[13.5px] font-semibold text-acid/90">
        {probeSteps[stepIdx]}
      </p>
    )
  }
  if (conn === 'on' && current) {
    return (
      <p className="text-center text-[13.5px] font-semibold text-[#dbe3d2]">
        {current.city} · <span className="text-acid">{current.ping} мс</span> · ты в сети ✨
      </p>
    )
  }
  return <p className="text-center text-[13.5px] font-medium text-[#77816c]">Тапни — и ты в сети</p>
}
