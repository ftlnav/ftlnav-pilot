//! Native Client Pairing v1 runtime for Pilot (`009-B`).
//!
//! Strictly enforces `ftlnav-spec/api/native-pairing-v1.md`:
//! - Pin-before-disclosure: Hub Ed25519 verify key MUST be pinned before sending any pairing frame
//! - Strict carrier validation (`<origin>/pair#<base64url(JCS(invitation))>`, <= 2048 B)
//! - Fresh per-Hub Ed25519 device keypair sealed in OS-protected storage (DPAPI / 0600)
//! - Explicit 6-digit visual comparison code confirmation before finishing pairing
//! - Verifies Hub signatures on Challenge, Paired, Session, and Revision frames
//! - Verifies `SHA-256(payload) == revision.content_sha256` and monotonic `revision` before apply

use crate::storage::PrivateStore;
use anyhow::{Context, Result, anyhow, bail, ensure};
use base64::Engine as _;
use base64::engine::general_purpose::STANDARD;
use ftlnav_spec::native_pairing::{
    BeginFrame, CONFIG_PATH, ChallengeFrame, ConfigFetchResponse, DeviceRef, ErrorFrame,
    FLEET_EXPLAIN_PATH, FLEET_OPERATE_COMMIT_PATH, FLEET_OPERATE_PLAN_PATH, FLEET_SNAPSHOT_PATH,
    FinishFrame, FleetObserveSnapshotRequest, FleetOperateCommitRequest, FleetOperatePlanRequest,
    FleetRoutingExplainRequest, HubRef, InvitationFrame, NATIVE_PAIRING_VERSION,
    NativePairingErrorCode, PAIR_BEGIN_PATH, PAIR_FINISH_PATH, PILOT_PREFS_PATH, PairedFrame,
    PilotPrefsSyncRequest, PilotSyncedPrefs, REPORT_PATH, ReadConfigFrame, ReportFrame,
    ReportOutcome, RevisionFrame, SESSION_PATH, ScopeEntry, ServiceProbeEntry,
    ServiceProbesSyncRequest, SessionFrame, SessionRequestFrame, decode_invitation_carrier,
    generate_ed25519_pkcs8, key_fingerprint, keypair_from_pkcs8, random_hex32, scope_sha256,
    sha256_hex, sign_frame, validate_canonical_origin, validate_hex32, verify_frame,
};
use reqwest::Client;
use serde::{Deserialize, Serialize};
use std::net::SocketAddr;
use std::time::{Duration, SystemTime, UNIX_EPOCH};
use uuid::Uuid;

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct PairingNetworkOptions {
    /// Optional PEM-encoded custom CA certificate (for isolated lab/E2E TLS verification).
    #[serde(default)]
    pub custom_ca_pem: Option<String>,
    /// Optional DNS host -> SocketAddr override (for isolated lab E2E while preserving canonical DNS origin).
    #[serde(default)]
    pub resolve_override: Option<(String, SocketAddr)>,
}

/// Optional `.ftlnav-pair` JSON bundle downloaded from Console or Hub CLI.
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct PairingBundleInput {
    pub version: u8,
    #[serde(rename = "type")]
    pub bundle_type: String,
    pub carrier: String,
    pub hub_verify_key: String,
    #[serde(default)]
    pub hub_id: Option<Uuid>,
    #[serde(default)]
    pub hub_origin: Option<String>,
    #[serde(default)]
    pub hub_key_fingerprint: Option<String>,
}

/// Intermediate state displayed to the user while waiting for Owner 6-digit code approval on Hub.
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct PendingPairing {
    pub pending_id: Uuid,
    pub hub_id: Uuid,
    pub hub_origin: String,
    pub hub_verify_key: String,
    pub hub_key_fingerprint: String,
    pub account_id: Uuid,
    pub invitation_id: Uuid,
    pub request_id: Uuid,
    pub device_key: String,
    pub device_key_fingerprint: String,
    pub comparison_code: String,
    pub scope: Vec<ScopeEntry>,
    pub expires_at: i64,
    pub challenge: ChallengeFrame,
    /// Name of sealed PKCS#8 private key file in PrivateStore.
    pub key_file: String,
    #[serde(default)]
    pub net_opts: PairingNetworkOptions,
}

/// Persisted paired Hub identity and verified revision watermark.
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct PairedHubRecord {
    pub profile_id: Uuid,
    pub label: String,
    pub hub_id: Uuid,
    pub hub_origin: String,
    pub hub_verify_key: String,
    pub hub_key_fingerprint: String,
    pub account_id: Uuid,
    pub device_id: Uuid,
    pub device_key: String,
    pub device_key_fingerprint: String,
    pub key_file: String,
    pub scope: Vec<ScopeEntry>,
    pub scope_sha256: String,
    pub paired_at: i64,
    pub known_revision: u64,
    pub reapprove_at: Option<i64>,
    pub last_synced_at: Option<i64>,
    pub last_routing_mode: Option<String>,
    pub last_group_naming_preset: Option<String>,
    pub subscription_id: Option<Uuid>,
    #[serde(default)]
    pub fleet_observe_authorized: bool,
    #[serde(default)]
    pub fleet_observe_expires_at: Option<i64>,
    #[serde(default)]
    pub fleet_operate_authorized: bool,
    #[serde(default)]
    pub fleet_operate_expires_at: Option<i64>,
    #[serde(default)]
    pub net_opts: PairingNetworkOptions,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct VerifiedConfigBundle {
    pub revision: RevisionFrame,
    pub yaml: String,
    pub routing_mode: Option<String>,
    pub group_naming_preset: Option<String>,
    pub subscription_id: Option<Uuid>,
    pub reapprove_at: i64,
    #[serde(default)]
    pub service_probes: Vec<ServiceProbeEntry>,
    #[serde(default)]
    pub service_probes_revision: u64,
    #[serde(default)]
    pub fleet_observe_authorized: bool,
    #[serde(default)]
    pub fleet_observe_expires_at: Option<i64>,
    #[serde(default)]
    pub fleet_operate_authorized: bool,
    #[serde(default)]
    pub fleet_operate_expires_at: Option<i64>,
}

pub fn now_unix() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

pub fn build_http_client(opts: &PairingNetworkOptions) -> Result<Client> {
    let mut builder = Client::builder()
        .timeout(Duration::from_secs(15))
        .no_proxy()
        .use_rustls_tls();
    if let Some(pem) = &opts.custom_ca_pem {
        let cert = reqwest::Certificate::from_pem(pem.as_bytes())
            .context("parse custom CA PEM for native pairing")?;
        builder = builder.add_root_certificate(cert);
    }
    if let Some((host, addr)) = &opts.resolve_override {
        builder = builder.resolve(host, *addr);
    }
    builder.build().context("build native pairing HTTPS client")
}

/// Parses either a raw `<origin>/pair#...` carrier (with explicit `hub_verify_key`)
/// or a `.ftlnav-pair` JSON bundle containing both `carrier` and `hub_verify_key`.
pub fn parse_pairing_input(
    input: &str,
    explicit_hub_verify_key: Option<&str>,
) -> Result<(InvitationFrame, String)> {
    let trimmed = input.trim();
    ensure!(!trimmed.is_empty(), "pairing input must not be empty");

    let (carrier, hub_key, bundle_meta) = if trimmed.starts_with('{') {
        let bundle: PairingBundleInput =
            serde_json::from_str(trimmed).context("invalid .ftlnav-pair JSON bundle")?;
        ensure!(
            bundle.version == NATIVE_PAIRING_VERSION
                && bundle.bundle_type == "pilot_pairing_bundle",
            "unsupported .ftlnav-pair bundle format"
        );
        let key = explicit_hub_verify_key
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or(bundle.hub_verify_key.trim())
            .to_ascii_lowercase();
        (
            bundle.carrier,
            key,
            Some((bundle.hub_id, bundle.hub_origin, bundle.hub_key_fingerprint)),
        )
    } else {
        let key = explicit_hub_verify_key
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .ok_or_else(|| {
                anyhow!(
                    "untrusted_hub: Hub Ed25519 verify key pin is required before disclosing any pairing frame"
                )
            })?
            .to_ascii_lowercase();
        (trimmed.to_string(), key, None)
    };

    validate_hex32(&hub_key).map_err(|_| {
        anyhow!("untrusted_hub: Hub verify key must be 64 lowercase hex characters")
    })?;
    let inv = decode_invitation_carrier(&carrier)
        .map_err(|e| anyhow!("invalid invitation carrier: {e}"))?;
    validate_canonical_origin(&inv.hub.origin)
        .map_err(|e| anyhow!("invalid Hub origin in invitation: {e}"))?;

    if let Some((b_hub_id, b_origin, b_fp)) = bundle_meta {
        if let Some(expected_id) = b_hub_id {
            ensure!(
                inv.hub.id == expected_id,
                "untrusted_hub: .ftlnav-pair hub_id does not match signed invitation"
            );
        }
        if let Some(expected_origin) = b_origin {
            ensure!(
                inv.hub.origin == expected_origin,
                "untrusted_hub: .ftlnav-pair hub_origin does not match signed invitation"
            );
        }
        if let Some(expected_fp) = b_fp {
            ensure!(
                key_fingerprint(&hub_key).eq_ignore_ascii_case(expected_fp.trim()),
                "untrusted_hub: .ftlnav-pair hub_key_fingerprint does not match verify key"
            );
        }
    }

    // Strict pin-before-disclosure: verify Hub signature on the invitation BEFORE contacting the Hub!
    verify_frame(&inv, &inv.signature, &hub_key).map_err(|_| {
        anyhow!(
            "untrusted_hub: invitation signature does not match the pinned Hub Ed25519 verify key"
        )
    })?;

    let now = now_unix();
    if now >= inv.expires_at {
        bail!("expired: pairing invitation has already expired");
    }

    Ok((inv, hub_key))
}

/// Step 1 of Native Pairing v1: verify pinned invitation locally, generate fresh Ed25519 keypair
/// sealed in `PrivateStore`, send `BeginFrame`, verify returned `ChallengeFrame`, and surface the
/// 6-digit comparison code for Owner approval.
pub async fn begin_pairing(
    store: &PrivateStore,
    input: &str,
    explicit_hub_verify_key: Option<&str>,
    net_opts: PairingNetworkOptions,
) -> Result<PendingPairing> {
    let (inv, hub_verify_key) = parse_pairing_input(input, explicit_hub_verify_key)?;

    let pending_id = Uuid::new_v4();
    let request_id = Uuid::new_v4();
    let (pkcs8, device_key) =
        generate_ed25519_pkcs8().map_err(|e| anyhow!("generate device Ed25519 keypair: {e}"))?;
    let (kp, _) =
        keypair_from_pkcs8(&pkcs8).map_err(|e| anyhow!("load generated device keypair: {e}"))?;

    let key_file = format!("keys/pilot-device-{pending_id}.sealed");
    store.write_sealed(&key_file, &pkcs8)?;

    let mut begin = BeginFrame {
        version: NATIVE_PAIRING_VERSION,
        frame_type: "begin".to_string(),
        invitation: inv.clone(),
        request_id,
        device_key: device_key.clone(),
        signature: String::new(),
    };
    begin.signature = sign_frame(&begin, &kp).map_err(|e| anyhow!("sign begin frame: {e}"))?;

    let client = build_http_client(&net_opts)?;
    let url = format!("{}{PAIR_BEGIN_PATH}", inv.hub.origin);
    let resp = client
        .post(&url)
        .json(&begin)
        .send()
        .await
        .with_context(|| format!("POST {url}"))?;

    if !resp.status().is_success() {
        let err_text = decode_wire_error(resp).await;
        bail!("Hub rejected pair/begin: {err_text}");
    }

    let challenge: ChallengeFrame = resp
        .json()
        .await
        .context("decode ChallengeFrame from Hub")?;
    verify_frame(&challenge, &challenge.signature, &hub_verify_key).map_err(|_| {
        anyhow!("invalid_proof: Hub signature on ChallengeFrame failed verification")
    })?;

    // Validate strict challenge binding against our request & invitation.
    ensure!(
        challenge.binding.hub == inv.hub
            && challenge.binding.account_id == inv.account_id
            && challenge.binding.invitation_id == inv.invitation_id
            && challenge.binding.request_id == request_id
            && challenge.binding.device_key == device_key,
        "invalid_proof: ChallengeFrame binding mismatch"
    );
    let computed_scope = scope_sha256(&challenge.binding.scope)
        .map_err(|e| anyhow!("invalid scope in ChallengeFrame: {e}"))?;
    ensure!(
        computed_scope == inv.scope_sha256,
        "invalid_proof: ChallengeFrame scope digest does not match invitation scope_sha256"
    );

    Ok(PendingPairing {
        pending_id,
        hub_id: inv.hub.id,
        hub_origin: inv.hub.origin,
        hub_key_fingerprint: key_fingerprint(&hub_verify_key),
        hub_verify_key,
        account_id: inv.account_id,
        invitation_id: inv.invitation_id,
        request_id,
        device_key_fingerprint: key_fingerprint(&device_key),
        device_key,
        comparison_code: challenge.comparison_code.clone(),
        scope: challenge.binding.scope.clone(),
        expires_at: challenge.expires_at,
        challenge,
        key_file,
        net_opts,
    })
}

/// Step 2 of Native Pairing v1: after the Owner verifies the 6-digit comparison code and approves
/// on Hub/Console, sign and send `FinishFrame`, verify Hub's `PairedFrame`, and return a durable
/// `PairedHubRecord`.
pub async fn finish_pairing(
    store: &PrivateStore,
    pending: &PendingPairing,
    label: Option<String>,
) -> Result<PairedHubRecord> {
    let pkcs8 = store
        .read_sealed(&pending.key_file)?
        .ok_or_else(|| anyhow!("missing sealed device private key {}", pending.key_file))?;
    let (kp, _) = keypair_from_pkcs8(&pkcs8).map_err(|e| anyhow!("load device keypair: {e}"))?;

    let mut finish = FinishFrame {
        version: NATIVE_PAIRING_VERSION,
        frame_type: "finish".to_string(),
        challenge: pending.challenge.clone(),
        signature: String::new(),
    };
    finish.signature = sign_frame(&finish, &kp).map_err(|e| anyhow!("sign finish frame: {e}"))?;

    let client = build_http_client(&pending.net_opts)?;
    let url = format!("{}{PAIR_FINISH_PATH}", pending.hub_origin);
    let resp = client
        .post(&url)
        .json(&finish)
        .send()
        .await
        .with_context(|| format!("POST {url}"))?;

    if !resp.status().is_success() {
        let err_text = decode_wire_error(resp).await;
        bail!("{err_text}");
    }

    let paired: PairedFrame = resp.json().await.context("decode PairedFrame from Hub")?;
    verify_frame(&paired, &paired.signature, &pending.hub_verify_key)
        .map_err(|_| anyhow!("invalid_proof: Hub signature on PairedFrame failed verification"))?;
    ensure!(
        paired.request_id == pending.request_id
            && paired.device.hub.id == pending.hub_id
            && paired.device.hub.origin == pending.hub_origin
            && paired.device.account_id == pending.account_id,
        "invalid_proof: PairedFrame identity mismatch"
    );

    let scope_digest =
        scope_sha256(&pending.scope).map_err(|e| anyhow!("compute scope digest: {e}"))?;
    let profile_label = label
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| {
            pending
                .hub_origin
                .trim_start_matches("https://")
                .to_string()
        });

    Ok(PairedHubRecord {
        profile_id: Uuid::new_v4(),
        label: profile_label,
        hub_id: pending.hub_id,
        hub_origin: pending.hub_origin.clone(),
        hub_verify_key: pending.hub_verify_key.clone(),
        hub_key_fingerprint: pending.hub_key_fingerprint.clone(),
        account_id: pending.account_id,
        device_id: paired.device.device_id,
        device_key: pending.device_key.clone(),
        device_key_fingerprint: pending.device_key_fingerprint.clone(),
        key_file: pending.key_file.clone(),
        scope: pending.scope.clone(),
        scope_sha256: scope_digest,
        paired_at: now_unix(),
        known_revision: 0,
        reapprove_at: None,
        last_synced_at: None,
        last_routing_mode: None,
        last_group_naming_preset: None,
        subscription_id: None,
        fleet_observe_authorized: false,
        fleet_observe_expires_at: None,
        fleet_operate_authorized: false,
        fleet_operate_expires_at: None,
        net_opts: pending.net_opts.clone(),
    })
}

/// Acquires a short-lived Hub session (`<= 300s`), fetches the latest verified config revision,
/// validates Hub Ed25519 signature, `scope_sha256`, monotonic `revision`, and `content_sha256`,
/// and reports `applied` / `failed` back to the Hub.
pub async fn sync_paired_hub(
    store: &PrivateStore,
    record: &PairedHubRecord,
) -> Result<(VerifiedConfigBundle, SessionFrame)> {
    let pkcs8 = store
        .read_sealed(&record.key_file)?
        .ok_or_else(|| anyhow!("missing sealed device private key {}", record.key_file))?;
    let (kp, _) = keypair_from_pkcs8(&pkcs8).map_err(|e| anyhow!("load device keypair: {e}"))?;
    let client = build_http_client(&record.net_opts)?;

    let device_ref = DeviceRef {
        hub: HubRef {
            id: record.hub_id,
            origin: record.hub_origin.clone(),
        },
        account_id: record.account_id,
        device_id: record.device_id,
    };

    // 1. Open short-lived session
    let now = now_unix();
    let s_nonce = random_hex32().map_err(|e| anyhow!("nonce: {e}"))?;
    let mut sreq = SessionRequestFrame {
        version: NATIVE_PAIRING_VERSION,
        frame_type: "session_request".to_string(),
        device: device_ref.clone(),
        nonce: s_nonce.clone(),
        expires_at: now + 45,
        signature: String::new(),
    };
    sreq.signature = sign_frame(&sreq, &kp).map_err(|e| anyhow!("sign session_request: {e}"))?;
    let session_url = format!("{}{SESSION_PATH}", record.hub_origin);
    let sresp = client
        .post(&session_url)
        .json(&sreq)
        .send()
        .await
        .with_context(|| format!("POST {session_url}"))?;
    if !sresp.status().is_success() {
        bail!(
            "Hub rejected session request: {}",
            decode_wire_error(sresp).await
        );
    }
    let session: SessionFrame = sresp.json().await.context("decode SessionFrame")?;
    verify_frame(&session, &session.signature, &record.hub_verify_key)
        .map_err(|_| anyhow!("invalid_proof: Hub signature on SessionFrame failed"))?;
    ensure!(
        session.nonce == s_nonce && session.device == device_ref,
        "invalid_proof: SessionFrame nonce or device mismatch"
    );

    // 2. Read verified config revision
    let c_nonce = random_hex32().map_err(|e| anyhow!("nonce: {e}"))?;
    let mut rcfg = ReadConfigFrame {
        version: NATIVE_PAIRING_VERSION,
        frame_type: "read_config".to_string(),
        device: device_ref.clone(),
        session_id: session.session_id,
        nonce: c_nonce.clone(),
        expires_at: now_unix() + 45,
        known_revision: record.known_revision,
        signature: String::new(),
    };
    rcfg.signature = sign_frame(&rcfg, &kp).map_err(|e| anyhow!("sign read_config: {e}"))?;
    let cfg_url = format!("{}{CONFIG_PATH}", record.hub_origin);
    let cresp = client
        .post(&cfg_url)
        .json(&rcfg)
        .send()
        .await
        .with_context(|| format!("POST {cfg_url}"))?;
    if !cresp.status().is_success() {
        bail!(
            "Hub rejected config fetch: {}",
            decode_wire_error(cresp).await
        );
    }
    let payload: ConfigFetchResponse = cresp.json().await.context("decode ConfigFetchResponse")?;
    verify_frame(
        &payload.revision,
        &payload.revision.signature,
        &record.hub_verify_key,
    )
    .map_err(|_| anyhow!("invalid_proof: Hub signature on RevisionFrame failed"))?;
    ensure!(
        payload.revision.nonce == c_nonce
            && payload.revision.session_id == session.session_id
            && payload.revision.device == device_ref,
        "invalid_proof: RevisionFrame binding mismatch"
    );
    ensure!(
        payload.revision.scope_sha256 == record.scope_sha256,
        "invalid_proof: RevisionFrame scope_sha256 mismatch"
    );
    ensure!(
        payload.revision.revision >= record.known_revision && payload.revision.revision >= 1,
        "stale_revision: Hub returned regression revision {} < {}",
        payload.revision.revision,
        record.known_revision
    );
    ensure!(
        now_unix() < payload.revision.valid_until,
        "expired: RevisionFrame valid_until has already elapsed"
    );

    let yaml_bytes = STANDARD
        .decode(payload.payload_b64.as_bytes())
        .context("decode config payload_b64")?;
    let actual_sha = sha256_hex(&yaml_bytes);
    ensure!(
        actual_sha == payload.revision.content_sha256,
        "invalid_proof: config payload SHA-256 mismatch"
    );
    let yaml = String::from_utf8(yaml_bytes).context("config payload is not valid UTF-8")?;

    Ok((
        VerifiedConfigBundle {
            revision: payload.revision,
            yaml,
            routing_mode: payload.routing_mode,
            group_naming_preset: payload.group_naming_preset,
            subscription_id: payload.subscription_id,
            reapprove_at: session.reapprove_at,
            service_probes: payload.service_probes,
            service_probes_revision: payload.service_probes_revision,
            fleet_observe_authorized: payload.fleet_observe_authorized,
            fleet_observe_expires_at: payload.fleet_observe_expires_at,
            fleet_operate_authorized: payload.fleet_operate_authorized,
            fleet_operate_expires_at: payload.fleet_operate_expires_at,
        },
        session,
    ))
}

/// Acquires a verified short-lived Hub session for signed native device API requests.
async fn acquire_device_session(
    store: &PrivateStore,
    record: &PairedHubRecord,
) -> Result<(ring::signature::Ed25519KeyPair, Client, SessionFrame)> {
    let pkcs8 = store
        .read_sealed(&record.key_file)?
        .ok_or_else(|| anyhow!("missing sealed device private key {}", record.key_file))?;
    let (kp, _) = keypair_from_pkcs8(&pkcs8).map_err(|e| anyhow!("load device keypair: {e}"))?;
    let client = build_http_client(&record.net_opts)?;

    let device_ref = DeviceRef {
        hub: HubRef {
            id: record.hub_id,
            origin: record.hub_origin.clone(),
        },
        account_id: record.account_id,
        device_id: record.device_id,
    };

    let now = now_unix();
    let s_nonce = random_hex32().map_err(|e| anyhow!("nonce: {e}"))?;
    let mut sreq = SessionRequestFrame {
        version: NATIVE_PAIRING_VERSION,
        frame_type: "session_request".to_string(),
        device: device_ref.clone(),
        nonce: s_nonce.clone(),
        expires_at: now + 45,
        signature: String::new(),
    };
    sreq.signature = sign_frame(&sreq, &kp).map_err(|e| anyhow!("sign session_request: {e}"))?;
    let session_url = format!("{}{SESSION_PATH}", record.hub_origin);
    let sresp = client
        .post(&session_url)
        .json(&sreq)
        .send()
        .await
        .with_context(|| format!("POST {session_url}"))?;
    if !sresp.status().is_success() {
        bail!(
            "Hub rejected session request: {}",
            decode_wire_error(sresp).await
        );
    }
    let session: SessionFrame = sresp.json().await.context("decode SessionFrame")?;
    verify_frame(&session, &session.signature, &record.hub_verify_key)
        .map_err(|_| anyhow!("invalid_proof: Hub signature on SessionFrame failed"))?;
    ensure!(
        session.nonce == s_nonce && session.device == device_ref,
        "invalid_proof: SessionFrame nonce or device mismatch"
    );
    Ok((kp, client, session))
}

/// Fetches a read-only Fleet Commander Level 1 (`fleet.observe`, `010-CMD`) snapshot from a
/// paired Hub. Fails cleanly with a `403 forbidden` error unless explicitly granted on Hub.
pub async fn fetch_fleet_observe_snapshot(
    store: &PrivateStore,
    record: &PairedHubRecord,
    window: &str,
) -> Result<serde_json::Value> {
    let (kp, client, session) = acquire_device_session(store, record).await?;
    let mut req = FleetObserveSnapshotRequest {
        version: NATIVE_PAIRING_VERSION,
        frame_type: "fleet_observe_snapshot".to_string(),
        hub_id: record.hub_id,
        device_id: record.device_id,
        session_id: session.session_id,
        issued_at: now_unix(),
        nonce: random_hex32().map_err(|e| anyhow!("nonce: {e}"))?,
        window: window.to_string(),
        signature: String::new(),
    };
    req.signature = sign_frame(&req, &kp).map_err(|e| anyhow!("sign fleet_observe_snapshot: {e}"))?;

    let url = format!("{}{FLEET_SNAPSHOT_PATH}", record.hub_origin);
    let resp = client
        .post(&url)
        .json(&req)
        .send()
        .await
        .with_context(|| format!("POST {url}"))?;
    if !resp.status().is_success() {
        bail!("Fleet observe denied or failed: {}", decode_wire_error(resp).await);
    }
    resp.json::<serde_json::Value>()
        .await
        .context("decode fleet_observe_snapshot JSON")
}

/// Invokes Hub's authoritative read-only Routing Explain evaluator under `fleet.observe` (`010-CMD`).
pub async fn fetch_fleet_routing_explain(
    store: &PrivateStore,
    record: &PairedHubRecord,
    target: &str,
    policy: Option<String>,
) -> Result<serde_json::Value> {
    let (kp, client, session) = acquire_device_session(store, record).await?;
    let mut req = FleetRoutingExplainRequest {
        version: NATIVE_PAIRING_VERSION,
        frame_type: "fleet_routing_explain".to_string(),
        hub_id: record.hub_id,
        device_id: record.device_id,
        session_id: session.session_id,
        issued_at: now_unix(),
        nonce: random_hex32().map_err(|e| anyhow!("nonce: {e}"))?,
        target: target.trim().to_string(),
        policy,
        subscription_id: record.subscription_id,
        signature: String::new(),
    };
    req.signature = sign_frame(&req, &kp).map_err(|e| anyhow!("sign fleet_routing_explain: {e}"))?;

    let url = format!("{}{FLEET_EXPLAIN_PATH}", record.hub_origin);
    let resp = client
        .post(&url)
        .json(&req)
        .send()
        .await
        .with_context(|| format!("POST {url}"))?;
    if !resp.status().is_success() {
        bail!("Fleet routing explain denied or failed: {}", decode_wire_error(resp).await);
    }
    resp.json::<serde_json::Value>()
        .await
        .context("decode fleet_routing_explain JSON")
}

/// Creates a two-phase audited plan under Fleet Commander Level 2 (`fleet.operate`, `010-CMD`).
pub async fn fleet_operate_plan(
    store: &PrivateStore,
    record: &PairedHubRecord,
    action: &str,
    resource_id: Option<String>,
    payload: serde_json::Value,
) -> Result<serde_json::Value> {
    let (kp, client, session) = acquire_device_session(store, record).await?;
    let mut req = FleetOperatePlanRequest {
        version: NATIVE_PAIRING_VERSION,
        frame_type: "fleet_operate_plan".to_string(),
        hub_id: record.hub_id,
        device_id: record.device_id,
        session_id: session.session_id,
        issued_at: now_unix(),
        nonce: random_hex32().map_err(|e| anyhow!("nonce: {e}"))?,
        action: action.trim().to_string(),
        resource_id,
        payload,
        signature: String::new(),
    };
    req.signature = sign_frame(&req, &kp).map_err(|e| anyhow!("sign fleet_operate_plan: {e}"))?;
    let url = format!("{}{FLEET_OPERATE_PLAN_PATH}", record.hub_origin);
    let resp = client
        .post(&url)
        .json(&req)
        .send()
        .await
        .with_context(|| format!("POST {url}"))?;
    if !resp.status().is_success() {
        bail!("Fleet operate plan rejected: {}", decode_wire_error(resp).await);
    }
    resp.json::<serde_json::Value>()
        .await
        .context("decode fleet_operate_plan JSON")
}

/// Commits an audited Level 2 plan after explicit user / OS verification (`010-CMD`).
pub async fn fleet_operate_commit(
    store: &PrivateStore,
    record: &PairedHubRecord,
    plan_id: &str,
    confirm_high_risk: bool,
    biometric_attested: bool,
) -> Result<serde_json::Value> {
    let (kp, client, session) = acquire_device_session(store, record).await?;
    let mut req = FleetOperateCommitRequest {
        version: NATIVE_PAIRING_VERSION,
        frame_type: "fleet_operate_commit".to_string(),
        hub_id: record.hub_id,
        device_id: record.device_id,
        session_id: session.session_id,
        issued_at: now_unix(),
        nonce: random_hex32().map_err(|e| anyhow!("nonce: {e}"))?,
        plan_id: plan_id.trim().to_string(),
        confirm_high_risk,
        biometric_attested,
        signature: String::new(),
    };
    req.signature =
        sign_frame(&req, &kp).map_err(|e| anyhow!("sign fleet_operate_commit: {e}"))?;
    let url = format!("{}{FLEET_OPERATE_COMMIT_PATH}", record.hub_origin);
    let resp = client
        .post(&url)
        .json(&req)
        .send()
        .await
        .with_context(|| format!("POST {url}"))?;
    if !resp.status().is_success() {
        bail!("Fleet operate commit rejected: {}", decode_wire_error(resp).await);
    }
    resp.json::<serde_json::Value>()
        .await
        .context("decode fleet_operate_commit JSON")
}

/// Pulls or pushes multi-device Pilot synced preferences (layout, skin, custom rule overrides)
/// with the paired Hub (`POST /native/v1/pilot-prefs`, `009-I`).
pub async fn sync_pilot_prefs_with_hub(
    store: &PrivateStore,
    record: &PairedHubRecord,
    op: &str,
    prefs: Option<PilotSyncedPrefs>,
) -> Result<(PilotSyncedPrefs, u64)> {
    let (kp, client, session) = acquire_device_session(store, record).await?;
    let mut req = PilotPrefsSyncRequest {
        version: NATIVE_PAIRING_VERSION,
        frame_type: "pilot_prefs_sync".to_string(),
        hub_id: record.hub_id,
        device_id: record.device_id,
        session_id: session.session_id,
        issued_at: now_unix(),
        nonce: random_hex32().map_err(|e| anyhow!("nonce: {e}"))?,
        op: op.to_string(),
        prefs,
        signature: String::new(),
    };
    req.signature = sign_frame(&req, &kp).map_err(|e| anyhow!("sign pilot_prefs_sync: {e}"))?;
    let url = format!("{}{PILOT_PREFS_PATH}", record.hub_origin);
    let resp = client
        .post(&url)
        .json(&req)
        .send()
        .await
        .with_context(|| format!("POST {url}"))?;
    if !resp.status().is_success() {
        bail!("Pilot prefs sync rejected: {}", decode_wire_error(resp).await);
    }
    let ack: serde_json::Value = resp.json().await.context("decode pilot_prefs_ack")?;
    let synced: PilotSyncedPrefs = ack
        .get("pilot_prefs")
        .cloned()
        .and_then(|v| serde_json::from_value(v).ok())
        .unwrap_or_default();
    let rev = ack
        .get("pilot_prefs_revision")
        .and_then(serde_json::Value::as_u64)
        .unwrap_or(0);
    Ok((synced, rev))
}

/// Pushes an edited Service Probe catalog from a paired Pilot device back to the authoritative Hub
/// (`POST /native/v1/service-probes`) using a fresh short-lived session and Ed25519 signature.
pub async fn push_service_probes_to_hub(
    store: &PrivateStore,
    record: &PairedHubRecord,
    service_probes: Vec<ServiceProbeEntry>,
) -> Result<(Vec<ServiceProbeEntry>, u64)> {
    let pkcs8 = store
        .read_sealed(&record.key_file)?
        .ok_or_else(|| anyhow!("missing sealed device private key {}", record.key_file))?;
    let (kp, _) = keypair_from_pkcs8(&pkcs8).map_err(|e| anyhow!("load device keypair: {e}"))?;
    let client = build_http_client(&record.net_opts)?;

    let device_ref = DeviceRef {
        hub: HubRef {
            id: record.hub_id,
            origin: record.hub_origin.clone(),
        },
        account_id: record.account_id,
        device_id: record.device_id,
    };

    // 1. Acquire short-lived Hub session
    let now = now_unix();
    let s_nonce = random_hex32().map_err(|e| anyhow!("nonce: {e}"))?;
    let mut sreq = SessionRequestFrame {
        version: NATIVE_PAIRING_VERSION,
        frame_type: "session_request".to_string(),
        device: device_ref.clone(),
        nonce: s_nonce.clone(),
        expires_at: now + 45,
        signature: String::new(),
    };
    sreq.signature = sign_frame(&sreq, &kp).map_err(|e| anyhow!("sign session_request: {e}"))?;
    let session_url = format!("{}{SESSION_PATH}", record.hub_origin);
    let sresp = client
        .post(&session_url)
        .json(&sreq)
        .send()
        .await
        .with_context(|| format!("POST {session_url}"))?;
    if !sresp.status().is_success() {
        bail!(
            "Hub rejected session request: {}",
            decode_wire_error(sresp).await
        );
    }
    let session: SessionFrame = sresp.json().await.context("decode SessionFrame")?;
    verify_frame(&session, &session.signature, &record.hub_verify_key)
        .map_err(|_| anyhow!("invalid_proof: Hub signature on SessionFrame failed"))?;
    ensure!(
        session.nonce == s_nonce && session.device == device_ref,
        "invalid_proof: SessionFrame nonce or device mismatch"
    );

    // 2. Push signed ServiceProbesSyncRequest
    let mut sync_req = ServiceProbesSyncRequest {
        version: NATIVE_PAIRING_VERSION,
        frame_type: "service_probes_sync".to_string(),
        hub_id: record.hub_id,
        device_id: record.device_id,
        session_id: session.session_id,
        issued_at: now_unix(),
        nonce: random_hex32().map_err(|e| anyhow!("nonce: {e}"))?,
        service_probes,
        signature: String::new(),
    };
    sync_req.signature =
        sign_frame(&sync_req, &kp).map_err(|e| anyhow!("sign service_probes_sync: {e}"))?;

    let url = format!("{}/native/v1/service-probes", record.hub_origin);
    let resp = client
        .post(&url)
        .json(&sync_req)
        .send()
        .await
        .with_context(|| format!("POST {url}"))?;
    if !resp.status().is_success() {
        bail!(
            "Hub rejected service probes sync: {}",
            decode_wire_error(resp).await
        );
    }
    let ack: serde_json::Value = resp.json().await.context("decode service_probes_ack")?;
    let probes: Vec<ServiceProbeEntry> = ack
        .get("service_probes")
        .cloned()
        .and_then(|v| serde_json::from_value(v).ok())
        .unwrap_or_default();
    let rev = ack
        .get("service_probes_revision")
        .and_then(serde_json::Value::as_u64)
        .unwrap_or(0);
    Ok((probes, rev))
}

pub async fn report_revision_outcome(
    store: &PrivateStore,
    record: &PairedHubRecord,
    session_id: Uuid,
    revision: u64,
    outcome: ReportOutcome,
) -> Result<()> {
    let pkcs8 = store
        .read_sealed(&record.key_file)?
        .ok_or_else(|| anyhow!("missing sealed device private key {}", record.key_file))?;
    let (kp, _) = keypair_from_pkcs8(&pkcs8).map_err(|e| anyhow!("load device keypair: {e}"))?;
    let client = build_http_client(&record.net_opts)?;

    let mut rep = ReportFrame {
        version: NATIVE_PAIRING_VERSION,
        frame_type: "report".to_string(),
        device: DeviceRef {
            hub: HubRef {
                id: record.hub_id,
                origin: record.hub_origin.clone(),
            },
            account_id: record.account_id,
            device_id: record.device_id,
        },
        session_id,
        nonce: random_hex32().map_err(|e| anyhow!("nonce: {e}"))?,
        expires_at: now_unix() + 45,
        revision,
        outcome,
        signature: String::new(),
    };
    rep.signature = sign_frame(&rep, &kp).map_err(|e| anyhow!("sign report: {e}"))?;

    let url = format!("{}{REPORT_PATH}", record.hub_origin);
    let resp = client.post(&url).json(&rep).send().await?;
    if !resp.status().is_success() {
        bail!("Hub rejected report: {}", decode_wire_error(resp).await);
    }
    Ok(())
}

async fn decode_wire_error(resp: reqwest::Response) -> String {
    let status = resp.status();
    let body = resp.text().await.unwrap_or_default();
    if let Ok(err) = serde_json::from_str::<ErrorFrame>(&body) {
        return format!("{} (HTTP {})", err.code, status.as_u16());
    }
    format!(
        "{} (HTTP {})",
        NativePairingErrorCode::Unavailable,
        status.as_u16()
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use ftlnav_spec::native_pairing::{encode_invitation_carrier, sign_frame};

    #[test]
    fn rejects_unpinned_or_wrong_hub_key_before_network() {
        let (hub_pkcs8, hub_pub) = generate_ed25519_pkcs8().unwrap();
        let (_, wrong_pub) = generate_ed25519_pkcs8().unwrap();
        let (hub_kp, _) = keypair_from_pkcs8(&hub_pkcs8).unwrap();
        let scope = vec![ScopeEntry {
            pair_id: Uuid::new_v4(),
            grant_id: Uuid::new_v4(),
            endpoint_id: Uuid::new_v4(),
        }];
        let now = now_unix();
        let mut inv = InvitationFrame {
            version: 1,
            frame_type: "invitation".into(),
            hub: HubRef {
                id: Uuid::new_v4(),
                origin: "https://hub.example.invalid:8443".into(),
            },
            account_id: Uuid::new_v4(),
            invitation_id: Uuid::new_v4(),
            scope_sha256: scope_sha256(&scope).unwrap(),
            issued_at: now - 5,
            expires_at: now + 300,
            secret: random_hex32().unwrap(),
            signature: String::new(),
        };
        inv.signature = sign_frame(&inv, &hub_kp).unwrap();
        let carrier = encode_invitation_carrier(&inv).unwrap();

        // Missing pin MUST fail closed
        assert!(parse_pairing_input(&carrier, None).is_err());
        // Wrong pin MUST fail closed
        assert!(parse_pairing_input(&carrier, Some(&wrong_pub)).is_err());
        // Correct pin MUST succeed
        let (parsed, key) = parse_pairing_input(&carrier, Some(&hub_pub)).unwrap();
        assert_eq!(parsed.invitation_id, inv.invitation_id);
        assert_eq!(key, hub_pub);
    }
}
