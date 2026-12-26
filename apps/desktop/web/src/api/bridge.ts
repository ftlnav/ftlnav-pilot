// Dual-mode IPC bridge: calls Tauri v2 `invoke()` inside `ftlnav-pilot.exe`
// and seamlessly falls back to loopback `/api/*` when running inside `pilot-preview` / Edge QA.

export interface EngineStatus {
  state: 'stopped' | 'starting' | 'running' | 'error'
  engine_name: string
  binary_path: string | null
  version: string | null
  mixed_port: number
  allow_lan: boolean
  uptime_secs: number
  controller_addr: string | null
  pid: number | null
  job_object_active?: boolean
  last_error: string | null
}

export interface SystemProxyStatus {
  enabled_by_pilot: boolean
  guarded_disabled: boolean
  active_endpoint: string | null
}

export interface ServiceProbeEntry {
  id: string
  name: string
  url: string
  icon_key?: string | null
  pinned: boolean
  enabled: boolean
}

export interface ServiceProbeTarget {
  id: string
  name: string
  url: string
}

export interface ServiceProbeResult {
  id: string
  name: string
  url: string
  icon_key?: string | null
  pinned?: boolean
  ok: boolean
  latency_ms: number | null
  status_code: number | null
  exit_ip?: string | null
  exit_country?: string | null
  error: string | null
  checked_at: number
}

export interface ServiceProbesSaveResult {
  service_probes: ServiceProbeEntry[]
  revision: number
  sync_status: string
}

export interface ExitIpInfo {
  ip: string | null
  country_code: string | null
  country: string | null
  city: string | null
  org: string | null
  asn_type: string | null
  quality: string | null
  mode: 'proxy' | 'direct' | string
  checked_at: number
  error: string | null
}

export interface MemorySplit {
  app_bytes: number
  core_bytes: number
  total_bytes: number
}

export interface PilotSettings {
  mixed_port: number
  routing_mode: 'rule' | 'global' | 'direct'
  system_proxy_auto: boolean
  allow_lan: boolean
  tun_enabled: boolean
  dns_capture: boolean
  auto_start: boolean
  close_to_tray: boolean
  geoip_mmdb_path: string | null
  exit_ip_mode: 'proxy' | 'direct'
  service_probe_targets: ServiceProbeTarget[]
  service_probes: ServiceProbeEntry[]
  service_probes_revision: number
  mihomo_binary_path: string | null
  skin: 'command-deck' | 'flight-hud' | 'classic' | 'minimal'
  theme_mode: 'system' | 'dark' | 'light' | 'oled'
  language: 'zh-CN' | 'en'
  delay_test_url: string
  poll_interval_ms: number
}

export interface PairedHubRecord {
  profile_id: string
  label: string
  hub_id: string
  hub_origin: string
  hub_verify_key: string
  hub_key_fingerprint: string
  account_id: string
  device_id: string
  device_key: string
  device_key_fingerprint: string
  known_revision: number
  reapprove_at: number | null
  last_synced_at: number | null
  last_routing_mode: string | null
  last_group_naming_preset: string | null
}

export interface ProfileEntry {
  id: string
  name: string
  kind: 'paired_hub' | 'clash_subscription_url' | 'local_yaml' | 'direct_uri'
  active: boolean
  created_at: number
  updated_at: number
  paired_hub: PairedHubRecord | null
  routing_mode: string | null
  group_naming_preset: string | null
  proxy_count: number
  group_count: number
  rule_count: number
  revision: number
  logical_slot_selections: Record<string, string>
}

export interface PendingPairingSummary {
  pending_id: string
  hub_id: string
  hub_origin: string
  hub_key_fingerprint: string
  device_key_fingerprint: string
  comparison_code: string
  scope_count: number
  expires_at: number
}

export interface GeoPoint {
  id: string
  label: string
  country_code: string
  city: string
  lat: number
  lon: number
  time_zone: string
  source: string
}

export interface ConnectionRecord {
  id: string
  host: string
  destination_ip: string
  destination_port: string
  network: string
  process_name: string
  rule: string
  rule_payload: string
  chains: string[]
  exit_node: string
  disposition: 'PROXY' | 'DIRECT' | 'REJECT'
  upload_bytes: number
  download_bytes: number
  started_at: string
  duration_secs: number
  active: boolean
  geo: GeoPoint | null
}

export interface DnsQueryRecord {
  id: string
  ts: number
  domain: string
  qtype: string
  answer: string
  source: string
}

export interface RateSample {
  ts: number
  upload_bps: number
  download_bps: number
  proxy_bps: number
  direct_bps: number
}

export interface GeoMapArc {
  id: string
  from_id: string
  to_id: string
  disposition: 'PROXY' | 'DIRECT' | 'REJECT'
  bytes: number
  active_connections: number
  label: string
}

export interface TelemetrySnapshot {
  upload_bps: number
  download_bps: number
  peak_upload_bps: number
  peak_download_bps: number
  upload_total_bytes: number
  download_total_bytes: number
  active_connections: number
  tcp_connections: number
  udp_connections: number
  total_requests: number
  dns_queries_total: number
  totals: {
    proxy_connections: number
    direct_connections: number
    reject_connections: number
    proxy_bytes: number
    direct_bytes: number
  }
  series: RateSample[]
  connections: ConnectionRecord[]
  recent_requests: ConnectionRecord[]
  dns_queries: DnsQueryRecord[]
  geo_map: {
    client_origin: GeoPoint
    nodes: GeoPoint[]
    arcs: GeoMapArc[]
  }
}

export interface PilotOverview {
  version: string
  license: string
  storage_backend: string
  data_dir: string
  lan_ip: string | null
  tun_admin_available: boolean
  wintun_present: boolean
  wintun_path: string | null
  geoip_mmdb_loaded: boolean
  geoip_mmdb_path: string | null
  auto_start_enabled: boolean
  memory: MemorySplit
  exit_ip: ExitIpInfo | null
  service_probes: ServiceProbeResult[]
  service_probes_catalog: ServiceProbeEntry[]
  service_probes_revision: number
  service_probes_sync_status: string
  engine: EngineStatus
  system_proxy: SystemProxyStatus
  settings: PilotSettings
  active_profile_id: string | null
  profiles: ProfileEntry[]
  pending_pairings: PendingPairingSummary[]
  telemetry: TelemetrySnapshot
}

export interface ProxyNodeInfo {
  name: string
  proxy_type: string
  now: string | null
  all: string[]
  alive: boolean
  delay_ms: number | null
  logical_slot: string | null
}

export interface LogEntry {
  ts: number
  level: string
  component: string
  message: string
}

interface TauriInternals {
  invoke: <T>(cmd: string, args?: Record<string, unknown>) => Promise<T>
}

function getTauriInvoke(): TauriInternals['invoke'] | null {
  const w = window as unknown as { __TAURI_INTERNALS__?: TauriInternals }
  return typeof w.__TAURI_INTERNALS__?.invoke === 'function' ? w.__TAURI_INTERNALS__.invoke : null
}

async function httpJson<T>(path: string, init?: RequestInit): Promise<T> {
  const res = await fetch(path, {
    ...init,
    headers: {
      'Content-Type': 'application/json',
      ...(init?.headers ?? {}),
    },
  })
  const payload = (await res.json()) as { ok: boolean; data?: T; error?: string }
  if (!res.ok || !payload.ok) {
    throw new Error(payload.error || `HTTP ${res.status}`)
  }
  return payload.data as T
}

export const pilotApi = {
  async overview(): Promise<PilotOverview> {
    const invoke = getTauriInvoke()
    if (invoke) return invoke<PilotOverview>('pilot_overview')
    return httpJson<PilotOverview>('/api/overview')
  },
  async logs(): Promise<LogEntry[]> {
    const invoke = getTauriInvoke()
    if (invoke) return invoke<LogEntry[]>('pilot_logs')
    return httpJson<LogEntry[]>('/api/logs')
  },
  async clearLogs(): Promise<void> {
    const invoke = getTauriInvoke()
    if (invoke) {
      await invoke('pilot_clear_logs')
      return
    }
    await httpJson('/api/logs', { method: 'DELETE' })
  },
  async updateSettings(settings: PilotSettings): Promise<PilotSettings> {
    const invoke = getTauriInvoke()
    if (invoke) return invoke<PilotSettings>('pilot_update_settings', { settings })
    return httpJson<PilotSettings>('/api/settings', {
      method: 'PUT',
      body: JSON.stringify(settings),
    })
  },
  async setRoutingMode(mode: 'rule' | 'global' | 'direct'): Promise<PilotSettings> {
    const invoke = getTauriInvoke()
    if (invoke) return invoke<PilotSettings>('pilot_set_routing_mode', { mode })
    return httpJson<PilotSettings>('/api/mode', {
      method: 'PUT',
      body: JSON.stringify({ mode }),
    })
  },
  async setAllowLan(enabled: boolean): Promise<PilotSettings> {
    const invoke = getTauriInvoke()
    if (invoke) return invoke<PilotSettings>('pilot_set_allow_lan', { enabled })
    return httpJson<PilotSettings>('/api/allow-lan', {
      method: 'PUT',
      body: JSON.stringify({ enabled }),
    })
  },
  async setAutoStart(enabled: boolean): Promise<PilotSettings> {
    const invoke = getTauriInvoke()
    if (invoke) return invoke<PilotSettings>('pilot_set_auto_start', { enabled })
    return httpJson<PilotSettings>('/api/auto-start', {
      method: 'PUT',
      body: JSON.stringify({ enabled }),
    })
  },
  async setTun(enabled: boolean): Promise<PilotSettings> {
    const invoke = getTauriInvoke()
    if (invoke) return invoke<PilotSettings>('pilot_set_tun', { enabled })
    return httpJson<PilotSettings>('/api/tun', {
      method: 'PUT',
      body: JSON.stringify({ enabled }),
    })
  },
  async relaunchElevated(): Promise<void> {
    const invoke = getTauriInvoke()
    if (invoke) {
      await invoke('pilot_relaunch_elevated')
      return
    }
    await httpJson('/api/tun/elevate', { method: 'POST', body: '{}' })
  },
  async setDnsCapture(enabled: boolean): Promise<PilotSettings> {
    const invoke = getTauriInvoke()
    if (invoke) return invoke<PilotSettings>('pilot_set_dns_capture', { enabled })
    return httpJson<PilotSettings>('/api/dns-capture', {
      method: 'PUT',
      body: JSON.stringify({ enabled }),
    })
  },
  async refreshExitIp(mode?: 'proxy' | 'direct'): Promise<ExitIpInfo> {
    const invoke = getTauriInvoke()
    if (invoke) return invoke<ExitIpInfo>('pilot_refresh_exit_ip', { mode: mode ?? null })
    return httpJson<ExitIpInfo>('/api/exit-ip/refresh', {
      method: 'POST',
      body: JSON.stringify({ mode: mode ?? null }),
    })
  },
  async refreshProbes(): Promise<ServiceProbeResult[]> {
    const invoke = getTauriInvoke()
    if (invoke) return invoke<ServiceProbeResult[]>('pilot_refresh_probes')
    return httpJson<ServiceProbeResult[]>('/api/probes/refresh', {
      method: 'POST',
      body: '{}',
    })
  },
  async probeSingleService(id: string): Promise<ServiceProbeResult> {
    const invoke = getTauriInvoke()
    if (invoke) return invoke<ServiceProbeResult>('pilot_probe_single_service', { id })
    return httpJson<ServiceProbeResult>(`/api/probes/${encodeURIComponent(id)}`, {
      method: 'POST',
      body: '{}',
    })
  },
  async saveServiceProbes(serviceProbes: ServiceProbeEntry[]): Promise<ServiceProbesSaveResult> {
    const invoke = getTauriInvoke()
    if (invoke) {
      return invoke<ServiceProbesSaveResult>('pilot_save_service_probes', {
        serviceProbes,
      })
    }
    return httpJson<ServiceProbesSaveResult>('/api/probes/catalog', {
      method: 'PUT',
      body: JSON.stringify({ service_probes: serviceProbes }),
    })
  },
  async resetServiceProbes(): Promise<ServiceProbesSaveResult> {
    const invoke = getTauriInvoke()
    if (invoke) return invoke<ServiceProbesSaveResult>('pilot_reset_service_probes')
    return httpJson<ServiceProbesSaveResult>('/api/probes/reset', {
      method: 'POST',
      body: '{}',
    })
  },
  async windowShow(): Promise<void> {
    const invoke = getTauriInvoke()
    if (invoke) await invoke('pilot_window_show').catch(() => {})
  },
  async windowStartDrag(): Promise<void> {
    const invoke = getTauriInvoke()
    if (invoke) await invoke('pilot_window_start_drag').catch(() => {})
  },
  async windowMinimize(): Promise<void> {
    const invoke = getTauriInvoke()
    if (invoke) await invoke('pilot_window_minimize').catch(() => {})
  },
  async windowToggleMaximize(): Promise<boolean> {
    const invoke = getTauriInvoke()
    if (invoke) return invoke<boolean>('pilot_window_toggle_maximize').catch(() => false)
    return false
  },
  async windowIsMaximized(): Promise<boolean> {
    const invoke = getTauriInvoke()
    if (invoke) return invoke<boolean>('pilot_window_is_maximized').catch(() => false)
    return false
  },
  async windowSetAlwaysOnTop(enabled: boolean): Promise<boolean> {
    const invoke = getTauriInvoke()
    if (invoke) return invoke<boolean>('pilot_window_set_always_on_top', { enabled }).catch(() => enabled)
    return enabled
  },
  async windowClose(): Promise<void> {
    const invoke = getTauriInvoke()
    if (invoke) await invoke('pilot_window_close').catch(() => {})
  },
  async startEngine(): Promise<EngineStatus> {
    const invoke = getTauriInvoke()
    if (invoke) return invoke<EngineStatus>('pilot_start_engine')
    return httpJson<EngineStatus>('/api/engine/start', { method: 'POST', body: '{}' })
  },
  async stopEngine(): Promise<EngineStatus> {
    const invoke = getTauriInvoke()
    if (invoke) return invoke<EngineStatus>('pilot_stop_engine')
    return httpJson<EngineStatus>('/api/engine/stop', { method: 'POST', body: '{}' })
  },
  async setSystemProxy(enabled: boolean): Promise<SystemProxyStatus> {
    const invoke = getTauriInvoke()
    if (invoke) return invoke<SystemProxyStatus>('pilot_set_system_proxy', { enabled })
    return httpJson<SystemProxyStatus>('/api/system-proxy', {
      method: 'PUT',
      body: JSON.stringify({ enabled }),
    })
  },
  async listProxies(): Promise<ProxyNodeInfo[]> {
    const invoke = getTauriInvoke()
    if (invoke) return invoke<ProxyNodeInfo[]>('pilot_list_proxies')
    return httpJson<ProxyNodeInfo[]>('/api/proxies')
  },
  async selectProxy(group: string, target: string): Promise<void> {
    const invoke = getTauriInvoke()
    if (invoke) {
      await invoke('pilot_select_proxy', { group, target })
      return
    }
    await httpJson('/api/proxies/select', {
      method: 'POST',
      body: JSON.stringify({ group, target }),
    })
  },
  async testDelay(proxyName: string): Promise<number> {
    const invoke = getTauriInvoke()
    if (invoke) return invoke<number>('pilot_test_delay', { proxyName })
    const res = await httpJson<{ delay_ms: number }>('/api/proxies/delay', {
      method: 'POST',
      body: JSON.stringify({ proxy_name: proxyName }),
    })
    return res.delay_ms
  },
  async batchTestDelays(groupName: string): Promise<Record<string, number | null>> {
    const invoke = getTauriInvoke()
    if (invoke) return invoke<Record<string, number | null>>('pilot_batch_test_delays', { groupName })
    return httpJson<Record<string, number | null>>('/api/proxies/batch-delay', {
      method: 'POST',
      body: JSON.stringify({ group_name: groupName }),
    })
  },
  async closeAllConnections(): Promise<void> {
    const invoke = getTauriInvoke()
    if (invoke) {
      await invoke('pilot_close_all_connections')
      return
    }
    await httpJson('/api/connections', { method: 'DELETE' })
  },
  async closeConnection(id: string): Promise<void> {
    const invoke = getTauriInvoke()
    if (invoke) {
      await invoke('pilot_close_connection', { id })
      return
    }
    await httpJson(`/api/connections/${encodeURIComponent(id)}`, { method: 'DELETE' })
  },
  async pairBegin(input: string, hubVerifyKey?: string): Promise<PendingPairingSummary> {
    const invoke = getTauriInvoke()
    if (invoke) {
      return invoke<PendingPairingSummary>('pilot_pair_begin', {
        input,
        hubVerifyKey: hubVerifyKey || null,
      })
    }
    return httpJson<PendingPairingSummary>('/api/pairing/begin', {
      method: 'POST',
      body: JSON.stringify({ input, hub_verify_key: hubVerifyKey || null }),
    })
  },
  async pairFinish(pendingId: string, label?: string): Promise<ProfileEntry> {
    const invoke = getTauriInvoke()
    if (invoke) {
      return invoke<ProfileEntry>('pilot_pair_finish', {
        pendingId,
        label: label || null,
      })
    }
    return httpJson<ProfileEntry>(`/api/pairing/${encodeURIComponent(pendingId)}/finish`, {
      method: 'POST',
      body: JSON.stringify({ label: label || null }),
    })
  },
  async pairCancel(pendingId: string): Promise<void> {
    const invoke = getTauriInvoke()
    if (invoke) {
      await invoke('pilot_pair_cancel', { pendingId })
      return
    }
    await httpJson(`/api/pairing/${encodeURIComponent(pendingId)}/cancel`, {
      method: 'POST',
      body: '{}',
    })
  },
  async importYaml(name: string, yaml: string): Promise<ProfileEntry> {
    const invoke = getTauriInvoke()
    if (invoke) return invoke<ProfileEntry>('pilot_import_yaml', { name, yaml })
    return httpJson<ProfileEntry>('/api/profiles/import-yaml', {
      method: 'POST',
      body: JSON.stringify({ name, yaml }),
    })
  },
  async importUris(name: string, uris: string): Promise<ProfileEntry> {
    const invoke = getTauriInvoke()
    if (invoke) return invoke<ProfileEntry>('pilot_import_uris', { name, uris })
    return httpJson<ProfileEntry>('/api/profiles/import-uri', {
      method: 'POST',
      body: JSON.stringify({ name, uris }),
    })
  },
  async importUrl(name: string, url: string): Promise<ProfileEntry> {
    const invoke = getTauriInvoke()
    if (invoke) return invoke<ProfileEntry>('pilot_import_url', { name, url })
    return httpJson<ProfileEntry>('/api/profiles/import-url', {
      method: 'POST',
      body: JSON.stringify({ name, url }),
    })
  },
  async activateProfile(profileId: string): Promise<ProfileEntry> {
    const invoke = getTauriInvoke()
    if (invoke) return invoke<ProfileEntry>('pilot_activate_profile', { profileId })
    return httpJson<ProfileEntry>(`/api/profiles/${encodeURIComponent(profileId)}/activate`, {
      method: 'POST',
      body: '{}',
    })
  },
  async syncProfile(profileId: string): Promise<ProfileEntry> {
    const invoke = getTauriInvoke()
    if (invoke) return invoke<ProfileEntry>('pilot_sync_profile', { profileId })
    return httpJson<ProfileEntry>(`/api/profiles/${encodeURIComponent(profileId)}/sync`, {
      method: 'POST',
      body: '{}',
    })
  },
  async deleteProfile(profileId: string): Promise<void> {
    const invoke = getTauriInvoke()
    if (invoke) {
      await invoke('pilot_delete_profile', { profileId })
      return
    }
    await httpJson(`/api/profiles/${encodeURIComponent(profileId)}`, { method: 'DELETE' })
  },
}
