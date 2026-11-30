import { useState } from 'react'
import { Monitor, RotateCcw, Smartphone, ZapOff } from 'lucide-react'
import AndroidApp from '../components/wisp/AndroidApp'
import MacApp from '../components/wisp/MacApp'
import { useWisp } from '../components/wisp/useWisp'

type Device = 'android' | 'macos'

const notes = [
  {
    n: '01',
    title: 'Одна кнопка',
    text: 'Главный экран — это кнопка. Всё остальное вторично и спрятано. Никакого жаргона: tunnel, proxy, VLESS пользователь никогда не увидит.',
  },
  {
    n: '02',
    title: 'Smart Engine виден, но не мешает',
    text: 'Во время подключения показываем живые пробы точек — пользователь видит, что Wisp «думает» за него. Это магия и доверие.',
  },
  {
    n: '03',
    title: 'Failover как фича, а не ошибка',
    text: 'Кнопка «Обрыв» показывает главное: сервер умер — тост «Уже переключили ✨», сессия жива. Нажми её при активном подключении.',
  },
  {
    n: '04',
    title: 'Продвинутость по свайпу',
    text: 'Режимы «Авто / Скорость / Стабильность» и ручной выбор точки — на втором экране. Кто хочет копаться — найдёт, кто не хочет — не увидит.',
  },
]

function Prototype({ onReset }: { onReset: () => void }) {
  const [device, setDevice] = useState<Device>('android')
  const w = useWisp()

  return (
    <>
      {/* шапка прототипа */}
      <header className="mb-8 flex w-full flex-wrap items-center justify-between gap-4">
        <div>
          <h1 className="font-display text-2xl text-[#eff1e9]">
            wisp<span className="text-acid">.</span>{' '}
            <span className="ml-1 font-sans text-sm font-normal tracking-normal text-[#77816c]">
              дизайн-прототип v0.2 · lime
            </span>
          </h1>
          <p className="mt-1 text-[13px] text-[#77816c]">Android + macOS (Apple Silicon) · MVP</p>
        </div>
        <div className="flex flex-wrap items-center gap-2">
          <div className="flex rounded-2xl border border-line bg-panel p-1" role="tablist" aria-label="Платформа">
            {(
              [
                { id: 'android', label: 'Android', icon: Smartphone },
                { id: 'macos', label: 'macOS', icon: Monitor },
              ] as const
            ).map(({ id, label, icon: Icon }) => (
              <button
                key={id}
                role="tab"
                aria-selected={device === id}
                onClick={() => setDevice(id)}
                className={`flex cursor-pointer items-center gap-1.5 rounded-xl px-4 py-2 text-[13px] font-semibold transition-all duration-200 outline-none focus-visible:ring-2 focus-visible:ring-acid/60 ${
                  device === id ? 'bg-acid font-bold text-[#243313]' : 'text-[#8e9588] hover:text-[#eff1e9]'
                }`}
              >
                <Icon size={15} /> {label}
              </button>
            ))}
          </div>
          <button
            onClick={w.simulateDrop}
            disabled={w.conn !== 'on'}
            title="Симулировать обрыв сервера"
            className="flex cursor-pointer items-center gap-1.5 rounded-xl border border-[#665636] bg-[#363121] px-4 py-2 text-[13px] font-semibold text-amb transition-all outline-none hover:border-amb/60 hover:bg-[#453e26] focus-visible:ring-2 focus-visible:ring-amb/60 disabled:cursor-not-allowed disabled:opacity-30"
          >
            <ZapOff size={15} /> Обрыв
          </button>
          <button
            onClick={onReset}
            title="Сбросить прототип"
            aria-label="Сбросить прототип"
            className="cursor-pointer rounded-xl border border-line bg-panel p-2.5 text-[#8e9588] transition-all outline-none hover:border-[#4a5739] hover:text-[#eff1e9] focus-visible:ring-2 focus-visible:ring-acid/60"
          >
            <RotateCcw size={15} />
          </button>
        </div>
      </header>

      {/* устройство */}
      <div className="flex w-full justify-center">
        {device === 'android' ? (
          <div className="wisp-pop relative origin-top rounded-[3rem] border border-[#3a4433] bg-black p-[10px] shadow-[0_40px_120px_-20px_rgba(212,245,138,0.18)] max-sm:scale-[0.92]">
            {/* punch-hole камера */}
            <div className="absolute top-[22px] left-1/2 z-20 h-[22px] w-[90px] -translate-x-1/2 rounded-full bg-black" />
            <div className="h-[720px] w-[360px] overflow-hidden rounded-[2.5rem]">
              <AndroidApp w={w} />
            </div>
          </div>
        ) : (
          <div className="wisp-pop w-full max-w-[940px] overflow-hidden rounded-2xl border border-[#3a4433] bg-black shadow-[0_40px_120px_-20px_rgba(212,245,138,0.14)]">
            {/* тайтлбар */}
            <div className="flex items-center gap-2 border-b border-line bg-[#151812] px-4 py-3">
              <span className="h-3 w-3 rounded-full bg-[#ff5f57]" />
              <span className="h-3 w-3 rounded-full bg-[#febc2e]" />
              <span className="h-3 w-3 rounded-full bg-[#28c840]" />
              <span className="ml-3 text-[12px] font-medium tracking-wide text-[#77816c]">
                wisp — macOS · Apple Silicon
              </span>
            </div>
            <div className="h-[540px]">
              <MacApp w={w} />
            </div>
          </div>
        )}
      </div>

      {/* подсказка */}
      <p className="mt-6 text-center text-[13px] text-[#77816c]">
        Кликай по кнопке, открывай список точек, меняй режимы, импортируй конфиг — прототип живой.
      </p>

      {/* дизайн-решения */}
      <section className="mt-12 grid w-full gap-3 sm:grid-cols-2">
        {notes.map((n) => (
          <article
            key={n.n}
            className="rounded-3xl border border-line bg-panel p-5 transition-colors hover:border-[#4a5739]"
          >
            <div className="mb-2 flex items-center gap-3">
              <span className="font-display text-[12px] text-acid/80">{n.n}</span>
              <h3 className="text-[15px] font-bold text-[#eff1e9]">{n.title}</h3>
            </div>
            <p className="text-[13.5px] leading-relaxed text-[#8e9588]">{n.text}</p>
          </article>
        ))}
      </section>
    </>
  )
}

export default function Home() {
  const [session, setSession] = useState(0)
  return (
    <div className="min-h-dvh bg-[#0d0f0b] font-sans text-[#eff1e9] antialiased">
      {/* фоновые свечения страницы */}
      <div
        aria-hidden
        className="pointer-events-none fixed inset-0"
        style={{
          background:
            'radial-gradient(60% 40% at 20% 0%, rgba(212,245,138,0.06), transparent 60%), radial-gradient(50% 40% at 90% 100%, rgba(169,201,106,0.05), transparent 60%)',
        }}
      />
      <div className="relative mx-auto flex max-w-6xl flex-col items-center px-4 py-8 md:px-8">
        <Prototype key={session} onReset={() => setSession((s) => s + 1)} />
      </div>
    </div>
  )
}
