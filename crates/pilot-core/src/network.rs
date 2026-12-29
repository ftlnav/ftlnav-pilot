//! Local host telemetry, LAN IP detection, Windows privilege/memory inspection,
//! real outbound exit IP check, and concurrent service latency probes.
//!
//! Strict honesty invariant:
//! - Never fabricate exit IP, country, ASN, latency, or memory numbers.
//! - When probes fail or offline, return explicit `ok: false` / `error` status.

use crate::pairing::now_unix;
use crate::system_proxy::SystemProxyGuard;
use anyhow::{Result, bail};
pub use ftlnav_spec::native_pairing::{
    ServiceProbeEntry, default_service_probes as spec_default_service_probes,
    validate_service_probes,
};
use reqwest::Client;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::net::UdpSocket;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct MemorySplit {
    pub app_bytes: u64,
    pub core_bytes: u64,
    pub total_bytes: u64,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ExitIpInfo {
    pub ip: Option<String>,
    pub country_code: Option<String>,
    pub country: Option<String>,
    pub city: Option<String>,
    pub org: Option<String>,
    pub asn_type: Option<String>,
    pub quality: Option<String>,
    /// `"proxy"` or `"direct"`
    pub mode: String,
    pub checked_at: i64,
    pub error: Option<String>,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct ServiceProbeTarget {
    pub id: String,
    pub name: String,
    pub url: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ServiceProbeResult {
    pub id: String,
    pub name: String,
    pub url: String,
    #[serde(default)]
    pub icon_key: Option<String>,
    #[serde(default)]
    pub pinned: bool,
    pub ok: bool,
    pub latency_ms: Option<u32>,
    pub status_code: Option<u16>,
    #[serde(default)]
    pub exit_ip: Option<String>,
    #[serde(default)]
    pub exit_country: Option<String>,
    pub error: Option<String>,
    pub checked_at: i64,
}

/// Default 13 FlClash-parity service connectivity probes (Google, GitHub, YouTube, ChatGPT,
/// Claude, Gemini, Netflix, Disney+, Prime Video, Spotify, TikTok, Discord, Bilibili)
/// plus the paired FTL Hub health endpoint when paired.
pub fn default_service_probes_catalog(paired_hub_origin: Option<&str>) -> Vec<ServiceProbeEntry> {
    let mut entries = spec_default_service_probes();
    if let Some(origin) = paired_hub_origin {
        let trimmed = origin.trim_end_matches('/');
        if !trimmed.is_empty() && !entries.iter().any(|e| e.id == "ftl-hub") {
            entries.push(ServiceProbeEntry {
                id: "ftl-hub".into(),
                name: "FTL Hub".into(),
                url: format!("{trimmed}/healthz"),
                icon_key: Some("ftl-hub".into()),
                pinned: false,
                enabled: true,
            });
        }
    }
    entries
}

/// Legacy compatibility helper returning minimal targets.
pub fn default_service_probes(paired_hub_origin: Option<&str>) -> Vec<ServiceProbeTarget> {
    default_service_probes_catalog(paired_hub_origin)
        .into_iter()
        .map(|e| ServiceProbeTarget {
            id: e.id,
            name: e.name,
            url: e.url,
        })
        .collect()
}

/// Pure OS routing-table lookup for the primary local LAN IPv4 address.
/// Sends zero packets over the network.
pub fn detect_lan_ipv4() -> Option<String> {
    let sock = UdpSocket::bind("0.0.0.0:0").ok()?;
    // RFC 5737 TEST-NET-2 address: OS selects outgoing interface without transmitting UDP packets.
    if sock.connect("198.51.100.1:80").is_err() {
        return None;
    }
    let ip = sock.local_addr().ok()?.ip();
    if ip.is_loopback() || ip.is_unspecified() {
        return None;
    }
    Some(ip.to_string())
}

/// Checks whether the current process has elevated/administrator privileges required for TUN setup.
#[cfg(windows)]
pub fn is_process_elevated() -> bool {
    use windows_sys::Win32::Foundation::{CloseHandle, HANDLE};
    use windows_sys::Win32::Security::{
        GetTokenInformation, TOKEN_ELEVATION, TOKEN_QUERY, TokenElevation,
    };
    use windows_sys::Win32::System::Threading::{GetCurrentProcess, OpenProcessToken};

    unsafe {
        let mut token: HANDLE = std::ptr::null_mut();
        if OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mut token) == 0 {
            return false;
        }
        let mut elevation = TOKEN_ELEVATION { TokenIsElevated: 0 };
        let mut out_len: u32 = 0;
        let ok = GetTokenInformation(
            token,
            TokenElevation,
            (&mut elevation as *mut TOKEN_ELEVATION).cast(),
            std::mem::size_of::<TOKEN_ELEVATION>() as u32,
            &mut out_len,
        );
        CloseHandle(token);
        ok != 0 && elevation.TokenIsElevated != 0
    }
}

#[cfg(not(windows))]
pub fn is_process_elevated() -> bool {
    // On Unix, UID 0 indicates root privilege.
    std::fs::read_to_string("/proc/self/status")
        .ok()
        .and_then(|s| {
            s.lines()
                .find(|l| l.starts_with("Uid:"))
                .and_then(|l| l.split_whitespace().nth(1))
                .map(|uid| uid == "0")
        })
        .unwrap_or(false)
}

/// Reads resident working set (RSS) in bytes for a specific process ID (e.g. Mihomo sidecar).
#[cfg(windows)]
pub fn read_process_memory_bytes(pid: u32) -> Option<u64> {
    use windows_sys::Win32::Foundation::CloseHandle;
    use windows_sys::Win32::System::ProcessStatus::{
        K32GetProcessMemoryInfo, PROCESS_MEMORY_COUNTERS,
    };
    use windows_sys::Win32::System::Threading::{
        OpenProcess, PROCESS_QUERY_LIMITED_INFORMATION, PROCESS_VM_READ,
    };

    unsafe {
        let handle = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_VM_READ, 0, pid);
        if handle.is_null() {
            return None;
        }
        let mut pmc: PROCESS_MEMORY_COUNTERS = std::mem::zeroed();
        pmc.cb = std::mem::size_of::<PROCESS_MEMORY_COUNTERS>() as u32;
        let ok = K32GetProcessMemoryInfo(handle, &mut pmc, pmc.cb);
        CloseHandle(handle);
        if ok != 0 && pmc.WorkingSetSize > 0 {
            Some(pmc.WorkingSetSize as u64)
        } else {
            None
        }
    }
}

#[cfg(not(windows))]
pub fn read_process_memory_bytes(pid: u32) -> Option<u64> {
    std::fs::read_to_string(format!("/proc/{pid}/statm"))
        .ok()
        .and_then(|s| s.split_whitespace().nth(1)?.parse::<u64>().ok())
        .map(|pages| pages.saturating_mul(4096))
        .filter(|&b| b > 0)
}

/// Reads current Pilot process resident working set (RSS) in bytes.
#[cfg(windows)]
pub fn read_app_memory_bytes() -> u64 {
    use windows_sys::Win32::System::ProcessStatus::{
        K32GetProcessMemoryInfo, PROCESS_MEMORY_COUNTERS,
    };
    use windows_sys::Win32::System::Threading::GetCurrentProcess;

    unsafe {
        let mut pmc: PROCESS_MEMORY_COUNTERS = std::mem::zeroed();
        pmc.cb = std::mem::size_of::<PROCESS_MEMORY_COUNTERS>() as u32;
        if K32GetProcessMemoryInfo(GetCurrentProcess(), &mut pmc, pmc.cb) != 0 {
            return pmc.WorkingSetSize as u64;
        }
        0
    }
}

#[cfg(not(windows))]
pub fn read_app_memory_bytes() -> u64 {
    // `/proc/self/statm` field 1 is RSS in pages (typically 4096 B).
    std::fs::read_to_string("/proc/self/statm")
        .ok()
        .and_then(|s| s.split_whitespace().nth(1)?.parse::<u64>().ok())
        .map(|pages| pages.saturating_mul(4096))
        .unwrap_or(0)
}

fn build_probe_client(proxy_port: Option<u16>, timeout_ms: u64) -> Result<Client, String> {
    let mut builder = Client::builder()
        .timeout(Duration::from_millis(timeout_ms))
        .user_agent("FTLNav-Pilot/0.1.0");
    if let Some(port) = proxy_port {
        let proxy = reqwest::Proxy::all(format!("http://127.0.0.1:{port}"))
            .map_err(|e| format!("proxy config error: {e}"))?;
        builder = builder.proxy(proxy);
    } else {
        builder = builder.no_proxy();
    }
    builder
        .build()
        .map_err(|e| format!("http client error: {e}"))
}

/// Probes the real external exit IP (either through Pilot's local mixed-port when `proxy_port` is
/// Some, or directly when None). Returns honest error info if unreachable; never fabricates data.
pub async fn probe_exit_ip(proxy_port: Option<u16>, mode: &str) -> ExitIpInfo {
    let checked_at = now_unix();
    let mode_str = mode.to_string();
    let client = match build_probe_client(proxy_port, 5000) {
        Ok(c) => c,
        Err(err) => {
            return ExitIpInfo {
                ip: None,
                country_code: None,
                country: None,
                city: None,
                org: None,
                asn_type: None,
                quality: None,
                mode: mode_str,
                checked_at,
                error: Some(err),
            };
        }
    };

    // Primary: ipwho.is (returns JSON with ip, country_code, country, city, connection.org/isp/type)
    if let Ok(resp) = client.get("https://ipwho.is/").send().await
        && resp.status().is_success()
        && let Ok(v) = resp.json::<Value>().await
        && v.get("success").and_then(Value::as_bool).unwrap_or(false)
    {
        let ip = v.get("ip").and_then(Value::as_str).map(ToOwned::to_owned);
        let country_code = v
            .get("country_code")
            .and_then(Value::as_str)
            .map(ToOwned::to_owned);
        let country = v
            .get("country")
            .and_then(Value::as_str)
            .map(ToOwned::to_owned);
        let city = v.get("city").and_then(Value::as_str).map(ToOwned::to_owned);
        let conn = v.get("connection");
        let org = conn
            .and_then(|c| c.get("org").or_else(|| c.get("isp")))
            .and_then(Value::as_str)
            .filter(|s| !s.is_empty())
            .map(ToOwned::to_owned);
        let asn_type = conn
            .and_then(|c| c.get("type"))
            .and_then(Value::as_str)
            .filter(|s| !s.is_empty())
            .map(ToOwned::to_owned);
        return ExitIpInfo {
            ip,
            country_code,
            country,
            city,
            org,
            asn_type,
            quality: Some("ok".into()),
            mode: mode_str,
            checked_at,
            error: None,
        };
    }

    // Fallback: Cloudflare trace (lightweight text key=value)
    if let Ok(resp) = client
        .get("https://cloudflare.com/cdn-cgi/trace")
        .send()
        .await
        && resp.status().is_success()
        && let Ok(text) = resp.text().await
    {
        let mut ip = None;
        let mut loc = None;
        for line in text.lines() {
            if let Some(val) = line.strip_prefix("ip=") {
                ip = Some(val.trim().to_string());
            } else if let Some(val) = line.strip_prefix("loc=") {
                loc = Some(val.trim().to_string());
            }
        }
        if ip.is_some() {
            return ExitIpInfo {
                ip,
                country_code: loc,
                country: None,
                city: None,
                org: Some("Cloudflare Trace".into()),
                asn_type: None,
                quality: Some("ok".into()),
                mode: mode_str,
                checked_at,
                error: None,
            };
        }
    }

    ExitIpInfo {
        ip: None,
        country_code: None,
        country: None,
        city: None,
        org: None,
        asn_type: None,
        quality: None,
        mode: mode_str,
        checked_at,
        error: Some("exit IP probe unreachable".into()),
    }
}

/// Probes a single configured service endpoint through the active proxy (or direct if stopped).
pub async fn probe_single_service(
    proxy_port: Option<u16>,
    target: &ServiceProbeEntry,
    exit_ip: Option<String>,
    exit_country: Option<String>,
) -> ServiceProbeResult {
    let now = now_unix();
    let client = match build_probe_client(proxy_port, 5000) {
        Ok(c) => c,
        Err(err) => {
            return ServiceProbeResult {
                id: target.id.clone(),
                name: target.name.clone(),
                url: target.url.clone(),
                icon_key: target.icon_key.clone(),
                pinned: target.pinned,
                ok: false,
                latency_ms: None,
                status_code: None,
                exit_ip,
                exit_country,
                error: Some(err),
                checked_at: now,
            };
        }
    };
    let started = Instant::now();
    match client.get(&target.url).send().await {
        Ok(resp) => {
            let ms = u32::try_from(started.elapsed().as_millis()).unwrap_or(u32::MAX);
            let code = resp.status().as_u16();
            let ok = (200..400).contains(&code);
            ServiceProbeResult {
                id: target.id.clone(),
                name: target.name.clone(),
                url: target.url.clone(),
                icon_key: target.icon_key.clone(),
                pinned: target.pinned,
                ok,
                latency_ms: Some(ms.max(1)),
                status_code: Some(code),
                exit_ip,
                exit_country,
                error: if ok {
                    None
                } else {
                    Some(format!("HTTP {code}"))
                },
                checked_at: now,
            }
        }
        Err(e) => ServiceProbeResult {
            id: target.id.clone(),
            name: target.name.clone(),
            url: target.url.clone(),
            icon_key: target.icon_key.clone(),
            pinned: target.pinned,
            ok: false,
            latency_ms: None,
            status_code: None,
            exit_ip,
            exit_country,
            error: Some(if e.is_timeout() {
                "timeout".into()
            } else {
                "unreachable".into()
            }),
            checked_at: now,
        },
    }
}

/// Runs concurrent HTTP reachability & latency probes against all enabled target services.
pub async fn probe_services_catalog(
    proxy_port: Option<u16>,
    targets: &[ServiceProbeEntry],
    exit_ip: Option<String>,
    exit_country: Option<String>,
) -> Vec<ServiceProbeResult> {
    let enabled: Vec<ServiceProbeEntry> = targets.iter().filter(|t| t.enabled).cloned().collect();
    let client = match build_probe_client(proxy_port, 5000) {
        Ok(c) => c,
        Err(err) => {
            let now = now_unix();
            return enabled
                .into_iter()
                .map(|t| ServiceProbeResult {
                    id: t.id,
                    name: t.name,
                    url: t.url,
                    icon_key: t.icon_key,
                    pinned: t.pinned,
                    ok: false,
                    latency_ms: None,
                    status_code: None,
                    exit_ip: exit_ip.clone(),
                    exit_country: exit_country.clone(),
                    error: Some(err.clone()),
                    checked_at: now,
                })
                .collect();
        }
    };

    let mut handles = Vec::with_capacity(enabled.len());
    for target in enabled {
        let c = client.clone();
        let ip = exit_ip.clone();
        let cc = exit_country.clone();
        handles.push(tokio::spawn(async move {
            let started = Instant::now();
            let now = now_unix();
            match c.get(&target.url).send().await {
                Ok(resp) => {
                    let ms = u32::try_from(started.elapsed().as_millis()).unwrap_or(u32::MAX);
                    let code = resp.status().as_u16();
                    let ok = (200..400).contains(&code);
                    ServiceProbeResult {
                        id: target.id,
                        name: target.name,
                        url: target.url,
                        icon_key: target.icon_key,
                        pinned: target.pinned,
                        ok,
                        latency_ms: Some(ms.max(1)),
                        status_code: Some(code),
                        exit_ip: ip,
                        exit_country: cc,
                        error: if ok {
                            None
                        } else {
                            Some(format!("HTTP {code}"))
                        },
                        checked_at: now,
                    }
                }
                Err(e) => ServiceProbeResult {
                    id: target.id,
                    name: target.name,
                    url: target.url,
                    icon_key: target.icon_key,
                    pinned: target.pinned,
                    ok: false,
                    latency_ms: None,
                    status_code: None,
                    exit_ip: ip,
                    exit_country: cc,
                    error: Some(if e.is_timeout() {
                        "timeout".into()
                    } else {
                        "unreachable".into()
                    }),
                    checked_at: now,
                },
            }
        }));
    }

    let mut results = Vec::with_capacity(handles.len());
    for h in handles {
        if let Ok(r) = h.await {
            results.push(r);
        }
    }
    results
}

/// Legacy wrapper for `ServiceProbeTarget` slices.
pub async fn probe_services(
    proxy_port: Option<u16>,
    targets: &[ServiceProbeTarget],
) -> Vec<ServiceProbeResult> {
    let entries: Vec<ServiceProbeEntry> = targets
        .iter()
        .map(|t| ServiceProbeEntry {
            id: t.id.clone(),
            name: t.name.clone(),
            url: t.url.clone(),
            icon_key: None,
            pinned: false,
            enabled: true,
        })
        .collect();
    probe_services_catalog(proxy_port, &entries, None, None).await
}

/// Locates `wintun.dll` required for Windows TUN virtual NIC mode.
pub fn locate_wintun_dll(runtime_dir: &Path) -> Option<PathBuf> {
    if !cfg!(windows) {
        return None;
    }
    if let Ok(env_p) = std::env::var("FTLNAV_PILOT_WINTUN_DLL") {
        let p = PathBuf::from(env_p);
        if p.exists() {
            return Some(p);
        }
    }
    let runtime_cand = runtime_dir.join("wintun.dll");
    if runtime_cand.exists() {
        return Some(runtime_cand);
    }
    if let Ok(exe) = std::env::current_exe()
        && let Some(dir) = exe.parent()
    {
        for rel in ["sidecars\\wintun.dll", "wintun.dll"] {
            let cand = dir.join(rel);
            if cand.exists() {
                return Some(cand);
            }
        }
    }
    let sys32 = PathBuf::from(r"C:\Windows\System32\wintun.dll");
    if sys32.exists() {
        return Some(sys32);
    }
    None
}

/// Ensures `wintun.dll` is present in Mihomo's runtime working directory before enabling TUN.
pub fn ensure_wintun_in_runtime(runtime_dir: &Path) -> Option<PathBuf> {
    let found = locate_wintun_dll(runtime_dir)?;
    let target = runtime_dir.join("wintun.dll");
    if found != target && !target.exists() {
        let _ = std::fs::create_dir_all(runtime_dir);
        let _ = std::fs::copy(&found, &target);
    }
    if target.exists() {
        Some(target)
    } else {
        Some(found)
    }
}

/// Controlled UAC elevation helper for Windows TUN mode (`ShellExecuteW("runas")`).
/// Strictly blocked in test/guarded environments so automated tests never trigger UAC prompts.
pub fn relaunch_elevated_for_tun() -> Result<()> {
    if SystemProxyGuard::is_guard_disabled() {
        bail!(
            "UAC elevation is disabled in guarded test mode (FTLNAV_PILOT_DISABLE_SYSTEM_PROXY=1)"
        );
    }
    #[cfg(windows)]
    {
        use windows_sys::Win32::UI::Shell::ShellExecuteW;
        use windows_sys::Win32::UI::WindowsAndMessaging::SW_SHOWNORMAL;

        let exe = std::env::current_exe()?;
        let exe_dir = exe
            .parent()
            .map(|p| p.to_string_lossy().into_owned())
            .unwrap_or_default();
        let verb: Vec<u16> = "runas\0".encode_utf16().collect();
        let file: Vec<u16> = format!("{}\0", exe.to_string_lossy())
            .encode_utf16()
            .collect();
        let params: Vec<u16> = "--enable-tun\0".encode_utf16().collect();
        let dir: Vec<u16> = format!("{exe_dir}\0").encode_utf16().collect();

        let res = unsafe {
            ShellExecuteW(
                std::ptr::null_mut(),
                verb.as_ptr(),
                file.as_ptr(),
                params.as_ptr(),
                dir.as_ptr(),
                SW_SHOWNORMAL,
            )
        };
        if (res as isize) <= 32 {
            bail!(
                "Windows UAC elevation was cancelled or failed (code={})",
                res as isize
            );
        }
        Ok(())
    }
    #[cfg(not(windows))]
    {
        bail!(
            "Interactive UAC relaunch is only supported on Windows; run with elevated privileges on Unix"
        )
    }
}

/// Reads whether FTL Nav Pilot per-user auto-start is registered in HKCU Run.
pub fn get_auto_start_enabled() -> bool {
    if SystemProxyGuard::is_guard_disabled() {
        return false;
    }
    #[cfg(windows)]
    {
        use windows_sys::Win32::System::Registry::{
            HKEY, HKEY_CURRENT_USER, KEY_READ, RegCloseKey, RegOpenKeyExW, RegQueryValueExW,
        };
        let subkey: Vec<u16> = "Software\\Microsoft\\Windows\\CurrentVersion\\Run\0"
            .encode_utf16()
            .collect();
        let name: Vec<u16> = "FTLNavPilot\0".encode_utf16().collect();
        let mut hkey: HKEY = std::ptr::null_mut();
        let rc =
            unsafe { RegOpenKeyExW(HKEY_CURRENT_USER, subkey.as_ptr(), 0, KEY_READ, &mut hkey) };
        if rc != 0 {
            return false;
        }
        let mut ty: u32 = 0;
        let mut len: u32 = 0;
        let q = unsafe {
            RegQueryValueExW(
                hkey,
                name.as_ptr(),
                std::ptr::null_mut(),
                &mut ty,
                std::ptr::null_mut(),
                &mut len,
            )
        };
        unsafe {
            RegCloseKey(hkey);
        }
        q == 0 && len > 0
    }
    #[cfg(not(windows))]
    {
        false
    }
}

/// Sets or removes per-user Windows auto-start (`HKCU\...\Run\FTLNavPilot`).
/// Strictly guarded in test mode so tests never touch host Windows Registry!
pub fn set_auto_start_enabled(enabled: bool) -> Result<bool> {
    if SystemProxyGuard::is_guard_disabled() {
        return Ok(enabled);
    }
    #[cfg(windows)]
    {
        use windows_sys::Win32::System::Registry::{
            HKEY, HKEY_CURRENT_USER, KEY_WRITE, REG_SZ, RegCloseKey, RegDeleteValueW,
            RegOpenKeyExW, RegSetValueExW,
        };
        let subkey: Vec<u16> = "Software\\Microsoft\\Windows\\CurrentVersion\\Run\0"
            .encode_utf16()
            .collect();
        let name: Vec<u16> = "FTLNavPilot\0".encode_utf16().collect();
        let mut hkey: HKEY = std::ptr::null_mut();
        let rc =
            unsafe { RegOpenKeyExW(HKEY_CURRENT_USER, subkey.as_ptr(), 0, KEY_WRITE, &mut hkey) };
        if rc != 0 {
            bail!("failed to open HKCU Run registry key (code={rc})");
        }
        if enabled {
            let exe = std::env::current_exe()?;
            let val: Vec<u16> = format!("\"{}\"\0", exe.to_string_lossy())
                .encode_utf16()
                .collect();
            let wr = unsafe {
                RegSetValueExW(
                    hkey,
                    name.as_ptr(),
                    0,
                    REG_SZ,
                    val.as_ptr() as *const u8,
                    (val.len() * 2) as u32,
                )
            };
            unsafe {
                RegCloseKey(hkey);
            }
            if wr != 0 {
                bail!("failed to write HKCU Run auto-start entry (code={wr})");
            }
            Ok(true)
        } else {
            unsafe {
                let _ = RegDeleteValueW(hkey, name.as_ptr());
                RegCloseKey(hkey);
            }
            Ok(false)
        }
    }
    #[cfg(not(windows))]
    {
        Ok(enabled)
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct LeakCheckItem {
    pub id: String,
    pub title: String,
    pub status: String, // "pass" | "warn" | "info"
    pub detail: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct LeakCheckReport {
    pub checked_at: i64,
    pub overall_status: String,
    pub direct_ip: Option<String>,
    pub proxy_ip: Option<String>,
    pub checks: Vec<LeakCheckItem>,
}

/// Runs a local connection safety self-check (`009-I`): compares direct vs proxy exit IP,
/// checks TUN DNS hijack posture, checks IPv6 exposure, and reports Kill Switch readiness.
pub async fn run_leak_self_check(
    proxy_port: Option<u16>,
    tun_enabled: bool,
    ipv6_enabled: bool,
    kill_switch: bool,
) -> LeakCheckReport {
    let checked_at = now_unix();
    let direct = probe_exit_ip(None, "direct").await;
    let proxy = if proxy_port.is_some() {
        Some(probe_exit_ip(proxy_port, "proxy").await)
    } else {
        None
    };

    let mut checks = Vec::new();
    let mut has_warn = false;

    match (&direct.ip, proxy.as_ref().and_then(|p| p.ip.as_ref())) {
        (Some(dip), Some(pip)) if dip != pip => {
            checks.push(LeakCheckItem {
                id: "exit_masking".into(),
                title: "Exit IP Masking".into(),
                status: "pass".into(),
                detail: format!("Proxy exit ({pip}) differs from direct ISP IP ({dip})"),
            });
        }
        (Some(dip), Some(pip)) => {
            has_warn = true;
            checks.push(LeakCheckItem {
                id: "exit_masking".into(),
                title: "Exit IP Masking".into(),
                status: "warn".into(),
                detail: format!("Proxy exit matches direct IP ({dip} == {pip}) — check routing mode or active node"),
            });
        }
        (_, None) => {
            checks.push(LeakCheckItem {
                id: "exit_masking".into(),
                title: "Exit IP Masking".into(),
                status: "info".into(),
                detail: "Proxy core is stopped; start core to verify masked proxy egress".into(),
            });
        }
        (None, Some(pip)) => {
            checks.push(LeakCheckItem {
                id: "exit_masking".into(),
                title: "Exit IP Masking".into(),
                status: "pass".into(),
                detail: format!("Proxy egress active via {pip} (direct probe unavailable)"),
            });
        }
    }

    checks.push(LeakCheckItem {
        id: "dns_posture".into(),
        title: "DNS Leak Posture".into(),
        status: if tun_enabled { "pass" } else { "info" }.into(),
        detail: if tun_enabled {
            "TUN dns-hijack (any:53) + fake-ip active — system DNS queries stay inside tunnel".into()
        } else {
            "System proxy mode: HTTP/SOCKS5 apps resolve remotely; enable TUN for full UDP/DNS capture".into()
        },
    });

    checks.push(LeakCheckItem {
        id: "ipv6_posture".into(),
        title: "IPv6 Routing Posture".into(),
        status: if !tun_enabled || ipv6_enabled { "pass" } else { "info" }.into(),
        detail: if ipv6_enabled {
            "IPv6 tunnel routing (::/0) enabled".into()
        } else {
            "IPv4 tunnel active; enable IPv6 routing in Settings if your ISP assigns public IPv6".into()
        },
    });

    checks.push(LeakCheckItem {
        id: "kill_switch".into(),
        title: "TUN Kill Switch".into(),
        status: if kill_switch { "pass" } else { "info" }.into(),
        detail: if kill_switch {
            "Kill Switch armed: unexpected engine exit triggers immediate alert & fail-closed lock".into()
        } else {
            "Kill Switch is off (optional safety toggle available in Settings)".into()
        },
    });

    LeakCheckReport {
        checked_at,
        overall_status: if has_warn { "warn" } else { "pass" }.into(),
        direct_ip: direct.ip,
        proxy_ip: proxy.and_then(|p| p.ip),
        checks,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_nonzero_process_rss_and_default_probes() {
        let rss = read_app_memory_bytes();
        assert!(
            rss > 1024 * 100,
            "expected real process RSS > 100 KiB, got {rss}"
        );
        let probes = default_service_probes(Some("https://hub.example.invalid:18443"));
        assert_eq!(probes.len(), 14);
        assert_eq!(probes[0].id, "google");
        assert_eq!(probes[1].id, "github");
        assert_eq!(probes[2].id, "youtube");
        assert_eq!(probes[12].id, "bilibili");
        assert_eq!(probes[13].id, "ftl-hub");
        assert!(probes[13].url.ends_with("/healthz"));
        assert!(relaunch_elevated_for_tun().is_err());
        assert!(set_auto_start_enabled(true).unwrap());
        assert!(!get_auto_start_enabled());
    }
}
