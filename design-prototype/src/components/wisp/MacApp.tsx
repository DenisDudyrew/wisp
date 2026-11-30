import { ArrowDown, ArrowUp, Timer } from 'lucide-react'
import type { WispState } from './useWisp'
import { AddConfigModal, ConnectButton, Onboarding, ServerPanel, StatusLine, Toast } from './bits'

function fmtUptime(s: number) {
  const m = Math.floor(s / 60)
  const sec = s % 60
  return `${String(m).padStart(2, '0')}:${String(sec).padStart(2, '0')}`
}

export default function MacApp({ w }: { w: WispState }) {
  return (
    <div
      className="relative flex h-full flex-col overflow-hidden"
      style={{
        background:
          'radial-gradient(90% 90% at 15% -10%, rgba(212,245,138,0.09), transparent 55%), radial-gradient(80% 80% at 100% 110%, rgba(169,201,106,0.06), transparent 50%), #111310',
      }}
    >
      <Toast msg={w.toast} />
      {w.screen === 'onboarding' ? (
        <Onboarding onDone={() => w.setScreen('main')} />
      ) : (
        <div className="flex min-h-0 flex-1">
          {/* левая панель: подключение */}
          <div className="flex w-[44%] flex-col items-center justify-center gap-6 border-r border-line p-8">
            <ConnectButton conn={w.conn} onClick={w.toggleConnect} size={188} />
            <StatusLine conn={w.conn} stepIdx={w.stepIdx} current={w.current} />
            <div
              className={`grid w-full grid-cols-3 gap-2 transition-all duration-300 ${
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
          </div>

          {/* правая панель: точки */}
          <div className="flex min-h-0 flex-1 flex-col gap-3 p-6">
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
      )}
      <AddConfigModal open={w.addOpen} onClose={() => w.setAddOpen(false)} onAdd={w.addConfig} />
    </div>
  )
}
