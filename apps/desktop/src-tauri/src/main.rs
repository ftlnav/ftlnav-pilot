#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use ftlnav_pilot_core::engine::{EngineStatus, ProxyNodeInfo};
use ftlnav_pilot_core::network::{ExitIpInfo, ServiceProbeEntry, ServiceProbeResult};
use ftlnav_pilot_core::pairing::PairingNetworkOptions;
use ftlnav_pilot_core::profiles::ProfileEntry;
use ftlnav_pilot_core::system_proxy::SystemProxyStatus;
use ftlnav_pilot_core::telemetry::LogEntry;
use ftlnav_pilot_core::{
    PendingPairingSummary, PilotCore, PilotOverview, PilotSettings, WindowBounds,
};
use std::collections::BTreeMap;
use std::io::Write as _;
use std::net::{TcpListener, TcpStream};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use tauri::menu::{Menu, MenuItem};
use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
use tauri::{AppHandle, Manager, PhysicalPosition, PhysicalSize, State, WindowEvent};
use uuid::Uuid;

#[derive(Clone)]
struct InstanceLockState(Arc<Mutex<Option<TcpListener>>>);

#[derive(Clone)]
struct CloseToTrayFlag(Arc<AtomicBool>);

fn err_str(e: impl std::fmt::Display) -> String {
    e.to_string()
}

#[tauri::command]
async fn pilot_overview(core: State<'_, PilotCore>) -> Result<PilotOverview, String> {
    let _ = core.poll_telemetry_once().await;
    Ok(core.overview().await)
}

#[tauri::command]
async fn pilot_logs(core: State<'_, PilotCore>) -> Result<Vec<LogEntry>, String> {
    Ok(core.logs().await)
}

#[tauri::command]
async fn pilot_clear_logs(core: State<'_, PilotCore>) -> Result<(), String> {
    core.clear_logs().await;
    Ok(())
}

#[tauri::command]
async fn pilot_update_settings(
    core: State<'_, PilotCore>,
    close_flag: State<'_, CloseToTrayFlag>,
    settings: PilotSettings,
) -> Result<PilotSettings, String> {
    let saved = core.update_settings(settings).await.map_err(err_str)?;
    close_flag.0.store(saved.close_to_tray, Ordering::Relaxed);
    Ok(saved)
}

#[tauri::command]
async fn pilot_set_routing_mode(
    core: State<'_, PilotCore>,
    mode: String,
) -> Result<PilotSettings, String> {
    core.set_routing_mode(&mode).await.map_err(err_str)
}

#[tauri::command]
async fn pilot_set_allow_lan(
    core: State<'_, PilotCore>,
    enabled: bool,
) -> Result<PilotSettings, String> {
    core.set_allow_lan(enabled).await.map_err(err_str)
}

#[tauri::command]
async fn pilot_set_tun(core: State<'_, PilotCore>, enabled: bool) -> Result<PilotSettings, String> {
    core.set_tun(enabled).await.map_err(err_str)
}

#[tauri::command]
async fn pilot_set_auto_start(
    core: State<'_, PilotCore>,
    enabled: bool,
) -> Result<PilotSettings, String> {
    core.set_auto_start(enabled).await.map_err(err_str)
}

#[tauri::command]
async fn pilot_relaunch_elevated(
    app: AppHandle,
    core: State<'_, PilotCore>,
    lock_state: State<'_, InstanceLockState>,
) -> Result<(), String> {
    let _ = core.stop_engine().await;
    if let Ok(mut guard) = lock_state.0.lock() {
        guard.take();
    }
    ftlnav_pilot_core::network::relaunch_elevated_for_tun().map_err(err_str)?;
    app.exit(0);
    Ok(())
}

#[tauri::command]
async fn pilot_set_dns_capture(
    core: State<'_, PilotCore>,
    enabled: bool,
) -> Result<PilotSettings, String> {
    core.set_dns_capture(enabled).await.map_err(err_str)
}

#[tauri::command]
async fn pilot_refresh_exit_ip(
    core: State<'_, PilotCore>,
    mode: Option<String>,
) -> Result<ExitIpInfo, String> {
    core.refresh_exit_ip(mode).await.map_err(err_str)
}

#[tauri::command]
async fn pilot_refresh_probes(
    core: State<'_, PilotCore>,
) -> Result<Vec<ServiceProbeResult>, String> {
    core.refresh_service_probes().await.map_err(err_str)
}

#[tauri::command]
async fn pilot_probe_single_service(
    core: State<'_, PilotCore>,
    id: String,
) -> Result<ServiceProbeResult, String> {
    core.probe_single_service(&id).await.map_err(err_str)
}

#[tauri::command]
async fn pilot_save_service_probes(
    core: State<'_, PilotCore>,
    service_probes: Vec<ServiceProbeEntry>,
) -> Result<serde_json::Value, String> {
    let (probes, revision, sync_status) = core
        .save_service_probes(service_probes)
        .await
        .map_err(err_str)?;
    Ok(serde_json::json!({
        "service_probes": probes,
        "revision": revision,
        "sync_status": sync_status,
    }))
}

#[tauri::command]
async fn pilot_reset_service_probes(
    core: State<'_, PilotCore>,
) -> Result<serde_json::Value, String> {
    let (probes, revision, sync_status) = core.reset_service_probes().await.map_err(err_str)?;
    Ok(serde_json::json!({
        "service_probes": probes,
        "revision": revision,
        "sync_status": sync_status,
    }))
}

#[tauri::command]
fn pilot_window_show(app: AppHandle) -> Result<(), String> {
    if let Some(window) = app.get_webview_window("main") {
        let _ = window.show();
        let _ = window.set_focus();
    }
    Ok(())
}

#[tauri::command]
fn pilot_window_start_drag(app: AppHandle) -> Result<(), String> {
    if let Some(window) = app.get_webview_window("main") {
        window.start_dragging().map_err(err_str)?;
    }
    Ok(())
}

#[tauri::command]
fn pilot_window_minimize(app: AppHandle) -> Result<(), String> {
    if let Some(window) = app.get_webview_window("main") {
        window.minimize().map_err(err_str)?;
    }
    Ok(())
}

#[tauri::command]
fn pilot_window_toggle_maximize(app: AppHandle) -> Result<bool, String> {
    if let Some(window) = app.get_webview_window("main") {
        let is_max = window.is_maximized().unwrap_or(false);
        if is_max {
            window.unmaximize().map_err(err_str)?;
            return Ok(false);
        } else {
            window.maximize().map_err(err_str)?;
            return Ok(true);
        }
    }
    Ok(false)
}

#[tauri::command]
fn pilot_window_is_maximized(app: AppHandle) -> Result<bool, String> {
    if let Some(window) = app.get_webview_window("main") {
        return Ok(window.is_maximized().unwrap_or(false));
    }
    Ok(false)
}

#[tauri::command]
fn pilot_window_set_always_on_top(app: AppHandle, enabled: bool) -> Result<bool, String> {
    if let Some(window) = app.get_webview_window("main") {
        window.set_always_on_top(enabled).map_err(err_str)?;
        return Ok(enabled);
    }
    Ok(false)
}

#[tauri::command]
async fn pilot_window_close(
    app: AppHandle,
    core: State<'_, PilotCore>,
    close_flag: State<'_, CloseToTrayFlag>,
) -> Result<(), String> {
    if close_flag.0.load(Ordering::Relaxed) {
        if let Some(window) = app.get_webview_window("main") {
            let _ = window.hide();
        }
        return Ok(());
    }
    let _ = core.stop_engine().await;
    app.exit(0);
    Ok(())
}

#[tauri::command]
async fn pilot_batch_test_delays(
    core: State<'_, PilotCore>,
    group_name: String,
) -> Result<BTreeMap<String, Option<u32>>, String> {
    core.batch_test_group_delays(group_name)
        .await
        .map_err(err_str)
}

#[tauri::command]
async fn pilot_start_engine(core: State<'_, PilotCore>) -> Result<EngineStatus, String> {
    core.start_engine().await.map_err(err_str)
}

#[tauri::command]
async fn pilot_stop_engine(core: State<'_, PilotCore>) -> Result<EngineStatus, String> {
    core.stop_engine().await.map_err(err_str)
}

#[tauri::command]
async fn pilot_set_system_proxy(
    core: State<'_, PilotCore>,
    enabled: bool,
) -> Result<SystemProxyStatus, String> {
    core.set_system_proxy(enabled).await.map_err(err_str)
}

#[tauri::command]
async fn pilot_list_proxies(core: State<'_, PilotCore>) -> Result<Vec<ProxyNodeInfo>, String> {
    core.list_proxies().await.map_err(err_str)
}

#[tauri::command]
async fn pilot_select_proxy(
    core: State<'_, PilotCore>,
    group: String,
    target: String,
) -> Result<(), String> {
    core.select_proxy(group, target).await.map_err(err_str)
}

#[tauri::command]
async fn pilot_test_delay(core: State<'_, PilotCore>, proxy_name: String) -> Result<u32, String> {
    core.test_proxy_delay(proxy_name).await.map_err(err_str)
}

#[tauri::command]
async fn pilot_close_all_connections(core: State<'_, PilotCore>) -> Result<(), String> {
    core.close_all_connections().await.map_err(err_str)
}

#[tauri::command]
async fn pilot_close_connection(core: State<'_, PilotCore>, id: String) -> Result<(), String> {
    core.close_connection(id).await.map_err(err_str)
}

#[tauri::command]
async fn pilot_pair_begin(
    core: State<'_, PilotCore>,
    input: String,
    hub_verify_key: Option<String>,
) -> Result<PendingPairingSummary, String> {
    core.begin_native_pairing(
        &input,
        hub_verify_key.as_deref(),
        PairingNetworkOptions::default(),
    )
    .await
    .map_err(err_str)
}

#[tauri::command]
async fn pilot_pair_finish(
    core: State<'_, PilotCore>,
    pending_id: String,
    label: Option<String>,
) -> Result<ProfileEntry, String> {
    let id = Uuid::parse_str(&pending_id).map_err(|e| e.to_string())?;
    core.finish_native_pairing(id, label).await.map_err(err_str)
}

#[tauri::command]
async fn pilot_pair_cancel(core: State<'_, PilotCore>, pending_id: String) -> Result<(), String> {
    let id = Uuid::parse_str(&pending_id).map_err(|e| e.to_string())?;
    core.cancel_pending_pairing(id).await;
    Ok(())
}

#[tauri::command]
async fn pilot_import_yaml(
    core: State<'_, PilotCore>,
    name: String,
    yaml: String,
) -> Result<ProfileEntry, String> {
    core.import_local_yaml(name, yaml).await.map_err(err_str)
}

#[tauri::command]
async fn pilot_import_uris(
    core: State<'_, PilotCore>,
    name: String,
    uris: String,
) -> Result<ProfileEntry, String> {
    core.import_direct_uris(name, uris).await.map_err(err_str)
}

#[tauri::command]
async fn pilot_import_url(
    core: State<'_, PilotCore>,
    name: String,
    url: String,
) -> Result<ProfileEntry, String> {
    core.import_clash_subscription_url(name, url, PairingNetworkOptions::default())
        .await
        .map_err(err_str)
}

#[tauri::command]
async fn pilot_activate_profile(
    core: State<'_, PilotCore>,
    profile_id: String,
) -> Result<ProfileEntry, String> {
    let id = Uuid::parse_str(&profile_id).map_err(|e| e.to_string())?;
    core.activate_profile(id).await.map_err(err_str)
}

#[tauri::command]
async fn pilot_sync_profile(
    core: State<'_, PilotCore>,
    profile_id: String,
) -> Result<ProfileEntry, String> {
    let id = Uuid::parse_str(&profile_id).map_err(|e| e.to_string())?;
    core.sync_profile(id).await.map_err(err_str)
}

#[tauri::command]
async fn pilot_delete_profile(
    core: State<'_, PilotCore>,
    profile_id: String,
) -> Result<(), String> {
    let id = Uuid::parse_str(&profile_id).map_err(|e| e.to_string())?;
    core.delete_profile(id).await.map_err(err_str)
}

fn show_main(app: &AppHandle) {
    if let Some(window) = app.get_webview_window("main") {
        let _ = window.show();
        let _ = window.unminimize();
        let _ = window.set_focus();
    }
}

fn instance_lock_port() -> u16 {
    std::env::var("FTLNAV_PILOT_INSTANCE_LOCK_PORT")
        .ok()
        .and_then(|v| v.parse().ok())
        .unwrap_or(48791)
}

fn acquire_single_instance_lock() -> Option<std::net::TcpListener> {
    let port = instance_lock_port();
    if let Ok(listener) = std::net::TcpListener::bind(("127.0.0.1", port)) {
        return Some(listener);
    }
    // Second launch: nudge the already-running Pilot instance to show & focus its main window.
    if let Ok(mut stream) = TcpStream::connect(("127.0.0.1", port)) {
        let _ = stream.write_all(b"WAKE\n");
        let _ = stream.flush();
    }
    None
}

fn main() {
    let enable_tun_arg = std::env::args().any(|a| a == "--enable-tun");
    let single_instance_listener = match acquire_single_instance_lock() {
        Some(listener) => listener,
        None => {
            eprintln!("FTL Nav Pilot is already running; sent WAKE signal.");
            std::process::exit(0);
        }
    };
    let wake_listener = single_instance_listener.try_clone().ok();
    let single_instance_guard =
        InstanceLockState(Arc::new(Mutex::new(Some(single_instance_listener))));
    let core = PilotCore::open(None).expect("open FTL Nav Pilot core");
    let initial_overview = tauri::async_runtime::block_on(core.overview());
    let close_to_tray = CloseToTrayFlag(Arc::new(AtomicBool::new(
        initial_overview.settings.close_to_tray,
    )));
    let initial_bounds = initial_overview.settings.window_bounds.clone();
    let boot_core = core.clone();
    let poller = core.clone();
    let tray_core = core.clone();
    let close_core = core.clone();
    let close_flag_evt = close_to_tray.clone();
    let bounds_core = core.clone();

    tauri::Builder::default()
        .manage(core)
        .manage(single_instance_guard)
        .manage(close_to_tray)
        .invoke_handler(tauri::generate_handler![
            pilot_overview,
            pilot_logs,
            pilot_clear_logs,
            pilot_update_settings,
            pilot_set_routing_mode,
            pilot_set_allow_lan,
            pilot_set_auto_start,
            pilot_set_tun,
            pilot_relaunch_elevated,
            pilot_set_dns_capture,
            pilot_refresh_exit_ip,
            pilot_refresh_probes,
            pilot_probe_single_service,
            pilot_save_service_probes,
            pilot_reset_service_probes,
            pilot_window_show,
            pilot_window_start_drag,
            pilot_window_minimize,
            pilot_window_toggle_maximize,
            pilot_window_is_maximized,
            pilot_window_set_always_on_top,
            pilot_window_close,
            pilot_batch_test_delays,
            pilot_start_engine,
            pilot_stop_engine,
            pilot_set_system_proxy,
            pilot_list_proxies,
            pilot_select_proxy,
            pilot_test_delay,
            pilot_close_all_connections,
            pilot_close_connection,
            pilot_pair_begin,
            pilot_pair_finish,
            pilot_pair_cancel,
            pilot_import_yaml,
            pilot_import_uris,
            pilot_import_url,
            pilot_activate_profile,
            pilot_sync_profile,
            pilot_delete_profile,
        ])
        .on_window_event(move |window, event| match event {
            WindowEvent::CloseRequested { api, .. } => {
                if close_flag_evt.0.load(Ordering::Relaxed) {
                    api.prevent_close();
                    let _ = window.hide();
                } else {
                    let c = close_core.clone();
                    tauri::async_runtime::block_on(async move {
                        let _ = c.stop_engine().await;
                    });
                }
            }
            WindowEvent::Moved(_) | WindowEvent::Resized(_) => {
                if let (Ok(size), Ok(pos)) = (window.outer_size(), window.outer_position())
                    && size.width >= 800
                    && size.height >= 540
                {
                    let maximized = window.is_maximized().unwrap_or(false);
                    let b = WindowBounds {
                        width: size.width,
                        height: size.height,
                        x: pos.x,
                        y: pos.y,
                        maximized,
                    };
                    let c = bounds_core.clone();
                    tauri::async_runtime::spawn(async move {
                        let _ = c.save_window_bounds(b).await;
                    });
                }
            }
            _ => {}
        })
        .setup(move |app| {
            // Restore persisted window geometry safely clamped to active monitor work area.
            if let Some(window) = app.get_webview_window("main") {
                if let Some(b) = initial_bounds {
                    if b.width >= 960 && b.height >= 640 && b.width <= 3840 && b.height <= 2160 {
                        let _ = window.set_size(PhysicalSize::new(b.width, b.height));
                    }
                    if b.x > -2000 && b.x < 6000 && b.y > -2000 && b.y < 4000 {
                        let _ = window.set_position(PhysicalPosition::new(b.x, b.y));
                    }
                    if b.maximized {
                        let _ = window.maximize();
                    }
                }
                // Fallback safety timer: guarantee the window becomes visible even if frontend takes >1.5s.
                let fallback_app = app.handle().clone();
                tauri::async_runtime::spawn(async move {
                    tokio::time::sleep(std::time::Duration::from_millis(1500)).await;
                    if let Some(w) = fallback_app.get_webview_window("main")
                        && !w.is_visible().unwrap_or(true)
                    {
                        let _ = w.show();
                    }
                });
            }

            // Listen for single-instance WAKE signals from subsequent desktop launches.
            if let Some(std_listener) = wake_listener {
                let _ = std_listener.set_nonblocking(true);
                let wake_app = app.handle().clone();
                tauri::async_runtime::spawn(async move {
                    if let Ok(listener) = tokio::net::TcpListener::from_std(std_listener) {
                        loop {
                            if let Ok((_stream, _)) = listener.accept().await {
                                show_main(&wake_app);
                            }
                        }
                    }
                });
            }

            if enable_tun_arg {
                tauri::async_runtime::spawn(async move {
                    let _ = boot_core.set_tun(true).await;
                });
            }
            tauri::async_runtime::spawn(async move {
                let mut tick = tokio::time::interval(std::time::Duration::from_millis(1000));
                loop {
                    tick.tick().await;
                    let _ = poller.poll_telemetry_once().await;
                }
            });

            let show = MenuItem::with_id(app, "show", "Show FTL Nav Pilot", true, None::<&str>)?;
            let toggle_core = MenuItem::with_id(
                app,
                "toggle_core",
                "Start / Stop Proxy Core",
                true,
                None::<&str>,
            )?;
            let mode_rule = MenuItem::with_id(app, "mode_rule", "Mode: Rule", true, None::<&str>)?;
            let mode_global =
                MenuItem::with_id(app, "mode_global", "Mode: Global", true, None::<&str>)?;
            let mode_direct =
                MenuItem::with_id(app, "mode_direct", "Mode: Direct", true, None::<&str>)?;
            let hide = MenuItem::with_id(app, "hide", "Hide Window", true, None::<&str>)?;
            let quit = MenuItem::with_id(app, "quit", "Quit & Disconnect", true, None::<&str>)?;
            let menu = Menu::with_items(
                app,
                &[
                    &show,
                    &toggle_core,
                    &mode_rule,
                    &mode_global,
                    &mode_direct,
                    &hide,
                    &quit,
                ],
            )?;
            let tray = TrayIconBuilder::with_id("pilot-tray")
                .tooltip("FTL Nav Pilot")
                .menu(&menu)
                .show_menu_on_left_click(false)
                .on_menu_event(move |app, event| match event.id.as_ref() {
                    "show" => show_main(app),
                    "toggle_core" => {
                        let c = tray_core.clone();
                        tauri::async_runtime::spawn(async move {
                            let st = c.overview().await.engine.state;
                            if st == ftlnav_pilot_core::engine::EngineState::Running {
                                let _ = c.stop_engine().await;
                            } else {
                                let _ = c.start_engine().await;
                            }
                        });
                    }
                    "mode_rule" => {
                        let c = tray_core.clone();
                        tauri::async_runtime::spawn(async move {
                            let _ = c.set_routing_mode("rule").await;
                        });
                    }
                    "mode_global" => {
                        let c = tray_core.clone();
                        tauri::async_runtime::spawn(async move {
                            let _ = c.set_routing_mode("global").await;
                        });
                    }
                    "mode_direct" => {
                        let c = tray_core.clone();
                        tauri::async_runtime::spawn(async move {
                            let _ = c.set_routing_mode("direct").await;
                        });
                    }
                    "hide" => {
                        if let Some(w) = app.get_webview_window("main") {
                            let _ = w.hide();
                        }
                    }
                    "quit" => {
                        let c = tray_core.clone();
                        tauri::async_runtime::block_on(async move {
                            let _ = c.stop_engine().await;
                        });
                        app.exit(0);
                    }
                    _ => {}
                })
                .on_tray_icon_event(|tray, event| {
                    if matches!(
                        event,
                        TrayIconEvent::Click {
                            button: MouseButton::Left,
                            button_state: MouseButtonState::Up,
                            ..
                        }
                    ) {
                        show_main(tray.app_handle());
                    }
                });
            if let Some(icon) = app.default_window_icon() {
                tray.icon(icon.clone()).build(app)?;
            } else {
                tray.build(app)?;
            }
            Ok(())
        })
        .run(tauri::generate_context!())
        .expect("FTL Nav Pilot desktop launch failed");
}
