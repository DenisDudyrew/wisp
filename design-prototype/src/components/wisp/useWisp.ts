import { useCallback, useEffect, useRef, useState } from 'react'
import { initialServers, pickBest, probeSteps, type WispMode, type WispServer } from './data'

export type ConnState = 'off' | 'connecting' | 'on'
export type Screen = 'onboarding' | 'main'

export function useWisp() {
  const [screen, setScreen] = useState<Screen>('onboarding')
  const [conn, setConn] = useState<ConnState>('off')
  const [mode, setMode] = useState<WispMode>('auto')
  const [servers, setServers] = useState<WispServer[]>(initialServers)
  const [current, setCurrent] = useState<WispServer | null>(null)
  const [stepIdx, setStepIdx] = useState(0)
  const [sheetOpen, setSheetOpen] = useState(false)
  const [addOpen, setAddOpen] = useState(false)
  const [toast, setToast] = useState<string | null>(null)
  const [speed, setSpeed] = useState({ down: 0, up: 0 })
  const [uptime, setUptime] = useState(0)

  const timers = useRef<number[]>([])

  const clearTimers = () => {
    timers.current.forEach((t) => window.clearTimeout(t))
    timers.current = []
  }

  const showToast = useCallback((msg: string) => {
    setToast(msg)
    const t = window.setTimeout(() => setToast(null), 3400)
    timers.current.push(t)
  }, [])

  const connectTo = useCallback(
    (server?: WispServer) => {
      clearTimers()
      setConn('connecting')
      setStepIdx(0)
      probeSteps.forEach((_, i) => {
        const t = window.setTimeout(() => setStepIdx(i), i * 620)
        timers.current.push(t)
      })
      const done = window.setTimeout(() => {
        const target = server ?? pickBest(servers, mode)
        setCurrent(target)
        setConn('on')
        setUptime(0)
        setSpeed({ down: 72 + Math.random() * 40, up: 28 + Math.random() * 20 })
        showToast(`Подключено: ${target.city} · ${target.ping} мс`)
      }, probeSteps.length * 620 + 350)
      timers.current.push(done)
    },
    [servers, mode, showToast],
  )

  const toggleConnect = useCallback(() => {
    if (conn === 'on' || conn === 'connecting') {
      clearTimers()
      setConn('off')
      setCurrent(null)
      setSpeed({ down: 0, up: 0 })
    } else {
      connectTo()
    }
  }, [conn, connectTo])

  const selectServer = useCallback(
    (s: WispServer) => {
      setSheetOpen(false)
      if (conn === 'on') {
        showToast(`Переключаем: ${s.city}…`)
        connectTo(s)
      } else {
        setCurrent(s)
        connectTo(s)
      }
    },
    [conn, connectTo, showToast],
  )

  const simulateDrop = useCallback(() => {
    if (conn !== 'on' || !current) return
    const next = pickBest(servers, mode, current.id)
    showToast(`Сервер лёг. Уже переключили ✨ → ${next.city}`)
    setCurrent(next)
  }, [conn, current, servers, mode, showToast])

  const addConfig = useCallback(
    (link: string) => {
      const cities = ['Рига', 'Варшава', 'Прага', 'Таллин', 'Цюрих']
      const city = cities[Math.floor(Math.random() * cities.length)]
      const s: WispServer = {
        id: `custom-${Date.now()}`,
        city,
        cc: 'NEW',
        ping: 20 + Math.floor(Math.random() * 90),
        load: 10 + Math.floor(Math.random() * 60),
        hue: Math.floor(Math.random() * 360),
      }
      setServers((prev) => [s, ...prev])
      setAddOpen(false)
      showToast(`Конфиг импортирован: ${city} ✓ (${link.slice(0, 24)}…)`)
    },
    [showToast],
  )

  // тикер скорости и аптайма при подключении
  useEffect(() => {
    if (conn !== 'on') return
    const iv = window.setInterval(() => {
      setUptime((u) => u + 1)
      setSpeed((p) => ({
        down: Math.max(12, Math.min(160, p.down + (Math.random() - 0.5) * 14)),
        up: Math.max(6, Math.min(80, p.up + (Math.random() - 0.5) * 8)),
      }))
    }, 1000)
    return () => window.clearInterval(iv)
  }, [conn])

  useEffect(() => clearTimers, [])

  return {
    screen,
    setScreen,
    conn,
    mode,
    setMode,
    servers,
    current,
    stepIdx,
    sheetOpen,
    setSheetOpen,
    addOpen,
    setAddOpen,
    toast,
    speed,
    uptime,
    toggleConnect,
    selectServer,
    simulateDrop,
    addConfig,
  }
}

export type WispState = ReturnType<typeof useWisp>
