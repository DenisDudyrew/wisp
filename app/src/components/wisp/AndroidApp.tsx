import { ArrowDown, ArrowUp, Timer, ChevronUp, Wifi } from 'lucide-react'
import { modeMeta } from './data'
import type { WispState } from './useWisp'
import { AddConfigModal, ConnectButton, FlagDot, Onboarding, ServerPanel, StatusLine, Toast } from './bits'

function fmtUptime(s: number) {
  const m = Math.floor(s / 60)
  const sec = s % 60
  return `${String(m).padStart(2, '0')}:${String(sec).padStart(2, '0')}`
}

export default function AndroidApp({ w }: { w: WispState }) {
  return (
    <div
      className="relative flex h-full flex-col overflow-hidden"
      style={{
        background:
          'radial-gradient(120% 80% at 80% -10%, rgba(212,245,138,0.10), transparent 55%), radial-gradient(100% 70% at 0% 110%, rgba(169,201,106,0.07), transparent 50%), #111310',
      }}
    >
      <Toast msg={w.toast} />
      {w.screen === 'onboarding' ? (
        <Onboarding onDone={() => w.setScreen('main')} />
      ) : (
        <>
          {/* статус-бар */}
          <div className="flex items-center justify-between px-6 pt-4 text-[11px] font-semibold text-[#77816c]">
            <span>21:47</span>
            <span className="flex items-center gap-1.5">
              {w.conn === 'on' && <Wifi size={12} className="text-acid" />}
              5G · 100%
            </span>
          </div>
          {/* шапка */}
          <header className="flex items-center justify-between px-6 pt-3">
            <span className="font-display text-[18px] text-[#eff1e9]">
              wisp<span className="text-acid">.</span>
            </span>
            <button
              onClick={() => w.setSheetOpen(true)}
              className="cursor-pointer rounded-full border border-line bg-panel px-3 py-1.5 text-[11.5px] font-bold text-[#a3ae96] transition-all outline-none hover:border-acid/50 hover:text-acid focus-visible:ring-2 focus-visible:ring-acid/60"
            >
              {modeMeta[w.mode].label} ✦
            </button>
          </header>

          {/* центр: кнопка + статус */}
          <div className="flex flex-1 flex-col items-center justify-center gap-7 px-6">
            <ConnectButton conn={w.conn} onClick={w.toggleConnect} />
            <StatusLine conn={w.conn} stepIdx={w.stepIdx} current={w.current} />
          </div>

          {/* статы */}
          <div
            className={`mx-6 mb-3 grid grid-cols-3 gap-2 transition-all duration-300 ${
              w.conn === 'on' ? 'translate-y-0 opacity-100' : 'pointer-events-none translate-y-2 opacity-0'
            }`}
          >
            {[
              { icon: ArrowDown, val: w.speed.down.toFixed(1), unit: 'Мбит/с' },
              { icon: ArrowUp, val: w.speed.up.toFixed(1), unit: 'Мбит/с' },
              { icon: Timer, val: fmtUptime(w.uptime), unit: 'в сети' },
            ].map(({ icon: Icon, val, unit }, i) => (
              <div
                key={i}
                className="flex flex-col items-center gap-1 rounded-2xl border border-line bg-panel py-3"
              >
                <Icon size={13} className="text-acid/80" />
                <span className="text-[15px] font-bold tabular-nums text-[#eff1e9]">{val}</span>
                <span className="text-[10px] font-semibold text-[#77816c]">{unit}</span>
              </div>
            ))}
          </div>

          {/* текущий сервер */}
          <button
            onClick={() => w.setSheetOpen(true)}
            className="mx-6 mb-6 flex cursor-pointer items-center gap-3 rounded-3xl border border-line bg-panel px-4 py-3.5 text-left transition-all outline-none hover:border-[#4a5739] focus-visible:ring-2 focus-visible:ring-acid/60"
          >
            {w.current ? (
              <FlagDot cc={w.current.cc} size={36} active />
            ) : (
              <div className="grid h-9 w-9 place-items-center rounded-xl border border-[#3a482e] bg-[#293323] text-[11px] font-bold text-[#77816c]">
                ?
              </div>
            )}
            <div className="flex-1">
              <div className="text-[13.5px] font-bold text-[#eff1e9]">
                {w.current ? w.current.city : 'Точка не выбрана'}
              </div>
              <div className="text-[11.5px] text-[#77816c]">
                {w.mode === 'auto' ? 'выбрана автоматически' : `режим «${modeMeta[w.mode].label}»`}
              </div>
            </div>
            <ChevronUp size={17} className="text-[#77816c]" />
          </button>

          {/* bottom sheet */}
          <div
            className={`absolute inset-0 z-30 transition-opacity duration-300 ${
              w.sheetOpen ? 'opacity-100' : 'pointer-events-none opacity-0'
            }`}
          >
            <div className="absolute inset-0 bg-black/60 backdrop-blur-[2px]" onClick={() => w.setSheetOpen(false)} />
            <div
              className={`absolute right-0 bottom-0 left-0 flex h-[72%] flex-col gap-3 rounded-t-[2rem] border-t border-line bg-[#151812] p-5 transition-transform duration-300 ease-out ${
                w.sheetOpen ? 'translate-y-0' : 'translate-y-full'
              }`}
              role="dialog"
              aria-label="Выбор сервера"
            >
              <button
                onClick={() => w.setSheetOpen(false)}
                aria-label="Закрыть список серверов"
                className="mx-auto mb-1 block h-1.5 w-12 cursor-pointer rounded-full bg-[#414c36] outline-none hover:bg-[#5a6a46] focus-visible:ring-2 focus-visible:ring-acid/60"
              />
              <h3 className="px-1 text-[15px] font-bold text-[#eff1e9]">Точки</h3>
              <ServerPanel
                servers={w.servers}
                current={w.current}
                mode={w.mode}
                onMode={w.setMode}
                onSelect={w.selectServer}
                onAdd={() => w.setAddOpen(true)}
              />
            </div>
          </div>

          <AddConfigModal open={w.addOpen} onClose={() => w.setAddOpen(false)} onAdd={w.addConfig} />
        </>
      )}
    </div>
  )
}
