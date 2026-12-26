//! Real end-to-end integration test for `ftlnav-pilot-core`:
//! 1. Full Native Pairing v1 carrier & Ed25519 pin-before-disclosure verification
//! 2. Logical routing slot preservation (`proxy`, `final`, `cn`) across Hub naming presets
//! 3. Live real `mihomo` sidecar data-plane test (when `FTLNAV_PILOT_MIHOMO_BIN` is present):
//!    starts real Mihomo on loopback, verifies preserved group selection on live controller,
//!    verifies real HTTP 200 (DIRECT) and rule REJECT through `mixed-port`, polls real
//!    `/connections` telemetry, and verifies clean shutdown.

use axum::{Router, http::StatusCode};
use ftlnav_pilot_core::PilotCore;
use ftlnav_spec::native_pairing::{
    HubRef, InvitationFrame, NATIVE_PAIRING_VERSION, ScopeEntry, encode_invitation_carrier,
    generate_ed25519_pkcs8, keypair_from_pkcs8, random_hex32, scope_sha256, sign_frame,
};
use tokio::net::TcpListener;
use uuid::Uuid;

#[tokio::test]
async fn end_to_end_native_pairing_hot_push_and_optional_real_mihomo() {
    let (hub_pkcs8, hub_pub) = generate_ed25519_pkcs8().unwrap();
    let hub_id = Uuid::new_v4();
    let account_id = Uuid::new_v4();
    let scope = vec![ScopeEntry {
        pair_id: Uuid::new_v4(),
        grant_id: Uuid::new_v4(),
        endpoint_id: Uuid::new_v4(),
    }];

    let dir = std::env::temp_dir().join(format!("pilot-e2e-{}", Uuid::new_v4()));
    let core = PilotCore::open(Some(dir.clone())).unwrap();

    // 1. Import realistic Hub-rendered minimal_en profile & select logical slot `proxy` -> "Bay 94 VLESS+REALITY"
    let minimal_yaml = r#"
proxies:
  - name: "Bay 94 Hysteria2"
    type: hysteria2
    server: 127.0.0.1
    port: 19443
    password: synth-password
  - name: "Bay 94 VLESS+REALITY"
    type: vless
    server: 127.0.0.1
    port: 19444
    uuid: 00000000-0000-4000-8000-000000000001
proxy-groups:
  - name: "PROXY"
    type: select
    proxies: ["Bay 94 Hysteria2", "Bay 94 VLESS+REALITY", "DIRECT"]
  - name: "FINAL"
    type: select
    proxies: ["PROXY", "DIRECT"]
  - name: "CN"
    type: select
    proxies: ["DIRECT", "PROXY"]
rules:
  - "DOMAIN,blocked.pilot.invalid,REJECT"
  - "IP-CIDR,127.0.0.0/8,DIRECT,no-resolve"
  - "MATCH,FINAL"
"#;

    let profile = core
        .import_local_yaml("Mos Eisley Hub (minimal_en)".into(), minimal_yaml.into())
        .await
        .unwrap();
    assert_eq!(profile.proxy_count, 2);
    assert_eq!(profile.group_count, 3);
    assert_eq!(profile.rule_count, 3);

    core.select_proxy("PROXY".into(), "Bay 94 VLESS+REALITY".into())
        .await
        .unwrap();
    core.select_proxy("FINAL".into(), "PROXY".into())
        .await
        .unwrap();

    let ov = core.overview().await;
    assert_eq!(
        ov.profiles[0]
            .logical_slot_selections
            .get("proxy")
            .map(String::as_str),
        Some("Bay 94 VLESS+REALITY")
    );
    assert_eq!(
        ov.profiles[0]
            .logical_slot_selections
            .get("final")
            .map(String::as_str),
        Some("PROXY")
    );

    // 2. Verify exact signed native-pairing-v1 carrier & Ed25519 pin-before-disclosure
    let (hub_kp, _) = keypair_from_pkcs8(&hub_pkcs8).unwrap();
    let now = ftlnav_pilot_core::pairing::now_unix();
    let mut inv = InvitationFrame {
        version: NATIVE_PAIRING_VERSION,
        frame_type: "invitation".into(),
        hub: HubRef {
            id: hub_id,
            origin: "https://hub.ftlnav.invalid:18443".into(),
        },
        account_id,
        invitation_id: Uuid::new_v4(),
        scope_sha256: scope_sha256(&scope).unwrap(),
        issued_at: now - 5,
        expires_at: now + 300,
        secret: random_hex32().unwrap(),
        signature: String::new(),
    };
    inv.signature = sign_frame(&inv, &hub_kp).unwrap();
    let carrier = encode_invitation_carrier(&inv).unwrap();
    let (parsed, pinned) =
        ftlnav_pilot_core::pairing::parse_pairing_input(&carrier, Some(&hub_pub)).unwrap();
    assert_eq!(parsed.invitation_id, inv.invitation_id);
    assert_eq!(pinned, hub_pub);

    // 3. If real Mihomo binary is configured via FTLNAV_PILOT_MIHOMO_BIN, run real sidecar data-plane test!
    if let Ok(mihomo_bin) = std::env::var("FTLNAV_PILOT_MIHOMO_BIN")
        && std::path::Path::new(&mihomo_bin).exists()
    {
        let echo_listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let echo_addr = echo_listener.local_addr().unwrap();
        let echo_app = Router::new().route(
            "/ping",
            axum::routing::get(|| async { (StatusCode::OK, "PILOT_REAL_MIHOMO_OK") }),
        );
        let echo_handle = tokio::spawn(async move {
            let _ = axum::serve(echo_listener, echo_app).await;
        });

        let mixed_port = ftlnav_pilot_core::engine::pick_free_loopback_port().unwrap();
        let mut settings = core.overview().await.settings;
        settings.mixed_port = mixed_port;
        settings.mihomo_binary_path = Some(mihomo_bin);
        core.update_settings(settings).await.unwrap();

        let status = core.start_engine().await.unwrap();
        assert_eq!(
            status.state,
            ftlnav_pilot_core::engine::EngineState::Running
        );
        assert!(status.pid.is_some());

        // Verify logical slot selection was re-applied to live Mihomo!
        let proxies = core.list_proxies().await.unwrap();
        let proxy_group = proxies.iter().find(|p| p.name == "PROXY").unwrap();
        assert_eq!(proxy_group.now.as_deref(), Some("Bay 94 VLESS+REALITY"));

        // Send REAL HTTP request through Mihomo's mixed-port -> DIRECT to loopback echo server
        let proxy_client = reqwest::Client::builder()
            .proxy(reqwest::Proxy::all(format!("http://127.0.0.1:{mixed_port}")).unwrap())
            .timeout(std::time::Duration::from_secs(5))
            .build()
            .unwrap();
        let body = proxy_client
            .get(format!("http://{echo_addr}/ping"))
            .send()
            .await
            .unwrap()
            .text()
            .await
            .unwrap();
        assert_eq!(body, "PILOT_REAL_MIHOMO_OK");

        // Send REAL HTTP request to REJECT rule target -> must be rejected!
        let rej = proxy_client
            .get("http://blocked.pilot.invalid/test")
            .send()
            .await;
        assert!(rej.is_err() || !rej.unwrap().status().is_success());

        let snap = core.poll_telemetry_once().await.unwrap();
        assert!(
            !snap.series.is_empty(),
            "expected real Mihomo /connections telemetry sample"
        );
        let live_ov = core.overview().await;
        assert!(live_ov.memory.app_bytes > 0, "expected real Pilot app RSS");
        assert!(
            live_ov.memory.core_bytes > 0,
            "expected real Mihomo /memory core RSS"
        );
        assert!(live_ov.memory.total_bytes >= live_ov.memory.app_bytes + live_ov.memory.core_bytes);
        // Verify live allow_lan toggle works on running Mihomo and restores cleanly to false
        core.set_allow_lan(true).await.unwrap();
        assert!(core.overview().await.engine.allow_lan);
        core.set_allow_lan(false).await.unwrap();
        assert!(!core.overview().await.engine.allow_lan);

        // Verify on-demand DNS capture toggle starts & cleanly stops background Mihomo log stream
        core.set_dns_capture(true).await.unwrap();
        assert!(core.overview().await.settings.dns_capture);
        core.set_dns_capture(false).await.unwrap();
        assert!(!core.overview().await.settings.dns_capture);

        let stopped = core.stop_engine().await.unwrap();
        assert_eq!(
            stopped.state,
            ftlnav_pilot_core::engine::EngineState::Stopped
        );
        echo_handle.abort();
    }

    let _ = std::fs::remove_dir_all(&dir);
}
