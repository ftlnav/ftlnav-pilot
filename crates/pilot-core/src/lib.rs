//! `ftlnav-pilot-core`: Pure-Rust, UI-agnostic client runtime for FTL Nav Pilot (ADR-0011 Route 4).

pub mod engine;
pub mod ffi;
pub mod geoip;
pub mod ledger;
pub mod network;
pub mod pairing;
#[cfg(feature = "preview-server")]
pub mod preview_server;
pub mod profiles;
pub mod storage;
pub mod system_proxy;
pub mod telemetry;
pub mod updater;

use anyhow::{Context, Result, anyhow, bail, ensure};
use engine::{EngineState, EngineStatus, MihomoEngine, ProxyNodeInfo};
use ftlnav_spec::native_pairing::{
    PilotSyncedPrefs, ReportOutcome, ServiceProbeEntry, validate_service_probes,
};
use network::{ExitIpInfo, MemorySplit, ServiceProbeResult, ServiceProbeTarget};
use pairing::{PairingNetworkOptions, PendingPairing, now_unix};
use profiles::{ProfileEntry, ProfileKind};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::path::PathBuf;
use std::sync::Arc;
use storage::PrivateStore;
use system_proxy::{SystemProxyGuard, SystemProxyStatus};
use telemetry::{LogEntry, TelemetryCollector, TelemetrySnapshot};
use tokio::sync::Mutex;
use uuid::Uuid;

const SETTINGS_FILE: &str = "settings.json";
const PROFILES_FILE: &str = "profiles.json";

fn default_exit_ip_mode() -> String {
    "proxy".into()
}

fn default_true() -> bool {
    true
}

fn default_per_app_mode() -> String {
    "all".into()
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct WindowBounds {
    pub width: u32,
    pub height: u32,
    pub x: i32,
    pub y: i32,
    #[serde(default)]
    pub maximized: bool,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct PilotSettings {
    pub mixed_port: u16,
    pub routing_mode: String, // "rule" | "global" | "direct"
    pub system_proxy_auto: bool,
    #[serde(default)]
    pub allow_lan: bool,
    #[serde(default)]
    pub tun_enabled: bool,
    #[serde(default)]
    pub dns_capture: bool,
    #[serde(default)]
    pub auto_start: bool,
    #[serde(default = "default_true")]
    pub close_to_tray: bool,
    #[serde(default)]
    pub window_bounds: Option<WindowBounds>,
    #[serde(default)]
    pub dashboard_layout: Option<Vec<String>>,
    #[serde(default)]
    pub hidden_cards: Vec<String>,
    #[serde(default)]
    pub geoip_mmdb_path: Option<String>,
    #[serde(default = "default_exit_ip_mode")]
    pub exit_ip_mode: String, // "proxy" | "direct"
    #[serde(default)]
    pub service_probe_targets: Vec<ServiceProbeTarget>,
    #[serde(default)]
    pub service_probes: Vec<ServiceProbeEntry>,
    #[serde(default)]
    pub service_probes_revision: u64,
    pub mihomo_binary_path: Option<String>,
    pub skin: String,       // "command-deck" | "flight-hud" | "classic" | "minimal"
    pub theme_mode: String, // "system" | "dark" | "light" | "oled"
    pub language: String,   // "zh-CN" | "en"
    pub delay_test_url: String,
    pub poll_interval_ms: u64,
    #[serde(default = "default_per_app_mode")]
    pub android_per_app_mode: String, // "all" | "bypass" | "only"
    #[serde(default)]
    pub android_per_app_packages: Vec<String>,
    #[serde(default)]
    pub android_ipv6_enabled: bool,
    #[serde(default)]
    pub custom_rule_overrides: Vec<String>,
    #[serde(default)]
    pub start_minimized: bool,
    #[serde(default)]
    pub privacy_mask: bool,
    #[serde(default)]
    pub tun_kill_switch: bool,
    #[serde(default = "default_true")]
    pub global_hotkeys_enabled: bool,
    #[serde(default)]
    pub update_channel_url: Option<String>,
    #[serde(default)]
    pub pilot_prefs_revision: u64,
}

impl Default for PilotSettings {
    fn default() -> Self {
        Self {
            mixed_port: 17890,
            routing_mode: "rule".into(),
            system_proxy_auto: false,
            allow_lan: false,
            tun_enabled: false,
            dns_capture: false,
            auto_start: false,
            close_to_tray: true,
            window_bounds: None,
            dashboard_layout: None,
            hidden_cards: Vec::new(),
            geoip_mmdb_path: None,
            exit_ip_mode: "proxy".into(),
            service_probe_targets: Vec::new(),
            service_probes: Vec::new(),
            service_probes_revision: 0,
            mihomo_binary_path: None,
            skin: "command-deck".into(),
            theme_mode: "dark".into(),
            language: "zh-CN".into(),
            delay_test_url: "https://www.gstatic.com/generate_204".into(),
            poll_interval_ms: 1000,
            android_per_app_mode: "all".into(),
            android_per_app_packages: Vec::new(),
            android_ipv6_enabled: false,
            custom_rule_overrides: Vec::new(),
            start_minimized: false,
            privacy_mask: false,
            tun_kill_switch: false,
            global_hotkeys_enabled: true,
            update_channel_url: None,
            pilot_prefs_revision: 0,
        }
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct PilotOverview {
    pub version: String,
    pub license: String,
    pub storage_backend: String,
    pub data_dir: String,
    pub lan_ip: Option<String>,
    pub tun_admin_available: bool,
    pub wintun_present: bool,
    pub wintun_path: Option<String>,
    pub geoip_mmdb_loaded: bool,
    pub geoip_mmdb_path: Option<String>,
    pub auto_start_enabled: bool,
    pub memory: MemorySplit,
    pub exit_ip: Option<ExitIpInfo>,
    pub service_probes: Vec<ServiceProbeResult>,
    #[serde(default)]
    pub service_probes_catalog: Vec<ServiceProbeEntry>,
    #[serde(default)]
    pub service_probes_revision: u64,
    #[serde(default)]
    pub service_probes_sync_status: String,
    pub engine: EngineStatus,
    pub system_proxy: SystemProxyStatus,
    pub settings: PilotSettings,
    pub active_profile_id: Option<Uuid>,
    pub profiles: Vec<ProfileEntry>,
    pub pending_pairings: Vec<PendingPairingSummary>,
    pub telemetry: TelemetrySnapshot,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct PendingPairingSummary {
    pub pending_id: Uuid,
    pub hub_id: Uuid,
    pub hub_origin: String,
    pub hub_key_fingerprint: String,
    pub device_key_fingerprint: String,
    pub comparison_code: String,
    pub scope_count: usize,
    pub expires_at: i64,
}

impl From<&PendingPairing> for PendingPairingSummary {
    fn from(p: &PendingPairing) -> Self {
        Self {
            pending_id: p.pending_id,
            hub_id: p.hub_id,
            hub_origin: p.hub_origin.clone(),
            hub_key_fingerprint: p.hub_key_fingerprint.clone(),
            device_key_fingerprint: p.device_key_fingerprint.clone(),
            comparison_code: p.comparison_code.clone(),
            scope_count: p.scope.len(),
            expires_at: p.expires_at,
        }
    }
}

struct CoreState {
    store: PrivateStore,
    settings: PilotSettings,
    profiles: Vec<ProfileEntry>,
    pending_pairings: BTreeMap<Uuid, PendingPairing>,
    engine: MihomoEngine,
    system_proxy: SystemProxyGuard,
    telemetry: TelemetryCollector,
    ledger: ledger::TrafficLedger,
    geo_resolver: geoip::GeoIpResolver,
    dns_stream_task: Option<tokio::task::JoinHandle<()>>,
    lan_ip: Option<String>,
    last_lan_check_ts: i64,
    tun_admin_available: bool,
    last_core_memory_bytes: u64,
    exit_ip: Option<ExitIpInfo>,
    service_probes: Vec<ServiceProbeResult>,
    service_probes_sync_status: String,
    mobile_tun_fd: Option<(i32, u32)>,
}

#[derive(Clone)]
pub struct PilotCore {
    inner: Arc<Mutex<CoreState>>,
}

impl PilotCore {
    pub fn open(data_dir: Option<PathBuf>) -> Result<Self> {
        let dir = data_dir.unwrap_or_else(PrivateStore::default_data_dir);
        let store = PrivateStore::open(dir.clone())?;
        let mut settings: PilotSettings = store.read_json(SETTINGS_FILE)?.unwrap_or_default();
        let mut profiles: Vec<ProfileEntry> = store.read_json(PROFILES_FILE)?.unwrap_or_default();
        // Backfill rule_count on profiles saved prior to 0.1.0-alpha.2
        for p in &mut profiles {
            if p.rule_count == 0
                && let Ok(raw) = std::fs::read_to_string(store.root().join(&p.yaml_file))
                && let Ok(summary) = profiles::inspect_mihomo_yaml(&raw)
            {
                p.rule_count = summary.rule_count;
            }
        }
        let mihomo_bin = settings.mihomo_binary_path.as_deref().map(PathBuf::from);
        let runtime_dir = dir.join("runtime");
        let mut engine = MihomoEngine::new(runtime_dir.clone(), mihomo_bin, settings.mixed_port);
        engine.set_allow_lan_flag(settings.allow_lan);
        let lan_ip = network::detect_lan_ipv4();
        let tun_admin_available = network::is_process_elevated();
        if settings.tun_enabled && !tun_admin_available {
            settings.tun_enabled = false;
        }
        let geo_resolver = geoip::GeoIpResolver::open(
            &dir,
            settings
                .geoip_mmdb_path
                .as_deref()
                .map(PathBuf::from)
                .as_deref(),
        );
        let wintun_found = network::locate_wintun_dll(&runtime_dir);
        let mut telemetry = TelemetryCollector::new();
        telemetry.push_log(
            now_unix(),
            "info",
            "pilot-core",
            format!(
                "Initialized FTL Nav Pilot v{} (storage={}, lan_ip={}, tun_admin={}, wintun={}, mmdb={})",
                env!("CARGO_PKG_VERSION"),
                PrivateStore::protection_backend(),
                lan_ip.as_deref().unwrap_or("none"),
                tun_admin_available,
                wintun_found.is_some(),
                geo_resolver.is_mmdb_loaded()
            ),
        );

        let ledger = ledger::TrafficLedger::open(&store);
        Ok(Self {
            inner: Arc::new(Mutex::new(CoreState {
                store,
                settings,
                profiles,
                pending_pairings: BTreeMap::new(),
                engine,
                system_proxy: SystemProxyGuard::new(),
                telemetry,
                ledger,
                geo_resolver,
                dns_stream_task: None,
                lan_ip,
                last_lan_check_ts: now_unix(),
                tun_admin_available,
                last_core_memory_bytes: 0,
                exit_ip: None,
                service_probes: Vec::new(),
                service_probes_sync_status: "local_default".into(),
                mobile_tun_fd: None,
            })),
        })
    }

    pub async fn overview(&self) -> PilotOverview {
        let st = self.inner.lock().await;
        let active_profile_id = st.profiles.iter().find(|p| p.active).map(|p| p.id);
        let app_bytes = network::read_app_memory_bytes();
        let eng_status = st.engine.status();
        let core_bytes = if eng_status.state == EngineState::Running {
            eng_status
                .pid
                .and_then(network::read_process_memory_bytes)
                .unwrap_or(st.last_core_memory_bytes)
        } else {
            0
        };
        let runtime_dir = st.store.root().join("runtime");
        let wintun = network::locate_wintun_dll(&runtime_dir);
        let paired_origin = st
            .profiles
            .iter()
            .find(|p| p.active)
            .or_else(|| st.profiles.first())
            .and_then(|p| p.paired_hub.as_ref())
            .map(|h| h.hub_origin.as_str());
        let catalog = if !st.settings.service_probes.is_empty() {
            st.settings.service_probes.clone()
        } else {
            network::default_service_probes_catalog(paired_origin)
        };
        PilotOverview {
            version: env!("CARGO_PKG_VERSION").into(),
            license: "GPL-3.0-only".into(),
            storage_backend: PrivateStore::protection_backend().into(),
            data_dir: st.store.root().to_string_lossy().into_owned(),
            lan_ip: st.lan_ip.clone().or_else(network::detect_lan_ipv4),
            tun_admin_available: st.tun_admin_available,
            wintun_present: wintun.is_some(),
            wintun_path: wintun.map(|p| p.to_string_lossy().into_owned()),
            geoip_mmdb_loaded: st.geo_resolver.is_mmdb_loaded(),
            geoip_mmdb_path: st.geo_resolver.mmdb_path_string(),
            auto_start_enabled: if system_proxy::SystemProxyGuard::is_guard_disabled() {
                st.settings.auto_start
            } else {
                network::get_auto_start_enabled()
            },
            memory: MemorySplit {
                app_bytes,
                core_bytes,
                total_bytes: app_bytes.saturating_add(core_bytes),
            },
            exit_ip: st.exit_ip.clone(),
            service_probes: st.service_probes.clone(),
            service_probes_catalog: catalog,
            service_probes_revision: st.settings.service_probes_revision,
            service_probes_sync_status: st.service_probes_sync_status.clone(),
            engine: st.engine.status(),
            system_proxy: st.system_proxy.status(),
            settings: st.settings.clone(),
            active_profile_id,
            profiles: st.profiles.clone(),
            pending_pairings: st
                .pending_pairings
                .values()
                .map(PendingPairingSummary::from)
                .collect(),
            telemetry: st.telemetry.snapshot(),
        }
    }

    pub async fn logs(&self) -> Vec<LogEntry> {
        self.inner.lock().await.telemetry.logs()
    }

    pub async fn clear_logs(&self) {
        self.inner.lock().await.telemetry.clear_logs();
    }

    pub async fn update_settings(&self, next: PilotSettings) -> Result<PilotSettings> {
        ensure!(
            next.mixed_port >= 1024,
            "mixed_port must be an unprivileged port >= 1024"
        );
        ensure!(
            matches!(next.routing_mode.as_str(), "rule" | "global" | "direct"),
            "routing_mode must be rule, global, or direct"
        );
        let (dns_changed, tun_changed) = {
            let mut st = self.inner.lock().await;
            let mode_changed = st.settings.routing_mode != next.routing_mode;
            let lan_changed = st.settings.allow_lan != next.allow_lan;
            let dns_changed = st.settings.dns_capture != next.dns_capture;
            let tun_changed = st.settings.tun_enabled != next.tun_enabled;
            let mmdb_changed = st.settings.geoip_mmdb_path != next.geoip_mmdb_path;
            let auto_start_changed = st.settings.auto_start != next.auto_start;

            if next.tun_enabled && !st.tun_admin_available {
                bail!(
                    "虚拟网卡 TUN 需要管理员权限，请点击「UAC 提权启用」/ TUN requires administrator privileges"
                );
            }
            if auto_start_changed {
                let _ = network::set_auto_start_enabled(next.auto_start)?;
            }

            st.settings = next.clone();
            st.engine
                .set_binary_path(next.mihomo_binary_path.as_deref().map(PathBuf::from));
            st.engine.set_mixed_port(next.mixed_port);
            st.engine.set_allow_lan_flag(next.allow_lan);
            if mmdb_changed {
                let root = st.store.root().to_path_buf();
                st.geo_resolver = geoip::GeoIpResolver::open(
                    &root,
                    next.geoip_mmdb_path
                        .as_deref()
                        .map(PathBuf::from)
                        .as_deref(),
                );
            }
            st.store.write_json(SETTINGS_FILE, &st.settings)?;

            if st.engine.status().state == EngineState::Running {
                if mode_changed {
                    st.engine.set_mode(&next.routing_mode).await?;
                }
                if lan_changed {
                    st.engine.set_allow_lan(next.allow_lan).await?;
                }
                if dns_changed {
                    st.engine
                        .set_log_level(if next.dns_capture { "debug" } else { "info" })
                        .await?;
                }
            }
            st.telemetry.push_log(
                now_unix(),
                "info",
                "settings",
                format!(
                    "Updated settings (mode={}, port={}, allow_lan={}, tun={}, dns_capture={}, skin={})",
                    next.routing_mode,
                    next.mixed_port,
                    next.allow_lan,
                    next.tun_enabled,
                    next.dns_capture,
                    next.skin
                ),
            );
            (dns_changed, tun_changed)
        };

        if tun_changed {
            let _ = self.reload_active_profile().await;
        }
        if dns_changed {
            self.sync_dns_log_stream().await;
        }
        Ok(next)
    }

    pub async fn set_routing_mode(&self, mode: &str) -> Result<PilotSettings> {
        let mut settings = self.inner.lock().await.settings.clone();
        settings.routing_mode = mode.to_string();
        self.update_settings(settings).await
    }

    pub async fn set_allow_lan(&self, allow_lan: bool) -> Result<PilotSettings> {
        let mut settings = self.inner.lock().await.settings.clone();
        settings.allow_lan = allow_lan;
        self.update_settings(settings).await
    }

    pub async fn set_auto_start(&self, enabled: bool) -> Result<PilotSettings> {
        let mut settings = self.inner.lock().await.settings.clone();
        settings.auto_start = enabled;
        self.update_settings(settings).await
    }

    pub async fn set_tun(&self, enabled: bool) -> Result<PilotSettings> {
        {
            let st = self.inner.lock().await;
            if enabled && !st.tun_admin_available {
                bail!(
                    "虚拟网卡 TUN 需要管理员权限，请点击「UAC 提权启用」/ TUN requires administrator elevation"
                );
            }
            if enabled && cfg!(windows) {
                let runtime_dir = st.store.root().join("runtime");
                if network::ensure_wintun_in_runtime(&runtime_dir).is_none() {
                    bail!(
                        "未找到 wintun.dll，请将 wintun.dll 放置在程序 sidecars/ 目录 / wintun.dll not found"
                    );
                }
            }
        }
        let mut settings = self.inner.lock().await.settings.clone();
        settings.tun_enabled = enabled;
        self.update_settings(settings).await
    }

    pub async fn set_dns_capture(&self, enabled: bool) -> Result<PilotSettings> {
        let mut settings = self.inner.lock().await.settings.clone();
        settings.dns_capture = enabled;
        self.update_settings(settings).await
    }

    /// Starts or cancels the lightweight on-demand Mihomo `/logs?level=debug` DNS stream task.
    /// Zero idle overhead when `dns_capture == false` or engine is stopped.
    pub async fn sync_dns_log_stream(&self) {
        let auth = {
            let mut st = self.inner.lock().await;
            if let Some(handle) = st.dns_stream_task.take() {
                handle.abort();
            }
            if st.settings.dns_capture {
                st.engine.controller_auth_info()
            } else {
                None
            }
        };

        let Some((port, secret)) = auth else {
            return;
        };

        let inner = self.inner.clone();
        let handle = tokio::spawn(async move {
            let Ok(client) = reqwest::Client::builder().no_proxy().build() else {
                return;
            };
            let url = format!("http://127.0.0.1:{port}/logs?level=debug");
            let Ok(mut resp) = client.get(&url).bearer_auth(&secret).send().await else {
                return;
            };
            if !resp.status().is_success() {
                return;
            }
            let mut buf: Vec<u8> = Vec::with_capacity(2048);
            while let Ok(Some(chunk)) = resp.chunk().await {
                buf.extend_from_slice(&chunk);
                while let Some(pos) = buf.iter().position(|&b| b == b'\n') {
                    let line_bytes: Vec<u8> = buf.drain(..=pos).collect();
                    if let Ok(line) = std::str::from_utf8(&line_bytes)
                        && let Ok(v) = serde_json::from_str::<serde_json::Value>(line.trim())
                        && let Some(payload) = v.get("payload").and_then(serde_json::Value::as_str)
                    {
                        let mut st = inner.lock().await;
                        st.telemetry.ingest_mihomo_log_line(now_unix(), payload);
                    }
                }
                if buf.len() > 32_768 {
                    buf.clear();
                }
            }
        });

        let mut st = self.inner.lock().await;
        st.dns_stream_task = Some(handle);
    }

    pub async fn refresh_exit_ip(&self, mode_override: Option<String>) -> Result<ExitIpInfo> {
        let (proxy_port, mode) = {
            let mut st = self.inner.lock().await;
            let mode = mode_override
                .filter(|m| m == "proxy" || m == "direct")
                .unwrap_or_else(|| st.settings.exit_ip_mode.clone());
            if st.settings.exit_ip_mode != mode {
                st.settings.exit_ip_mode = mode.clone();
                let _ = st.store.write_json(SETTINGS_FILE, &st.settings);
            }
            let running = st.engine.status().state == EngineState::Running;
            let port = if mode == "proxy" && running {
                Some(st.settings.mixed_port)
            } else {
                None
            };
            (port, mode)
        };

        let info = network::probe_exit_ip(proxy_port, &mode).await;
        let mut st = self.inner.lock().await;
        if info.mode == "direct"
            && let Some(origin) = st.geo_resolver.origin_from_direct_exit(
                info.ip.as_deref(),
                info.country_code.as_deref(),
                info.city.as_deref(),
            )
        {
            st.telemetry.set_client_origin(origin);
        }
        st.exit_ip = Some(info.clone());
        Ok(info)
    }

    pub async fn refresh_service_probes(&self) -> Result<Vec<ServiceProbeResult>> {
        let (proxy_port, targets, exit_ip, exit_country) = {
            let st = self.inner.lock().await;
            let running = st.engine.status().state == EngineState::Running;
            let port = if running {
                Some(st.settings.mixed_port)
            } else {
                None
            };
            let paired_origin = st
                .profiles
                .iter()
                .find(|p| p.active)
                .or_else(|| st.profiles.first())
                .and_then(|p| p.paired_hub.as_ref())
                .map(|h| h.hub_origin.as_str());
            let targets = if !st.settings.service_probes.is_empty() {
                st.settings.service_probes.clone()
            } else {
                network::default_service_probes_catalog(paired_origin)
            };
            let ip = st.exit_ip.as_ref().and_then(|e| e.ip.clone());
            let cc = st.exit_ip.as_ref().and_then(|e| e.country_code.clone());
            (port, targets, ip, cc)
        };

        let results =
            network::probe_services_catalog(proxy_port, &targets, exit_ip, exit_country).await;
        let mut st = self.inner.lock().await;
        st.service_probes = results.clone();
        Ok(results)
    }

    pub async fn probe_single_service(&self, id: &str) -> Result<ServiceProbeResult> {
        let (proxy_port, target, exit_ip, exit_country) = {
            let st = self.inner.lock().await;
            let running = st.engine.status().state == EngineState::Running;
            let port = if running {
                Some(st.settings.mixed_port)
            } else {
                None
            };
            let paired_origin = st
                .profiles
                .iter()
                .find(|p| p.active)
                .or_else(|| st.profiles.first())
                .and_then(|p| p.paired_hub.as_ref())
                .map(|h| h.hub_origin.as_str());
            let catalog = if !st.settings.service_probes.is_empty() {
                st.settings.service_probes.clone()
            } else {
                network::default_service_probes_catalog(paired_origin)
            };
            let found = catalog
                .into_iter()
                .find(|e| e.id == id)
                .ok_or_else(|| anyhow!("unknown service probe '{id}'"))?;
            let ip = st.exit_ip.as_ref().and_then(|e| e.ip.clone());
            let cc = st.exit_ip.as_ref().and_then(|e| e.country_code.clone());
            (port, found, ip, cc)
        };

        let res = network::probe_single_service(proxy_port, &target, exit_ip, exit_country).await;
        let mut st = self.inner.lock().await;
        if let Some(existing) = st.service_probes.iter_mut().find(|r| r.id == res.id) {
            *existing = res.clone();
        } else {
            st.service_probes.push(res.clone());
        }
        Ok(res)
    }

    pub async fn save_service_probes(
        &self,
        entries: Vec<ServiceProbeEntry>,
    ) -> Result<(Vec<ServiceProbeEntry>, u64, String)> {
        validate_service_probes(&entries).map_err(|_| {
            anyhow!("invalid service probes (max 64 unique entries, https:// URLs)")
        })?;
        let normalized: Vec<ServiceProbeEntry> = entries
            .into_iter()
            .map(|e| ServiceProbeEntry {
                id: e.id.trim().to_string(),
                name: e.name.trim().to_string(),
                url: e.url.trim().to_string(),
                icon_key: e
                    .icon_key
                    .map(|s| s.trim().to_string())
                    .filter(|s| !s.is_empty()),
                pinned: e.pinned,
                enabled: e.enabled,
            })
            .collect();

        let (store, paired_hub_opt) = {
            let mut st = self.inner.lock().await;
            st.settings.service_probes = normalized.clone();
            st.settings.service_probes_revision =
                st.settings.service_probes_revision.saturating_add(1).max(1);
            st.service_probes_sync_status = "local_saved".into();
            st.store.write_json(SETTINGS_FILE, &st.settings)?;
            let hub = st
                .profiles
                .iter()
                .find(|p| p.active)
                .or_else(|| st.profiles.first())
                .and_then(|p| p.paired_hub.clone());
            (st.store.clone(), hub)
        };

        if let Some(record) = paired_hub_opt {
            match pairing::push_service_probes_to_hub(&store, &record, normalized.clone()).await {
                Ok((synced, rev)) => {
                    let mut st = self.inner.lock().await;
                    if !synced.is_empty() {
                        st.settings.service_probes = synced.clone();
                    }
                    st.settings.service_probes_revision = rev;
                    st.service_probes_sync_status = format!("synced_hub_rev_{rev}");
                    st.store.write_json(SETTINGS_FILE, &st.settings)?;
                    return Ok((
                        st.settings.service_probes.clone(),
                        rev,
                        st.service_probes_sync_status.clone(),
                    ));
                }
                Err(err) => {
                    let mut st = self.inner.lock().await;
                    st.service_probes_sync_status = format!("local_only_hub_err: {err}");
                    let rev = st.settings.service_probes_revision;
                    return Ok((
                        st.settings.service_probes.clone(),
                        rev,
                        st.service_probes_sync_status.clone(),
                    ));
                }
            }
        }

        let st = self.inner.lock().await;
        Ok((
            if st.settings.service_probes.is_empty() {
                network::default_service_probes_catalog(None)
            } else {
                st.settings.service_probes.clone()
            },
            st.settings.service_probes_revision,
            st.service_probes_sync_status.clone(),
        ))
    }

    pub async fn reset_service_probes(&self) -> Result<(Vec<ServiceProbeEntry>, u64, String)> {
        let defaults = network::default_service_probes_catalog(None);
        self.save_service_probes(defaults).await
    }

    pub async fn save_window_bounds(&self, bounds: WindowBounds) -> Result<()> {
        let mut st = self.inner.lock().await;
        st.settings.window_bounds = Some(bounds);
        st.store.write_json(SETTINGS_FILE, &st.settings)?;
        Ok(())
    }

    pub async fn batch_test_group_delays(
        &self,
        group_name: String,
    ) -> Result<BTreeMap<String, Option<u32>>> {
        let (targets, test_url) = {
            let st = self.inner.lock().await;
            let proxies = st.engine.list_proxies().await?;
            let group = proxies
                .into_iter()
                .find(|p| p.name == group_name)
                .ok_or_else(|| anyhow!("unknown proxy group '{group_name}'"))?;
            let candidates: Vec<String> = group
                .all
                .into_iter()
                .filter(|n| !n.eq_ignore_ascii_case("DIRECT") && !n.eq_ignore_ascii_case("REJECT"))
                .collect();
            (candidates, st.settings.delay_test_url.clone())
        };

        let mut results = BTreeMap::new();
        for name in targets {
            let res = {
                let st = self.inner.lock().await;
                st.engine.test_delay(&name, &test_url, 4000).await.ok()
            };
            results.insert(name, res);
        }
        Ok(results)
    }

    // ---- Native Pairing v1 (009-A + 009-B) ----

    pub async fn begin_native_pairing(
        &self,
        input: &str,
        explicit_hub_verify_key: Option<&str>,
        net_opts: PairingNetworkOptions,
    ) -> Result<PendingPairingSummary> {
        let store = self.inner.lock().await.store.clone();
        let pending =
            pairing::begin_pairing(&store, input, explicit_hub_verify_key, net_opts).await?;
        let summary = PendingPairingSummary::from(&pending);
        let mut st = self.inner.lock().await;
        st.telemetry.push_log(
            now_unix(),
            "info",
            "pairing",
            format!(
                "Started Native Pairing v1 with {} (code={}, hub_fp={})",
                pending.hub_origin, pending.comparison_code, pending.hub_key_fingerprint
            ),
        );
        st.pending_pairings.insert(pending.pending_id, pending);
        Ok(summary)
    }

    pub async fn finish_native_pairing(
        &self,
        pending_id: Uuid,
        label: Option<String>,
    ) -> Result<ProfileEntry> {
        let (store, pending) = {
            let st = self.inner.lock().await;
            let p = st
                .pending_pairings
                .get(&pending_id)
                .cloned()
                .ok_or_else(|| anyhow!("unknown pending pairing {pending_id}"))?;
            (st.store.clone(), p)
        };

        let mut record = pairing::finish_pairing(&store, &pending, label).await?;

        // Immediately sync revision 1 so the paired profile has a verified Mihomo YAML ready!
        let (bundle, session) = pairing::sync_paired_hub(&store, &record).await?;
        let summary = profiles::inspect_mihomo_yaml(&bundle.yaml)?;
        record.known_revision = bundle.revision.revision;
        record.reapprove_at = Some(bundle.reapprove_at);
        record.last_synced_at = Some(now_unix());
        record.last_routing_mode = bundle.routing_mode.clone();
        record.last_group_naming_preset = bundle.group_naming_preset.clone();
        record.subscription_id = bundle.subscription_id;

        let profile_id = record.profile_id;
        let yaml_file = format!("profiles/{profile_id}.yaml");
        store.write_atomic(&yaml_file, bundle.yaml.as_bytes())?;

        // Report applied to Hub (best effort after local atomic write).
        let _ = pairing::report_revision_outcome(
            &store,
            &record,
            session.session_id,
            bundle.revision.revision,
            ReportOutcome::Applied,
        )
        .await;

        let mut st = self.inner.lock().await;
        st.pending_pairings.remove(&pending_id);
        if !bundle.service_probes.is_empty()
            && (st.settings.service_probes.is_empty()
                || bundle.service_probes_revision >= st.settings.service_probes_revision)
        {
            st.settings.service_probes = bundle.service_probes;
            st.settings.service_probes_revision = bundle.service_probes_revision;
            st.service_probes_sync_status =
                format!("synced_hub_rev_{}", bundle.service_probes_revision);
            let _ = st.store.write_json(SETTINGS_FILE, &st.settings);
        }
        let make_active = st.profiles.is_empty();
        let entry = ProfileEntry {
            id: profile_id,
            name: record.label.clone(),
            kind: ProfileKind::PairedHub,
            active: make_active,
            created_at: now_unix(),
            updated_at: now_unix(),
            source_url_sealed: None,
            paired_hub: Some(record),
            routing_mode: bundle.routing_mode,
            group_naming_preset: bundle.group_naming_preset,
            proxy_count: summary.proxy_names.len(),
            group_count: summary.group_names.len(),
            rule_count: summary.rule_count,
            revision: bundle.revision.revision,
            logical_slot_selections: BTreeMap::new(),
            yaml_file,
        };
        st.profiles.push(entry.clone());
        st.store.write_json(PROFILES_FILE, &st.profiles)?;
        st.telemetry.push_log(
            now_unix(),
            "info",
            "pairing",
            format!(
                "Completed Native Pairing v1 for '{}' (rev #{}, {} proxies)",
                entry.name, entry.revision, entry.proxy_count
            ),
        );
        Ok(entry)
    }

    pub async fn cancel_pending_pairing(&self, pending_id: Uuid) {
        self.inner.lock().await.pending_pairings.remove(&pending_id);
    }

    // ---- Standard Clash HTTPS / Local YAML / Direct URI Imports ----

    pub async fn import_local_yaml(&self, name: String, yaml_text: String) -> Result<ProfileEntry> {
        let clean_name = name.trim();
        ensure!(!clean_name.is_empty(), "profile name is required");
        let summary = profiles::inspect_mihomo_yaml(&yaml_text)?;
        let id = Uuid::new_v4();
        let yaml_file = format!("profiles/{id}.yaml");
        let mut st = self.inner.lock().await;
        st.store.write_atomic(&yaml_file, yaml_text.as_bytes())?;
        let make_active = st.profiles.is_empty();
        let entry = ProfileEntry {
            id,
            name: clean_name.to_string(),
            kind: ProfileKind::LocalYaml,
            active: make_active,
            created_at: now_unix(),
            updated_at: now_unix(),
            source_url_sealed: None,
            paired_hub: None,
            routing_mode: None,
            group_naming_preset: None,
            proxy_count: summary.proxy_names.len(),
            group_count: summary.group_names.len(),
            rule_count: summary.rule_count,
            revision: 1,
            logical_slot_selections: BTreeMap::new(),
            yaml_file,
        };
        st.profiles.push(entry.clone());
        st.store.write_json(PROFILES_FILE, &st.profiles)?;
        st.telemetry.push_log(
            now_unix(),
            "info",
            "profiles",
            format!(
                "Imported local YAML profile '{}' ({} proxies)",
                entry.name, entry.proxy_count
            ),
        );
        Ok(entry)
    }

    pub async fn import_direct_uris(&self, name: String, uris: String) -> Result<ProfileEntry> {
        let clean_name = name.trim();
        ensure!(!clean_name.is_empty(), "profile name is required");
        let yaml_text = profiles::parse_direct_uris_to_yaml(&uris, clean_name)?;
        let summary = profiles::inspect_mihomo_yaml(&yaml_text)?;
        let id = Uuid::new_v4();
        let yaml_file = format!("profiles/{id}.yaml");
        let mut st = self.inner.lock().await;
        st.store.write_atomic(&yaml_file, yaml_text.as_bytes())?;
        let make_active = st.profiles.is_empty();
        let entry = ProfileEntry {
            id,
            name: clean_name.to_string(),
            kind: ProfileKind::DirectUri,
            active: make_active,
            created_at: now_unix(),
            updated_at: now_unix(),
            source_url_sealed: None,
            paired_hub: None,
            routing_mode: None,
            group_naming_preset: None,
            proxy_count: summary.proxy_names.len(),
            group_count: summary.group_names.len(),
            rule_count: summary.rule_count,
            revision: 1,
            logical_slot_selections: BTreeMap::new(),
            yaml_file,
        };
        st.profiles.push(entry.clone());
        st.store.write_json(PROFILES_FILE, &st.profiles)?;
        st.telemetry.push_log(
            now_unix(),
            "info",
            "profiles",
            format!(
                "Imported direct URI profile '{}' ({} proxies)",
                entry.name, entry.proxy_count
            ),
        );
        Ok(entry)
    }

    pub async fn import_clash_subscription_url(
        &self,
        name: String,
        url: String,
        net_opts: PairingNetworkOptions,
    ) -> Result<ProfileEntry> {
        let clean_name = name.trim();
        let clean_url = url.trim();
        ensure!(!clean_name.is_empty(), "profile name is required");
        ensure!(
            clean_url.starts_with("https://") || clean_url.starts_with("http://127.0.0.1"),
            "subscription URL must use HTTPS (or loopback for local test)"
        );
        let client = pairing::build_http_client(&net_opts)?;
        let resp = client
            .get(clean_url)
            .header("User-Agent", "FTLNav-Pilot/0.1.0 clash-verge")
            .send()
            .await
            .context("fetch Clash subscription URL")?;
        if !resp.status().is_success() {
            bail!("subscription URL returned HTTP {}", resp.status());
        }
        let routing_mode = resp
            .headers()
            .get("x-ftlnav-routing-mode")
            .and_then(|v| v.to_str().ok())
            .map(ToOwned::to_owned);
        let preset = resp
            .headers()
            .get("x-ftlnav-naming-preset")
            .and_then(|v| v.to_str().ok())
            .map(ToOwned::to_owned);
        let yaml_text = resp.text().await?;
        let summary = profiles::inspect_mihomo_yaml(&yaml_text)?;
        let id = Uuid::new_v4();
        let yaml_file = format!("profiles/{id}.yaml");
        let url_file = format!("profiles/{id}.url.sealed");
        let mut st = self.inner.lock().await;
        st.store.write_atomic(&yaml_file, yaml_text.as_bytes())?;
        st.store.write_sealed(&url_file, clean_url.as_bytes())?;
        let make_active = st.profiles.is_empty();
        let entry = ProfileEntry {
            id,
            name: clean_name.to_string(),
            kind: ProfileKind::ClashSubscriptionUrl,
            active: make_active,
            created_at: now_unix(),
            updated_at: now_unix(),
            source_url_sealed: Some(url_file),
            paired_hub: None,
            routing_mode,
            group_naming_preset: preset,
            proxy_count: summary.proxy_names.len(),
            group_count: summary.group_names.len(),
            rule_count: summary.rule_count,
            revision: 1,
            logical_slot_selections: BTreeMap::new(),
            yaml_file,
        };
        st.profiles.push(entry.clone());
        st.store.write_json(PROFILES_FILE, &st.profiles)?;
        st.telemetry.push_log(
            now_unix(),
            "info",
            "profiles",
            format!(
                "Imported Clash HTTPS profile '{}' ({} proxies)",
                entry.name, entry.proxy_count
            ),
        );
        Ok(entry)
    }

    /// Refreshes a profile (Native Pairing v1 verified revision OR sealed Clash HTTPS URL),
    /// atomically updates the YAML, and if it is the active running profile, hot-reloads Mihomo
    /// while preserving all user logical slot selections!
    pub async fn sync_profile(&self, profile_id: Uuid) -> Result<ProfileEntry> {
        let (store, entry_snapshot) = {
            let st = self.inner.lock().await;
            let p = st
                .profiles
                .iter()
                .find(|p| p.id == profile_id)
                .cloned()
                .ok_or_else(|| anyhow!("unknown profile {profile_id}"))?;
            (st.store.clone(), p)
        };

        let (
            new_yaml,
            new_rev,
            new_mode,
            new_preset,
            new_reapprove,
            synced_probes,
            synced_probes_rev,
            fleet_obs_auth,
            fleet_obs_exp,
            report_ctx,
        ) = match entry_snapshot.kind {
            ProfileKind::PairedHub => {
                let record = entry_snapshot
                    .paired_hub
                    .clone()
                    .ok_or_else(|| anyhow!("missing paired Hub record"))?;
                let (bundle, session) = pairing::sync_paired_hub(&store, &record).await?;
                (
                    bundle.yaml,
                    bundle.revision.revision,
                    bundle.routing_mode,
                    bundle.group_naming_preset,
                    Some(bundle.reapprove_at),
                    bundle.service_probes,
                    bundle.service_probes_revision,
                    bundle.fleet_observe_authorized,
                    bundle.fleet_observe_expires_at,
                    Some((record, session.session_id)),
                )
            }
            ProfileKind::ClashSubscriptionUrl => {
                let url_file = entry_snapshot
                    .source_url_sealed
                    .as_deref()
                    .ok_or_else(|| anyhow!("missing sealed subscription URL"))?;
                let url_bytes = store
                    .read_sealed(url_file)?
                    .ok_or_else(|| anyhow!("could not unseal subscription URL"))?;
                let url = String::from_utf8(url_bytes)?;
                let client = pairing::build_http_client(&PairingNetworkOptions::default())?;
                let resp = client.get(&url).send().await?;
                if !resp.status().is_success() {
                    bail!("subscription refresh failed: HTTP {}", resp.status());
                }
                let mode = resp
                    .headers()
                    .get("x-ftlnav-routing-mode")
                    .and_then(|v| v.to_str().ok())
                    .map(ToOwned::to_owned);
                let preset = resp
                    .headers()
                    .get("x-ftlnav-naming-preset")
                    .and_then(|v| v.to_str().ok())
                    .map(ToOwned::to_owned);
                let yaml = resp.text().await?;
                (
                    yaml,
                    entry_snapshot.revision + 1,
                    mode,
                    preset,
                    None,
                    Vec::new(),
                    0,
                    false,
                    None,
                    None,
                )
            }
            ProfileKind::LocalYaml | ProfileKind::DirectUri => {
                bail!("local YAML and direct URI profiles do not have a remote upstream");
            }
        };

        let summary = profiles::inspect_mihomo_yaml(&new_yaml)?;
        store.write_atomic(&entry_snapshot.yaml_file, new_yaml.as_bytes())?;

        let (updated_entry, should_reload) = {
            let mut st = self.inner.lock().await;
            if !synced_probes.is_empty() && synced_probes_rev >= st.settings.service_probes_revision
            {
                st.settings.service_probes = synced_probes;
                st.settings.service_probes_revision = synced_probes_rev;
                st.service_probes_sync_status = format!("synced_hub_rev_{synced_probes_rev}");
                let _ = st.store.write_json(SETTINGS_FILE, &st.settings);
            }
            let is_running = st.engine.status().state == EngineState::Running;
            let slot_selections = {
                let p = st
                    .profiles
                    .iter_mut()
                    .find(|p| p.id == profile_id)
                    .ok_or_else(|| anyhow!("profile vanished"))?;
                p.updated_at = now_unix();
                p.revision = new_rev;
                p.routing_mode = new_mode.clone();
                p.group_naming_preset = new_preset.clone();
                p.proxy_count = summary.proxy_names.len();
                p.group_count = summary.group_names.len();
                p.rule_count = summary.rule_count;
                if let Some(hub) = p.paired_hub.as_mut() {
                    hub.known_revision = new_rev;
                    hub.last_synced_at = Some(now_unix());
                    hub.last_routing_mode = new_mode;
                    hub.last_group_naming_preset = new_preset;
                    hub.fleet_observe_authorized = fleet_obs_auth;
                    hub.fleet_observe_expires_at = fleet_obs_exp;
                    if let Some(ra) = new_reapprove {
                        hub.reapprove_at = Some(ra);
                    }
                }
                (p.clone(), p.active && is_running)
            };
            st.store.write_json(PROFILES_FILE, &st.profiles)?;
            slot_selections
        };

        if should_reload {
            self.reload_active_profile().await?;
        }

        if let Some((record, session_id)) = report_ctx {
            let _ = pairing::report_revision_outcome(
                &store,
                &record,
                session_id,
                new_rev,
                ReportOutcome::Applied,
            )
            .await;
        }

        Ok(updated_entry)
    }

    pub async fn activate_profile(&self, profile_id: Uuid) -> Result<ProfileEntry> {
        let mut found = None;
        let should_reload;
        {
            let mut st = self.inner.lock().await;
            for p in &mut st.profiles {
                if p.id == profile_id {
                    p.active = true;
                    found = Some(p.clone());
                } else {
                    p.active = false;
                }
            }
            let entry = found
                .clone()
                .ok_or_else(|| anyhow!("unknown profile {profile_id}"))?;
            st.store.write_json(PROFILES_FILE, &st.profiles)?;
            should_reload = st.engine.status().state == EngineState::Running;
            st.telemetry.push_log(
                now_unix(),
                "info",
                "profiles",
                format!("Activated profile '{}'", entry.name),
            );
        }
        if should_reload {
            self.reload_active_profile().await?;
        }
        Ok(found.unwrap())
    }

    pub async fn delete_profile(&self, profile_id: Uuid) -> Result<()> {
        let mut st = self.inner.lock().await;
        let idx = st
            .profiles
            .iter()
            .position(|p| p.id == profile_id)
            .ok_or_else(|| anyhow!("unknown profile {profile_id}"))?;
        let removed = st.profiles.remove(idx);
        let _ = std::fs::remove_file(st.store.root().join(&removed.yaml_file));
        if let Some(url_file) = &removed.source_url_sealed {
            let _ = std::fs::remove_file(st.store.root().join(url_file));
        }
        if removed.active
            && let Some(first) = st.profiles.first_mut()
        {
            first.active = true;
        }
        st.store.write_json(PROFILES_FILE, &st.profiles)?;
        Ok(())
    }

    // ---- Engine Lifecycle & Proxy Selection ----

    pub async fn set_runtime_mihomo_binary(&self, path: PathBuf) {
        let mut st = self.inner.lock().await;
        st.engine.set_binary_path(Some(path.clone()));
        if st.settings.mihomo_binary_path.is_none() {
            st.settings.mihomo_binary_path = Some(path.to_string_lossy().into_owned());
        }
    }

    pub async fn attach_mobile_tun_fd(&self, fd: i32, mtu: u32) -> Result<()> {
        ensure!(fd >= 0, "invalid mobile tun fd: {fd}");
        let mut st = self.inner.lock().await;
        st.mobile_tun_fd = Some((fd, mtu));
        Ok(())
    }

    pub async fn detach_mobile_tun_fd(&self) {
        let mut st = self.inner.lock().await;
        st.mobile_tun_fd = None;
    }

    pub async fn mobile_tun_status(&self) -> Option<(i32, u32)> {
        self.inner.lock().await.mobile_tun_fd
    }

    pub async fn start_engine(&self) -> Result<EngineStatus> {
        let (runtime_yaml, preserved, ctrl_port, ctrl_secret, auto_sys_proxy, mixed_port, mobile_fd) = {
            let st = self.inner.lock().await;
            let active = st
                .profiles
                .iter()
                .find(|p| p.active)
                .or_else(|| st.profiles.first())
                .ok_or_else(|| {
                    anyhow!("no profile available; pair with a Hub or import a profile first")
                })?;
            let raw_yaml = std::fs::read_to_string(st.store.root().join(&active.yaml_file))
                .context("read active profile YAML")?;
            let ctrl_port = engine::pick_free_loopback_port()?;
            let ctrl_secret = engine::generate_controller_secret()?;
            let runtime_dir = st.store.root().join("runtime");
            let use_tun = st.settings.tun_enabled && st.tun_admin_available && st.mobile_tun_fd.is_none();
            if use_tun && cfg!(windows) {
                let _ = network::ensure_wintun_in_runtime(&runtime_dir);
            }
            let (mut rendered, preserved) = profiles::synthesize_runtime_yaml(
                &raw_yaml,
                st.settings.mixed_port,
                st.settings.allow_lan,
                use_tun,
                st.settings.dns_capture,
                ctrl_port,
                &ctrl_secret,
                &st.settings.routing_mode,
                &active.logical_slot_selections,
                &st.settings.custom_rule_overrides,
            )?;
            let mobile_fd = if let Some((fd, mtu)) = st.mobile_tun_fd {
                // Inject Android VpnService TUN file-descriptor block for Mihomo Meta gVisor stack.
                let mut doc = serde_yaml::from_str::<serde_yaml::Mapping>(&rendered)
                    .context("parse runtime YAML for Android TUN injection")?;
                let mut tun = serde_yaml::Mapping::new();
                tun.insert("enable".into(), serde_yaml::Value::Bool(true));
                tun.insert("stack".into(), serde_yaml::Value::String("gvisor".into()));
                tun.insert("auto-route".into(), serde_yaml::Value::Bool(false));
                tun.insert("auto-detect-interface".into(), serde_yaml::Value::Bool(false));
                tun.insert("mtu".into(), serde_yaml::Value::Number(mtu.into()));
                tun.insert("file-descriptor".into(), serde_yaml::Value::Number(fd.into()));
                tun.insert(
                    "dns-hijack".into(),
                    serde_yaml::Value::Sequence(vec![serde_yaml::Value::String("any:53".into())]),
                );
                doc.insert("tun".into(), serde_yaml::Value::Mapping(tun));
                rendered = serde_yaml::to_string(&doc)
                    .context("serialize Android TUN runtime YAML")?;
                Some(fd)
            } else {
                None
            };
            (
                rendered,
                preserved,
                ctrl_port,
                ctrl_secret,
                st.settings.system_proxy_auto,
                st.settings.mixed_port,
                mobile_fd,
            )
        };

        let status = {
            let mut st = self.inner.lock().await;
            let status = st
                .engine
                .start_with_yaml_and_tun_fd(&runtime_yaml, ctrl_port, ctrl_secret, mobile_fd)
                .await?;
            for (group, target) in preserved {
                let _ = st.engine.select_proxy(&group, &target).await;
            }
            if auto_sys_proxy {
                let _ = st.system_proxy.enable(mixed_port);
            }
            st.telemetry.push_log(
                now_unix(),
                "info",
                "engine",
                format!(
                    "Mihomo sidecar running on 127.0.0.1:{} (controller={})",
                    status.mixed_port,
                    status.controller_addr.as_deref().unwrap_or("none")
                ),
            );
            status
        };
        self.sync_dns_log_stream().await;
        Ok(status)
    }

    pub async fn stop_engine(&self) -> Result<EngineStatus> {
        let mut st = self.inner.lock().await;
        if let Some(handle) = st.dns_stream_task.take() {
            handle.abort();
        }
        st.engine.stop().await?;
        let _ = st.system_proxy.disable_and_restore();
        st.telemetry
            .push_log(now_unix(), "info", "engine", "Mihomo sidecar stopped");
        Ok(st.engine.status())
    }

    pub async fn reload_active_profile(&self) -> Result<()> {
        let mut st = self.inner.lock().await;
        if st.engine.status().state != EngineState::Running {
            return Ok(());
        }
        let active = st
            .profiles
            .iter()
            .find(|p| p.active)
            .cloned()
            .ok_or_else(|| anyhow!("no active profile"))?;
        let raw_yaml = std::fs::read_to_string(st.store.root().join(&active.yaml_file))?;
        let ctrl_addr = st
            .engine
            .status()
            .controller_addr
            .ok_or_else(|| anyhow!("controller address missing"))?;
        let ctrl_port: u16 = ctrl_addr
            .rsplit(':')
            .next()
            .and_then(|p| p.parse().ok())
            .ok_or_else(|| anyhow!("invalid controller port"))?;
        let secret = {
            // Re-read secret from existing runtime-config.yaml so controller keeps same token.
            let prev = std::fs::read_to_string(st.store.root().join("runtime/runtime-config.yaml"))
                .unwrap_or_default();
            serde_yaml::from_str::<serde_yaml::Value>(&prev)
                .ok()
                .and_then(|v| {
                    v.get("secret")
                        .and_then(|s| s.as_str())
                        .map(ToOwned::to_owned)
                })
                .unwrap_or_else(|| engine::generate_controller_secret().unwrap_or_default())
        };
        let use_tun = st.settings.tun_enabled && st.tun_admin_available;
        if use_tun && cfg!(windows) {
            let runtime_dir = st.store.root().join("runtime");
            let _ = network::ensure_wintun_in_runtime(&runtime_dir);
        }
        let (rendered, preserved) = profiles::synthesize_runtime_yaml(
            &raw_yaml,
            st.settings.mixed_port,
            st.settings.allow_lan,
            use_tun,
            st.settings.dns_capture,
            ctrl_port,
            &secret,
            &st.settings.routing_mode,
            &active.logical_slot_selections,
            &st.settings.custom_rule_overrides,
        )?;
        st.engine.reload_yaml(&rendered).await?;
        for (group, target) in preserved {
            let _ = st.engine.select_proxy(&group, &target).await;
        }
        st.telemetry.push_log(
            now_unix(),
            "info",
            "engine",
            format!(
                "Hot-reloaded profile '{}' (rev #{}) with preserved logical slots",
                active.name, active.revision
            ),
        );
        Ok(())
    }

    pub async fn set_system_proxy(&self, enabled: bool) -> Result<SystemProxyStatus> {
        let mut st = self.inner.lock().await;
        let port = st.settings.mixed_port;
        let status = if enabled {
            st.system_proxy.enable(port)?
        } else {
            st.system_proxy.disable_and_restore()?
        };
        Ok(status)
    }

    pub async fn list_proxies(&self) -> Result<Vec<ProxyNodeInfo>> {
        let st = self.inner.lock().await;
        if st.engine.status().state == EngineState::Running {
            return st.engine.list_proxies().await;
        }
        // Offline/stopped preview: return parsed groups & proxies from active profile YAML!
        if let Some(active) = st
            .profiles
            .iter()
            .find(|p| p.active)
            .or_else(|| st.profiles.first())
            && let Ok(raw) = std::fs::read_to_string(st.store.root().join(&active.yaml_file))
            && let Ok(doc) = serde_yaml::from_str::<serde_yaml::Value>(&raw)
        {
            let mut out = Vec::new();
            if let Some(groups) = doc.get("proxy-groups").and_then(|v| v.as_sequence()) {
                for g in groups {
                    let Some(name) = g.get("name").and_then(|v| v.as_str()) else {
                        continue;
                    };
                    let ptype = g.get("type").and_then(|v| v.as_str()).unwrap_or("Selector");
                    let all: Vec<String> = g
                        .get("proxies")
                        .and_then(|v| v.as_sequence())
                        .map(|s| {
                            s.iter()
                                .filter_map(|x| x.as_str())
                                .map(ToOwned::to_owned)
                                .collect()
                        })
                        .unwrap_or_default();
                    let slot = profiles::infer_logical_slot(name).map(ToOwned::to_owned);
                    let now = slot
                        .as_deref()
                        .and_then(|s| active.logical_slot_selections.get(s))
                        .cloned()
                        .or_else(|| all.first().cloned());
                    out.push(ProxyNodeInfo {
                        name: name.to_string(),
                        proxy_type: ptype.to_string(),
                        now,
                        all,
                        alive: false,
                        delay_ms: None,
                        logical_slot: slot,
                    });
                }
            }
            if let Some(proxies) = doc.get("proxies").and_then(|v| v.as_sequence()) {
                for p in proxies {
                    let Some(name) = p.get("name").and_then(|v| v.as_str()) else {
                        continue;
                    };
                    let ptype = p.get("type").and_then(|v| v.as_str()).unwrap_or("Proxy");
                    out.push(ProxyNodeInfo {
                        name: name.to_string(),
                        proxy_type: ptype.to_string(),
                        now: None,
                        all: Vec::new(),
                        alive: false,
                        delay_ms: None,
                        logical_slot: None,
                    });
                }
            }
            return Ok(out);
        }
        Ok(Vec::new())
    }

    pub async fn select_proxy(&self, group: String, target: String) -> Result<()> {
        let mut st = self.inner.lock().await;
        if st.engine.status().state == EngineState::Running {
            st.engine.select_proxy(&group, &target).await?;
        }
        // Persist user's choice keyed by logical slot so it survives Hub hot-push preset changes!
        if let Some(slot) = profiles::infer_logical_slot(&group)
            && let Some(active) = st.profiles.iter_mut().find(|p| p.active)
        {
            active
                .logical_slot_selections
                .insert(slot.to_string(), target.clone());
            st.store.write_json(PROFILES_FILE, &st.profiles)?;
        }
        st.telemetry.push_log(
            now_unix(),
            "info",
            "routing",
            format!("Selected '{target}' in group '{group}'"),
        );
        Ok(())
    }

    pub async fn test_proxy_delay(&self, proxy_name: String) -> Result<u32> {
        let st = self.inner.lock().await;
        let url = st.settings.delay_test_url.clone();
        st.engine.test_delay(&proxy_name, &url, 5000).await
    }

    pub async fn poll_telemetry_once(&self) -> Result<TelemetrySnapshot> {
        let now = now_unix();
        let mut network_changed = false;
        let snap = {
            let mut st = self.inner.lock().await;
            // Detect LAN / Wi-Fi / adapter change every 8 seconds and trigger auto re-probe (`009-I`).
            if now - st.last_lan_check_ts >= 8 {
                st.last_lan_check_ts = now;
                let latest_lan = network::detect_lan_ipv4();
                if latest_lan != st.lan_ip {
                    let prev_lan = st.lan_ip.clone();
                    st.telemetry.push_log(
                        now,
                        "info",
                        "network",
                        format!(
                            "Network interface changed: {} -> {} (auto re-probing exit IP)",
                            prev_lan.as_deref().unwrap_or("none"),
                            latest_lan.as_deref().unwrap_or("none")
                        ),
                    );
                    st.lan_ip = latest_lan;
                    network_changed = true;
                }
            }
            let eng_status = st.engine.status();
            if eng_status.state == EngineState::Running {
                if let Ok(conns) = st.engine.fetch_connections().await {
                    let dns_cap = st.settings.dns_capture;
                    let CoreState {
                        telemetry,
                        ledger,
                        geo_resolver,
                        store,
                        ..
                    } = &mut *st;
                    telemetry.ingest_mihomo_snapshot(now, conns, geo_resolver, dns_cap);
                    let snap_conns = telemetry.snapshot().connections;
                    ledger.ingest_connections(now, &snap_conns);
                    ledger.maybe_flush(store, now, false);
                }
                if let Some(os_mem) = eng_status.pid.and_then(network::read_process_memory_bytes) {
                    st.last_core_memory_bytes = os_mem;
                } else if let Ok(core_mem) = st.engine.fetch_core_memory_bytes().await {
                    st.last_core_memory_bytes = core_mem;
                }
            } else {
                st.last_core_memory_bytes = 0;
                let CoreState { ledger, store, .. } = &mut *st;
                ledger.maybe_flush(store, now, false);
            }
            st.telemetry.snapshot()
        };
        if network_changed {
            let core_clone = self.clone();
            tokio::spawn(async move {
                let _ = core_clone.refresh_exit_ip(None).await;
            });
        }
        Ok(snap)
    }

    pub async fn close_all_connections(&self) -> Result<()> {
        let st = self.inner.lock().await;
        if st.engine.status().state == EngineState::Running {
            st.engine.close_all_connections().await?;
        }
        Ok(())
    }

    pub async fn close_connection(&self, id: String) -> Result<()> {
        let st = self.inner.lock().await;
        if st.engine.status().state == EngineState::Running {
            st.engine.close_connection(&id).await?;
        }
        Ok(())
    }

    /// Fetches a read-only Fleet Commander Level 1 (`fleet.observe`, `010-CMD`) snapshot from
    /// the selected (or active) paired Hub. Also updates cached `fleet_observe_authorized` flag.
    pub async fn fetch_fleet_snapshot(
        &self,
        profile_id: Option<Uuid>,
        window: Option<String>,
    ) -> Result<serde_json::Value> {
        let (store, target_id, record) = {
            let st = self.inner.lock().await;
            let entry = if let Some(pid) = profile_id {
                st.profiles.iter().find(|p| p.id == pid)
            } else {
                st.profiles
                    .iter()
                    .find(|p| p.active && p.paired_hub.is_some())
                    .or_else(|| st.profiles.iter().find(|p| p.paired_hub.is_some()))
            };
            let entry = entry.ok_or_else(|| {
                anyhow!("no paired Hub profile found; pair with a Hub first to use Fleet Commander")
            })?;
            let rec = entry
                .paired_hub
                .clone()
                .ok_or_else(|| anyhow!("selected profile is not a Native Pairing Hub profile"))?;
            (st.store.clone(), entry.id, rec)
        };

        let win = window.unwrap_or_else(|| "24h".into());
        let res = pairing::fetch_fleet_observe_snapshot(&store, &record, &win).await;
        match res {
            Ok(snap) => {
                let mut st = self.inner.lock().await;
                if let Some(p) = st.profiles.iter_mut().find(|p| p.id == target_id)
                    && let Some(hub) = p.paired_hub.as_mut()
                {
                    hub.fleet_observe_authorized = true;
                }
                let _ = st.store.write_json(PROFILES_FILE, &st.profiles);
                Ok(snap)
            }
            Err(e) => {
                let msg = e.to_string();
                if msg.contains("forbidden") || msg.contains("403") {
                    let mut st = self.inner.lock().await;
                    if let Some(p) = st.profiles.iter_mut().find(|p| p.id == target_id)
                        && let Some(hub) = p.paired_hub.as_mut()
                    {
                        hub.fleet_observe_authorized = false;
                    }
                    let _ = st.store.write_json(PROFILES_FILE, &st.profiles);
                }
                Err(e)
            }
        }
    }

    /// Invokes Hub's authoritative read-only Routing Explain trace under `fleet.observe` (`010-CMD`).
    pub async fn fetch_fleet_routing_explain(
        &self,
        profile_id: Option<Uuid>,
        target: String,
        policy: Option<String>,
    ) -> Result<serde_json::Value> {
        let (store, record) = {
            let st = self.inner.lock().await;
            let entry = if let Some(pid) = profile_id {
                st.profiles.iter().find(|p| p.id == pid)
            } else {
                st.profiles
                    .iter()
                    .find(|p| p.active && p.paired_hub.is_some())
                    .or_else(|| st.profiles.iter().find(|p| p.paired_hub.is_some()))
            };
            let entry = entry.ok_or_else(|| {
                anyhow!("no paired Hub profile found; pair with a Hub first")
            })?;
            let rec = entry
                .paired_hub
                .clone()
                .ok_or_else(|| anyhow!("selected profile is not a Native Pairing Hub profile"))?;
            (st.store.clone(), rec)
        };
        pairing::fetch_fleet_routing_explain(&store, &record, &target, policy).await
    }

    pub async fn fleet_operate_plan(
        &self,
        profile_id: Option<Uuid>,
        action: String,
        resource_id: Option<String>,
        payload: serde_json::Value,
    ) -> Result<serde_json::Value> {
        let (store, record) = self.resolve_paired_hub_record(profile_id).await?;
        pairing::fleet_operate_plan(&store, &record, &action, resource_id, payload).await
    }

    pub async fn fleet_operate_commit(
        &self,
        profile_id: Option<Uuid>,
        plan_id: String,
        confirm_high_risk: bool,
        biometric_attested: bool,
    ) -> Result<serde_json::Value> {
        let (store, record) = self.resolve_paired_hub_record(profile_id).await?;
        let res = pairing::fleet_operate_commit(
            &store,
            &record,
            &plan_id,
            confirm_high_risk,
            biometric_attested,
        )
        .await?;
        let mut st = self.inner.lock().await;
        st.telemetry.push_log(
            now_unix(),
            "info",
            "fleet-l2",
            format!("Committed Fleet Operate Level 2 plan {plan_id} (attested={biometric_attested})"),
        );
        Ok(res)
    }

    async fn resolve_paired_hub_record(
        &self,
        profile_id: Option<Uuid>,
    ) -> Result<(PrivateStore, pairing::PairedHubRecord)> {
        let st = self.inner.lock().await;
        let entry = if let Some(pid) = profile_id {
            st.profiles.iter().find(|p| p.id == pid)
        } else {
            st.profiles
                .iter()
                .find(|p| p.active && p.paired_hub.is_some())
                .or_else(|| st.profiles.iter().find(|p| p.paired_hub.is_some()))
        };
        let entry = entry.ok_or_else(|| {
            anyhow!("no paired Hub profile found; pair with a Hub first")
        })?;
        let rec = entry
            .paired_hub
            .clone()
            .ok_or_else(|| anyhow!("selected profile is not a Native Pairing Hub profile"))?;
        Ok((st.store.clone(), rec))
    }

    /// Adds a local rule override (e.g. `DOMAIN-SUFFIX,example.com,DIRECT`) at highest priority
    /// and immediately hot-reloads Mihomo if running (`009-I`).
    pub async fn add_rule_override(&self, raw_rule: String) -> Result<Vec<String>> {
        let rule = raw_rule.trim().to_string();
        ensure!(
            !rule.is_empty() && !rule.contains('\n') && !rule.contains('\r') && rule.contains(','),
            "invalid Mihomo rule syntax (expected e.g. DOMAIN-SUFFIX,example.com,DIRECT)"
        );
        let (rules, should_reload) = {
            let mut st = self.inner.lock().await;
            st.settings.custom_rule_overrides.retain(|r| !r.eq_ignore_ascii_case(&rule));
            st.settings.custom_rule_overrides.insert(0, rule.clone());
            if st.settings.custom_rule_overrides.len() > 256 {
                st.settings.custom_rule_overrides.truncate(256);
            }
            st.store.write_json(SETTINGS_FILE, &st.settings)?;
            st.telemetry.push_log(
                now_unix(),
                "info",
                "routing",
                format!("Added local rule override: {rule}"),
            );
            (
                st.settings.custom_rule_overrides.clone(),
                st.engine.status().state == EngineState::Running,
            )
        };
        if should_reload {
            let _ = self.reload_active_profile().await;
        }
        Ok(rules)
    }

    pub async fn remove_rule_override(&self, raw_rule: String) -> Result<Vec<String>> {
        let target = raw_rule.trim();
        let (rules, should_reload) = {
            let mut st = self.inner.lock().await;
            st.settings
                .custom_rule_overrides
                .retain(|r| !r.eq_ignore_ascii_case(target));
            st.store.write_json(SETTINGS_FILE, &st.settings)?;
            (
                st.settings.custom_rule_overrides.clone(),
                st.engine.status().state == EngineState::Running,
            )
        };
        if should_reload {
            let _ = self.reload_active_profile().await;
        }
        Ok(rules)
    }

    pub async fn explain_local_rule(&self, target: String) -> profiles::LocalRuleMatch {
        let st = self.inner.lock().await;
        let yaml = st
            .profiles
            .iter()
            .find(|p| p.active)
            .or_else(|| st.profiles.first())
            .and_then(|p| std::fs::read_to_string(st.store.root().join(&p.yaml_file)).ok());
        profiles::explain_local_rule(yaml.as_deref(), &st.settings.custom_rule_overrides, &target)
    }

    pub async fn query_ledger(&self, window: &str) -> ledger::LedgerSummary {
        let mut st = self.inner.lock().await;
        let now = now_unix();
        let CoreState { ledger, store, .. } = &mut *st;
        ledger.maybe_flush(store, now, true);
        ledger.query(now, window)
    }

    pub async fn clear_ledger(&self) {
        let mut st = self.inner.lock().await;
        let CoreState { ledger, store, .. } = &mut *st;
        ledger.clear(store);
    }

    pub async fn run_leak_check(&self) -> network::LeakCheckReport {
        let (proxy_port, tun, ipv6, ks) = {
            let st = self.inner.lock().await;
            let p = if st.engine.status().state == EngineState::Running {
                Some(st.settings.mixed_port)
            } else {
                None
            };
            (
                p,
                st.settings.tun_enabled || st.mobile_tun_fd.is_some(),
                st.settings.android_ipv6_enabled,
                st.settings.tun_kill_switch,
            )
        };
        network::run_leak_self_check(proxy_port, tun, ipv6, ks).await
    }

    pub async fn check_for_updates(&self) -> updater::UpdateCheckResult {
        let (custom_url, proxy_port) = {
            let st = self.inner.lock().await;
            let p = if st.engine.status().state == EngineState::Running {
                Some(st.settings.mixed_port)
            } else {
                None
            };
            (st.settings.update_channel_url.clone(), p)
        };
        updater::check_for_updates(env!("CARGO_PKG_VERSION"), custom_url.as_deref(), proxy_port)
            .await
    }

    pub async fn sync_pilot_prefs(
        &self,
        direction: &str,
        profile_id: Option<Uuid>,
    ) -> Result<serde_json::Value> {
        let (store, record) = self.resolve_paired_hub_record(profile_id).await?;
        let op = if direction == "push" { "set" } else { "get" };
        let outgoing = if op == "set" {
            let st = self.inner.lock().await;
            Some(PilotSyncedPrefs {
                dashboard_layout: st.settings.dashboard_layout.clone(),
                hidden_cards: st.settings.hidden_cards.clone(),
                skin: Some(st.settings.skin.clone()),
                theme_mode: Some(st.settings.theme_mode.clone()),
                language: Some(st.settings.language.clone()),
                custom_rule_overrides: st.settings.custom_rule_overrides.clone(),
            })
        } else {
            None
        };
        let (synced, rev) =
            pairing::sync_pilot_prefs_with_hub(&store, &record, op, outgoing).await?;
        let should_reload = if op == "get" {
            let mut st = self.inner.lock().await;
            if let Some(layout) = synced.dashboard_layout.clone() {
                st.settings.dashboard_layout = Some(layout);
            }
            st.settings.hidden_cards = synced.hidden_cards.clone();
            if let Some(skin) = synced.skin.clone() {
                st.settings.skin = skin;
            }
            if let Some(theme) = synced.theme_mode.clone() {
                st.settings.theme_mode = theme;
            }
            if let Some(lang) = synced.language.clone() {
                st.settings.language = lang;
            }
            st.settings.custom_rule_overrides = synced.custom_rule_overrides.clone();
            st.settings.pilot_prefs_revision = rev;
            st.store.write_json(SETTINGS_FILE, &st.settings)?;
            st.engine.status().state == EngineState::Running
        } else {
            let mut st = self.inner.lock().await;
            st.settings.pilot_prefs_revision = rev;
            st.store.write_json(SETTINGS_FILE, &st.settings)?;
            false
        };
        if should_reload {
            let _ = self.reload_active_profile().await;
        }
        Ok(serde_json::json!({
            "direction": direction,
            "pilot_prefs_revision": rev,
            "pilot_prefs": synced,
        }))
    }

    /// Injects an external MihomoConnectionsResponse (used for deterministic testing & preview).
    pub async fn ingest_snapshot_for_test(&self, snap: engine::MihomoConnectionsResponse) {
        let mut st = self.inner.lock().await;
        let dns_cap = st.settings.dns_capture;
        let CoreState {
            telemetry,
            geo_resolver,
            ..
        } = &mut *st;
        telemetry.ingest_mihomo_snapshot(now_unix(), snap, geo_resolver, dns_cap);
    }
}
