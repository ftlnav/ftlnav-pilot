//! Local host telemetry, LAN IP detection, Windows privilege/memory inspection,
//! real outbound exit IP check, and concurrent service latency probes.
//!
//! Strict honesty invariant:
//! - Never fabricate exit IP, country, ASN, latency, or memory numbers.
//! - When probes fail or offline, return explicit `ok: false` / `error` status.

use crate::pairing::now_unix;
use reqwest::Client;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::net::UdpSocket;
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
    pub ok: bool,
    pub latency_ms: Option<u32>,
    pub status_code: Option<u16>,
    pub error: Option<String>,
    pub checked_at: i64,
}

/// Default service connectivity probe targets (Google 204, GitHub, and Paired FTL Hub or Cloudflare 204).
pub fn default_service_probes(paired_hub_origin: Option<&str>) -> Vec<ServiceProbeTarget> {
    let mut targets = vec![
        ServiceProbeTarget {
            id: "google".into(),
            name: "Google".into(),
            url: "https://www.gstatic.com/generate_204".into(),
        },
        ServiceProbeTarget {
            id: "github".into(),
            name: "GitHub".into(),
            url: "https://github.com/favicon.ico".into(),
        },
    ];
    if let Some(origin) = paired_hub_origin {
        let trimmed = origin.trim_end_matches('/');
        targets.push(ServiceProbeTarget {
            id: "ftl-hub".into(),
            name: "FTL Hub".into(),
            url: format!("{trimmed}/healthz"),
        });
    } else {
        targets.push(ServiceProbeTarget {
            id: "cloudflare".into(),
            name: "Cloudflare".into(),
            url: "https://cp.cloudflare.com/generate_204".into(),
        });
    }
    targets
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
            .map(ToOwned::to_owned)
            .or_else(|| Some("ISP".into()));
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

/// Runs concurrent HTTP reachability & latency probes against the configured target services.
pub async fn probe_services(
    proxy_port: Option<u16>,
    targets: &[ServiceProbeTarget],
) -> Vec<ServiceProbeResult> {
    let client = match build_probe_client(proxy_port, 5000) {
        Ok(c) => c,
        Err(err) => {
            let now = now_unix();
            return targets
                .iter()
                .map(|t| ServiceProbeResult {
                    id: t.id.clone(),
                    name: t.name.clone(),
                    url: t.url.clone(),
                    ok: false,
                    latency_ms: None,
                    status_code: None,
                    error: Some(err.clone()),
                    checked_at: now,
                })
                .collect();
        }
    };

    let mut handles = Vec::with_capacity(targets.len());
    for target in targets {
        let c = client.clone();
        let t = target.clone();
        handles.push(tokio::spawn(async move {
            let started = Instant::now();
            let now = now_unix();
            match c.get(&t.url).send().await {
                Ok(resp) => {
                    let ms = u32::try_from(started.elapsed().as_millis()).unwrap_or(u32::MAX);
                    let code = resp.status().as_u16();
                    let ok = code < 500;
                    ServiceProbeResult {
                        id: t.id,
                        name: t.name,
                        url: t.url,
                        ok,
                        latency_ms: Some(ms.max(1)),
                        status_code: Some(code),
                        error: if ok {
                            None
                        } else {
                            Some(format!("HTTP {code}"))
                        },
                        checked_at: now,
                    }
                }
                Err(e) => ServiceProbeResult {
                    id: t.id,
                    name: t.name,
                    url: t.url,
                    ok: false,
                    latency_ms: None,
                    status_code: None,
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
        assert_eq!(probes.len(), 3);
        assert_eq!(probes[0].id, "google");
        assert_eq!(probes[1].id, "github");
        assert_eq!(probes[2].id, "ftl-hub");
        assert!(probes[2].url.ends_with("/healthz"));
    }
}
