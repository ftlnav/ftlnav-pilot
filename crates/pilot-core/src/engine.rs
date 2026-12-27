//! ProxyEngine trait and Mihomo sidecar controller.
//!
//! Security invariants:
//! - Mihomo `external-controller` binds strictly to `127.0.0.1:<free-port>`
//! - Protected with a fresh 32-byte CSPRNG Bearer secret per engine launch
//! - Graceful shutdown + process kill on stop or Drop (no orphaned sidecars)

use anyhow::{Context, Result, anyhow, bail};
use reqwest::Client;
use ring::rand::{SecureRandom, SystemRandom};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::BTreeMap;
use std::net::TcpListener;
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::time::Duration;
use tokio::process::{Child, Command};

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum EngineState {
    Stopped,
    Starting,
    Running,
    Error,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct EngineStatus {
    pub state: EngineState,
    pub engine_name: String,
    pub binary_path: Option<String>,
    pub version: Option<String>,
    pub mixed_port: u16,
    pub allow_lan: bool,
    pub uptime_secs: u64,
    pub controller_addr: Option<String>,
    pub pid: Option<u32>,
    #[serde(default)]
    pub job_object_active: bool,
    pub last_error: Option<String>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ProxyNodeInfo {
    pub name: String,
    pub proxy_type: String,
    pub now: Option<String>,
    pub all: Vec<String>,
    pub alive: bool,
    pub delay_ms: Option<u32>,
    pub logical_slot: Option<String>,
}

fn deserialize_null_default<'de, D, T>(deserializer: D) -> std::result::Result<T, D::Error>
where
    T: Default + Deserialize<'de>,
    D: serde::Deserializer<'de>,
{
    let opt = Option::deserialize(deserializer)?;
    Ok(opt.unwrap_or_default())
}

#[derive(Clone, Debug, Deserialize)]
pub struct MihomoConnectionsResponse {
    #[serde(
        default,
        deserialize_with = "deserialize_null_default",
        rename = "downloadTotal"
    )]
    pub download_total: u64,
    #[serde(
        default,
        deserialize_with = "deserialize_null_default",
        rename = "uploadTotal"
    )]
    pub upload_total: u64,
    #[serde(default, deserialize_with = "deserialize_null_default")]
    pub connections: Vec<MihomoConnection>,
}

#[derive(Clone, Debug, Deserialize)]
pub struct MihomoConnection {
    #[serde(default, deserialize_with = "deserialize_null_default")]
    pub id: String,
    #[serde(default, deserialize_with = "deserialize_null_default")]
    pub upload: u64,
    #[serde(default, deserialize_with = "deserialize_null_default")]
    pub download: u64,
    #[serde(default, deserialize_with = "deserialize_null_default")]
    pub start: String,
    #[serde(default, deserialize_with = "deserialize_null_default")]
    pub chains: Vec<String>,
    #[serde(default, deserialize_with = "deserialize_null_default")]
    pub rule: String,
    #[serde(
        default,
        deserialize_with = "deserialize_null_default",
        rename = "rulePayload"
    )]
    pub rule_payload: String,
    #[serde(default, deserialize_with = "deserialize_null_default")]
    pub metadata: MihomoConnMeta,
}

#[derive(Clone, Debug, Default, Deserialize)]
pub struct MihomoConnMeta {
    #[serde(default, deserialize_with = "deserialize_null_default")]
    pub network: String,
    #[serde(
        default,
        deserialize_with = "deserialize_null_default",
        rename = "type"
    )]
    pub conn_type: String,
    #[serde(
        default,
        deserialize_with = "deserialize_null_default",
        rename = "sourceIP"
    )]
    pub source_ip: String,
    #[serde(
        default,
        deserialize_with = "deserialize_null_default",
        rename = "destinationIP"
    )]
    pub destination_ip: String,
    #[serde(
        default,
        deserialize_with = "deserialize_null_default",
        rename = "sourcePort"
    )]
    pub source_port: String,
    #[serde(
        default,
        deserialize_with = "deserialize_null_default",
        rename = "destinationPort"
    )]
    pub destination_port: String,
    #[serde(default, deserialize_with = "deserialize_null_default")]
    pub host: String,
    #[serde(
        default,
        deserialize_with = "deserialize_null_default",
        rename = "processPath"
    )]
    pub process_path: String,
}

pub fn pick_free_loopback_port() -> Result<u16> {
    let listener = TcpListener::bind("127.0.0.1:0").context("bind ephemeral loopback port")?;
    Ok(listener.local_addr()?.port())
}

pub fn generate_controller_secret() -> Result<String> {
    let mut bytes = [0u8; 32];
    SystemRandom::new()
        .fill(&mut bytes)
        .map_err(|_| anyhow!("CSPRNG failed"))?;
    Ok(hex::encode(bytes))
}

pub fn locate_mihomo_binary(explicit: Option<&Path>) -> Option<PathBuf> {
    if let Some(p) = explicit
        && p.exists()
    {
        return Some(p.to_path_buf());
    }
    if let Ok(env_path) = std::env::var("FTLNAV_PILOT_MIHOMO_BIN") {
        let p = PathBuf::from(env_path);
        if p.exists() {
            return Some(p);
        }
    }
    let names: &[&str] = if cfg!(windows) {
        &["mihomo.exe", "mihomo-windows-amd64.exe"]
    } else if cfg!(target_os = "android") {
        &["libmihomo.so", "mihomo"]
    } else {
        &["mihomo", "mihomo-linux-amd64", "libmihomo.so"]
    };
    if let Ok(exe) = std::env::current_exe()
        && let Some(dir) = exe.parent()
    {
        for name in names {
            let cand = dir.join(name);
            if cand.exists() {
                return Some(cand);
            }
            let sidecar = dir.join("sidecars").join(name);
            if sidecar.exists() {
                return Some(sidecar);
            }
        }
    }
    None
}

#[cfg(windows)]
struct WinJobObject(windows_sys::Win32::Foundation::HANDLE);

#[cfg(windows)]
unsafe impl Send for WinJobObject {}
#[cfg(windows)]
unsafe impl Sync for WinJobObject {}

#[cfg(windows)]
impl WinJobObject {
    fn assign_pid(pid: u32) -> Option<Self> {
        use windows_sys::Win32::Foundation::CloseHandle;
        use windows_sys::Win32::System::JobObjects::{
            AssignProcessToJobObject, CreateJobObjectW, JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE,
            JOBOBJECT_EXTENDED_LIMIT_INFORMATION, JobObjectExtendedLimitInformation,
            SetInformationJobObject,
        };
        use windows_sys::Win32::System::Threading::{
            OpenProcess, PROCESS_SET_QUOTA, PROCESS_TERMINATE,
        };

        unsafe {
            let job = CreateJobObjectW(std::ptr::null(), std::ptr::null());
            if job.is_null() {
                return None;
            }
            let mut info: JOBOBJECT_EXTENDED_LIMIT_INFORMATION = std::mem::zeroed();
            info.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
            let set_ok = SetInformationJobObject(
                job,
                JobObjectExtendedLimitInformation,
                (&info as *const JOBOBJECT_EXTENDED_LIMIT_INFORMATION).cast(),
                std::mem::size_of::<JOBOBJECT_EXTENDED_LIMIT_INFORMATION>() as u32,
            );
            if set_ok == 0 {
                CloseHandle(job);
                return None;
            }
            let proc = OpenProcess(PROCESS_SET_QUOTA | PROCESS_TERMINATE, 0, pid);
            if proc.is_null() {
                CloseHandle(job);
                return None;
            }
            let assigned = AssignProcessToJobObject(job, proc);
            CloseHandle(proc);
            if assigned == 0 {
                CloseHandle(job);
                return None;
            }
            Some(Self(job))
        }
    }
}

#[cfg(windows)]
impl Drop for WinJobObject {
    fn drop(&mut self) {
        if !self.0.is_null() {
            unsafe {
                windows_sys::Win32::Foundation::CloseHandle(self.0);
            }
        }
    }
}

pub struct MihomoEngine {
    runtime_dir: PathBuf,
    binary_path: Option<PathBuf>,
    child: Option<Child>,
    #[cfg(windows)]
    job_object: Option<WinJobObject>,
    state: EngineState,
    version: Option<String>,
    mixed_port: u16,
    allow_lan: bool,
    started_at: Option<i64>,
    controller_port: Option<u16>,
    controller_secret: Option<String>,
    last_error: Option<String>,
    http: Client,
}

impl MihomoEngine {
    pub fn new(runtime_dir: PathBuf, binary_path: Option<PathBuf>, mixed_port: u16) -> Self {
        let http = Client::builder()
            .no_proxy()
            .timeout(Duration::from_secs(5))
            .build()
            .expect("build loopback reqwest client");
        Self {
            runtime_dir,
            binary_path,
            child: None,
            #[cfg(windows)]
            job_object: None,
            state: EngineState::Stopped,
            version: None,
            mixed_port,
            allow_lan: false,
            started_at: None,
            controller_port: None,
            controller_secret: None,
            last_error: None,
            http,
        }
    }

    pub fn set_binary_path(&mut self, path: Option<PathBuf>) {
        self.binary_path = path;
    }

    pub fn set_mixed_port(&mut self, port: u16) {
        self.mixed_port = port;
    }

    pub fn set_allow_lan_flag(&mut self, allow_lan: bool) {
        self.allow_lan = allow_lan;
    }

    pub fn controller_auth_info(&self) -> Option<(u16, String)> {
        if self.state != EngineState::Running {
            return None;
        }
        Some((self.controller_port?, self.controller_secret.clone()?))
    }

    pub fn status(&self) -> EngineStatus {
        let uptime_secs = if self.state == EngineState::Running {
            self.started_at
                .map(|s| crate::pairing::now_unix().saturating_sub(s).max(0) as u64)
                .unwrap_or(0)
        } else {
            0
        };
        EngineStatus {
            state: self.state.clone(),
            engine_name: "mihomo".into(),
            binary_path: self
                .binary_path
                .as_ref()
                .map(|p| p.to_string_lossy().into_owned()),
            version: self.version.clone(),
            mixed_port: self.mixed_port,
            allow_lan: self.allow_lan,
            uptime_secs,
            controller_addr: self.controller_port.map(|p| format!("127.0.0.1:{p}")),
            pid: self.child.as_ref().and_then(Child::id),
            #[cfg(windows)]
            job_object_active: self.job_object.is_some(),
            #[cfg(not(windows))]
            job_object_active: false,
            last_error: self.last_error.clone(),
        }
    }

    pub async fn start_with_yaml(
        &mut self,
        runtime_yaml: &str,
        controller_port: u16,
        controller_secret: String,
    ) -> Result<EngineStatus> {
        self.start_with_yaml_and_tun_fd(runtime_yaml, controller_port, controller_secret, None)
            .await
    }

    pub async fn start_with_yaml_and_tun_fd(
        &mut self,
        runtime_yaml: &str,
        controller_port: u16,
        controller_secret: String,
        inherit_tun_fd: Option<i32>,
    ) -> Result<EngineStatus> {
        self.stop().await?;
        let Some(bin) = locate_mihomo_binary(self.binary_path.as_deref()) else {
            let msg = "Mihomo sidecar binary not found; configure binary path in Settings or set FTLNAV_PILOT_MIHOMO_BIN".to_string();
            self.state = EngineState::Error;
            self.last_error = Some(msg.clone());
            bail!(msg);
        };
        self.binary_path = Some(bin.clone());

        std::fs::create_dir_all(&self.runtime_dir)?;
        let cfg_path = self.runtime_dir.join("runtime-config.yaml");
        std::fs::write(&cfg_path, runtime_yaml.as_bytes())?;

        self.state = EngineState::Starting;
        self.last_error = None;
        self.controller_port = Some(controller_port);
        self.controller_secret = Some(controller_secret.clone());

        let mut cmd = Command::new(&bin);
        cmd.arg("-d")
            .arg(&self.runtime_dir)
            .arg("-f")
            .arg(&cfg_path)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .kill_on_drop(true);
        #[cfg(windows)]
        {
            let _ = inherit_tun_fd;
            const CREATE_NO_WINDOW: u32 = 0x0800_0000;
            cmd.creation_flags(CREATE_NO_WINDOW);
        }
        #[cfg(unix)]
        {
            if let Some(fd) = inherit_tun_fd
                && fd >= 0
            {
                unsafe extern "C" {
                    fn fcntl(fd: i32, cmd: i32, ...) -> i32;
                }
                const F_SETFD: i32 = 2;
                // Clear FD_CLOEXEC in the forked child before execve so Android libmihomo.so
                // directly inherits the VpnService TUN file descriptor.
                unsafe {
                    cmd.pre_exec(move || {
                        let rc = fcntl(fd, F_SETFD, 0);
                        if rc < 0 {
                            return Err(std::io::Error::last_os_error());
                        }
                        Ok(())
                    });
                }
            }
        }
        let child = cmd
            .spawn()
            .with_context(|| format!("spawn mihomo sidecar {:?}", bin))?;
        #[cfg(windows)]
        {
            self.job_object = child.id().and_then(WinJobObject::assign_pid);
        }
        self.child = Some(child);

        // Wait up to 6s for loopback external-controller /version health.
        let base = format!("http://127.0.0.1:{controller_port}");
        let mut ready_version = None;
        for _ in 0..30 {
            if let Some(child) = &mut self.child
                && let Ok(Some(exit)) = child.try_wait()
            {
                let msg = format!("mihomo sidecar exited prematurely with status {exit}");
                self.state = EngineState::Error;
                self.last_error = Some(msg.clone());
                self.child = None;
                bail!(msg);
            }
            if let Ok(resp) = self
                .http
                .get(format!("{base}/version"))
                .bearer_auth(&controller_secret)
                .send()
                .await
                && resp.status().is_success()
                && let Ok(v) = resp.json::<Value>().await
            {
                ready_version = v
                    .get("version")
                    .and_then(Value::as_str)
                    .map(ToOwned::to_owned);
                break;
            }
            tokio::time::sleep(Duration::from_millis(200)).await;
        }

        if let Some(ver) = ready_version {
            self.version = Some(ver);
            self.state = EngineState::Running;
            self.started_at = Some(crate::pairing::now_unix());
            Ok(self.status())
        } else {
            self.stop().await.ok();
            let msg = "timed out waiting for Mihomo loopback controller".to_string();
            self.state = EngineState::Error;
            self.last_error = Some(msg.clone());
            bail!(msg)
        }
    }

    pub async fn stop(&mut self) -> Result<()> {
        if let Some(mut child) = self.child.take() {
            let _ = child.kill().await;
            let _ = child.wait().await;
        }
        #[cfg(windows)]
        {
            self.job_object.take();
        }
        self.state = EngineState::Stopped;
        self.started_at = None;
        self.controller_port = None;
        self.controller_secret = None;
        Ok(())
    }

    pub async fn reload_yaml(&mut self, runtime_yaml: &str) -> Result<()> {
        let (base, secret) = self.controller_auth()?;
        let cfg_path = self.runtime_dir.join("runtime-config.yaml");
        std::fs::write(&cfg_path, runtime_yaml.as_bytes())?;
        let resp = self
            .http
            .put(format!("{base}/configs?force=true"))
            .bearer_auth(&secret)
            .json(&serde_json::json!({ "path": cfg_path.to_string_lossy() }))
            .send()
            .await
            .context("PUT /configs reload")?;
        if !resp.status().is_success() {
            bail!("Mihomo config reload failed: HTTP {}", resp.status());
        }
        Ok(())
    }

    pub async fn list_proxies(&self) -> Result<Vec<ProxyNodeInfo>> {
        let (base, secret) = self.controller_auth()?;
        let resp = self
            .http
            .get(format!("{base}/proxies"))
            .bearer_auth(&secret)
            .send()
            .await
            .context("GET /proxies")?;
        if !resp.status().is_success() {
            bail!("GET /proxies failed: HTTP {}", resp.status());
        }
        let body: Value = resp.json().await?;
        let Some(map) = body.get("proxies").and_then(Value::as_object) else {
            return Ok(Vec::new());
        };
        let mut out = Vec::new();
        for (name, val) in map {
            let proxy_type = val
                .get("type")
                .and_then(Value::as_str)
                .unwrap_or("Unknown")
                .to_string();
            let now = val
                .get("now")
                .and_then(Value::as_str)
                .map(ToOwned::to_owned);
            let all = val
                .get("all")
                .and_then(Value::as_array)
                .map(|arr| {
                    arr.iter()
                        .filter_map(Value::as_str)
                        .map(ToOwned::to_owned)
                        .collect()
                })
                .unwrap_or_default();
            let alive = val.get("alive").and_then(Value::as_bool).unwrap_or(true);
            let delay_ms = val
                .get("history")
                .and_then(Value::as_array)
                .and_then(|arr| arr.last())
                .and_then(|h| h.get("delay"))
                .and_then(Value::as_u64)
                .and_then(|d| if d > 0 { u32::try_from(d).ok() } else { None });
            let logical_slot = crate::profiles::infer_logical_slot(name).map(ToOwned::to_owned);
            out.push(ProxyNodeInfo {
                name: name.clone(),
                proxy_type,
                now,
                all,
                alive,
                delay_ms,
                logical_slot,
            });
        }
        out.sort_by(|a, b| a.name.cmp(&b.name));
        Ok(out)
    }

    pub async fn select_proxy(&self, group: &str, target: &str) -> Result<()> {
        let (base, secret) = self.controller_auth()?;
        let encoded = url::form_urlencoded::byte_serialize(group.as_bytes()).collect::<String>();
        let resp = self
            .http
            .put(format!("{base}/proxies/{encoded}"))
            .bearer_auth(&secret)
            .json(&serde_json::json!({ "name": target }))
            .send()
            .await
            .context("PUT /proxies/{group}")?;
        if !resp.status().is_success() {
            bail!(
                "Mihomo rejected proxy select '{group}' -> '{target}': HTTP {}",
                resp.status()
            );
        }
        Ok(())
    }

    pub async fn test_delay(
        &self,
        proxy_name: &str,
        test_url: &str,
        timeout_ms: u32,
    ) -> Result<u32> {
        let (base, secret) = self.controller_auth()?;
        let encoded =
            url::form_urlencoded::byte_serialize(proxy_name.as_bytes()).collect::<String>();
        let resp = self
            .http
            .get(format!("{base}/proxies/{encoded}/delay"))
            .bearer_auth(&secret)
            .query(&[("url", test_url), ("timeout", &timeout_ms.to_string())])
            .send()
            .await
            .context("GET /proxies/{name}/delay")?;
        if !resp.status().is_success() {
            bail!("delay test failed: HTTP {}", resp.status());
        }
        let body: Value = resp.json().await?;
        let delay = body
            .get("delay")
            .and_then(Value::as_u64)
            .ok_or_else(|| anyhow!("delay field missing"))?;
        Ok(u32::try_from(delay).unwrap_or(u32::MAX))
    }

    pub async fn fetch_connections(&self) -> Result<MihomoConnectionsResponse> {
        let (base, secret) = self.controller_auth()?;
        let resp = self
            .http
            .get(format!("{base}/connections"))
            .bearer_auth(&secret)
            .send()
            .await
            .context("GET /connections")?;
        if !resp.status().is_success() {
            bail!("GET /connections failed: HTTP {}", resp.status());
        }
        Ok(resp.json().await?)
    }

    pub async fn set_mode(&self, mode: &str) -> Result<()> {
        let (base, secret) = self.controller_auth()?;
        let resp = self
            .http
            .patch(format!("{base}/configs"))
            .bearer_auth(&secret)
            .json(&serde_json::json!({ "mode": mode }))
            .send()
            .await
            .context("PATCH /configs mode")?;
        if !resp.status().is_success() {
            bail!("PATCH /configs failed: HTTP {}", resp.status());
        }
        Ok(())
    }

    pub async fn set_log_level(&self, level: &str) -> Result<()> {
        if self.state != EngineState::Running {
            return Ok(());
        }
        let (base, secret) = self.controller_auth()?;
        let resp = self
            .http
            .patch(format!("{base}/configs"))
            .bearer_auth(&secret)
            .json(&serde_json::json!({ "log-level": level }))
            .send()
            .await
            .context("PATCH /configs log-level")?;
        if !resp.status().is_success() {
            bail!("PATCH /configs log-level failed: HTTP {}", resp.status());
        }
        Ok(())
    }

    pub async fn set_allow_lan(&mut self, allow_lan: bool) -> Result<()> {
        self.allow_lan = allow_lan;
        if self.state != EngineState::Running {
            return Ok(());
        }
        let (base, secret) = self.controller_auth()?;
        let bind_addr = if allow_lan { "*" } else { "127.0.0.1" };
        let resp = self
            .http
            .patch(format!("{base}/configs"))
            .bearer_auth(&secret)
            .json(&serde_json::json!({
                "allow-lan": allow_lan,
                "bind-address": bind_addr,
            }))
            .send()
            .await
            .context("PATCH /configs allow-lan")?;
        if !resp.status().is_success() {
            bail!("PATCH /configs allow-lan failed: HTTP {}", resp.status());
        }
        Ok(())
    }

    /// Reads the first NDJSON memory frame from Mihomo's streaming `/memory` endpoint.
    /// Does NOT call `.text()` (which would hang on the infinite stream).
    pub async fn fetch_core_memory_bytes(&self) -> Result<u64> {
        let (base, secret) = self.controller_auth()?;
        let mut resp = self
            .http
            .get(format!("{base}/memory"))
            .bearer_auth(&secret)
            .timeout(Duration::from_secs(2))
            .send()
            .await
            .context("GET /memory")?;
        if !resp.status().is_success() {
            bail!("GET /memory failed: HTTP {}", resp.status());
        }
        let mut buf = Vec::with_capacity(128);
        let deadline = tokio::time::Instant::now() + Duration::from_millis(1800);
        while tokio::time::Instant::now() < deadline {
            let rem = deadline.saturating_duration_since(tokio::time::Instant::now());
            match tokio::time::timeout(rem, resp.chunk()).await {
                Ok(Ok(Some(chunk))) => {
                    buf.extend_from_slice(&chunk);
                    if let Some(pos) = buf.iter().position(|&b| b == b'\n') {
                        let line = std::str::from_utf8(&buf[..pos]).unwrap_or("");
                        if let Ok(v) = serde_json::from_str::<Value>(line)
                            && let Some(inuse) = v.get("inuse").and_then(Value::as_u64)
                        {
                            return Ok(inuse);
                        }
                    }
                    if buf.len() > 4096 {
                        break;
                    }
                }
                _ => break,
            }
        }
        // Try parsing buffer even without trailing newline.
        if let Ok(line) = std::str::from_utf8(&buf)
            && let Ok(v) = serde_json::from_str::<Value>(line.trim())
            && let Some(inuse) = v.get("inuse").and_then(Value::as_u64)
        {
            return Ok(inuse);
        }
        bail!("timed out reading /memory frame")
    }

    pub async fn close_all_connections(&self) -> Result<()> {
        let (base, secret) = self.controller_auth()?;
        let _ = self
            .http
            .delete(format!("{base}/connections"))
            .bearer_auth(&secret)
            .send()
            .await?;
        Ok(())
    }

    pub async fn close_connection(&self, id: &str) -> Result<()> {
        let (base, secret) = self.controller_auth()?;
        let _ = self
            .http
            .delete(format!("{base}/connections/{id}"))
            .bearer_auth(&secret)
            .send()
            .await?;
        Ok(())
    }

    fn controller_auth(&self) -> Result<(String, String)> {
        if self.state != EngineState::Running {
            bail!("Mihomo engine is not running");
        }
        let port = self
            .controller_port
            .ok_or_else(|| anyhow!("missing controller port"))?;
        let secret = self
            .controller_secret
            .clone()
            .ok_or_else(|| anyhow!("missing controller secret"))?;
        Ok((format!("http://127.0.0.1:{port}"), secret))
    }

    pub fn proxy_delay_map(proxies: &[ProxyNodeInfo]) -> BTreeMap<String, u32> {
        proxies
            .iter()
            .filter_map(|p| p.delay_ms.map(|d| (p.name.clone(), d)))
            .collect()
    }
}
