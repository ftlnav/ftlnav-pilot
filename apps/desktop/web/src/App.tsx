import { useCallback, useEffect, useMemo, useState } from 'react'
import {
  Compass,
  Globe2,
  Languages,
  Layers,
  Link2,
  Play,
  RefreshCw,
  ScrollText,
  Settings,
  Shield,
  Square,
  Trash2,
  Zap,
} from 'lucide-react'
import { TimeSeriesChart, formatUnitValue, type TimeSeries } from '@dashboard-collections/framework/charts'
import { GeoFlowMap, type GeoFlowArc, type GeoFlowNode } from '@dashboard-collections/framework/geo'
import { HudFrame } from '@dashboard-collections/framework/hud'
import { EmptyState, StatusBadge } from '@dashboard-collections/framework/overlays'
import { AppShell, type ShellNavItem } from '@dashboard-collections/framework/shell'
import { DataTable, MetricCard, type DataTableColumn } from '@dashboard-collections/framework/table'
import {
  pilotApi,
  type ConnectionRecord,
  type LogEntry,
  type PilotOverview,
  type PilotSettings,
  type ProxyNodeInfo,
} from './api/bridge.ts'
import { pilotMessages, type PilotLocale } from './i18n/messages.ts'

type PilotTab = 'dashboard' | 'proxies' | 'connections' | 'profiles' | 'logs' | 'settings'
type SkinId = 'command-deck' | 'flight-hud' | 'classic' | 'minimal'

function mapSkinToLayout(skin: SkinId): 'sidebar' | 'topbar' | 'minimal' {
  if (skin === 'classic') return 'topbar'
  if (skin === 'minimal') return 'minimal'
  return 'sidebar'
}

function formatBytes(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KiB`
  if (bytes < 1024 * 1024 * 1024) return `${(bytes / (1024 * 1024)).toFixed(2)} MiB`
  return `${(bytes / (1024 * 1024 * 1024)).toFixed(2)} GiB`
}

function formatTime(ts: number): string {
  const d = new Date(ts * 1000)
  return d.toTimeString().slice(0, 8)
}

export function App() {
  const [overview, setOverview] = useState<PilotOverview | null>(null)
  const [proxies, setProxies] = useState<ProxyNodeInfo[]>([])
  const [logs, setLogs] = useState<LogEntry[]>([])
  const [activeTab, setActiveTab] = useState<PilotTab>('dashboard')
  const [sidebarCollapsed, setSidebarCollapsed] = useState(false)
  const [busy, setBusy] = useState(false)
  const [errorMsg, setErrorMsg] = useState('')
  const [infoMsg, setInfoMsg] = useState('')
  const [delayMap, setDelayMap] = useState<Record<string, number | 'testing' | 'err'>>({})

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
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : String(err))
    }
  }, [])

  useEffect(() => {
    void refreshAll()
    const timer = window.setInterval(() => {
      void refreshAll()
    }, 2000)
    return () => window.clearInterval(timer)
  }, [refreshAll])

  const locale: PilotLocale = (overview?.settings.language === 'en' ? 'en' : 'zh-CN')
  const t = pilotMessages[locale]
  const isZh = locale === 'zh-CN'
  const skin: SkinId = overview?.settings.skin ?? 'command-deck'
  const themeMode = overview?.settings.theme_mode ?? 'dark'
  const isRunning = overview?.engine.state === 'running'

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

  // Build framework TimeSeries from pilot-core telemetry
  const chartSeries: TimeSeries[] = useMemo(() => {
    const pts = overview?.telemetry.series ?? []
    return [
      {
        id: 'download',
        label: isZh ? '下行速率 (Download)' : 'Download',
        color: '#38bdf8',
        unit: 'bytes/s',
        points: pts.map(p => ({ ts: p.ts * 1000, value: p.download_bps })),
      },
      {
        id: 'upload',
        label: isZh ? '上行速率 (Upload)' : 'Upload',
        color: '#a78bfa',
        unit: 'bytes/s',
        points: pts.map(p => ({ ts: p.ts * 1000, value: p.upload_bps })),
      },
    ]
  }, [overview?.telemetry.series, isZh])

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

  const proxyGroups = useMemo(() => proxies.filter(p => p.all.length > 0), [proxies])
  const activeProfile = useMemo(
    () => overview?.profiles.find(p => p.active) ?? overview?.profiles[0] ?? null,
    [overview?.profiles],
  )

  const navItems: ShellNavItem[] = [
    { id: 'dashboard', label: t.navDashboard, icon: <Compass size={16} />, group: 'flight' },
    { id: 'proxies', label: t.navProxies, icon: <Layers size={16} />, group: 'network' },
    { id: 'connections', label: t.navConnections, icon: <Globe2 size={16} />, group: 'network' },
    { id: 'profiles', label: t.navProfiles, icon: <Link2 size={16} />, group: 'network' },
    { id: 'logs', label: t.navLogs, icon: <ScrollText size={16} />, group: 'system' },
    { id: 'settings', label: t.navSettings, icon: <Settings size={16} />, group: 'system' },
  ]

  const connColumns: DataTableColumn<ConnectionRecord>[] = [
    {
      id: 'host',
      header: isZh ? '目标域名 / IP' : 'Destination',
      sortValue: row => row.host,
      render: row => (
        <div>
          <strong>{row.host}</strong>
          <div style={{ fontSize: '0.75rem', opacity: 0.72 }}>
            {row.network} · {row.destination_ip}:{row.destination_port}
            {row.process_name ? ` · ${row.process_name}` : ''}
          </div>
        </div>
      ),
    },
    {
      id: 'disposition',
      header: isZh ? '分流状态' : 'Disposition',
      sortValue: row => row.disposition,
      render: row => (
        <StatusBadge
          status={row.disposition === 'PROXY' ? 'healthy' : row.disposition === 'DIRECT' ? 'info' : 'critical'}
          label={row.disposition}
        />
      ),
    },
    {
      id: 'exit_node',
      header: isZh ? '出口 / 策略链' : 'Exit / Chain',
      sortValue: row => row.exit_node,
      render: row => (
        <div>
          <code>{row.exit_node}</code>
          <div style={{ fontSize: '0.74rem', opacity: 0.7 }}>{row.rule} {row.rule_payload}</div>
        </div>
      ),
    },
    {
      id: 'traffic',
      header: isZh ? '流量' : 'Traffic',
      sortValue: row => row.upload_bytes + row.download_bytes,
      render: row => (
        <span style={{ fontFamily: 'var(--dc-font-mono)' }}>
          ↑ {formatBytes(row.upload_bytes)} / ↓ {formatBytes(row.download_bytes)}
        </span>
      ),
    },
    {
      id: 'geo',
      header: isZh ? '归属地' : 'Region',
      render: row => (row.geo ? `${row.geo.label} (${row.geo.time_zone})` : '—'),
    },
  ]

  const headerActions = (
    <div className="pilot-actions" data-testid="pilot-header-actions">
      <StatusBadge
        status={isRunning ? 'healthy' : overview?.engine.state === 'error' ? 'critical' : 'unknown'}
        label={
          isRunning
            ? `${t.running} :${overview?.engine.mixed_port}`
            : overview?.engine.state === 'error'
              ? t.error
              : t.stopped
        }
      />
      <div className="pilot-segmented" role="group" aria-label="Routing mode" data-testid="routing-mode-switch">
        {(['rule', 'global', 'direct'] as const).map(mode => (
          <button
            key={mode}
            type="button"
            data-active={overview?.settings.routing_mode === mode}
            onClick={() => void runAction(async () => { await pilotApi.setRoutingMode(mode) })}
          >
            {mode === 'rule' ? t.modeRule : mode === 'global' ? t.modeGlobal : t.modeDirect}
          </button>
        ))}
      </div>
      <button
        type="button"
        className={`pilot-btn small ${isRunning ? 'danger' : 'primary'}`}
        disabled={busy}
        data-testid="engine-toggle-btn"
        onClick={() =>
          void runAction(async () => {
            if (isRunning) await pilotApi.stopEngine()
            else await pilotApi.startEngine()
          })
        }
      >
        {isRunning ? <Square size={13} /> : <Play size={13} />}
        {isRunning ? t.disconnect : t.connect}
      </button>
      <button
        type="button"
        className="pilot-btn small"
        onClick={toggleLanguage}
        data-testid="lang-toggle-btn"
      >
        <Languages size={14} /> {locale === 'zh-CN' ? 'EN' : '中文'}
      </button>
    </div>
  )

  const brand = (
    <div className="pilot-brand" data-testid="pilot-brand">
      <Compass size={18} />
      <span>{t.appName}</span>
      <span className="pilot-brand-badge">v{overview?.version ?? '0.1.0'}</span>
    </div>
  )

  const wrapHud = (title: string, children: React.ReactNode) =>
    skin === 'flight-hud' ? (
      <HudFrame title={title}>{children}</HudFrame>
    ) : (
      <section className="pilot-panel">{children}</section>
    )

  return (
    <AppShell
      layout={mapSkinToLayout(skin)}
      skinId={skin}
      motion="standard"
      density="comfortable"
      themeMode={themeMode}
      brand={brand}
      headerActions={headerActions}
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
      menuLabel={t.menuLabel}
      closeMenuLabel={t.close}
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

        {activeTab === 'dashboard' && (
          <>
            <div className="pilot-kpi-grid">
              <MetricCard
                label={t.kpiUpload}
                value={formatUnitValue(overview?.telemetry.upload_bps ?? 0, 'bytes/s')}
                source={`Total ${formatBytes(overview?.telemetry.upload_total_bytes ?? 0)}`}
              />
              <MetricCard
                label={t.kpiDownload}
                value={formatUnitValue(overview?.telemetry.download_bps ?? 0, 'bytes/s')}
                source={`Total ${formatBytes(overview?.telemetry.download_total_bytes ?? 0)}`}
              />
              <MetricCard
                label={t.kpiActiveConns}
                value={String(overview?.telemetry.active_connections ?? 0)}
                source={activeProfile ? `${activeProfile.name} (rev #${activeProfile.revision})` : t.noProfiles}
              />
              <MetricCard
                label={t.kpiDispositions}
                value={`P:${overview?.telemetry.totals.proxy_connections ?? 0} · D:${overview?.telemetry.totals.direct_connections ?? 0} · R:${overview?.telemetry.totals.reject_connections ?? 0}`}
                source={
                  overview?.system_proxy.guarded_disabled
                    ? t.sysProxyGuarded
                    : overview?.system_proxy.enabled_by_pilot
                      ? t.sysProxyOn
                      : t.sysProxyOff
                }
              />
            </div>

            {wrapHud(
              t.trafficChartTitle,
              <>
                <div className="pilot-panel-header" style={{ justifyContent: 'flex-end' }}>
                  <div className="pilot-actions">
                    <button
                      type="button"
                      className="pilot-btn small"
                      disabled={busy || Boolean(overview?.system_proxy.guarded_disabled)}
                      onClick={() =>
                        void runAction(async () => {
                          await pilotApi.setSystemProxy(!overview?.system_proxy.enabled_by_pilot)
                        })
                      }
                    >
                      <Shield size={13} />
                      {overview?.system_proxy.guarded_disabled
                        ? t.sysProxyGuarded
                        : overview?.system_proxy.enabled_by_pilot
                          ? t.sysProxyOn
                          : t.sysProxyOff}
                    </button>
                  </div>
                </div>
                <TimeSeriesChart
                  title={skin === 'flight-hud' ? '' : t.trafficChartTitle}
                  height={210}
                  series={chartSeries}
                  locale={locale}
                  emptyTitle={isZh ? '等待代理流量采样…' : 'Waiting for traffic samples…'}
                  tableToggleLabel={isZh ? '列表视图' : 'Table'}
                  chartToggleLabel={isZh ? '图表视图' : 'Chart'}
                />
              </>,
            )}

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
                { label: isZh ? 'PROXY 代理流向（经由 Outpost）' : 'PROXY Traffic (via Outpost)', kind: 'solid', status: 'healthy' },
                { label: isZh ? 'DIRECT 客户端直连流向' : 'DIRECT Local Bypass', kind: 'target', status: 'info' },
              ]}
            />
          </>
        )}

        {activeTab === 'proxies' && (
          <div className="pilot-page">
            <div className="pilot-panel">
              <div className="pilot-panel-header">
                <h3 className="pilot-panel-title">
                  <Layers size={16} /> {t.proxiesTitle}
                </h3>
                {activeProfile?.group_naming_preset && (
                  <StatusBadge status="info" label={`preset: ${activeProfile.group_naming_preset}`} />
                )}
              </div>
              <p style={{ margin: 0, fontSize: '0.84rem', opacity: 0.78 }}>{t.proxiesHint}</p>
            </div>

            {proxyGroups.length === 0 ? (
              <EmptyState title={t.noProfiles} />
            ) : (
              proxyGroups.map(group => (
                <section key={group.name} className="pilot-panel" data-testid={`proxy-group-${group.logical_slot ?? group.name}`}>
                  <div className="pilot-panel-header">
                    <h4 className="pilot-panel-title">
                      {group.name}
                      {group.logical_slot && (
                        <span className="pilot-brand-badge">slot:{group.logical_slot}</span>
                      )}
                    </h4>
                    <span style={{ fontSize: '0.82rem', opacity: 0.78 }}>
                      {group.proxy_type} · {isZh ? '当前选择' : 'Selected'}: <strong>{group.now ?? '—'}</strong>
                    </span>
                  </div>
                  <div className="pilot-proxy-grid">
                    {group.all.map(target => {
                      const d = delayMap[target]
                      return (
                        <button
                          key={target}
                          type="button"
                          className="pilot-proxy-card"
                          data-selected={group.now === target}
                          onClick={() =>
                            void runAction(
                              async () => {
                                await pilotApi.selectProxy(group.name, target)
                              },
                              `${group.name} → ${target}`,
                            )
                          }
                        >
                          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 6 }}>
                            <strong style={{ fontSize: '0.85rem', overflow: 'hidden', textOverflow: 'ellipsis' }}>
                              {target}
                            </strong>
                            {group.now === target && <StatusBadge status="healthy" label="✓" />}
                          </div>
                          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', fontSize: '0.76rem', opacity: 0.78 }}>
                            <span>
                              {d === 'testing' ? '…' : d === 'err' ? 'timeout' : typeof d === 'number' ? `${d} ms` : '—'}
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
                                style={{ textDecoration: 'underline', cursor: 'pointer' }}
                              >
                                <Zap size={11} /> {t.testDelay}
                              </span>
                            )}
                          </div>
                        </button>
                      )
                    })}
                  </div>
                </section>
              ))
            )}
          </div>
        )}

        {activeTab === 'connections' && (
          <>
            <GeoFlowMap
              title={t.geoMapTitle}
              subtitle={t.geoMapSubtitle}
              notice={t.geoMapNotice}
              nodes={geoNodes}
              arcs={geoArcs}
              motion="standard"
              height={340}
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
                  <Globe2 size={16} /> {t.connectionsTitle} ({overview?.telemetry.connections.length ?? 0})
                </h3>
                <button
                  type="button"
                  className="pilot-btn small danger"
                  disabled={!isRunning}
                  onClick={() => void runAction(async () => { await pilotApi.closeAllConnections() })}
                >
                  {t.closeAll}
                </button>
              </div>
              <DataTable<ConnectionRecord>
                columns={connColumns}
                rows={overview?.telemetry.connections ?? []}
                getRowId={row => row.id}
                density="compact"
                pageSize={12}
                emptyTitle={isZh ? '暂无客户端连接记录' : 'No client connections recorded yet'}
              />
            </section>
          </>
        )}

        {activeTab === 'profiles' && (
          <div className="pilot-page">
            <div className="pilot-two-col">
              {/* Native Pairing v1 Wizard */}
              <section className="pilot-panel" data-testid="native-pairing-wizard">
                <h3 className="pilot-panel-title">
                  <Shield size={16} /> {t.pairSectionTitle}
                </h3>
                <p style={{ margin: 0, fontSize: '0.82rem', opacity: 0.78 }}>{t.pairSectionHint}</p>
                <div className="pilot-form">
                  <label className="pilot-field">
                    <span>{t.pairInputLabel}</span>
                    <textarea
                      value={pairInput}
                      onChange={e => setPairInput(e.target.value)}
                      placeholder="https://hub.example.com/pair#...  OR  { &quot;type&quot;: &quot;pilot_pairing_bundle&quot;, ... }"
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
                    <div style={{ fontSize: '0.82rem' }}>{t.pairCompareHint}</div>
                    <div className="pilot-compare-code" data-testid="pending-comparison-code">
                      {p.comparison_code}
                    </div>
                    <div style={{ fontSize: '0.78rem', opacity: 0.85 }}>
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

              {/* Standard Clash / Direct URI / YAML Importer */}
              <section className="pilot-panel" data-testid="standard-import-panel">
                <h3 className="pilot-panel-title">
                  <Link2 size={16} /> {t.importSectionTitle}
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

            {/* Saved Multi-Hub & Subscription Profiles */}
            <section className="pilot-panel" data-testid="saved-profiles-panel">
              <h3 className="pilot-panel-title">
                {t.savedProfilesTitle} ({overview?.profiles.length ?? 0})
              </h3>
              {(overview?.profiles.length ?? 0) === 0 ? (
                <EmptyState title={t.noProfiles} />
              ) : (
                <div style={{ display: 'grid', gap: 10 }}>
                  {overview!.profiles.map(p => (
                    <div
                      key={p.id}
                      style={{
                        border: '1px solid var(--dc-border)',
                        borderRadius: 10,
                        padding: '12px 14px',
                        display: 'flex',
                        flexWrap: 'wrap',
                        justifyContent: 'space-between',
                        alignItems: 'center',
                        gap: 10,
                      }}
                    >
                      <div style={{ display: 'grid', gap: 4 }}>
                        <div className="pilot-actions">
                          <strong>{p.name}</strong>
                          <StatusBadge status={p.active ? 'healthy' : 'info'} label={p.active ? t.activeBadge : p.kind} />
                          <span className="pilot-brand-badge">rev #{p.revision}</span>
                          {p.group_naming_preset && (
                            <span className="pilot-brand-badge">{p.group_naming_preset}</span>
                          )}
                        </div>
                        <div style={{ fontSize: '0.78rem', opacity: 0.78 }}>
                          {p.proxy_count} proxies · {p.group_count} groups
                          {p.paired_hub ? ` · Hub ${p.paired_hub.hub_origin} (${p.paired_hub.hub_key_fingerprint})` : ''}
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

        {activeTab === 'logs' && (
          <section className="pilot-panel">
            <div className="pilot-panel-header">
              <h3 className="pilot-panel-title">
                <ScrollText size={16} /> {t.logsTitle}
              </h3>
              <button
                type="button"
                className="pilot-btn small"
                onClick={() => void runAction(async () => { await pilotApi.clearLogs() })}
              >
                {t.clearLogs}
              </button>
            </div>
            <div className="pilot-kpi-grid">
              <MetricCard label="License" value={overview?.license ?? 'GPL-3.0-only'} source="ADR-0011 Route 4" />
              <MetricCard label="Secret Storage" value={overview?.storage_backend ?? '—'} source={overview?.data_dir ?? ''} />
              <MetricCard label="Engine" value={overview?.engine.version ?? overview?.engine.state ?? 'stopped'} source={overview?.engine.controller_addr ?? 'loopback only'} />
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

        {activeTab === 'settings' && settingsDraft && (
          <section className="pilot-panel" data-testid="pilot-settings-panel">
            <h3 className="pilot-panel-title">
              <Settings size={16} /> {t.settingsTitle}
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
    </AppShell>
  )
}
