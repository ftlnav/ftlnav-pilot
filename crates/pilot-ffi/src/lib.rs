//! In-process C-ABI FFI bridge for FTL Nav Pilot (ADR-0012).
//!
//! Used directly by Flutter `dart:ffi` on both Windows (`pilot_core_ffi.dll`) and
//! Android (`libpilot_core_ffi.so`), eliminating the secondary HTTP daemon process
//! while keeping 100% of `ftlnav-pilot-core` shared across desktop and mobile.

use anyhow::Result;
use ftlnav_pilot_core::network::ServiceProbeEntry;
use ftlnav_pilot_core::pairing::PairingNetworkOptions;
use ftlnav_pilot_core::{PilotCore, PilotSettings, WindowBounds};
use serde::Deserialize;
use serde_json::{Value, json};
use std::ffi::{CStr, CString, c_char, c_void};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::path::PathBuf;
use std::time::Duration;
use uuid::Uuid;

struct PilotFfiHandle {
    runtime: tokio::runtime::Runtime,
    core: PilotCore,
    poller: tokio::task::JoinHandle<()>,
}

#[derive(Deserialize)]
#[serde(tag = "command", rename_all = "snake_case")]
enum FfiRequest {
    Overview,
    Logs,
    ClearLogs,
    UpdateSettings {
        settings: PilotSettings,
    },
    SetRoutingMode {
        mode: String,
    },
    SetAllowLan {
        enabled: bool,
    },
    SetAutoStart {
        enabled: bool,
    },
    SetTun {
        enabled: bool,
    },
    RelaunchElevated,
    SetDnsCapture {
        enabled: bool,
    },
    SaveWindowBounds {
        bounds: WindowBounds,
    },
    RefreshExitIp {
        mode: Option<String>,
    },
    RefreshProbes,
    ProbeSingleService {
        id: String,
    },
    SaveServiceProbes {
        service_probes: Vec<ServiceProbeEntry>,
    },
    ResetServiceProbes,
    StartEngine,
    StopEngine,
    SetSystemProxy {
        enabled: bool,
    },
    ListProxies,
    SelectProxy {
        group: String,
        target: String,
    },
    TestDelay {
        proxy_name: String,
    },
    BatchTestDelays {
        group_name: String,
    },
    CloseAllConnections,
    CloseConnection {
        id: String,
    },
    PairBegin {
        input: String,
        hub_verify_key: Option<String>,
    },
    PairFinish {
        pending_id: String,
        label: Option<String>,
    },
    PairCancel {
        pending_id: String,
    },
    ImportYaml {
        name: String,
        yaml: String,
    },
    ImportUris {
        name: String,
        uris: String,
    },
    ImportUrl {
        name: String,
        url: String,
    },
    ActivateProfile {
        profile_id: String,
    },
    SyncProfile {
        profile_id: String,
    },
    DeleteProfile {
        profile_id: String,
    },
    AttachMobileTunFd {
        fd: i32,
        mtu: u32,
    },
    DetachMobileTunFd,
    MobileTunStatus,
    SetMihomoBinaryPath {
        path: String,
    },
    FleetSnapshot {
        profile_id: Option<String>,
        window: Option<String>,
    },
    FleetRoutingExplain {
        profile_id: Option<String>,
        target: String,
        policy: Option<String>,
    },
    FleetOperatePlan {
        profile_id: Option<String>,
        action: String,
        resource_id: Option<String>,
        #[serde(default)]
        payload: Value,
    },
    FleetOperateCommit {
        profile_id: Option<String>,
        plan_id: String,
        #[serde(default)]
        confirm_high_risk: bool,
        #[serde(default)]
        biometric_attested: bool,
    },
    AddRuleOverride {
        rule: String,
    },
    RemoveRuleOverride {
        rule: String,
    },
    ExplainLocalRule {
        target: String,
    },
    QueryLedger {
        window: String,
    },
    ClearLedger,
    RunLeakCheck,
    CheckForUpdates,
    SyncPilotPrefs {
        direction: String,
        profile_id: Option<String>,
    },
}

fn c_string_from_json(value: Value) -> *mut c_char {
    let raw = value.to_string().replace('\0', "");
    CString::new(raw)
        .unwrap_or_else(|_| CString::new(r#"{"ok":false,"error":"ffi_encoding_error"}"#).unwrap())
        .into_raw()
}

async fn dispatch(handle: &PilotFfiHandle, req: FfiRequest) -> Result<Value> {
    let core = &handle.core;
    match req {
        FfiRequest::Overview => {
            let _ = core.poll_telemetry_once().await;
            Ok(serde_json::to_value(core.overview().await)?)
        }
        FfiRequest::Logs => Ok(serde_json::to_value(core.logs().await)?),
        FfiRequest::ClearLogs => {
            core.clear_logs().await;
            Ok(json!({ "cleared": true }))
        }
        FfiRequest::UpdateSettings { settings } => {
            Ok(serde_json::to_value(core.update_settings(settings).await?)?)
        }
        FfiRequest::SetRoutingMode { mode } => {
            Ok(serde_json::to_value(core.set_routing_mode(&mode).await?)?)
        }
        FfiRequest::SetAllowLan { enabled } => {
            Ok(serde_json::to_value(core.set_allow_lan(enabled).await?)?)
        }
        FfiRequest::SetAutoStart { enabled } => {
            Ok(serde_json::to_value(core.set_auto_start(enabled).await?)?)
        }
        FfiRequest::SetTun { enabled } => Ok(serde_json::to_value(core.set_tun(enabled).await?)?),
        FfiRequest::RelaunchElevated => {
            let _ = core.stop_engine().await;
            ftlnav_pilot_core::network::relaunch_elevated_for_tun()?;
            Ok(json!({ "relaunching": true }))
        }
        FfiRequest::SetDnsCapture { enabled } => {
            Ok(serde_json::to_value(core.set_dns_capture(enabled).await?)?)
        }
        FfiRequest::SaveWindowBounds { bounds } => {
            core.save_window_bounds(bounds).await?;
            Ok(json!({ "saved": true }))
        }
        FfiRequest::RefreshExitIp { mode } => {
            Ok(serde_json::to_value(core.refresh_exit_ip(mode).await?)?)
        }
        FfiRequest::RefreshProbes => {
            Ok(serde_json::to_value(core.refresh_service_probes().await?)?)
        }
        FfiRequest::ProbeSingleService { id } => {
            Ok(serde_json::to_value(core.probe_single_service(&id).await?)?)
        }
        FfiRequest::SaveServiceProbes { service_probes } => {
            let (probes, revision, sync_status) = core.save_service_probes(service_probes).await?;
            Ok(json!({
                "service_probes": probes,
                "revision": revision,
                "sync_status": sync_status,
            }))
        }
        FfiRequest::ResetServiceProbes => {
            let (probes, revision, sync_status) = core.reset_service_probes().await?;
            Ok(json!({
                "service_probes": probes,
                "revision": revision,
                "sync_status": sync_status,
            }))
        }
        FfiRequest::StartEngine => Ok(serde_json::to_value(core.start_engine().await?)?),
        FfiRequest::StopEngine => Ok(serde_json::to_value(core.stop_engine().await?)?),
        FfiRequest::SetSystemProxy { enabled } => {
            Ok(serde_json::to_value(core.set_system_proxy(enabled).await?)?)
        }
        FfiRequest::ListProxies => Ok(serde_json::to_value(core.list_proxies().await?)?),
        FfiRequest::SelectProxy { group, target } => {
            core.select_proxy(group, target).await?;
            Ok(json!({ "selected": true }))
        }
        FfiRequest::TestDelay { proxy_name } => {
            let ms = core.test_proxy_delay(proxy_name).await?;
            Ok(json!({ "delay_ms": ms }))
        }
        FfiRequest::BatchTestDelays { group_name } => Ok(serde_json::to_value(
            core.batch_test_group_delays(group_name).await?,
        )?),
        FfiRequest::CloseAllConnections => {
            core.close_all_connections().await?;
            Ok(json!({ "closed_all": true }))
        }
        FfiRequest::CloseConnection { id } => {
            core.close_connection(id).await?;
            Ok(json!({ "closed": true }))
        }
        FfiRequest::PairBegin {
            input,
            hub_verify_key,
        } => {
            let key_opt = hub_verify_key
                .as_deref()
                .map(str::trim)
                .filter(|s| !s.is_empty());
            Ok(serde_json::to_value(
                core.begin_native_pairing(&input, key_opt, PairingNetworkOptions::default())
                    .await?,
            )?)
        }
        FfiRequest::PairFinish { pending_id, label } => {
            let id = Uuid::parse_str(&pending_id)?;
            Ok(serde_json::to_value(
                core.finish_native_pairing(id, label).await?,
            )?)
        }
        FfiRequest::PairCancel { pending_id } => {
            let id = Uuid::parse_str(&pending_id)?;
            core.cancel_pending_pairing(id).await;
            Ok(json!({ "cancelled": true }))
        }
        FfiRequest::ImportYaml { name, yaml } => {
            Ok(serde_json::to_value(core.import_local_yaml(name, yaml).await?)?)
        }
        FfiRequest::ImportUris { name, uris } => {
            Ok(serde_json::to_value(core.import_direct_uris(name, uris).await?)?)
        }
        FfiRequest::ImportUrl { name, url } => Ok(serde_json::to_value(
            core.import_clash_subscription_url(name, url, PairingNetworkOptions::default())
                .await?,
        )?),
        FfiRequest::ActivateProfile { profile_id } => {
            let id = Uuid::parse_str(&profile_id)?;
            Ok(serde_json::to_value(core.activate_profile(id).await?)?)
        }
        FfiRequest::SyncProfile { profile_id } => {
            let id = Uuid::parse_str(&profile_id)?;
            Ok(serde_json::to_value(core.sync_profile(id).await?)?)
        }
        FfiRequest::DeleteProfile { profile_id } => {
            let id = Uuid::parse_str(&profile_id)?;
            core.delete_profile(id).await?;
            Ok(json!({ "deleted": profile_id }))
        }
        FfiRequest::AttachMobileTunFd { fd, mtu } => {
            core.attach_mobile_tun_fd(fd, mtu).await?;
            Ok(json!({ "attached": true, "fd": fd, "mtu": mtu }))
        }
        FfiRequest::DetachMobileTunFd => {
            core.detach_mobile_tun_fd().await;
            Ok(json!({ "attached": false }))
        }
        FfiRequest::MobileTunStatus => {
            let current = core.mobile_tun_status().await;
            Ok(match current {
                Some((fd, mtu)) => json!({ "attached": true, "fd": fd, "mtu": mtu }),
                None => json!({ "attached": false }),
            })
        }
        FfiRequest::SetMihomoBinaryPath { path } => {
            let p = PathBuf::from(path.trim());
            let exists = p.exists();
            core.set_runtime_mihomo_binary(p).await;
            Ok(json!({ "configured": true, "exists": exists }))
        }
        FfiRequest::FleetSnapshot { profile_id, window } => {
            let pid = profile_id
                .as_deref()
                .filter(|s| !s.is_empty())
                .map(Uuid::parse_str)
                .transpose()?;
            core.fetch_fleet_snapshot(pid, window).await
        }
        FfiRequest::FleetRoutingExplain {
            profile_id,
            target,
            policy,
        } => {
            let pid = profile_id
                .as_deref()
                .filter(|s| !s.is_empty())
                .map(Uuid::parse_str)
                .transpose()?;
            core.fetch_fleet_routing_explain(pid, target, policy).await
        }
        FfiRequest::FleetOperatePlan {
            profile_id,
            action,
            resource_id,
            payload,
        } => {
            let pid = profile_id
                .as_deref()
                .filter(|s| !s.is_empty())
                .map(Uuid::parse_str)
                .transpose()?;
            core.fleet_operate_plan(pid, action, resource_id, payload)
                .await
        }
        FfiRequest::FleetOperateCommit {
            profile_id,
            plan_id,
            confirm_high_risk,
            biometric_attested,
        } => {
            let pid = profile_id
                .as_deref()
                .filter(|s| !s.is_empty())
                .map(Uuid::parse_str)
                .transpose()?;
            core.fleet_operate_commit(pid, plan_id, confirm_high_risk, biometric_attested)
                .await
        }
        FfiRequest::AddRuleOverride { rule } => {
            Ok(serde_json::to_value(core.add_rule_override(rule).await?)?)
        }
        FfiRequest::RemoveRuleOverride { rule } => {
            Ok(serde_json::to_value(core.remove_rule_override(rule).await?)?)
        }
        FfiRequest::ExplainLocalRule { target } => {
            Ok(serde_json::to_value(core.explain_local_rule(target).await)?)
        }
        FfiRequest::QueryLedger { window } => {
            Ok(serde_json::to_value(core.query_ledger(&window).await)?)
        }
        FfiRequest::ClearLedger => {
            core.clear_ledger().await;
            Ok(json!({ "cleared": true }))
        }
        FfiRequest::RunLeakCheck => Ok(serde_json::to_value(core.run_leak_check().await)?),
        FfiRequest::CheckForUpdates => Ok(serde_json::to_value(core.check_for_updates().await)?),
        FfiRequest::SyncPilotPrefs {
            direction,
            profile_id,
        } => {
            let pid = profile_id
                .as_deref()
                .filter(|s| !s.is_empty())
                .map(Uuid::parse_str)
                .transpose()?;
            core.sync_pilot_prefs(&direction, pid).await
        }
    }
}

static VERSION_CSTR: &[u8] = concat!(env!("CARGO_PKG_VERSION"), "\0").as_bytes();

/// Returns a static NUL-terminated crate version string. Do not free.
#[unsafe(no_mangle)]
pub extern "C" fn pilot_ffi_version() -> *const c_char {
    VERSION_CSTR.as_ptr() as *const c_char
}

/// Initializes an in-process `PilotCore` runtime and returns an opaque handle.
/// Pass `NULL` or empty string for default OS data directory.
/// Invalid UTF-8 returns NULL (fail-closed). Caller must serialize `invoke` and `shutdown`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pilot_ffi_init(data_dir_utf8: *const c_char) -> *mut c_void {
    catch_unwind(AssertUnwindSafe(|| {
        let data_dir = if data_dir_utf8.is_null() {
            None
        } else {
            let Ok(s) = (unsafe { CStr::from_ptr(data_dir_utf8) }).to_str() else {
                return std::ptr::null_mut();
            };
            let trimmed = s.trim();
            if trimmed.is_empty() {
                None
            } else {
                Some(PathBuf::from(trimmed))
            }
        };

        let Ok(runtime) = tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .thread_name("pilot-ffi-rt")
            .enable_all()
            .build()
        else {
            return std::ptr::null_mut();
        };

        let Ok(core) = PilotCore::open(data_dir) else {
            return std::ptr::null_mut();
        };

        let poller_core = core.clone();
        let poller = runtime.spawn(async move {
            let mut tick = tokio::time::interval(Duration::from_millis(1000));
            loop {
                tick.tick().await;
                let _ = poller_core.poll_telemetry_once().await;
            }
        });

        Box::into_raw(Box::new(PilotFfiHandle {
            runtime,
            core,
            poller,
        })) as *mut c_void
    }))
    .unwrap_or(std::ptr::null_mut())
}

/// Executes a JSON-encoded FFI command synchronously on the handle's Tokio runtime.
/// Caller MUST release the returned pointer with `pilot_ffi_free_string`.
/// Caller MUST NOT invoke concurrently with `pilot_ffi_shutdown`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pilot_ffi_invoke(
    handle: *mut c_void,
    request_json_utf8: *const c_char,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        if handle.is_null() {
            return c_string_from_json(json!({ "ok": false, "error": "null_ffi_handle" }));
        }
        if request_json_utf8.is_null() {
            return c_string_from_json(json!({ "ok": false, "error": "null_request_json" }));
        }
        let handle_ref = unsafe { &*(handle as *const PilotFfiHandle) };
        let Ok(req_str) = (unsafe { CStr::from_ptr(request_json_utf8) }).to_str() else {
            return c_string_from_json(json!({ "ok": false, "error": "invalid_utf8_request" }));
        };
        let req: FfiRequest = match serde_json::from_str(req_str) {
            Ok(r) => r,
            Err(e) => {
                return c_string_from_json(
                    json!({ "ok": false, "error": format!("bad_request: {e}") }),
                );
            }
        };
        let resp = handle_ref.runtime.block_on(dispatch(handle_ref, req));
        match resp {
            Ok(data) => c_string_from_json(json!({ "ok": true, "data": data })),
            Err(e) => c_string_from_json(json!({ "ok": false, "error": e.to_string() })),
        }
    }))
    .unwrap_or_else(|_| c_string_from_json(json!({ "ok": false, "error": "ffi_panic_caught" })))
}

/// Allocates a buffer of `len` bytes for Dart FFI callers (zero external Dart packages needed).
#[unsafe(no_mangle)]
pub extern "C" fn pilot_ffi_alloc(len: usize) -> *mut u8 {
    let mut v = Vec::<u8>::with_capacity(len.max(1));
    v.resize(len.max(1), 0);
    let ptr = v.as_mut_ptr();
    std::mem::forget(v);
    ptr
}

/// Frees a buffer previously allocated via `pilot_ffi_alloc`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pilot_ffi_free_bytes(ptr: *mut u8, len: usize) {
    if !ptr.is_null() {
        let cap = len.max(1);
        unsafe {
            let _ = Vec::from_raw_parts(ptr, cap, cap);
        }
    }
}

/// Releases a string previously returned by `pilot_ffi_invoke`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pilot_ffi_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        unsafe {
            let _ = CString::from_raw(ptr);
        }
    }
}

/// Gracefully stops any running proxy engine, restores system proxy, and destroys the handle.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pilot_ffi_shutdown(handle: *mut c_void) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if handle.is_null() {
            return;
        }
        let boxed = unsafe { Box::from_raw(handle as *mut PilotFfiHandle) };
        boxed.poller.abort();
        let _ = boxed.runtime.block_on(boxed.core.stop_engine());
        drop(boxed);
    }));
}

#[cfg(test)]
mod tests {
    use super::*;

    fn invoke_json(h: *mut c_void, payload: Value) -> Value {
        let req = CString::new(payload.to_string()).unwrap();
        let raw = unsafe { pilot_ffi_invoke(h, req.as_ptr()) };
        assert!(!raw.is_null());
        let text = unsafe { CStr::from_ptr(raw) }.to_str().unwrap().to_string();
        unsafe { pilot_ffi_free_string(raw) };
        serde_json::from_str(&text).unwrap()
    }

    #[test]
    fn c_abi_full_lifecycle_and_mobile_tun_roundtrip() {
        let dir = std::env::temp_dir().join(format!("pilot-ffi-cabi-{}", Uuid::new_v4()));
        let dir_c = CString::new(dir.to_string_lossy().as_ref()).unwrap();
        let handle = unsafe { pilot_ffi_init(dir_c.as_ptr()) };
        assert!(!handle.is_null());

        let ver = unsafe { CStr::from_ptr(pilot_ffi_version()) }
            .to_str()
            .unwrap();
        assert!(!ver.is_empty());

        let ov = invoke_json(handle, json!({ "command": "overview" }));
        assert_eq!(ov["ok"], true);
        assert_eq!(ov["data"]["license"], "GPL-3.0-only");
        assert!(ov["data"]["service_probes_catalog"].as_array().unwrap().len() >= 13);

        let mode = invoke_json(handle, json!({ "command": "set_routing_mode", "mode": "global" }));
        assert_eq!(mode["ok"], true);
        assert_eq!(mode["data"]["routing_mode"], "global");

        let sample_yaml = "mixed-port: 17890\nmode: rule\nproxies:\n  - name: NodeA\n    type: socks5\n    server: 127.0.0.1\n    port: 1080\nproxy-groups:\n  - name: PROXY\n    type: select\n    proxies: [NodeA, DIRECT]\nrules:\n  - MATCH,PROXY\n";
        let imp = invoke_json(
            handle,
            json!({ "command": "import_yaml", "name": "FFI Test", "yaml": sample_yaml }),
        );
        assert_eq!(imp["ok"], true);
        let pid = imp["data"]["id"].as_str().unwrap().to_string();

        let del = invoke_json(handle, json!({ "command": "delete_profile", "profile_id": pid }));
        assert_eq!(del["ok"], true);

        let tun = invoke_json(
            handle,
            json!({ "command": "attach_mobile_tun_fd", "fd": 77, "mtu": 1500 }),
        );
        assert_eq!(tun["ok"], true);
        assert_eq!(tun["data"]["fd"], 77);

        let st = invoke_json(handle, json!({ "command": "mobile_tun_status" }));
        assert_eq!(st["data"]["attached"], true);

        let det = invoke_json(handle, json!({ "command": "detach_mobile_tun_fd" }));
        assert_eq!(det["data"]["attached"], false);

        let bad = invoke_json(handle, json!({ "command": "nonexistent_cmd" }));
        assert_eq!(bad["ok"], false);

        unsafe { pilot_ffi_shutdown(handle) };
        let _ = std::fs::remove_dir_all(&dir);
    }
}
