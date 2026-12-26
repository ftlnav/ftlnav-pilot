//! Loopback-only HTTP bridge serving `PilotCore` API + optional static React dist
//! for real Microsoft Edge Playwright Visual QA & local inspection without touching Tauri windowing.

use crate::pairing::PairingNetworkOptions;
use crate::{PilotCore, PilotSettings};
use anyhow::Result;
use axum::extract::{Path as RoutePath, State};
use axum::http::{StatusCode, header};
use axum::response::{IntoResponse, Response};
use axum::routing::{delete, get, post, put};
use axum::{Json, Router};
use serde::Deserialize;
use serde_json::{Value, json};
use std::net::SocketAddr;
use std::path::PathBuf;
use tokio::net::TcpListener;
use uuid::Uuid;

#[derive(Clone)]
struct BridgeState {
    core: PilotCore,
    static_dir: Option<PathBuf>,
}

#[derive(Deserialize)]
struct PairBeginReq {
    input: String,
    #[serde(default)]
    hub_verify_key: Option<String>,
    #[serde(default)]
    net_opts: PairingNetworkOptions,
}

#[derive(Deserialize)]
struct PairFinishReq {
    #[serde(default)]
    label: Option<String>,
}

#[derive(Deserialize)]
struct ImportYamlReq {
    name: String,
    yaml: String,
}

#[derive(Deserialize)]
struct ImportUriReq {
    name: String,
    uris: String,
}

#[derive(Deserialize)]
struct ImportUrlReq {
    name: String,
    url: String,
}

#[derive(Deserialize)]
struct SelectProxyReq {
    group: String,
    target: String,
}

#[derive(Deserialize)]
struct ModeReq {
    mode: String,
}

#[derive(Deserialize)]
struct SysProxyReq {
    enabled: bool,
}

#[derive(Deserialize)]
struct DelayReq {
    proxy_name: String,
}

#[derive(Deserialize)]
struct GroupDelayReq {
    group_name: String,
}

#[derive(Deserialize)]
struct BoolToggleReq {
    enabled: bool,
}

#[derive(Deserialize)]
struct ExitIpReq {
    #[serde(default)]
    mode: Option<String>,
}

#[derive(Deserialize)]
struct SaveProbesReq {
    service_probes: Vec<ftlnav_spec::native_pairing::ServiceProbeEntry>,
}

pub async fn serve(core: PilotCore, bind: SocketAddr, static_dir: Option<PathBuf>) -> Result<()> {
    // Background telemetry poller every 1s while running (for smooth 1s sparkline resolution).
    let poller = core.clone();
    tokio::spawn(async move {
        let mut tick = tokio::time::interval(std::time::Duration::from_millis(1000));
        loop {
            tick.tick().await;
            let _ = poller.poll_telemetry_once().await;
        }
    });

    let state = BridgeState { core, static_dir };
    let app = Router::new()
        .route("/api/overview", get(get_overview))
        .route("/api/logs", get(get_logs).delete(clear_logs))
        .route("/api/settings", put(put_settings))
        .route("/api/mode", put(put_mode))
        .route("/api/allow-lan", put(put_allow_lan))
        .route("/api/auto-start", put(put_auto_start))
        .route("/api/tun", put(put_tun))
        .route("/api/tun/elevate", post(post_elevate_tun))
        .route("/api/dns-capture", put(put_dns_capture))
        .route("/api/exit-ip/refresh", post(post_refresh_exit_ip))
        .route("/api/probes/refresh", post(post_refresh_probes))
        .route("/api/probes/catalog", put(put_probes_catalog))
        .route("/api/probes/reset", post(post_probes_reset))
        .route("/api/probes/{id}", post(post_probe_single))
        .route("/api/engine/start", post(post_start))
        .route("/api/engine/stop", post(post_stop))
        .route("/api/system-proxy", put(put_sys_proxy))
        .route("/api/proxies", get(get_proxies))
        .route("/api/proxies/select", post(post_select_proxy))
        .route("/api/proxies/delay", post(post_delay))
        .route("/api/proxies/batch-delay", post(post_batch_delay))
        .route("/api/connections", delete(del_all_conns))
        .route("/api/connections/{id}", delete(del_one_conn))
        .route("/api/pairing/begin", post(post_pair_begin))
        .route("/api/pairing/{id}/finish", post(post_pair_finish))
        .route("/api/pairing/{id}/cancel", post(post_pair_cancel))
        .route("/api/profiles/import-yaml", post(post_import_yaml))
        .route("/api/profiles/import-uri", post(post_import_uri))
        .route("/api/profiles/import-url", post(post_import_url))
        .route("/api/profiles/{id}/activate", post(post_activate_profile))
        .route("/api/profiles/{id}/sync", post(post_sync_profile))
        .route("/api/profiles/{id}", delete(del_profile))
        .fallback(serve_static)
        .with_state(state);

    let listener = TcpListener::bind(bind).await?;
    axum::serve(listener, app).await?;
    Ok(())
}

fn ok_json<T: serde::Serialize>(v: T) -> Response {
    Json(json!({ "ok": true, "data": v })).into_response()
}

fn err_json(status: StatusCode, err: anyhow::Error) -> Response {
    (
        status,
        Json(json!({ "ok": false, "error": err.to_string() })),
    )
        .into_response()
}

async fn get_overview(State(st): State<BridgeState>) -> Response {
    let _ = st.core.poll_telemetry_once().await;
    ok_json(st.core.overview().await)
}

async fn get_logs(State(st): State<BridgeState>) -> Response {
    ok_json(st.core.logs().await)
}

async fn clear_logs(State(st): State<BridgeState>) -> Response {
    st.core.clear_logs().await;
    ok_json(json!({ "cleared": true }))
}

async fn put_settings(State(st): State<BridgeState>, Json(body): Json<PilotSettings>) -> Response {
    match st.core.update_settings(body).await {
        Ok(s) => ok_json(s),
        Err(e) => err_json(StatusCode::BAD_REQUEST, e),
    }
}

async fn put_mode(State(st): State<BridgeState>, Json(body): Json<ModeReq>) -> Response {
    match st.core.set_routing_mode(&body.mode).await {
        Ok(s) => ok_json(s),
        Err(e) => err_json(StatusCode::BAD_REQUEST, e),
    }
}

async fn put_allow_lan(State(st): State<BridgeState>, Json(body): Json<BoolToggleReq>) -> Response {
    match st.core.set_allow_lan(body.enabled).await {
        Ok(s) => ok_json(s),
        Err(e) => err_json(StatusCode::BAD_REQUEST, e),
    }
}

async fn put_auto_start(
    State(st): State<BridgeState>,
    Json(body): Json<BoolToggleReq>,
) -> Response {
    match st.core.set_auto_start(body.enabled).await {
        Ok(s) => ok_json(s),
        Err(e) => err_json(StatusCode::BAD_REQUEST, e),
    }
}

async fn put_tun(State(st): State<BridgeState>, Json(body): Json<BoolToggleReq>) -> Response {
    match st.core.set_tun(body.enabled).await {
        Ok(s) => ok_json(s),
        Err(e) => err_json(StatusCode::BAD_REQUEST, e),
    }
}

async fn post_elevate_tun() -> Response {
    match crate::network::relaunch_elevated_for_tun() {
        Ok(()) => ok_json(json!({ "relaunched": true })),
        Err(e) => err_json(StatusCode::BAD_REQUEST, e),
    }
}

async fn put_dns_capture(
    State(st): State<BridgeState>,
    Json(body): Json<BoolToggleReq>,
) -> Response {
    match st.core.set_dns_capture(body.enabled).await {
        Ok(s) => ok_json(s),
        Err(e) => err_json(StatusCode::BAD_REQUEST, e),
    }
}

async fn post_refresh_exit_ip(
    State(st): State<BridgeState>,
    Json(body): Json<ExitIpReq>,
) -> Response {
    match st.core.refresh_exit_ip(body.mode).await {
        Ok(info) => ok_json(info),
        Err(e) => err_json(StatusCode::BAD_REQUEST, e),
    }
}

async fn post_refresh_probes(State(st): State<BridgeState>) -> Response {
    match st.core.refresh_service_probes().await {
        Ok(list) => ok_json(list),
        Err(e) => err_json(StatusCode::BAD_REQUEST, e),
    }
}

async fn put_probes_catalog(
    State(st): State<BridgeState>,
    Json(body): Json<SaveProbesReq>,
) -> Response {
    match st.core.save_service_probes(body.service_probes).await {
        Ok((service_probes, revision, sync_status)) => ok_json(json!({
            "service_probes": service_probes,
            "revision": revision,
            "sync_status": sync_status,
        })),
        Err(e) => err_json(StatusCode::BAD_REQUEST, e),
    }
}

async fn post_probes_reset(State(st): State<BridgeState>) -> Response {
    match st.core.reset_service_probes().await {
        Ok((service_probes, revision, sync_status)) => ok_json(json!({
            "service_probes": service_probes,
            "revision": revision,
            "sync_status": sync_status,
        })),
        Err(e) => err_json(StatusCode::BAD_REQUEST, e),
    }
}

async fn post_probe_single(
    State(st): State<BridgeState>,
    RoutePath(id): RoutePath<String>,
) -> Response {
    match st.core.probe_single_service(&id).await {
        Ok(res) => ok_json(res),
        Err(e) => err_json(StatusCode::BAD_REQUEST, e),
    }
}

async fn post_batch_delay(
    State(st): State<BridgeState>,
    Json(body): Json<GroupDelayReq>,
) -> Response {
    match st.core.batch_test_group_delays(body.group_name).await {
        Ok(map) => ok_json(map),
        Err(e) => err_json(StatusCode::BAD_REQUEST, e),
    }
}

async fn post_start(State(st): State<BridgeState>) -> Response {
    match st.core.start_engine().await {
        Ok(s) => ok_json(s),
        Err(e) => err_json(StatusCode::BAD_REQUEST, e),
    }
}

async fn post_stop(State(st): State<BridgeState>) -> Response {
    match st.core.stop_engine().await {
        Ok(s) => ok_json(s),
        Err(e) => err_json(StatusCode::BAD_REQUEST, e),
    }
}

async fn put_sys_proxy(State(st): State<BridgeState>, Json(body): Json<SysProxyReq>) -> Response {
    match st.core.set_system_proxy(body.enabled).await {
        Ok(s) => ok_json(s),
        Err(e) => err_json(StatusCode::BAD_REQUEST, e),
    }
}

async fn get_proxies(State(st): State<BridgeState>) -> Response {
    match st.core.list_proxies().await {
        Ok(list) => ok_json(list),
        Err(e) => err_json(StatusCode::BAD_REQUEST, e),
    }
}

async fn post_select_proxy(
    State(st): State<BridgeState>,
    Json(body): Json<SelectProxyReq>,
) -> Response {
    match st.core.select_proxy(body.group, body.target).await {
        Ok(()) => ok_json(json!({ "selected": true })),
        Err(e) => err_json(StatusCode::BAD_REQUEST, e),
    }
}

async fn post_delay(State(st): State<BridgeState>, Json(body): Json<DelayReq>) -> Response {
    match st.core.test_proxy_delay(body.proxy_name).await {
        Ok(ms) => ok_json(json!({ "delay_ms": ms })),
        Err(e) => err_json(StatusCode::BAD_REQUEST, e),
    }
}

async fn del_all_conns(State(st): State<BridgeState>) -> Response {
    let _ = st.core.close_all_connections().await;
    ok_json(json!({ "closed": true }))
}

async fn del_one_conn(State(st): State<BridgeState>, RoutePath(id): RoutePath<String>) -> Response {
    let _ = st.core.close_connection(id).await;
    ok_json(json!({ "closed": true }))
}

async fn post_pair_begin(
    State(st): State<BridgeState>,
    Json(body): Json<PairBeginReq>,
) -> Response {
    match st
        .core
        .begin_native_pairing(&body.input, body.hub_verify_key.as_deref(), body.net_opts)
        .await
    {
        Ok(p) => ok_json(p),
        Err(e) => err_json(StatusCode::BAD_REQUEST, e),
    }
}

async fn post_pair_finish(
    State(st): State<BridgeState>,
    RoutePath(id): RoutePath<Uuid>,
    Json(body): Json<PairFinishReq>,
) -> Response {
    match st.core.finish_native_pairing(id, body.label).await {
        Ok(p) => ok_json(p),
        Err(e) => err_json(StatusCode::CONFLICT, e),
    }
}

async fn post_pair_cancel(
    State(st): State<BridgeState>,
    RoutePath(id): RoutePath<Uuid>,
) -> Response {
    st.core.cancel_pending_pairing(id).await;
    ok_json(json!({ "cancelled": true }))
}

async fn post_import_yaml(
    State(st): State<BridgeState>,
    Json(body): Json<ImportYamlReq>,
) -> Response {
    match st.core.import_local_yaml(body.name, body.yaml).await {
        Ok(p) => ok_json(p),
        Err(e) => err_json(StatusCode::BAD_REQUEST, e),
    }
}

async fn post_import_uri(
    State(st): State<BridgeState>,
    Json(body): Json<ImportUriReq>,
) -> Response {
    match st.core.import_direct_uris(body.name, body.uris).await {
        Ok(p) => ok_json(p),
        Err(e) => err_json(StatusCode::BAD_REQUEST, e),
    }
}

async fn post_import_url(
    State(st): State<BridgeState>,
    Json(body): Json<ImportUrlReq>,
) -> Response {
    match st
        .core
        .import_clash_subscription_url(body.name, body.url, PairingNetworkOptions::default())
        .await
    {
        Ok(p) => ok_json(p),
        Err(e) => err_json(StatusCode::BAD_REQUEST, e),
    }
}

async fn post_activate_profile(
    State(st): State<BridgeState>,
    RoutePath(id): RoutePath<Uuid>,
) -> Response {
    match st.core.activate_profile(id).await {
        Ok(p) => ok_json(p),
        Err(e) => err_json(StatusCode::BAD_REQUEST, e),
    }
}

async fn post_sync_profile(
    State(st): State<BridgeState>,
    RoutePath(id): RoutePath<Uuid>,
) -> Response {
    match st.core.sync_profile(id).await {
        Ok(p) => ok_json(p),
        Err(e) => err_json(StatusCode::BAD_REQUEST, e),
    }
}

async fn del_profile(State(st): State<BridgeState>, RoutePath(id): RoutePath<Uuid>) -> Response {
    match st.core.delete_profile(id).await {
        Ok(()) => ok_json(json!({ "deleted": true })),
        Err(e) => err_json(StatusCode::BAD_REQUEST, e),
    }
}

async fn serve_static(State(st): State<BridgeState>, uri: axum::http::Uri) -> Response {
    let Some(dir) = &st.static_dir else {
        return (StatusCode::NOT_FOUND, "no static web dist configured").into_response();
    };
    let req_path = uri.path().trim_start_matches('/');
    let rel = if req_path.is_empty() {
        "index.html"
    } else {
        req_path
    };
    if rel.contains("..") {
        return StatusCode::BAD_REQUEST.into_response();
    }
    let mut file_path = dir.join(rel);
    if !file_path.exists() || file_path.is_dir() {
        file_path = dir.join("index.html");
    }
    let Ok(bytes) = std::fs::read(&file_path) else {
        return StatusCode::NOT_FOUND.into_response();
    };
    let mime = match file_path.extension().and_then(|e| e.to_str()) {
        Some("html") => "text/html; charset=utf-8",
        Some("js") | Some("mjs") => "application/javascript; charset=utf-8",
        Some("css") => "text/css; charset=utf-8",
        Some("svg") => "image/svg+xml",
        Some("png") => "image/png",
        Some("ico") => "image/x-icon",
        Some("json") => "application/json",
        _ => "application/octet-stream",
    };
    ([(header::CONTENT_TYPE, mime)], bytes).into_response()
}

pub fn _keep_value_import(_: Value) {}
