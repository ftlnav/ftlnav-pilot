import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import {
  Activity,
  ArrowDown,
  ArrowUp,
  ArrowUpDown,
  Check,
  ChevronRight,
  Clock,
  Compass,
  Copy,
  Cpu,
  FileCode2,
  FolderCog,
  Globe,
  Globe2,
  Languages,
  Layers,
  Link2,
  Network,
  Pause,
  Play,
  RefreshCw,
  Route,
  ScrollText,
  Settings,
  Shield,
  ShieldCheck,
  Trash2,
  Wifi,
  X,
  Zap,
} from 'lucide-react'
import {
  ControlToggleTile,
  HeroStatusCard,
  SegmentedControlBar,
  ServiceProbeCard,
  SparklineStatCard,
  SplitResourceCard,
  StrategyGroupMiniGrid,
  type ServiceProbeItem,
  type StrategyGroupMiniItem,
} from '@dashboard-collections/framework/cockpit'
import {
  AboutDiagnosticsModal,
  DesktopStatusBar,
  DesktopWindowFrame,
  ServiceProbeDrawer,
  observeSystemColor,
  type EditableServiceProbeTarget,
  type ServiceProbeDrawerRow,
} from '@dashboard-collections/framework/desktop-chrome'
import { GeoFlowMap, type GeoFlowArc, type GeoFlowNode } from '@dashboard-collections/framework/geo'
import { EmptyState, StatusBadge } from '@dashboard-collections/framework/overlays'
import type { ShellNavItem } from '@dashboard-collections/framework/shell'
import { DataTable, MetricCard, type DataTableColumn } from '@dashboard-collections/framework/table'
import {
  pilotApi,
  type ConnectionRecord,
  type LogEntry,
  type PilotOverview,
  type PilotSettings,
  type ProxyNodeInfo,
  type ServiceProbeEntry,
} from './api/bridge.ts'
import { pilotMessages, type PilotLocale } from './i18n/messages.ts'

type PilotTab = 'dashboard' | 'proxies' | 'profiles' | 'connections' | 'tools' | 'settings'
type ActivityTab = 'live' | 'recent' | 'dns' | 'map'
type SkinId = 'command-deck' | 'flight-hud' | 'classic' | 'minimal'

function mapSkinToLayout(skin: SkinId): 'sidebar' | 'topbar' | 'minimal' {
  if (skin === 'classic') return 'topbar'
  if (skin === 'minimal') return 'minimal'
  return 'sidebar'
}

function splitRate(bps: number): { num: string; unit: string } {
  if (bps < 1024) return { num: String(Math.round(bps)), unit: 'B/s' }
  if (bps < 1024 * 1024) return { num: (bps / 1024).toFixed(bps < 10240 ? 1 : 0), unit: 'KB/s' }
  if (bps < 1024 * 1024 * 1024) return { num: (bps / (1024 * 1024)).toFixed(1), unit: 'MB/s' }
  return { num: (bps / (1024 * 1024 * 1024)).toFixed(2), unit: 'GB/s' }
}

function formatCompactBytes(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`
  if (bytes < 1024 * 1024 * 1024) return `${(bytes / (1024 * 1024)).toFixed(1)} MB`
  return `${(bytes / (1024 * 1024 * 1024)).toFixed(2)} GB`
}

function formatMb(bytes: number): string {
  const mb = bytes / (1024 * 1024)
  return `${mb >= 100 ? mb.toFixed(0) : mb.toFixed(1)} MB`
}

function formatUptime(secs: number): string {
  const h = Math.floor(secs / 3600)
  const m = Math.floor((secs % 3600) / 60)
  const s = secs % 60
  return [h, m, s].map(v => String(v).padStart(2, '0')).join(':')
}

function formatDurationShort(secs: number): string {
  if (secs < 60) return `${secs} s`
  if (secs < 3600) return `${Math.floor(secs / 60)}m ${secs % 60}s`
  return `${Math.floor(secs / 3600)}h ${Math.floor((secs % 3600) / 60)}m`
}

function formatRelativeAge(ts: number, isZh: boolean): string {
  if (!ts) return '—'
  const diff = Math.max(0, Math.floor(Date.now() / 1000) - ts)
  if (diff < 60) return isZh ? '刚刚更新' : 'Updated just now'
  if (diff < 3600) {
    const mins = Math.floor(diff / 60)
    return isZh ? `更新于 ${mins} 分钟前` : `Updated ${mins}m ago`
  }
  const hrs = Math.floor(diff / 3600)
  return isZh ? `更新于 ${hrs} 小时前` : `Updated ${hrs}h ago`
}

function formatTime(ts: number): string {
  return new Date(ts * 1000).toTimeString().slice(0, 8)
}

function monogramOf(name: string): string {
  const stripped = name.replace(/^[^\p{L}\p{N}]+/u, '')
  return (stripped.slice(0, 1) || name.slice(0, 1) || '?').toUpperCase()
}

export function App() {
  const [overview, setOverview] = useState<PilotOverview | null>(null)
  const [proxies, setProxies] = useState<ProxyNodeInfo[]>([])
  const [logs, setLogs] = useState<LogEntry[]>([])
  const [activeTab, setActiveTab] = useState<PilotTab>('dashboard')
  const [activityTab, setActivityTab] = useState<ActivityTab>('live')
  const [sidebarCollapsed, setSidebarCollapsed] = useState(false)
  const [busy, setBusy] = useState(false)
  const [probingExit, setProbingExit] = useState(false)
  const [probingServices, setProbingServices] = useState(false)
  const [copiedLan, setCopiedLan] = useState(false)
  const [showTunElevatePrompt, setShowTunElevatePrompt] = useState(false)
  const [probeDrawerOpen, setProbeDrawerOpen] = useState(false)
  const [aboutOpen, setAboutOpen] = useState(false)
  const [winMaximized, setWinMaximized] = useState(false)
  const [winAlwaysOnTop, setWinAlwaysOnTop] = useState(false)
  const [sysDark, setSysDark] = useState(true)
  const [errorMsg, setErrorMsg] = useState('')
  const [infoMsg, setInfoMsg] = useState('')

  // Strategy group inline quick-switch popover on Dashboard + active group tab on Proxies page
  const [quickSwitchGroup, setQuickSwitchGroup] = useState<string | null>(null)
  const [selectedProxyGroup, setSelectedProxyGroup] = useState<string>('')
  const [sortByDelay, setSortByDelay] = useState(false)
  const [batchTesting, setBatchTesting] = useState(false)
  const [delayMap, setDelayMap] = useState<Record<string, number | 'testing' | 'err'>>({})

  // Requests page disposition filter & search
  const [dispFilter, setDispFilter] = useState<'ALL' | 'PROXY' | 'DIRECT' | 'REJECT'>('ALL')
  const [reqSearch, setReqSearch] = useState('')

  // Native Pairing v1 form state
  const [pairInput, setPairInput] = useState('')
  const [pairHubKey, setPairHubKey] = useState('')
  const [pairLabel, setPairLabel] = useState('')

  // Standard import tabs
  const [importMode, setImportMode] = useState<'url' | 'uri' | 'yaml'>('url')
  const [importName, setImportName] = useState('')
  const [importValue, setImportValue] = useState('')

  // Settings draft
  const [settingsDraft, setSettingsDraft] = useState<PilotSettings | null>(null)
  const prevRunningRef = useRef(false)

  const refreshAll = useCallback(async () => {
    try {
      const [ov, px, lg] = await Promise.all([
        pilotApi.overview(),
        pilotApi.listProxies().catch(() => [] as ProxyNodeInfo[]),
        pilotApi.logs().catch(() => [] as LogEntry[]),
      ])
      setOverview(ov)
      setProxies(px)
      setLogs(lg)
      setSettingsDraft(prev => prev ?? ov.settings)
      setDelayMap(prev => {
        const next = { ...prev }
        for (const p of px) {
          if (typeof p.delay_ms === 'number' && next[p.name] !== 'testing') {
            next[p.name] = p.delay_ms
          }
        }
        return next
      })
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : String(err))
    }
  }, [])

  useEffect(() => {
    void refreshAll()
    const timer = window.setInterval(() => {
      void refreshAll()
    }, 1000)
    return () => window.clearInterval(timer)
  }, [refreshAll])

  // Native desktop startup: show hidden frameless window on first painted frame (zero white flash!)
  useEffect(() => {
    let cancelled = false
    const raf = window.requestAnimationFrame(() => {
      if (!cancelled) {
        void pilotApi.windowShow()
        void pilotApi.windowIsMaximized().then(setWinMaximized)
      }
    })
    return () => {
      cancelled = true
      window.cancelAnimationFrame(raf)
    }
  }, [])

  // Native WebView2 desktop lockdown: disable browser context menu / F5 / zoom, wire Ctrl+1..6 & Ctrl+,
  useEffect(() => {
    const onContextMenu = (e: MouseEvent) => {
      const target = e.target as HTMLElement | null
      if (target?.closest('input, textarea, [contenteditable="true"], .pilot-selectable')) return
      e.preventDefault()
    }
    const onKeyDown = (e: KeyboardEvent) => {
      const key = e.key.toLowerCase()
      if (e.key === 'F5' || ((e.ctrlKey || e.metaKey) && (key === 'r' || key === '+' || key === '-' || key === '='))) {
        e.preventDefault()
        return
      }
      if ((e.ctrlKey || e.metaKey) && !e.altKey) {
        const tabByDigit: Record<string, PilotTab> = {
          '1': 'dashboard',
          '2': 'proxies',
          '3': 'profiles',
          '4': 'connections',
          '5': 'tools',
          '6': 'settings',
          ',': 'settings',
        }
        const nextTab = tabByDigit[e.key]
        if (nextTab) {
          e.preventDefault()
          setActiveTab(nextTab)
        }
      }
    }
    window.addEventListener('contextmenu', onContextMenu)
    window.addEventListener('keydown', onKeyDown)
    return () => {
      window.removeEventListener('contextmenu', onContextMenu)
      window.removeEventListener('keydown', onKeyDown)
    }
  }, [])

  // Auto-trigger real Exit IP + Service Probes once when engine transitions Stopped -> Running
  const isRunning = overview?.engine.state === 'running'
  useEffect(() => {
    if (isRunning && !prevRunningRef.current) {
      prevRunningRef.current = true
      void pilotApi.refreshExitIp().then(() => refreshAll()).catch(() => {})
      void pilotApi.refreshProbes().then(() => refreshAll()).catch(() => {})
    } else if (!isRunning) {
      prevRunningRef.current = false
    }
  }, [isRunning, refreshAll])

  const locale: PilotLocale = overview?.settings.language === 'en' ? 'en' : 'zh-CN'
  const t = pilotMessages[locale]
  const isZh = locale === 'zh-CN'
  const skin: SkinId = overview?.settings.skin ?? 'command-deck'
  const themeMode = overview?.settings.theme_mode ?? 'dark'
  const resolvedTheme = themeMode === 'system' ? (sysDark ? 'dark' : 'light') : themeMode

  useEffect(() => {
    if (themeMode !== 'system') return
    return observeSystemColor(setSysDark)
  }, [themeMode])

  // Sync active resolved theme and skin onto document root so framework Light/OLED/Flight-HUD CSS variables apply globally.
  useEffect(() => {
    document.documentElement.dataset.theme = resolvedTheme
    document.documentElement.dataset.skin = skin
  }, [resolvedTheme, skin])

  const runAction = async (fn: () => Promise<void>, successNote?: string) => {
    setBusy(true)
    setErrorMsg('')
    setInfoMsg('')
    try {
      await fn()
      if (successNote) setInfoMsg(successNote)
      await refreshAll()
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : String(err))
    } finally {
      setBusy(false)
    }
  }

  const toggleLanguage = () => {
    if (!overview) return
    const nextLang: PilotLocale = locale === 'zh-CN' ? 'en' : 'zh-CN'
    const next: PilotSettings = { ...overview.settings, language: nextLang }
    setSettingsDraft(next)
    void runAction(async () => {
      await pilotApi.updateSettings(next)
    })
  }

  const handleRefreshExitIp = async (mode?: 'proxy' | 'direct') => {
    setProbingExit(true)
    try {
      await pilotApi.refreshExitIp(mode)
      await refreshAll()
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : String(err))
    } finally {
      setProbingExit(false)
    }
  }

  const handleRefreshProbes = async () => {
    setProbingServices(true)
    try {
      await pilotApi.refreshProbes()
      await refreshAll()
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : String(err))
    } finally {
      setProbingServices(false)
    }
  }

  // Build framework GeoFlowMap nodes & arcs (showing BOTH PROXY and DIRECT!)
  const { geoNodes, geoArcs } = useMemo(() => {
    const gm = overview?.telemetry.geo_map
    if (!gm) return { geoNodes: [] as GeoFlowNode[], geoArcs: [] as GeoFlowArc[] }
    const nodes: GeoFlowNode[] = gm.nodes.map(n => ({
      id: n.id,
      label: n.label,
      lat: n.lat,
      lon: n.lon,
      timeZone: n.time_zone,
      kind: n.id === gm.client_origin.id ? 'client' : n.country_code === 'LOCAL' ? 'target' : 'outpost',
      status: n.id === gm.client_origin.id ? 'healthy' : 'info',
      meta: `${n.city} (${n.country_code})`,
    }))
    const arcs: GeoFlowArc[] = gm.arcs.map(a => ({
      id: a.id,
      fromId: a.from_id,
      toId: a.to_id,
      label: a.label,
      kind: a.disposition === 'PROXY' ? 'data' : 'target_hop',
      status: a.disposition === 'PROXY' ? 'healthy' : 'info',
      active: a.active_connections > 0,
      bytes: a.bytes,
    }))
    return { geoNodes: nodes, geoArcs: arcs }
  }, [overview?.telemetry.geo_map])

  const proxyByName = useMemo(() => {
    const m = new Map<string, ProxyNodeInfo>()
    for (const p of proxies) m.set(p.name, p)
    return m
  }, [proxies])

  const proxyGroups = useMemo(() => proxies.filter(p => p.all.length > 0), [proxies])

  useEffect(() => {
    if (proxyGroups.length > 0 && !proxyGroups.some(g => g.name === selectedProxyGroup)) {
      const preferred =
        proxyGroups.find(g => g.logical_slot === 'proxy') ??
        proxyGroups.find(g => g.name === 'GLOBAL') ??
        proxyGroups[0]
      setSelectedProxyGroup(preferred.name)
    }
  }, [proxyGroups, selectedProxyGroup])

  const activeProfile = useMemo(
    () => overview?.profiles.find(p => p.active) ?? overview?.profiles[0] ?? null,
    [overview?.profiles],
  )

  // Sparkline 60-point arrays (1s resolution)
  const uploadPoints = useMemo(() => {
    const pts = (overview?.telemetry.series ?? []).slice(-60).map(s => s.upload_bps)
    return pts.length >= 2 ? pts : [0, 0]
  }, [overview?.telemetry.series])

  const downloadPoints = useMemo(() => {
    const pts = (overview?.telemetry.series ?? []).slice(-60).map(s => s.download_bps)
    return pts.length >= 2 ? pts : [0, 0]
  }, [overview?.telemetry.series])

  const upSplit = splitRate(overview?.telemetry.upload_bps ?? 0)
  const downSplit = splitRate(overview?.telemetry.download_bps ?? 0)
  const peakUp = splitRate(overview?.telemetry.peak_upload_bps ?? 0)
  const peakDown = splitRate(overview?.telemetry.peak_download_bps ?? 0)

  // Full 13+ synced service probe catalog + live results merged cleanly
  const probeCatalog: ServiceProbeEntry[] = useMemo(() => {
    if (overview?.service_probes_catalog && overview.service_probes_catalog.length > 0) {
      return overview.service_probes_catalog
    }
    return [
      { id: 'google', name: 'Google', url: 'https://www.gstatic.com/generate_204', icon_key: 'google', pinned: true, enabled: true },
      { id: 'github', name: 'GitHub', url: 'https://github.com/favicon.ico', icon_key: 'github', pinned: true, enabled: true },
      { id: 'youtube', name: 'YouTube', url: 'https://www.youtube.com/generate_204', icon_key: 'youtube', pinned: true, enabled: true },
      { id: 'chatgpt', name: 'ChatGPT', url: 'https://chatgpt.com/cdn-cgi/trace', icon_key: 'chatgpt', pinned: false, enabled: true },
      { id: 'claude', name: 'Claude', url: 'https://claude.ai/', icon_key: 'claude', pinned: false, enabled: true },
      { id: 'gemini', name: 'Gemini', url: 'https://gemini.google.com/', icon_key: 'gemini', pinned: false, enabled: true },
      { id: 'netflix', name: 'Netflix', url: 'https://www.netflix.com/', icon_key: 'netflix', pinned: false, enabled: true },
      { id: 'disney', name: 'Disney+', url: 'https://www.disneyplus.com/', icon_key: 'disney', pinned: false, enabled: true },
      { id: 'prime-video', name: 'Prime Video', url: 'https://www.primevideo.com/', icon_key: 'prime', pinned: false, enabled: true },
      { id: 'spotify', name: 'Spotify', url: 'https://open.spotify.com/', icon_key: 'spotify', pinned: false, enabled: true },
      { id: 'tiktok', name: 'TikTok', url: 'https://www.tiktok.com/', icon_key: 'tiktok', pinned: false, enabled: true },
      { id: 'discord', name: 'Discord', url: 'https://discord.com/api/v10/gateway', icon_key: 'discord', pinned: false, enabled: true },
      { id: 'bilibili', name: 'Bilibili', url: 'https://api.bilibili.com/x/web-interface/nav', icon_key: 'bilibili', pinned: false, enabled: true },
    ]
  }, [overview?.service_probes_catalog])

  const probeResultById = useMemo(() => {
    const m = new Map<string, (typeof overview extends null ? never : NonNullable<typeof overview>['service_probes'][number])>()
    for (const r of overview?.service_probes ?? []) m.set(r.id, r)
    return m
  }, [overview?.service_probes])

  const serviceProbeDrawerRows: ServiceProbeDrawerRow[] = useMemo(
    () =>
      probeCatalog
        .filter(e => e.enabled)
        .map(entry => {
          const r = probeResultById.get(entry.id)
          const badge = entry.name.slice(0, 2).toUpperCase()
          if (!r) {
            return {
              id: entry.id,
              name: entry.name,
              url: entry.url,
              badgeText: badge,
              status: 'idle',
              detailText: '—',
              statusText: t.probeIdle,
              pinned: entry.pinned,
              enabled: entry.enabled,
            }
          }
          const detail = r.exit_ip
            ? `${r.exit_country ? `${r.exit_country} ` : ''}${r.exit_ip}`
            : r.error ?? '—'
          return {
            id: entry.id,
            name: entry.name,
            url: entry.url,
            badgeText: badge,
            latencyMs: r.latency_ms,
            status: !r.ok ? 'fail' : (r.latency_ms ?? 0) > 800 ? 'slow' : 'ok',
            detailText: detail,
            statusText: !r.ok ? t.probeFailed : undefined,
            pinned: entry.pinned,
            enabled: entry.enabled,
          }
        }),
    [probeCatalog, probeResultById, t.probeIdle, t.probeFailed],
  )

  const editableProbeTargets: EditableServiceProbeTarget[] = useMemo(
    () =>
      probeCatalog.map(e => ({
        id: e.id,
        name: e.name,
        url: e.url,
        iconKey: e.icon_key ?? undefined,
        pinned: e.pinned,
        enabled: e.enabled,
      })),
    [probeCatalog],
  )

  // Dashboard Service Health compact card shows pinned services (or first 3 enabled)
  const serviceProbeItems: ServiceProbeItem[] = useMemo(() => {
    const pinned = serviceProbeDrawerRows.filter(r => r.pinned)
    const slice = (pinned.length > 0 ? pinned : serviceProbeDrawerRows).slice(0, 3)
    return slice.map(r => ({
      id: r.id,
      label: r.name,
      badgeText: r.badgeText,
      latencyMs: r.latencyMs,
      status: r.status === 'idle' ? 'pending' : r.status,
      statusText: r.statusText,
    }))
  }, [serviceProbeDrawerRows])

  const probeSyncStatusText = useMemo(() => {
    const raw = overview?.service_probes_sync_status ?? ''
    const rev = overview?.service_probes_revision ?? 0
    if (raw.startsWith('synced_hub_rev_')) {
      return isZh
        ? `已与 FTL Hub 多端同步 · rev #${rev} (${probeCatalog.length} 项)`
        : `Synced with FTL Hub · rev #${rev} (${probeCatalog.length} targets)`
    }
    if (raw.startsWith('local_only_hub_err')) {
      return isZh
        ? `本机已保存 (Hub 同步待重试) · ${probeCatalog.length} 项`
        : `Saved locally (Hub sync pending) · ${probeCatalog.length} targets`
    }
    return isZh
      ? `本地配置 (${probeCatalog.length} 项) · 配对 Hub 后自动多端同步`
      : `Local catalog (${probeCatalog.length} targets) · Auto-syncs when paired with Hub`
  }, [overview?.service_probes_sync_status, overview?.service_probes_revision, probeCatalog.length, isZh])

  // Strategy group mini items for Row 4 Right
  const strategyMiniItems: StrategyGroupMiniItem[] = useMemo(
    () =>
      proxyGroups.map(g => {
        const selected = g.now ?? g.all[0] ?? '—'
        const selDelay = delayMap[selected]
        return {
          id: g.name,
          monogram: monogramOf(g.name),
          name: g.name,
          selected,
          slotTag: g.logical_slot ?? undefined,
          delayMs: typeof selDelay === 'number' ? selDelay : proxyByName.get(selected)?.delay_ms ?? null,
          active: quickSwitchGroup === g.name,
        }
      }),
    [proxyGroups, delayMap, proxyByName, quickSwitchGroup],
  )

  const liveConnections = useMemo(
    () => (overview?.telemetry.connections ?? []).filter(c => c.active),
    [overview?.telemetry.connections],
  )
  const recentRequests = useMemo(() => {
    const recent = overview?.telemetry.recent_requests ?? []
    if (recent.length > 0) return recent
    return overview?.telemetry.connections ?? []
  }, [overview?.telemetry.recent_requests, overview?.telemetry.connections])

  const filteredRequests = useMemo(() => {
    const list = overview?.telemetry.connections ?? []
    const q = reqSearch.trim().toLowerCase()
    return list.filter(c => {
      if (dispFilter !== 'ALL' && c.disposition !== dispFilter) return false
      if (!q) return true
      return (
        c.host.toLowerCase().includes(q) ||
        c.exit_node.toLowerCase().includes(q) ||
        c.process_name.toLowerCase().includes(q) ||
        c.rule.toLowerCase().includes(q)
      )
    })
  }, [overview?.telemetry.connections, dispFilter, reqSearch])

  const navItems: ShellNavItem[] = [
    { id: 'dashboard', label: t.navDashboard, icon: <Compass size={16} />, group: 'flight' },
    { id: 'proxies', label: t.navProxies, icon: <Globe size={16} />, group: 'network' },
    { id: 'profiles', label: t.navProfiles, icon: <FileCode2 size={16} />, group: 'network' },
    { id: 'connections', label: t.navConnections, icon: <Clock size={16} />, group: 'network' },
    { id: 'tools', label: t.navTools, icon: <FolderCog size={16} />, group: 'system' },
    { id: 'settings', label: t.navSettings, icon: <Settings size={16} />, group: 'system' },
  ]

  const connColumns: DataTableColumn<ConnectionRecord>[] = [
    {
      id: 'process',
      header: t.colSource,
      sortValue: row => row.process_name || row.network,
      render: row => (
        <span className="pilot-proc-cell">
          <span className="pilot-proc-mono">{monogramOf(row.process_name || row.network || 'P')}</span>
          <span>{row.process_name || 'loopback'}</span>
        </span>
      ),
    },
    {
      id: 'host',
      header: t.colTarget,
      sortValue: row => row.host,
      render: row => (
        <div>
          <strong>{row.host}</strong>
          {row.destination_port ? `:${row.destination_port}` : ''}
        </div>
      ),
    },
    {
      id: 'disposition',
      header: t.colExit,
      sortValue: row => row.disposition,
      render: row => (
        <span className="pilot-disp-text" data-disp={row.disposition}>
          {row.exit_node}
        </span>
      ),
    },
    {
      id: 'traffic',
      header: `${t.colDown} / ${t.colUp}`,
      sortValue: row => row.download_bytes + row.upload_bytes,
      render: row => (
        <span style={{ fontFamily: 'var(--dc-font-mono)' }}>
          ↓ {formatCompactBytes(row.download_bytes)} · ↑ {formatCompactBytes(row.upload_bytes)}
        </span>
      ),
    },
    {
      id: 'duration',
      header: t.colDuration,
      sortValue: row => row.duration_secs,
      render: row => formatDurationShort(row.duration_secs),
    },
  ]

  // Slim header actions: ONLY FTL Hub pairing pill + refresh + language (NO bloated duplicates!)
  const headerActions = (
    <div className="pilot-actions" data-testid="pilot-header-actions">
      {activeProfile && (
        <div className="pilot-header-pill" data-testid="pilot-hub-status-pill">
          <ShieldCheck size={13} />
          <span>{activeProfile.name}</span>
          <strong>
            {activeProfile.kind === 'paired_hub'
              ? `${t.profileKindPaired} rev #${activeProfile.revision}`
              : `rev #${activeProfile.revision}`}
          </strong>
          {activeProfile.group_naming_preset && <span>· {activeProfile.group_naming_preset}</span>}
        </div>
      )}
      <button
        type="button"
        className="pilot-btn small"
        onClick={() => void refreshAll()}
        title="Refresh"
        data-testid="pilot-refresh-btn"
      >
        <RefreshCw size={13} />
      </button>
      <button
        type="button"
        className="pilot-btn small"
        onClick={toggleLanguage}
        data-testid="lang-toggle-btn"
      >
        <Languages size={13} /> {locale === 'zh-CN' ? 'EN' : '中文'}
      </button>
    </div>
  )

  const brand = (
    <div className="pilot-brand" data-testid="pilot-brand">
      <Compass size={15} />
      <span>{t.appName}</span>
      <span className="pilot-brand-badge">v{overview?.version ?? '0.1.0-alpha.4'}</span>
    </div>
  )

  const statusBar = (
    <DesktopStatusBar
      left={
        <>
          <span className="dc-dt-status-item">
            <span className="dc-dt-status-dot" data-tone={isRunning ? 'ok' : overview?.engine.state === 'error' ? 'err' : 'idle'} />
            <span>{isRunning ? t.running : t.stopped}</span>
          </span>
          <span className="dc-dt-status-sep" />
          <span className="dc-dt-status-item">
            {overview?.engine.version ?? 'mihomo'} · :{overview?.settings.mixed_port ?? 17890}
          </span>
          {overview?.engine.job_object_active && (
            <>
              <span className="dc-dt-status-sep" />
              <span className="dc-dt-status-item" title="Win32 Job Object Kill-on-Close Active">
                JobGuard
              </span>
            </>
          )}
        </>
      }
      center={
        <>
          <span className="dc-dt-status-item">
            ↑ {upSplit.num} {upSplit.unit} · ↓ {downSplit.num} {downSplit.unit}
          </span>
          <span className="dc-dt-status-sep" />
          <span className="dc-dt-status-item">
            {overview?.telemetry.active_connections ?? 0} {t.tabLiveConns} (P:
            {overview?.telemetry.totals.proxy_connections ?? 0} D:
            {overview?.telemetry.totals.direct_connections ?? 0})
          </span>
        </>
      }
      right={
        <>
          <button
            type="button"
            className="dc-dt-status-btn"
            data-testid="statusbar-probes-btn"
            onClick={() => setProbeDrawerOpen(true)}
          >
            <ShieldCheck size={11} />
            <span>
              {t.serviceStatusTitle} ({probeCatalog.filter(p => p.enabled).length})
            </span>
          </button>
          <span className="dc-dt-status-sep" />
          <button
            type="button"
            className="dc-dt-status-btn"
            data-testid="statusbar-about-btn"
            onClick={() => setAboutOpen(true)}
          >
            <span>v{overview?.version ?? '0.1.0-alpha.4'}</span>
          </button>
        </>
      }
    />
  )

  const aboutFacts = useMemo<ReadonlyArray<readonly [string, string]>>(
    () => [
      ['Version', `v${overview?.version ?? '0.1.0-alpha.4'} (${overview?.license ?? 'GPL-3.0-only'})`],
      ['Proxy Core', `${overview?.engine.version ?? 'mihomo'} (PID ${overview?.engine.pid ?? '—'})`],
      ['Win32 Job Guard', overview?.engine.job_object_active ? 'Active (KILL_ON_JOB_CLOSE)' : 'Standby'],
      ['Storage Backend', `${overview?.storage_backend ?? '—'} · ${overview?.data_dir ?? ''}`],
      ['LAN / Mixed Port', `${overview?.lan_ip ?? '127.0.0.1'}:${overview?.settings.mixed_port ?? 17890}`],
      ['TUN / Wintun', `${overview?.tun_admin_available ? 'Admin OK' : 'Standard User'} · ${overview?.wintun_present ? 'wintun.dll ready' : 'missing'}`],
      ['Offline GeoIP', overview?.geoip_mmdb_loaded ? (overview.geoip_mmdb_path ?? 'Loaded') : 'Prefix Fallback'],
      ['Service Probes Sync', probeSyncStatusText],
    ],
    [overview, probeSyncStatusText],
  )

  const exitInfo = overview?.exit_ip
  const exitPrimaryValue = exitInfo?.ip
    ? exitInfo.ip
    : isRunning
      ? `127.0.0.1:${overview?.engine.mixed_port ?? 17890}`
      : t.stopped

  const heroTags = useMemo(() => {
    const out: { label: string; tone?: 'healthy' | 'info' | 'warning' | 'neutral' }[] = []
    if (exitInfo?.asn_type) out.push({ label: exitInfo.asn_type, tone: 'neutral' })
    if (exitInfo?.quality === 'ok') {
      out.push({ label: isZh ? '质量 优' : 'Healthy', tone: 'healthy' })
    } else if (exitInfo?.error) {
      out.push({ label: isZh ? '离线 / 未探测' : 'Unprobed', tone: 'warning' })
    }
    if (activeProfile?.kind === 'paired_hub') {
      out.push({ label: `FTL rev #${activeProfile.revision}`, tone: 'info' })
    } else if (overview?.engine.version) {
      out.push({ label: overview.engine.version, tone: 'info' })
    }
    return out
  }, [exitInfo, activeProfile, overview?.engine.version, isZh])

  const activeGroupObj = useMemo(
    () => proxyGroups.find(g => g.name === selectedProxyGroup) ?? proxyGroups[0] ?? null,
    [proxyGroups, selectedProxyGroup],
  )

  const sortedActiveGroupTargets = useMemo(() => {
    if (!activeGroupObj) return []
    const items = [...activeGroupObj.all]
    if (!sortByDelay) return items
    return items.sort((a, b) => {
      const da = delayMap[a]
      const db = delayMap[b]
      const va = typeof da === 'number' ? da : Number.MAX_SAFE_INTEGER
      const vb = typeof db === 'number' ? db : Number.MAX_SAFE_INTEGER
      return va - vb
    })
  }, [activeGroupObj, sortByDelay, delayMap])

  const quickSwitchGroupObj = useMemo(
    () => (quickSwitchGroup ? proxyGroups.find(g => g.name === quickSwitchGroup) ?? null : null),
    [proxyGroups, quickSwitchGroup],
  )

  const renderDenseTable = (rows: ConnectionRecord[]) => (
    <div className="pilot-dense-table-wrap">
      {rows.length === 0 ? (
        <div className="dc-ck-empty">
          {isZh ? '暂无活动流量记录（启动内核并发起请求后实时显示）' : 'No connections yet'}
        </div>
      ) : (
        <table className="pilot-dense-table" data-testid="pilot-cockpit-conn-table">
          <thead>
            <tr>
              <th>{t.colSource}</th>
              <th>{t.colTarget}</th>
              <th>{t.colProto}</th>
              <th>{t.colExit}</th>
              <th>{t.colDown}</th>
              <th>{t.colUp}</th>
              <th>{t.colDuration}</th>
            </tr>
          </thead>
          <tbody>
            {rows.slice(0, 40).map(row => (
              <tr key={row.id}>
                <td>
                  <span className="pilot-proc-cell" title={row.process_name || 'loopback'}>
                    <span className="pilot-proc-mono">
                      {monogramOf(row.process_name || row.network || 'P')}
                    </span>
                    <span style={{ overflow: 'hidden', textOverflow: 'ellipsis' }}>
                      {row.process_name || 'loopback'}
                    </span>
                  </span>
                </td>
                <td title={`${row.host}:${row.destination_port}`}>
                  {row.host}
                  {row.destination_port ? `:${row.destination_port}` : ''}
                </td>
                <td>{row.network || 'TCP'}</td>
                <td>
                  <span className="pilot-disp-text" data-disp={row.disposition} title={row.chains.join(' → ')}>
                    {row.exit_node}
                  </span>
                </td>
                <td>{formatCompactBytes(row.download_bytes)}</td>
                <td>{formatCompactBytes(row.upload_bytes)}</td>
                <td>{formatDurationShort(row.duration_secs)}</td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
    </div>
  )

  return (
    <DesktopWindowFrame
      layout={mapSkinToLayout(skin)}
      skinId={skin}
      themeMode={themeMode}
      brand={brand}
      title={t.appName}
      titlebarActions={headerActions}
      windowCaption={{
        maximized: winMaximized,
        alwaysOnTop: winAlwaysOnTop,
        onStartDrag: () => void pilotApi.windowStartDrag(),
        onMinimize: () => void pilotApi.windowMinimize(),
        onToggleMaximize: () => void pilotApi.windowToggleMaximize().then(setWinMaximized),
        onClose: () => void pilotApi.windowClose(),
        onToggleAlwaysOnTop: () =>
          void pilotApi.windowSetAlwaysOnTop(!winAlwaysOnTop).then(setWinAlwaysOnTop),
      }}
      navItems={navItems}
      activeNavId={activeTab}
      onSelectNav={id => setActiveTab(id as PilotTab)}
      navGroupLabels={{
        flight: t.groupFlight,
        network: t.groupNetwork,
        system: t.groupSystem,
      }}
      sidebarCollapsed={sidebarCollapsed}
      onSidebarCollapsedChange={setSidebarCollapsed}
      collapseSidebarLabel={t.collapseSidebar}
      expandSidebarLabel={t.expandSidebar}
      statusBar={statusBar}
    >
      <div className="pilot-page" data-testid={`pilot-view-${activeTab}`} data-skin={skin}>
        {errorMsg && (
          <div className="pilot-banner error" role="alert" data-testid="pilot-error-banner">
            {errorMsg}
          </div>
        )}
        {infoMsg && (
          <div className="pilot-banner info" role="status" data-testid="pilot-info-banner">
            {infoMsg}
          </div>
        )}
        {showTunElevatePrompt && (
          <div
            className="pilot-banner info"
            role="dialog"
            data-testid="tun-elevate-prompt"
            style={{ display: 'flex', flexWrap: 'wrap', alignItems: 'center', justifyContent: 'space-between', gap: 10 }}
          >
            <span>{t.tunElevatePrompt}</span>
            <div className="pilot-actions">
              <button
                type="button"
                className="pilot-btn small primary"
                disabled={busy}
                data-testid="tun-elevate-confirm-btn"
                onClick={() =>
                  void runAction(async () => {
                    await pilotApi.relaunchElevated()
                    setShowTunElevatePrompt(false)
                  })
                }
              >
                <Shield size={12} /> {t.tunElevateBtn}
              </button>
              <button
                type="button"
                className="pilot-btn small"
                onClick={() => setShowTunElevatePrompt(false)}
              >
                {t.close}
              </button>
            </div>
          </div>
        )}

        {/* ==================== 009-D SINGLE-SCREEN 4-ROW 11-CARD BENTO COCKPIT ==================== */}
        {activeTab === 'dashboard' && (
          <div className="pilot-bento" data-testid="pilot-bento-cockpit">
            {/* ROW 1: Hero Status (6 cols) + Upload Sparkline (3 cols) + Download Sparkline (3 cols) */}
            <div className="pilot-bento-row-1">
              <HeroStatusCard
                testId="cockpit-hero-card"
                title={t.statusLabel}
                icon={<Activity size={13} />}
                statusLabel={
                  isRunning
                    ? t.running
                    : overview?.engine.state === 'error'
                      ? t.error
                      : t.stopped
                }
                statusTone={
                  isRunning
                    ? 'healthy'
                    : overview?.engine.state === 'error'
                      ? 'critical'
                      : 'unknown'
                }
                badgeText={exitInfo?.country_code ?? (isRunning ? 'OK' : '--')}
                primaryValue={exitPrimaryValue}
                tags={heroTags}
                headerActions={
                  <div className="pilot-exit-toggle" data-testid="exit-mode-toggle">
                    <button
                      type="button"
                      data-active={(overview?.settings.exit_ip_mode ?? 'proxy') === 'proxy'}
                      onClick={() => void handleRefreshExitIp('proxy')}
                    >
                      {t.exitProxy}
                    </button>
                    <button
                      type="button"
                      data-active={overview?.settings.exit_ip_mode === 'direct'}
                      onClick={() => void handleRefreshExitIp('direct')}
                    >
                      {t.exitDirect}
                    </button>
                    <button
                      type="button"
                      aria-label="Probe exit IP"
                      onClick={() => void handleRefreshExitIp()}
                      disabled={probingExit}
                    >
                      <RefreshCw size={11} className={probingExit ? 'dc-ck-spin' : ''} />
                    </button>
                  </div>
                }
                metaItems={[
                  {
                    label: t.uptimeLabel,
                    value: formatUptime(overview?.engine.uptime_secs ?? 0),
                  },
                  {
                    label: t.orgLabel,
                    value:
                      exitInfo?.org ??
                      (activeProfile
                        ? `${activeProfile.name}${activeProfile.paired_hub ? ' · FTL Hub' : ''}`
                        : '—'),
                  },
                ]}
                primaryAction={
                  <button
                    type="button"
                    className="pilot-power-btn"
                    data-running={isRunning}
                    data-testid="engine-toggle-btn"
                    disabled={busy}
                    title={isRunning ? t.stopped : t.running}
                    aria-label={isRunning ? 'Stop proxy engine' : 'Start proxy engine'}
                    onClick={() =>
                      void runAction(async () => {
                        if (isRunning) await pilotApi.stopEngine()
                        else await pilotApi.startEngine()
                      })
                    }
                  >
                    {isRunning ? <Pause size={24} /> : <Play size={24} style={{ marginLeft: 2 }} />}
                  </button>
                }
              />

              <SparklineStatCard
                testId="cockpit-upload-spark"
                label={t.upload}
                icon={<ArrowUp size={13} />}
                peakLabel={`${t.peak} ${peakUp.num} ${peakUp.unit}`}
                value={upSplit.num}
                unit={upSplit.unit}
                subtext={`${t.cumulative} ${formatCompactBytes(overview?.telemetry.upload_total_bytes ?? 0)}`}
                points={uploadPoints}
                color="#3b82f6"
              />

              <SparklineStatCard
                testId="cockpit-download-spark"
                label={t.download}
                icon={<ArrowDown size={13} />}
                peakLabel={`${t.peak} ${peakDown.num} ${peakDown.unit}`}
                value={downSplit.num}
                unit={downSplit.unit}
                subtext={`${t.cumulative} ${formatCompactBytes(overview?.telemetry.download_total_bytes ?? 0)}`}
                points={downloadPoints}
                color="#38bdf8"
              />
            </div>

            {/* ROW 2: Outbound Mode Segmented (6 cols) + System Proxy Toggle (3 cols) + TUN Toggle (3 cols) */}
            <div className="pilot-bento-row-2">
              <SegmentedControlBar
                testId="routing-mode-switch"
                label={t.outboundMode}
                icon={<Route size={14} />}
                value={overview?.settings.routing_mode ?? 'rule'}
                disabled={busy}
                options={[
                  { id: 'rule', label: t.modeRule },
                  { id: 'global', label: t.modeGlobal },
                  { id: 'direct', label: t.modeDirect },
                ]}
                onChange={mode =>
                  void runAction(async () => {
                    await pilotApi.setRoutingMode(mode as 'rule' | 'global' | 'direct')
                  })
                }
              />

              <ControlToggleTile
                testId="toggle-system-proxy"
                label={t.sysProxyTitle}
                subtext={
                  overview?.system_proxy.guarded_disabled
                    ? t.sysProxyGuarded
                    : `${t.sysProxyPort} ${overview?.settings.mixed_port ?? 17890}`
                }
                icon={<Network size={15} />}
                checked={Boolean(overview?.system_proxy.enabled_by_pilot)}
                disabled={busy || Boolean(overview?.system_proxy.guarded_disabled)}
                onChange={next =>
                  void runAction(async () => {
                    await pilotApi.setSystemProxy(next)
                  })
                }
              />

              <ControlToggleTile
                testId="toggle-tun"
                label={t.tunTitle}
                subtext={
                  overview?.settings.tun_enabled
                    ? t.tunRunning
                    : overview?.tun_admin_available
                      ? overview.wintun_present
                        ? t.tunOff
                        : 'wintun.dll missing'
                      : t.tunAdminNeeded
                }
                icon={<Shield size={15} />}
                checked={Boolean(overview?.settings.tun_enabled)}
                disabled={busy}
                onChange={next => {
                  if (next && !overview?.tun_admin_available) {
                    setShowTunElevatePrompt(true)
                    return
                  }
                  void runAction(async () => {
                    await pilotApi.setTun(next)
                  })
                }}
              />
            </div>

            {/* ROW 3: 4 Equal-Width Telemetry & Control Cards */}
            <div className="pilot-bento-row-3">
              {/* 3A: LAN IP + nested Allow-LAN switch */}
              <section className="dc-ck-card" data-testid="cockpit-lan-card">
                <div className="dc-ck-card-head">
                  <span className="dc-ck-card-title">
                    <Wifi size={13} />
                    <span>{t.lanIpTitle}</span>
                  </span>
                  <button
                    type="button"
                    className="dc-ck-icon-btn"
                    title="Copy LAN IP"
                    onClick={() => {
                      const ip = overview?.lan_ip ?? '127.0.0.1'
                      void navigator.clipboard?.writeText(ip).catch(() => {})
                      setCopiedLan(true)
                      window.setTimeout(() => setCopiedLan(false), 1500)
                    }}
                  >
                    {copiedLan ? <Check size={13} /> : <Copy size={13} />}
                  </button>
                </div>
                <div className="pilot-lan-ip">{overview?.lan_ip ?? '127.0.0.1'}</div>
                <ControlToggleTile
                  nested
                  testId="toggle-allow-lan"
                  label={t.lanProxyTitle}
                  subtext={`${t.sysProxyPort} ${overview?.settings.mixed_port ?? 17890}`}
                  icon={<Wifi size={14} />}
                  checked={Boolean(overview?.settings.allow_lan)}
                  disabled={busy}
                  onChange={next =>
                    void runAction(async () => {
                      await pilotApi.setAllowLan(next)
                    })
                  }
                />
              </section>

              {/* 3B: Active Profile + FTL Hub revision + Groups/Proxies/Rules 3-counters */}
              <section className="dc-ck-card" data-testid="cockpit-profile-card">
                <div className="dc-ck-card-head">
                  <span className="dc-ck-card-title">
                    <FileCode2 size={13} />
                    <span>{t.profileCardTitle}</span>
                  </span>
                  <div style={{ display: 'inline-flex', gap: 4 }}>
                    {activeProfile &&
                      (activeProfile.kind === 'paired_hub' ||
                        activeProfile.kind === 'clash_subscription_url') && (
                        <button
                          type="button"
                          className="dc-ck-icon-btn"
                          title={t.syncNow}
                          disabled={busy}
                          onClick={() =>
                            void runAction(async () => {
                              await pilotApi.syncProfile(activeProfile.id)
                            }, t.syncNow)
                          }
                        >
                          <RefreshCw size={12} />
                        </button>
                      )}
                    <button
                      type="button"
                      className="dc-ck-icon-btn"
                      aria-label={t.navProfiles}
                      onClick={() => setActiveTab('profiles')}
                    >
                      <ChevronRight size={14} />
                    </button>
                  </div>
                </div>
                <div className="pilot-profile-main">
                  <span className="pilot-profile-name" title={activeProfile?.name ?? t.noProfiles}>
                    {activeProfile?.name ?? '—'}
                  </span>
                </div>
                <div className="pilot-profile-sub">
                  <span>{formatRelativeAge(activeProfile?.updated_at ?? 0, isZh)}</span>
                  <span>
                    {activeProfile?.kind === 'paired_hub'
                      ? `${t.profileKindPaired} #${activeProfile.revision}`
                      : activeProfile?.kind === 'clash_subscription_url'
                        ? t.profileKindRemote
                        : activeProfile?.kind === 'direct_uri'
                          ? t.profileKindUri
                          : t.profileKindLocal}
                  </span>
                </div>
                <div className="pilot-profile-stats">
                  <div className="pilot-profile-stat">
                    <strong>{activeProfile?.group_count ?? proxyGroups.length}</strong>
                    <span>{t.profileGroups}</span>
                  </div>
                  <div className="pilot-profile-stat">
                    <strong>{activeProfile?.proxy_count ?? 0}</strong>
                    <span>{t.profileProxies}</span>
                  </div>
                  <div className="pilot-profile-stat">
                    <strong>{activeProfile?.rule_count ?? 0}</strong>
                    <span>{t.profileRules}</span>
                  </div>
                </div>
              </section>

              {/* 3C: Service Health Probes (Pinned top 3 + slide-over 13+ editable synced drawer) */}
              <ServiceProbeCard
                testId="cockpit-service-probes"
                title={t.serviceStatusTitle}
                icon={<ShieldCheck size={13} />}
                items={serviceProbeItems}
                refreshing={probingServices}
                onRefresh={() => void handleRefreshProbes()}
                onOpenDrawer={() => setProbeDrawerOpen(true)}
              />

              {/* 3D: Dual Memory Split (App RSS + Mihomo Core RSS) + FTL P/D/R footer */}
              <SplitResourceCard
                testId="cockpit-memory-card"
                title={t.memoryTitle}
                icon={<Cpu size={13} />}
                totalLabel={formatMb(overview?.memory.total_bytes ?? 0)}
                onHeaderAction={() => setActiveTab('tools')}
                segments={[
                  {
                    id: 'app',
                    label: t.memoryApp,
                    valueText: formatMb(overview?.memory.app_bytes ?? 0),
                    value: overview?.memory.app_bytes ?? 1,
                    color: '#3b82f6',
                  },
                  {
                    id: 'core',
                    label: t.memoryCore,
                    valueText: formatMb(overview?.memory.core_bytes ?? 0),
                    value: overview?.memory.core_bytes ?? 0,
                    color: '#1e40af',
                  },
                ]}
                footer={
                  <span>
                    P:{overview?.telemetry.totals.proxy_connections ?? 0} · D:
                    {overview?.telemetry.totals.direct_connections ?? 0} · R:
                    {overview?.telemetry.totals.reject_connections ?? 0}
                  </span>
                }
              />
            </div>

            {/* ROW 4: 4-Tab Live Activity & Inline 2D/3D GeoMap (8 cols) + Strategy Groups Mini-Grid (4 cols) */}
            <div className="pilot-bento-row-4">
              <section className="dc-ck-card pilot-activity-card" data-tab={activityTab} data-testid="cockpit-activity-panel">
                <div className="pilot-activity-bar">
                  <div className="pilot-activity-tabs" role="tablist">
                    <button
                      type="button"
                      role="tab"
                      className="pilot-tab-pill"
                      data-active={activityTab === 'live'}
                      data-testid="activity-tab-live"
                      onClick={() => setActivityTab('live')}
                    >
                      <span className="pilot-tab-count">{overview?.telemetry.active_connections ?? 0}</span>
                      <span>{t.tabLiveConns}</span>
                    </button>
                    <button
                      type="button"
                      role="tab"
                      className="pilot-tab-pill"
                      data-active={activityTab === 'recent'}
                      data-testid="activity-tab-recent"
                      onClick={() => setActivityTab('recent')}
                    >
                      <span className="pilot-tab-count">{overview?.telemetry.total_requests ?? 0}</span>
                      <span>{t.tabRecentReqs}</span>
                    </button>
                    <button
                      type="button"
                      role="tab"
                      className="pilot-tab-pill"
                      data-active={activityTab === 'dns'}
                      data-testid="activity-tab-dns"
                      onClick={() => setActivityTab('dns')}
                    >
                      <span className="pilot-tab-count">{overview?.telemetry.dns_queries_total ?? 0}</span>
                      <span>{t.tabDnsQueries}</span>
                    </button>
                    <button
                      type="button"
                      role="tab"
                      className="pilot-tab-pill"
                      data-active={activityTab === 'map'}
                      data-testid="activity-tab-map"
                      onClick={() => setActivityTab('map')}
                    >
                      <Globe2 size={12} />
                      <span>{t.tabGeoMap}</span>
                    </button>
                  </div>

                  <div className="pilot-proto-chips">
                    <span className="pilot-proto-chip">
                      TCP {overview?.telemetry.tcp_connections ?? 0}
                    </span>
                    <span className="pilot-proto-chip">
                      UDP {overview?.telemetry.udp_connections ?? 0}
                    </span>
                  </div>
                </div>

                {activityTab === 'live' && renderDenseTable(liveConnections)}
                {activityTab === 'recent' && renderDenseTable(recentRequests)}
                {activityTab === 'dns' && (
                  <div className="pilot-dense-table-wrap" style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
                    <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 8 }}>
                      <span style={{ fontSize: '0.73rem', color: 'var(--dc-muted)' }}>
                        {overview?.settings.dns_capture
                          ? isZh
                            ? '实时订阅 Mihomo DNS 日志流中（低开销）'
                            : 'Live Mihomo DNS log stream active'
                          : isZh
                            ? '默认关闭以保持零空闲 CPU 开销'
                            : 'Disabled by default for zero idle overhead'}
                      </span>
                      <button
                        type="button"
                        className={`pilot-btn small ${overview?.settings.dns_capture ? '' : 'primary'}`}
                        disabled={busy}
                        data-testid="dns-capture-toggle-btn"
                        onClick={() =>
                          void runAction(async () => {
                            await pilotApi.setDnsCapture(!overview?.settings.dns_capture)
                          })
                        }
                      >
                        {overview?.settings.dns_capture ? t.dnsCaptureOn : t.dnsCaptureOff}
                      </button>
                    </div>
                    {(overview?.telemetry.dns_queries.length ?? 0) === 0 ? (
                      <div className="dc-ck-empty">
                        {overview?.settings.dns_capture
                          ? isZh
                            ? '已开启 DNS 捕获，等待新的域名解析事件…'
                            : 'DNS capture active — waiting for lookups…'
                          : isZh
                            ? '点击右上角「开启实时 DNS 捕获」开始记录域名解析'
                            : 'Click "Start Live DNS Capture" above to trace lookups'}
                      </div>
                    ) : (
                      <table className="pilot-dense-table">
                        <thead>
                          <tr>
                            <th>Time</th>
                            <th>Domain</th>
                            <th>Type</th>
                            <th>Answer</th>
                            <th>Source</th>
                          </tr>
                        </thead>
                        <tbody>
                          {(overview?.telemetry.dns_queries ?? []).slice(0, 40).map(q => (
                            <tr key={q.id}>
                              <td>{formatTime(q.ts)}</td>
                              <td>{q.domain}</td>
                              <td>{q.qtype}</td>
                              <td>{q.answer}</td>
                              <td>{q.source}</td>
                            </tr>
                          ))}
                        </tbody>
                      </table>
                    )}
                  </div>
                )}
                {activityTab === 'map' && (
                  <div className="pilot-inline-map-wrap" data-testid="cockpit-inline-geomap">
                    <GeoFlowMap
                      title=""
                      nodes={geoNodes}
                      arcs={geoArcs}
                      motion="standard"
                      height={198}
                      pacificLabel={isZh ? '2D 太平洋' : '2D Pacific'}
                      globalLabel={isZh ? '2D 全球' : '2D Global'}
                      globeLabel={isZh ? '3D 地球' : '3D Globe'}
                      solarLabels={
                        isZh
                          ? { toggle: '实时光照', day: '白昼', twilight: '晨昏', night: '夜间', localTime: '当地时间' }
                          : { toggle: 'Solar', day: 'DAY', twilight: 'TWILIGHT', night: 'NIGHT', localTime: 'LOCAL' }
                      }
                      listToggleLabel={isZh ? '列表' : 'Table'}
                      mapToggleLabel={isZh ? '地图' : 'Map'}
                    />
                  </div>
                )}
              </section>

              {/* Row 4B: Strategy Group Mini-Grid + Inline Fast-Switch Popover */}
              <div className="pilot-groups-wrapper">
                <StrategyGroupMiniGrid
                  testId="cockpit-strategy-groups"
                  title={t.strategyGroupsTitle}
                  count={proxyGroups.length}
                  icon={<Layers size={13} />}
                  items={strategyMiniItems}
                  emptyText={t.noProfiles}
                  onHeaderAction={() => setActiveTab('proxies')}
                  onSelectItem={groupName =>
                    setQuickSwitchGroup(prev => (prev === groupName ? null : groupName))
                  }
                />

                {quickSwitchGroupObj && (
                  <div className="pilot-quick-popover" data-testid="cockpit-group-popover">
                    <div className="dc-ck-card-head">
                      <span className="dc-ck-card-title">
                        <Layers size={13} />
                        <span>{quickSwitchGroupObj.name}</span>
                        {quickSwitchGroupObj.logical_slot && (
                          <span className="dc-ck-slot-tag">{quickSwitchGroupObj.logical_slot}</span>
                        )}
                      </span>
                      <button
                        type="button"
                        className="dc-ck-icon-btn"
                        aria-label={t.close}
                        onClick={() => setQuickSwitchGroup(null)}
                      >
                        <X size={14} />
                      </button>
                    </div>
                    <div className="pilot-quick-list">
                      {quickSwitchGroupObj.all.map(target => {
                        const sel = quickSwitchGroupObj.now === target
                        const d = delayMap[target]
                        return (
                          <button
                            key={target}
                            type="button"
                            className="pilot-quick-opt"
                            data-selected={sel}
                            onClick={() =>
                              void runAction(
                                async () => {
                                  await pilotApi.selectProxy(quickSwitchGroupObj.name, target)
                                  setQuickSwitchGroup(null)
                                },
                                `${quickSwitchGroupObj.name} → ${target}`,
                              )
                            }
                          >
                            <span title={target}>{target}</span>
                            {typeof d === 'number' ? (
                              <span className={d < 200 ? 'pilot-delay-ok' : 'pilot-delay-slow'}>
                                {d}ms
                              </span>
                            ) : sel ? (
                              <Check size={12} />
                            ) : null}
                          </button>
                        )
                      })}
                    </div>
                  </div>
                )}
              </div>
            </div>
          </div>
        )}

        {/* ==================== D06 HIGH-DENSITY PROXIES PAGE (FlClash Parity) ==================== */}
        {activeTab === 'proxies' && (
          <div className="pilot-page" data-testid="pilot-proxies-dense">
            <div className="pilot-panel">
              <div className="pilot-panel-header">
                <div className="pilot-group-pillbar" role="tablist" data-testid="proxy-group-pills">
                  {proxyGroups.map(g => (
                    <button
                      key={g.name}
                      type="button"
                      role="tab"
                      className="pilot-group-tab"
                      data-active={activeGroupObj?.name === g.name}
                      onClick={() => setSelectedProxyGroup(g.name)}
                    >
                      <span>{g.name}</span>
                      {g.logical_slot && (
                        <span style={{ fontSize: '0.68rem', opacity: 0.8 }}>{g.logical_slot}</span>
                      )}
                    </button>
                  ))}
                </div>

                <div className="pilot-actions">
                  {activeProfile?.group_naming_preset && (
                    <StatusBadge status="info" label={activeProfile.group_naming_preset} />
                  )}
                  <button
                    type="button"
                    className="pilot-btn small"
                    onClick={() => setSortByDelay(prev => !prev)}
                    data-testid="proxies-sort-btn"
                  >
                    <ArrowUpDown size={12} />
                    {sortByDelay ? t.sortByDelay : t.sortByDefault}
                  </button>
                  <button
                    type="button"
                    className="pilot-btn small primary"
                    disabled={!isRunning || !activeGroupObj || batchTesting}
                    data-testid="proxies-batch-delay-btn"
                    onClick={() => {
                      if (!activeGroupObj) return
                      setBatchTesting(true)
                      const nextTesting: Record<string, 'testing'> = {}
                      for (const name of activeGroupObj.all) {
                        if (name !== 'DIRECT' && name !== 'REJECT') nextTesting[name] = 'testing'
                      }
                      setDelayMap(prev => ({ ...prev, ...nextTesting }))
                      void pilotApi
                        .batchTestDelays(activeGroupObj.name)
                        .then(res => {
                          setDelayMap(prev => {
                            const merged = { ...prev }
                            for (const [k, v] of Object.entries(res)) {
                              merged[k] = typeof v === 'number' ? v : 'err'
                            }
                            return merged
                          })
                        })
                        .finally(() => setBatchTesting(false))
                    }}
                  >
                    <Zap size={12} /> {t.batchTestDelay}
                  </button>
                </div>
              </div>

              {!activeGroupObj ? (
                <EmptyState title={t.noProfiles} />
              ) : (
                <div className="pilot-proxy-dense-grid" data-testid="proxy-dense-grid">
                  {sortedActiveGroupTargets.map(target => {
                    const selected = activeGroupObj.now === target
                    const nodeMeta = proxyByName.get(target)
                    const protoLabel = nodeMeta
                      ? nodeMeta.all.length > 0 && nodeMeta.now
                        ? `${nodeMeta.proxy_type}(${nodeMeta.now})`
                        : nodeMeta.proxy_type
                      : target === 'DIRECT'
                        ? 'Direct'
                        : target === 'REJECT'
                          ? 'Reject'
                          : 'Proxy'
                    const d = delayMap[target]
                    return (
                      <button
                        key={target}
                        type="button"
                        className="pilot-proxy-node-card"
                        data-selected={selected}
                        onClick={() =>
                          void runAction(
                            async () => {
                              await pilotApi.selectProxy(activeGroupObj.name, target)
                            },
                            `${activeGroupObj.name} → ${target}`,
                          )
                        }
                      >
                        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'flex-start', gap: 8 }}>
                          <strong style={{ fontSize: '0.88rem', lineHeight: 1.25, wordBreak: 'break-word' }}>
                            {target}
                          </strong>
                          {selected && (
                            <span className="pilot-node-check" aria-label="Selected">
                              <Check size={12} />
                            </span>
                          )}
                        </div>
                        <div style={{ fontSize: '0.76rem', color: 'var(--dc-muted)', overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                          {protoLabel}
                        </div>
                        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', fontSize: '0.76rem' }}>
                          <span
                            className={
                              d === 'err'
                                ? 'pilot-delay-err'
                                : typeof d === 'number'
                                  ? d < 200
                                    ? 'pilot-delay-ok'
                                    : 'pilot-delay-slow'
                                  : ''
                            }
                          >
                            {d === 'testing'
                              ? '…'
                              : d === 'err'
                                ? isZh
                                  ? '失败'
                                  : 'Fail'
                                : typeof d === 'number'
                                  ? `${d} ms`
                                  : '—'}
                          </span>
                          {isRunning && target !== 'DIRECT' && target !== 'REJECT' && (
                            <span
                              role="button"
                              tabIndex={0}
                              onClick={e => {
                                e.stopPropagation()
                                setDelayMap(prev => ({ ...prev, [target]: 'testing' }))
                                void pilotApi
                                  .testDelay(target)
                                  .then(ms => setDelayMap(prev => ({ ...prev, [target]: ms })))
                                  .catch(() => setDelayMap(prev => ({ ...prev, [target]: 'err' })))
                              }}
                              style={{ opacity: 0.78, cursor: 'pointer', display: 'inline-flex', alignItems: 'center', gap: 2 }}
                            >
                              <Zap size={11} /> {t.testDelay}
                            </span>
                          )}
                        </div>
                      </button>
                    )
                  })}
                </div>
              )}
            </div>
          </div>
        )}

        {/* ==================== REQUESTS & FULL GEOMAP PAGE ==================== */}
        {activeTab === 'connections' && (
          <>
            <GeoFlowMap
              title={t.geoMapTitle}
              subtitle={t.geoMapSubtitle}
              notice={t.geoMapNotice}
              nodes={geoNodes}
              arcs={geoArcs}
              motion="standard"
              height={320}
              pacificLabel={isZh ? '2D 太平洋' : '2D Pacific'}
              globalLabel={isZh ? '2D 全球' : '2D Global'}
              globeLabel={isZh ? '3D 地球' : '3D Globe'}
              solarLabels={
                isZh
                  ? { toggle: '实时光照', day: '白昼', twilight: '晨昏', night: '夜间', localTime: '当地时间' }
                  : { toggle: 'Solar', day: 'DAY', twilight: 'TWILIGHT', night: 'NIGHT', localTime: 'LOCAL' }
              }
              listToggleLabel={isZh ? '列表视图' : 'Table view'}
              mapToggleLabel={isZh ? '地图视图' : 'Map view'}
              legend={[
                { label: isZh ? 'PROXY 代理流向' : 'PROXY Flow', kind: 'solid', status: 'healthy' },
                { label: isZh ? 'DIRECT 客户端直连' : 'DIRECT Local', kind: 'target', status: 'info' },
              ]}
            />
            <section className="pilot-panel">
              <div className="pilot-panel-header">
                <h3 className="pilot-panel-title">
                  <Clock size={15} /> {t.connectionsTitle} ({filteredRequests.length})
                </h3>
                <div className="pilot-actions">
                  <input
                    type="search"
                    value={reqSearch}
                    onChange={e => setReqSearch(e.target.value)}
                    placeholder={isZh ? '筛选域名 / 进程 / 节点…' : 'Filter host / process / exit…'}
                    style={{
                      padding: '5px 9px',
                      borderRadius: 8,
                      border: '1px solid var(--dc-border)',
                      background: 'var(--dc-canvas)',
                      color: 'var(--dc-ink)',
                      fontSize: '0.78rem',
                    }}
                  />
                  <div className="pilot-segmented">
                    {(['ALL', 'PROXY', 'DIRECT', 'REJECT'] as const).map(f => (
                      <button
                        key={f}
                        type="button"
                        data-active={dispFilter === f}
                        onClick={() => setDispFilter(f)}
                      >
                        {f}
                      </button>
                    ))}
                  </div>
                  <button
                    type="button"
                    className="pilot-btn small danger"
                    disabled={!isRunning}
                    onClick={() => void runAction(async () => { await pilotApi.closeAllConnections() })}
                  >
                    {t.closeAll}
                  </button>
                </div>
              </div>
              <DataTable<ConnectionRecord>
                columns={connColumns}
                rows={filteredRequests}
                getRowId={row => row.id}
                density="compact"
                pageSize={15}
                emptyTitle={isZh ? '暂无客户端连接记录' : 'No client connections recorded yet'}
              />
            </section>
          </>
        )}

        {/* ==================== PROFILES & NATIVE PAIRING PAGE ==================== */}
        {activeTab === 'profiles' && (
          <div className="pilot-page">
            <div className="pilot-two-col">
              <section className="pilot-panel" data-testid="native-pairing-wizard">
                <h3 className="pilot-panel-title">
                  <Shield size={15} /> {t.pairSectionTitle}
                </h3>
                <p style={{ margin: 0, fontSize: '0.8rem', opacity: 0.78 }}>{t.pairSectionHint}</p>
                <div className="pilot-form">
                  <label className="pilot-field">
                    <span>{t.pairInputLabel}</span>
                    <textarea
                      value={pairInput}
                      onChange={e => setPairInput(e.target.value)}
                      placeholder='https://hub.example.com/pair#...  OR  { "type": "pilot_pairing_bundle", ... }'
                      data-testid="pair-input"
                    />
                  </label>
                  <label className="pilot-field">
                    <span>{t.pairHubKeyLabel}</span>
                    <input
                      type="text"
                      value={pairHubKey}
                      onChange={e => setPairHubKey(e.target.value)}
                      placeholder="64-hex Ed25519 Hub verify key"
                      data-testid="pair-hub-key"
                    />
                  </label>
                  <button
                    type="button"
                    className="pilot-btn primary"
                    disabled={busy || !pairInput.trim()}
                    data-testid="pair-begin-btn"
                    onClick={() =>
                      void runAction(async () => {
                        await pilotApi.pairBegin(pairInput, pairHubKey || undefined)
                        setPairInput('')
                      })
                    }
                  >
                    <Link2 size={14} /> {t.pairBeginBtn}
                  </button>
                </div>

                {(overview?.pending_pairings ?? []).map(p => (
                  <div key={p.pending_id} className="pilot-code-callout" data-testid="pending-pairing-card">
                    <strong>{t.pairPendingTitle}</strong>
                    <div style={{ fontSize: '0.8rem' }}>{t.pairCompareHint}</div>
                    <div className="pilot-compare-code" data-testid="pending-comparison-code">
                      {p.comparison_code}
                    </div>
                    <div style={{ fontSize: '0.76rem', opacity: 0.85 }}>
                      Hub: <code>{p.hub_origin}</code> ({p.hub_key_fingerprint}) · Device:{' '}
                      <code>{p.device_key_fingerprint}</code> · {p.scope_count} endpoints
                    </div>
                    <label className="pilot-field">
                      <span>{t.profileNameLabel}</span>
                      <input
                        type="text"
                        value={pairLabel}
                        onChange={e => setPairLabel(e.target.value)}
                        placeholder={p.hub_origin.replace('https://', '')}
                      />
                    </label>
                    <div className="pilot-actions">
                      <button
                        type="button"
                        className="pilot-btn primary"
                        disabled={busy}
                        data-testid="pair-finish-btn"
                        onClick={() =>
                          void runAction(async () => {
                            await pilotApi.pairFinish(p.pending_id, pairLabel || undefined)
                            setPairLabel('')
                          }, isZh ? '原生配对完成并已同步最新配置' : 'Paired and synced verified config')
                        }
                      >
                        {t.pairFinishBtn}
                      </button>
                      <button
                        type="button"
                        className="pilot-btn"
                        onClick={() => void runAction(async () => { await pilotApi.pairCancel(p.pending_id) })}
                      >
                        {t.close}
                      </button>
                    </div>
                  </div>
                ))}
              </section>

              <section className="pilot-panel" data-testid="standard-import-panel">
                <h3 className="pilot-panel-title">
                  <Link2 size={15} /> {t.importSectionTitle}
                </h3>
                <div className="pilot-segmented">
                  <button type="button" data-active={importMode === 'url'} onClick={() => setImportMode('url')}>
                    {t.importTabUrl}
                  </button>
                  <button type="button" data-active={importMode === 'uri'} onClick={() => setImportMode('uri')}>
                    {t.importTabUri}
                  </button>
                  <button type="button" data-active={importMode === 'yaml'} onClick={() => setImportMode('yaml')}>
                    {t.importTabYaml}
                  </button>
                </div>
                <div className="pilot-form">
                  <label className="pilot-field">
                    <span>{t.profileNameLabel}</span>
                    <input
                      type="text"
                      value={importName}
                      onChange={e => setImportName(e.target.value)}
                      placeholder="My FTL Profile"
                      data-testid="import-name"
                    />
                  </label>
                  <label className="pilot-field">
                    <span>
                      {importMode === 'url'
                        ? 'HTTPS URL'
                        : importMode === 'uri'
                          ? 'hysteria2://... / vless://...'
                          : 'Clash / Mihomo YAML'}
                    </span>
                    <textarea
                      value={importValue}
                      onChange={e => setImportValue(e.target.value)}
                      data-testid="import-value"
                    />
                  </label>
                  <button
                    type="button"
                    className="pilot-btn primary"
                    disabled={busy || !importName.trim() || !importValue.trim()}
                    data-testid="import-submit-btn"
                    onClick={() =>
                      void runAction(async () => {
                        if (importMode === 'url') await pilotApi.importUrl(importName, importValue)
                        else if (importMode === 'uri') await pilotApi.importUris(importName, importValue)
                        else await pilotApi.importYaml(importName, importValue)
                        setImportName('')
                        setImportValue('')
                      }, isZh ? '配置已导入' : 'Profile imported')
                    }
                  >
                    {t.importBtn}
                  </button>
                </div>
              </section>
            </div>

            <section className="pilot-panel" data-testid="saved-profiles-panel">
              <h3 className="pilot-panel-title">
                {t.savedProfilesTitle} ({overview?.profiles.length ?? 0})
              </h3>
              {(overview?.profiles.length ?? 0) === 0 ? (
                <EmptyState title={t.noProfiles} />
              ) : (
                <div style={{ display: 'grid', gap: 8 }}>
                  {overview!.profiles.map(p => (
                    <div
                      key={p.id}
                      style={{
                        border: '1px solid var(--dc-border)',
                        borderRadius: 10,
                        padding: '10px 12px',
                        display: 'flex',
                        flexWrap: 'wrap',
                        justifyContent: 'space-between',
                        alignItems: 'center',
                        gap: 10,
                      }}
                    >
                      <div style={{ display: 'grid', gap: 3 }}>
                        <div className="pilot-actions">
                          <strong>{p.name}</strong>
                          <StatusBadge status={p.active ? 'healthy' : 'info'} label={p.active ? t.activeBadge : p.kind} />
                          <span className="pilot-brand-badge">rev #{p.revision}</span>
                          {p.group_naming_preset && (
                            <span className="pilot-brand-badge">{p.group_naming_preset}</span>
                          )}
                        </div>
                        <div style={{ fontSize: '0.76rem', opacity: 0.78 }}>
                          {p.group_count} {t.profileGroups} · {p.proxy_count} {t.profileProxies} · {p.rule_count} {t.profileRules}
                          {p.paired_hub ? ` · Hub ${p.paired_hub.hub_origin}` : ''}
                        </div>
                      </div>
                      <div className="pilot-actions">
                        {!p.active && (
                          <button
                            type="button"
                            className="pilot-btn small primary"
                            onClick={() => void runAction(async () => { await pilotApi.activateProfile(p.id) })}
                          >
                            {t.activate}
                          </button>
                        )}
                        {(p.kind === 'paired_hub' || p.kind === 'clash_subscription_url') && (
                          <button
                            type="button"
                            className="pilot-btn small"
                            onClick={() =>
                              void runAction(
                                async () => {
                                  await pilotApi.syncProfile(p.id)
                                },
                                isZh ? `已同步 ${p.name}` : `Synced ${p.name}`,
                              )
                            }
                          >
                            <RefreshCw size={12} /> {t.syncNow}
                          </button>
                        )}
                        <button
                          type="button"
                          className="pilot-btn small danger"
                          onClick={() => void runAction(async () => { await pilotApi.deleteProfile(p.id) })}
                        >
                          <Trash2 size={12} /> {t.delete}
                        </button>
                      </div>
                    </div>
                  ))}
                </div>
              )}
            </section>
          </div>
        )}

        {/* ==================== TOOLS & LOGS PAGE ==================== */}
        {activeTab === 'tools' && (
          <section className="pilot-panel">
            <div className="pilot-panel-header">
              <h3 className="pilot-panel-title">
                <ScrollText size={15} /> {t.logsTitle}
              </h3>
              <div className="pilot-actions">
                <button
                  type="button"
                  className="pilot-btn small"
                  onClick={() => void handleRefreshExitIp()}
                  disabled={probingExit}
                >
                  <RefreshCw size={12} /> {isZh ? '探测出口 IP' : 'Probe Exit IP'}
                </button>
                <button
                  type="button"
                  className="pilot-btn small"
                  onClick={() => void handleRefreshProbes()}
                  disabled={probingServices}
                >
                  <ShieldCheck size={12} /> {isZh ? '探测服务连通性' : 'Probe Services'}
                </button>
                <button
                  type="button"
                  className="pilot-btn small"
                  onClick={() => void runAction(async () => { await pilotApi.clearLogs() })}
                >
                  {t.clearLogs}
                </button>
              </div>
            </div>
            <div className="pilot-kpi-grid">
              <MetricCard label="License" value={overview?.license ?? 'GPL-3.0-only'} source="ADR-0011 Route 4" />
              <MetricCard label="Secret Storage" value={overview?.storage_backend ?? '—'} source={overview?.data_dir ?? ''} />
              <MetricCard
                label="Engine & Memory"
                value={formatMb(overview?.memory.total_bytes ?? 0)}
                source={`${overview?.engine.version ?? overview?.engine.state ?? 'stopped'} · LAN ${overview?.lan_ip ?? '127.0.0.1'}`}
              />
              <MetricCard
                label="TUN & Wintun"
                value={overview?.tun_admin_available ? 'Admin OK' : 'UAC Ready'}
                source={overview?.wintun_present ? 'wintun.dll ready' : 'wintun.dll not found'}
              />
              <MetricCard
                label="Offline GeoIP"
                value={overview?.geoip_mmdb_loaded ? 'MMDB Loaded' : 'Prefix Fallback'}
                source={overview?.geoip_mmdb_path ?? 'Drop Country.mmdb in sidecars/'}
              />
            </div>
            <div className="pilot-log-list" data-testid="pilot-log-list">
              {logs.map((l, idx) => (
                <div key={`${l.ts}-${idx}`} className="pilot-log-row">
                  <span style={{ opacity: 0.6 }}>{formatTime(l.ts)}</span>
                  <span style={{ color: l.level === 'error' ? '#ef4444' : 'var(--dc-accent)' }}>{l.level.toUpperCase()}</span>
                  <span style={{ opacity: 0.8 }}>{l.component}</span>
                  <span>{l.message}</span>
                </div>
              ))}
            </div>
          </section>
        )}

        {/* ==================== SETTINGS PAGE ==================== */}
        {activeTab === 'settings' && settingsDraft && (
          <section className="pilot-panel" data-testid="pilot-settings-panel">
            <h3 className="pilot-panel-title">
              <Settings size={15} /> {t.settingsTitle}
            </h3>
            <div className="pilot-two-col">
              <div className="pilot-form">
                <label className="pilot-field">
                  <span>{t.skinLabel}</span>
                  <select
                    value={settingsDraft.skin}
                    onChange={e =>
                      setSettingsDraft({ ...settingsDraft, skin: e.target.value as PilotSettings['skin'] })
                    }
                    data-testid="setting-skin-select"
                  >
                    <option value="command-deck">{isZh ? '航行控制台 (Command Deck · 默认)' : 'Command Deck (Default)'}</option>
                    <option value="flight-hud">{isZh ? '飞行平视仪 (Flight HUD)' : 'Flight HUD'}</option>
                    <option value="classic">{isZh ? '经典看板 (Classic)' : 'Classic'}</option>
                    <option value="minimal">{isZh ? '极简视图 (Minimal)' : 'Minimal'}</option>
                  </select>
                </label>
                <label className="pilot-field">
                  <span>{t.themeLabel}</span>
                  <select
                    value={settingsDraft.theme_mode}
                    onChange={e =>
                      setSettingsDraft({
                        ...settingsDraft,
                        theme_mode: e.target.value as PilotSettings['theme_mode'],
                      })
                    }
                    data-testid="setting-theme-select"
                  >
                    <option value="system">{t.themeSystem}</option>
                    <option value="dark">{isZh ? '深色 (Dark)' : 'Dark'}</option>
                    <option value="oled">{isZh ? 'OLED 纯黑' : 'OLED Black'}</option>
                    <option value="light">{isZh ? '浅色 (Light)' : 'Light'}</option>
                  </select>
                </label>
                <label className="pilot-field">
                  <span>{t.langLabel}</span>
                  <select
                    value={settingsDraft.language}
                    onChange={e =>
                      setSettingsDraft({
                        ...settingsDraft,
                        language: e.target.value as PilotSettings['language'],
                      })
                    }
                  >
                    <option value="zh-CN">简体中文</option>
                    <option value="en">English</option>
                  </select>
                </label>
              </div>
              <div className="pilot-form">
                <label className="pilot-field">
                  <span>{t.portLabel}</span>
                  <input
                    type="number"
                    min={1024}
                    max={65535}
                    value={settingsDraft.mixed_port}
                    onChange={e =>
                      setSettingsDraft({
                        ...settingsDraft,
                        mixed_port: Number(e.target.value) || 17890,
                      })
                    }
                  />
                </label>
                <label className="pilot-field">
                  <span>{t.mihomoPathLabel}</span>
                  <input
                    type="text"
                    value={settingsDraft.mihomo_binary_path ?? ''}
                    onChange={e =>
                      setSettingsDraft({
                        ...settingsDraft,
                        mihomo_binary_path: e.target.value.trim() ? e.target.value : null,
                      })
                    }
                    placeholder="C:\...\mihomo.exe"
                  />
                </label>
                <label className="pilot-field">
                  <span>{t.geoipMmdbLabel}</span>
                  <input
                    type="text"
                    value={settingsDraft.geoip_mmdb_path ?? ''}
                    onChange={e =>
                      setSettingsDraft({
                        ...settingsDraft,
                        geoip_mmdb_path: e.target.value.trim() ? e.target.value : null,
                      })
                    }
                    placeholder="C:\...\GeoLite2-City.mmdb"
                  />
                </label>
                <label style={{ display: 'flex', alignItems: 'center', gap: 8, fontSize: '0.82rem' }}>
                  <input
                    type="checkbox"
                    checked={settingsDraft.close_to_tray ?? true}
                    onChange={e => setSettingsDraft({ ...settingsDraft, close_to_tray: e.target.checked })}
                  />
                  <span>{t.closeToTrayLabel}</span>
                </label>
                <label style={{ display: 'flex', alignItems: 'center', gap: 8, fontSize: '0.82rem' }}>
                  <input
                    type="checkbox"
                    checked={settingsDraft.auto_start}
                    onChange={e => setSettingsDraft({ ...settingsDraft, auto_start: e.target.checked })}
                  />
                  <span>{t.autoStartLabel}</span>
                </label>
                <label style={{ display: 'flex', alignItems: 'center', gap: 8, fontSize: '0.82rem' }}>
                  <input
                    type="checkbox"
                    checked={settingsDraft.allow_lan}
                    onChange={e => setSettingsDraft({ ...settingsDraft, allow_lan: e.target.checked })}
                  />
                  <span>{t.allowLanLabel}</span>
                </label>
                <label style={{ display: 'flex', alignItems: 'center', gap: 8, fontSize: '0.82rem' }}>
                  <input
                    type="checkbox"
                    checked={settingsDraft.dns_capture}
                    onChange={e => setSettingsDraft({ ...settingsDraft, dns_capture: e.target.checked })}
                  />
                  <span>{t.dnsCaptureLabel}</span>
                </label>
                <div className="pilot-actions">
                  <button
                    type="button"
                    className="pilot-btn primary"
                    disabled={busy}
                    data-testid="save-settings-btn"
                    onClick={() =>
                      void runAction(
                        async () => {
                          await pilotApi.updateSettings(settingsDraft)
                        },
                        isZh ? '设置已保存' : 'Settings saved',
                      )
                    }
                  >
                    {t.saveSettings}
                  </button>
                </div>
              </div>
            </div>
          </section>
        )}
      </div>

      {/* Right-Side Slide-Over Service Status Drawer (13+ FlClash-parity & Hub-synced editable catalog) */}
      <ServiceProbeDrawer
        open={probeDrawerOpen}
        title={t.serviceStatusTitle}
        rows={serviceProbeDrawerRows}
        targets={editableProbeTargets}
        testing={probingServices}
        syncStatusText={probeSyncStatusText}
        testAllLabel={t.probeTestAll}
        editLabel={t.probeEdit}
        doneLabel={t.probeDone}
        addLabel={t.probeAdd}
        resetLabel={t.probeReset}
        saveLabel={t.probeSaveSync}
        closeLabel={t.close}
        idleText={t.probeIdle}
        failText={t.probeFailed}
        onClose={() => setProbeDrawerOpen(false)}
        onTestAll={() => void handleRefreshProbes()}
        onTestOne={id => {
          void pilotApi
            .probeSingleService(id)
            .then(() => refreshAll())
            .catch(err => setErrorMsg(err instanceof Error ? err.message : String(err)))
        }}
        onSaveTargets={async nextTargets => {
          const payload: ServiceProbeEntry[] = nextTargets.map(t => ({
            id: t.id,
            name: t.name,
            url: t.url,
            icon_key: t.iconKey ?? null,
            pinned: Boolean(t.pinned),
            enabled: t.enabled ?? true,
          }))
          await pilotApi.saveServiceProbes(payload)
          await refreshAll()
        }}
        onResetDefaults={async () => {
          await pilotApi.resetServiceProbes()
          await refreshAll()
        }}
      />

      {/* Native About & Diagnostics Modal */}
      <AboutDiagnosticsModal
        open={aboutOpen}
        name={t.appName}
        version={overview?.version ?? '0.1.0-alpha.4'}
        edition={t.aboutTitle}
        facts={aboutFacts}
        copyLabel={t.copyDiagnostics}
        copiedLabel={t.copied}
        closeLabel={t.close}
        onClose={() => setAboutOpen(false)}
      />
    </DesktopWindowFrame>
  )
}
